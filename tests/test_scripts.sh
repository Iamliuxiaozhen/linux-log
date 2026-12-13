#!/usr/bin/env bash
set -euo pipefail

# Smoke test for collect_log.sh and analyze_log.sh using a temporary git repo.

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"

TMP_DIR="$(mktemp -d)"
cleanup() {
  rm -rf "${TMP_DIR}"
  rm -rf "${ROOT_DIR}/log/2099-01-01" "${ROOT_DIR}/stats/2099-01-01.md"
}
trap cleanup EXIT

TEST_REPO="${TMP_DIR}/repo"
git init -q "${TEST_REPO}"

make_commit() {
  local name="$1"
  local email="$2"
  local date_str="$3"
  local msg="$4"
  echo "${msg}" >> "${TEST_REPO}/file.txt"
  git -C "${TEST_REPO}" add file.txt
  GIT_AUTHOR_NAME="${name}" \
  GIT_AUTHOR_EMAIL="${email}" \
  GIT_AUTHOR_DATE="${date_str}" \
  GIT_COMMITTER_NAME="${name}" \
  GIT_COMMITTER_EMAIL="${email}" \
  GIT_COMMITTER_DATE="${date_str}" \
  git -C "${TEST_REPO}" -c commit.gpgsign=false commit -q -m "${msg}"
}

# Reference date: 2099-01-01 23:59:59 UTC
# Today (within 24h):
make_commit "Alice" "alice@intel.com" "2099-01-01T12:00:00+0000" "commit 1 today"
make_commit "Alice" "alice@intel.com" "2099-01-01T14:00:00+0000" "commit 2 today"
make_commit "Bob" "bob@gmail.com" "2099-01-01T15:00:00+0000" "commit 3 today"

# Within 30 days (15 days ago):
make_commit "Carol" "carol@gmail.com" "2098-12-17T10:00:00+0000" "commit 4 15d ago"
make_commit "Dave" "dave@gmail.com" "2098-12-18T10:00:00+0000" "commit 5 14d ago"

# Within 365 days (100 days ago):
make_commit "Eve" "eve@redhat.com" "2098-09-23T10:00:00+0000" "commit 6 100d ago"

# Outside 365 days (400 days ago):
make_commit "Old" "old@legacy.org" "2097-11-27T10:00:00+0000" "commit 7 400d ago"

# Run collect_log.sh with small CHUNK_SIZE to verify multi-chunk splitting
CHUNK_SIZE=300 "${ROOT_DIR}/scripts/collect_log.sh" "2099-01-01" "${TEST_REPO}"

PART_COUNT=$(ls -1 "${ROOT_DIR}/log/2099-01-01"/log.part.* | wc -l)
if [[ "${PART_COUNT}" -lt 2 ]]; then
  echo "FAIL: expected >= 2 chunks, got ${PART_COUNT}" >&2
  exit 1
fi

# Run analyze_log.sh
"${ROOT_DIR}/scripts/analyze_log.sh" "2099-01-01" "${ROOT_DIR}/stats/2099-01-01.md"

REPORT="${ROOT_DIR}/stats/2099-01-01.md"

assert_contains() {
  local pattern="$1"
  if ! grep -qF "${pattern}" "${REPORT}"; then
    echo "FAIL: expected report to contain: ${pattern}" >&2
    cat "${REPORT}" >&2
    exit 1
  fi
}

# Verify overview counts: 1d=3, 30d=5, 365d=6
assert_contains "| 当天 (24小时内) | 3 | 2 | 2 |"
assert_contains "| 近一月 (30天内) | 5 | 4 | 2 |"
assert_contains "| 近一年 (365天内) | 6 | 5 | 3 |"
assert_contains '`Alice <alice@intel.com>` | 2 |'
assert_contains '`gmail.com` | 3 |'

echo "PASS: all smoke tests passed (${PART_COUNT} chunks generated and analyzed)."
