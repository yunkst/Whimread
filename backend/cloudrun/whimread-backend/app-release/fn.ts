export {};

/**
 * Whimread app-release 版本发布服务(自云函数版迁移)
 *
 * 路由(后缀匹配,网关剥不剥前缀都兼容):
 *   GET  /api/v1/app/releases/latest?channel=stable|preview   客户端拉取最新版本
 *   POST /api/admin/app/releases/publish                     GitHub Actions 发布入口(JSON-only)
 *   POST /api/admin/app/releases/init|chunk|finalize          APK 分片直传 COS(CI 专用)
 *
 * 安全:
 *   - GET 公开;写端点需 X-API-TOKEN(值与 GitHub Secret WHIMREAD_BACKEND_TOKEN 同步)
 *   - 不 echo process.env / event.headers / 上传文件内容
 *
 * 迁移说明(2026-09 云托管改造):
 *   - 原 publish 的单条 CTE(UPDATE 退役 + INSERT RETURNING + 链式插 files)
 *     数据面不支持多语句事务,拆为带补偿的 4 步序列:
 *       ① INSERT 新版本 is_active=false(RETURNING id)
 *       ② 批量 INSERT files(失败 → 补偿删除版本行 → 500,不留孤儿)
 *       ③ 激活新版本
 *       ④ 退役同 channel 其余 active 行
 *     ③④ 之间的双 active 窗口由 queryLatestActive 的 published_at desc 排序
 *     决定性消解(新行发布时间必更新)。
 *   - chunk 的二进制体由 HTTP shim 以 base64 承载(event.isBase64Encoded),
 *     单分片上限 3MB 不变(容器体上限 20MB,余量充足)。
 */

const { ok, err, handleCors, ErrorCodes } = require('../common/errors');
const { getDb } = require('../common/db');
const {
    initiateMultipartUpload,
    uploadPart,
    completeMultipartUpload,
    publicUrl,
} = require('../common/cos-admin');
const logger = require('../common/logger');

export const main = async (event, context) => {
    const corsResp = handleCors(event);
    if (corsResp) return corsResp;

    const method = event.httpMethod || 'GET';
    const rawPath = (event.path || '').split('?')[0].replace(/\/+$/, '');
    const route = rawPath.split('/').pop() || '';

    try {
        if (method === 'GET' && route === 'latest') {
            return await handleLatest(event, context);
        }
        if (method === 'POST' && route === 'publish') {
            return await handlePublish(event, context);
        }
        if (method === 'POST' && route === 'init') {
            return await handleInit(event, context);
        }
        if (method === 'POST' && route === 'chunk') {
            return await handleChunk(event, context);
        }
        if (method === 'POST' && route === 'finalize') {
            return await handleFinalize(event, context);
        }
        return err(404, ErrorCodes.NOT_FOUND, `Unknown route: ${method} ${rawPath}`);
    } catch (e) {
        logger.error(context, `app-release uncaught: ${(e as Error).message}`, { code: (e as Error).code });
        return err(500, ErrorCodes.INTERNAL, 'Internal error');
    }
};

// ============================================================
// GET /api/v1/app/releases/latest?channel=stable|preview
// ============================================================
async function handleLatest(event, context) {
    const db = getDb(context);

    const params = event.queryStringParameters || {};
    const channel = (params.channel || 'stable').toLowerCase();
    if (channel !== 'stable' && channel !== 'preview') {
        return err(400, ErrorCodes.BAD_REQUEST, 'channel must be "stable" or "preview"');
    }

    let release: any = null;
    if (channel === 'preview') {
        const data = await queryLatestActive(db, ['stable', 'preview']);
        release = data[0] || null;
    } else {
        const data = await queryLatestActive(db, ['stable']);
        release = data[0] || null;
    }

    if (!release) {
        logger.warn(context, 'no active release for channel', { channel });
        return ok({
            version: null,
            versionCode: 0,
            channel,
            changelog: '',
            publishedAt: '',
            files: [],
        });
    }

    const fileRows = await queryFiles(db, release.id);

    const files = fileRows.map((f) => ({
        abi: f.abi,
        filename: f.filename,
        size: Number(f.size_bytes),
        sha256: f.sha256,
        url: f.storage_url,
    }));

    logger.info(context, 'app release served', {
        version: release.version,
        build: release.build,
        channel: release.channel,
        files: files.length,
    });

    return ok({
        version: release.version,
        versionCode: release.build,
        channel: release.channel,
        changelog: release.release_notes || '',
        publishedAt: release.published_at,
        files,
    });
}

async function queryLatestActive(db, channels) {
    const { data } = await db.from('app_releases')
        .select('id, version, build, download_url, release_notes, force_update, min_supported_version, published_at, channel')
        .eq('is_active', true)
        .in('channel', channels)
        .order('published_at', { ascending: false })
        .limit(1)
        .single();
    return data ? [data] : [];
}

