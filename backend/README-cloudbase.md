# Whimread CloudBase 后端

> v2-minimal 范围:A 设备鉴权 + B APP 版本发布 + LLM 代理 + C 管理后台 + D 反馈/日志(冻结备份 / 文生图 / 图生视频)
>
> ⚠️ **当前线上拓扑:仅 1 个 CloudBase 环境 + 1 个后端服务**。
> 环境 `whimread-dev`(`whimread-dev-d0gm4oi0z3099082d`,ap-shanghai)里的
> `whimread-backend` 就是唯一的后端,也是线上环境——没有 staging / prod,
> 用户设备、额度、反馈、发布数据全在这一个环境里。详见「当前环境」。

## 架构(2026-09-12 起单容器)

```
Flutter App (Dio + 设备 JWT)
       │
       │ /api/v1/devices/*  /v1/chat/completions  /api/v1/app/*  /api/v1/feedback/*  /admin/api/*
       ▼
CloudBase HTTP 网关(8 条路由,全部指向同一个 CloudRun 容器,开启路径透传)
       │
       ▼
whimread-backend(Fastify 单容器)
  ├─ routes.js    按前缀挂载 5 个业务模块(device-auth / admin-console /
  │               app-release / feedback / llm-proxy)
  ├─ common/      共享层(rdb/rest 数据面 db / jwt / errors / logger / quota / cos-admin)
  ├─ llm-proxy/   真流式 SSE 转发(reply.hijack 接管原生 req/res)
  └─ device-auth/ admin-console/ app-release/ feedback/   各自 fn.js + lib/
       │
       ▼ rdb/rest(TCB_API_KEY 数据面)
  CloudBase PostgreSQL(devices / device_jwts / quota_changes / device_challenges /
                       admins / admin_audit_logs / admin_refresh_tokens /
                       admin_backup_codes / app_releases / app_release_files /
                       feedback_reports / feedback_logs)
```

> **演进记录**:
> - 2026-09-08~10:后端是 5 个 Event Function(已删除,见 git 历史)
> - 2026-09-10:llm-proxy 先行迁云托管(100KB 请求体上限)
> - 2026-09-12 上午:其余 4 个函数也各迁一个云托管服务(1:1 对应)
> - 2026-09-12 下午:**5 个云托管服务收敛成 1 个 Fastify 单容器**(whimread-backend),
>   动机:单人运维只养一个实例、公共代码只有一份、MinNum=1 一个实例兜底全部端点。
>   网关全部路由开启 `EnablePathTransmission=true`,路径原样透传给 Fastify。

## 目录结构

```
cloudrun/
└── whimread-backend/              # 唯一的后端服务(Fastify 单容器)
    ├── server.js                  # Fastify 入口(body 捕获 / 健康检查 / 优雅停机)
    ├── routes.js                  # 前缀挂载 5 个业务模块 + llm-proxy hijack
    ├── event-bridge.js            # Fastify request ↔ 云函数 event 形状桥接
    ├── common/                    # 共享层(db / sql-executor / jwt / errors / logger / quota / cos-admin / tcb-admin)
    ├── device-auth/               # fn.js + lib/(attestation / github / rate-limit)
    ├── admin-console/             # fn.js + lib/(auth / repo / session / totp / password / http)
    ├── app-release/               # fn.js(latest / publish / init / chunk / finalize)
    ├── feedback/                  # fn.js + lib/validate
    ├── llm-proxy/                 # index.js(handleRequest 真流式) + model-catalog + sse-parser
    └── __tests__/                 # 69 个单测(业务契约 + Fastify 路由挂载,app.inject)
cloudbase/migrations/              # PG schema 迁移文件
scripts/cloudbase-ops/             # 运维工具(tcbr-api TC3 自签 / merge-env / switch-routes / e2e-backend)
```

## 快速开始

### 1. 前置条件

```bash
# 安装 CloudBase CLI
npm install -g @cloudbase/cli

# 登录(扫码或 device code)
tcb login

# 创建 dev 环境
tcb env create --alias whimread-dev --package baas_personal --postgresql --yes
```

### 2. 配置环境变量

