#include "riarc.h"
#import <AppKit/AppKit.h>
NS_ASSUME_NONNULL_BEGIN
typedef void (^RIEventHandler)(NSDictionary<NSString *, id> *event);
typedef void (^RICaptureHandler)(NSDictionary<NSString *, id> *result);
typedef void (^RIOmnibarHandler)(NSDictionary<NSString *, id> *snapshot);
typedef NSMenu *_Nullable (^RIDockMenuProvider)(void);
/* An ObjC facade over the stable C table. This file has no Chromium includes.
 */
@interface RIBrowser : NSObject
@property(nonatomic, copy, nullable) RIEventHandler eventHandler;
@property(nonatomic, readonly) NSDictionary<NSString *, id> *information;
- (nullable instancetype)initWithAPI:(const ri_api_v2 *)api;
- (ri_handle)openProfile:(NSString *)key;
- (ri_handle)createTabInProfile:(ri_handle)profile URL:(NSString *)url;
- (ri_status)closeProfile:(ri_handle)profile;
- (ri_status)closeTab:(ri_handle)tab;
- (ri_status)attachTab:(ri_handle)tab toView:(nullable NSView *)view;
- (ri_status)setTab:(ri_handle)tab visible:(BOOL)visible;
- (ri_status)focusTab:(ri_handle)tab;
- (ri_status)navigateTab:(ri_handle)tab URL:(NSString *)url;
- (ri_status)goBack:(ri_handle)tab;
- (ri_status)goForward:(ri_handle)tab;
- (ri_status)reload:(ri_handle)tab;
- (ri_status)respondNavigationPolicy:(uint64_t)requestID
							decision:(ri_navigation_policy_decision)decision;
- (ri_status)evaluateTab:(ri_handle)tab request:(uint64_t)request script:(NSString *)script;
- (ri_status)clearSiteDataForProfile:(ri_handle)profile origin:(NSString *)origin;
- (ri_status)clearSiteCacheForProfile:(ri_handle)profile origin:(NSString *)origin;
- (ri_status)clearSiteCookiesForProfile:(ri_handle)profile origin:(NSString *)origin;
- (ri_status)deleteHistoryURL:(NSString *)url forProfile:(ri_handle)profile;
- (ri_status)devtoolsAction:(ri_devtools_action)action forTab:(ri_handle)tab;
- (ri_status)closeDevToolsForTab:(ri_handle)tab;
- (ri_status)devtoolsStateForTab:(ri_handle)tab
						outState:(NSDictionary<NSString *, id> *_Nullable *_Nullable)outState;
- (ri_status)attachDevToolsForTab:(ri_handle)tab toView:(nullable NSView *)view;
- (ri_status)setDevToolsForTab:(ri_handle)tab visible:(BOOL)visible;
- (ri_status)focusDevToolsForTab:(ri_handle)tab;
- (ri_status)setDevToolsDockSide:(ri_devtools_dock_side)dockSide forTab:(ri_handle)tab;
- (ri_status)executeDevToolsEditCommand:(NSString *)command forTab:(ri_handle)tab;
- (ri_status)captureTab:(ri_handle)tab
				request:(uint64_t)request
				options:(const ri_capture_options *)options
			 completion:(RICaptureHandler)completion;
- (ri_status)cancelCaptureForTab:(ri_handle)tab request:(uint64_t)request;
- (ri_status)deleteProfileData:(NSString *)key;
- (ri_status)exitFullscreenForTab:(ri_handle)tab;
- (ri_status)themeColorForTab:(ri_handle)tab
					 outColor:(NSDictionary<NSString *, id> *_Nullable *_Nullable)outColor;
- (ri_status)respondPermission:(uint64_t)requestID decision:(ri_permission_decision)decision;
- (ri_status)sitePermissionForProfile:(ri_handle)profile
							   origin:(NSString *)origin
								 type:(ri_permission_type)type
						   outSetting:(ri_site_permission_setting *)outSetting;
- (ri_status)openOmnibarInProfile:(ri_handle)profile
						  handler:(RIOmnibarHandler)handler
					   outSession:(ri_handle *)outSession;
- (ri_status)queryOmnibar:(ri_handle)session
				  request:(uint64_t)request
					 text:(NSString *)text
				activeTab:(ri_handle)activeTab;
- (ri_status)closeOmnibar:(ri_handle)session;
- (ri_status)securityInfoForTab:(ri_handle)tab
						outInfo:(NSDictionary<NSString *, id> *_Nullable *_Nullable)outInfo;
- (ri_status)navigationStackForTab:(ri_handle)tab
						  outStack:(NSDictionary<NSString *, id> *_Nullable *_Nullable)outStack;
- (ri_status)goToNavigationIndex:(int32_t)index forTab:(ri_handle)tab;
- (ri_status)setDockMenuProvider:(nullable RIDockMenuProvider)provider;
- (ri_status)registerWindowInProfile:(ri_handle)profile
						nativeWindow:(nullable NSWindow *)window
						   outWindow:(ri_handle *)outWindow;
- (ri_status)unregisterWindow:(ri_handle)window;
- (ri_status)setWindow:(ri_handle)window active:(BOOL)active;
- (ri_status)syncTabs:(NSArray<NSNumber *> *)tabs
			activeTab:(ri_handle)activeTab
			forWindow:(ri_handle)window;
- (ri_status)isFocusedElementEditableForTab:(ri_handle)tab outEditable:(nullable BOOL *)outEditable;
- (void)invalidate;
- (void)stopEvents;
- (void)quit;
@end
NS_ASSUME_NONNULL_END
