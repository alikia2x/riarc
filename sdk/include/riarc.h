/* Riarc browser SDK, ABI 1. No Chromium headers are part of this interface. */
#ifndef RIARC_SDK_H
#define RIARC_SDK_H
#include <stddef.h>
#include <stdint.h>
#ifdef __cplusplus
extern "C" {
#endif
#define RI_API_VERSION 1u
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
typedef enum ri_renderer_exit_reason {
  RI_RENDERER_EXIT_UNKNOWN = 0,
  RI_RENDERER_EXIT_NORMAL = 1,
  RI_RENDERER_EXIT_ABNORMAL = 2,
  RI_RENDERER_EXIT_CRASHED = 3,
  RI_RENDERER_EXIT_KILLED = 4,
  RI_RENDERER_EXIT_OUT_OF_MEMORY = 5,
  RI_RENDERER_EXIT_LAUNCH_FAILED = 6
} ri_renderer_exit_reason;
enum {
  RI_CAP_NATIVE_VIEW = 1u << 0,
  RI_CAP_PERSISTENT_PROFILES = 1u << 1,
  RI_CAP_NAVIGATION = 1u << 2,
  RI_CAP_JAVASCRIPT = 1u << 3,
  RI_CAP_POPUP_CONTENTS = 1u << 4,
  RI_CAP_APPLICATION_EVENTS = 1u << 5
};
typedef struct ri_sdk_info {
  uint32_t struct_size;
  uint32_t api_version;
  uint64_t capabilities;
  const char* engine;          /* "chromium" */
  const char* engine_version;  /* Compiled Chromium version. */
  const char* engine_revision; /* Compiled Chromium last-change identifier. */
} ri_sdk_info;
typedef struct ri_event {
  uint32_t struct_size;
  ri_event_type type;
  ri_handle profile; /* Application requests use profile=tab=0. */
  ri_handle tab;
  ri_handle related_tab; /* POPUP_CREATED: child handle; tab is its opener. */
  uint64_t request_id;
  int32_t code;     /* Net error, ri_renderer_exit_reason, or ri_status. */
  const char* text; /* Title or JSON result, valid in callback only. */
  const char* url;  /* UTF-8, valid in callback only. */
} ri_event;
typedef void (*ri_event_callback)(void* context, const ri_event* event);

/* All calls and events run on the browser's AppKit main/UI thread. Events are
 * queued and never called inside the originating API call. Handles are unique
 * for a process lifetime and are invalid immediately after close returns.
 * Closing an object discards its queued callbacks. A popup handoff belongs to
 * its child and can report an already-closed opener. Cancelling a handoff by
 * replacing the callback destroys the unexposed child. Callback strings are
 * borrowed; copy them before returning. No client code or context may be
 * unloaded until set_event_callback(NULL, NULL) returns. Profiles may close
 * only after all their tabs close; this releases the SDK lease, without
 * deleting on-disk data. NSView ownership stays in the engine; attach(NULL)
 * detaches. The caller owns the parent NSView and must detach before destroying
 * it. */
typedef struct ri_api_v1 {
  uint32_t struct_size;
  uint32_t api_version;
  ri_status (*get_info)(ri_sdk_info* info);
  ri_status (*set_event_callback)(ri_event_callback callback, void* context);
  /* profile_key: [A-Za-z0-9_-], 1..64 chars, relative to --user-data-dir. */
  ri_status (*profile_open)(const char* profile_key, ri_handle* profile);
  ri_status (*profile_close)(ri_handle profile);
  ri_status (*tab_create)(ri_handle profile, const char* url, ri_handle* tab);
  ri_status (*tab_close)(ri_handle tab);
  ri_status (*tab_attach)(ri_handle tab, void* parent_nsview);
  ri_status (*tab_set_visible)(ri_handle tab, int visible);
  ri_status (*tab_focus)(ri_handle tab);
  ri_status (*tab_navigate)(ri_handle tab, const char* url);
  ri_status (*tab_back)(ri_handle tab);
  ri_status (*tab_forward)(ri_handle tab);
  ri_status (*tab_reload)(ri_handle tab);
  /* Isolated-world JS is privileged application code, never untrusted page
   * input. Results are JSON encoded. Navigation may cancel an outstanding
   * request. */
  ri_status (*tab_evaluate_javascript)(ri_handle tab,
                                       uint64_t request_id,
                                       const char* script);
  ri_status (*request_quit)(void);
} ri_api_v1;

/* Engine entry point. Clients normally receive its table at startup,
 * so they need no link-time dependency on Chromium or this symbol. */
const ri_api_v1* ri_get_api(uint32_t requested_version);
/* The independent native client dylib exports these two symbols. */
typedef int (*ri_client_start_fn)(const ri_api_v1* api);
typedef void (*ri_client_stop_fn)(void);
#ifdef __cplusplus
}
#endif
#endif
