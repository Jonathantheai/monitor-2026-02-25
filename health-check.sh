#!/usr/bin/env bash
set -euo pipefail

PROJECT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPORT_DIR="$PROJECT_DIR/reports"
DATE_STR="$(TZ=Asia/Shanghai date +%F)"
NOW_STR="$(TZ=Asia/Shanghai date '+%F %T %Z')"
REPORT_FILE="$REPORT_DIR/$DATE_STR.md"

mkdir -p "$REPORT_DIR"

# --- 系统资源 ---
CPU_USED_PCT=$(python3 - <<'PY'
import time

def read_cpu():
    with open('/proc/stat','r') as f:
        fields=f.readline().strip().split()[1:]
    vals=list(map(int, fields))
    idle=vals[3] + (vals[4] if len(vals) > 4 else 0)
    total=sum(vals)
    return idle,total

idle1,total1=read_cpu()
time.sleep(0.5)
idle2,total2=read_cpu()
d_idle=idle2-idle1
d_total=total2-total1
if d_total <= 0:
    print('0.00')
else:
    used=(1 - d_idle/d_total) * 100
    print(f"{used:.2f}")
PY
)

read -r MEM_USED_PCT MEM_USED_GB MEM_TOTAL_GB <<<"$(python3 - <<'PY'
m={}
with open('/proc/meminfo','r') as f:
    for line in f:
        k,v=line.split(':',1)
        m[k.strip()]=int(v.strip().split()[0])
mem_total=m.get('MemTotal',1)
mem_avail=m.get('MemAvailable',0)
used=mem_total-mem_avail
print(f"{used/mem_total*100:.2f} {used/1024/1024:.2f} {mem_total/1024/1024:.2f}")
PY
)"

ROOT_DISK_USED_PCT=$(df -P / | awk 'NR==2{gsub("%","",$5); print $5}')
ROOT_DISK_USED_HUMAN=$(df -hP / | awk 'NR==2{print $3"/"$2}')

# --- mihomo 状态与连通性 ---
MIHOMO_SERVICE_ACTIVE="unknown"
MIHOMO_LOAD_STATE="$(systemctl show -p LoadState --value mihomo 2>/dev/null || echo not-found)"
if [[ "$MIHOMO_LOAD_STATE" == "loaded" ]]; then
  if systemctl is-active --quiet mihomo; then
    MIHOMO_SERVICE_ACTIVE="running"
  else
    MIHOMO_SERVICE_ACTIVE="stopped"
  fi
fi

MIHOMO_MIXED_PORT=""
MIHOMO_API=""
MIHOMO_SECRET=""
if [[ -f /etc/mihomo/config.yaml ]]; then
  read -r MIHOMO_MIXED_PORT MIHOMO_API MIHOMO_SECRET <<<"$(python3 - <<'PY'
import yaml
cfg=yaml.safe_load(open('/etc/mihomo/config.yaml','r',encoding='utf-8')) or {}
mixed=cfg.get('mixed-port','')
api=cfg.get('external-controller','')
secret=cfg.get('secret','')
print(f"{mixed} {api} {secret}")
PY
)"
fi