```bash
cp .env.example .env
# 填入:环境 EnvId(当前只有 dev 一个环境)、JWT 公私钥(llm-proxy 用 RSA;admin-console 用 HS256
# ADMIN_JWT_SECRET)、LLM_API_KEY、TCB_API_KEY(服务端 API Key,数据面 rdb/rest 用)
# 发布链路还要: PUBLISH_API_TOKEN / STORAGE_BUCKET / COS_SECRETID / COS_SECRETKEY
vim .env
```

### 3. 应用 PG migrations

```bash
./scripts/cloudbase/migrate.sh dev
# 文件:cloudbase/migrations/2026*.sql
```

### 4. 部署单容器服务

```bash
# Dockerfile 的 COPY 路径(contracts/、cloudrun/whimread-backend/)要求
# 构建上下文为仓库根布局。CLI 的 --source 即构建上下文,直接指服务目录会
# 打出服务目录布局的包导致 COPY contracts/ 失败(部署记录 020/021 的事故),
# 必须先组装根布局暂存目录(与部署记录 019 一致):

STAGE=/tmp/wb-deploy
rm -rf "$STAGE" && mkdir -p "$STAGE/cloudrun/whimread-backend"
cp package.json package-lock.json "$STAGE/"
cp -r contracts "$STAGE/contracts"
rm -rf "$STAGE/contracts/node_modules" "$STAGE/contracts/dist"
cp -r cloudrun/whimread-backend/. "$STAGE/cloudrun/whimread-backend/"
rm -rf "$STAGE/cloudrun/whimread-backend/node_modules" "$STAGE/cloudrun/whimread-backend/dist"
cp cloudrun/whimread-backend/Dockerfile "$STAGE/Dockerfile"        # 构建管道从包根找 Dockerfile
cp cloudrun/whimread-backend/.dockerignore "$STAGE/.dockerignore"

# 构建并推送镜像 + 创建/更新版本
tcb cloudrun deploy --yes \
  -e whimread-dev-d0gm4oi0z3099082d \
  -s whimread-backend \
  --source "$STAGE" \
  --port 3000 \
  --force --wait

# 环境变量日常在 CloudBase 控制台 whimread-backend「服务设置」里维护;
# 首次发布需先手动填 TCB_API_KEY。批量重注入用 tcbr-api.js inject-env
# (merge-env.js 是从 5 个老云托管服务合并 env 的迁移期一次性工具,
#  老服务已删除,仅存档,现在跑不了)
node scripts/cloudbase-ops/tcbr-api.js inject-env <envId> whimread-backend <env.json>

# 设置最小实例数(可选,生产推荐 MinNum=1 避免冷启动)
# tcbr-api.js 当前仅支持注入 env;MinNum 改用直接 UpdateCloudRunServerConfig

# 网关全部路由指向 whimread-backend(8 条统一切流,开启 EnablePathTransmission)
node scripts/cloudbase-ops/switch-routes-single.js
```

### 5. 验证

```bash
# 健康检查(默认域名)
curl https://whimread-backend-311841-12-1256733196.sh.run.tcloudbase.com/healthz

# 生产域名 E2E(node 跑全套业务端点)
node scripts/cloudbase-ops/e2e-backend.js

# 看服务日志
tcb cloudrun logs process -e whimread-dev-d0gm4oi0z3099082d --run-id <RunId>
```

## 关键设计

| 维度 | 决策 |
|---|---|
| 数据库 | CloudBase PostgreSQL(PG 模式,12 张表) |
| 运行时 | CloudRun 容器(Fastify 5 + node:http) |
| 路由架构 | 单容器多前缀挂载(`/api/v1/devices/*` 等 7 条 event 形状路径 + `/v1/*` hijack 给 llm-proxy) |
| 鉴权(设备) | RS256 JWT,30 天,DEVICE_JWT_PRIVATE_KEY 签发 + DEVICE_JWT_PUBLIC_KEY 校验 |
| 鉴权(管理员) | HS256 JWT,2h access + 7d refresh(轮换 + 复用检测) |
| 数据面 | rdb/rest(默认,服务端 API Key 映射 service_role)/ PG_CONNECTION_STRING(可选直连) |
| COS 凭据 | 可选静态密钥,只发布链路 init/chunk/finalize 需要 |
| 配额扣减 | 1 额度 = 1000 tokens(`Math.ceil(tokens/1000) × ratio`,最少扣 1) |
| 部署 | 1 个容器 / 1 个环境 / MinNum=1(单实例兜底,既是开发也是线上) |
| 优雅停机 | SIGTERM → server.close → closeDb(防在途请求被掐断) |
| 单元测试 | 69/69(node:test + app.inject) |

