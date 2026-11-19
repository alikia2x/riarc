# Reviewed Chromium Patches

Upstream Chromium sources are modified only through the patches in this
directory. Each version directory holds the complete set applied to that exact
source pin. `scripts/apply-patches.sh` applies them, rejects partial matches,
and records the applied set in `.riarc-patches.json` inside the source tree.

## Why Upstream Files Change At All

The browser host runs Chromium's own `ChromeMain` because the rendering,
network, storage, and helper-process lifecycle live there. Four integration
points cannot be expressed through public APIs:

1. `ChromeBrowserMainExtraParts` instances must be registered while
   `chrome_browser_main.cc` assembles the main parts list. There is no extension
   registry for them.
2. Chromium's `AppController` is the `NSApplication` delegate on macOS and
   consumes reopen, open-URL, and command-dispatch events before any embedder
   sees them. The startup path must hand those events to the SDK instead.
3. HistoryTabHelper must recognize SDK-managed WebContents as eligible tabs without requiring Chrome browser windows.
4. Chromium's macOS GN helpers (`sdk_info.py` and `find_sdk.py`) query the host
   Xcode installation by default, embedding host build strings into every
   compiler command line. The hermetic SDK patch resolves macOS SDK and Xcode
   metadata from the repository snapshot when provisioned.

Everything else, including all tab, profile, favicon, script, and view hosting,
lives in `sdk/chromium/` and is copied into `src/riarc/sdk/` by
`scripts/apply-sdk-overlay.sh`. The overlay is not a patch: it owns its
directory and is replaced wholesale on every build.

## Patch Inventory

`0001-browser-host-integration.patch`

- `chrome/browser/chrome_browser_main.cc`: includes the SDK headers, routes
  singleton launch commands to `riarc::HandleApplicationSingletonCommand`, and
  registers `riarc::CreateBrowserMainExtraParts()`.
- `chrome/browser/app_controller_mac.mm`: forwards startup tabs,
  command dispatch, and Dock reopen to the SDK before Chromium acts on them.
- `chrome/browser/BUILD.gn`: adds the SDK adapter sources to
  `//chrome/browser:core` and adds the dependencies those sources need.

`0002-blink-bindings-single-process.patch`

- `third_party/blink/renderer/bindings/BUILD.gn`: passes `--single_process` to
  the bindings generator. Nested multiprocessing in the generator deadlocks on
  this build host.

`0004-sdk-history.patch`

- `chrome/browser/history/history_tab_helper.cc`: accepts SDK-owned contents through `riarc::IsSDKWebContents`, preserving Chromium's history recording implementation and profile policies.

`0005-framework-exports.patch`

- `chrome/app/framework.exports`: exports `_ri_engine_run` so the client executable can link the framework and start the engine.

`0006-framework-order.patch`

- `chrome/app/framework.order`: places `_ri_engine_run` ahead of `_ChromeMain`, which the framework order verification requires to stay last.

`0007-hermetic-mac-sdk.patch`

- `build/config/apple/sdk_info.py`: when `platform == 'macosx'` and `--developer_dir` is unset, resolves `RIARC_HERMETIC_SDK_PATH` or `<cwd>/sdk/MacOSX.sdk` and reads SDK and Xcode metadata from the adjacent `riarc-sdk-metadata.json` instead of querying host `xcodebuild`, `xcrun`, or `sw_vers`.
- `build/mac/find_sdk.py`: resolves the same hermetic macOS SDK and `riarc-sdk-metadata.json` manifest instead of scanning system Xcode SDK directories.

The SDK adapter sources must compile inside `//chrome/browser:core`, not a
separate target, because `//chrome/browser` is not visible to new targets and a
`browser -> SDK -> browser` dependency cycle is rejected by GN. `sdk/README.md`
records the same constraint.

## Rules

- A patch is a unified diff rooted at the Chromium `src/` directory, created
  against the pristine archive for that version, never against a working tree
  that already contains other edits.
- Patches are version scoped. `patches/chromium/<version>/` is authoritative;
  `patches/chromium/<milestone>/` is used only for changes that provably apply to
  every pin of that milestone.
- A patch must either apply cleanly or already be applied. Any other outcome
  aborts the build: the upstream anchors moved and the patch needs review.
- No build script may edit upstream sources by matching text. Substitution
  silently rewrites whatever the anchor happens to match after an upstream
  formatting change, and the resulting diff is never reviewed.

## Adding or Rebasing a Patch

1. Extract the pristine files for the target version from the cached archive in
   `engine/cache/downloads/`.
2. Edit the working source, then generate the diff against the pristine copy:

   ```sh
   diff -u --label a/chrome/browser/app_controller_mac.mm \
           --label b/chrome/browser/app_controller_mac.mm \
           pristine/app_controller_mac.mm working/app_controller_mac.mm
   ```

3. Add the resulting file to `patches/chromium/<version>/` and confirm the patch
   set reproduces the working tree from the pristine archive:

   ```sh
   scripts/apply-patches.sh --source /path/to/pristine/src --check
   ```

4. Run `scripts/apply-patches.sh --source /path/to/pristine/src` on a copy and
   diff the result against the reviewed tree. Both directions must match.
