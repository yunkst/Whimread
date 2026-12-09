export {};

/**
 * admin-console 全部数据访问的唯一出入口(规格 §3.1)
 * 约定:所有函数第一个参数是 db(getDb() 返回的 facade),便于将来替换实现。
 * 禁止在 repo.js 之外出现任何 SQL 字符串。
 *
 * 云托管迁移(2026-09):原 ExecutePGSql 控制面的 19 处 db.raw 全部改写为
 * builder 操作(rdb/rest 数据面原生支持条件更新/计数/JSONB/分页/RETURNING):
 *   - "SQL 内算术"(failed_attempts + 1 / session_version + 1)→ 读改写:
 *     管理台单管理员低频操作,竞态不构成风险;数值列经数据面返回原生 number,
 *     拼接事故(2026-09 61000)的土壤已不存在。
 *   - 乐观锁/一次性门闸的命中判定统一用 update 的 representation 命中行数。
 *   - overview 的多子查询聚合拆为若干 count + 7 天台账分页汇总(本环境量级极小)。
 *
 * AUDIT_BEFORE_CHANGE:先审计后变更(「尝试即留痕」,变更失败的尝试也留下审计行,
 * 孤儿审计行是 spec §4 允许的降级形态),语义与云函数版一致。
 */
const AUDIT_BEFORE_CHANGE = true;

/** rowsToObjects 对 JSONB 可能给字符串,统一兜底 parse */
function parseJsonCols(rows, cols) {
    for (const row of rows || []) {
        for (const c of cols) {
            if (typeof row[c] === 'string') { try { row[c] = JSON.parse(row[c]); } catch { /* 保持原样 */ } }
        }
    }
    return rows;
}

function pageClause({ page = 1, pageSize = 20 }: { page?: unknown; pageSize?: unknown }, maxPageSize = 100) {
    const limit = Math.max(Math.min(parseInt(String(pageSize), 10) || 20, maxPageSize), 1);
    const pageNum = Math.max(parseInt(String(page), 10) || 1, 1);
    return { limit, offset: (pageNum - 1) * limit };
}

// ---------- admins ----------

/** 数值/布尔列归一(数据面已返回原生类型,此处兜底 SQL 直连路径的字符串形态) */
function toNum(v) {
    return v == null ? null : Number(v);
}

function toBool(v) {
    return v === true || v === 'true';
}

async function getAdmin(db, username) {
    const { data, error } = await db.from('admins')
        .select('username, pass_hash, totp_secret, totp_enabled, must_change_password, session_version, failed_attempts, totp_failed_attempts, locked_until, disabled')
        .eq('username', username).single();
    if (error) {
        if (error.code === 'NOT_FOUND') return null;
        throw error;
    }
    data.disabled = toBool(data.disabled);
    data.totp_enabled = toBool(data.totp_enabled);
    data.must_change_password = toBool(data.must_change_password);
    return data;
}

/** 登录失败计数 +1(读改写;管理台单管理员低频,竞态不构成风险),返回新计数 */
async function recordPasswordFailure(db, username) {
    const { data: cur, error } = await db.from('admins')
        .select('failed_attempts')
        .eq('username', username).single();
    if (error) throw error;
    const attempts = (toNum((cur as any).failed_attempts) ?? 0) + 1;
    const { error: uerr } = await db.from('admins')
        .update({ failed_attempts: attempts })
        .eq('username', username);
    if (uerr) throw uerr;
    return { attempts };
}

/** 同 recordPasswordFailure,计数列为 totp_failed_attempts */
async function recordTotpFailure(db, username) {
    const { data: cur, error } = await db.from('admins')
        .select('totp_failed_attempts')
        .eq('username', username).single();
    if (error) throw error;
    const attempts = (toNum((cur as any).totp_failed_attempts) ?? 0) + 1;
    const { error: uerr } = await db.from('admins')
        .update({ totp_failed_attempts: attempts })
        .eq('username', username);
    if (uerr) throw uerr;
    return { attempts };
}

async function lockAdmin(db, username, until) {
    const { error } = await db.from('admins')
        .update({ locked_until: until.toISOString() }).eq('username', username);
    if (error) throw error;
}

async function clearAuthFailures(db, username) {
    const { error } = await db.from('admins').update({
        failed_attempts: 0, totp_failed_attempts: 0, locked_until: null,
        last_login_at: new Date().toISOString(),
    }).eq('username', username);
    if (error) throw error;
}