## 端点清单

| 方法 | 路径 | 鉴权 | 服务 | 描述 |
|---|---|---|---|---|
| POST | `/api/v1/devices/challenge` | ❌ | device-auth | 申请一次性 nonce |
| POST | `/api/v1/devices/register` | ❌ | device-auth | 提交 attestation,获取 JWT |
| GET | `/api/v1/devices/me` | ✅ | device-auth | 查询当前设备额度 |
| POST | `/api/v1/devices/star/redeem` | ✅ | device-auth | GitHub Star 兑换额度 |
| GET | `/api/v1/app/releases/latest` | ❌ | app-release | APP 最新版本 |
| POST | `/api/admin/app/releases/publish` | X-API-TOKEN | app-release | 发布新版本 |
| POST | `/api/admin/app/releases/init` | X-API-TOKEN | app-release | 分片上传 init |
| POST | `/api/admin/app/releases/chunk` | X-API-TOKEN | app-release | 分片上传 chunk |
| POST | `/api/admin/app/releases/finalize` | X-API-TOKEN | app-release | 分片上传 finalize |
| POST | `/api/v1/feedback/submit` | ✅ | feedback | 用户反馈 |
| POST | `/api/logs/upload` | ✅ | feedback | 批量日志上报 |
| GET | `/api/v1/feedback/list` | X-API-TOKEN | feedback | 管理端列出报告 |
| GET | `/api/v1/feedback/detail` | X-API-TOKEN | feedback | 单条报告详情 |
| GET | `/api/v1/feedback/logs` | X-API-TOKEN | feedback | 按 device_id 拉流式日志 |
| POST | `/admin/api/auth/login` | ❌ | admin-console | 管理员登录 |
| POST | `/admin/api/auth/totp/*` | login_token | admin-console | TOTP 三段式 |
| POST | `/admin/api/auth/refresh` | ❌ | admin-console | 刷新 access token |
| GET | `/admin/api/overview` | access JWT | admin-console | 仪表盘汇总 |
| GET | `/admin/api/devices` | access JWT | admin-console | 设备列表(分页/搜索) |
| GET | `/admin/api/devices/{id}` | access JWT | admin-console | 设备详情 |
| POST | `/admin/api/devices/{id}/quota` | access JWT | admin-console | 充值/重置额度 |
| POST | `/admin/api/devices/{id}/status` | access JWT | admin-console | 封禁/解封 |
| POST | `/admin/api/devices/{id}/revoke-tokens` | access JWT | admin-console | 踢下线 |
| GET | `/admin/api/audit` | access JWT | admin-console | 审计日志 |
| GET | `/admin/api/feedback` | access JWT | admin-console | 反馈列表 |
| GET | `/admin/api/feedback/{id}` | access JWT | admin-console | 反馈详情 |
| POST | `/v1/chat/completions` | ✅ | llm-proxy | OpenAI 兼容 LLM 转发 |

## 当前环境

| 环境 | 用途 | Plan | EnvId |
|---|---|---|---|
| `whimread-dev` | **既是开发环境,也是线上环境**;用户设备、额度、反馈、APP 版本数据全在这里 | `baas_personal`(免费层,3000 资源点/月) | `whimread-dev-d0gm4oi0z3099082d` |

> 没有 staging / prod。`scripts/deploy.sh`、`scripts/deploy-admin.sh` 等脚本里的
> `dev|staging|prod` 三档只是预留扩展能力,`.env.example` 里
> `TCB_ENV_ID_STAGING` / `TCB_ENV_ID_PROD` 留空——别误填其他环境的 EnvId,
> 否则会污染线上数据或把代码部署到一个不存在的环境。
>
> 后续真要拆环境,先在 CloudBase 控制台创建新环境并开通 PG,再把 `whimread-backend`
> 镜像部署过去;届时 `.env.example` 与本节表格同步补一行。

