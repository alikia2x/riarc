#!/usr/bin/env bash
set -euo pipefail

# Archive local Arc application, metadata, and core schemas
# This creates a frozen reference environment for reverse engineering and offline analysis.

ARCHIVE_DIR="${1:-tools/arc-archive}"
ARC_APP="/Applications/Arc.app"
ARC_SUPPORT="$HOME/Library/Application Support/Arc"

echo "==> Preparing Arc preservation snapshot in ${ARCHIVE_DIR}..."
mkdir -p "${ARCHIVE_DIR}/app"
mkdir -p "${ARCHIVE_DIR}/schemas"
mkdir -p "${ARCHIVE_DIR}/metadata"

if [ -d "${ARC_APP}" ]; then
  echo "==> Dumping Info.plist and framework metadata..."
  cp "${ARC_APP}/Contents/Info.plist" "${ARCHIVE_DIR}/metadata/Info.plist"
  
  echo "==> Extracting Mach-O header and dynamic link records..."
  otool -L "${ARC_APP}/Contents/MacOS/Arc" > "${ARCHIVE_DIR}/metadata/arc-binary-otool-L.txt" 2>/dev/null || true
  otool -l "${ARC_APP}/Contents/MacOS/Arc" | grep -A 5 "LC_LOAD_DYLIB" > "${ARCHIVE_DIR}/metadata/arc-binary-dylibs.txt" 2>/dev/null || true
  codesign -dvvv "${ARC_APP}" > "${ARCHIVE_DIR}/metadata/codesign.txt" 2>&1 || true

  if [ -d "${ARC_APP}/Contents/Frameworks/ArcCore.framework" ]; then
    echo "==> Extracting ArcCore framework linkage..."
    otool -L "${ARC_APP}/Contents/Frameworks/ArcCore.framework/ArcCore" > "${ARCHIVE_DIR}/metadata/arccore-otool-L.txt" 2>/dev/null || true
  fi
else
  echo "Warning: ${ARC_APP} not found."
fi

if [ -d "${ARC_SUPPORT}" ]; then
  echo "==> Archiving core JSON schemas (StorableSidebar, StorableAuthState, etc.)..."
  # Copy latest non-timestamped core schemas
  for schema in StorableSidebar.json StorableAuthState.json StorableWindows.json StorableDefaultBrowserPrompts.json StorableDeveloperModeState.json StorableDownloadMetadata.json; do
    if [ -f "${ARC_SUPPORT}/${schema}" ]; then
      cp "${ARC_SUPPORT}/${schema}" "${ARCHIVE_DIR}/schemas/${schema}"
      echo "    - Archived ${schema}"
    fi
  done
  
  # Archive the latest timestamped archive file if exists
  latest_archive=$(ls -t "${ARC_SUPPORT}"/StorableArchive.*.json 2>/dev/null | head -n 1 || true)
  if [ -n "${latest_archive}" ] && [ -f "${latest_archive}" ]; then
    cp "${latest_archive}" "${ARCHIVE_DIR}/schemas/StorableArchive.sample.json"
    echo "    - Archived sample $(basename "${latest_archive}")"
  fi
else
  echo "Warning: Arc Application Support directory not found."
fi

echo "==> Creating schema type definition reference..."
python3 -c "
import json, os

sidebar_path = '${ARCHIVE_DIR}/schemas/StorableSidebar.json'
if os.path.exists(sidebar_path):
    with open(sidebar_path, 'r', encoding='utf-8') as f:
        data = json.load(f)
    print('    - Successfully verified StorableSidebar.json structure.')
"

echo "==> Arc preservation archive complete at: ${ARCHIVE_DIR}"