/**
 * 改密并使全部 access JWT 失效(session_version 读改写 +1),
 * 返回新版本号(requireAdmin 会比对库中值,写后读由 representation 承担)。
 */
async function updateAdminPassword(db, username, passHash) {
    const { data: cur, error } = await db.from('admins')
        .select('session_version')
        .eq('username', username).single();
    if (error) throw error;
    const newVersion = (toNum((cur as any).session_version) ?? 0) + 1;
    const { data: rows, error: uerr } = await db.from('admins')
        .update({
            pass_hash: passHash,
            must_change_password: false,
            session_version: newVersion,
        })
        .eq('username', username)
        .select('session_version');
    if (uerr) throw uerr;
    if (!rows || rows.length === 0) throw new Error('updateAdminPassword: no rows');
    return toNum(rows[0].session_version);
}

async function setTotpSecret(db, username, secret) {
    const { error } = await db.from('admins')
        .update({ totp_secret: secret }).eq('username', username);
    if (error) throw error;
}

async function enableTotp(db, username) {
    const { error } = await db.from('admins').update({
        totp_enabled: true, totp_failed_attempts: 0, must_change_password: false,
    }).eq('username', username);
    if (error) throw error;
}

// ---------- backup codes ----------

async function replaceBackupCodes(db, username, codeHashes) {
    const { error } = await db.from('admin_backup_codes')
        .delete().eq('admin_username', username).is('used_at', null);
    if (error) throw error;   // 吞错会导致旧未用备份码在轮换后仍有效
    for (const hash of codeHashes) {
        const { error } = await db.from('admin_backup_codes').insert({ admin_username: username, code_hash: hash });
        if (error) throw error;
    }
}

async function listUnusedBackupCodes(db, username) {
    const { data, error } = await db.from('admin_backup_codes')
        .select('id, code_hash').eq('admin_username', username).is('used_at', null);
    if (error) throw error;
    return data || [];
}

/**
 * 单次使用:WHERE used_at IS NULL 保证并发下只有一次命中,
 * 命中行数即布尔结果(representation 行数)。
 */
async function consumeBackupCode(db, id) {
    const { raw, error } = await db.from('admin_backup_codes')
        .update({ used_at: new Date().toISOString() })
        .eq('id', Number(id)).is('used_at', null);
    if (error) throw error;
    return ((raw && raw.affectedRows) ?? 0) > 0;
}

// ---------- refresh tokens ----------

async function getRefreshTokenByHash(db, tokenHash) {
    const { data, error } = await db.from('admin_refresh_tokens')
        .select('id, admin_username, family_id, expires_at, revoked_at')
        .eq('token_hash', tokenHash).single();
    if (error) {
        if (error.code === 'NOT_FOUND') return null;
        throw error;
    }
    return data;
}

async function insertRefreshToken(db, { username, hash, familyId, expiresAt }) {
    const { error } = await db.from('admin_refresh_tokens').insert({
        admin_username: username, token_hash: hash, family_id: familyId,
        expires_at: expiresAt.toISOString(),
    });
    if (error) throw error;
}

async function revokeRefreshTokenById(db, id) {
    const { error } = await db.from('admin_refresh_tokens')
        .update({ revoked_at: new Date().toISOString() })
        .eq('id', id).is('revoked_at', null);
    if (error) throw error;
}

async function revokeRefreshFamily(db, familyId) {
    const { error } = await db.from('admin_refresh_tokens')
        .update({ revoked_at: new Date().toISOString() })
        .eq('family_id', familyId).is('revoked_at', null);
    if (error) throw error;
}

// ---------- audit ----------

async function insertAudit(db, { adminUsername, action, targetType, targetId, detail, ip }) {
    const { error } = await db.from('admin_audit_logs').insert({
        admin_username: adminUsername || 'system',
        action,
        target_type: targetType || null,
        target_id: targetId == null ? null : String(targetId),
        detail: detail == null ? null : JSON.stringify(detail),
        ip: ip || null,
    });
    if (error) throw error;   // 调用方决定是否吞错(登录审计吞,业务审计不吞)
}

