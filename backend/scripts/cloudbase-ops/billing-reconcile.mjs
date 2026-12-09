#!/usr/bin/env node
/**
 * 计费对账:devices 表 vs quota_changes 台账逐设备核对 + 台账时间缺口扫描
 *
 * 背景:2026-10-05 15:06→00:04 扣费写路径静默失败 9 小时(台账零记录、
 * 余额零变动),当时无任何观测手段。本脚本做三件事:
 *   1. 每设备:台账末笔 balance_after == devices.quota_balance(硬校验)
 *   2. 每设备:Σ llm_call 成本 ≈ devices.total_consumed(软校验,历史并发
 *      读改写覆盖会少记,只报告漂移不判失败)
 *   3. 全局:台账相邻记录时间缺口 > 阈值 → 提示(可能对应静默失败窗口)
 *
 * 用法:
 *   node scripts/cloudbase-ops/billing-reconcile.mjs [--days 30] [--gap-hours 6]
 * 环境变量:TCB_ENV_ID / TCB_API_KEY(缺省自动读仓库根 .env)
 * 退出码:0 = 一致;1 = 存在硬性不一致(余额≠台账末笔)
 */
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const ROOT = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '../..');

function loadEnv() {
  const envPath = path.join(ROOT, '.env');
  if (fs.existsSync(envPath)) {
    for (const line of fs.readFileSync(envPath, 'utf8').split(/\r?\n/)) {
      const m = line.match(/^([A-Z_]+)=(.*)$/);
      if (m && !process.env[m[1]]) process.env[m[1]] = m[2];
    }
  }
  // .env 里 TCB_ENV_ID 常为空,只有 _DEV/_STAGING/_PROD 有值;单环境架构回退 DEV
  if (!process.env.TCB_ENV_ID) {
    process.env.TCB_ENV_ID = process.env.TCB_ENV_ID_PROD
      || process.env.TCB_ENV_ID_STAGING || process.env.TCB_ENV_ID_DEV || '';
  }
}
loadEnv();

const ENV_ID = process.env.TCB_ENV_ID;
const KEY = process.env.TCB_API_KEY;
if (!ENV_ID || !KEY) {
  console.error('缺少 TCB_ENV_ID / TCB_API_KEY');
  process.exit(1);
}

const args = process.argv.slice(2);
const argOf = (name, dflt) => {
  const i = args.indexOf(name);
  return i >= 0 && i + 1 < args.length ? args[i + 1] : dflt;
};
const GAP_HOURS = parseFloat(argOf('--gap-hours', '6'));

const BASE = `https://${ENV_ID}.api.tcloudbasegateway.com/v1/rdb/rest`;
const headers = { Authorization: `Bearer ${KEY}` };

async function listAll(table, select, orderCol = 'id') {
  const out = [];
  const pageSize = 500;
  for (let offset = 0; ; offset += pageSize) {
    const url = `${BASE}/${table}?select=${select}&order=${orderCol}.asc&limit=${pageSize}&offset=${offset}`;
    const res = await fetch(url, { headers });
    if (!res.ok) throw new Error(`${table} 查询失败 HTTP ${res.status}: ${(await res.text()).slice(0, 200)}`);
    const rows = await res.json();
    out.push(...rows);
    if (rows.length < pageSize) break;
  }
  return out;
}

async function main() {
  console.log(`# 计费对账 @ ${new Date().toISOString()}`);
  console.log(`环境: ${ENV_ID}\n`);

  const devices = await listAll('devices', 'android_id,quota_balance,total_consumed', 'android_id');
  const ledger = await listAll('quota_changes', 'android_id,change_amount,reason,balance_after,created_at');
  console.log(`设备 ${devices.length} 台,台账 ${ledger.length} 行\n`);

  const byDevice = new Map();
  for (const r of ledger) {
    if (!byDevice.has(r.android_id)) byDevice.set(r.android_id, []);
    byDevice.get(r.android_id).push(r);
  }

  let hardFails = 0;
  for (const d of devices) {
    const rows = byDevice.get(d.android_id) || [];
    if (rows.length === 0) continue; // 只充零花的老设备无台账,跳过
    const last = rows[rows.length - 1];
    const problems = [];

    if (Number(last.balance_after) !== Number(d.quota_balance)) {
      problems.push(`余额不一致: devices=${d.quota_balance} 台账末笔=${last.balance_after} (@${last.created_at})`);
    }
    const llmCost = rows
      .filter((r) => r.reason === 'llm_call')
      .reduce((s, r) => s + (-r.change_amount), 0);
    const drift = Number(d.total_consumed) - llmCost;
    if (drift !== 0) {
      // 软警告:并发读改写覆盖导致 total_consumed 少记(见 quota.ts 头注释)
      console.log(`⚠️  ${d.android_id.slice(0, 8)}… total_consumed 漂移 ${drift > 0 ? '+' : ''}${drift}`
          + ` (表=${d.total_consumed} 台账Σ=${llmCost}) — 历史并发覆盖,不判失败`);
    }

    // 台账时间缺口扫描(该设备相邻两笔间隔过大)
    for (let i = 1; i < rows.length; i++) {
      const dtH = (new Date(rows[i].created_at) - new Date(rows[i - 1].created_at)) / 3600000;
      if (dtH >= GAP_HOURS) {
        console.log(`ℹ️  ${d.android_id.slice(0, 8)}… 台账缺口 ${dtH.toFixed(1)}h: `
            + `${rows[i - 1].created_at} → ${rows[i].created_at} `
            + `(若有同窗口客户端成功调用记录,即静默漏计费证据)`);
      }
    }

    if (problems.length > 0) {
      hardFails++;
      console.log(`❌ ${d.android_id.slice(0, 8)}…`);
      for (const p of problems) console.log(`   ${p}`);
    }
  }
  const noLedger = byDevice.size - [...byDevice.keys()].filter((k) => devices.some((d) => d.android_id === k)).length;
  if (noLedger > 0) console.log(`\nℹ️  ${noLedger} 台设备有台账但 devices 无行(已删设备的历史账)`);

  console.log('');
  if (hardFails > 0) {
    console.log(`❌ 对账失败: ${hardFails} 台设备余额与台账不一致`);
    process.exit(1);
  }
  console.log('✅ 对账通过: 所有设备余额与台账末笔一致');
}

main().catch((e) => {
  console.error(`❌ ${e.message}`);
  process.exit(1);
});
