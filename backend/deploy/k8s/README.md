# deploy/k8s — TKE 集群直部清单（kubectl apply，代号 cove）

> 部署目标：c2h4 TKE 集群（APISIX 网关 + cert-manager）。
> **有意不走共享 gitops 仓 / Infisical**：本服务不进公司共享系统，清单只存在于本私有仓；
> 真实密钥只在本机（`secret.yaml` 已 git-ignore）。集群内资源全部使用代号 cove，
> 无任何业务特征词；对外域名与 API 路径不变，客户端零改动。

## 清单结构

| 文件 | 内容 |
|---|---|
| `namespace.yaml` | ns `cove` |
| `db.yaml` | PostgreSQL 18 单实例 + PVC(cbs 10Gi) + Service |
| `core.yaml` | 应用 Deployment(1 副本) + Service(3000)，env 全量来自 `cove-secrets` |
| `web.yaml` | 控制台静态页 Deployment(nginx /admin/) + Service(80) |
| `vpa.yaml` | 资源建议（Off 模式） |
| `certificate.yaml` | cert-manager DNS-01 证书（letsencrypt-prod） |
| `ingress.yaml` | TLS 绑定 + http→https 跳转（host 用占位 dummy-tls-holder.local，防 APISIX 路由冲突） |
| `apisix-route.yaml` | 实际路由：`/admin/api* → core`、`/admin* → web`、`/* → core`；路径原样透传 |
| `secret.example.yaml` | 密钥模板（入 Git，占位值） |
| `secret.yaml` | **真实密钥（不入 Git，本机填写）** |
| `init.sql` | 数据库 schema（迁移 SQL 合并生成，一次性执行） |
| `HANDOFF-ops.md` | 运维转交文档（部署交付单） |

## 一次性部署

```bash
# 0. 前置：kubectl 已连目标集群；docker 已登录 TCR
# 1. 镜像拉取凭据（TCR 个人版，与集群其他 ns 同账号体系）
kubectl create secret docker-registry tcr-registry-secret -n cove \
  --docker-server=ccr.ccs.tencentyun.com \
  --docker-username='<TCR用户名>' --docker-password='<TCR密码>'

# 2. 填真实密钥
cp deploy/k8s/secret.example.yaml deploy/k8s/secret.yaml   # 编辑填值，PEM 保持 LF

# 3. 先应用密钥，再应用全套清单
kubectl apply -f deploy/k8s/secret.yaml
kubectl apply -k deploy/k8s

# 4. 数据库初始化（一次性；init.sql 由迁移 SQL 合并生成，非幂等，重复执行报「已存在」即已完成）
kubectl exec -i deploy/cove-db -n cove -- psql -U cove -d cove < deploy/k8s/init.sql
#   或 port-forward + 本地 psql:
# kubectl port-forward svc/cove-db 5432:5432 -n cove
# psql "postgres://cove:<密码>@127.0.0.1:5432/cove" < deploy/k8s/init.sql
#   管理员账号: node scripts/seed-admin.mjs 生成 INSERT 后同通道执行
#   init.sql 再生成: 合并 cloudbase/migrations/*.sql(剔除 *grant_service_role*) +
#     script-repo/migrations/001_init.sql，按文件名序、剥 -- 注释行

# 5. 验证（此时域名 DNS 仍在旧入口，证书已 DNS-01 出证）
kubectl get pods,cvc -n cove
```

## 切流（DNS）

1. **预验**：本机 hosts 把 `whimread.dazhi.site` 指向 APISIX 入口 LB IP →
   `node scripts/cloudbase-ops/e2e-backend.js` 全链路（27 端点）+ 控制台登录冒烟
   + `/v1/chat/completions` 流式扣费抽查
2. 改 DNS 正式切流 → 重跑 e2e + `billing-watch.mjs`
3. 用 novel_builder 仓现有 GitHub Actions 重发一次当前版本（恢复 `app_releases` 记录，可选）
4. **回滚 = DNS 切回 CloudBase**（旧环境保留不动作冷备，稳定后再决定下线）

## 日常升级

```bash
TAG="$(git rev-parse --short HEAD)-N"   # N 递增
docker build -f cloudrun/whimread-backend/Dockerfile -t ccr.ccs.tencentyun.com/c2h4/cove-core:$TAG .
docker build -f admin/web/Dockerfile        -t ccr.ccs.tencentyun.com/c2h4/cove-web:$TAG .
docker push ccr.ccs.tencentyun.com/c2h4/cove-core:$TAG
docker push ccr.ccs.tencentyun.com/c2h4/cove-web:$TAG
# 手改 kustomization.yaml 两个 newTag（带引号！）后:
kubectl apply -k deploy/k8s
# 回滚镜像 = newTag 改回旧值再 apply
```

构建注意：**context 必须是仓库根**（Dockerfile COPY 布局决定）；管理台镜像依赖
contracts workspace。首次构建若 Docker Hub 不可达，可从 `docker.m.daocloud.io/library/`
拉 `node:20-alpine` / `nginx:alpine` 后本地 retag。

## 注意事项

- `secret.yaml` 改动后需 `kubectl apply -f deploy/k8s/secret.yaml` + 重启 cove-core
  （`kubectl rollout restart deploy/cove-core -n cove`）
- 删除 PVC `cove-db-data` = 删除全部数据，prod 勿做
- 集群侧无 ArgoCD 管理本服务（无自愈/漂移防护），清单以本目录为准
