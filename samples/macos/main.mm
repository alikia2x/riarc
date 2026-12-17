#import "RIBrowser.h"
#import <AppKit/AppKit.h>

static NSString *Argument(NSString *flag) {
	NSArray<NSString *> *args = NSProcessInfo.processInfo.arguments;
	NSString *prefix = [flag stringByAppendingString:@"="];
	for (NSUInteger i = 0; i < args.count; ++i) {
		if ([args[i] hasPrefix:prefix])
			return [args[i] substringFromIndex:prefix.length];
		if ([args[i] isEqualToString:flag] && i + 1 < args.count)
			return args[i + 1];
	}
	return nil;
}
static NSDictionary *ResultObject(NSString *json) {
	id value = [NSJSONSerialization JSONObjectWithData:[json dataUsingEncoding:NSUTF8StringEncoding]
											   options:NSJSONReadingFragmentsAllowed
												 error:nil];
	return [value isKindOfClass:NSDictionary.class] ? value : @{};
}
@interface RIBackgroundWindow : NSWindow
@end
@implementation RIBackgroundWindow
- (NSRect)constrainFrameRect:(NSRect)frameRect toScreen:(NSScreen *)screen {
	(void)screen;
	return frameRect;
}
@end
@interface RIContainerView : NSView
@property(nonatomic) NSInteger subviewRemovalCount;
@end
@implementation RIContainerView
- (void)willRemoveSubview:(NSView *)subview {
	self.subviewRemovalCount += 1;
	[super willRemoveSubview:subview];
}
@end
@interface RiarcSample : NSObject<NSWindowDelegate>
@property(nonatomic, strong) RIBrowser *browser;
@property(nonatomic, strong) NSWindow *window;
@property(nonatomic, strong) RIContainerView *content;
@property(nonatomic, strong) NSView *devtoolsContainer;
@property(nonatomic, strong) NSTextField *address;
@property(nonatomic, strong) NSMutableArray<NSDictionary *> *events;
@property(nonatomic, strong) NSMutableDictionary<NSNumber *, NSWindow *> *popups;
@property(nonatomic, strong) NSMutableDictionary<NSNumber *, NSNumber *> *profileTabs;
@property(nonatomic, strong) NSMutableArray<NSNumber *> *profiles;
@property(nonatomic) ri_handle activeTab;
@property(nonatomic) ri_handle testTab;
@property(nonatomic) NSInteger testStage;
@property(nonatomic) BOOL scriptDone;
@property(nonatomic) BOOL faviconDone;
@property(nonatomic) BOOL popupDone;
@property(nonatomic) BOOL popupTitleDone;
@property(nonatomic) BOOL secondaryLoaded;
@property(nonatomic) BOOL isolationStarted;
@property(nonatomic) BOOL isolationDone;
@property(nonatomic) BOOL secondaryUnchanged;
@property(nonatomic) BOOL background;
@property(nonatomic) BOOL testFinishing;
@property(nonatomic) BOOL closeBarrierDone;
@property(nonatomic) BOOL hostProbesStarted;
@property(nonatomic) BOOL appReopenReceived;
@property(nonatomic) BOOL appURLReceived;
@property(nonatomic) BOOL persistenceStarted;
@property(nonatomic) BOOL persistenceDone;
@property(nonatomic) BOOL primaryPersisted;
@property(nonatomic) BOOL stopComplete;
@property(nonatomic) BOOL extendedV2Started;
@property(nonatomic) BOOL extendedV2Done;
@property(nonatomic) NSInteger navJumpStage;
@property(nonatomic) NSInteger devtoolsStage;
@property(nonatomic) ri_handle disposableProfile;
@property(nonatomic) BOOL disposableProfileDone;
@property(nonatomic) BOOL notificationPermissionDone;
@property(nonatomic) BOOL omnibarMetadataDone;
@property(nonatomic) ri_handle omnibarSession;
@property(nonatomic) BOOL cancelledCaptureFired;
@property(nonatomic) BOOL wave1AStarted;
@property(nonatomic) BOOL wave1ADone;
@property(nonatomic) ri_handle registeredWindow;
@property(nonatomic) ri_handle webuiTab;
@property(nonatomic) NSInteger webuiStage;
@property(nonatomic) uint64_t webuiBaseEpoch;
@property(nonatomic) uint64_t pendingCancelPermissionID;
@property(nonatomic) BOOL siteDataClearedDone;
@property(nonatomic) BOOL historyClearedDone;
@property(nonatomic) BOOL editableProbeDone;
@property(nonatomic, strong) NSMutableSet<NSNumber *> *closedTabs;
@property(nonatomic, copy) NSString *testURL;
@property(nonatomic, copy) NSString *reportPath;
@property(nonatomic, copy) NSString *storagePhase;
@property(nonatomic, copy) NSDictionary *siteClearingValidation;
@property(nonatomic, strong) NSMutableDictionary *v2Validation;
@end
@implementation RiarcSample
- (void)addMenuItem:(NSString *)title
			 action:(SEL)action
				key:(NSString *)key
			   menu:(NSMenu *)menu
			 target:(id)target {
	NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:title action:action keyEquivalent:key];
	item.target = target;
	[menu addItem:item];
}
- (void)installMainMenu {
	NSMenu *main = [[NSMenu alloc] initWithTitle:@"Riarc"];
	for (NSString *title in @[@"Riarc", @"File", @"Edit", @"Navigate"]) {
		NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:title action:nil keyEquivalent:@""];
		item.submenu = [[NSMenu alloc] initWithTitle:title];
		[main addItem:item];
	}
	[self addMenuItem:@"Quit Riarc"
			   action:@selector(quit:)
				  key:@"q"
				 menu:[main itemAtIndex:0].submenu
			   target:self];
	NSMenu *file = [main itemAtIndex:1].submenu;
	[self addMenuItem:@"Open Location…"
			   action:@selector(openLocation:)
				  key:@"l"
				 menu:file
			   target:self];
	[self addMenuItem:@"Close Window"
			   action:@selector(performClose:)
				  key:@"w"
				 menu:file
			   target:nil];
	NSMenu *edit = [main itemAtIndex:2].submenu;
	[self addMenuItem:@"Undo" action:@selector(undo:) key:@"z" menu:edit target:nil];
	[self addMenuItem:@"Cut" action:@selector(cut:) key:@"x" menu:edit target:nil];
	[self addMenuItem:@"Copy" action:@selector(copy:) key:@"c" menu:edit target:nil];
	[self addMenuItem:@"Paste" action:@selector(paste:) key:@"v" menu:edit target:nil];
	[self addMenuItem:@"Select All" action:@selector(selectAll:) key:@"a" menu:edit target:nil];
	NSMenu *navigate = [main itemAtIndex:3].submenu;
	[self addMenuItem:@"Back" action:@selector(back:) key:@"[" menu:navigate target:self];
	[self addMenuItem:@"Forward" action:@selector(forward:) key:@"]" menu:navigate target:self];
	[self addMenuItem:@"Reload" action:@selector(reload:) key:@"r" menu:navigate target:self];
	NSApp.mainMenu = main;
}
- (NSButton *)button:(NSString *)title action:(SEL)action frame:(NSRect)frame {
	NSButton *button = [NSButton buttonWithTitle:title target:self action:action];
	button.frame = frame;
	button.bezelStyle = NSBezelStyleTexturedRounded;
	return button;
}
- (void)start {
	self.events = [NSMutableArray array];
	self.popups = [NSMutableDictionary dictionary];
	self.profileTabs = [NSMutableDictionary dictionary];
	self.profiles = [NSMutableArray array];
	self.closedTabs = [NSMutableSet set];
	self.testURL = Argument(@"--riarc-test-url");
	self.reportPath = Argument(@"--riarc-test-report");
	self.storagePhase = Argument(@"--riarc-test-storage-phase") ?: @"write";
	self.background = self.testURL.length > 0 ||
					  [NSProcessInfo.processInfo.arguments containsObject:@"--riarc-background"];
	if (self.background) {
		[NSApp setActivationPolicy:NSApplicationActivationPolicyProhibited];
	}
	Class windowClass = self.background ? RIBackgroundWindow.class : NSWindow.class;
	NSRect initialWindowRect =
		self.background ? NSMakeRect(-10000, -10000, 1180, 780) : NSMakeRect(100, 100, 1180, 780);
	self.window = [[windowClass alloc]
		initWithContentRect:initialWindowRect
				  styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable |
							NSWindowStyleMaskMiniaturizable | NSWindowStyleMaskResizable
					backing:NSBackingStoreBuffered
					  defer:NO];
	if (self.background) {
		self.window.alphaValue = 0.0;
		self.window.ignoresMouseEvents = YES;
	}
	self.window.title = @"Riarc · native Chromium SDK";
	self.window.delegate = self;
	self.window.releasedWhenClosed = NO;
	NSView *root = self.window.contentView;
	NSVisualEffectView *sidebar =
		[[NSVisualEffectView alloc] initWithFrame:NSMakeRect(0, 0, 180, 780)];
	sidebar.material = NSVisualEffectMaterialSidebar;
	sidebar.autoresizingMask = NSViewHeightSizable;
	[root addSubview:sidebar];
	NSTextField *brand = [NSTextField labelWithString:@"RIARC"];
	brand.font = [NSFont systemFontOfSize:22 weight:NSFontWeightSemibold];
	brand.frame = NSMakeRect(20, 720, 150, 32);
	brand.autoresizingMask = NSViewMinYMargin;
	[sidebar addSubview:brand];
	NSButton *personal = [self button:@"Personal"
							   action:@selector(profileOne:)
								frame:NSMakeRect(12, 660, 156, 34)];
	NSButton *work = [self button:@"Work"
						   action:@selector(profileTwo:)
							frame:NSMakeRect(12, 616, 156, 34)];
	personal.autoresizingMask = work.autoresizingMask = NSViewMinYMargin;
	[sidebar addSubview:personal];
	[sidebar addSubview:work];
	NSButton *immersive = [self button:@"Focus mode"
								action:@selector(toggleSidebar:)
								 frame:NSMakeRect(12, 560, 156, 34)];
	immersive.autoresizingMask = NSViewMinYMargin;
	[sidebar addSubview:immersive];
	NSView *toolbar = [[NSView alloc] initWithFrame:NSMakeRect(180, 730, 1000, 50)];
	toolbar.autoresizingMask = NSViewWidthSizable | NSViewMinYMargin;
	[root addSubview:toolbar];
	[toolbar addSubview:[self button:@"‹" action:@selector(back:) frame:NSMakeRect(8, 10, 36, 30)]];
	[toolbar addSubview:[self button:@"›"
							  action:@selector(forward:)
							   frame:NSMakeRect(48, 10, 36, 30)]];
	[toolbar addSubview:[self button:@"↻"
							  action:@selector(reload:)
							   frame:NSMakeRect(88, 10, 36, 30)]];
	[toolbar addSubview:[self button:@"Focus"
							  action:@selector(toggleSidebar:)
							   frame:NSMakeRect(128, 10, 64, 30)]];
	self.address = [[NSTextField alloc] initWithFrame:NSMakeRect(200, 10, 786, 30)];
	self.address.autoresizingMask = NSViewWidthSizable;
	self.address.target = self;
	self.address.action = @selector(navigate:);
	self.address.placeholderString = @"Enter a URL";
	[toolbar addSubview:self.address];
	self.content = [[RIContainerView alloc] initWithFrame:NSMakeRect(180, 0, 1000, 730)];
	self.content.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
	[root addSubview:self.content];
	self.devtoolsContainer = [[NSView alloc] initWithFrame:NSMakeRect(180, 0, 1000, 730)];
	self.devtoolsContainer.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
	self.devtoolsContainer.hidden = YES;
	[root addSubview:self.devtoolsContainer positioned:NSWindowBelow relativeTo:self.content];
	[self installMainMenu];
	__weak RiarcSample *weak = self;
	self.browser.eventHandler = ^(NSDictionary *event) {
		[weak receive:event];
	};
	[self.profiles addObject:@([self.browser openProfile:@"personal"])];
	[self.profiles addObject:@([self.browser openProfile:@"work"])];
	if (self.background)
		[self.window orderBack:nil];
	else {
		[self.window makeKeyAndOrderFront:nil];
		[NSApp activateIgnoringOtherApps:YES];
	}
}
- (void)activateTab:(ri_handle)tab {
	if (self.activeTab)
		[self.browser attachTab:self.activeTab toView:nil];
	self.activeTab = tab;
	[self.browser attachTab:tab toView:self.content];
	if (!self.background)
		[self.browser focusTab:tab];
	NSView *view = self.content.subviews.firstObject;
	if (view)
		[self.events addObject:@{
			@"type": @"native_attached",
			@"tab": @(tab),
			@"view_class": NSStringFromClass(view.class),
			@"is_nsview": @([view isKindOfClass:NSView.class]),
			@"is_hidden": @(view.hiddenOrHasHiddenAncestor),
			@"frame": @{@"width": @(view.frame.size.width), @"height": @(view.frame.size.height)}
		}];
}
- (void)receive:(NSDictionary *)event {
	[self.events addObject:event];
	NSString *type = event[@"type"];
	ri_handle tab = [event[@"tab"] unsignedLongLongValue];
	if ([type isEqualToString:@"favicon_changed"] && tab == self.testTab &&
		[event[@"favicon_png_size"] unsignedLongLongValue] > 0) {
		NSData *png = [[NSData alloc] initWithBase64EncodedString:event[@"favicon_png_base64"]
														  options:0];
		self.faviconDone = [[NSImage alloc] initWithData:png].isValid;
	}
	if ([type isEqualToString:@"app_reopen_requested"]) {
		self.appReopenReceived = YES;
		if (!self.background)
			[self.window makeKeyAndOrderFront:nil];
	}
	if ([type isEqualToString:@"open_url_requested"]) {
		if (self.testURL && [event[@"url"] hasSuffix:@"/host-request"])
			self.appURLReceived = YES;
		else if (self.activeTab)
			[self.browser navigateTab:self.activeTab URL:event[@"url"]];
	}
	if (tab && [self.closedTabs containsObject:@(tab)])
		[self.events addObject:@{@"type": @"callback_after_close", @"tab": @(tab)}];
	if ([type isEqualToString:@"profile_ready"] && [event[@"code"] intValue] == 0) {
		NSNumber *profile = event[@"profile"];
		if (self.disposableProfile != 0 &&
			profile.unsignedLongLongValue == self.disposableProfile) {
			self.disposableProfileDone = YES;
			[self maybeFinishDevToolsHostingProbes];
		} else {
			BOOL first = [profile isEqual:self.profiles.firstObject];
			ri_handle created =
				[self.browser createTabInProfile:profile.unsignedLongLongValue
											 URL:self.testURL
													 ?: (first ? @"https://example.com"
															   : @"https://example.org")];
			self.profileTabs[profile] = @(created);
			if (first) {
				self.testTab = created;
				[self activateTab:created];
			}
		}
	}
	if ([type isEqualToString:@"permission_requested"] && tab == self.webuiTab &&
		self.webuiStage == 7) {
		self.pendingCancelPermissionID = [event[@"request_id"] unsignedLongLongValue];
		NSURL *next = [NSURL URLWithString:@"/next"
							 relativeToURL:[NSURL URLWithString:self.testURL]];
		[self.browser navigateTab:self.webuiTab URL:next.absoluteURL.absoluteString];
	}
	if ([type isEqualToString:@"permission_cancelled"] && tab == self.webuiTab &&
		self.webuiStage == 7) {
		uint64_t reqID = [event[@"request_id"] unsignedLongLongValue];
		if (self.pendingCancelPermissionID != 0 && reqID == self.pendingCancelPermissionID) {
			NSMutableDictionary *life = self.v2Validation[@"wave1a_lifecycle"];
			if (life) {
				life[@"permission_cancelled_code"] = event[@"code"];
				life[@"permission_cancelled_matched"] = @YES;
			}
			self.webuiStage = 8;
			[self finishWebUIProbe];
		}
	}
	if ([type isEqualToString:@"site_data_cleared"] && self.wave1AStarted &&
		self.profiles.count > 0 &&
		[event[@"profile"] unsignedLongLongValue] ==
			self.profiles.firstObject.unsignedLongLongValue) {
		NSMutableDictionary *life = self.v2Validation[@"wave1a_lifecycle"];
		if (life && [event[@"boolean_flag"] intValue] == RI_SITE_DATA_SCOPE_CACHE) {
			life[@"site_data_cleared_code"] = event[@"code"];
			life[@"site_data_cleared_scope"] = event[@"boolean_flag"];
			self.siteDataClearedDone = YES;
			[self maybeFinishWave1AProbes];
		}
	}
	if ([type isEqualToString:@"history_cleared"] && self.wave1AStarted &&
		self.profiles.count > 0 &&
		[event[@"profile"] unsignedLongLongValue] ==
			self.profiles.firstObject.unsignedLongLongValue) {
		NSMutableDictionary *life = self.v2Validation[@"wave1a_lifecycle"];
		if (life && [event[@"boolean_flag"] intValue] == 0) {
			life[@"history_cleared_code"] = event[@"code"];
			life[@"history_cleared_all"] = event[@"boolean_flag"];
			self.historyClearedDone = YES;
			[self maybeFinishWave1AProbes];
		}
	}
	if ([type isEqualToString:@"navigation_committed"] && tab == self.webuiTab &&
		self.webuiTab != 0) {
		NSDictionary *nav = event[@"navigation"];
		NSString *url = event[@"url"] ?: @"";
		NSMutableDictionary *life = self.v2Validation[@"wave1a_lifecycle"];
		if (self.webuiStage == 1 && [url hasPrefix:@"chrome://settings"]) {
			life[@"settings_committed"] = @YES;
			life[@"settings_error_page"] = nav[@"is_error_page"] ?: @YES;
			life[@"settings_url"] = url;
		} else if (self.webuiStage == 2 && [url hasPrefix:@"chrome://extensions"]) {
			life[@"extensions_committed"] = @YES;
			life[@"extensions_error_page"] = nav[@"is_error_page"] ?: @YES;
			life[@"extensions_url"] = url;
		} else if (self.webuiStage == 3 && [url isEqualToString:self.testURL]) {
			self.webuiBaseEpoch = [nav[@"document_epoch"] unsignedLongLongValue];
		} else if (self.webuiStage == 4 && [nav[@"is_same_document"] boolValue] &&
				   [url containsString:@"#wave1a"]) {
			uint64_t epoch = [nav[@"document_epoch"] unsignedLongLongValue];
			life[@"same_document_committed"] = @YES;
			life[@"same_document_epoch_unchanged"] = @(epoch != 0 && epoch == self.webuiBaseEpoch);
			self.webuiStage = 5;
			NSURL *abortURL = [NSURL URLWithString:@"/abort-probe"
									 relativeToURL:[NSURL URLWithString:self.testURL]];
			[self.browser navigateTab:self.webuiTab URL:abortURL.absoluteURL.absoluteString];
			[self.browser navigateTab:self.webuiTab URL:self.testURL];
		}
	}
	if ([type isEqualToString:@"navigation_aborted"] && tab == self.webuiTab &&
		self.webuiStage == 5) {
		NSString *url = event[@"url"] ?: @"";
		if ([url containsString:@"/abort-probe"]) {
			NSDictionary *nav = event[@"navigation"];
			NSMutableDictionary *life = self.v2Validation[@"wave1a_lifecycle"];
			life[@"aborted_url"] = url;
			life[@"aborted_net_error"] = nav[@"net_error_code"] ?: @0;
			life[@"aborted_is_error_page"] = nav[@"is_error_page"] ?: @NO;
			self.webuiStage = 6;
		}
	}
	if ([type isEqualToString:@"permission_requested"] && tab == self.testTab) {
		uint64_t requestID = [event[@"request_id"] unsignedLongLongValue];
		int permType = [event[@"code"] intValue];
		uint64_t caps = [self.browser.information[@"capabilities"] unsignedLongLongValue];
		ri_permission_decision decision =
			(caps & RI_CAP_PERMISSION_DISMISS) != 0 ? RI_PERMISSION_DISMISS : RI_PERMISSION_DENY;
		ri_status respStatus = [self.browser respondPermission:requestID decision:decision];
		NSMutableDictionary *dtHost = self.v2Validation[@"devtools_hosting"];
		if (dtHost && permType == RI_PERMISSION_NOTIFICATIONS) {
			dtHost[@"notification_permission_type"] = @(permType);
			dtHost[@"notification_permission_respond_status"] = @(respStatus);
			if ((caps & RI_CAP_PERMISSION_DISMISS) != 0 && self.profiles.count > 0) {
				ri_site_permission_setting setting = RI_SITE_PERMISSION_BLOCK;
				ri_status getStatus = [self.browser
					sitePermissionForProfile:self.profiles.firstObject.unsignedLongLongValue
									  origin:self.testURL
										type:RI_PERMISSION_NOTIFICATIONS
								  outSetting:&setting];
				NSMutableDictionary *permDict = self.v2Validation[@"permission_dismiss"];
				if (permDict) {
					permDict[@"dismiss_status"] = @(respStatus);
					permDict[@"setting_after_dismiss_status"] = @(getStatus);
					permDict[@"setting_after_dismiss"] = @(setting);
				}
			}
			self.notificationPermissionDone = YES;
			[self maybeFinishDevToolsHostingProbes];
		}
	}
	if ([type isEqualToString:@"devtools_state_changed"] && tab == self.testTab &&
		self.devtoolsStage > 0) {
		NSDictionary *dtState = event[@"devtools"];
		NSMutableDictionary *dtHost = self.v2Validation[@"devtools_hosting"];
		if (self.devtoolsStage == 1 && [dtState[@"is_open"] boolValue]) {
			self.devtoolsContainer.hidden = NO;
			dtHost[@"attach_status"] =
				@([self.browser attachDevToolsForTab:self.testTab toView:self.devtoolsContainer]);
			NSView *attachedView = self.devtoolsContainer.subviews.firstObject;
			dtHost[@"attached_nsview"] =
				@(attachedView != nil && [attachedView isKindOfClass:NSView.class]);
			NSDictionary *queried = nil;
			dtHost[@"state_open_status"] = @([self.browser devtoolsStateForTab:self.testTab
																	  outState:&queried]);
			if (queried)
				dtHost[@"state_open"] = queried;
			dtHost[@"visible_status"] = @([self.browser setDevToolsForTab:self.testTab
																  visible:YES]);
			dtHost[@"focus_status"] = @([self.browser focusDevToolsForTab:self.testTab]);
			dtHost[@"edit_status"] = @([self.browser executeDevToolsEditCommand:@"SelectAll"
																		 forTab:self.testTab]);
			dtHost[@"edit_invalid_status"] =
				@([self.browser executeDevToolsEditCommand:@"NoSuchCommand" forTab:self.testTab]);
			self.devtoolsStage = 2;
			dtHost[@"dock_bottom_status"] =
				@([self.browser setDevToolsDockSide:RI_DEVTOOLS_DOCK_BOTTOM forTab:self.testTab]);
		} else if (self.devtoolsStage == 2 && [dtState[@"is_open"] boolValue] &&
				   [dtState[@"dock_side"] intValue] == RI_DEVTOOLS_DOCK_BOTTOM) {
			dtHost[@"state_bottom"] = dtState;
			self.devtoolsStage = 3;
			dtHost[@"dock_undocked_status"] =
				@([self.browser setDevToolsDockSide:RI_DEVTOOLS_DOCK_UNDOCKED forTab:self.testTab]);
		} else if (self.devtoolsStage == 3 && [dtState[@"is_open"] boolValue] &&
				   ![dtState[@"is_docked"] boolValue] &&
				   [dtState[@"dock_side"] intValue] == RI_DEVTOOLS_DOCK_UNDOCKED) {
			dtHost[@"state_undocked"] = dtState;
			dtHost[@"detach_status"] = @([self.browser attachDevToolsForTab:self.testTab
																	 toView:nil]);
			self.devtoolsContainer.hidden = YES;
			dtHost[@"close_status"] = @([self.browser closeDevToolsForTab:self.testTab]);
			NSDictionary *afterClose = nil;
			dtHost[@"state_after_close_status"] = @([self.browser devtoolsStateForTab:self.testTab
																			 outState:&afterClose]);
			if (afterClose)
				dtHost[@"state_after_close"] = afterClose;
			self.devtoolsStage = 4;
			[self maybeFinishDevToolsHostingProbes];
		}
	}
	if ([type isEqualToString:@"title_changed"]) {
		if (tab == self.activeTab)
			self.window.title = event[@"title"];
		if (self.popups[@(tab)])
			self.popups[@(tab)].title = event[@"title"];
		if (self.popups[@(tab)] && [event[@"title"] isEqualToString:@"Riarc Fixture Popup"])
			self.popupTitleDone = YES;
	}
	if ([type isEqualToString:@"popup_created"]) {
		ri_handle child = [event[@"related_tab"] unsignedLongLongValue];
		Class popupClass = self.background ? RIBackgroundWindow.class : NSWindow.class;
		NSRect popupRect =
			self.background ? NSMakeRect(-10000, -10000, 640, 480) : NSMakeRect(220, 200, 640, 480);
		NSWindow *popup = [[popupClass alloc]
			initWithContentRect:popupRect
					  styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable |
								NSWindowStyleMaskResizable
						backing:NSBackingStoreBuffered
						  defer:NO];
		popup.releasedWhenClosed = NO;
		if (self.background) {
			popup.alphaValue = 0.0;
			popup.ignoresMouseEvents = YES;
		}
		popup.delegate = self;
		self.popups[@(child)] = popup;
		[self.browser attachTab:child toView:popup.contentView];
		if (self.background)
			[popup orderBack:nil];
		else
			[popup makeKeyAndOrderFront:nil];
	}
	if ([type isEqualToString:@"navigation_finished"]) {
		if (tab == self.activeTab)
			self.address.stringValue = event[@"url"];
		if (self.popups[@(tab)] && [event[@"url"] hasSuffix:@"/popup"])
			self.popupDone = YES;
		if (self.profiles.count > 1 &&
			tab == [self.profileTabs[self.profiles[1]] unsignedLongLongValue] &&
			[event[@"url"] isEqual:self.testURL] && [event[@"code"] intValue] == 0)
			self.secondaryLoaded = YES;
		if (self.webuiTab != 0 && tab == self.webuiTab && [event[@"code"] intValue] == 0) {
			NSString *url = event[@"url"] ?: @"";
			NSMutableDictionary *life = self.v2Validation[@"wave1a_lifecycle"];
			if (self.webuiStage == 1 && [url hasPrefix:@"chrome://settings"]) {
				life[@"settings_finished_code"] = event[@"code"];
				self.webuiStage = 2;
				[self.browser navigateTab:self.webuiTab URL:@"chrome://extensions"];
			} else if (self.webuiStage == 2 && [url hasPrefix:@"chrome://extensions"]) {
				life[@"extensions_finished_code"] = event[@"code"];
				NSMutableArray<NSString *> *unexpectedClasses = [NSMutableArray array];
				NSSet<NSWindow *> *knownWindows =
					[NSSet setWithArray:[@[self.window]
											arrayByAddingObjectsFromArray:self.popups.allValues]];
				for (NSWindow *win in [NSApp windows]) {
					if (![knownWindows containsObject:win]) {
						[unexpectedClasses addObject:NSStringFromClass(win.class)];
					}
				}
				life[@"unexpected_nswindow_count"] = @(unexpectedClasses.count);
				life[@"unexpected_nswindow_classes"] = unexpectedClasses;
				self.webuiStage = 3;
				[self.browser navigateTab:self.webuiTab URL:self.testURL];
			} else if (self.webuiStage == 3 && [url isEqualToString:self.testURL]) {
				self.webuiStage = 4;
				[self.browser
					evaluateTab:self.webuiTab
						request:272
						 script:@"history.pushState({w:1}, '', '#wave1a'); location.hash"];
			} else if (self.webuiStage == 6 && [url isEqualToString:self.testURL]) {
				if ([self.storagePhase isEqualToString:@"write"]) {
					self.webuiStage = 7;
					[self.browser evaluateTab:self.webuiTab
									  request:273
									   script:@"Notification.requestPermission(); true"];
				} else {
					self.webuiStage = 8;
					[self finishWebUIProbe];
				}
			}
		}
		if (self.testURL && tab == self.testTab && [event[@"code"] intValue] == 0) {
			switch (self.testStage++) {
			case 0: {
				NSURL *next = [NSURL URLWithString:@"/next"
									 relativeToURL:[NSURL URLWithString:self.testURL]];
				[self.browser navigateTab:tab URL:next.absoluteURL.absoluteString];
				break;
			}
			case 1:
				[self.browser goBack:tab];
				break;
			case 2:
				[self.browser goForward:tab];
				break;
			case 3:
				[self.browser evaluateTab:tab
								  request:1
								   script:@"({title:document.title,href:location."
										  @"href,readyState:document.readyState})"];
				[self.browser evaluateTab:tab
								  request:2
								   script:@"window.open(new "
										  @"URL('/popup',location.href).href,'riarc-sdk-popup'); "
										  @"true"];
				break;
			default:
				break;
			}
			if (self.navJumpStage == 1 && [event[@"url"] containsString:@"/start"]) {
				NSDictionary *stackAfter0 = nil;
				ri_status st = [self.browser navigationStackForTab:self.testTab
														  outStack:&stackAfter0];
				NSMutableDictionary *navDict = self.v2Validation[@"navigation_stack"];
				navDict[@"after_jump_0_status"] = @(st);
				if (stackAfter0)
					navDict[@"after_jump_0"] = stackAfter0;
				self.navJumpStage = 2;
				navDict[@"jump_1_status"] = @([self.browser goToNavigationIndex:1
																		 forTab:self.testTab]);
			} else if (self.navJumpStage == 2 && [event[@"url"] containsString:@"/next"]) {
				NSDictionary *stackAfter1 = nil;
				ri_status st = [self.browser navigationStackForTab:self.testTab
														  outStack:&stackAfter1];
				NSMutableDictionary *navDict = self.v2Validation[@"navigation_stack"];
				navDict[@"after_jump_1_status"] = @(st);
				if (stackAfter1)
					navDict[@"after_jump_1"] = stackAfter1;
				self.navJumpStage = 3;
				[self startCaptureProbes];
			}
		}
	}
	if ([type isEqualToString:@"script_result"] && [event[@"request_id"] intValue] == 1)
		self.scriptDone = YES;
	if ([type isEqualToString:@"script_result"] && self.testFinishing &&
		[event[@"request_id"] intValue] == 100 && !self.closeBarrierDone) {
		self.closeBarrierDone = YES;
		[self.events addObject:@{
			@"type": @"close_probe_barrier",
			@"tab": @(tab),
			@"closed_tab": @(self.testTab),
			@"code": event[@"code"]
		}];
		// Keep the original Profile, the callback, and another tab alive while
		// probing callbacks from the closed tab. Profile/callback teardown must
		// not mask failures in tab-specific cancellation.
		__weak RiarcSample *weak = self;
		[NSTimer scheduledTimerWithTimeInterval:0.1
										repeats:NO
										  block:^(NSTimer *) {
											  RiarcSample *sample = weak;
											  if (!sample)
												  return;
											  [sample cleanup];
											  [sample.browser stopEvents];
											  [sample.browser quit];
										  }];
	}
	if ([type isEqualToString:@"script_result"] && self.testURL) {
		const int request = [event[@"request_id"] intValue];
		ri_handle work = self.profiles.count > 1
							 ? [self.profileTabs[self.profiles[1]] unsignedLongLongValue]
							 : 0;
		if (request == 10) {
			[self.browser evaluateTab:work
							  request:11
							   script:@"({cookie:document.cookie,storage:"
									  @"localStorage.getItem('riarc_sdk_profile')})"];
		} else if (request == 11) {
			NSDictionary *value = ResultObject(event[@"json"]);
			self.secondaryUnchanged =
				[self.storagePhase isEqualToString:@"verify"]
					? [value[@"storage"] isEqual:@"work"] &&
						  [value[@"cookie"] containsString:@"riarc_sdk_profile=work"]
					: value[@"storage"] == NSNull.null &&
						  ![value[@"cookie"] containsString:@"riarc_sdk_profile=personal"];
			[self.browser evaluateTab:work
							  request:12
							   script:@"localStorage.setItem('riarc_sdk_profile','work'); "
									  @"document.cookie='riarc_sdk_profile=work; Path=/; "
									  @"SameSite=Lax; Max-Age=86400'; true"];
		} else if (request == 12) {
			[self.browser evaluateTab:self.testTab
							  request:13
							   script:@"({cookie:document.cookie,storage:"
									  @"localStorage.getItem('riarc_sdk_profile')})"];
		} else if (request == 13) {
			NSDictionary *value = ResultObject(event[@"json"]);
			BOOL isolated = self.secondaryUnchanged && [value[@"storage"] isEqual:@"personal"] &&
							[value[@"cookie"] containsString:@"riarc_sdk_profile=personal"];
			[self.events addObject:@{
				@"type": @"profile_isolation",
				@"passed": @(isolated),
				@"primary_tab": @(self.testTab),
				@"secondary_tab": @(work)
			}];
			self.isolationDone = YES;
		} else if (request == 20) {
			NSDictionary *value = ResultObject(event[@"json"]);
			self.primaryPersisted = [value[@"storage"] isEqual:@"personal"] &&
									[value[@"cookie"] containsString:@"riarc_sdk_profile=personal"];
			[self.browser evaluateTab:work
							  request:21
							   script:@"({cookie:document.cookie,storage:"
									  @"localStorage.getItem('riarc_sdk_profile')})"];
		} else if (request == 21) {
			NSDictionary *value = ResultObject(event[@"json"]);
			BOOL persisted = self.primaryPersisted && [value[@"storage"] isEqual:@"work"] &&
							 [value[@"cookie"] containsString:@"riarc_sdk_profile=work"];
			[self.events addObject:@{
				@"type": @"profile_persistence",
				@"passed": @(persisted),
				@"primary_tab": @(self.testTab),
				@"secondary_tab": @(work)
			}];
			self.persistenceDone = YES;
		} else if (request == 204) {
			NSMutableDictionary *capDict = self.v2Validation[@"page_capture"];
			capDict[@"post_portrait_viewport"] = ResultObject(event[@"json"]);
			[self startDevToolsHostingProbes];
		} else if (request == 270) {
			NSMutableDictionary *editDict = self.v2Validation[@"editable_state"];
			BOOL afterEditable = NO;
			ri_status afterStatus = [self.browser isFocusedElementEditableForTab:self.testTab
																	 outEditable:&afterEditable];
			if (editDict) {
				editDict[@"after_status"] = @(afterStatus);
				editDict[@"after_editable"] = @(afterEditable);
			}
			[self.browser
				evaluateTab:self.testTab
					request:271
					 script:@"document.getElementById('riarc-edit-probe')?.remove(); true"];
		} else if (request == 271) {
			self.editableProbeDone = YES;
			[self maybeFinishWave1AProbes];
		}
	}
	if ([type isEqualToString:@"navigation_policy_requested"]) {
		uint64_t requestID = [event[@"request_id"] unsignedLongLongValue];
		NSString *policyURL = event[@"url"] ?: @"";
		if (self.webuiTab != 0 && tab == self.webuiTab &&
			[policyURL containsString:@"/abort-probe"]) {
			[self.browser respondNavigationPolicy:requestID decision:RI_NAV_DECISION_CANCEL];
		} else {
			BOOL knownTab =
				tab != 0 && ![self.closedTabs containsObject:@(tab)] &&
				(tab == self.activeTab || tab == self.webuiTab || self.popups[@(tab)] != nil ||
				 [self.profileTabs.allValues containsObject:@(tab)]);
			[self.browser
				respondNavigationPolicy:requestID
							   decision:knownTab ? RI_NAV_DECISION_ALLOW : RI_NAV_DECISION_CANCEL];
		}
	}
	if ([type isEqualToString:@"close_requested"])
		[self closeTab:tab];
	[self writeReportIfReady];
}
- (void)writeReportIfReady {
	if (self.testFinishing || !self.reportPath || !self.scriptDone || !self.popupDone ||
		!self.popupTitleDone || self.profileTabs.count < 2 || !self.secondaryLoaded)
		return;
	if (([self.browser.information[@"capabilities"] unsignedLongLongValue] & RI_CAP_FAVICON) &&
		!self.faviconDone)
		return;
	if ([self.storagePhase isEqualToString:@"verify"] && !self.persistenceDone) {
		if (!self.persistenceStarted) {
			self.persistenceStarted = YES;
			[self.browser evaluateTab:self.testTab
							  request:20
							   script:@"({cookie:document.cookie,storage:"
									  @"localStorage.getItem('riarc_sdk_profile')})"];
		}
		return;
	}
	if (!self.isolationStarted) {
		self.isolationStarted = YES;
		[self.browser evaluateTab:self.testTab
						  request:10
						   script:@"localStorage.setItem('riarc_sdk_profile','personal'); "
								  @"document.cookie='riarc_sdk_profile=personal; Path=/; "
								  @"SameSite=Lax; Max-Age=86400'; true"];
		return;
	}
	if (!self.isolationDone)
		return;
	if (!self.hostProbesStarted) {
		self.hostProbesStarted = YES;
		id<NSApplicationDelegate> delegate = NSApp.delegate;
		if ([delegate
				respondsToSelector:@selector(applicationShouldHandleReopen:hasVisibleWindows:)])
			[delegate applicationShouldHandleReopen:NSApp hasVisibleWindows:YES];
		if ([delegate respondsToSelector:@selector(application:openURLs:)]) {
			NSURL *url = [NSURL URLWithString:@"/host-request"
								relativeToURL:[NSURL URLWithString:self.testURL]]
							 .absoluteURL;
			[delegate application:NSApp openURLs:@[url]];
		}
		return;
	}
	if (!self.appReopenReceived || !self.appURLReceived)
		return;
	if (!self.extendedV2Started) {
		[self startExtendedV2Probes];
		return;
	}
	if (!self.extendedV2Done)
		return;
	self.testFinishing = YES;
	NSMutableDictionary *siteClearingValidation = [NSMutableDictionary dictionary];
	NSDictionary *siteAPI = self.browser.information[@"site_clearing_api"];
	if ([siteAPI[@"clear_site_cache"] boolValue]) {
		siteClearingValidation[@"invalid_origin_cache"] =
			@([self.browser clearSiteCacheForProfile:0 origin:@"not-a-url"]);
		siteClearingValidation[@"invalid_handle_cache"] =
			@([self.browser clearSiteCacheForProfile:0 origin:@"https://example.com"]);
	}
	if ([siteAPI[@"clear_site_cookies"] boolValue]) {
		siteClearingValidation[@"invalid_origin_cookies"] =
			@([self.browser clearSiteCookiesForProfile:0 origin:@"not-a-url"]);
		siteClearingValidation[@"invalid_handle_cookies"] =
			@([self.browser clearSiteCookiesForProfile:0 origin:@"https://example.com"]);
	}
	self.siteClearingValidation = [siteClearingValidation copy];
	[self writeReport];
	// Queue a JS result and a page capture, then close the owning tab
	// immediately. Any callback after close is recorded as a contract failure;
	// the SDK must invalidate both.
	ri_capture_options closeCaptureOpts = {};
	closeCaptureOpts.struct_size = sizeof(closeCaptureOpts);
	closeCaptureOpts.mode = RI_CAPTURE_FULL_PAGE;
	__weak RiarcSample *weak = self;
	ri_status captureCloseProbe =
		[self.browser captureTab:self.testTab
						 request:299
						 options:&closeCaptureOpts
					  completion:^(NSDictionary<NSString *, id> *result) {
						  RiarcSample *sample = weak;
						  if (!sample)
							  return;
						  ri_handle resultTab = [result[@"tab"] unsignedLongLongValue];
						  if ([sample.closedTabs containsObject:@(resultTab)]) {
							  [sample.events addObject:@{
								  @"type": @"callback_after_close",
								  @"tab": @(resultTab),
								  @"source": @"page_capture"
							  }];
						  }
					  }];
	self.v2Validation[@"page_capture"][@"close_probe_status"] = @(captureCloseProbe);
	ri_status probe = [self.browser evaluateTab:self.testTab request:99 script:@"document.title"];
	[self.events addObject:@{
		@"type": @"close_probe_submitted",
		@"tab": @(self.testTab),
		@"request_id": @99,
		@"code": @(probe)
	}];
	[self closeTab:self.testTab];
	ri_handle survivor = self.popups.allKeys.firstObject.unsignedLongLongValue;
	ri_status barrier = [self.browser evaluateTab:survivor
										  request:100
										   script:@"document.readyState"];
	[self.events addObject:@{
		@"type": @"close_barrier_submitted",
		@"tab": @(survivor),
		@"request_id": @100,
		@"code": @(barrier)
	}];
}
- (void)startExtendedV2Probes {
	self.extendedV2Started = YES;
	self.v2Validation = [NSMutableDictionary dictionary];
	uint64_t caps = [self.browser.information[@"capabilities"] unsignedLongLongValue];
	const uint64_t extendedCaps = RI_CAP_DEVTOOLS_PANELS | RI_CAP_PAGE_CAPTURE |
								  RI_CAP_SECURITY_INFO | RI_CAP_NAVIGATION_STACK;
	if ((caps & extendedCaps) == 0) {
		self.extendedV2Done = YES;
		[self writeReportIfReady];
		return;
	}
	self.v2Validation[@"devtools"] = @{
		@"invalid_action": @([self.browser devtoolsAction:(ri_devtools_action)999
												   forTab:self.testTab]),
		@"invalid_handle": @([self.browser devtoolsAction:RI_DEVTOOLS_ACTION_TOGGLE forTab:0])
	};
	NSDictionary *secInfo = nil;
	ri_status secStatus = [self.browser securityInfoForTab:self.testTab outInfo:&secInfo];
	ri_status secInvalid = [self.browser securityInfoForTab:0 outInfo:nil];
	self.v2Validation[@"security_info"] =
		@{@"status": @(secStatus), @"invalid_handle": @(secInvalid), @"info": secInfo ?: @{}};
	NSDictionary *stackBefore = nil;
	ri_status stackStatus = [self.browser navigationStackForTab:self.testTab outStack:&stackBefore];
	ri_status stackInvalid = [self.browser navigationStackForTab:0 outStack:nil];
	ri_status jumpNeg = [self.browser goToNavigationIndex:-1 forTab:self.testTab];
	ri_status jumpOob = [self.browser goToNavigationIndex:99 forTab:self.testTab];
	ri_status jumpInvalidHandle = [self.browser goToNavigationIndex:0 forTab:0];
	NSMutableDictionary *navDict = [@{
		@"before_status": @(stackStatus),
		@"before": stackBefore ?: @{},
		@"invalid_handle": @(stackInvalid),
		@"jump_negative": @(jumpNeg),
		@"jump_out_of_bounds": @(jumpOob),
		@"jump_invalid_handle": @(jumpInvalidHandle)
	} mutableCopy];
	self.v2Validation[@"navigation_stack"] = navDict;
	self.navJumpStage = 1;
	navDict[@"jump_0_status"] = @([self.browser goToNavigationIndex:0 forTab:self.testTab]);
}
- (void)startCaptureProbes {
	NSMutableDictionary *capDict = [NSMutableDictionary dictionary];
	self.v2Validation[@"page_capture"] = capDict;

	ri_capture_options badMode = {};
	badMode.struct_size = sizeof(badMode);
	badMode.mode = (ri_capture_mode)99;
	capDict[@"invalid_mode"] = @([self.browser captureTab:self.testTab
												  request:200
												  options:&badMode
											   completion:^(NSDictionary *){
											   }]);

	ri_capture_options badClip = {};
	badClip.struct_size = sizeof(badClip);
	badClip.mode = RI_CAPTURE_VIEWPORT;
	badClip.clip_x = -10;
	badClip.clip_y = 0;
	badClip.clip_width = 50;
	badClip.clip_height = 50;
	capDict[@"invalid_clip"] = @([self.browser captureTab:self.testTab
												  request:200
												  options:&badClip
											   completion:^(NSDictionary *){
											   }]);

	ri_capture_options badPortrait = {};
	badPortrait.struct_size = sizeof(badPortrait);
	badPortrait.mode = RI_CAPTURE_PORTRAIT;
	badPortrait.portrait_width = 99999;
	badPortrait.portrait_height = 844;
	capDict[@"invalid_portrait"] = @([self.browser captureTab:self.testTab
													  request:200
													  options:&badPortrait
												   completion:^(NSDictionary *){
												   }]);

	ri_capture_options validOpts = {};
	validOpts.struct_size = sizeof(validOpts);
	validOpts.mode = RI_CAPTURE_VIEWPORT;
	capDict[@"invalid_handle"] = @([self.browser captureTab:0
													request:200
													options:&validOpts
												 completion:^(NSDictionary *){
												 }]);

	uint64_t caps = [self.browser.information[@"capabilities"] unsignedLongLongValue];
	if ((caps & RI_CAP_CAPTURE_RESIZE) != 0) {
		ri_capture_options badResize = {};
		badResize.struct_size = sizeof(badResize);
		badResize.mode = RI_CAPTURE_VIEWPORT;
		badResize.target_pixel_width = 320;
		badResize.target_pixel_height = 0;
		capDict[@"invalid_resize"] = @([self.browser captureTab:self.testTab
														request:200
														options:&badResize
													 completion:^(NSDictionary *){
													 }]);

		ri_capture_options badResizeNeg = {};
		badResizeNeg.struct_size = sizeof(badResizeNeg);
		badResizeNeg.mode = RI_CAPTURE_VIEWPORT;
		badResizeNeg.target_pixel_width = -10;
		badResizeNeg.target_pixel_height = 180;
		capDict[@"invalid_resize_negative"] = @([self.browser captureTab:self.testTab
																 request:200
																 options:&badResizeNeg
															  completion:^(NSDictionary *){
															  }]);

		ri_capture_options badResizeFullPage = {};
		badResizeFullPage.struct_size = sizeof(badResizeFullPage);
		badResizeFullPage.mode = RI_CAPTURE_FULL_PAGE;
		badResizeFullPage.target_pixel_width = 320;
		badResizeFullPage.target_pixel_height = 180;
		capDict[@"invalid_resize_full_page"] = @([self.browser captureTab:self.testTab
																  request:200
																  options:&badResizeFullPage
															   completion:^(NSDictionary *){
															   }]);

		ri_capture_options badResizePortrait = {};
		badResizePortrait.struct_size = sizeof(badResizePortrait);
		badResizePortrait.mode = RI_CAPTURE_PORTRAIT;
		badResizePortrait.target_pixel_width = 320;
		badResizePortrait.target_pixel_height = 180;
		capDict[@"invalid_resize_portrait"] = @([self.browser captureTab:self.testTab
																 request:200
																 options:&badResizePortrait
															  completion:^(NSDictionary *){
															  }]);
	}

	ri_capture_options portionOpts = {};
	portionOpts.struct_size = sizeof(portionOpts);
	portionOpts.mode = RI_CAPTURE_VIEWPORT;
	portionOpts.clip_x = 10;
	portionOpts.clip_y = 10;
	portionOpts.clip_width = 200;
	portionOpts.clip_height = 150;
	__weak RiarcSample *weak = self;
	capDict[@"portion_submit"] = @([self.browser
		captureTab:self.testTab
		   request:201
		   options:&portionOpts
		completion:^(NSDictionary<NSString *, id> *portionResult) {
			RiarcSample *sample = weak;
			if (!sample)
				return;
			sample.v2Validation[@"page_capture"][@"portion"] = portionResult;
			uint64_t currentCaps =
				[sample.browser.information[@"capabilities"] unsignedLongLongValue];
			if ((currentCaps & RI_CAP_CAPTURE_RESIZE) != 0) {
				ri_capture_options resizedOpts = {};
				resizedOpts.struct_size = sizeof(resizedOpts);
				resizedOpts.mode = RI_CAPTURE_VIEWPORT;
				resizedOpts.target_pixel_width = 320;
				resizedOpts.target_pixel_height = 180;
				sample.v2Validation[@"page_capture"][@"resized_submit"] = @([sample.browser
					captureTab:sample.testTab
					   request:205
					   options:&resizedOpts
					completion:^(NSDictionary<NSString *, id> *resizedResult) {
						RiarcSample *sResize = weak;
						if (!sResize)
							return;
						sResize.v2Validation[@"page_capture"][@"resized"] = resizedResult;
						ri_capture_options legacyOpts = {};
						legacyOpts.struct_size = offsetof(ri_capture_options, device_scale_factor) +
												 sizeof(legacyOpts.device_scale_factor);
						legacyOpts.mode = RI_CAPTURE_VIEWPORT;
						legacyOpts.target_pixel_width = 99999;
						legacyOpts.target_pixel_height = -1;
						sResize.v2Validation[@"page_capture"][@"legacy_struct_size_submit"] =
							@([sResize.browser
								captureTab:sResize.testTab
								   request:206
								   options:&legacyOpts
								completion:^(NSDictionary<NSString *, id> *legacyResult) {
									RiarcSample *sLegacy = weak;
									if (!sLegacy)
										return;
									sLegacy.v2Validation[@"page_capture"][@"legacy"] = legacyResult;
									[sLegacy continueFullAndPortraitCaptureProbes];
								}]);
					}]);
			} else {
				[sample continueFullAndPortraitCaptureProbes];
			}
		}]);
}
- (void)continueFullAndPortraitCaptureProbes {
	__weak RiarcSample *weak = self;
	ri_capture_options fullOpts = {};
	fullOpts.struct_size = sizeof(fullOpts);
	fullOpts.mode = RI_CAPTURE_FULL_PAGE;
	self.v2Validation[@"page_capture"][@"full_page_submit"] =
		@([self.browser captureTab:self.testTab
						   request:202
						   options:&fullOpts
						completion:^(NSDictionary<NSString *, id> *fullResult) {
							RiarcSample *s2 = weak;
							if (!s2)
								return;
							s2.v2Validation[@"page_capture"][@"full_page"] = fullResult;
							ri_capture_options portraitOpts = {};
							portraitOpts.struct_size = sizeof(portraitOpts);
							portraitOpts.mode = RI_CAPTURE_PORTRAIT;
							portraitOpts.portrait_width = 390;
							portraitOpts.portrait_height = 844;
							s2.v2Validation[@"page_capture"][@"portrait_submit"] = @([s2.browser
								captureTab:s2.testTab
								   request:203
								   options:&portraitOpts
								completion:^(NSDictionary<NSString *, id> *portraitResult) {
									RiarcSample *s3 = weak;
									if (!s3)
										return;
									s3.v2Validation[@"page_capture"][@"portrait"] = portraitResult;
									[s3.browser evaluateTab:s3.testTab
													request:204
													 script:@"({width:window."
															@"innerWidth,height:"
															@"window.innerHeight})"];
								}]);
						}]);
}
- (void)runWarmViewPoolProbes {
	if (self.profiles.count < 2)
		return;
	ri_handle workTab = [self.profileTabs[self.profiles[1]] unsignedLongLongValue];
	if (workTab == 0)
		return;
	NSView *primaryView = self.content.subviews.lastObject;
	NSInteger removalsBefore = self.content.subviewRemovalCount;
	ri_status hideStatus = [self.browser setTab:self.testTab visible:NO];
	BOOL stillAttachedWhenHidden = primaryView != nil && primaryView.superview == self.content;
	BOOL hiddenAfterHide = primaryView != nil && primaryView.hidden;
	ri_status redundantHideStatus = [self.browser setTab:self.testTab visible:NO];
	ri_status workAttachStatus = [self.browser attachTab:workTab toView:self.content];
	NSView *workView = self.content.subviews.lastObject;
	ri_status workHideStatus = [self.browser setTab:workTab visible:NO];
	BOOL workStillAttachedWhenHidden = workView != nil && workView != primaryView &&
									   workView.superview == self.content && workView.hidden;
	NSUInteger poolCount = self.content.subviews.count;
	ri_status reattachStatus = [self.browser attachTab:self.testTab toView:self.content];
	ri_status idempotentReattachStatus = [self.browser attachTab:self.testTab toView:self.content];
	NSInteger removalsDuringWarmSwitch = self.content.subviewRemovalCount - removalsBefore;
	BOOL reattachSameView = primaryView != nil && primaryView.superview == self.content;
	BOOL reattachFrontmost = primaryView != nil && self.content.subviews.lastObject == primaryView;
	BOOL reattachVisible = primaryView != nil && !primaryView.hidden;
	ri_status workDetachStatus = [self.browser attachTab:workTab toView:nil];
	NSInteger removalsAfterDetach = self.content.subviewRemovalCount - removalsBefore;
	NSUInteger poolCountAfterDetach = self.content.subviews.count;
	self.v2Validation[@"warm_view_pool"] = @{
		@"hide_status": @(hideStatus),
		@"redundant_hide_status": @(redundantHideStatus),
		@"still_attached_when_hidden": @(stillAttachedWhenHidden),
		@"hidden_after_hide": @(hiddenAfterHide),
		@"work_attach_status": @(workAttachStatus),
		@"work_hide_status": @(workHideStatus),
		@"work_still_attached_when_hidden": @(workStillAttachedWhenHidden),
		@"pool_count": @(poolCount),
		@"reattach_status": @(reattachStatus),
		@"idempotent_reattach_status": @(idempotentReattachStatus),
		@"reattach_same_view": @(reattachSameView),
		@"reattach_frontmost": @(reattachFrontmost),
		@"reattach_visible": @(reattachVisible),
		@"removals_during_warm_switch": @(removalsDuringWarmSwitch),
		@"work_detach_status": @(workDetachStatus),
		@"removals_after_detach": @(removalsAfterDetach),
		@"pool_count_after_detach": @(poolCountAfterDetach)
	};
}
- (void)startDevToolsHostingProbes {
	uint64_t caps = [self.browser.information[@"capabilities"] unsignedLongLongValue];
	if ((caps & RI_CAP_CAPTURE_RESIZE) != 0)
		[self runWarmViewPoolProbes];
	if ((caps & RI_CAP_DEVTOOLS_HOSTING) == 0) {
		self.extendedV2Done = YES;
		[self writeReportIfReady];
		return;
	}
	NSMutableDictionary *dtHost = [NSMutableDictionary dictionary];
	self.v2Validation[@"devtools_hosting"] = dtHost;

	NSDictionary *closedState = nil;
	dtHost[@"state_closed_status"] = @([self.browser devtoolsStateForTab:self.testTab
																outState:&closedState]);
	if (closedState)
		dtHost[@"state_closed"] = closedState;
	dtHost[@"state_invalid_handle"] = @([self.browser devtoolsStateForTab:0 outState:nil]);
	dtHost[@"attach_closed"] = @([self.browser attachDevToolsForTab:self.testTab
															 toView:self.devtoolsContainer]);
	dtHost[@"attach_invalid_handle"] = @([self.browser attachDevToolsForTab:0 toView:nil]);
	dtHost[@"visible_closed"] = @([self.browser setDevToolsForTab:self.testTab visible:YES]);
	dtHost[@"focus_closed"] = @([self.browser focusDevToolsForTab:self.testTab]);
	dtHost[@"edit_closed"] = @([self.browser executeDevToolsEditCommand:@"SelectAll"
																 forTab:self.testTab]);
	dtHost[@"dock_invalid_side"] = @([self.browser setDevToolsDockSide:(ri_devtools_dock_side)99
																forTab:self.testTab]);
	dtHost[@"dock_invalid_handle"] = @([self.browser setDevToolsDockSide:RI_DEVTOOLS_DOCK_RIGHT
																  forTab:0]);
	dtHost[@"cancel_capture_invalid_handle"] = @([self.browser cancelCaptureForTab:0 request:0]);
	dtHost[@"delete_profile_invalid_key"] = @([self.browser deleteProfileData:@"../escape"]);
	dtHost[@"delete_profile_busy"] = @([self.browser deleteProfileData:@"personal"]);
	dtHost[@"exit_fullscreen_invalid_handle"] = @([self.browser exitFullscreenForTab:0]);
	dtHost[@"exit_fullscreen_status"] = @([self.browser exitFullscreenForTab:self.testTab]);

	ri_capture_options cancelOpts = {};
	cancelOpts.struct_size = sizeof(cancelOpts);
	cancelOpts.mode = RI_CAPTURE_FULL_PAGE;
	__weak RiarcSample *weak = self;
	dtHost[@"cancel_capture_submit"] =
		@([self.browser captureTab:self.testTab
						   request:250
						   options:&cancelOpts
						completion:^(NSDictionary<NSString *, id> *) {
							RiarcSample *sample = weak;
							if (sample)
								sample.cancelledCaptureFired = YES;
						}]);
	dtHost[@"cancel_capture_status"] = @([self.browser cancelCaptureForTab:self.testTab
																   request:250]);

	self.disposableProfile = [self.browser openProfile:@"disposable"];
	if ((caps & RI_CAP_PERMISSION_DISMISS) != 0) {
		self.v2Validation[@"permission_dismiss"] = [@{
			@"invalid_handle": @([self.browser respondPermission:999999
														decision:RI_PERMISSION_DISMISS]),
			@"invalid_decision": @([self.browser respondPermission:999999
														  decision:(ri_permission_decision)99])
		} mutableCopy];
	}
	if ((caps & RI_CAP_THEME_COLOR) != 0) {
		NSDictionary *themeColor = nil;
		ri_status colorStatus = [self.browser themeColorForTab:self.testTab outColor:&themeColor];
		NSDictionary *invalidHandleColor = nil;
		ri_status invalidHandle = [self.browser themeColorForTab:0 outColor:&invalidHandleColor];
		ri_status invalidArg = [self.browser themeColorForTab:self.testTab outColor:nil];
		self.v2Validation[@"theme_color"] = @{
			@"status": @(colorStatus),
			@"invalid_handle": @(invalidHandle),
			@"invalid_arg": @(invalidArg),
			@"color": themeColor ?: @{}
		};
	}
	if ((caps & RI_CAP_OMNIBAR_METADATA) != 0 && self.profiles.count > 0) {
		NSMutableDictionary *omniDict = [NSMutableDictionary dictionary];
		self.v2Validation[@"omnibar_metadata"] = omniDict;
		ri_handle session = 0;
		ri_handle primaryProfile = self.profiles.firstObject.unsignedLongLongValue;
		ri_status openStatus = [self.browser
			openOmnibarInProfile:primaryProfile
						 handler:^(NSDictionary<NSString *, id> *snapshot) {
							 RiarcSample *sample = weak;
							 if (!sample)
								 return;
							 uint64_t reqID = [snapshot[@"request_id"] unsignedLongLongValue];
							 BOOL done = [snapshot[@"done"] boolValue];
							 if (!done)
								 return;
							 NSMutableDictionary *dict = sample.v2Validation[@"omnibar_metadata"];
							 if (reqID == 1 && !dict[@"search_snapshot"]) {
								 dict[@"search_snapshot"] = snapshot;
								 NSURL *parsed = [NSURL URLWithString:sample.testURL];
								 NSString *hostPort =
									 parsed.port ? [NSString stringWithFormat:@"%@:%@", parsed.host,
																			  parsed.port]
												 : (parsed.host ?: @"127.0.0.1");
								 NSString *urlPrefix =
									 [NSString stringWithFormat:@"http://%@/st", hostPort];
								 dict[@"url_query_status"] =
									 @([sample.browser queryOmnibar:sample.omnibarSession
															request:2
															   text:urlPrefix
														  activeTab:sample.testTab]);
							 } else if (reqID == 2 && !dict[@"url_snapshot"]) {
								 dict[@"url_snapshot"] = snapshot;
								 ri_handle s = sample.omnibarSession;
								 sample.omnibarSession = 0;
								 dict[@"close_status"] = @([sample.browser closeOmnibar:s]);
								 sample.omnibarMetadataDone = YES;
								 [sample maybeFinishDevToolsHostingProbes];
							 }
						 }
					  outSession:&session];
		omniDict[@"open_status"] = @(openStatus);
		if (openStatus == RI_OK) {
			self.omnibarSession = session;
			omniDict[@"search_query_status"] = @([self.browser queryOmnibar:session
																	request:1
																	   text:@"riarc smoke query"
																  activeTab:self.testTab]);
		} else {
			self.omnibarMetadataDone = YES;
		}
	} else {
		self.omnibarMetadataDone = YES;
	}
	if ([self.storagePhase isEqualToString:@"write"]) {
		[self.browser evaluateTab:self.testTab
						  request:260
						   script:@"Notification.requestPermission(); true"];
	} else {
		self.notificationPermissionDone = YES;
	}

	[self.browser setDevToolsDockSide:RI_DEVTOOLS_DOCK_RIGHT forTab:self.testTab];
	self.devtoolsStage = 1;
	dtHost[@"open_status"] = @([self.browser devtoolsAction:RI_DEVTOOLS_ACTION_SHOW_CONSOLE
													 forTab:self.testTab]);
}
- (void)maybeFinishDevToolsHostingProbes {
	if (self.devtoolsStage == 4 && self.disposableProfileDone && self.notificationPermissionDone &&
		self.omnibarMetadataDone && !self.extendedV2Done) {
		self.v2Validation[@"devtools_hosting"][@"cancelled_capture_fired"] =
			@(self.cancelledCaptureFired);
		if (!self.wave1AStarted) {
			[self startWave1AProbes];
		}
	}
}
- (void)startWave1AProbes {
	self.wave1AStarted = YES;
	uint64_t caps = [self.browser.information[@"capabilities"] unsignedLongLongValue];
	const uint64_t wave1ACaps =
		RI_CAP_DOCK_MENU | RI_CAP_WINDOW_HOST | RI_CAP_NAVIGATION_LIFECYCLE | RI_CAP_EDITABLE_STATE;
	if ((caps & wave1ACaps) == 0 || self.profiles.count == 0) {
		self.wave1ADone = YES;
		self.extendedV2Done = YES;
		[self writeReportIfReady];
		return;
	}
	ri_handle primaryProfile = self.profiles.firstObject.unsignedLongLongValue;

	if ((caps & RI_CAP_DOCK_MENU) != 0) {
		NSMutableDictionary *dockDict = [NSMutableDictionary dictionary];
		self.v2Validation[@"dock_menu"] = dockDict;
		ri_status setStatus = [self.browser setDockMenuProvider:^NSMenu *_Nullable {
			NSMenu *menu = [[NSMenu alloc] initWithTitle:@"RiArcDock"];
			[menu addItemWithTitle:@"RiArc Test Dock Item" action:nil keyEquivalent:@""];
			return menu;
		}];
		dockDict[@"set_status"] = @(setStatus);
		id<NSApplicationDelegate> delegate = NSApp.delegate;
		NSMenu *dockMenu = [delegate respondsToSelector:@selector(applicationDockMenu:)]
							   ? [delegate applicationDockMenu:NSApp]
							   : nil;
		BOOL hasClientItem = NO;
		BOOL hasChromeProfileMenu = NO;
		for (NSMenuItem *item in dockMenu.itemArray) {
			if ([item.title isEqualToString:@"RiArc Test Dock Item"])
				hasClientItem = YES;
			if ([item.title containsString:@"Chromium"] || [item.title containsString:@"Person "])
				hasChromeProfileMenu = YES;
		}
		dockDict[@"has_client_item"] = @(hasClientItem);
		dockDict[@"has_chrome_profile_menu"] = @(hasChromeProfileMenu);
		ri_status clearStatus = [self.browser setDockMenuProvider:nil];
		dockDict[@"clear_status"] = @(clearStatus);
		NSMenu *clearedMenu = [delegate respondsToSelector:@selector(applicationDockMenu:)]
								  ? [delegate applicationDockMenu:NSApp]
								  : nil;
		dockDict[@"cleared_returns_nil"] = @(clearedMenu == nil);
	}

	if ((caps & RI_CAP_WINDOW_HOST) != 0) {
		NSMutableDictionary *winDict = [NSMutableDictionary dictionary];
		self.v2Validation[@"window_host"] = winDict;
		ri_handle dummyWin = 0;
		winDict[@"invalid_profile"] = @([self.browser registerWindowInProfile:0
																 nativeWindow:self.window
																	outWindow:&dummyWin]);
		winDict[@"invalid_active"] = @([self.browser setWindow:0 active:YES]);
		winDict[@"invalid_sync"] = @([self.browser syncTabs:@[] activeTab:0 forWindow:0]);
		winDict[@"invalid_unregister"] = @([self.browser unregisterWindow:0]);

		ri_handle regWin = 0;
		ri_status regStatus = [self.browser registerWindowInProfile:primaryProfile
													   nativeWindow:self.window
														  outWindow:&regWin];
		winDict[@"register_status"] = @(regStatus);
		self.registeredWindow = regWin;
		winDict[@"set_active_status"] = @([self.browser setWindow:regWin active:YES]);
		winDict[@"sync_status"] = @([self.browser syncTabs:@[@(self.testTab)]
												 activeTab:self.testTab
												 forWindow:regWin]);
	}

	if ((caps & RI_CAP_EDITABLE_STATE) != 0) {
		NSMutableDictionary *editDict = [NSMutableDictionary dictionary];
		self.v2Validation[@"editable_state"] = editDict;
		BOOL dummyEditable = NO;
		editDict[@"invalid_handle"] =
			@([self.browser isFocusedElementEditableForTab:0 outEditable:&dummyEditable]);
		editDict[@"invalid_arg"] = @([self.browser isFocusedElementEditableForTab:self.testTab
																	  outEditable:NULL]);
		BOOL beforeEditable = YES;
		ri_status beforeStatus = [self.browser isFocusedElementEditableForTab:self.testTab
																  outEditable:&beforeEditable];
		editDict[@"before_status"] = @(beforeStatus);
		editDict[@"before_editable"] = @(beforeEditable);
		[self.browser focusTab:self.testTab];
		[self.browser evaluateTab:self.testTab
						  request:270
						   script:@"(() => { const el = document.createElement('input'); "
								  @"el.id = 'riarc-edit-probe'; document.body.appendChild(el); "
								  @"el.focus(); return document.activeElement === el; })()"];
	} else {
		self.editableProbeDone = YES;
	}

	if ((caps & RI_CAP_NAVIGATION_LIFECYCLE) != 0) {
		NSMutableDictionary *life = [NSMutableDictionary dictionary];
		self.v2Validation[@"wave1a_lifecycle"] = life;
		life[@"clear_cache_status"] = @([self.browser clearSiteCacheForProfile:primaryProfile
																		origin:self.testURL]);
		NSURL *nextURL = [NSURL URLWithString:@"/next"
								relativeToURL:[NSURL URLWithString:self.testURL]];
		life[@"delete_history_status"] =
			@([self.browser deleteHistoryURL:nextURL.absoluteURL.absoluteString
								  forProfile:primaryProfile]);

		self.webuiStage = 1;
		self.webuiTab = [self.browser createTabInProfile:primaryProfile URL:@"chrome://settings"];
		if (self.registeredWindow != 0 && self.webuiTab != 0) {
			[self.browser syncTabs:@[@(self.testTab), @(self.webuiTab)]
						 activeTab:self.webuiTab
						 forWindow:self.registeredWindow];
		}
	} else {
		self.siteDataClearedDone = YES;
		self.historyClearedDone = YES;
		self.webuiStage = 8;
		[self maybeFinishWave1AProbes];
	}
}
- (void)finishWebUIProbe {
	if (self.webuiTab != 0) {
		ri_handle tab = self.webuiTab;
		self.webuiTab = 0;
		[self closeTab:tab];
	}
	if (self.registeredWindow != 0) {
		ri_handle win = self.registeredWindow;
		self.registeredWindow = 0;
		[self.browser syncTabs:@[@(self.testTab)] activeTab:self.testTab forWindow:win];
		NSMutableDictionary *winDict = self.v2Validation[@"window_host"];
		if (winDict) {
			winDict[@"unregister_status"] = @([self.browser unregisterWindow:win]);
		} else {
			[self.browser unregisterWindow:win];
		}
	}
	[self maybeFinishWave1AProbes];
}
- (void)maybeFinishWave1AProbes {
	if (self.wave1AStarted && !self.wave1ADone && self.webuiStage == 8 &&
		self.siteDataClearedDone && self.historyClearedDone && self.editableProbeDone) {
		self.wave1ADone = YES;
		self.extendedV2Done = YES;
		[self writeReportIfReady];
	}
}
- (void)writeReport {
	if (!self.reportPath)
		return;
	NSDictionary *report = @{
		@"schema_version": @1,
		@"storage_phase": self.storagePhase,
		@"sdk": self.browser.information,
		@"site_clearing_validation": self.siteClearingValidation ?: @{},
		@"v2_extended_validation": self.v2Validation ?: @{},
		@"events": self.events,
		@"lifecycle": @{@"client_stop_complete": @(self.stopComplete)}
	};
	NSData *data = [NSJSONSerialization dataWithJSONObject:report
												   options:NSJSONWritingPrettyPrinted
													 error:nil];
	[data writeToFile:self.reportPath options:NSDataWritingAtomic error:nil];
}
- (void)closeTab:(ri_handle)tab {
	[self.browser attachTab:tab toView:nil];
	ri_status status = [self.browser closeTab:tab];
	[self.closedTabs addObject:@(tab)];
	[self.events addObject:@{@"type": @"tab_closed", @"tab": @(tab), @"code": @(status)}];
	ri_status stale = [self.browser reload:tab];
	[self.events
		addObject:@{@"type": @"closed_handle_rejected", @"tab": @(tab), @"code": @(stale)}];
	NSWindow *popup = self.popups[@(tab)];
	popup.delegate = nil;
	[popup close];
	[self.popups removeObjectForKey:@(tab)];
	for (NSNumber *profile in self.profileTabs.allKeys)
		if ([self.profileTabs[profile] unsignedLongLongValue] == tab)
			[self.profileTabs removeObjectForKey:profile];
}
- (void)profileOne:(id)sender {
	if (self.profiles.count)
		[self activateTab:[self.profileTabs[self.profiles[0]] unsignedLongLongValue]];
}
- (void)profileTwo:(id)sender {
	if (self.profiles.count > 1)
		[self activateTab:[self.profileTabs[self.profiles[1]] unsignedLongLongValue]];
}
- (void)back:(id)sender {
	[self.browser goBack:self.activeTab];
}
- (void)openLocation:(id)sender {
	[self.window makeFirstResponder:self.address];
	[self.address selectText:nil];
}
- (void)quit:(id)sender {
	[self.browser quit];
}
- (void)forward:(id)sender {
	[self.browser goForward:self.activeTab];
}
- (void)reload:(id)sender {
	[self.browser reload:self.activeTab];
}
- (void)navigate:(id)sender {
	NSString *url = self.address.stringValue;
	if (![url containsString:@"://"])
		url = [@"https://" stringByAppendingString:url];
	[self.browser navigateTab:self.activeTab URL:url];
}
- (void)toggleSidebar:(id)sender {
	BOOL expand = self.content.frame.origin.x > 0;
	NSRect frame = self.content.frame;
	frame.origin.x = expand ? 0 : 180;
	frame.size.width = self.window.contentView.bounds.size.width - frame.origin.x;
	// The content view changes once; hover/animation never recreates WebContents.
	self.content.frame = frame;
}
- (BOOL)windowShouldClose:(NSWindow *)window {
	if (window == self.window) {
		[self.browser quit];
		return NO;
	}
	for (NSNumber *tab in self.popups.allKeys)
		if (self.popups[tab] == window) {
			[self closeTab:tab.unsignedLongLongValue];
			return NO;
		}
	return YES;
}
- (void)cleanup {
	[self.browser setDockMenuProvider:nil];
	if (self.webuiTab != 0) {
		ri_handle tab = self.webuiTab;
		self.webuiTab = 0;
		[self closeTab:tab];
	}
	if (self.registeredWindow != 0) {
		ri_handle win = self.registeredWindow;
		self.registeredWindow = 0;
		[self.browser unregisterWindow:win];
	}
	if (self.omnibarSession != 0) {
		[self.browser closeOmnibar:self.omnibarSession];
		self.omnibarSession = 0;
	}
	for (NSNumber *tab in self.popups.allKeys)
		[self closeTab:tab.unsignedLongLongValue];
	for (NSNumber *tab in self.profileTabs.allValues)
		[self closeTab:tab.unsignedLongLongValue];
	[self.profileTabs removeAllObjects];
	for (NSNumber *profile in self.profiles) {
		ri_status status = [self.browser closeProfile:profile.unsignedLongLongValue];
		[self.events
			addObject:@{@"type": @"profile_closed", @"profile": profile, @"code": @(status)}];
	}
	[self.profiles removeAllObjects];
	if (self.disposableProfile != 0) {
		ri_handle disposable = self.disposableProfile;
		self.disposableProfile = 0;
		ri_status closeStatus = [self.browser closeProfile:disposable];
		[self.events addObject:@{
			@"type": @"profile_closed",
			@"profile": @(disposable),
			@"code": @(closeStatus)
		}];
		ri_status deleteStatus = [self.browser deleteProfileData:@"disposable"];
		NSMutableDictionary *dtHost = self.v2Validation[@"devtools_hosting"];
		if (dtHost) {
			dtHost[@"disposable_close_status"] = @(closeStatus);
			dtHost[@"delete_profile_status"] = @(deleteStatus);
		}
	}
}
- (void)stop {
	self.browser.eventHandler = nil;
	[self cleanup];
	[self.browser invalidate];
	self.window.delegate = nil;
	[self.window close];
	self.stopComplete = YES;
	[self writeReport];
}
@end
static RiarcSample *gSample;
extern "C" __attribute__((visibility("default"))) int riarc_client_start_v2(const ri_api_v2 *api) {
	@autoreleasepool {
		RIBrowser *browser = [[RIBrowser alloc] initWithAPI:api];
		if (!browser)
			return 1;
		gSample = [[RiarcSample alloc] init];
		gSample.browser = browser;
		[gSample start];
		return 0;
	}
}
extern "C" __attribute__((visibility("default"))) void riarc_client_stop(void) {
	@autoreleasepool {
		[gSample stop];
		gSample = nil;
	}
}
