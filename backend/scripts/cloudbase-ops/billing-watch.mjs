#!/usr/bin/env node
/**
 * 计费巡检:轮询后端 /healthz 的 billing 计数,consume_failed 增长即告警。
 *
 * 配套链路:quota.ts 计数(LLM 请求的扣费失败/记账失败) → /healthz 暴露
 * → 本脚本轮询。适合挂在 cron / uptime 监控上:
 *   exit 0 = 健康;exit 2 = 发现新的扣费失败;exit 1 = 探活失败。
 *
 * 用法:
 *   node scripts/cloudbase-ops/billing-watch.mjs [--interval 60] [--base <healthz地址>] [--once]
 *
 * 默认地址是云托管内部域名(自定义域名 whimread.dazhi.site 不路由 /healthz):
 *   https://whimread-backend-311841-12-1256733196.sh.run.tcloudbase.com/healthz
 *
 * cron 示例(每 10 分钟):
 *   *\/10 * * * * node scripts/cloudbase-ops/billing-watch.mjs --once || echo "计费告警"
 */
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const ROOT = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '../..');
const DEFAULT_BASE = 'https://whimread-backend-311841-12-1256733196.sh.run.tcloudbase.com/healthz';

const args = process.argv.slice(2);
const argOf = (name, dflt) => {
  const i = args.indexOf(name);
  return i >= 0 && i + 1 < args.length ? args[i + 1] : dflt;
};
const hasFlag = (name) => args.includes(name);
const BASE = argOf('--base', DEFAULT_BASE);
const INTERVAL_S = parseInt(argOf('--interval', '60'), 10);
const ONCE = hasFlag('--once');

let lastFailed = null;

function fmtBilling(b) {
  return `ok=${b.consume_ok} failed=${b.consume_failed} last=${b.last_failure_reason || '-'}@${b.last_failure_at || '-'} status=${b.status}`;
}

async function check() {
  const t0 = Date.now();
  let res;
  try {
    res = await fetch(BASE, { signal: AbortSignal.timeout(15000) });
  } catch (e) {
    return { verdict: 'unreachable', detail: `探活失败: ${e.message}` };
  }
  if (!res.ok) return { verdict: 'unreachable', detail: `HTTP ${res.status}` };
  let body;
  try { body = await res.json(); } catch { return { verdict: 'unreachable', detail: '非 JSON 响应' }; }
  const b = body.billing;
  if (!b || typeof b.consume_failed !== 'number') {
    return { verdict: 'unreachable', detail: 'healthz 缺 billing 字段(旧版本未升级?)' };
  }
  const ms = Date.now() - t0;
  if (lastFailed === null) {
    lastFailed = b.consume_failed;
    return { verdict: 'ok', detail: `基线: ${fmtBilling(b)} (${ms}ms)` };
  }
  if (b.consume_failed > lastFailed) {
    const delta = b.consume_failed - lastFailed;
    lastFailed = b.consume_failed;
    return { verdict: 'alert', detail: `新增 ${delta} 次扣费失败! ${fmtBilling(b)}` };
  }
  lastFailed = b.consume_failed;
  return { verdict: 'ok', detail: `${fmtBilling(b)} (${ms}ms)` };
}

function report(v) {
  const ts = new Date().toISOString().replace('T', ' ').slice(0, 19);
  if (v.verdict === 'ok') console.log(`[${ts}] ✅ ${v.detail}`);
  else if (v.verdict === 'alert') console.log(`[${ts}] 🔔 告警: ${v.detail}`);
  else console.log(`[${ts}] ❌ ${v.detail}`);
}

for (;;) {
  const v = await check();
  report(v);
  if (ONCE) process.exit(v.verdict === 'ok' ? 0 : v.verdict === 'alert' ? 2 : 1);
  await new Promise((r) => setTimeout(r, INTERVAL_S * 1000));
}
