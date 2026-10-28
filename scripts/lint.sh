#!/usr/bin/env bash
set -euo pipefail

# Repository linter: checks formatting, character encoding, boundary rules, and unit tests.

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CLANG_FORMAT="${CLANG_FORMAT:-clang-format}"

echo "==> [1/4] Checking code formatting..."
if command -v "${CLANG_FORMAT}" &>/dev/null; then
	find "${REPO_ROOT}/sdk" "${REPO_ROOT}/samples" -type f \( -name "*.h" -o -name "*.c" -o -name "*.mm" -o -name "*.cpp" \) | while read -r file; do
		if ! "${CLANG_FORMAT}" --dry-run --Werror "${file}" 2>/dev/null; then
			echo "Formatting violation in: ${file}" >&2
			echo "Run './scripts/format.sh' to fix." >&2
			exit 1
		fi
	done
	echo "    Code formatting clean."
else
	echo "    clang-format not found; skipping format check."
fi

echo "==> [2/4] Checking language compliance (zero non-English characters in repo)..."
python3 -c "
import os, re, sys
zh_pattern = re.compile(r'[\u4e00-\u9fff]')
violations = 0
for root, dirs, files in os.walk('${REPO_ROOT}'):
	if any(p in root for p in ['/.', '/build', '/__pycache__', '/tools/arc-archive']):
		continue
	for f in files:
		path = os.path.join(root, f)
		with open(path, 'r', encoding='utf-8', errors='ignore') as fp:
			for idx, line in enumerate(fp, 1):
				if zh_pattern.search(line):
					print(f'Language violation at {path}:{idx}: {line.strip()[:60]}', file=sys.stderr)
					violations += 1
if violations > 0:
	print(f'Found {violations} non-English character violations.', file=sys.stderr)
	sys.exit(1)
"
echo "    Language compliance clean."

echo "==> [3/4] Verifying source boundaries (no Chromium internal includes in client)..."
python3 "${REPO_ROOT}/tests/source_boundary.py" --scan-dir "${REPO_ROOT}/samples"
echo "    Source boundaries clean."

echo "==> [4/4] Running contract test validator unit tests..."
python3 -m unittest discover -s "${REPO_ROOT}/tests" -p "test_*.py"
echo "    All unit tests passed."

echo "==> Lint checks completed successfully."
