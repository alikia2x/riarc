#include "riarc.h"
#import <AppKit/AppKit.h>
NS_ASSUME_NONNULL_BEGIN
typedef void (^RIEventHandler)(NSDictionary<NSString *, id> *event);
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
- (void)invalidate;
- (void)stopEvents;
- (void)quit;
@end
NS_ASSUME_NONNULL_END
