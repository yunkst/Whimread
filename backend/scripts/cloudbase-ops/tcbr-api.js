/**
 * CloudBase 云托管运维脚本:用 tcb CLI 的登录态临时密钥直接调管理 API
 * (TC3-HMAC-SHA256 签名,替代已不可用的 MCP 通道)
 *
 * 端点(2026-09-12 经 MITM 抓包确认):
 *   云托管: host=tcbr.tencentcloudapi.com  service=tcbr  version=2022-02-17
 *     常用 action: DescribeCloudRunServerDetail / UpdateCloudRunServerConfig
 *   网关/环境类 action 在 tcb 服务(version 2018-06-08)下:
 *     DescribeHTTPServiceRoute / ModifyHTTPServiceRoute
 *     (用环境变量切换: TCB_API_HOST=tcb.tencentcloudapi.com TCB_API_SERVICE=tcb
 *                      TCB_API_VERSION=2018-06-08)
 *
 * 用法:
 *   node tcbr-api.js <Action> [payload.json]        # 原始调用
 *   node tcbr-api.js inject-env <envId> <server> <env.json>
 *                                                   # 合并注入环境变量(describe→merge→update)
 *
 * 凭据:读 ~/.config/.cloudbase/auth.json(tcb login 产物);
 *       过期时先跑任意 tcb 命令刷新。密钥仅本地读取,不落日志。
 */

const crypto = require("crypto");
const https = require("https");
const fs = require("fs");
const os = require("os");
const path = require("path");

const HOST = process.env.TCB_API_HOST || "tcbr.tencentcloudapi.com";
const SERVICE = process.env.TCB_API_SERVICE || "tcbr";
const VERSION = process.env.TCB_API_VERSION || "2022-02-17";
const REGION = process.env.TCB_API_REGION || "ap-shanghai";

function loadCredential() {
  const p = path.join(os.homedir(), ".config", ".cloudbase", "auth.json");
  const cred = JSON.parse(fs.readFileSync(p, "utf8")).credential;
  let expMs = Number(cred.tmpExpired) || 0;
  if (expMs < 1e12) expMs *= 1000;
  if (expMs < Date.now()) {
    console.error("临时密钥已过期,请先运行任意 tcb 命令刷新登录态后重试");
    process.exit(2);
  }
  return cred;
}

function sha256Hex(buf) {
  return crypto.createHash("sha256").update(buf).digest("hex");
}

function hmac(key, msg) {
  return crypto.createHmac("sha256", key).update(msg).digest();
}

function buildRequest(action, payload) {
  const cred = loadCredential();
  const body = JSON.stringify(payload || {});
  const ts = Math.floor(Date.now() / 1000);
  const date = new Date(ts * 1000).toISOString().slice(0, 10);

  // 规范头与 CLI 实测一致:只签 content-type;host
  const canonicalHeaders = "content-type:application/json" + "\n" + `host:${HOST}` + "\n";
  const canonicalRequest = [
    "POST",
    "/",
    "",
    canonicalHeaders,
    "content-type;host",
    sha256Hex(body),
  ].join("\n");

  const stringToSign = [
    "TC3-HMAC-SHA256",
    ts,
    `${date}/${SERVICE}/tc3_request`,
    sha256Hex(canonicalRequest),
  ].join("\n");

  const kDate = hmac(`TC3${cred.tmpSecretKey}`, date);
  const kService = hmac(kDate, SERVICE);
  const kSigning = hmac(kService, "tc3_request");
  const signature = crypto
    .createHmac("sha256", kSigning)
    .update(stringToSign)
    .digest("hex");

  const headers = {
    host: HOST,
    "content-type": "application/json",
    "content-length": String(Buffer.byteLength(body)),
    "x-tc-action": action,
    "x-tc-version": VERSION,
    "x-tc-region": REGION,
    "x-tc-timestamp": String(ts),
    "x-tc-token": cred.tmpToken,
    authorization: `TC3-HMAC-SHA256 Credential=${cred.tmpSecretId}/${date}/${SERVICE}/tc3_request, SignedHeaders=content-type;host, Signature=${signature}`,
  };

  return { headers, body };
}

