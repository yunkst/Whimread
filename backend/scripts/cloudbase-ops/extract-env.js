// 从 tcb fn detail --json 输出中提取指定环境变量的值,生成云托管注入用 env.json
// 用法: node extract-env.js <fn-xxx.json> <输出env.json> <KEY1> <KEY2> ...
const fs = require('fs');

const [srcFile, outFile, ...keys] = process.argv.slice(2);
const s = fs.readFileSync(srcFile, 'utf8');

function extract(name) {
  const i = s.indexOf('"' + name + '"');
  if (i < 0) return null;
  const vi = s.indexOf('"Value"', i);
  if (vi < 0) return null;
  const q1 = s.indexOf('"', vi + '"Value"'.length);
  let j = q1 + 1, raw = '';
  while (j < s.length) {
    const ch = s[j];
    if (ch === '\\') { raw += s[j] + s[j + 1]; j += 2; continue; }
    if (ch === '"') break;
    raw += ch; j++;
  }
  try { return JSON.parse('"' + raw + '"'); } catch (e) { return raw; }
}

const dotenv = fs.readFileSync('D:/myspace/whimread-admin/.env', 'utf8');
const line = dotenv.split(/\r?\n/).find((l) => l.startsWith('TCB_API_KEY='));
const out = {
  TCB_ENV_ID: 'whimread-dev-d0gm4oi0z3099082d',
  TCB_API_KEY: line.slice('TCB_API_KEY='.length).replace(/^"|"$/g, '').trim(),
};
for (const k of keys) {
  const v = extract(k);
  if (v == null) { console.error('缺少', k); process.exit(1); }
  out[k] = v;
}
fs.writeFileSync(outFile, JSON.stringify(out, null, 2));
console.log('提取完成, 键:', Object.keys(out).join(','));
