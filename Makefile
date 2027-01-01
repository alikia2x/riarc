# riarc project automation and verification tasks
# Indentation standard: Real tabs (\t)

CLANG_FORMAT ?= clang-format
PYTHON ?= python3

.PHONY: all help format format-check lang-check boundary-check test lint archive-arc sdk fetch-sdk verify-sdk package-sdk sdk-digest client package sample smoke run parity-doctor parity-oracle parity-run

all: help

## help: Display this help message
help:
	@echo "Usage: make [target]"
	@echo ""
	@echo "Targets:"
	@grep -E '^## ' $(MAKEFILE_LIST) | sed -e 's/## /  /' -e 's/: /	- /'

## format: Format C, C++, Objective-C source and header files
format:
	@command -v $(CLANG_FORMAT) >/dev/null 2>&1 || { echo "Error: $(CLANG_FORMAT) not found in PATH." >&2; exit 1; }
	@echo "==> Formatting C/C++/ObjC source files with $(CLANG_FORMAT)..."
	@find sdk samples tests/macos -type f \( -name "*.h" -o -name "*.c" -o -name "*.cc" -o -name "*.mm" -o -name "*.cpp" \) -exec $(CLANG_FORMAT) -i {} +
	@echo "==> Formatting complete."

## format-check: Verify formatting without modifying files
format-check:
	@command -v $(CLANG_FORMAT) >/dev/null 2>&1 || { echo "Warning: $(CLANG_FORMAT) not found; skipping format check." >&2; exit 0; }
	@echo "==> Checking code formatting..."
	@find sdk samples tests/macos -type f \( -name "*.h" -o -name "*.c" -o -name "*.cc" -o -name "*.mm" -o -name "*.cpp" \) | while read -r file; do \
		if ! $(CLANG_FORMAT) --dry-run --Werror "$$file" 2>/dev/null; then \
			echo "Formatting violation in: $$file" >&2; \
			echo "Run 'make format' to fix." >&2; \
			exit 1; \
		fi \
	done
	@echo "    Code formatting clean."

## lang-check: Ensure zero non-English characters exist in codebase and docs
lang-check:
	@echo "==> Checking language compliance (zero non-English characters)..."
	@$(PYTHON) scripts/check-language.py

## boundary-check: Verify client sources contain no direct Chromium internal headers
boundary-check:
	@echo "==> Verifying source boundaries..."
	@$(PYTHON) tests/source_boundary.py --scan-dir samples
	@$(PYTHON) tests/source_boundary.py --scan-dir client
	@echo "    Source boundaries clean."

## sdk: Build the engine, apply reviewed patches, and package build/Riarc.app
sdk:
	@./scripts/build-sdk.sh --engine-only

## fetch-sdk: Download, verify SHA-256, and install the prebuilt Chromium.app SDK
fetch-sdk:
	@./scripts/fetch-sdk.sh

## verify-sdk: Verify installed build/Chromium.app against config/sdk-manifest.json
verify-sdk:
	@./scripts/fetch-sdk.sh --verify-only

## package-sdk: Strip, verify, archive, and emit manifest for the built Chromium.app SDK
package-sdk:
	@./scripts/package-sdk.sh

## sdk-digest: Print the computed SDK compatibility digest for the current repo state
sdk-digest:
	@$(PYTHON) scripts/sdk_manifest.py digest

## package: Repackage the built engine as build/Riarc.app without rebuilding
package:
	@./scripts/package-app.sh

## client: Build the native macOS client library
client:
	@./scripts/build-client.sh

## sample: Build the sample client library (Objective-C++)
sample:
	@mkdir -p build
	@$(PYTHON) scripts/macos_sdk.py --exec -- xcrun clang++ -std=c++20 -fobjc-arc -fmodules -dynamiclib -framework AppKit \
		-I"sdk/include" -I"sdk/macos" \
		sdk/macos/RIBrowser.mm samples/macos/main.mm \
		-o build/libRiarcSample.dylib
	@echo "Built build/libRiarcSample.dylib"

## smoke: Run the SDK contract smoke test against an ad-hoc packaged RiarcSmoke.app
smoke: sample
	@mkdir -p build
	@RIARC_CODESIGN_IDENTITY="-" ./scripts/package-app.sh --if-needed --output build/RiarcSmoke.app
	@engine_version="$$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' build/RiarcSmoke.app/Contents/Info.plist)"; \
	$(PYTHON) tests/run_sdk_contract.py \
		--engine "$$engine_version=build/RiarcSmoke.app/Contents/MacOS/RiArc" \
		--client "build/libRiarcSample.dylib" \
		--source-root sdk/include \
		--source-root sdk/macos \
		--source-root samples \
		--source-root tests \
		--client-source-root samples/macos \
		--output build/smoke.json

## run: Build and launch the native riarc browser
run:
	@./scripts/run.sh

## test: Run unit tests for contract validator
test:
	@echo "==> Running contract validator unit tests..."
	@$(PYTHON) -m unittest discover -s tests -p "test_*.py"
	@./scripts/build-client.sh --tests
	@build/riarc-layout-tests

## lint: Run all verification checks (formatting, language, boundaries, unit tests)
lint: format-check lang-check boundary-check test
	@echo "==> All lint and verification checks passed."

## archive-arc: Create a snapshot of local Arc metadata and schemas
archive-arc:
	@./scripts/archive-arc.sh

## parity-doctor: Check readiness of the 3-tier Arc parity verification framework
parity-doctor:
	@$(PYTHON) scripts/arc_parity_suite.py doctor

## parity-oracle: Extract Tier 1 ground-truth assets and symbols from /Applications/Arc.app
parity-oracle:
	@$(PYTHON) scripts/arc_parity_suite.py oracle

## parity-run: Run 3-tier Arc parity verification (optional: SCENARIO=<id> TIER=1,2,3 LIVE=1)
parity-run:
	@$(PYTHON) scripts/arc_parity_suite.py run $(if $(SCENARIO),--scenario $(SCENARIO),) $(if $(TIER),--tier $(TIER),) $(if $(LIVE),--live,)