async function queryFiles(db, releaseId) {
    const { data } = await db.from('app_release_files')
        .select('abi, filename, size_bytes, sha256, storage_url')
        .eq('release_id', Number(releaseId));
    return data || [];
}

// ============================================================
// POST /api/admin/app/releases/publish
// Header: X-API-TOKEN;Body: JSON(结构见 docs)
// ============================================================
async function handlePublish(event, context) {
    // 1. token 校验
    const expected = process.env.PUBLISH_API_TOKEN;
    if (!expected) {
        logger.error(context, 'PUBLISH_API_TOKEN not configured');
        return err(500, ErrorCodes.INTERNAL, 'Server misconfigured');
    }
    const got = event.headers?.['x-api-token'] || event.headers?.['X-API-Token'] || '';
    if (got !== expected) {
        logger.warn(context, 'publish token mismatch');
        return err(401, 'UNAUTHORIZED', 'Invalid or missing X-API-TOKEN');
    }

    // 2. 解析 JSON
    const raw = parseBody(event);
    if (!raw || typeof raw !== 'object') {
        return err(400, ErrorCodes.BAD_REQUEST, 'request body must be JSON object');
    }

    // 3. 验证必填字段
    if (!raw.version || !raw.versionCode || !raw.channel) {
        return err(400, ErrorCodes.BAD_REQUEST, 'body.{version, versionCode, channel} required');
    }
    if (!['stable', 'preview'].includes(raw.channel)) {
        return err(400, ErrorCodes.BAD_REQUEST, 'body.channel must be "stable" or "preview"');
    }
    if (!Array.isArray(raw.files) || raw.files.length === 0) {
        return err(400, ErrorCodes.BAD_REQUEST, 'body.files must be non-empty array');
    }

    // 4. 验证每个 file 字段
    const uploadedFiles: any[] = [];
    for (const f of raw.files) {
        if (!f.abi || !f.filename || !f.size || !f.sha256 || !f.storageKey || !f.storageUrl) {
            return err(400, ErrorCodes.BAD_REQUEST,
                `each file must have {abi, filename, size, sha256, storageKey, storageUrl}, missing in ${JSON.stringify(f)}`);
        }
        if (!/^[a-f0-9]{64}$/i.test(f.sha256)) {
            return err(400, ErrorCodes.BAD_REQUEST, `sha256 not 64 hex chars: ${f.sha256}`);
        }
        if (typeof f.size !== 'number' || f.size <= 0) {
            return err(400, ErrorCodes.BAD_REQUEST, `size must be positive number: ${f.size}`);
        }
        uploadedFiles.push({
            abi: f.abi,
            filename: f.filename,
            size: Number(f.size),
            sha256: f.sha256.toLowerCase(),
            storageKey: f.storageKey,
            storageUrl: f.storageUrl,
        });
    }

    logger.info(context, 'publish received', {
        version: raw.version,
        channel: raw.channel,
        fileCount: uploadedFiles.length,
    });

    // 5. 写 PG —— 拆解为带补偿的 4 步(原单条 CTE 数据面不支持,见文件头说明):
    const db = getDb(context);

    // ① INSERT 新版本(inactive;失败即失败,无副作用)
    const ins = await db.from('app_releases').insert({
        version: raw.version,
        build: Number(raw.versionCode),
        download_url: (uploadedFiles[0] && uploadedFiles[0].storageUrl) || '',
        release_notes: raw.changelog || '',
        force_update: !!raw.forceUpdate,
        min_supported_version: raw.minSupportedVersion || null,
        is_active: false,
        channel: raw.channel,
    }).select('id');
    if (ins.error || !Array.isArray(ins.data) || ins.data.length === 0) {
        logger.error(context, `publish insert release failed: ${ins.error && ins.error.message}`);
        return err(500, ErrorCodes.INTERNAL, 'insert release failed');
    }
    const releaseId = Number(ins.data[0].id);

    // ② files 批量插入;失败 → 补偿删除版本行(不留 inactive 孤儿)
    const fileRows = uploadedFiles.map((f) => ({
        release_id: releaseId,
        abi: f.abi,
        filename: f.filename,
        size_bytes: f.size,
        sha256: f.sha256,
        storage_key: f.storageKey,
        storage_url: f.storageUrl,
    }));
    const insFiles = await db.from('app_release_files').insert(fileRows);
    if (insFiles.error) {
        logger.error(context, `publish insert files failed: ${insFiles.error.message}, compensating release ${releaseId}`);
        await db.from('app_releases').delete().eq('id', releaseId);
        return err(500, ErrorCodes.INTERNAL, 'insert release files failed');
    }

    // ③④ 激活新版本 + 退役同 channel 其余 active
    //     ③④ 间双 active 窗口由 latest 查询的 published_at desc 排序决定性消解
    const act = await db.from('app_releases')
        .update({ is_active: true })
        .eq('id', releaseId);
    if (act.error) {
        logger.error(context, `publish activate failed: ${act.error.message}`);
        return err(500, ErrorCodes.INTERNAL, 'activate release failed');
    }
    const deact = await db.from('app_releases')
        .update({ is_active: false })
        .eq('channel', raw.channel)
        .neq('id', releaseId)
        .eq('is_active', true);
    if (deact.error) {
        logger.error(context, `publish deactivate-old failed: ${deact.error.message}`);
        // 不回滚:新版本已激活,旧版本多 active 一段时间由排序兜底,可人工清理
    }

    logger.info(context, 'publish complete', {
        version: raw.version,
        channel: raw.channel,
        releaseId,
        fileCount: uploadedFiles.length,
    });

    return ok({
        releaseId,
        version: raw.version,
        channel: raw.channel,
        files: uploadedFiles.map((f) => ({ abi: f.abi, url: f.storageUrl })),
    });
}