async function listAudit(db, { action = '', page = 1, pageSize = 20 }) {
    const { limit, offset } = pageClause({ page, pageSize });
    let q = db.from('admin_audit_logs')
        .select('id, admin_username, action, target_type, target_id, detail, ip, created_at');
    if (action) q = q.eq('action', action);
    q = q.order('created_at', { ascending: false }).limit(limit).offset(offset);
    const { data, error } = await q;
    if (error) throw error;
    parseJsonCols(data, ['detail']);
    return { items: data, has_more: data.length === limit };
}

// ---------- devices ----------

/** 列表/计数共用的设备过滤构造(android_id 仅 16 位十六进制,query 清洗为字母数字) */
function applyDeviceFilters(q, { query, status }) {
    if (status) q = q.eq('status', status);
    const clean = String(query || '').replace(/[^\w]/g, '');
    if (clean) q = q.like('android_id', `%${clean}%`);
    return q;
}

async function listDevices(db, { query = '', status = '', page = 1, pageSize = 20 }) {
    const { limit, offset } = pageClause({ page, pageSize });
    const filters = { query, status };
    const { data: items, error } = await applyDeviceFilters(
        db.from('devices')
            .select('android_id, quota_balance, total_consumed, status, attestation_trusted, attestation_cert, last_seen_at, created_at, updated_at'),
        filters,
    ).order('created_at', { ascending: false }).limit(limit).offset(offset);
    if (error) throw error;
    for (const it of items) {
        it.quota_balance = toNum(it.quota_balance);
        it.total_consumed = toNum(it.total_consumed);
        // attestation 三态:已通过 / 未通过(提交了证书但校验失败) / 未提交(无证书)。
        // 证书本体(KB 级 PEM)不出列表接口,只给存在性。
        it.attestation_verified = toBool(it.attestation_trusted);
        it.attestation_cert_present = !!it.attestation_cert;
        delete it.attestation_cert;
        delete it.attestation_trusted;
    }
    const { data: counted, error: cerr } = await applyDeviceFilters(
        db.from('devices').select('android_id'), filters,
    ).countOnly();
    if (cerr) throw cerr;
    return { items, total: Number((counted && counted[0] && counted[0].total) ?? 0) };
}

async function getDevice(db, androidId) {
    // quota_balance / total_consumed 归一为 number(2026-09 admin grant 事故根因,兜底 SQL 直连路径)
    const { data, error } = await db.from('devices')
        .select('android_id, quota_balance, total_consumed, status, attestation_trusted, attestation_cert, last_seen_at, created_at, updated_at')
        .eq('android_id', androidId).single();
    if (error && error.code !== 'NOT_FOUND') throw error;
    if (data) {
        data.attestation_verified = toBool(data.attestation_trusted);
        data.attestation_cert_present = !!data.attestation_cert;   // 证书本体不出接口
        delete data.attestation_cert;
        data.quota_balance = toNum(data.quota_balance);
        data.total_consumed = toNum(data.total_consumed);
    }
    return data;   // 不存在时返回 null,由路由映射 404
}

async function listQuotaChanges(db, androidId, limit = 50) {
    const { data, error } = await db.from('quota_changes')
        .select('id, change_amount, reason, balance_after, tokens_used, model, metadata, created_at')
        .eq('android_id', androidId).order('created_at', { ascending: false }).limit(limit);
    if (error) throw error;
    return parseJsonCols(data, ['metadata']);
}

async function countActiveJwts(db, androidId) {
    const { data, error } = await db.from('device_jwts')
        .eq('android_id', androidId)
        .is('revoked_at', null)
        .gt('expires_at', new Date().toISOString())
        .select('android_id')
        .countOnly();
    if (error) throw error;
    return Number((data && data[0] && data[0].total) ?? 0);
}

/**
 * 乐观锁窗口(规格 §9):expected 更新时间失配 → null,调用方映射 409 CONCURRENT_MODIFY。
 *
 * ⚠️ 用 ±1s 窗口而非精确相等:PG 直连模式下 GET 返回的 timestamptz 经 JS Date
 * 序列化只保留毫秒,而库内 now() 带微秒尾数,精确相等永远失配(409)——新注册
 * 设备在管理台永远改不了,k8s 迁移后管理台首次真实使用才暴露(2026-12-09)。
 * 窗口语义:页面加载到提交间隔超过 1s 的其他管理员修改仍会被拦截,单管理员
 * 场景下亚秒级并发修改漏判可接受。
 */
