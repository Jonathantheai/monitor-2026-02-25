#!/usr/bin/env bash
set -euo pipefail

PROJECT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DEFAULT_TARGET="$(jq -r '.allowFrom[0] // empty' "$HOME/.openclaw/credentials/telegram-default-allowFrom.json" 2>/dev/null || true)"
TELEGRAM_TARGET="${TELEGRAM_TARGET:-$DEFAULT_TARGET}"
ALERT_CHANNEL="${ALERT_CHANNEL:-telegram}"

print_usage() {
  cat <<'USAGE'
用法:
  alert.sh [--dry-run] [--test]
  alert.sh [--dry-run] <title> <body> [report_file]

环境变量:
  TELEGRAM_TARGET  Telegram 目标 chat_id 或 @username（默认自动读取 ~/.openclaw/credentials/telegram-default-allowFrom.json）
  ALERT_CHANNEL    默认 telegram
USAGE
}

DRY_RUN=0
TEST_MODE=0
ARGS=()

while (($#)); do
  case "$1" in
    --dry-run)
      DRY_RUN=1
      shift
      ;;
    --test)
      TEST_MODE=1
      shift
      ;;
    -h|--help)
      print_usage
      exit 0
      ;;
    *)
      ARGS+=("$1")
      shift
      ;;
  esac
done

if [[ -z "$TELEGRAM_TARGET" ]]; then
  echo "[alert] 未找到 Telegram 目标。请设置 TELEGRAM_TARGET 或确保 ~/.openclaw/credentials/telegram-default-allowFrom.json 存在。" >&2
  exit 2
fi

if ((TEST_MODE)); then
  title="✅ monitor 告警链路测试"
  body="这是测试消息，发送时间：$(TZ=Asia/Shanghai date '+%F %T %Z')"
  report_file=""
else
  if ((${#ARGS[@]} < 2)); then
    echo "[alert] 参数不足。" >&2
    print_usage >&2
    exit 2
  fi
  title="${ARGS[0]}"
  body="${ARGS[1]}"
  report_file="${ARGS[2]:-}"
fi

message="$title"$'\n'"$body"
if [[ -n "$report_file" ]]; then
  message+=$'\n\n'"详细报告：$report_file"
fi

if ((DRY_RUN)); then
  echo "[alert][dry-run] channel=$ALERT_CHANNEL target=$TELEGRAM_TARGET"
  echo "$message"
  exit 0
fi

openclaw message send \
  --channel "$ALERT_CHANNEL" \
  --target "$TELEGRAM_TARGET" \
  --message "$message" >/dev/null

echo "[alert] 已发送 Telegram 告警到 $TELEGRAM_TARGET"