PROXY_TEST_HTTP_CODE="000"
if [[ -n "$MIHOMO_MIXED_PORT" ]]; then
  PROXY_TEST_HTTP_CODE=$(curl -sS --max-time 12 --socks5-hostname "127.0.0.1:${MIHOMO_MIXED_PORT}" -o /dev/null -w '%{http_code}' https://api.telegram.org || echo "000")
fi
if [[ "$PROXY_TEST_HTTP_CODE" == "200" || "$PROXY_TEST_HTTP_CODE" == "302" ]]; then
  PROXY_TEST_OK=true
else
  PROXY_TEST_OK=false
fi

# --- OpenClaw gateway 状态 ---
if pgrep -f '(^|/)openclaw-gateway(\s|$)' >/dev/null 2>&1; then
  OPENCLAW_SERVICE_STATUS="running"
else
  OPENCLAW_SERVICE_STATUS="stopped"
fi

if ss -ltnup | grep -qE '127\.0\.0\.1:18789|\[::1\]:18789|:18789'; then
  OPENCLAW_PORT_18789_LISTEN=true
else
  OPENCLAW_PORT_18789_LISTEN=false
fi

# --- noVNC 状态 ---
if pgrep -af 'websockify.*6080' >/dev/null 2>&1; then
  NOVNC_STATUS="running"
else
  NOVNC_STATUS="stopped"
fi

# --- OpenClaw 最近会话 + token ---
OPENCLAW_LAST_SESSION_TIME="unknown"
OPENCLAW_LAST_SESSION_KEY=""
OPENCLAW_LAST_TOTAL_TOKENS="unknown"
OPENCLAW_LAST_MODEL="unknown"

if SESSIONS_JSON=$(openclaw sessions --json 2>/dev/null); then
  LAST_SESSION_JSON=$(echo "$SESSIONS_JSON" | jq -c '.sessions | sort_by(.updatedAt) | last // {}')
  LAST_UPDATED_AT=$(echo "$LAST_SESSION_JSON" | jq -r '.updatedAt // empty')
  OPENCLAW_LAST_SESSION_KEY=$(echo "$LAST_SESSION_JSON" | jq -r '.key // ""')
  OPENCLAW_LAST_TOTAL_TOKENS=$(echo "$LAST_SESSION_JSON" | jq -r '.totalTokens // "unknown"')
  OPENCLAW_LAST_MODEL=$(echo "$LAST_SESSION_JSON" | jq -r '.model // "unknown"')

  if [[ "$LAST_UPDATED_AT" =~ ^[0-9]+$ ]]; then
    OPENCLAW_LAST_SESSION_TIME=$(date -d "@$(($LAST_UPDATED_AT/1000))" '+%F %T %Z' 2>/dev/null || echo "unknown")
  fi
fi

# --- 代理订阅剩余流量/到期 ---
TRAFFIC_REMAIN_GB="unknown"
TRAFFIC_RESET_DAYS="unknown"
PLAN_EXPIRE_DATE="unknown"
PLAN_EXPIRE_DAYS_LEFT="unknown"

if [[ -f /etc/mihomo/config.yaml ]]; then
  PARSED_SUB_INFO=$(python3 - <<'PY'
import yaml, re
cfg=yaml.safe_load(open('/etc/mihomo/config.yaml','r',encoding='utf-8')) or {}
proxies=cfg.get('proxies',[]) or []
remain='unknown'
reset_days='unknown'
expire='unknown'
for p in proxies:
    name=str(p.get('name',''))
    m=re.search(r'剩余流量[:：]\s*([0-9]+(?:\.[0-9]+)?)\s*GB', name)
    if m and remain=='unknown':
      remain=m.group(1)
    m=re.search(r'距离下次重置剩余[:：]\s*([0-9]+)\s*天', name)
    if m and reset_days=='unknown':
      reset_days=m.group(1)
    m=re.search(r'套餐到期[:：]\s*([0-9]{4}-[0-9]{2}-[0-9]{2})', name)
    if m and expire=='unknown':
      expire=m.group(1)
print(remain + '\t' + reset_days + '\t' + expire)
PY
)

  TRAFFIC_REMAIN_GB=$(echo "$PARSED_SUB_INFO" | awk -F '\t' '{print $1}')
  TRAFFIC_RESET_DAYS=$(echo "$PARSED_SUB_INFO" | awk -F '\t' '{print $2}')
  PLAN_EXPIRE_DATE=$(echo "$PARSED_SUB_INFO" | awk -F '\t' '{print $3}')

  if [[ "$PLAN_EXPIRE_DATE" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}$ ]]; then
    PLAN_EXPIRE_DAYS_LEFT=$(python3 - "$PLAN_EXPIRE_DATE" <<'PY'
import datetime,sys
s=sys.argv[1]
d=datetime.datetime.strptime(s,'%Y-%m-%d').date()
t=datetime.date.today()
print((d-t).days)
PY
)
  fi