function lockWindow(expectedUpdatedAt) {
    const expected = new Date(expectedUpdatedAt);
    if (Number.isNaN(expected.getTime())) return null;
    return {
        from: new Date(expected.getTime() - 1000),
        to: new Date(expected.getTime() + 1000),
    };
}

async function updateDeviceQuota(db, androidId, newBalance, expectedUpdatedAt) {
    const win = lockWindow(expectedUpdatedAt);
    if (!win) return null;
    const { data: rows, error, raw } = await db.from('devices')
        .update({ quota_balance: Number(newBalance), updated_at: new Date().toISOString() })
        .eq('android_id', androidId)
        .gte('updated_at', win.from)
        .lte('updated_at', win.to)
        .select('quota_balance, updated_at');
    if (error) throw error;
    if (!rows || rows.length === 0) return null;   // 乐观锁失配 / 设备不存在
    return { quota_balance: toNum(rows[0].quota_balance), updated_at: rows[0].updated_at };
}

/** 同 updateDeviceQuota 的乐观锁模式(±1s 窗口),列为 status(封禁/解封) */
async function updateDeviceStatus(db, androidId, status, expectedUpdatedAt) {
    const win = lockWindow(expectedUpdatedAt);
    if (!win) return null;
    const { data: rows, error } = await db.from('devices')
        .update({ status, updated_at: new Date().toISOString() })
        .eq('android_id', androidId)
        .gte('updated_at', win.from)
        .lte('updated_at', win.to)
        .select('status, updated_at');
    if (error) throw error;
    if (!rows || rows.length === 0) return null;
    return { status: rows[0].status, updated_at: rows[0].updated_at };
}

async function insertQuotaChange(db, { androidId, changeAmount, reason, balanceAfter, metadata }) {
    const { error } = await db.from('quota_changes').insert({
        android_id: androidId, change_amount: changeAmount, reason,
        balance_after: balanceAfter, metadata: metadata ? JSON.stringify(metadata) : null,
    });
    if (error) throw error;
}

/**
 * 踢下线:撤销该设备全部未撤销 JWT,返回撤销数(representation 命中行数)。
 */
async function revokeDeviceTokens(db, androidId) {
    const { raw, error } = await db.from('device_jwts')
        .update({ revoked_at: new Date().toISOString() })
        .eq('android_id', androidId).is('revoked_at', null);
    if (error) throw error;
    return (raw && raw.affectedRows) ?? 0;
}

// ---------- feedback(直查 PG,规格 §3.3) ----------

async function listFeedback(db, { status = '', kind = '', page = 1, pageSize = 20 }) {
    const { limit, offset } = pageClause({ page, pageSize });
    const filters = { status, kind };
    const apply = (q) => {
        if (status) q = q.eq('status', status);
        if (kind) q = q.eq('kind', kind);
        return q;
    };
    const { data: items, error } = await apply(
        db.from('feedback_reports')
            .select('id, device_id, kind, category, title, app_version, platform, device_model, log_count, status, created_at'),
    ).order('created_at', { ascending: false }).limit(limit).offset(offset);
    if (error) throw error;
    const { data: counted, error: cerr } = await apply(
        db.from('feedback_reports').select('id'),
    ).countOnly();
    if (cerr) throw cerr;
    return { items, total: Number((counted && counted[0] && counted[0].total) ?? 0) };
}

async function getFeedback(db, id) {
    const { data, error } = await db.from('feedback_reports')
        .select('id, device_id, kind, category, title, description, steps, contact, app_version, platform, device_model, log_count, status, created_at')
        .eq('id', Number(id)).single();
    if (error && error.code !== 'NOT_FOUND') throw error;
    return data;
}

async function listFeedbackLogs(db, reportId) {
    const { data, error } = await db.from('feedback_logs')
        .select('seq, ts, level, category, message, stack_trace, tags')
        .eq('report_id', Number(reportId)).order('seq', { ascending: true }).limit(300);
    if (error) throw error;
    return parseJsonCols(data, ['tags']);
}

/**
 * 更新反馈工单状态(open | triaged | closed,落库受 CHECK 约束)。
 * 表无 updated_at,不做乐观锁:状态流转幂等,重复提交同一状态无副作用。
 */
async function updateFeedbackStatus(db, reportId, status) {
    const { data: rows, error } = await db.from('feedback_reports')
        .update({ status })
        .eq('id', Number(reportId))
        .select('id, status');
    if (error) throw error;
    if (!rows || rows.length === 0) return null;   // 报告不存在
    return { id: toNum(rows[0].id), status: rows[0].status };
}

