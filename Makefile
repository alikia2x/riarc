# riarc project automation and verification tasks
# Indentation standard: Real tabs (\t)

CLANG_FORMAT ?= clang-format
PYTHON ?= python3

.PHONY: all help format format-check lang-check boundary-check test lint archive-arc sdk client package sample smoke run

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

## package: Repackage the built engine as build/Riarc.app without rebuilding
package:
	@./scripts/package-app.sh

## client: Build the native macOS client library
client:
	@./scripts/build-client.sh

## sample: Build the sample client library (Objective-C++)
sample:
	@mkdir -p build
	@xcrun clang++ -std=c++20 -fobjc-arc -fmodules -dynamiclib -framework AppKit \
		-I"sdk/include" -I"sdk/macos" \
		sdk/macos/RIBrowser.mm samples/macos/main.mm \
		-o build/libRiarcSample.dylib
	@echo "Built build/libRiarcSample.dylib"

## smoke: Run the SDK contract smoke test against the packaged Riarc.app
smoke: sample package
	@mkdir -p build
	@engine_version="$$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' build/Riarc.app/Contents/Info.plist)"; \
	$(PYTHON) tests/run_sdk_contract.py \
		--engine "$$engine_version=build/Riarc.app/Contents/MacOS/RiArc" \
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
	@mkdir -p build
	@xcrun swiftc -target "$$(uname -m)-apple-macos13.0" -import-objc-header sdk/include/riarc.h $$(find client/macos -name "*.swift" -not -path "*/App/*" | sort) $$(find tests/macos -name "*.swift" | sort) -lsqlite3 -o build/riarc-layout-tests
	@build/riarc-layout-tests

## lint: Run all verification checks (formatting, language, boundaries, unit tests)
lint: format-check lang-check boundary-check test
	@echo "==> All lint and verification checks passed."

## archive-arc: Create a snapshot of local Arc metadata and schemas
archive-arc:
	@./scripts/archive-arc.sh
