#!/usr/bin/env bash
set -euo pipefail

# Analyze sliced Linux kernel git log files using grep + awk.
# Computes statistics for 1-day (today), 30-day (month), and 365-day (year) windows:
#   - Top committers (authors)
#   - Top companies (by email domain)
#   - Email domains with the most unique users
#
# Usage:
#   ./scripts/analyze_log.sh [TARGET_DATE] [OUTPUT_FILE]

TARGET_DATE="${1:-$(date -u +%Y-%m-%d)}"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"

LOG_ROOT="${LOG_ROOT:-${ROOT_DIR}/log}"
OUTPUT_FILE="${2:-${ROOT_DIR}/stats/${TARGET_DATE}.md}"
TOP_N="${TOP_N:-10}"

shopt -s nullglob
if [[ -n "${LOG_DIR:-}" ]]; then
  if [[ ! -d "${LOG_DIR}" ]]; then
    echo "Error: Log directory not found: ${LOG_DIR}" >&2
    exit 1
  fi
  LOG_FILES=("${LOG_DIR}"/log.part.*)
  DATA_SOURCE="${LOG_DIR}"
else
  if [[ ! -d "${LOG_ROOT}" ]]; then
    echo "Error: Log root directory not found: ${LOG_ROOT}" >&2
    exit 1
  fi
  LOG_FILES=("${LOG_ROOT}/base"/log.part.* "${LOG_ROOT}"/????-??-??/log.part.*)
  DATA_SOURCE="log/"
fi
shopt -u nullglob

