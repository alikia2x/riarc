#import "RIBrowser.h"
static NSString* RIString(const char* value) {
  return value ? ([NSString stringWithUTF8String:value] ?: @"") : @"";
}
@implementation RIBrowser {
  const ri_api_v1* _api;
  NSDictionary* _information;
}
static void RIReceive(void* context, const ri_event* event) {
  RIBrowser* browser = (__bridge RIBrowser*)context;
  RIEventHandler handler = browser.eventHandler;
  if (!handler || event->struct_size < sizeof(ri_event))
    return;
  NSArray* names = @[
    @"unknown", @"profile_ready", @"navigation_started", @"navigation_finished",
    @"title_changed", @"script_result", @"popup_created",
    @"renderer_terminated", @"close_requested", @"app_reopen_requested",
    @"open_url_requested", @"new_tab_requested", @"new_window_requested"
  ];
  NSString* type =
      (NSUInteger)event->type < names.count ? names[event->type] : names[0];
  NSMutableDictionary* value = [@{
    @"type" : type,
    @"profile" : @(event->profile),
    @"tab" : @(event->tab),
    @"related_tab" : @(event->related_tab),
    @"request_id" : @(event->request_id),
    @"code" : @(event->code),
    @"url" : RIString(event->url),
    @"text" : RIString(event->text)
  } mutableCopy];
  if (event->type == RI_TITLE_CHANGED)
    value[@"title"] = RIString(event->text);
  if (event->type == RI_SCRIPT_RESULT)
    value[@"json"] = RIString(event->text);
  handler(value);
}
- (instancetype)initWithAPI:(const ri_api_v1*)api {
  if (!api || api->api_version != RI_API_VERSION ||
      api->struct_size < sizeof(ri_api_v1))
    return nil;
  if ((self = [super init])) {
    _api = api;
    ri_sdk_info info = {};
    info.struct_size = sizeof(info);
    if (_api->get_info(&info) != RI_OK)
      return nil;
    _information = @{
      @"api_version" : @(info.api_version),
      @"engine" : RIString(info.engine),
      @"engine_version" : RIString(info.engine_version),
      @"engine_revision" : RIString(info.engine_revision),
      @"capabilities" : @(info.capabilities)
    };
    if (_api->set_event_callback(RIReceive, (__bridge void*)self) != RI_OK)
      return nil;
  }
  return self;
}
- (NSDictionary*)information {
  return _information;
}
- (ri_handle)openProfile:(NSString*)key {
  ri_handle handle = 0;
  if (_api)
    _api->profile_open(key.UTF8String, &handle);
  return handle;
}
- (ri_handle)createTabInProfile:(ri_handle)profile URL:(NSString*)url {
  ri_handle handle = 0;
  if (_api)
    _api->tab_create(profile, url.UTF8String, &handle);
  return handle;
}
- (ri_status)closeProfile:(ri_handle)p {
  return _api ? _api->profile_close(p) : RI_NOT_READY;
}
- (ri_status)closeTab:(ri_handle)t {
  return _api ? _api->tab_close(t) : RI_NOT_READY;
}
- (ri_status)attachTab:(ri_handle)t toView:(NSView*)view {
  ri_status status = _api ? _api->tab_attach(t, (__bridge void*)view) : RI_NOT_READY;
  // Older SDK hosts mark initially-hidden contents' outer NSView hidden but
  // only notify the renderer on attach. Keep the Cocoa facade usable with
  // those hosts; the engine-side attach now synchronizes both states too.
  if (status == RI_OK && view)
    view.subviews.lastObject.hidden = NO;
  return status;
}
- (ri_status)setTab:(ri_handle)t visible:(BOOL)v {
  return _api ? _api->tab_set_visible(t, v) : RI_NOT_READY;
}
- (ri_status)focusTab:(ri_handle)t {
  return _api ? _api->tab_focus(t) : RI_NOT_READY;
}
- (ri_status)navigateTab:(ri_handle)t URL:(NSString*)url {
  return _api ? _api->tab_navigate(t, url.UTF8String) : RI_NOT_READY;
}
- (ri_status)goBack:(ri_handle)t {
  return _api ? _api->tab_back(t) : RI_NOT_READY;
}
- (ri_status)goForward:(ri_handle)t {
  return _api ? _api->tab_forward(t) : RI_NOT_READY;
}
- (ri_status)reload:(ri_handle)t {
  return _api ? _api->tab_reload(t) : RI_NOT_READY;
}
- (ri_status)evaluateTab:(ri_handle)t
                 request:(uint64_t)r
                  script:(NSString*)script {
  return _api ? _api->tab_evaluate_javascript(t, r, script.UTF8String)
              : RI_NOT_READY;
}
- (void)quit {
  if (_api)
    _api->request_quit();
}
- (void)stopEvents {
  if (_api)
    _api->set_event_callback(NULL, NULL);
  self.eventHandler = nil;
}
- (void)invalidate {
  [self stopEvents];
  _api = nullptr;
}
- (void)dealloc {
  [self invalidate];
}
@end
