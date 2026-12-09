#!/usr/bin/env bash
# whimread-admin llm-proxy 云托管(container)部署
#
# 背景:云函数版 llm-proxy 有 100KB 文本请求体上限(网关 413 EXCEED_MAX_PAYLOAD_SIZE),
# 长会话 LLM 请求必撞;云托管容器版上限 20MB,并支持真流式 SSE。
# 代码: cloudrun/llm-proxy/ (node:http 入口 + 真流式转发 + 流结束扣费)
# DB: 双模式 —— 优先 PG 直连(PG_CONNECTION_STRING),否则 TC3 ExecutePGSql
#     (TENCENTCLOUD_SECRETID/SECRETKEY,需 tcb:ExecutePGSql 权限;云托管不会像
#      SCF 那样自动注入运行时凭据)
#
# 用法: ./scripts/deploy-cloudrun.sh dev|staging|prod
# 前置: 已 tcb login;首次部署后需用 MCP updateConfig 或控制台配置服务环境变量
#       (JWT 公钥 / LLM_API_KEY / DB 凭据),网关路由 /v1 指向 CBR llm-proxy

set -euo pipefail

ENV_NAME="${1:-dev}"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
ENV_FILE="$ROOT_DIR/.env"

[[ -f "$ENV_FILE" ]] || { echo "[ERROR] 未找到 .env" >&2; exit 1; }
# shellcheck source=/dev/null
source "$ENV_FILE"

case "$ENV_NAME" in
    dev)     ENV_ID="${TCB_ENV_ID_DEV:?}" ;;
    staging) ENV_ID="${TCB_ENV_ID_STAGING:?}" ;;
    prod)    ENV_ID="${TCB_ENV_ID_PROD:?}" ;;
    *) echo "[ERROR] 未知环境: $ENV_NAME" >&2; exit 1 ;;
esac

SRC_DIR="$ROOT_DIR/cloudrun/llm-proxy"
[[ -f "$SRC_DIR/Dockerfile" ]] || { echo "[ERROR] 缺少 $SRC_DIR/Dockerfile" >&2; exit 1; }

cd "$SRC_DIR"

echo "[INFO] 部署 llm-proxy 云托管 (ENV=$ENV_NAME, $ENV_ID)"
tcb cloudrun deploy -s llm-proxy --source . --port 3000 --force --json

echo "[INFO] 部署完成。环境变量核对(密钥值仅在 CloudBase 控制台/MCP 配置,不入库不入 git):"
echo "  - DEVICE_JWT_PUBLIC_KEY / LLM_API_KEY / LLM_BASE_URL / LLM_DEFAULT_MODEL"
echo "  - DB: PG_CONNECTION_STRING(直连,推荐) 或 TENCENTCLOUD_SECRETID+SECRETKEY+TCB_ENV_ID(TC3 回落)"
echo "[INFO] 验证: tcb cloudrun detail -s llm-proxy -e $ENV_ID"