## 故障排查

### 服务返回 500

```bash
# ⚠️ 实测(2026-10-07):cloudrun logs process 只返回「部署事件」5 行,
# 拿不到容器运行日志(stdout)。容器运行日志目前只能在 CloudBase 控制台
# 「云托管 → whimread-backend → 日志」页看;服务未配 CLS 投递
# (ServerConfig.LogTopicId 为空),无 API 检索通道。
tcb cloudrun record list -e $ENV_ID -s whimread-backend   # 部署记录/RunId
tcb cloudrun logs process -e $ENV_ID --run-id <RunId>     # 仅部署事件
```

### 计费可观测与对账

LLM 计费的失败在进程内计数并经 `/healthz` 暴露(注意:自定义域名不路由
`/healthz`,用云托管内部域名):

```bash
curl https://whimread-backend-311841-12-1256733196.sh.run.tcloudbase.com/healthz
# → {"ok":true,"billing":{"consume_ok":N,"consume_failed":M,
#    "last_failure_reason":"UPDATE_FAILED|LEDGER_INSERT_FAILED|…",
#    "last_failure_at":"…","status":"ok|degraded"}}
```

两个配套脚本(挂在 cron / 监控上):

```bash
# 逐设备对账:devices 余额 vs quota_changes 台账末笔(硬校验),
# total_consumed 漂移软警告 + 台账时间缺口提示;不一致 exit 1
node scripts/cloudbase-ops/billing-reconcile.mjs --gap-hours 6

# 巡检:轮询 healthz,consume_failed 增长即告警 exit 2(健康 0,探活失败 1)
node scripts/cloudbase-ops/billing-watch.mjs --once
```

扣费失败语义:`consumeQuota` 条件门闸更新(WHERE quota_balance >= cost),
0 行命中 = 并发抢先扣减,按余额不足保守处理;台账 INSERT 失败时**扣费已生效**
(返回 ok + ledger_error 标记),缺口靠计数与对账发现,绝不重试二次扣费。

### JWT 校验失败

检查 `DEVICE_JWT_PUBLIC_KEY`(whimread-backend 容器 env)与签发时的私钥配对。
公私钥都配在 whimread-backend 的服务环境变量里(device-auth/admin-console 模块共用这一个容器);
重生成密钥需要同步更新容器 env 并重新部署 whimread-backend。

### PG / 数据面失败

确认 `TCB_API_KEY` 服务端 key 未被吊销:
```bash
KEY=$(grep ^TCB_API_KEY= .env | cut -d= -f2-)
curl "https://$TCB_ENV_ID.api.tcloudbasegateway.com/v1/rdb/rest/devices?select=android_id&limit=1" \
  -H "Authorization: Bearer $KEY"
```
无凭据(401/INVALID_CREDENTIALS)需到 CloudBase 控制台重新签发 API Key。

### 网关切流回退

`whimread.dazhi.site` 上对应路径的 `UpstreamResourceName` 指向 whimread-backend,
开启 `EnablePathTransmission=true`(路径原样透传,Fastify 前缀挂载依赖这一点)。
云函数期与"5 个 CBR 服务"期的老服务均已删除;真要回退多服务形态,需先按
git 历史重新部署对应服务,再把路由指回去并关闭路径透传。

## 冻结范围(本轮不做)

| 接口 | 路径 | 说明 |
|---|---|---|
| 备份上传/列表/下载/删除 | `/api/backup/*` | 仍走自建后端 |
| 文生图模型列表 | `/api/models` | 冻结 ComfyUI 链路 |
| 文生图提交 | `/api/text2img/generate` | 同上 |
| 文生图拉取 | `/api/text2img/image/{id}` | 同上 |
| 图生视频提交 | `/api/image-to-video/generate` | 同上 |
| 图生视频拉取 | `/api/image-to-video/video/{id}` | 同上 |

详细设计见:`docs/superpowers/specs/2026-09-07-cloudbase-migration-v2-minimal.md`
实施计划:`docs/superpowers/plans/2026-09-07-cloudbase-migration.md`
迁移记录:`docs/superpowers/plans/2026-09-11-functions-to-cloudrun.md`(待写)
