#!/usr/bin/env bash
set -euo pipefail

repo="$(cd "$(dirname "$0")/.." && pwd)"
mkdir -p "$repo/build"
xcrun clang++ -std=c++20 -fobjc-arc -fmodules -I"$repo/sdk/include" -I"$repo/sdk/macos" \
	-Driarc_client_start=riarc_contract_start -Driarc_client_stop=riarc_contract_stop \
	-c "$repo/samples/macos/main.mm" -o "$repo/build/v2-contract-sample.o"
xcrun clang++ -std=c++20 -fobjc-arc -fmodules -dynamiclib -framework AppKit \
	-I"$repo/sdk/include" -I"$repo/sdk/macos" "$repo/sdk/macos/RIBrowser.mm" \
	"$repo/tests/macos/v2_contract_adapter.mm" "$repo/build/v2-contract-sample.o" \
	-o "$repo/build/libRiarcV2Contract.dylib"