// ---------- overview(§6.1) ----------
// 原实现是一条多子查询聚合 SQL;数据面无聚合端点,拆为:
//   4 个 count(设备总数/封禁/今日新增/开放反馈)+ 1 次 7 天台账分页拉取(JS 汇总)。
// 本环境台账量级极小(百行/周),分页上限 10000 行兜底。

/** 北京时间(容器为 UTC,PG date_trunc 也按 +08 语义)当天 0 点的 ISO */
function beijingDayStartISO(now = new Date()) {
    const sh = new Date(now.getTime() + 8 * 3600 * 1000);
    return new Date(Date.UTC(sh.getUTCFullYear(), sh.getUTCMonth(), sh.getUTCDate())).toISOString();
}

async function countWhere(db: any, table: string, decorate?: any, selectCol: string | null = null) {
    let q = db.from(table).select(selectCol || '*');
    if (decorate) q = decorate(q);
    const { data, error } = await q.countOnly();
    if (error) throw error;
    return Number((data && data[0] && data[0].total) ?? 0);
}

/** 7 天台账分页拉取并汇总(上限 10000 行,超出部分丢弃并计 warn 由调用方感知) */
async function summarizeQuotaChanges7d(db: any) {
    const PAGE = 1000, MAX = 10000;
    const since = new Date(Date.now() - 7 * 24 * 3600 * 1000).toISOString();
    const sums = { granted_7d: 0, consumed_7d: 0, llm_calls_7d: 0, truncated: false };
    let offset = 0;
    for (;;) {
        const { data, error } = await db.from('quota_changes')
            .select('change_amount, reason')
            .gte('created_at', since)
            .order('created_at', { ascending: false })
            .limit(PAGE).offset(offset);
        if (error) throw error;
        for (const r of data || []) {
            const n = toNum(r.change_amount) || 0;
            if (n > 0) sums.granted_7d += n; else sums.consumed_7d += -n;
            if (r.reason === 'llm_call') sums.llm_calls_7d += 1;
        }
        if (!data || data.length < PAGE) break;
        offset += PAGE;
        if (offset >= MAX) { sums.truncated = true; break; }
    }
    return sums;
}

async function overview(db: any) {
    const todayStart = beijingDayStartISO();
    const [devicesTotal, devicesBanned, devicesToday, feedbackOpen, sums] = await Promise.all([
        countWhere(db, 'devices', null),
        countWhere(db, 'devices', (q) => q.eq('status', 'banned')),
        countWhere(db, 'devices', (q) => q.gte('created_at', todayStart)),
        countWhere(db, 'feedback_reports', (q) => q.eq('status', 'open')),
        summarizeQuotaChanges7d(db),
    ]);
    return {
        devices_total: devicesTotal,
        devices_banned: devicesBanned,
        devices_today: devicesToday,
        granted_7d: sums.granted_7d,
        consumed_7d: sums.consumed_7d,
        llm_calls_7d: sums.llm_calls_7d,
        feedback_open: feedbackOpen,
    };
}

// ---------- model_catalog(托管 LLM 模型目录) ----------
//
// 与 llm-proxy/model-catalog.js 的 env JSON 一一对应;llm-proxy 30s TTL 读取。
// 唯一性:全表至多一条 is_baseline=TRUE,PG partial unique index
// `uq_model_catalog_one_baseline` 兜底;应用层两步 UPDATE(先清后置)避开多语句
// 事务不可靠的限制(AUDIT_BEFORE_CHANGE 同源)。

const MODEL_CATALOG_COLS = 'id, display_name, short_name, ratio, description, enabled, is_baseline, updated_at';

function _normalizeModelRow(row) {
    if (!row) return row;
    return {
        ...row,
        ratio: toNum(row.ratio),
        enabled: toBool(row.enabled),
        is_baseline: toBool(row.is_baseline),
    };
}

async function listModelCatalog(db) {
    const { data, error } = await db.from('model_catalog')
        .select(MODEL_CATALOG_COLS)
        .order('ratio', { ascending: true });
    if (error) throw error;
    return (data || []).map(_normalizeModelRow);
}

async function getModelCatalogEntry(db, id) {
    const { data, error } = await db.from('model_catalog')
        .select(MODEL_CATALOG_COLS)
        .eq('id', id).single();
    if (error) {
        if (error.code === 'NOT_FOUND') return null;
        throw error;
    }
    return _normalizeModelRow(data);
}

