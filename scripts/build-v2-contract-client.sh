#!/usr/bin/env bash
set -euo pipefail

repo="$(cd "$(dirname "$0")/.." && pwd)"
mkdir -p "$repo/build"
xcrun clang++ -std=c++20 -fobjc-arc -fmodules -dynamiclib -framework AppKit \
	-I"$repo/sdk/include" -I"$repo/sdk/macos" "$repo/sdk/macos/RIBrowser.mm" \
	"$repo/samples/macos/main.mm" -o "$repo/build/libRiarcV2Contract.dylib"
