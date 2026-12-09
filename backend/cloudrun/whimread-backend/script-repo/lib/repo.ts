/**
 * script-repo 数据访问层
 *
 * 与 feedback 模块一致,走 common/db 的链式 Builder(supabase 风格)。
 * 本表查询集中在这一层,fn.ts 只做路由分发与鉴权,便于测试注入。
 *
 * 约束:
 *   - 查询显式列出列名,不用 SELECT *
 *   - 同 domain 只允许一条 'approved'(由 approveScript 内部保证,非 DB 约束)
 */

'use strict';

export {};

const SUMMARY_COLS = [
    'id', 'domain', 'display_name', 'version', 'sha256', 'sample_url',
    'bookshelf_js', 'approved_at', 'download_count', 'author_device_id',
];

const PAYLOAD_COLS = SUMMARY_COLS.concat([
    'chapter_list_js', 'chapter_content_js',
    'chapter_list_ocr', 'chapter_content_ocr',
    'preferred_mode', 'url_pattern', 'status',
]);

/** 设备脱敏展示 id(dev-xxxxxxxx),管理台与客户端共用 */
function maskDeviceId(deviceId) {
    if (!deviceId) return '';
    const tail = String(deviceId).slice(-4);
    return `dev-****${tail}`;
}

/** DB 行 → 客户端 / 管理台的 ScriptSummary 契约形状 */
function toSummary(row) {
    return {
        remote_id: row.id,
        domain: row.domain,
        display_name: row.display_name || '',
        version: row.version,
        sha256: row.sha256,
        sample_url: row.sample_url || '',
        has_bookshelf_js: !!(row.bookshelf_js && row.bookshelf_js.length > 0),
        approved_at: row.approved_at,
        download_count: row.download_count || 0,
        author_display_id: maskDeviceId(row.author_device_id),
    };
}

/** DB 行 → 完整载荷(含 JS 源码);status 字段不在契约里但 admin 列表要 */
function toPayload(row, { includeStatus = false } = {}) {
    const base = toSummary(row);
    const full = {
        ...base,
        chapter_list_js: row.chapter_list_js || '',
        chapter_content_js: row.chapter_content_js || '',
        bookshelf_js: row.bookshelf_js || '',
        chapter_list_ocr: !!row.chapter_list_ocr,
        chapter_content_ocr: !!row.chapter_content_ocr,
        preferred_mode: row.preferred_mode || 0,
        url_pattern: row.url_pattern || '',
    };
    if (includeStatus) {
        return { ...full, status: row.status, rejection_reason: row.rejection_reason,
                 created_at: row.created_at, reviewer_id: row.reviewer_id,
                 author_device_id: row.author_device_id };
    }
    return full;
}

/** 按 domain 搜已审核脚本,version DESC,最多 20 条 */
async function searchApproved(db, domain) {
    const { data, error } = await db.from('script_repo')
        .select(SUMMARY_COLS.join(', '))
        .eq('domain', domain)
        .eq('status', 'approved')
        .order('version', { ascending: false })
        .limit(20);
    if (error) throw error;
    return (data || []).map(toSummary);
}

/** 按 id 取单条(完整载荷);仅 approved 可被客户端下载 */
async function getApprovedById(db, id) {
    const { data, error } = await db.from('script_repo')
        .select(PAYLOAD_COLS.join(', '))
        .eq('id', id)
        .eq('status', 'approved')
        .limit(1);
    if (error) throw error;
    if (!data || data.length === 0) return null;
    const row = data[0];
    // 累加下载计数(best-effort,失败不影响返回)
    const now = new Date().toISOString();
    db.from('script_repo')
        .update({ download_count: (row.download_count || 0) + 1, last_downloaded_at: now })
        .eq('id', id)
        .then(() => { /* fire-and-forget */ })
        .catch(() => { /* 计数失败不阻塞下载 */ });
    return toPayload(row);
}

/**
 * 共享提交:同 author+domain+sha256 已存在 → 复用旧提交(dedup);
 * 否则按 (author, domain) 现有最大 version + 1 插入 pending_review。
 */
