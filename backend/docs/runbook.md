## 管理后台(admin-console)runbook

> **2026-09-09 起:本仓 = Whimread 全部后端(admin-console + 用户面四函数
> device-auth / app-release / llm-proxy / feedback)。数据库迁移命令用
> `node scripts/cloudbase/apply-migration.mjs`(迁移文件在 `cloudbase/migrations/`)。**

**形态**:云函数 `admin-console`(API `/admin/api/*`)+ 静态托管 SPA(`/admin/`),
单管理员,密码 + TOTP 双因素。规格见 `docs/specs/2026-09-09-admin-console-design.md`。

### 首次开通
1. `.env` 填 `ADMIN_JWT_SECRET` / `ADMIN_WEB_ORIGINS`(参照 `.env.example`)
2. `node scripts/seed-admin.mjs admin` → 控制台执行 SQL(初始密码只打印一次)
3. `./scripts/deploy.sh dev`(本仓,含 sync-common)
4. HTTP 访问服务绑定路由:`/admin/api` → 函数 `admin-console`
5. `./scripts/deploy-admin.sh dev`
6. 登录 `<静态域名>/admin/` 完成改密 + TOTP 绑定(备用码立即保存)
7. Star 兑换:novel_builder 仓 deploy.sh 已注入 `GITHUB_STAR_REPO`/`GITHUB_TOKEN`/`STAR_REDEEM_AMOUNT`
   (任务 20 步骤 2);存量函数立即生效用 `tcb fn config update device-auth --env '{…}'`

### 应急
| 场景 | 处置 |
|---|---|
| TOTP 设备 + 备用码全丢 | `node scripts/reset-admin-totp.mjs admin` → 控制台执行 → 重新绑定 |
| 疑似密钥泄露 | 换 `ADMIN_JWT_SECRET`(须 base64url 字符集,见 .env.example 生成命令):`tcb fn config update admin-console --env '{…}'` + 改密(must_change 重置),所有会话即时失效 |
| 账号锁定 15min | 等待,或控制台执行 `UPDATE admins SET locked_until = NULL, failed_attempts = 0 WHERE username = '<用户名>';` |
| 静态域名更换 | 同步更新 `ADMIN_WEB_ORIGINS` + 重跑 `deploy-admin.sh`(VITE_API_BASE 同源不变) |

### 已知取舍(实现期记录)
- 【任务 1 探针结论】`ExecutePGSql` 多语句事务性 = **事务性**(probe 计数=0);但 Builder 逐语句调用,故审计策略 `AUDIT_BEFORE_CHANGE` = **true**(先审计后变更,尝试即留痕)
- 【任务 20 步骤 8 / 2026-09-10 已部署】路由归属:两条都挂在 `whimread.dazhi.site`(该域名实际绑定在 HTTP 访问服务,非静态托管)——`/admin/api` → SCF admin-console(透传关闭)、`/admin` → STATIC_STORE(透传开启,SPA 在托管 `/admin/` 子目录)。同源成立,`ADMIN_WEB_ORIGINS=https://whimread.dazhi.site`
- 【部署备注 2026-09-10】本次经 MCP 通道部署(函数/配置/路由/托管/匿名放通);`scripts/deploy*.sh` 需 tcb CLI 登录,作为后续改版的更新通道。另:ExecutePGSql 对 PG boolean 列返回字符串 "true"/"false",repo.js 已在读取边界归一(repo.js toBool)
- 【构建陷阱 2026-09-10】Windows Git Bash 下 `VITE_API_BASE=/admin/api npm run build` 会被 MSYS 路径转换改写成 `D:/<Git安装根>/admin/api` 烘焙进产物,浏览器把 `D:/...` 解析为 file:// 导致所有 API 请求静默失败(现象:DevTools 里请求 URL 是 file:///…)。deploy-admin.sh 已内置 `MSYS_NO_PATHCONV=1`;手动构建时务必带上
- 【关键平台事实 2026-09-10】ExecutePGSql 对 `UPDATE/DELETE … RETURNING` **不返回 Rows**(仅 AffectedRows)——写语句命中判定必须用 `raw.affectedRows`,需要新值时回读 SELECT。repo.js / device-auth 已全部按此修复;新增代码严禁依赖写语句的 RETURNING 行。设备注册完整性:ATTESTATION_ENFORCE=off|mark|enforce 三模式(dev 默认 mark:伪造链可注册但 0 额度),切 enforce 用 `tcb fn config update device-auth --env '{…,"ATTESTATION_ENFORCE":"enforce"}'`
- redeem 并发同账号兑换:余额多发概率 ≈ 同账号同实例并发窗口,接受;严格串行化需 DB 端函数,暂不引入
- access/refresh token 存 localStorage:XSS 残余风险,单管理员内部工具接受(规格 §12.5)

### 冒烟清单(每次改版后过一遍)
见「任务 22」清单,固定维护于本节:登录三段式 → 设备搜索/调额 → 审计可见 → redeem → 反馈详情 → 退出。
