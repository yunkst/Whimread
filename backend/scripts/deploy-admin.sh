#!/usr/bin/env bash
# Whimread 管理台前端部署(SPA → 静态托管 /admin 路径)
#
# 用法: ./scripts/deploy-admin.sh dev|staging|prod
# 前置: .env 中 TCB_ENV_ID_<ENV> 与 ADMIN_API_BASE_<ENV>(同源 API 前缀)已配置
#
# 前端产物上传到静态托管 admin/ 路径(CLI 3.8.1:目标路径是位置参数,无 --path 选项)

set -euo pipefail

ENV_NAME="${1:-dev}"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
ENV_FILE="$ROOT_DIR/.env"

[[ -f "$ENV_FILE" ]] || { echo "[ERROR] 未找到 .env" >&2; exit 1; }
# shellcheck source=/dev/null
source "$ENV_FILE"

case "$ENV_NAME" in
    dev)     ENV_ID="${TCB_ENV_ID_DEV:?}";     API_BASE="${ADMIN_API_BASE_DEV:-/admin/api}" ;;
    staging) ENV_ID="${TCB_ENV_ID_STAGING:?}"; API_BASE="${ADMIN_API_BASE_STAGING:-/admin/api}" ;;
    prod)    ENV_ID="${TCB_ENV_ID_PROD:?}";    API_BASE="${ADMIN_API_BASE_PROD:-/admin/api}" ;;
    *) echo "[ERROR] 未知环境: $ENV_NAME" >&2; exit 1 ;;
esac

cd "$ROOT_DIR/admin/web"
[[ -d node_modules ]] || npm ci

MSYS_NO_PATHCONV=1 VITE_API_BASE="$API_BASE" npm run build  # Git Bash 下禁用 POSIX 路径转换(否则 /admin/api 会被改写成 Git 安装根路径烘焙进产物)

tcb hosting deploy ./dist admin -e "$ENV_ID" --verify --prune
echo "[INFO] 管理台已部署: https://<静态域名>/admin/ (ENV=$ENV_NAME)"