async function insertModelCatalogEntry(db, entry) {
    const now = new Date().toISOString();
    const { data, error } = await db.from('model_catalog')
        .insert({
            id: entry.id,
            display_name: entry.display_name,
            short_name: entry.short_name == null ? null : entry.short_name,
            ratio: entry.ratio,
            description: entry.description == null ? null : entry.description,
            enabled: entry.enabled !== false,
            is_baseline: !!entry.is_baseline,
            updated_at: now,
        })
        .select(MODEL_CATALOG_COLS)
        .single();
    if (error) throw error;
    return _normalizeModelRow(data);
}

async function updateModelCatalogEntry(db, id, patch) {
    const now = new Date().toISOString();
    const set: any = { updated_at: now };
    if (patch.display_name !== undefined) set.display_name = patch.display_name;
    if (patch.short_name !== undefined) set.short_name = patch.short_name;
    if (patch.ratio !== undefined) set.ratio = patch.ratio;
    if (patch.description !== undefined) set.description = patch.description;
    if (patch.enabled !== undefined) set.enabled = !!patch.enabled;
    // is_baseline 由 fn 层两步控制(clearAllModelCatalogBaselines + setModelCatalogBaseline),
    // 本函数只处理其余字段,避免重复调用方遗漏 baseline 翻转时的两步约束。
    const { data, error } = await db.from('model_catalog')
        .update(set)
        .eq('id', id)
        .select(MODEL_CATALOG_COLS)
        .single();
    if (error) {
        if (error.code === 'NOT_FOUND') return null;
        throw error;
    }
    return _normalizeModelRow(data);
}

async function clearAllModelCatalogBaselines(db) {
    const { error } = await db.from('model_catalog')
        .update({ is_baseline: false, updated_at: new Date().toISOString() })
        .eq('is_baseline', true);
    if (error) throw error;
}

async function setModelCatalogBaseline(db, id) {
    const { data, error } = await db.from('model_catalog')
        .update({ is_baseline: true, updated_at: new Date().toISOString() })
        .eq('id', id)
        .select('id').single();
    if (error) {
        if (error.code === 'NOT_FOUND') return null;
        throw error;
    }
    return data;
}

async function deleteModelCatalogEntry(db, id) {
    const { data, error } = await db.from('model_catalog')
        .delete()
        .eq('id', id)
        .select('id').single();
    if (error) {
        if (error.code === 'NOT_FOUND') return null;
        throw error;
    }
    return data;
}

async function upsertModelCatalogEntry(db, entry) {
    const existing = await getModelCatalogEntry(db, entry.id);
    if (!existing) return await insertModelCatalogEntry(db, entry);
    return await updateModelCatalogEntry(db, entry.id, entry);
}

async function listModelCatalogIds(db) {
    const { data } = await db.from('model_catalog').select('id');
    return (data || []).map(r => r.id);
}

async function deleteModelCatalogEntriesNotIn(db, keepIds) {
    const all = await listModelCatalogIds(db);
    const keep = new Set(keepIds);
    for (const id of all) {
        if (keep.has(id)) continue;
        await deleteModelCatalogEntry(db, id);
    }
}

export {
    AUDIT_BEFORE_CHANGE, toNum, toBool,
    getAdmin, recordPasswordFailure, recordTotpFailure, lockAdmin, clearAuthFailures,
    updateAdminPassword, setTotpSecret, enableTotp,
    replaceBackupCodes, listUnusedBackupCodes, consumeBackupCode,
    getRefreshTokenByHash, insertRefreshToken, revokeRefreshTokenById, revokeRefreshFamily,
    insertAudit, listAudit,
    listDevices, getDevice, listQuotaChanges, countActiveJwts,
    updateDeviceQuota, updateDeviceStatus, insertQuotaChange, revokeDeviceTokens,
    listFeedback, getFeedback, listFeedbackLogs, updateFeedbackStatus,
    overview,
    listModelCatalog, getModelCatalogEntry, insertModelCatalogEntry, updateModelCatalogEntry,
    clearAllModelCatalogBaselines, setModelCatalogBaseline,
    deleteModelCatalogEntry, upsertModelCatalogEntry, listModelCatalogIds,
    deleteModelCatalogEntriesNotIn,
};