fi

# 可选：尝试读取 mihomo API 返回头 subscription-userinfo
MIHOMO_API_SUBSCRIPTION_USERINFO=""
if [[ -n "$MIHOMO_API" ]]; then
  API_URL="http://${MIHOMO_API}/providers/proxies"
  if [[ -n "$MIHOMO_SECRET" ]]; then
    API_RESP_HEADERS=$(curl -sS -m 8 -D - -o /tmp/mihomo_providers_body.$$ -H "Authorization: Bearer ${MIHOMO_SECRET}" "$API_URL" || true)
  else
    API_RESP_HEADERS=$(curl -sS -m 8 -D - -o /tmp/mihomo_providers_body.$$ "$API_URL" || true)
  fi
  MIHOMO_API_SUBSCRIPTION_USERINFO=$(echo "$API_RESP_HEADERS" | tr -d '\r' | awk -F': ' 'tolower($1)=="subscription-userinfo"{print $2}' | tail -n1)
  rm -f /tmp/mihomo_providers_body.$$ >/dev/null 2>&1 || true
fi

# --- 判定异常 ---
ABNORMALS=()
if [[ "$MIHOMO_SERVICE_ACTIVE" != "running" ]]; then
  ABNORMALS+=("mihomo 服务未运行")
fi
if [[ "$PROXY_TEST_OK" != true ]]; then
  ABNORMALS+=("mihomo 代理无法连通 api.telegram.org (HTTP=${PROXY_TEST_HTTP_CODE})")
fi
if [[ "$OPENCLAW_SERVICE_STATUS" != "running" ]]; then
  ABNORMALS+=("openclaw-gateway 未运行")
fi
if [[ "$OPENCLAW_PORT_18789_LISTEN" != true ]]; then
  ABNORMALS+=("端口 18789 未监听")
fi
if [[ "$NOVNC_STATUS" != "running" ]]; then
  ABNORMALS+=("noVNC(websockify) 未运行")
fi
if [[ "${ROOT_DISK_USED_PCT:-0}" -ge 90 ]]; then
  ABNORMALS+=("根分区磁盘使用率过高: ${ROOT_DISK_USED_PCT}%")
fi
if [[ "$TRAFFIC_REMAIN_GB" =~ ^[0-9]+(\.[0-9]+)?$ ]]; then
  if python3 - "$TRAFFIC_REMAIN_GB" <<'PY'
import sys
v=float(sys.argv[1])
raise SystemExit(0 if v < 5 else 1)
PY
  then
    ABNORMALS+=("代理剩余流量低于 5GB: ${TRAFFIC_REMAIN_GB} GB")
  fi
fi

