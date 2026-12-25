# Reviewed Chromium Patches

Upstream Chromium sources are modified only through the reviewed unified diffs in this directory. Each version directory holds the complete patch set applied to that exact Chromium source pin (the default pin is `159.0.8154.113`). `scripts/apply-patches.sh` applies them, rejects partial matches, and records the applied set in `.riarc-patches.json` inside the source tree.

## Why Upstream Files Change

The browser host runs Chromium's own `ChromeMain` so rendering, networking, storage, extensions, and helper-process lifecycles remain upstream. Minimal upstream hooks are required where Chromium provides no public embedding hook:

1. Registering `ChromeBrowserMainExtraParts` and forwarding singleton launch and macOS `AppController` events to the SDK.
2. Preventing Chromium from creating its own macOS main menu, `NSWindow` frames, Profile Picker, status tray, or Views dialogs in SDK mode while registering headless `SdkBrowserHost` instances with `BrowserManagerService`.
3. Recognizing SDK-managed `WebContents` in `HistoryTabHelper`, navigation throttles, HTTP authentication login delegates, password save/update bubbles, autofill bubbles, and MV3 extension dialogs and APIs.
4. Retaining browsing history indefinitely (disabling Chromium's 90-day automatic expiration while preserving explicit deletion) and branding the macOS Keychain storage entry as `RiArc Safe Storage`.
5. Resolving the hermetic macOS SDK metadata manifest during GN builds and running Blink bindings generation in single-process mode.

Everything else lives in `sdk/chromium/` and is copied into `src/riarc/sdk/` by `scripts/apply-sdk-overlay.sh`. The overlay owns its directory and is replaced wholesale on every build.

## Patch Inventory (`159.0.8154.113`)

The active `patches/chromium/159.0.8154.113/` set contains 14 reviewed patches (`0001`, `0002`, and `0004` through `0015`). Patch `0003` was retired.

`0001-browser-host-integration.patch`

- `chrome/browser/chrome_browser_main.cc`: includes SDK headers, routes singleton launch commands to `riarc::HandleApplicationSingletonCommand`, and registers `riarc::CreateBrowserMainExtraParts()`.
- `chrome/browser/app_controller_mac.mm`: forwards startup tabs, command dispatch, and Dock reopen to the SDK before Chromium acts on them, and guards bookmark menu bridge initialization when stock menus are absent.
- `chrome/browser/BUILD.gn`: adds all 18 modular `//riarc/sdk/chromium/*.cc/.mm` adapter sources and their GN dependencies to `//chrome/browser:core`.

`0002-blink-bindings-single-process.patch`

- `third_party/blink/renderer/bindings/BUILD.gn`: passes `--single_process` to the bindings generator to avoid nested multiprocessing deadlocks on the build host.

`0004-sdk-history.patch`

- `chrome/browser/history/history_tab_helper.cc`: accepts SDK-managed `WebContents` through `riarc::IsSDKWebContents`, preserving Chromium's history recording and profile policies.

`0005-framework-exports.patch`

- `chrome/app/framework.exports`: exports `_ri_engine_run` so the native Swift client executable links `Chromium Framework` and starts the engine.

`0006-framework-order.patch`

- `chrome/app/framework.order`: places `_ri_engine_run` ahead of `_ChromeMain`, keeping `_ChromeMain` last as required by Chromium's framework order verification.

`0007-hermetic-mac-sdk.patch`

- `build/config/apple/sdk_info.py`: resolves `RIARC_HERMETIC_SDK_PATH` or `<cwd>/sdk/MacOSX.sdk` when `platform == 'macosx'` and `--developer_dir` is unset, reading SDK and Xcode metadata from the adjacent `riarc-sdk-metadata.json`.
- `build/mac/find_sdk.py`: resolves the same hermetic macOS SDK and `riarc-sdk-metadata.json` manifest instead of scanning host Xcode directories.

`0008-os-crypt-keychain-service.patch`

- `components/os_crypt/common/keychain_password_mac.mm`: sets the macOS Keychain service name to `"RiArc Safe Storage"` and account name to `"RiArc"`.

`0009-sdk-navigation-throttle.patch`

- `chrome/browser/chrome_content_browser_client_navigation_throttles.cc`: registers SDK navigation policy throttles via `riarc::MaybeAddSDKNavigationThrottles(registry)` to support Peek cross-origin link interception.

`0010-headless-app-controller-and-window-guards.patch`

- `chrome/browser/chrome_browser_main_mac.mm`: skips stock Chromium `BuildMainMenu` and app shim socket startup in SDK mode.
- `chrome/browser/app_controller_mac.mm`: guards key-equivalent pre-search hooks, main-menu notification observers, share menu initialization, quit confirmation, window activation, Handoff, Dock commands, preferences/about actions, and WebAuthentication session requests in SDK mode.
- `chrome/browser/ui/views/profiles/profile_picker_view.cc`, `chrome/browser/ui/browser_window/internal/create_browser_window_non_android.cc`, `chrome/browser/ui/browser.cc`, `chrome/browser/ui/views/frame/browser_window_factory.cc`, and `chrome/browser/ui/cocoa/status_icons/status_tray_mac.mm`: block Chromium-created Profile Picker, `BrowserWindow`, Views frame, and status tray instances when running headless in SDK mode.

`0011-headless-browser-host-and-webui-guards.patch`

- `chrome/browser/ui/browser_manager_service.h` and `chrome/browser/ui/browser_manager_service.cc`: add `AddExternalBrowser` and `RemoveExternalBrowser` so externally owned headless `SdkBrowserHost` instances participate in Chromium's profile browser collections.
- `chrome/browser/ui/webui/settings/settings_clear_browsing_data_handler.cc`, `chrome/browser/ui/browser_commands.cc`, `chrome/browser/ui/tab_contents/core_tab_helper.cc`, `chrome/browser/ui/toolbar/cast/cast_toolbar_button_controller.cc`, and `chrome/browser/ui/toolbar/pinned_toolbar/pinned_translate_action_listener.cc`: guard WebUI, tab helper, and toolbar code paths against headless SDK windows that have no `BrowserView` or `TabStripModel`.

`0012-headless-extensions-interception.patch`

- `chrome/browser/ui/views/extensions/extension_install_dialog_view.cc`, `chrome/browser/ui/extensions/extension_uninstall_dialog_impl.cc`, `chrome/browser/ui/extensions/extension_install_blocked_dialog.cc`, `chrome/browser/ui/extensions/extension_install_friction_dialog.cc`, `chrome/browser/ui/extensions/extension_install_ui_desktop.cc`, and `chrome/browser/ui/extensions/reload_page_dialog_controller.cc`: route MV3 extension install, uninstall, blocked, friction, completion, and reload-page dialogs to SDK callbacks.
- `chrome/browser/extensions/extension_context_menu_model.cc`, `chrome/browser/extensions/api/extension_action/extension_action_api.cc`, `chrome/browser/ui/navigator/browser_navigator.cc`, `chrome/browser/ui/singleton_tabs.cc`, `chrome/browser/extensions/api/tabs/windows_api.cc`, `chrome/browser/extensions/api/tabs/tabs_api.cc`, `chrome/browser/extensions/api/developer_private/developer_private_functions.cc`, and `chrome/browser/devtools/devtools_window.cc`: route extension popups, navigation, singleton tabs, `chrome.windows`/`chrome.tabs` calls, and extension DevTools triggers through the SDK headless host.

`0013-unlimited-history-retention.patch`

- `components/history/core/browser/expire_history_backend.h`, `components/history/core/browser/expire_history_backend.cc`, `components/history/core/browser/history_backend.h`, and `components/history/core/browser/history_backend.cc`: pass `base::TimeDelta::Max()` to `StartExpiringOldStuff` so browsing history is retained indefinitely while explicit deletions still work, and add `HistoryBackend::CommitImportedHistory` for batch history imports.

`0014-sdk-login-delegate.patch`

- `chrome/browser/chrome_content_browser_client.cc`: routes HTTP Basic, Digest, and Proxy authentication challenges on SDK tabs to `riarc::CreateSDKLoginDelegate`.

`0015-sdk-password-and-autofill-prompts.patch`

- `chrome/browser/ui/passwords/manage_passwords_ui_controller.cc`: routes password save and update bubbles on SDK tabs to `riarc::ShowSDKPasswordPrompt` and `riarc::HideSDKPasswordPrompt`, and null-checks `BrowserUserEducationInterface::From(browser)`.
- `chrome/browser/ui/autofill/address_bubbles_controller.cc`: resolves `AutofillBubbleHandler` through `BrowserWindowInterface` unowned user data when no `BrowserWindow` exists, and guards iOS desktop promo lookups without a `BrowserView`.

The SDK adapter sources compile inside `//chrome/browser:core` rather than a separate GN target because `//chrome/browser` is not visible to new targets and GN rejects a `browser` to `SDK` to `browser` dependency cycle. See [sdk/README.md](../../sdk/README.md).

## Rules

- Every patch is a unified diff rooted at the Chromium `src/` directory, created against the pristine archive for that version rather than an edited tree.
- Patches are version-scoped. `patches/chromium/<version>/` is authoritative. `patches/chromium/<milestone>/` is used only for changes that apply identically to every pin of that milestone.
- A patch must either apply cleanly or already be applied. Any other outcome aborts the build because upstream anchors moved and require manual review.
- No build script may edit upstream sources by ad-hoc text substitution.

## Adding or Rebasing a Patch

1. Extract the pristine files for the target version from the cached archive under `engine/cache/downloads/`.
2. Edit the working source and generate a unified diff against the pristine copy:

   ```sh
   diff -u --label a/chrome/browser/app_controller_mac.mm \
           --label b/chrome/browser/app_controller_mac.mm \
           pristine/app_controller_mac.mm working/app_controller_mac.mm
   ```

3. Add the patch file to `patches/chromium/<version>/` and verify clean application against a pristine tree:

   ```sh
   scripts/apply-patches.sh --source /path/to/pristine/src --version 159.0.8154.113 --check
   ```

4. Apply the full patch set to a pristine copy and confirm the resulting tree matches the reviewed working tree.
