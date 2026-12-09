# cove 服务部署交付单（运维执行）

> 交付人：服务负责人。执行过程中如遇依赖不满足或与本单冲突，请先与负责人确认再调整。
> 请勿将本单内容或附件转发至单据系统/群聊之外。

## 1. 交付物

| 附件 | 说明 |
|---|---|
| `cove-manifests/`（目录） | K8s 清单，kustomize 格式，9 个 YAML |
| `init.sql` | 数据库 schema（一次性初始化用） |
| `cove-secrets.secret.yaml` | 应用密钥。**由负责人单独私下提供，不在本单**。收到后直接按第 3 步应用，勿入库、勿转存、阅后可删 |

镜像（已推送 TCR，无需构建）：

| 镜像 | digest |
|---|---|
| `ccr.ccs.tencentyun.com/c2h4/cove-core:603cde8-1` | `sha256:13a09a3743b1…54a7275` |
| `ccr.ccs.tencentyun.com/c2h4/cove-web:a5b06e4-1` | `sha256:04f45d65f7d5…f35613ac` |

组件拓扑（无外部依赖）：

```
APISIX 网关 ──┬─ /admin/api* ─→ cove-core:3000 (HTTP API 服务)
              ├─ /admin*      ─→ cove-web:80    (静态页)
              └─ /*           ─→ cove-core:3000
cove-core ── cove-db:5432 (PostgreSQL 18, 仅 ns 内网访问)
```

## 2. 部署前依赖确认（4 项）

1. 集群存在 ingressClassName `apisix`（路由清单用）
2. cert-manager 的 ClusterIssuer `letsencrypt-prod` 可为域名 **`whimread.dazhi.site`** 签发证书（DNS-01）。
   **若 dnspod webhook 凭据未覆盖 dazhi.site zone，请先反馈负责人**，签发方式需调整，勿自行改 issuer
3. 存在 StorageClass `cbs`（数据库 PVC 用）
4. TCR `c2h4` 项目可匿名/凭据拉取（与其他业务应用同仓）

## 3. 部署步骤

```bash
# 0) 约定
M=<cove-manifests 目录路径>      # 本单附件解包后的清单目录

# 1) 镜像拉取凭据（TCR 个人版账号，与其他 ns 同一套）
kubectl create secret docker-registry tcr-registry-secret -n cove \
  --docker-server=ccr.ccs.tencentyun.com \
  --docker-username='<TCR用户名>' --docker-password='<TCR密码>'
# 注: ns 由清单创建，若尚未存在可先 kubectl create namespace cove

# 2) 应用密钥（负责人单独提供的文件，先于主清单）
kubectl apply -f cove-secrets.secret.yaml

# 3) 应用主清单（ns/DB/API/静态页/路由/证书一次到位）
kubectl apply -k "$M"
```

## 4. 数据库初始化（一次性）

等 cove-db Pod Ready 后执行（schema 非幂等，**只执行一次**；若误重跑报「已存在」错误即已完成，属正常）：

```bash
kubectl exec -i deploy/cove-db -n cove -- psql -U cove -d cove < init.sql
```

首个管理账号由负责人后续单独提供（一条 INSERT），届时同样走上面的通道执行。

## 5. 验收清单

```bash
kubectl get pods -n cove                       # cove-db / cove-core / cove-web 全部 Running 且 READY 1/1
kubectl get pvc -n cove                        # cove-db-data Bound
kubectl get certificate -n cove                # cove-tls READY=True（DNS-01 出证，不依赖域名切流）
kubectl get apisixroute -n cove                # cove 存在且无报错
# 服务自检（集群内）
kubectl exec -n cove deploy/cove-core -- wget -qO- http://127.0.0.1:3000/healthz
#   期望返回 {"ok":true,...}
kubectl exec -n cove deploy/cove-web  -- wget -qO- http://127.0.0.1/admin/ | head -c 200
#   期望返回 HTML（<title>控制台</title>）
```

对外域名的 DNS 切换由负责人另行操作，不在本次范围；验收通过即可交付回负责人。

## 6. 后续升级（由负责人发起）

- 负责人提供新镜像 tag（`cove-core:<tag>` / `cove-web:<tag>`）
- 修改 `$M/kustomization.yaml` 中对应 `newTag`（**保持双引号**），重新 `kubectl apply -k "$M"`
- 回滚镜像 = `newTag` 改回旧值再 apply

## 7. 撤销部署

```bash
kubectl delete namespace cove   # ⚠️ 会连带删除数据库 PVC（含全部数据），必须先经负责人确认
```

## 8. 信息安全约定

- 本服务按匿名化规范部署：镜像名、资源名、namespace 均为代号，**请勿在集群资源、监控面板、工单等处添加任何业务含义的命名、备注或描述**（域名与证书 SAN 是唯一既定例外）
- `cove-secrets.secret.yaml` 与 `init.sql` 不入 Git、不入单据系统，执行后可从工作机删除

---

## 附录 A：manifests 文件清单（cove-manifests/）

| 文件 | 内容 |
|---|---|
| `namespace.yaml` | ns `cove` |
| `kustomization.yaml` | 入口（apply -k 用） |
| `db.yaml` | PostgreSQL 18 Deployment + PVC(10Gi, cbs) + Service |
| `core.yaml` | API 服务 Deployment(1 副本, 3000) + Service |
| `web.yaml` | 静态页 Deployment(nginx, 80) + Service |
| `vpa.yaml` | 资源建议对象（Off 模式，仅出建议） |
| `certificate.yaml` | Certificate（letsencrypt-prod / DNS-01 / whimread.dazhi.site） |
| `ingress.yaml` | TLS 绑定 + http→https（host 为占位 dummy-tls-holder.local，属 APISIX 控制器约定，非笔误） |
| `apisix-route.yaml` | 实际路由（3 条规则，路径原样透传，长超时配置勿删——含 SSE 流式转发） |