if ((${#ABNORMALS[@]} > 0)); then
  OVERALL_STATUS="ABNORMAL"
else
  OVERALL_STATUS="OK"
fi

if ((${#ABNORMALS[@]} > 0)); then
  ABNORMALS_JSON=$(printf '%s\n' "${ABNORMALS[@]}" | jq -R . | jq -s .)
else
  ABNORMALS_JSON='[]'
fi

# --- 输出报告 ---
{
  echo "# 服务器健康检查报告"
  echo
  echo "- 检查时间: ${NOW_STR}"
  echo "- 总体状态: **${OVERALL_STATUS}**"
  echo
  echo "## 结构化数据"
  echo '```json'

  jq -n \
    --arg generated_at "$NOW_STR" \
    --arg overall "$OVERALL_STATUS" \
    --arg cpu_used_pct "$CPU_USED_PCT" \
    --arg mem_used_pct "$MEM_USED_PCT" \
    --arg mem_used_gb "$MEM_USED_GB" \
    --arg mem_total_gb "$MEM_TOTAL_GB" \
    --arg disk_root_used_pct "$ROOT_DISK_USED_PCT" \
    --arg disk_root_used_human "$ROOT_DISK_USED_HUMAN" \
    --arg mihomo_service "$MIHOMO_SERVICE_ACTIVE" \
    --arg mihomo_mixed_port "$MIHOMO_MIXED_PORT" \
    --arg mihomo_api "$MIHOMO_API" \
    --arg proxy_test_http_code "$PROXY_TEST_HTTP_CODE" \
    --argjson proxy_test_ok "$PROXY_TEST_OK" \
    --arg openclaw_service "$OPENCLAW_SERVICE_STATUS" \
    --argjson openclaw_port_18789_listen "$OPENCLAW_PORT_18789_LISTEN" \
    --arg novnc_service "$NOVNC_STATUS" \
    --arg openclaw_last_session_time "$OPENCLAW_LAST_SESSION_TIME" \
    --arg openclaw_last_session_key "$OPENCLAW_LAST_SESSION_KEY" \
    --arg openclaw_last_total_tokens "$OPENCLAW_LAST_TOTAL_TOKENS" \
    --arg openclaw_last_model "$OPENCLAW_LAST_MODEL" \
    --arg traffic_remain_gb "$TRAFFIC_REMAIN_GB" \
    --arg traffic_reset_days "$TRAFFIC_RESET_DAYS" \
    --arg plan_expire_date "$PLAN_EXPIRE_DATE" \
    --arg plan_expire_days_left "$PLAN_EXPIRE_DAYS_LEFT" \
    --arg mihomo_api_subscription_userinfo "$MIHOMO_API_SUBSCRIPTION_USERINFO" \
    --argjson abnormals "$ABNORMALS_JSON" \
    '
      def n($v): if ($v|test("^[0-9]+(\\.[0-9]+)?$")) then ($v|tonumber) else null end;
      {
        generated_at: $generated_at,
        overall: $overall,
        resources: {
          cpu_used_pct: n($cpu_used_pct),
          memory: {
            used_pct: n($mem_used_pct),
            used_gb: n($mem_used_gb),
            total_gb: n($mem_total_gb)
          },
          disk_root: {
            used_pct: n($disk_root_used_pct),
            used_human: $disk_root_used_human
          }
        },
        services: {
          mihomo: {
            status: $mihomo_service,
            mixed_port: $mihomo_mixed_port,
            api: $mihomo_api,
            telegram_connectivity: {
              ok: $proxy_test_ok,
              http_code: $proxy_test_http_code
            }
          },
          openclaw_gateway: {
            status: $openclaw_service,
            port_18789_listen: $openclaw_port_18789_listen
          },
          novnc: {
            status: $novnc_service
          }
        },
        openclaw_session: {
          last_session_time: $openclaw_last_session_time,
          last_session_key: $openclaw_last_session_key,
          last_total_tokens: $openclaw_last_total_tokens,
          last_model: $openclaw_last_model
        },
        subscription: {
          remain_gb: n($traffic_remain_gb),
          reset_days: n($traffic_reset_days),
          expire_date: $plan_expire_date,
          expire_days_left: n($plan_expire_days_left),
          api_subscription_userinfo: $mihomo_api_subscription_userinfo
        },
        abnormal_items: $abnormals
      }
    '

  echo '```'
  echo
  echo "## 异常项"
  if ((${#ABNORMALS[@]} == 0)); then
    echo "- 无"
  else
    for item in "${ABNORMALS[@]}"; do
      echo "- ${item}"
    done
  fi
} >"$REPORT_FILE"

# --- 异常时发送告警 ---
if ((${#ABNORMALS[@]} > 0)); then
  SUMMARY=$(printf '%s\n' "${ABNORMALS[@]}")
  "$PROJECT_DIR/alert.sh" "🚨 服务器健康检查异常" "发现 ${#ABNORMALS[@]} 项异常:\n${SUMMARY}" "$REPORT_FILE" || true
fi

echo "$REPORT_FILE"
