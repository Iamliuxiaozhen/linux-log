#!/usr/bin/env bash
set -euo pipefail

# Smoke test for incremental collect_log.sh and multi-dir analyze_log.sh.

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"

TMP_DIR="$(mktemp -d)"
cleanup() {
  rm -rf "${TMP_DIR}"
}
trap cleanup EXIT

TEST_REPO="${TMP_DIR}/repo"
TEST_LOG_ROOT="${TMP_DIR}/log"
TEST_REPORT="${TMP_DIR}/2099-01-01.md"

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

# Historical commits -> should go into log/base/
make_commit "Old" "old@legacy.org" "2097-11-27T10:00:00+0000" "commit 1 400d ago"
make_commit "Eve" "eve@redhat.com" "2098-09-23T10:00:00+0000" "commit 2 100d ago"
make_commit "Carol" "carol@gmail.com" "2098-12-17T10:00:00+0000" "commit 3 15d ago"
make_commit "Dave" "dave@gmail.com" "2098-12-18T10:00:00+0000" "commit 4 14d ago"

# 1. Initial run creates log/base/ with multi-chunk splitting and .last_commit
LOG_ROOT="${TEST_LOG_ROOT}" CHUNK_SIZE=300 "${ROOT_DIR}/scripts/collect_log.sh" "2098-12-31" "${TEST_REPO}"

BASE_PARTS=$(ls -1 "${TEST_LOG_ROOT}/base"/log.part.* | wc -l)
if [[ "${BASE_PARTS}" -lt 2 ]]; then
  echo "FAIL: expected >= 2 base chunks, got ${BASE_PARTS}" >&2
  exit 1
fi
if [[ ! -s "${TEST_LOG_ROOT}/.last_commit" ]]; then
  echo "FAIL: expected .last_commit to exist" >&2
  exit 1
fi

# 2. Add new commits on 2099-01-01 and run incremental collection
make_commit "Alice" "alice@intel.com" "2099-01-01T12:00:00+0000" "commit 5 today"
make_commit "Alice" "alice@intel.com" "2099-01-01T14:00:00+0000" "commit 6 today"
make_commit "Bob" "bob@gmail.com" "2099-01-01T15:00:00+0000" "commit 7 today"

LOG_ROOT="${TEST_LOG_ROOT}" CHUNK_SIZE=300 "${ROOT_DIR}/scripts/collect_log.sh" "2099-01-01" "${TEST_REPO}"

INCR_PARTS=$(ls -1 "${TEST_LOG_ROOT}/2099-01-01"/log.part.* | wc -l)
if [[ "${INCR_PARTS}" -lt 1 ]]; then
  echo "FAIL: expected >= 1 incremental chunk, got ${INCR_PARTS}" >&2
  exit 1
fi

# Verify incremental log does NOT contain the old base commit
if grep -q "commit 1 400d ago" "${TEST_LOG_ROOT}/2099-01-01"/log.part.*; then
  echo "FAIL: incremental log should not duplicate base commits" >&2
  exit 1
fi

# 3. Run analyze_log.sh across both log/base/ and log/2099-01-01/
LOG_ROOT="${TEST_LOG_ROOT}" "${ROOT_DIR}/scripts/analyze_log.sh" "2099-01-01" "${TEST_REPORT}"

assert_contains() {
  local pattern="$1"
  if ! grep -qF "${pattern}" "${TEST_REPORT}"; then
    echo "FAIL: expected report to contain: ${pattern}" >&2
    cat "${TEST_REPORT}" >&2
    exit 1
  fi
}

# Verify overview counts: 1d=3, 30d=5, 365d=6
assert_contains "| 当天 (24小时内) | 3 | 2 | 2 |"
assert_contains "| 近一月 (30天内) | 5 | 4 | 2 |"
assert_contains "| 近一年 (365天内) | 6 | 5 | 3 |"
assert_contains '`Alice <alice@intel.com>` | 2 |'
assert_contains '`gmail.com` | 3 |'

echo "PASS: all smoke tests passed (base=${BASE_PARTS} chunks, incremental=${INCR_PARTS} chunks)."