function parseResponse(buf) {
  // https.request 的 response 事件已剥离头部,body 即纯 JSON
  const s = buf.toString("utf8");
  try {
    const parsed = JSON.parse(s);
    if (parsed.Response && parsed.Response.Error) {
      throw new Error(JSON.stringify(parsed.Response.Error));
    }
    return parsed.Response || parsed;
  } catch (e) {
    if (String(e.message).startsWith("{") || /Response/.test(String(e.message))) throw e;
    throw new Error("非 JSON 响应: " + s.slice(0, 300));
  }
}

function callTcbr(action, payload) {
  const { headers, body } = buildRequest(action, payload);
  return new Promise((resolve, reject) => {
    const req = https.request(
      { hostname: HOST, path: "/", method: "POST", headers },
      (res) => {
        const chunks = [];
        res.on("data", (c) => chunks.push(c));
        res.on("end", () => {
          try {
            resolve(parseResponse(Buffer.concat(chunks)));
          } catch (e) {
            reject(e);
          }
        });
      }
    );
    req.on("error", reject);
    req.write(body);
    req.end();
  });
}

/**
 * 通用环境变量合并注入:envUpdates = { KEY: VALUE, ... }
 * describe 当前 EnvParams → 合并(新值覆盖)→ UpdateCloudRunServerConfig
 */
async function injectEnv(envId, serverName, envUpdates) {
  const desc = await callTcbr("DescribeCloudRunServerDetail", {
    EnvId: envId,
    ServerName: serverName,
  });
  const cfg = desc.ServerConfig;
  if (!cfg)
    throw new Error(
      "DescribeCloudRunServerDetail 未返回 ServerConfig: " + JSON.stringify(desc).slice(0, 300)
    );

  const envParams = JSON.parse(cfg.EnvParams || "{}");
  const keys = Object.keys(envUpdates);
  for (const k of keys) envParams[k] = envUpdates[k];
  console.log(
    "合并后环境变量键:",
    Object.keys(envParams).join(", "),
    "| 本次注入:",
    keys.join(", ")
  );

  const serverBaseConfig = {
    EnvId: envId,
    ServerName: serverName,
    OpenAccessTypes: cfg.OpenAccessTypes,
    Cpu: cfg.Cpu,
    Mem: cfg.Mem,
    MinNum: cfg.MinNum,
    MaxNum: cfg.MaxNum,
    PolicyDetails: cfg.PolicyDetails,
    CustomLogs: cfg.CustomLogs,
    EnvParams: JSON.stringify(envParams),
    InitialDelaySeconds: 2,
    Port: cfg.Port,
    HasDockerfile: true,
    Dockerfile: cfg.Dockerfile || "Dockerfile",
    BuildDir: cfg.BuildDir || ".",
  };
  const res = await callTcbr("UpdateCloudRunServerConfig", {
    EnvId: envId,
    ServerBaseConfig: serverBaseConfig,
  });
  console.log("UpdateCloudRunServerConfig 成功, RequestId:", res.RequestId);
}

async function main() {
  const [, , cmd, ...args] = process.argv;
  if (cmd === "inject-env") {
    const [envId, serverName, envJsonFile] = args;
    if (!envId || !serverName || !envJsonFile) {
      console.log("用法: node tcbr-api.js inject-env <envId> <serverName> <env.json>");
      process.exit(1);
    }
    await injectEnv(envId, serverName, JSON.parse(fs.readFileSync(envJsonFile, "utf8")));
  } else if (cmd) {
    const payload = args[0] ? JSON.parse(fs.readFileSync(args[0], "utf8")) : {};
    const res = await callTcbr(cmd, payload);
    console.log(JSON.stringify(res, null, 2));
  } else {
    console.log(
      "用法: node tcbr-api.js <Action> [payload.json] | inject-env <envId> <serverName> <env.json>"
    );
  }
}

main().catch((e) => {
  console.error("失败:", e.message);
  process.exit(1);
});
