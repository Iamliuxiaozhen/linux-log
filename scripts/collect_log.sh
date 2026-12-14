#!/usr/bin/env bash
set -euo pipefail

# Collect Linux kernel git log and split into <=100MB line-aligned chunks.
# Defaults to incremental mode:
#   - Initial run (no log/.last_commit): exports full history to log/base/
#   - Subsequent runs: exports only commits in <last_commit>..HEAD to log/YYYY-MM-DD/
# Set MODE=full to force a full export into log/YYYY-MM-DD/.
#
# Usage:
#   ./scripts/collect_log.sh [TARGET_DATE] [LINUX_REPO_DIR]

TARGET_DATE="${1:-$(date -u +%Y-%m-%d)}"
LINUX_REPO_DIR="${2:-}"
LINUX_REPO_URL="${LINUX_REPO_URL:-https://github.com/torvalds/linux.git}"
CHUNK_SIZE="${CHUNK_SIZE:-100MB}"
MODE="${MODE:-incremental}"

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"
LOG_ROOT="${LOG_ROOT:-${ROOT_DIR}/log}"
STATE_FILE="${STATE_FILE:-${LOG_ROOT}/.last_commit}"

TMP_DIR="$(mktemp -d)"
cleanup() {
  rm -rf "${TMP_DIR}"
}
trap cleanup EXIT

if [[ -z "${LINUX_REPO_DIR}" ]]; then
  LINUX_REPO_DIR="${TMP_DIR}/linux.git"
  echo "Cloning ${LINUX_REPO_URL} (bare, blobless, single-branch) into ${LINUX_REPO_DIR}..."
  git clone --bare --filter=blob:none --single-branch --no-tags "${LINUX_REPO_URL}" "${LINUX_REPO_DIR}"
fi

if [[ ! -d "${LINUX_REPO_DIR}" ]]; then
  echo "Error: LINUX_REPO_DIR does not exist: ${LINUX_REPO_DIR}" >&2
  exit 1
fi

HEAD_SHA="$(git -C "${LINUX_REPO_DIR}" rev-parse HEAD)"
RAW_LOG="${TMP_DIR}/log"
OUT_DIR=""

if [[ "${MODE}" == "full" ]]; then
  OUT_DIR="${LOG_ROOT}/${TARGET_DATE}"
  echo "Generating full git log from ${LINUX_REPO_DIR}..."
  LC_ALL=C git -C "${LINUX_REPO_DIR}" log --format=medium --date=default > "${RAW_LOG}"
elif [[ -s "${STATE_FILE}" ]]; then
  LAST_COMMIT="$(tr -d '[:space:]' < "${STATE_FILE}")"
  if [[ "${LAST_COMMIT}" == "${HEAD_SHA}" ]]; then
    echo "No new commits since ${LAST_COMMIT}."
    exit 0
  fi
  if git -C "${LINUX_REPO_DIR}" cat-file -e "${LAST_COMMIT}^{commit}" 2>/dev/null; then
    OUT_DIR="${LOG_ROOT}/${TARGET_DATE}"
    echo "Generating incremental git log (${LAST_COMMIT}..HEAD)..."
    LC_ALL=C git -C "${LINUX_REPO_DIR}" log "${LAST_COMMIT}..HEAD" --format=medium --date=default > "${RAW_LOG}"
  else
    echo "Warning: previous commit ${LAST_COMMIT} not found; falling back to full log..." >&2
    OUT_DIR="${LOG_ROOT}/${TARGET_DATE}"
    LC_ALL=C git -C "${LINUX_REPO_DIR}" log --format=medium --date=default > "${RAW_LOG}"
  fi
else
  OUT_DIR="${LOG_ROOT}/base"
  echo "No state file found; generating initial base git log into ${OUT_DIR}..."
  LC_ALL=C git -C "${LINUX_REPO_DIR}" log --format=medium --date=default > "${RAW_LOG}"
fi

if [[ ! -s "${RAW_LOG}" ]]; then
  echo "No log entries to write."
else
  mkdir -p "${OUT_DIR}"
  rm -f "${OUT_DIR}"/log.part.*
  echo "Splitting log into ${CHUNK_SIZE} chunks under ${OUT_DIR}..."
  split -C "${CHUNK_SIZE}" -d -a 3 "${RAW_LOG}" "${OUT_DIR}/log.part."
  echo "Generated chunks:"
  ls -lh "${OUT_DIR}"/log.part.*
fi

mkdir -p "$(dirname "${STATE_FILE}")"
printf '%s\n' "${HEAD_SHA}" > "${STATE_FILE}"
echo "Updated ${STATE_FILE} -> ${HEAD_SHA}"