if [[ ${#LOG_FILES[@]} -eq 0 ]]; then
  echo "Error: No log.part.* files found in ${DATA_SOURCE}" >&2
  exit 1
fi

TODAY_UTC="$(date -u +%Y-%m-%d)"
if [[ -z "${REF_EPOCH:-}" ]]; then
  if [[ "${TARGET_DATE}" == "${TODAY_UTC}" ]]; then
    REF_EPOCH="$(date -u +%s)"
  else
    REF_EPOCH="$(date -u -d "${TARGET_DATE} 23:59:59" +%s)"
  fi
fi
REF_TIME_STR="$(date -u -d "@${REF_EPOCH}" "+%Y-%m-%d %H:%M:%S UTC")"

mkdir -p "$(dirname "${OUTPUT_FILE}")"

echo "Analyzing ${#LOG_FILES[@]} log file(s) from ${DATA_SOURCE} (ref: ${REF_TIME_STR})..."

LC_ALL=C grep -h -E '^(Author:|AuthorDate:|Date:)' "${LOG_FILES[@]}" | \
  LC_ALL=C gawk -v ref_epoch="${REF_EPOCH}" -v ref_time_str="${REF_TIME_STR}" -v data_source="${DATA_SOURCE}" -v target_date="${TARGET_DATE}" -v top_n="${TOP_N}" '
BEGIN {
  mon["Jan"] = 1; mon["Feb"] = 2; mon["Mar"] = 3; mon["Apr"] = 4
  mon["May"] = 5; mon["Jun"] = 6; mon["Jul"] = 7; mon["Aug"] = 8
  mon["Sep"] = 9; mon["Oct"] = 10; mon["Nov"] = 11; mon["Dec"] = 12

  cutoff["1d"]   = ref_epoch - 86400
  cutoff["30d"]  = ref_epoch - 30 * 86400
  cutoff["365d"] = ref_epoch - 365 * 86400
  upper_bound    = ref_epoch + 86400

  label["1d"]   = "当天 (24小时内)"
  label["30d"]  = "近一月 (30天内)"
  label["365d"] = "近一年 (365天内)"

  windows[1] = "1d"
  windows[2] = "30d"
  windows[3] = "365d"

  for (i = 1; i <= 3; i++) {
    w = windows[i]
    author_commits[w][""] = 0; delete author_commits[w][""]
    domain_commits[w][""] = 0; delete domain_commits[w][""]
    domain_users[w][""] = 0; delete domain_users[w][""]
    seen_email[w][""] = 0; delete seen_email[w][""]
    seen_domain[w][""] = 0; delete seen_domain[w][""]
  }
}

function days_from_civil(y, m, d,   era, yoe, doy, doe) {
  y -= (m <= 2) ? 1 : 0
  era = int((y >= 0 ? y : y - 399) / 400)
  yoe = y - era * 400
  doy = int((153 * (m + (m > 2 ? -3 : 9)) + 2) / 5) + d - 1
  doe = yoe * 365 + int(yoe / 4) - int(yoe / 100) + doy
  return era * 146097 + doe - 719468
}

function parse_git_date(line,   n, parts, m, d, y, t, hh, mm, ss, tz, sign, tz_h, tz_m, tz_sec) {
  # Expected: Date:   Sun Dec 13 12:34:56 2026 -0800
  n = split(line, parts, /[ \t]+/)
  if (n < 7) return -1
  m = mon[parts[3]]
  if (m == "") return -1
  d = parts[4] + 0
  y = parts[6] + 0
  if (split(parts[5], t, ":") != 3) return -1
  hh = t[1] + 0; mm = t[2] + 0; ss = t[3] + 0

  tz = parts[7]
  sign = (substr(tz, 1, 1) == "-") ? -1 : 1
  tz_h = substr(tz, 2, 2) + 0
  tz_m = substr(tz, 4, 2) + 0
  tz_sec = sign * (tz_h * 3600 + tz_m * 60)

  return days_from_civil(y, m, d) * 86400 + hh * 3600 + mm * 60 + ss - tz_sec
}

/^Author: / {
  cur_author = substr($0, 9)
  gsub(/^[ \t]+|[ \t]+$/, "", cur_author)

  cur_email = cur_author
  if (index(cur_email, "<") > 0 && index(cur_email, ">") > 0) {
    sub(/^.*</, "", cur_email)
    sub(/>.*$/, "", cur_email)
  } else {
    cur_email = "(unknown)"
  }
  cur_email = tolower(cur_email)

  if (index(cur_email, "@") > 0) {
    cur_domain = cur_email
    sub(/^.*@/, "", cur_domain)
  } else {
    cur_domain = "(unknown)"
  }
  has_author = 1
  next
}

/^(Date|AuthorDate):[ \t]+/ && has_author {
  has_author = 0
  epoch = parse_git_date($0)
  if (epoch < 0 || epoch > upper_bound) next

  for (i = 1; i <= 3; i++) {
    w = windows[i]
    if (epoch >= cutoff[w]) {
      total_commits[w]++
      author_commits[w][cur_author]++
      domain_commits[w][cur_domain]++
      if (!((cur_email) in seen_email[w])) {
        seen_email[w][cur_email] = 1
        domain_users[w][cur_domain]++
        unique_users[w]++
      }
      if (!((cur_domain) in seen_domain[w])) {
        seen_domain[w][cur_domain] = 1
        unique_domains[w]++
      }
    }
  }
  next
}

function print_top_section(title, col_name, col_val, arr, limit,   k, rank) {
  print "### " title
  print ""
  if (length(arr) == 0) {
    print "_暂无数据_"
    print ""
    return
  }
  print "| 排名 | " col_name " | " col_val " |"
  print "| ---: | --- | ---: |"
  PROCINFO["sorted_in"] = "@val_num_desc"
  rank = 0
  for (k in arr) {
    rank++
    printf "| %d | `%s` | %d |\n", rank, k, arr[k]
    if (rank >= limit) break
  }
  print ""
}

END {
  printf "# Linux Kernel 提交统计报告 (%s)\n\n", target_date
  printf "> 统计基准时间: `%s` | 数据来源: `%s`\n\n", ref_time_str, data_source

  print "## 概览\n"
  print "| 时间范围 | 提交总数 | 参与人数 (独立邮箱) | 涉及域名数 |"
  print "| --- | ---: | ---: | ---: |"
  for (i = 1; i <= 3; i++) {
    w = windows[i]
    printf "| %s | %d | %d | %d |\n", label[w], total_commits[w] + 0, unique_users[w] + 0, unique_domains[w] + 0
  }
  print ""

  for (i = 1; i <= 3; i++) {
    w = windows[i]
    printf "## %s\n\n", label[w]
    print_top_section("提交最多的开发者 (Top " top_n ")", "开发者", "提交数", author_commits[w], top_n)
    print_top_section("提交最多的公司/域名 (Top " top_n ")", "邮箱域名", "提交数", domain_commits[w], top_n)
    print_top_section("使用人数最多的邮箱域名 (Top " top_n ")", "邮箱域名", "独立用户数", domain_users[w], top_n)
  }
}
' > "${OUTPUT_FILE}"

echo "Report written to ${OUTPUT_FILE}"
