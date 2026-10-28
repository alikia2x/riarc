# SDK Interface Specification (C ABI & Evolution)

This document specifies the stable C Application Binary Interface (ABI) exported by the Riarc Chromium SDK and used by the native AppKit client.

---

## 1. ABI Version 1 Baseline (`RI_API_VERSION 1`)

Defined in `sdk/include/riarc.h`, this interface represents the frozen baseline for cross-version validation.

### 1.1 Types & Enumerations

```c
typedef uint64_t ri_handle;

typedef enum ri_status {
  RI_OK = 0,
  RI_INVALID_ARGUMENT = 1,
  RI_INVALID_HANDLE = 2,
  RI_WRONG_THREAD = 3,
  RI_NOT_READY = 4,
  RI_BUSY = 5,
  RI_UNSUPPORTED = 6
} ri_status;

typedef enum ri_event_type {
  RI_PROFILE_READY = 1,
  RI_NAVIGATION_STARTED,
  RI_NAVIGATION_FINISHED,
  RI_TITLE_CHANGED,
  RI_SCRIPT_RESULT,
  RI_POPUP_CREATED,
  RI_RENDERER_TERMINATED,
  RI_CLOSE_REQUESTED,
  RI_APP_REOPEN_REQUESTED,
  RI_OPEN_URL_REQUESTED,
  RI_NEW_TAB_REQUESTED,
  RI_NEW_WINDOW_REQUESTED
} ri_event_type;
```

### 1.2 Function Table (`ri_api_v1`)

```c
typedef struct ri_api_v1 {
  uint32_t struct_size;
  uint32_t api_version;

  ri_status (*get_info)(ri_sdk_info* info);
  ri_status (*set_event_callback)(ri_event_callback callback, void* context);

  /* Profile Management */
  ri_status (*profile_open)(const char* profile_key, ri_handle* profile);
  ri_status (*profile_close)(ri_handle profile);

  /* Tab Lifecycle */
  ri_status (*tab_create)(ri_handle profile, const char* url, ri_handle* tab);
  ri_status (*tab_close)(ri_handle tab);

  /* Cocoa View Attachment & State */
  ri_status (*tab_attach)(ri_handle tab, void* parent_nsview);
  ri_status (*tab_set_visible)(ri_handle tab, int visible);
  ri_status (*tab_focus)(ri_handle tab);

  /* Navigation Commands */
  ri_status (*tab_navigate)(ri_handle tab, const char* url);
  ri_status (*tab_back)(ri_handle tab);
  ri_status (*tab_forward)(ri_handle tab);
  ri_status (*tab_reload)(ri_handle tab);

  /* Script Execution */
  ri_status (*tab_evaluate_javascript)(ri_handle tab,
                                       uint64_t request_id,
                                       const char* script);

  ri_status (*request_quit)(void);
} ri_api_v1;
```

---

## 2. Planned ABI Version 2 Extensions

To support richer product features without breaking ABI v1 binary stability, ABI v2 will introduce additional capability flags and event types:

### 2.1 Proposed New Event Types
* `RI_FAVICON_UPDATED`: Notifies client of new Favicon image data/URL.
* `RI_LOAD_PROGRESS_CHANGED`: Delivers double value (0.0 to 1.0) for progress indicators.
* `RI_AUDIO_STATE_CHANGED`: Indicates whether tab is actively playing audio, enabling mute buttons.
* `RI_NAV_STATE_CHANGED`: Supplies `can_go_back` and `can_go_forward` boolean states.
* `RI_PERMISSION_REQUESTED`: Relays camera/microphone/location permission prompts to native dialogs.

### 2.2 Proposed Function Table Additions
```c
/* Tab Visuals & Audio */
ri_status (*tab_set_muted)(ri_handle tab, int muted);

/* In-Page Search */
ri_status (*tab_find)(ri_handle tab, const char* query, int forward);
ri_status (*tab_stop_find)(ri_handle tab, int clear_selection);

/* Download Observation */
ri_status (*set_download_callback)(ri_download_callback callback, void* context);
```

---

## 3. Memory & Lifetime Invariants

1. **Borrow Semantics**: Pointers passed into `ri_event` are owned by the SDK engine and valid only for the duration of the callback. The client must make a deep copy if retaining data.
2. **Handle Invalidation**: Calling `tab_close` or `profile_close` invalidates the handle immediately upon return. Any subsequent API calls referencing that handle return `RI_INVALID_HANDLE`.
3. **Safe Teardown**: Before destroying a parent `NSView`, the client must invoke `tab_attach(tab, NULL)` to disconnect the Cocoa view hierarchy safely.
