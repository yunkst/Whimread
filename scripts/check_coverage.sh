#!/usr/bin/env bash

# Flutter 覆盖率门禁（Unix）。
# 阈值与 include/exclude 只读取 docs/coverage_config.yaml，实际判定统一由
# scripts/analyze_coverage.py 执行；本脚本不维护第二套阈值或 lcov 解析逻辑。
#
# 用法:
#   ./scripts/check_coverage.sh              # 跑测试并检查覆盖率
#   ./scripts/check_coverage.sh --no-test    # 只检查现有 coverage/lcov.info
#   ./scripts/check_coverage.sh --html       # 检查后生成并打开 HTML 报告

set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

HTML_REPORT=false
RUN_TESTS=true
for arg in "$@"; do
  case "$arg" in
    --html) HTML_REPORT=true ;;
    --no-test) RUN_TESTS=false ;;
    *)
      echo "未知参数: $arg" >&2
      echo "用法: $0 [--no-test] [--html]" >&2
      exit 2
      ;;
  esac
done

if [ "$RUN_TESTS" = true ]; then
  flutter test --no-pub --coverage
fi

if [ -n "${PYTHON:-}" ]; then
  PYTHON_BIN="$PYTHON"
elif python3 --version >/dev/null 2>&1; then
  PYTHON_BIN=python3
else
  PYTHON_BIN=python
fi

"$PYTHON_BIN" scripts/analyze_coverage.py \
  --config docs/coverage_config.yaml \
  --lcov coverage/lcov.info

if [ "$HTML_REPORT" = true ]; then
  if ! command -v genhtml >/dev/null 2>&1; then
    echo "错误: 请求 --html 但未安装 genhtml" >&2
    exit 2
  fi
  rm -rf coverage/html
  genhtml coverage/lcov.info -o coverage/html --quiet
  echo "HTML 报告: $ROOT/coverage/html/index.html"
  case "$OSTYPE" in
    darwin*) open coverage/html/index.html ;;
    linux-gnu*) xdg-open coverage/html/index.html ;;
    msys*|win32*) start coverage/html/index.html ;;
  esac
fi
