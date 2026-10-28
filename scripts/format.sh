#!/usr/bin/env bash
set -euo pipefail

# Format C, C++, Objective-C, and Header files using repository clang-format rules.

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CLANG_FORMAT="${CLANG_FORMAT:-clang-format}"

if ! command -v "${CLANG_FORMAT}" &>/dev/null; then
	echo "Error: ${CLANG_FORMAT} not found in PATH." >&2
	exit 1
fi

echo "==> Formatting C/C++/ObjC source files with ${CLANG_FORMAT}..."

find "${REPO_ROOT}/sdk" "${REPO_ROOT}/samples" -type f \( -name "*.h" -o -name "*.c" -o -name "*.mm" -o -name "*.cpp" \) | while read -r file; do
	"${CLANG_FORMAT}" -i "${file}"
	echo "    Formatted $(basename "${file}")"
done

echo "==> Formatting complete."