// ============================================================
// POST /api/admin/app/releases/chunk
// Query: key=<storageKey>&uploadId=<id>&partNumber=<N>
// Body: 原始二进制(HTTP shim 以 base64 承载,≤ 3MB)
// ============================================================
async function handleChunk(event, context) {
    const expected = process.env.PUBLISH_API_TOKEN;
    if (!expected) return err(500, ErrorCodes.INTERNAL, 'Server misconfigured');
    const got = event.headers?.['x-api-token'] || event.headers?.['X-API-Token'] || '';
    if (got !== expected) {
        return err(401, 'UNAUTHORIZED', 'Invalid or missing X-API-TOKEN');
    }

    const bucket = process.env.STORAGE_BUCKET;
    if (!bucket) return err(500, ErrorCodes.INTERNAL, 'STORAGE_BUCKET not configured');

    const params = event.queryStringParameters || {};
    const key = params.key;
    const uploadId = params.uploadId;
    const partNumber = parseInt(params.partNumber, 10);
    if (!key || !uploadId || !partNumber || partNumber < 1 || partNumber > 10000) {
        return err(400, ErrorCodes.BAD_REQUEST, 'query {key, uploadId, partNumber} required (1..10000)');
    }

    let bodyBuf;
    if (event.body == null) {
        return err(400, ErrorCodes.BAD_REQUEST, 'empty body');
    }
    bodyBuf = Buffer.isBuffer(event.body)
        ? event.body
        : Buffer.from(event.body, event.isBase64Encoded ? 'base64' : 'utf8');
    if (bodyBuf.length === 0) {
        return err(400, ErrorCodes.BAD_REQUEST, 'empty chunk');
    }
    if (bodyBuf.length > 3 * 1024 * 1024) {
        return err(413, 'PAYLOAD_TOO_LARGE', 'chunk must be <= 3MB');
    }

    let etag;
    try {
        etag = await uploadPart({ bucket, key, uploadId, partNumber, body: bodyBuf });
    } catch (e) {
        logger.error(context, `uploadPart ${partNumber} failed: ${(e as Error).message}`, { code: (e as Error).code });
        return err(502, 'COS_UPLOAD_FAILED', `part ${partNumber}: ${(e as Error).message.slice(0, 200)}`);
    }

    return ok({ partNumber, etag, size: bodyBuf.length });
}

// ============================================================
// POST /api/admin/app/releases/finalize
// Body: { key, uploadId, parts: [{partNumber, etag}] }
// ============================================================
async function handleFinalize(event, context) {
    const expected = process.env.PUBLISH_API_TOKEN;
    if (!expected) return err(500, ErrorCodes.INTERNAL, 'Server misconfigured');
    const got = event.headers?.['x-api-token'] || event.headers?.['X-API-Token'] || '';
    if (got !== expected) {
        return err(401, 'UNAUTHORIZED', 'Invalid or missing X-API-TOKEN');
    }

    const bucket = process.env.STORAGE_BUCKET;
    if (!bucket) return err(500, ErrorCodes.INTERNAL, 'STORAGE_BUCKET not configured');

    const raw = parseBody(event);
    if (!raw || !raw.key || !raw.uploadId || !Array.isArray(raw.parts) || raw.parts.length === 0) {
        return err(400, ErrorCodes.BAD_REQUEST, 'body {key, uploadId, parts[]} required');
    }

    try {
        await completeMultipartUpload({
            bucket, key: raw.key, uploadId: raw.uploadId,
            parts: raw.parts.map((p) => ({ partNumber: Number(p.partNumber), etag: p.etag })),
        });
    } catch (e) {
        logger.error(context, `finalize failed: ${(e as Error).message}`, { code: (e as Error).code });
        return err(502, 'COS_FINALIZE_FAILED', (e as Error).message.slice(0, 200));
    }

    logger.info(context, 'finalize ok', { key: raw.key, parts: raw.parts.length });
    return ok({ key: raw.key, publicUrl: publicUrl(bucket, raw.key) });
}

