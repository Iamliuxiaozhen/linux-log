#!/usr/bin/env bash
set -euo pipefail

# Collect Linux kernel git log and split into <=100MB line-aligned chunks.
# Usage:
#   ./scripts/collect_log.sh [TARGET_DATE] [LINUX_REPO_DIR]

TARGET_DATE="${1:-$(date -u +%Y-%m-%d)}"
LINUX_REPO_DIR="${2:-}"
LINUX_REPO_URL="${LINUX_REPO_URL:-https://github.com/torvalds/linux.git}"
CHUNK_SIZE="${CHUNK_SIZE:-100MB}"

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"
OUT_DIR="${ROOT_DIR}/log/${TARGET_DATE}"

TMP_DIR="$(mktemp -d)"
cleanup() {
  rm -rf "${TMP_DIR}"
}
trap cleanup EXIT

if [[ -z "${LINUX_REPO_DIR}" ]]; then
  LINUX_REPO_DIR="${TMP_DIR}/linux.git"
  echo "Cloning ${LINUX_REPO_URL} (bare, blobless) into ${LINUX_REPO_DIR}..."
  git clone --bare --filter=blob:none "${LINUX_REPO_URL}" "${LINUX_REPO_DIR}"
fi

if [[ ! -d "${LINUX_REPO_DIR}" ]]; then
  echo "Error: LINUX_REPO_DIR does not exist: ${LINUX_REPO_DIR}" >&2
  exit 1
fi

RAW_LOG="${TMP_DIR}/log"
echo "Generating git log from ${LINUX_REPO_DIR}..."
LC_ALL=C git -C "${LINUX_REPO_DIR}" log --format=medium --date=default > "${RAW_LOG}"

mkdir -p "${OUT_DIR}"
rm -f "${OUT_DIR}"/log.part.*

echo "Splitting log into ${CHUNK_SIZE} chunks under ${OUT_DIR}..."
split -C "${CHUNK_SIZE}" -d -a 3 "${RAW_LOG}" "${OUT_DIR}/log.part."

echo "Generated chunks:"
ls -lh "${OUT_DIR}"/log.part.*
