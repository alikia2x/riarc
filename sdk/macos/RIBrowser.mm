#import "RIBrowser.h"
static NSString *RIString(const char *value) {
	return value ? ([NSString stringWithUTF8String:value] ?: @"") : @"";
}
@implementation RIBrowser {
	const ri_api_v2 *_api;
	NSDictionary *_information;
}
static NSString *RIEventTypeName(ri_event_type eventType) {
	switch (eventType) {
	case RI_PROFILE_READY:
		return @"profile_ready";
	case RI_NAVIGATION_STARTED:
		return @"navigation_started";
	case RI_NAVIGATION_FINISHED:
		return @"navigation_finished";
	case RI_TITLE_CHANGED:
		return @"title_changed";
	case RI_SCRIPT_RESULT:
		return @"script_result";
	case RI_POPUP_CREATED:
		return @"popup_created";
	case RI_RENDERER_TERMINATED:
		return @"renderer_terminated";
	case RI_CLOSE_REQUESTED:
		return @"close_requested";
	case RI_APP_REOPEN_REQUESTED:
		return @"app_reopen_requested";
	case RI_OPEN_URL_REQUESTED:
		return @"open_url_requested";
	case RI_NEW_TAB_REQUESTED:
		return @"new_tab_requested";
	case RI_NEW_WINDOW_REQUESTED:
		return @"new_window_requested";
	case RI_FAVICON_CHANGED:
		return @"favicon_changed";
	case RI_LOAD_PROGRESS_CHANGED:
		return @"load_progress_changed";
	case RI_NAV_STATE_CHANGED:
		return @"navigation_state_changed";
	case RI_AUDIO_STATE_CHANGED:
		return @"audio_state_changed";
	case RI_NAVIGATION_POLICY_REQUESTED:
		return @"navigation_policy_requested";
	case RI_CONTEXT_MENU_REQUESTED:
		return @"context_menu_requested";
	case RI_PERMISSION_REQUESTED:
		return @"permission_requested";
	case RI_FIND_RESULT:
		return @"find_result";
	case RI_DOWNLOAD_UPDATED:
		return @"download_updated";
	case RI_ZOOM_CHANGED:
		return @"zoom_changed";
	case RI_RENDERER_UNRESPONSIVE:
		return @"renderer_unresponsive";
	case RI_RENDERER_RESPONSIVE:
		return @"renderer_responsive";
	case RI_DEVTOOLS_STATE_CHANGED:
		return @"devtools_state_changed";
	default:
		return @"unknown";
	}
}
static void RIReceive(void *context, const ri_event *event) {
	RIBrowser *browser = (__bridge RIBrowser *)context;
	RIEventHandler handler = browser.eventHandler;
	if (!handler || event->struct_size < sizeof(ri_event))
		return;
	NSString *type = RIEventTypeName(event->type);
	NSMutableDictionary *value = [@{
		@"type": type,
		@"profile": @(event->profile),
		@"tab": @(event->tab),
		@"related_tab": @(event->related_tab),
		@"request_id": @(event->request_id),
		@"code": @(event->code),
		@"url": RIString(event->url),
		@"text": RIString(event->text)
	} mutableCopy];
	if (event->type == RI_TITLE_CHANGED)
		value[@"title"] = RIString(event->text);
	if (event->type == RI_SCRIPT_RESULT)
		value[@"json"] = RIString(event->text);
	if (event->type == RI_FAVICON_CHANGED) {
		NSData *png = [NSData dataWithBytes:event->favicon_png length:event->favicon_png_size];
		value[@"favicon_png_base64"] = [png base64EncodedStringWithOptions:0];
		value[@"favicon_png_size"] = @(event->favicon_png_size);
	}
	handler(value);
}
- (instancetype)initWithAPI:(const ri_api_v2 *)api {
	if (!api || api->api_version != RI_API_VERSION_2)
		return nil;
	if ((self = [super init])) {
		_api = api;
		ri_sdk_info info = {};
		info.struct_size = sizeof(info);
		if (_api->get_info(&info) != RI_OK)
			return nil;
		const BOOL hasClearSiteData =
			_api->struct_size >= offsetof(ri_api_v2, profile_clear_site_data) +
									 sizeof(_api->profile_clear_site_data) &&
			_api->profile_clear_site_data != NULL;
		const BOOL hasClearSiteCache =
			_api->struct_size >= offsetof(ri_api_v2, profile_clear_site_cache) +
									 sizeof(_api->profile_clear_site_cache) &&
			_api->profile_clear_site_cache != NULL;
		const BOOL hasClearSiteCookies =
			_api->struct_size >= offsetof(ri_api_v2, profile_clear_site_cookies) +
									 sizeof(_api->profile_clear_site_cookies) &&
			_api->profile_clear_site_cookies != NULL;
		NSMutableDictionary *siteClearingValidation = [NSMutableDictionary dictionary];
		if (hasClearSiteCache) {
			siteClearingValidation[@"invalid_origin_cache"] =
				@(_api->profile_clear_site_cache(0, "not-a-url"));
			siteClearingValidation[@"invalid_handle_cache"] =
				@(_api->profile_clear_site_cache(0, "https://example.com"));
		}
		if (hasClearSiteCookies) {
			siteClearingValidation[@"invalid_origin_cookies"] =
				@(_api->profile_clear_site_cookies(0, "not-a-url"));
			siteClearingValidation[@"invalid_handle_cookies"] =
				@(_api->profile_clear_site_cookies(0, "https://example.com"));
		}
		_information = @{
			@"api_version": @(info.api_version),
			@"engine": RIString(info.engine),
			@"engine_version": RIString(info.engine_version),
			@"engine_revision": RIString(info.engine_revision),
			@"capabilities": @(info.capabilities),
			@"site_clearing_api": @{
				@"clear_site_data": @(hasClearSiteData),
				@"clear_site_cache": @(hasClearSiteCache),
				@"clear_site_cookies": @(hasClearSiteCookies)
			},
			@"site_clearing_validation": [siteClearingValidation copy]
		};
		if (_api->set_event_callback(RIReceive, (__bridge void *)self) != RI_OK)
			return nil;
	}
	return self;
}
- (NSDictionary *)information {
	return _information;
}
- (ri_handle)openProfile:(NSString *)key {
	ri_handle handle = 0;
	if (_api)
		_api->profile_open(key.UTF8String, &handle);
	return handle;
}
- (ri_handle)createTabInProfile:(ri_handle)profile URL:(NSString *)url {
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
- (ri_status)attachTab:(ri_handle)t toView:(NSView *)view {
	if (!_api)
		return RI_NOT_READY;
	return view ? _api->tab_attach(t, (__bridge void *)view) : _api->tab_detach(t);
}
- (ri_status)setTab:(ri_handle)t visible:(BOOL)v {
	return _api ? _api->tab_set_visible(t, v) : RI_NOT_READY;
}
- (ri_status)focusTab:(ri_handle)t {
	return _api ? _api->tab_focus(t) : RI_NOT_READY;
}
- (ri_status)navigateTab:(ri_handle)t URL:(NSString *)url {
	return _api ? _api->tab_navigate(t, url.UTF8String) : RI_NOT_READY;
}
- (ri_status)goBack:(ri_handle)t {
	return _api ? _api->tab_back(t) : RI_NOT_READY;
}
- (ri_status)goForward:(ri_handle)t {
	return _api ? _api->tab_forward(t) : RI_NOT_READY;
}
- (ri_status)reload:(ri_handle)t {
	return _api ? _api->tab_reload(t, 0) : RI_NOT_READY;
}
- (ri_status)respondNavigationPolicy:(uint64_t)requestID
							decision:(ri_navigation_policy_decision)decision {
	if (!_api)
		return RI_NOT_READY;
	if (!_api->tab_respond_navigation_policy)
		return RI_UNSUPPORTED;
	return _api->tab_respond_navigation_policy(requestID, decision);
}
- (ri_status)evaluateTab:(ri_handle)t request:(uint64_t)r script:(NSString *)script {
	return _api ? _api->tab_evaluate_javascript(t, r, script.UTF8String) : RI_NOT_READY;
}
- (ri_status)clearSiteDataForProfile:(ri_handle)profile origin:(NSString *)origin {
	if (!_api)
		return RI_NOT_READY;
	if (_api->struct_size <
			offsetof(ri_api_v2, profile_clear_site_data) + sizeof(_api->profile_clear_site_data) ||
		!_api->profile_clear_site_data)
		return RI_UNSUPPORTED;
	return _api->profile_clear_site_data(profile, origin.UTF8String);
}
- (ri_status)clearSiteCacheForProfile:(ri_handle)profile origin:(NSString *)origin {
	if (!_api)
		return RI_NOT_READY;
	if (_api->struct_size < offsetof(ri_api_v2, profile_clear_site_cache) +
								sizeof(_api->profile_clear_site_cache) ||
		!_api->profile_clear_site_cache)
		return RI_UNSUPPORTED;
	return _api->profile_clear_site_cache(profile, origin.UTF8String);
}
- (ri_status)clearSiteCookiesForProfile:(ri_handle)profile origin:(NSString *)origin {
	if (!_api)
		return RI_NOT_READY;
	if (_api->struct_size < offsetof(ri_api_v2, profile_clear_site_cookies) +
								sizeof(_api->profile_clear_site_cookies) ||
		!_api->profile_clear_site_cookies)
		return RI_UNSUPPORTED;
	return _api->profile_clear_site_cookies(profile, origin.UTF8String);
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
