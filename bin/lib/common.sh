#!/bin/bash

# 定数定義
readonly APP_DIR='/var/www/app/portalshit'
readonly LOG_DIR=$(realpath "${APP_DIR}/log")
readonly LOG_AGGREGATION_DIR="${LOG_AGGREGATION_OUTPUT_DIR:-${APP_DIR}/public/log-aggregation}"
readonly CONFIG_DIR="${APP_DIR}/bin/conf"
readonly RANKING_IPS_SCRIPT="$(dirname "${BASH_SOURCE[0]}")/ranking_ips.rb"
readonly UA_TO_IGNORE=$(cat "${CONFIG_DIR}/ua_to_ignore.txt" 2>/dev/null || echo "")
readonly REFERER_TO_IGNORE=$(cat "${CONFIG_DIR}/referer_to_ignore.txt" 2>/dev/null || echo "")
readonly REQUEST_PATH_TO_IGNORE=$(cat "${CONFIG_DIR}/request_path_to_ignore.txt" 2>/dev/null || echo "")

# ディレクトリ確認と作成
mkdir -p "${LOG_AGGREGATION_DIR}"

# 共通処理関数
run_project_ruby() {
  local rbenv_bin
  rbenv_bin=$(type -P rbenv) || rbenv_bin="${HOME}/.rbenv/bin/rbenv"
  if [ -x "${rbenv_bin}" ]; then
    RBENV_DIR="${APP_DIR}" "${rbenv_bin}" exec ruby "$@"
  else
    ruby "$@"
  fi
}

run_ranking_ips() {
  run_project_ruby "${RANKING_IPS_SCRIPT}" "$@"
}

exclude_ranking_ips() {
  run_ranking_ips exclude "${LOG_DIR%/*}/ignore_ips.txt" "${LOG_DIR%/*}/ignore_ips.auto.txt"
}

read_access_logs() {
  find "${LOG_DIR}" -name "access.log*" -print0 | xargs -0 -r zcat -f
}

# grep の「該当なし」は集計エラーとして扱わない。
grep_log() {
  local result=0
  grep "$@" || result=$?
  if [ "$result" -ne 1 ]; then
    return "$result"
  fi
}

filter_logs() {
  local period=${1:-"*"}
  local status=${2:-"*"}

  read_access_logs \
    | grep_log -P "status:${status}" \
    | grep_log -viP "${UA_TO_IGNORE}" \
    | grep_log -viP "${REFERER_TO_IGNORE}" \
    | grep_log -vP "request_uri:${REQUEST_PATH_TO_IGNORE}" \
    | filter_by_date "${period}"
}

completed_30_day_range() {
  local first_day last_day
  last_day=$(TZ=Asia/Tokyo date -d yesterday +%F) || return
  first_day=$(TZ=Asia/Tokyo date -d "$last_day -29 days" +%F) || return
  printf '%s\t%s\n' "$first_day" "$last_day"
}

filter_by_date() {
  local filter_date=""
  case "$1" in
    all)
      if [[ -n "${REPORT_30_DAY_START_DATE:-}" && -n "${REPORT_30_DAY_END_DATE:-}" ]]; then
        awk -v start_date="$REPORT_30_DAY_START_DATE" -v end_date="$REPORT_30_DAY_END_DATE" '
          match($0, /(^|\t)time:/) {
            day = substr($0, RSTART + RLENGTH, 10)
            if (day >= start_date && day <= end_date) print
          }
        '
        return
      fi
      filter_date="*"
      ;;
    today|yesterday)
      filter_date=$(date -d "$1" "+%Y-%m-%d")
      ;;
    [0-9][0-9][0-9][0-9]-[0-1][0-9]-[0-3][0-9])
      filter_date="${1}"
      ;;
    *)
      filter_date="*"
      ;;
  esac

  if [[ "$filter_date" == "*" || "$filter_date" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}$ ]]; then
    grep_log "time:${filter_date}"
  else
    echo "Invalid date format: ${filter_date}" >&2
    return 1
  fi
}