async function shareScript(db, { authorDeviceId, body }) {
    // 1. dedup:同 author+domain+sha256 的任意状态提交直接复用
    const { data: dup, error: dupErr } = await db.from('script_repo')
        .select('id, version')
        .eq('author_device_id', authorDeviceId)
        .eq('domain', body.domain)
        .eq('sha256', body.sha256)
        .order('version', { ascending: false })
        .limit(1);
    if (dupErr) throw dupErr;
    if (dup && dup.length > 0) {
        return { remote_id: dup[0].id, version: dup[0].version, deduplicated: true };
    }

    // 2. 同 author+domain 最大 version + 1
    const { data: prev, error: prevErr } = await db.from('script_repo')
        .select('version')
        .eq('author_device_id', authorDeviceId)
        .eq('domain', body.domain)
        .order('version', { ascending: false })
        .limit(1);
    if (prevErr) throw prevErr;
    const nextVersion = (prev && prev.length > 0 ? prev[0].version : 0) + 1;

    const { data: inserted, error: insErr } = await db.from('script_repo').insert({
        domain: body.domain,
        version: nextVersion,
        display_name: body.display_name || '',
        chapter_list_js: body.chapter_list_js,
        chapter_content_js: body.chapter_content_js,
        bookshelf_js: body.bookshelf_js || '',
        sample_url: body.sample_url || '',
        url_pattern: body.url_pattern || '',
        chapter_list_ocr: !!body.chapter_list_ocr,
        chapter_content_ocr: !!body.chapter_content_ocr,
        preferred_mode: body.preferred_mode || 0,
        sha256: body.sha256,
        status: 'pending_review',
        author_device_id: authorDeviceId,
    }).select('id, version');
    if (insErr) throw insErr;
    const row = Array.isArray(inserted) ? inserted[0] : inserted;
    return { remote_id: row.id, version: row.version, deduplicated: false };
}

/** 取消共享(仅作者本人):硬删自己的提交。已 approved 的也删(管理员可重新拉回) */
async function unshareOwn(db, { authorDeviceId, remoteId }) {
    const { data, error } = await db.from('script_repo')
        .delete()
        .eq('id', remoteId)
        .eq('author_device_id', authorDeviceId)
        .select('id');
    if (error) throw error;
    return (data || []).length > 0;
}

/** 批量检查更新:返回 (remote_id, version) 中云端 approved 版本更高的条目 */
async function checkUpdates(db, items) {
    const updates: any[] = [];
    for (const it of items) {
        const { data, error } = await db.from('script_repo')
            .select('id, version, sha256')
            .eq('id', it.remote_id)
            .eq('status', 'approved')
            .order('version', { ascending: false })
            .limit(1);
        if (error) throw error;
        if (data && data.length > 0 && data[0].version > it.version) {
            updates.push({
                remote_id: data[0].id,
                latest_version: data[0].version,
                sha256: data[0].sha256,
            });
        }
    }
    return updates;
}

// ============================================================
// 管理台
// ============================================================

/** 管理台列表:按 status 过滤(可省),created_at DESC */
async function adminList(
    db,
    { status, limit = 50, offset = 0 }: { status?: string; limit?: number; offset?: number } = {},
) {
    const ADMIN_COLS = PAYLOAD_COLS.concat(['rejection_reason', 'created_at', 'reviewer_id', 'author_device_id']);
    let qb = db.from('script_repo').select(ADMIN_COLS.join(', '));
    if (status) qb = qb.eq('status', status);
    qb = qb.order('created_at', { ascending: false }).limit(limit).offset(offset);
    const { data, error } = await qb;
    if (error) throw error;
    return (data || []).map((row) => toPayload(row, { includeStatus: true }));
}

/**
 * 审核:approve / reject / disable。
 * approve 时先把同 domain 其它 approved 标 disabled,保证同 domain 唯一 approved。
 */
async function adminReview(db, { remoteId, reviewerId, action, rejectionReason }) {
    if (action === 'approve') {
        // 先查目标必须处于 pending_review(或 disabled→重新启用也可)
        const { data: target, error: tErr } = await db.from('script_repo')
            .select('id, domain, status')
            .eq('id', remoteId)
            .limit(1);
        if (tErr) throw tErr;
        if (!target || target.length === 0) return { ok: false, code: 'NOT_FOUND' };

        // 同 domain 旧 approved → disabled
        const { error: disErr } = await db.from('script_repo')
            .update({ status: 'disabled' })
            .eq('domain', target[0].domain)
            .eq('status', 'approved');
        if (disErr) throw disErr;

        const { error } = await db.from('script_repo')
            .update({
                status: 'approved',
                approved_at: new Date().toISOString(),
                reviewer_id: reviewerId,
                rejection_reason: null,
            })
            .eq('id', remoteId);
        if (error) throw error;
        return { ok: true };
    }

    if (action === 'reject') {
        const { data, error } = await db.from('script_repo')
            .update({
                status: 'rejected',
                rejection_reason: rejectionReason || null,
                reviewer_id: reviewerId,
            })
            .eq('id', remoteId)
            .eq('status', 'pending_review')
            .select('id');
        if (error) throw error;
        if (!data || data.length === 0) return { ok: false, code: 'NOT_FOUND' };
        return { ok: true };
    }

    // disable:紧急下架,任何状态都可
    const { data, error } = await db.from('script_repo')
        .update({ status: 'disabled', reviewer_id: reviewerId })
        .eq('id', remoteId)
        .select('id');
    if (error) throw error;
    if (!data || data.length === 0) return { ok: false, code: 'NOT_FOUND' };
    return { ok: true };
}

module.exports = {
    searchApproved,
    getApprovedById,
    shareScript,
    unshareOwn,
    checkUpdates,
    adminList,
    adminReview,
    maskDeviceId,
};