function parseBody(event) {
    if (!event.body) return {};
    if (typeof event.body === 'object') return event.body;
    try {
        return JSON.parse(event.body);
    } catch {
        return null;
    }
}

// ============================================================
// POST /api/admin/app/releases/init
// Body: { version, channel, files: [{abi, filename, size, sha256}] }
// Resp: { files: [{abi, filename, storageKey, uploadId}], expiresAt }
//
// 流程(分片上传,CI 侧只需要 X-API-TOKEN):
//   1. CI 调 /init,服务端对每个 APK 调 COS InitiateMultipartUpload 拿 uploadId
//   2. CI 把 APK 切片,逐片 POST /chunk?key=...&uploadId=...&partNumber=N
//   3. CI 调 /finalize 汇总 parts 让 COS 合并
//   4. CI 调 /publish JSON 写 PG
//   ⚠️ 容器化后 COS 客户端需要 COS_SECRETID/COS_SECRETKEY(静态密钥)注入;
//     未注入时 init/chunk/finalize 返回 NO_CREDS 500(发布走 CI 自有凭据或补配)。
// ============================================================
async function handleInit(event, context) {
    const expected = process.env.PUBLISH_API_TOKEN;
    if (!expected) {
        return err(500, ErrorCodes.INTERNAL, 'Server misconfigured');
    }
    const got = event.headers?.['x-api-token'] || event.headers?.['X-API-Token'] || '';
    if (got !== expected) {
        return err(401, 'UNAUTHORIZED', 'Invalid or missing X-API-TOKEN');
    }

    const raw = parseBody(event);
    if (!raw || !raw.version || !raw.channel || !Array.isArray(raw.files) || raw.files.length === 0) {
        return err(400, ErrorCodes.BAD_REQUEST, 'body {version, channel, files[]} required');
    }
    if (!['stable', 'preview'].includes(raw.channel)) {
        return err(400, ErrorCodes.BAD_REQUEST, 'channel must be stable|preview');
    }

    const bucket = process.env.STORAGE_BUCKET;
    if (!bucket) {
        return err(500, ErrorCodes.INTERNAL, 'STORAGE_BUCKET not configured');
    }

    const files: any[] = [];
    try {
        for (const f of raw.files) {
            if (!f.abi || !f.filename) {
                throw new Error('each file must have {abi, filename}');
            }
            const storageKey = `app-releases/${raw.version}/${f.filename}`;
            const uploadId = await initiateMultipartUpload({
                bucket, key: storageKey,
                contentType: 'application/vnd.android.package-archive',
            });
            files.push({
                abi: f.abi,
                filename: f.filename,
                storageKey,
                uploadId,
            });
        }
    } catch (e) {
        logger.error(context, `init multipart failed: ${(e as Error).message}`, { code: (e as Error).code });
        return err(502, 'COS_INIT_FAILED', (e as Error).message.slice(0, 200));
    }

    logger.info(context, 'publish init (multipart)', {
        version: raw.version,
        channel: raw.channel,
        fileCount: files.length,
    });

    return ok({
        version: raw.version,
        channel: raw.channel,
        files,
    });
}

// ============================================================
// Fastify 原生路由表(模块自声明,admin-console 范式)
//
// 两条历史前缀下的子路径不同,直接注册完整网关路径:
//   /api/v1/app/releases/latest            (客户端 latest)
//   /api/admin/app/releases/{publish,init,chunk,finalize} (发布链路)
// chunk 为二进制上传,经 event-shim 以 base64 承载(与云函数网关行为一致)。
// ============================================================
const ROUTES: Array<{ method: string[]; url: string }> = [
    { method: ['GET'], url: '/api/v1/app/releases/latest' },
    { method: ['POST'], url: '/api/admin/app/releases/publish' },
    { method: ['POST'], url: '/api/admin/app/releases/init' },
    { method: ['POST'], url: '/api/admin/app/releases/chunk' },
    { method: ['POST'], url: '/api/admin/app/releases/finalize' },
];

/** 注册本模块全部路由 */
export function registerRoutes(app: any): void {
    for (const r of ROUTES) {
        app.route({
            method: [...r.method, 'OPTIONS'] as any,
            url: r.url,
            handler: async (req: any, reply: any) => {
                const { readRawBody, buildEvent, writeResult } = require('../common/event-shim');
                const bodyBuf = await readRawBody(req);
                const result = await main(buildEvent(req, bodyBuf), {});
                writeResult(reply, result);
            },
        });
    }
}
