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
static int32_t FindMenuCommandID(NSArray<NSDictionary *> *items, NSString *needle) {
	for (NSDictionary *item in items) {
		NSString *label = item[@"label"] ?: @"";
		int itemType = [item[@"type"] intValue];
		if (itemType != RI_CONTEXT_ITEM_SEPARATOR && itemType != RI_CONTEXT_ITEM_SUBMENU &&
			[label containsString:needle]) {
			return [item[@"command_id"] intValue];
		}
		NSArray<NSDictionary *> *children = item[@"children"];
		if (children.count > 0) {
			int32_t found = FindMenuCommandID(children, needle);
			if (found != 0)
				return found;
		}
	}
	return 0;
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
@property(nonatomic, copy) NSString *mv3ExtensionPath;
@property(nonatomic) BOOL wave1BStarted;
@property(nonatomic) BOOL wave1BDone;
@property(nonatomic) NSInteger wave1BStage;
@property(nonatomic, copy) NSString *smokeExtensionID;
@property(nonatomic) ri_handle extTab;
@property(nonatomic) ri_handle extensionPopupHandle;
@property(nonatomic, strong) NSView *extensionPopupContainer;
@property(nonatomic) BOOL extPopupResizedTarget;
@property(nonatomic) BOOL extPopupBadgeUpdated;
@property(nonatomic) ri_handle extOmnibarSession;
@property(nonatomic) ri_handle extPopupCloseTab;
@property(nonatomic) ri_handle extTabClosePopupHandle;
@property(nonatomic) ri_handle extPromptCloseProfile;
@property(nonatomic) uint64_t extPromptCloseRequestID;
@property(nonatomic) int32_t smokeGlobalCmdKeyCode;
@property(nonatomic) uint32_t smokeGlobalCmdModifiers;
@property(nonatomic) BOOL browserImportStarted;
@property(nonatomic) BOOL browserImportDone;
@property(nonatomic) ri_handle importHistorySession;
@property(nonatomic) ri_handle importFaviconSession;
@property(nonatomic) ri_handle importCancelProfile;
@property(nonatomic) BOOL importCancelCallbackFired;
@property(nonatomic) NSUInteger importCancelCallbackCount;
@property(nonatomic, copy, nullable) NSDictionary<NSString *, id> *importCancelCallbackResult;
@property(nonatomic) BOOL stabilityStarted;
@property(nonatomic) BOOL stabilityDone;
@property(nonatomic) BOOL wave2ADone;
@property(nonatomic) NSInteger wave2AStage;
@property(nonatomic) ri_handle wave2ATab;
@property(nonatomic) ri_handle wave2ASourceTab;
@property(nonatomic, copy) NSString *wave2ADownloadDir;
@property(nonatomic, copy) NSString *wave2ASavePath;
@property(nonatomic) BOOL wave2AAlertSeen;
@property(nonatomic) BOOL wave2AConfirmSeen;
@property(nonatomic) BOOL wave2APromptSeen;
@property(nonatomic) BOOL wave2ABeforeUnloadStaySeen;
@property(nonatomic) BOOL wave2ABeforeUnloadLeaveSeen;
@property(nonatomic) BOOL wave2ASaveLinkDownloadSeen;
@property(nonatomic) BOOL wave2ACopyImagePasteboardOK;
@property(nonatomic) BOOL wave2ASavePageFileOK;
@property(nonatomic) BOOL wave2AViewSourceOK;
@property(nonatomic) BOOL wave2AImageMenuFlagsOK;
@property(nonatomic) BOOL wave2ALinkMenuFlagsOK;
@property(nonatomic) BOOL wave2BDone;
@property(nonatomic) NSInteger wave2BStage;
@property(nonatomic) ri_handle wave2BTab;
@property(nonatomic) ri_handle wave2BCancelTab;
@property(nonatomic) uint64_t wave2BCancelRequestID;
@property(nonatomic) NSInteger stabilityStage;
@property(nonatomic) ri_handle stabilityProfile;
@property(nonatomic) ri_handle crashTab;
@property(nonatomic) BOOL crashTerminatedSeen;
@property(nonatomic) int32_t crashExitReason;
@property(nonatomic) BOOL unsupportedPermRequestedSeen;
@property(nonatomic) BOOL stabilityMidiSettled;
@property(nonatomic) BOOL stabilityChurnDone;
@property(nonatomic) BOOL stabilityEval504Done;
@property(nonatomic) NSInteger stabilityExpectedPopups;
@property(nonatomic, copy, nullable) NSDictionary *stabilityPermResult;
@property(nonatomic) NSInteger churnPopupOpenedCount;
@property(nonatomic) NSInteger churnPopupClosedCount;
@property(nonatomic, strong) NSMutableSet<NSNumber *> *churnPopupHandles;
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
	self.churnPopupHandles = [NSMutableSet set];
	self.testURL = Argument(@"--riarc-test-url");
	self.reportPath = Argument(@"--riarc-test-report");
	self.storagePhase = Argument(@"--riarc-test-storage-phase") ?: @"write";
	self.mv3ExtensionPath = Argument(@"--riarc-test-mv3-extension");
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
		} else if (self.extPromptCloseProfile != 0 &&
				   profile.unsignedLongLongValue == self.extPromptCloseProfile) {
			self.wave1BStage = 17;
			NSMutableDictionary *extDict = self.v2Validation[@"wave1b_extensions"];
			if (extDict) {
				extDict[@"profile_close_prompt_install_status"] =
					@([self.browser installUnpackedExtensionAtPath:self.mv3ExtensionPath
														forProfile:self.extPromptCloseProfile]);
			}
		} else if (self.importCancelProfile != 0 &&
				   profile.unsignedLongLongValue == self.importCancelProfile) {
			[self runImportCancelCloseProbe];
		} else if (self.stabilityProfile != 0 &&
				   profile.unsignedLongLongValue == self.stabilityProfile &&
				   self.stabilityStage == 1) {
			[self startStabilityCrashProbe];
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
	if ([type isEqualToString:@"extension_install_completed"] && self.wave1BStage == 1 &&
		self.profiles.count > 0 &&
		[event[@"profile"] unsignedLongLongValue] ==
			self.profiles.firstObject.unsignedLongLongValue) {
		self.smokeExtensionID = event[@"text"] ?: @"";
		NSMutableDictionary *extDict = self.v2Validation[@"wave1b_extensions"];
		if (extDict) {
			extDict[@"install_completed"] = @YES;
			extDict[@"extension_id"] = self.smokeExtensionID;
		}
		self.wave1BStage = 2;
		[self handleWave1BExtensionsChanged];
	}
	if ([type isEqualToString:@"extension_install_completed"] && self.wave1BStage == 17 &&
		self.extPromptCloseProfile != 0 &&
		[event[@"profile"] unsignedLongLongValue] == self.extPromptCloseProfile) {
		NSString *installedID = event[@"text"] ?: @"";
		self.wave1BStage = 18;
		NSMutableDictionary *extDict = self.v2Validation[@"wave1b_extensions"];
		if (extDict) {
			extDict[@"profile_close_prompt_uninstall_status"] =
				@([self.browser uninstallExtension:installedID
										showPrompt:YES
										forProfile:self.extPromptCloseProfile]);
		}
	}
	if ([type isEqualToString:@"extensions_changed"] && self.wave1BStarted && !self.wave1BDone &&
		self.profiles.count > 0 &&
		[event[@"profile"] unsignedLongLongValue] ==
			self.profiles.firstObject.unsignedLongLongValue) {
		[self handleWave1BExtensionsChanged];
	}
	if ([type isEqualToString:@"extension_popup_opened"] && self.wave1BStage == 5) {
		NSDictionary *popupData = event[@"extension_popup"];
		ri_handle popup = [popupData[@"popup"] unsignedLongLongValue];
		if (popup != 0 && popup == self.extensionPopupHandle) {
			NSMutableDictionary *extDict = self.v2Validation[@"wave1b_extensions"];
			extDict[@"popup_opened"] = @YES;
			extDict[@"popup_attach_status"] =
				@([self.browser attachExtensionPopup:popup toView:self.extensionPopupContainer]);
			extDict[@"popup_attached_nsview"] = @(self.extensionPopupContainer.subviews.count > 0);
			extDict[@"popup_focus_status"] = @([self.browser focusExtensionPopup:popup]);
		}
	}
	if ([type isEqualToString:@"extension_popup_resized"] && self.wave1BStage == 5) {
		NSDictionary *popupData = event[@"extension_popup"];
		ri_handle popup = [popupData[@"popup"] unsignedLongLongValue];
		if (popup != 0 && popup == self.extensionPopupHandle) {
			int w = [popupData[@"width"] intValue];
			int h = [popupData[@"height"] intValue];
			NSMutableDictionary *extDict = self.v2Validation[@"wave1b_extensions"];
			extDict[@"popup_resized"] = @YES;
			extDict[@"popup_width"] = @(w);
			extDict[@"popup_height"] = @(h);
			if (w >= 400 && h >= 240) {
				self.extPopupResizedTarget = YES;
				[self maybeCloseExtensionPopup];
			}
		}
	}
	if ([type isEqualToString:@"extension_popup_opened"] && self.wave1BStage == 14) {
		NSDictionary *popupData = event[@"extension_popup"];
		ri_handle popup = [popupData[@"popup"] unsignedLongLongValue];
		if (popup != 0 && popup == self.extTabClosePopupHandle && self.extPopupCloseTab != 0) {
			self.wave1BStage = 15;
			ri_handle closingTab = self.extPopupCloseTab;
			self.extPopupCloseTab = 0;
			if (self.registeredWindow != 0) {
				[self.browser syncTabs:@[@(self.testTab), @(self.extTab)]
							 activeTab:self.extTab
							 forWindow:self.registeredWindow];
			}
			[self closeTab:closingTab];
		}
	}
	if ([type isEqualToString:@"extension_popup_closed"] && self.wave1BStage == 6) {
		NSDictionary *popupData = event[@"extension_popup"];
		ri_handle popup = [popupData[@"popup"] unsignedLongLongValue];
		if (popup != 0 && popup == self.extensionPopupHandle) {
			NSMutableDictionary *extDict = self.v2Validation[@"wave1b_extensions"];
			extDict[@"popup_closed"] = @YES;
			self.extensionPopupHandle = 0;
			[self.extensionPopupContainer removeFromSuperview];
			self.extensionPopupContainer = nil;
			[self startWave1BActionContextMenuProbe];
		}
	}
	if ([type isEqualToString:@"extension_popup_closed"] && self.wave1BStage == 15) {
		NSDictionary *popupData = event[@"extension_popup"];
		ri_handle popup = [popupData[@"popup"] unsignedLongLongValue];
		if (popup != 0 && popup == self.extTabClosePopupHandle) {
			NSMutableDictionary *extDict = self.v2Validation[@"wave1b_extensions"];
			extDict[@"tab_close_popup_closed_received"] = @YES;
			extDict[@"tab_close_popup_closed_tab"] = @(tab);
			self.extTabClosePopupHandle = 0;
			[self startWave1BProfileClosePendingPromptProbe];
		}
	}
	if ([type isEqualToString:@"context_menu_requested"] && self.wave1BStage == 8 &&
		self.extTab != 0 && tab == self.extTab) {
		NSDictionary *cm = event[@"context_menu"];
		uint64_t reqID = [event[@"request_id"] unsignedLongLongValue];
		NSArray<NSDictionary *> *dynamicItems = cm[@"dynamic_items"] ?: @[];
		int32_t cmdID = FindMenuCommandID(dynamicItems, @"RiArc Page Item");
		NSMutableDictionary *extDict = self.v2Validation[@"wave1b_extensions"];
		extDict[@"page_menu_received"] = @YES;
		extDict[@"page_menu_found_custom_item"] = @(cmdID != 0);
		if (cmdID != 0) {
			extDict[@"page_menu_execute_status"] =
				@([self.browser executeContextMenuForTab:self.extTab
											   requestID:reqID
												  action:RI_CONTEXT_ACTION_DYNAMIC
										dynamicCommandID:cmdID
												  outTab:NULL]);
			self.wave1BStage = 9;
			[self handleWave1BExtensionsChanged];
		} else {
			[self.browser dismissContextMenuForTab:self.extTab requestID:reqID];
		}
	}
	if ([type isEqualToString:@"extension_prompt_requested"] &&
		(self.wave1BStage == 20 || self.wave1BStage == 21)) {
		uint64_t reqID = [event[@"request_id"] unsignedLongLongValue];
		NSMutableDictionary *extDict = self.v2Validation[@"wave1b_extensions"];
		ri_handle primaryProfile = self.profiles.firstObject.unsignedLongLongValue;
		if (self.wave1BStage == 20) {
			extDict[@"uninstall_prompt"] = event[@"extension_prompt"] ?: @{};
			extDict[@"prompt_unexpected_nswindow_count"] = @([self unexpectedWindowClasses].count);
			extDict[@"uninstall_cancel_status"] =
				@([self.browser respondExtensionPrompt:reqID decision:RI_EXTENSION_PROMPT_CANCEL]);
			NSDictionary *stillThere = [self extensionEntryWithID:self.smokeExtensionID
															 name:nil
														  profile:primaryProfile
															  tab:self.testTab];
			extDict[@"still_installed_after_cancel"] = @(stillThere != nil);
			self.wave1BStage = 21;
			extDict[@"uninstall_prompt_2_status"] =
				@([self.browser uninstallExtension:self.smokeExtensionID
										showPrompt:YES
										forProfile:primaryProfile]);
		} else if (self.wave1BStage == 21) {
			extDict[@"uninstall_accept_status"] =
				@([self.browser respondExtensionPrompt:reqID decision:RI_EXTENSION_PROMPT_ACCEPT]);
			self.wave1BStage = 22;
			[self handleWave1BExtensionsChanged];
		}
	}
	if ([type isEqualToString:@"extension_prompt_requested"] && self.wave1BStage == 18 &&
		self.extPromptCloseProfile != 0 &&
		[event[@"profile"] unsignedLongLongValue] == self.extPromptCloseProfile) {
		uint64_t reqID = [event[@"request_id"] unsignedLongLongValue];
		self.extPromptCloseRequestID = reqID;
		self.wave1BStage = 19;
		ri_handle closingProfile = self.extPromptCloseProfile;
		self.extPromptCloseProfile = 0;
		ri_status closeStatus = [self.browser closeProfile:closingProfile];
		[self.events addObject:@{
			@"type": @"profile_closed",
			@"profile": @(closingProfile),
			@"code": @(closeStatus)
		}];
		ri_status staleRespondStatus =
			[self.browser respondExtensionPrompt:reqID decision:RI_EXTENSION_PROMPT_ACCEPT];
		ri_status deleteStatus = [self.browser deleteProfileData:@"ext_prompt_close"];
		NSMutableDictionary *extDict = self.v2Validation[@"wave1b_extensions"];
		if (extDict) {
			extDict[@"profile_close_with_pending_prompt_status"] = @(closeStatus);
			extDict[@"profile_close_stale_prompt_respond_status"] = @(staleRespondStatus);
			extDict[@"profile_close_delete_status"] = @(deleteStatus);
		}
	}
	if ([type isEqualToString:@"extension_prompt_cancelled"] && self.wave1BStage == 19 &&
		self.extPromptCloseRequestID != 0 &&
		[event[@"request_id"] unsignedLongLongValue] == self.extPromptCloseRequestID) {
		NSMutableDictionary *extDict = self.v2Validation[@"wave1b_extensions"];
		if (extDict) {
			extDict[@"profile_close_prompt_cancelled_received"] = @YES;
			extDict[@"profile_close_prompt_cancelled_code"] = event[@"code"];
		}
		self.extPromptCloseRequestID = 0;
		[self finishWave1BWriteEnableDisableAndCheck];
	}
	if ([type isEqualToString:@"permission_requested"] && self.stabilityStage == 7 &&
		self.crashTab != 0 && tab == self.crashTab) {
		self.unsupportedPermRequestedSeen = YES;
		uint64_t reqID = [event[@"request_id"] unsignedLongLongValue];
		[self.browser respondPermission:reqID decision:RI_PERMISSION_DISMISS];
	}
	if ([type isEqualToString:@"renderer_terminated"] && self.stabilityStage == 4 &&
		self.crashTab != 0 && tab == self.crashTab) {
		[self handleStabilityCrashTerminated:event];
	}
	if ([type isEqualToString:@"title_changed"] && self.stabilityStage == 7 &&
		!self.stabilityMidiSettled && self.crashTab != 0 && tab == self.crashTab) {
		NSString *title = event[@"title"] ?: @"";
		if ([title hasPrefix:@"midi-settled:"]) {
			self.stabilityMidiSettled = YES;
			[self runStabilityChurnAndFinish];
		}
	}
	if ([type isEqualToString:@"extension_popup_opened"] && self.stabilityStage == 7) {
		NSDictionary *popupData = event[@"extension_popup"];
		ri_handle popup = [popupData[@"popup"] unsignedLongLongValue];
		if (popup != 0) {
			[self.churnPopupHandles addObject:@(popup)];
			self.churnPopupOpenedCount += 1;
		}
	}
	if ([type isEqualToString:@"extension_popup_closed"] && self.stabilityStage == 7) {
		NSDictionary *popupData = event[@"extension_popup"];
		ri_handle popup = [popupData[@"popup"] unsignedLongLongValue];
		if (popup != 0 && [self.churnPopupHandles containsObject:@(popup)]) {
			self.churnPopupClosedCount += 1;
			[self maybeFinishStabilityProbes];
		}
	}
	if ([type isEqualToString:@"navigation_finished"]) {
		if (self.stabilityStage == 2 && self.crashTab != 0 && tab == self.crashTab &&
			[event[@"code"] intValue] == 0) {
			self.stabilityStage = 3;
			[self.browser evaluateTab:self.crashTab
							  request:500
							   script:@"document.getElementById('page')?.textContent || ''"];
		}
		if (self.stabilityStage == 5 && self.crashTab != 0 && tab == self.crashTab &&
			[event[@"code"] intValue] == 0 && [event[@"url"] containsString:@"/start"]) {
			self.stabilityStage = 6;
			[self.browser
				evaluateTab:self.crashTab
					request:502
					 script:@"(() => {"
							@" const page = document.getElementById('page')?.textContent || '';"
							@" const btn = document.createElement('button');"
							@" btn.id = 'riarc-crash-recover';"
							@" window.__riarcRecovered = false;"
							@" btn.onclick = () => { window.__riarcRecovered = true; };"
							@" document.body.appendChild(btn);"
							@" btn.click();"
							@" return { page, interactive: window.__riarcRecovered === true };"
							@"})()"];
		}
		if (self.wave1BStage == 13 && self.extPopupCloseTab != 0 && tab == self.extPopupCloseTab &&
			[event[@"code"] intValue] == 0) {
			if (self.registeredWindow != 0) {
				[self.browser syncTabs:@[@(self.testTab), @(self.extTab), @(self.extPopupCloseTab)]
							 activeTab:self.extPopupCloseTab
							 forWindow:self.registeredWindow];
				[self.browser setWindow:self.registeredWindow active:YES];
			}
			ri_handle tabClosePopup = 0;
			ri_status invokeStatus = [self.browser invokeExtensionAction:self.smokeExtensionID
																  forTab:self.extPopupCloseTab
																outPopup:&tabClosePopup];
			NSMutableDictionary *extDict = self.v2Validation[@"wave1b_extensions"];
			if (extDict) {
				extDict[@"tab_close_popup_invoke_status"] = @(invokeStatus);
				extDict[@"tab_close_popup_handle_nonzero"] = @(tabClosePopup != 0);
			}
			self.extTabClosePopupHandle = tabClosePopup;
			self.wave1BStage = 14;
		}
		if (self.wave1BStage == 3 && self.extTab != 0 && tab == self.extTab &&
			[event[@"code"] intValue] == 0 && [event[@"url"] isEqual:self.testURL]) {
			self.wave1BStage = 4;
			[self.browser evaluateTab:self.extTab
							  request:301
							   script:@"document.documentElement.dataset.riarcMv3Content || ''"];
		}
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
		} else if (request == 301 && self.wave1BStage == 4 && tab == self.extTab) {
			id decoded = [NSJSONSerialization
				JSONObjectWithData:[event[@"json"] dataUsingEncoding:NSUTF8StringEncoding]
						   options:NSJSONReadingFragmentsAllowed
							 error:nil];
			NSMutableDictionary *extDict = self.v2Validation[@"wave1b_extensions"];
			extDict[@"content_script_value"] =
				[decoded isKindOfClass:NSString.class] ? decoded : @"";
			[self startWave1BPopupProbe];
		} else if (request == 410) {
			NSDictionary *value = ResultObject(event[@"json"]);
			NSString *cookieStr =
				[value[@"cookie"] isKindOfClass:NSString.class] ? value[@"cookie"] : @"";
			NSMutableDictionary *imp = self.v2Validation[@"browser_import"];
			imp[@"cookie_visible_write"] =
				@([cookieStr containsString:@"riarc_imported_cookie=from_import_ok"]);
			[self continueBrowserImportWriteAfterCookies];
		} else if (request == 411) {
			NSDictionary *value = ResultObject(event[@"json"]);
			NSString *cookieStr =
				[value[@"cookie"] isKindOfClass:NSString.class] ? value[@"cookie"] : @"";
			NSMutableDictionary *imp = self.v2Validation[@"browser_import"];
			imp[@"cookie_persisted_verify"] =
				@([cookieStr containsString:@"riarc_imported_cookie=from_import_ok"]);
			[self continueBrowserImportVerifyAfterCookies];
		} else if (request == 500 && self.stabilityStage == 3 && tab == self.crashTab) {
			id decoded = [NSJSONSerialization
				JSONObjectWithData:[event[@"json"] dataUsingEncoding:NSUTF8StringEncoding]
						   options:NSJSONReadingFragmentsAllowed
							 error:nil];
			NSMutableDictionary *stab = self.v2Validation[@"stability"];
			stab[@"pre_crash_page"] = [decoded isKindOfClass:NSString.class] ? decoded : @"";
			stab[@"crash_tab"] = @(self.crashTab);
			self.stabilityStage = 4;
			stab[@"crash_nav_status"] = @([self.browser navigateTab:self.crashTab
																URL:@"chrome://crash"]);
		} else if (request == 502 && self.stabilityStage == 6 && tab == self.crashTab) {
			NSMutableDictionary *stab = self.v2Validation[@"stability"];
			stab[@"post_crash_recovery"] = ResultObject(event[@"json"]);
			[self startStabilityUnsupportedPermAndChurn];
		} else if (request == 503 && self.stabilityStage == 7 && tab == self.crashTab) {
			// Wait for RI_TITLE_CHANGED ("midi-settled:...") emitted when the
			// unsupported permission promise settles.
		} else if (request == 504 && self.stabilityStage == 7 && tab == self.crashTab) {
			self.stabilityPermResult = ResultObject(event[@"json"]);
			self.stabilityEval504Done = YES;
			[self maybeFinishStabilityProbes];
		} else if (request == 601 && self.wave2AStage == 1 && tab == self.wave2ATab) {
			id decoded = [NSJSONSerialization
				JSONObjectWithData:[event[@"json"] dataUsingEncoding:NSUTF8StringEncoding]
						   options:NSJSONReadingFragmentsAllowed
							 error:nil];
			NSMutableDictionary *w2a = self.v2Validation[@"wave2a"];
			w2a[@"auth_page_text"] = [decoded isKindOfClass:NSString.class] ? decoded : @"";
			self.wave2AStage = 2;
			NSURL *cancelURL = [NSURL URLWithString:@"/auth-cancel"
									  relativeToURL:[NSURL URLWithString:self.testURL]];
			[self.browser navigateTab:self.wave2ATab URL:cancelURL.absoluteURL.absoluteString];
		} else if (request == 602 && self.wave2AStage == 3 && tab == self.wave2ATab) {
			NSMutableDictionary *w2a = self.v2Validation[@"wave2a"];
			w2a[@"js_dialog_eval_result"] = ResultObject(event[@"json"]);
			self.wave2AStage = 4;
			// Grant transient user activation so Chromium allows the beforeunload dialog.
			[self triggerLeftClickInContentAtWebX:40 webY:40];
			__weak RiarcSample *weakSelf = self;
			dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(150 * NSEC_PER_MSEC)),
						   dispatch_get_main_queue(), ^{
							   RiarcSample *s = weakSelf;
							   if (!s || s.wave2AStage != 4)
								   return;
							   [s.browser dispatchBeforeUnloadForTab:s.wave2ATab autoCancel:NO];
						   });
		} else if (request == 603 && self.wave2AStage == 10 && tab == self.wave2ATab) {
			id decoded = [NSJSONSerialization
				JSONObjectWithData:[event[@"json"] dataUsingEncoding:NSUTF8StringEncoding]
						   options:NSJSONReadingFragmentsAllowed
							 error:nil];
			NSMutableDictionary *w2a = self.v2Validation[@"wave2a"];
			w2a[@"subframe_setup_ok"] =
				[decoded isKindOfClass:NSNumber.class] ? @([decoded boolValue]) : @NO;
			[self triggerRightClickInContentAtWebX:340 webY:40];
		} else if (request == 604 && self.wave2AStage == 11 && tab == self.wave2ATab) {
			NSDictionary *res = ResultObject(event[@"json"]);
			NSMutableDictionary *w2a = self.v2Validation[@"wave2a"];
			w2a[@"reload_frame_main_token"] = res[@"mainToken"] ?: [NSNull null];
			w2a[@"reload_frame_sub_token"] = res[@"subToken"] ?: [NSNull null];
			[self startWave2AViewSourceContextMenuProbe];
		}
	}
	if ([type isEqualToString:@"navigation_policy_requested"]) {
		uint64_t requestID = [event[@"request_id"] unsignedLongLongValue];
		NSString *policyURL = event[@"url"] ?: @"";
		if (self.webuiTab != 0 && tab == self.webuiTab &&
			[policyURL containsString:@"/abort-probe"]) {
			[self.browser respondNavigationPolicy:requestID decision:RI_NAV_DECISION_CANCEL];
		} else {
			BOOL knownTab = tab != 0 && ![self.closedTabs containsObject:@(tab)] &&
							(tab == self.activeTab || tab == self.webuiTab || tab == self.extTab ||
							 tab == self.crashTab || self.popups[@(tab)] != nil ||
							 [self.profileTabs.allValues containsObject:@(tab)]);
			[self.browser
				respondNavigationPolicy:requestID
							   decision:knownTab ? RI_NAV_DECISION_ALLOW : RI_NAV_DECISION_CANCEL];
		}
	}
	if ([type isEqualToString:@"auth_requested"] && self.wave2ATab != 0 && tab == self.wave2ATab) {
		NSMutableDictionary *w2a = self.v2Validation[@"wave2a"];
		NSDictionary *auth = event[@"auth_challenge"] ?: @{};
		uint64_t reqID = [event[@"request_id"] unsignedLongLongValue];
		if (self.wave2AStage == 1) {
			w2a[@"auth_challenge_realm"] = auth[@"realm"] ?: @"";
			w2a[@"auth_challenge_scheme"] = auth[@"scheme"] ?: @"";
			w2a[@"auth_challenge_is_proxy"] = auth[@"is_proxy"] ?: @NO;
			w2a[@"auth_challenge_host"] = auth[@"host"] ?: @"";
			w2a[@"auth_respond_accept_status"] = @([self.browser respondAuth:reqID
																	  accept:YES
																	username:@"riarc"
																	password:@"wave2a"]);
		} else if (self.wave2AStage == 2) {
			w2a[@"auth_cancel_seen"] = @YES;
			w2a[@"auth_respond_cancel_status"] = @([self.browser respondAuth:reqID
																	  accept:NO
																	username:nil
																	password:nil]);
		}
	}
	if ([type isEqualToString:@"js_dialog_requested"] && self.wave2ATab != 0 &&
		tab == self.wave2ATab) {
		NSDictionary *dlg = event[@"js_dialog"] ?: @{};
		int dlgType = [dlg[@"type"] intValue];
		uint64_t reqID = [event[@"request_id"] unsignedLongLongValue];
		if (dlgType == RI_JS_DIALOG_ALERT) {
			self.wave2AAlertSeen = YES;
			[self.browser respondJsDialog:reqID accept:YES promptText:nil];
		} else if (dlgType == RI_JS_DIALOG_CONFIRM) {
			self.wave2AConfirmSeen = YES;
			[self.browser respondJsDialog:reqID accept:YES promptText:nil];
		} else if (dlgType == RI_JS_DIALOG_PROMPT) {
			self.wave2APromptSeen = YES;
			[self.browser respondJsDialog:reqID accept:YES promptText:@"wave2a-answer"];
		} else if (dlgType == RI_JS_DIALOG_BEFOREUNLOAD) {
			BOOL stay = (self.wave2AStage == 4);
			[self.browser respondJsDialog:reqID accept:!stay promptText:nil];
		}
	}
	if ([type isEqualToString:@"beforeunload_completed"] && self.wave2ATab != 0 &&
		tab == self.wave2ATab) {
		BOOL proceed = [event[@"boolean_flag"] intValue] != 0;
		if (self.wave2AStage == 4 && !proceed) {
			self.wave2ABeforeUnloadStaySeen = YES;
			self.wave2AStage = 5;
			[self.browser dispatchBeforeUnloadForTab:self.wave2ATab autoCancel:NO];
		} else if (self.wave2AStage == 5 && proceed) {
			self.wave2ABeforeUnloadLeaveSeen = YES;
			[self startWave2ASavePageProbe];
		}
	}
	if ([type isEqualToString:@"download_updated"] && self.wave2ATab != 0) {
		NSDictionary *dl = event[@"download"] ?: @{};
		NSString *target = dl[@"target_path"] ?: @"";
		int state = [dl[@"state"] intValue];
		if (self.wave2AStage == 6 && state == RI_DOWNLOAD_COMPLETED &&
			[target isEqualToString:self.wave2ASavePath]) {
			NSString *html = [NSString stringWithContentsOfFile:self.wave2ASavePath
													   encoding:NSUTF8StringEncoding
														  error:nil];
			self.wave2ASavePageFileOK = [html containsString:@"save-page-marker"];
			[self startWave2AContextMenuProbe];
		} else if (self.wave2AStage == 9 && state == RI_DOWNLOAD_COMPLETED &&
				   [dl[@"file_name"] containsString:@"favicon"]) {
			self.wave2ASaveLinkDownloadSeen = YES;
			NSMutableDictionary *w2a = self.v2Validation[@"wave2a"];
			w2a[@"save_link_target_path"] = target;
			[self startWave2ASubframeReloadProbe];
		}
	}
	if ([type isEqualToString:@"context_menu_requested"] &&
		((self.wave2ATab != 0 && tab == self.wave2ATab) ||
		 (self.wave2ASourceTab != 0 && tab == self.wave2ASourceTab))) {
		NSDictionary *cm = event[@"context_menu"] ?: @{};
		uint64_t reqID = [event[@"request_id"] unsignedLongLongValue];
		uint64_t flags = [cm[@"flags"] unsignedLongLongValue];
		NSString *pageURL = cm[@"page_url"] ?: @"";
		NSString *frameURL = cm[@"frame_url"] ?: @"";
		NSMutableDictionary *w2a = self.v2Validation[@"wave2a"];
		if (self.wave2AStage == 8 && tab == self.wave2ATab) {
			self.wave2AImageMenuFlagsOK = (flags & RI_CONTEXT_FLAG_CAN_SAVE_IMAGE) != 0 &&
										  (flags & RI_CONTEXT_FLAG_CAN_COPY_IMAGE) != 0 &&
										  (flags & RI_CONTEXT_FLAG_CAN_VIEW_SOURCE) != 0 &&
										  [pageURL containsString:@"/wave2a-media"] &&
										  [frameURL containsString:@"/wave2a-media"];
			w2a[@"image_menu_page_url"] = pageURL;
			w2a[@"image_menu_flags"] = @(flags);
			ri_status copyStatus =
				[self.browser executeContextMenuForTab:self.wave2ATab
											 requestID:reqID
												action:RI_CONTEXT_ACTION_COPY_IMAGE
									  dynamicCommandID:0
												outTab:nil];
			w2a[@"copy_image_status"] = @(copyStatus);
			__weak RiarcSample *weakSelf = self;
			dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(800 * NSEC_PER_MSEC)),
						   dispatch_get_main_queue(), ^{
							   RiarcSample *s = weakSelf;
							   if (!s || s.wave2AStage != 8)
								   return;
							   const char *pbName = getenv("RIARC_TEST_PASTEBOARD_NAME");
							   if (pbName && pbName[0] != '\0') {
								   NSPasteboard *pb = [NSPasteboard
									   pasteboardWithName:[NSString stringWithUTF8String:pbName]];
								   NSData *png = [pb dataForType:NSPasteboardTypePNG];
								   s.wave2ACopyImagePasteboardOK = (png.length > 8);
							   }
							   s.wave2AStage = 9;
							   [s triggerRightClickInContentAtWebX:200 webY:30];
						   });
		} else if (self.wave2AStage == 9 && tab == self.wave2ATab) {
			self.wave2ALinkMenuFlagsOK = (flags & RI_CONTEXT_FLAG_CAN_SAVE_LINK) != 0;
			w2a[@"link_menu_flags"] = @(flags);
			ri_status saveLinkStatus =
				[self.browser executeContextMenuForTab:self.wave2ATab
											 requestID:reqID
												action:RI_CONTEXT_ACTION_SAVE_LINK_AS
									  dynamicCommandID:0
												outTab:nil];
			w2a[@"save_link_status"] = @(saveLinkStatus);
		} else if (self.wave2AStage == 10 && tab == self.wave2ATab) {
			w2a[@"subframe_menu_is_subframe"] = @((flags & RI_CONTEXT_FLAG_IS_SUBFRAME) != 0);
			w2a[@"subframe_menu_can_view_source"] =
				@((flags & RI_CONTEXT_FLAG_CAN_VIEW_SOURCE) != 0);
			w2a[@"subframe_menu_frame_url"] = frameURL;
			ri_status reloadFrameStatus =
				[self.browser executeContextMenuForTab:self.wave2ATab
											 requestID:reqID
												action:RI_CONTEXT_ACTION_RELOAD_FRAME
									  dynamicCommandID:0
												outTab:nil];
			w2a[@"reload_frame_status"] = @(reloadFrameStatus);
			self.wave2AStage = 11;
			__weak RiarcSample *weakSelf = self;
			dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(600 * NSEC_PER_MSEC)),
						   dispatch_get_main_queue(), ^{
							   RiarcSample *s = weakSelf;
							   if (!s || s.wave2AStage != 11)
								   return;
							   [s.browser
								   evaluateTab:s.wave2ATab
									   request:604
										script:@"({ mainToken: window.__mainReloadToken || null, "
											   @"subToken: (document.getElementById('sub') && "
											   @"document.getElementById('sub').contentWindow) ? "
											   @"(document.getElementById('sub').contentWindow."
											   @"__subReloadToken || null) : 'missing' })"];
						   });
		} else if (self.wave2AStage == 12 && tab == self.wave2ATab) {
			ri_handle sourceTab = 0;
			ri_status viewSrcStatus =
				[self.browser executeContextMenuForTab:self.wave2ATab
											 requestID:reqID
												action:RI_CONTEXT_ACTION_VIEW_PAGE_SOURCE
									  dynamicCommandID:0
												outTab:&sourceTab];
			w2a[@"view_page_source_status"] = @(viewSrcStatus);
			self.wave2AViewSourceOK = (viewSrcStatus == RI_OK && sourceTab != 0);
			if (sourceTab == 0) {
				[self finishWave2AProbes];
				return;
			}
			self.wave2ASourceTab = sourceTab;
			self.wave2AStage = 13;
			[self.browser attachTab:self.wave2ATab toView:nil];
			[self.browser attachTab:sourceTab toView:self.content];
			[self.browser setTab:sourceTab visible:YES];
			self.activeTab = sourceTab;
		} else if (self.wave2AStage == 13 && tab == self.wave2ASourceTab) {
			w2a[@"view_source_guard_flag_clear"] =
				@((flags & RI_CONTEXT_FLAG_CAN_VIEW_SOURCE) == 0);
			ri_handle nestedTab = 0;
			ri_status nestedStatus =
				[self.browser executeContextMenuForTab:self.wave2ASourceTab
											 requestID:reqID
												action:RI_CONTEXT_ACTION_VIEW_PAGE_SOURCE
									  dynamicCommandID:0
												outTab:&nestedTab];
			w2a[@"view_source_guard_status"] = @(nestedStatus);
			w2a[@"view_source_guard_nested_tab"] = @(nestedTab);
			if (nestedTab != 0)
				[self closeTab:nestedTab];
			ri_handle srcTab = self.wave2ASourceTab;
			self.wave2ASourceTab = 0;
			[self closeTab:srcTab];
			[self finishWave2AProbes];
		}
	}
	if ([type isEqualToString:@"password_prompt_requested"] &&
		((self.wave2BTab != 0 && tab == self.wave2BTab) ||
		 (self.wave2BCancelTab != 0 && tab == self.wave2BCancelTab))) {
		NSMutableDictionary *w2b = self.v2Validation[@"wave2b"];
		NSDictionary *p = event[@"password_prompt"] ?: @{};
		uint64_t reqID = [event[@"request_id"] unsignedLongLongValue];
		int kind = [p[@"kind"] intValue];
		BOOL isVerify = [self.storagePhase isEqualToString:@"verify"];
		if (!isVerify && self.wave2BStage == 1 && tab == self.wave2BCancelTab) {
			w2b[@"cancel_prompt_seen"] = @YES;
			w2b[@"cancel_prompt_username"] = p[@"username"] ?: @"";
			self.wave2BCancelRequestID = reqID;
			self.wave2BStage = 2;
			ri_handle pendingTab = self.wave2BCancelTab;
			self.wave2BCancelTab = 0;
			[self closeTab:pendingTab];
		} else if (!isVerify && self.wave2BStage == 3 && tab == self.wave2BTab) {
			w2b[@"save_kind"] = @(kind);
			w2b[@"save_origin"] = p[@"origin"] ?: @"";
			w2b[@"save_username"] = p[@"username"] ?: @"";
			w2b[@"save_has_plaintext_password"] = @(p[@"password"] != nil);
			w2b[@"save_password_length"] = p[@"password_length"] ?: @(-1);
			w2b[@"save_can_never_save"] = p[@"can_never_save"] ?: @NO;
			ri_status acceptStatus =
				[self.browser respondPasswordPrompt:reqID
										   decision:RI_PASSWORD_PROMPT_SAVE_OR_UPDATE
									 editedUsername:nil];
			ri_status staleStatus = [self.browser respondPasswordPrompt:reqID
															   decision:RI_PASSWORD_PROMPT_DISMISS
														 editedUsername:nil];
			w2b[@"save_respond_status"] = @(acceptStatus);
			w2b[@"save_stale_respond_status"] = @(staleStatus);
			[self finishWave2BProbes];
		} else if (isVerify && self.wave2BStage == 1 && tab == self.wave2BTab) {
			w2b[@"update_kind"] = @(kind);
			w2b[@"update_origin"] = p[@"origin"] ?: @"";
			w2b[@"update_username"] = p[@"username"] ?: @"";
			w2b[@"update_has_plaintext_password"] = @(p[@"password"] != nil);
			w2b[@"update_password_length"] = p[@"password_length"] ?: @(-1);
			w2b[@"update_can_never_save"] = p[@"can_never_save"] ?: @NO;
			ri_status neverStatus = [self.browser respondPasswordPrompt:reqID
															   decision:RI_PASSWORD_PROMPT_NEVER
														 editedUsername:nil];
			ri_status dismissStatus = [self.browser respondPasswordPrompt:reqID
																 decision:RI_PASSWORD_PROMPT_DISMISS
														   editedUsername:nil];
			w2b[@"update_never_status"] = @(neverStatus);
			w2b[@"update_dismiss_status"] = @(dismissStatus);
			[self finishWave2BProbes];
		}
	}
	if ([type isEqualToString:@"password_prompt_cancelled"] && self.wave2BStage == 2 &&
		self.wave2BCancelRequestID != 0 &&
		[event[@"request_id"] unsignedLongLongValue] == self.wave2BCancelRequestID) {
		NSMutableDictionary *w2b = self.v2Validation[@"wave2b"];
		w2b[@"cancel_event_seen"] = @YES;
		w2b[@"cancel_event_code"] = event[@"code"];
		ri_handle profile = [self.profiles.firstObject unsignedLongLongValue];
		NSURL *loginURL = [NSURL URLWithString:@"/login"
								 relativeToURL:[NSURL URLWithString:self.testURL]];
		ri_handle saveTab = [self.browser createTabInProfile:profile
														 URL:loginURL.absoluteURL.absoluteString];
		if (saveTab == 0) {
			[self finishWave2BProbes];
			return;
		}
		self.wave2BTab = saveTab;
		self.wave2BStage = 3;
		[self.browser attachTab:saveTab toView:self.content];
		[self.browser setTab:saveTab visible:YES];
		self.activeTab = saveTab;
	}
	if ([type isEqualToString:@"navigation_finished"] &&
		((self.wave2BTab != 0 && tab == self.wave2BTab) ||
		 (self.wave2BCancelTab != 0 && tab == self.wave2BCancelTab))) {
		NSString *url = event[@"url"] ?: @"";
		if ([url hasSuffix:@"/login"]) {
			BOOL isVerify = [self.storagePhase isEqualToString:@"verify"];
			BOOL isCancel = (!isVerify && tab == self.wave2BCancelTab);
			NSString *user = isCancel ? @"pending_user" : @"riarc_user";
			NSString *pass =
				isVerify ? @"wave2b_updated" : (isCancel ? @"pending_secret" : @"wave2b_secret");
			NSString *focusScript =
				[NSString stringWithFormat:@"const u=document.getElementById('username');"
										   @"const p=document.getElementById('password');"
										   @"u.focus();u.value='%@';p.focus();p.value=''; true",
										   user];
			__weak RiarcSample *weakSelf = self;
			ri_handle targetTab = tab;
			dispatch_after(
				dispatch_time(DISPATCH_TIME_NOW, (int64_t)(250 * NSEC_PER_MSEC)),
				dispatch_get_main_queue(), ^{
					RiarcSample *s = weakSelf;
					if (!s || s.wave2BDone)
						return;
					if (targetTab != s.wave2BTab && targetTab != s.wave2BCancelTab)
						return;
					[s.browser focusTab:targetTab];
					[s triggerLeftClickInContentAtWebX:200 webY:120];
					dispatch_after(
						dispatch_time(DISPATCH_TIME_NOW, (int64_t)(80 * NSEC_PER_MSEC)),
						dispatch_get_main_queue(), ^{
							RiarcSample *s1 = weakSelf;
							if (!s1 || s1.wave2BDone)
								return;
							if (targetTab != s1.wave2BTab && targetTab != s1.wave2BCancelTab)
								return;
							[s1.browser evaluateTab:targetTab request:701 script:focusScript];
							dispatch_after(
								dispatch_time(DISPATCH_TIME_NOW, (int64_t)(120 * NSEC_PER_MSEC)),
								dispatch_get_main_queue(), ^{
									RiarcSample *s2 = weakSelf;
									if (!s2 || s2.wave2BDone)
										return;
									if (targetTab != s2.wave2BTab &&
										targetTab != s2.wave2BCancelTab)
										return;
									NSPoint winPoint =
										NSMakePoint(s2.content.frame.origin.x + 20.0,
													s2.content.frame.origin.y + 20.0);
									NSView *target = [s2.content hitTest:winPoint]
														 ?: s2.content.subviews.lastObject;
									if ([target conformsToProtocol:@protocol(NSTextInputClient)]) {
										[(id<NSTextInputClient>)target
												  insertText:pass
											replacementRange:NSMakeRange(NSNotFound, 0)];
									} else {
										NSTimeInterval ts = NSProcessInfo.processInfo.systemUptime;
										for (NSUInteger i = 0; i < pass.length; ++i) {
											NSString *ch =
												[pass substringWithRange:NSMakeRange(i, 1)];
											NSEvent *kd = [NSEvent
														   keyEventWithType:NSEventTypeKeyDown
																   location:NSZeroPoint
															  modifierFlags:0
																  timestamp:ts + (double)i * 0.002
															   windowNumber:s2.window.windowNumber
																	context:nil
																 characters:ch
												charactersIgnoringModifiers:ch
																  isARepeat:NO
																	keyCode:0];
											[target keyDown:kd];
										}
									}
									dispatch_after(
										dispatch_time(DISPATCH_TIME_NOW,
													  (int64_t)(120 * NSEC_PER_MSEC)),
										dispatch_get_main_queue(), ^{
											RiarcSample *s3 = weakSelf;
											if (!s3 || s3.wave2BDone)
												return;
											if (targetTab != s3.wave2BTab &&
												targetTab != s3.wave2BCancelTab)
												return;
											[s3.browser
												evaluateTab:targetTab
													request:702
													 script:@"document.getElementById('submit')."
															@"click(); true"];
										});
								});
						});
				});
		}
	}
	if ([type isEqualToString:@"navigation_finished"] && self.wave2ATab != 0 &&
		tab == self.wave2ATab) {
		NSString *url = event[@"url"] ?: @"";
		if (self.wave2AStage == 1 && [url containsString:@"/auth"]) {
			[self.browser evaluateTab:self.wave2ATab
							  request:601
							   script:@"document.getElementById('page').textContent"];
		} else if (self.wave2AStage == 2 && [url containsString:@"/auth-cancel"]) {
			self.wave2AStage = 3;
			NSURL *bu = [NSURL URLWithString:@"/beforeunload"
							   relativeToURL:[NSURL URLWithString:self.testURL]];
			[self.browser navigateTab:self.wave2ATab URL:bu.absoluteURL.absoluteString];
		} else if (self.wave2AStage == 3 && [url containsString:@"/beforeunload"]) {
			BOOL needed = NO;
			ri_status needStatus = [self.browser needBeforeUnloadForTab:self.wave2ATab
															  outNeeded:&needed];
			NSMutableDictionary *w2a = self.v2Validation[@"wave2a"];
			w2a[@"need_beforeunload_status"] = @(needStatus);
			w2a[@"need_beforeunload_value"] = @(needed);
			[self.browser evaluateTab:self.wave2ATab
							  request:602
							   script:@"alert('a'); ({c: confirm('b'), p: prompt('c', 'd')})"];
		} else if (self.wave2AStage == 6 && [url containsString:@"/save-page"]) {
			ri_status saveStatus = [self.browser savePageForTab:self.wave2ATab
												   mainFilePath:self.wave2ASavePath
												   resourcesDir:nil
													   saveType:RI_SAVE_PAGE_HTML_ONLY];
			NSMutableDictionary *w2a = self.v2Validation[@"wave2a"];
			w2a[@"save_page_status"] = @(saveStatus);
			__weak RiarcSample *weakSelf = self;
			dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1200 * NSEC_PER_MSEC)),
						   dispatch_get_main_queue(), ^{
							   RiarcSample *s = weakSelf;
							   if (!s || s.wave2AStage != 6)
								   return;
							   NSString *html =
								   [NSString stringWithContentsOfFile:s.wave2ASavePath
															 encoding:NSUTF8StringEncoding
																error:nil];
							   s.wave2ASavePageFileOK = [html containsString:@"save-page-marker"];
							   [s startWave2AContextMenuProbe];
						   });
		} else if (self.wave2AStage == 7 && [url containsString:@"/wave2a-media"]) {
			self.wave2AStage = 8;
			__weak RiarcSample *weakSelf = self;
			dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(400 * NSEC_PER_MSEC)),
						   dispatch_get_main_queue(), ^{
							   RiarcSample *s = weakSelf;
							   if (!s || s.wave2AStage != 8)
								   return;
							   [s triggerRightClickInContentAtWebX:64 webY:64];
						   });
		}
	}
	if ([type isEqualToString:@"navigation_finished"] && self.wave2ASourceTab != 0 &&
		tab == self.wave2ASourceTab && self.wave2AStage == 13) {
		__weak RiarcSample *weakSelf = self;
		dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(300 * NSEC_PER_MSEC)),
					   dispatch_get_main_queue(), ^{
						   RiarcSample *s = weakSelf;
						   if (!s || s.wave2AStage != 13 || s.wave2ASourceTab == 0)
							   return;
						   [s triggerRightClickInContentAtWebX:60 webY:40];
					   });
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
- (NSArray<NSString *> *)unexpectedWindowClasses {
	NSMutableArray<NSString *> *unexpectedClasses = [NSMutableArray array];
	NSSet<NSWindow *> *knownWindows =
		[NSSet setWithArray:[@[self.window] arrayByAddingObjectsFromArray:self.popups.allValues]];
	for (NSWindow *win in [NSApp windows]) {
		if (![knownWindows containsObject:win]) {
			[unexpectedClasses addObject:NSStringFromClass(win.class)];
		}
	}
	return unexpectedClasses;
}
- (nullable NSDictionary<NSString *, id> *)extensionEntryWithID:(nullable NSString *)extID
														   name:(nullable NSString *)name
														profile:(ri_handle)profile
															tab:(ri_handle)tab {
	NSArray<NSDictionary<NSString *, id> *> *list = nil;
	if ([self.browser listExtensionsForProfile:profile tab:tab outList:&list] != RI_OK)
		return nil;
	for (NSDictionary<NSString *, id> *entry in list) {
		if (extID.length > 0 && [entry[@"extension_id"] isEqualToString:extID])
			return entry;
		if (name.length > 0 && [entry[@"name"] isEqualToString:name])
			return entry;
	}
	return nil;
}
- (void)unregisterRegisteredWindowIfNeeded {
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
}
- (void)finishWebUIProbe {
	if (self.webuiTab != 0) {
		ri_handle tab = self.webuiTab;
		self.webuiTab = 0;
		[self closeTab:tab];
	}
	uint64_t caps = [self.browser.information[@"capabilities"] unsignedLongLongValue];
	if ((caps & RI_CAP_EXTENSIONS) == 0 || self.mv3ExtensionPath.length == 0) {
		[self unregisterRegisteredWindowIfNeeded];
	}
	[self maybeFinishWave1AProbes];
}
- (void)maybeFinishWave1AProbes {
	if (self.wave1AStarted && !self.wave1ADone && self.webuiStage == 8 &&
		self.siteDataClearedDone && self.historyClearedDone && self.editableProbeDone) {
		self.wave1ADone = YES;
		uint64_t caps = [self.browser.information[@"capabilities"] unsignedLongLongValue];
		if ((caps & RI_CAP_EXTENSIONS) != 0 && self.mv3ExtensionPath.length > 0 &&
			!self.wave1BStarted) {
			[self startWave1BExtensionProbes];
		} else {
			[self unregisterRegisteredWindowIfNeeded];
			self.extendedV2Done = YES;
			[self writeReportIfReady];
		}
	}
}
- (void)startWave1BExtensionProbes {
	self.wave1BStarted = YES;
	NSMutableDictionary *extDict = [NSMutableDictionary dictionary];
	self.v2Validation[@"wave1b_extensions"] = extDict;
	ri_handle dummyPopup = 0;
	extDict[@"invalid_profile"] = @([self.browser listExtensionsForProfile:0 tab:0 outList:nil]);
	extDict[@"invalid_tab"] = @([self.browser invokeExtensionAction:@"abcd"
															 forTab:0
														   outPopup:&dummyPopup]);
	extDict[@"invalid_popup"] = @([self.browser closeExtensionPopup:0]);
	extDict[@"invalid_prompt_id"] =
		@([self.browser respondExtensionPrompt:999999 decision:RI_EXTENSION_PROMPT_ACCEPT]);
	extDict[@"invalid_prompt_decision"] =
		@([self.browser respondExtensionPrompt:999999 decision:(ri_extension_prompt_decision)99]);
	extDict[@"invalid_menu_dismiss"] = @([self.browser dismissExtensionActionMenu:999999]);

	ri_handle primaryProfile = self.profiles.firstObject.unsignedLongLongValue;
	if ([self.storagePhase isEqualToString:@"write"]) {
		self.wave1BStage = 1;
		extDict[@"install_status"] =
			@([self.browser installUnpackedExtensionAtPath:self.mv3ExtensionPath
												forProfile:primaryProfile]);
	} else {
		NSDictionary *entry = [self extensionEntryWithID:nil
													name:@"RiArc MV3 Smoke Extension"
												 profile:primaryProfile
													 tab:self.testTab];
		extDict[@"installed_after_restart"] = @(entry != nil);
		if (entry) {
			self.smokeExtensionID = entry[@"extension_id"] ?: @"";
			extDict[@"enabled_after_restart"] = entry[@"enabled"] ?: @NO;
			extDict[@"pinned_after_restart"] = entry[@"pinned"] ?: @NO;
			extDict[@"pinned_index_after_restart"] = entry[@"pinned_index"] ?: @(-1);
			self.wave1BStage = 20;
			extDict[@"uninstall_prompt_1_status"] =
				@([self.browser uninstallExtension:self.smokeExtensionID
										showPrompt:YES
										forProfile:primaryProfile]);
		} else {
			[self finishWave1BExtensionProbes];
		}
	}
}
- (void)handleWave1BExtensionsChanged {
	if (!self.wave1BStarted || self.wave1BDone || self.profiles.count == 0)
		return;
	ri_handle primaryProfile = self.profiles.firstObject.unsignedLongLongValue;
	ri_handle secondaryProfile =
		self.profiles.count > 1 ? self.profiles[1].unsignedLongLongValue : 0;
	NSMutableDictionary *extDict = self.v2Validation[@"wave1b_extensions"];
	ri_handle queryTab = self.extTab != 0 ? self.extTab : self.testTab;
	NSDictionary *entry = [self extensionEntryWithID:self.smokeExtensionID
												name:nil
											 profile:primaryProfile
												 tab:queryTab];
	NSString *badge = entry[@"badge_text"] ?: @"";

	if (self.wave1BStage == 2) {
		if (!entry || ![badge isEqualToString:@"42"] ||
			[entry[@"icon_png_size"] unsignedLongLongValue] == 0) {
			return;
		}
		extDict[@"initial_snapshot"] = entry;
		NSArray<NSDictionary<NSString *, id> *> *secList = nil;
		if (secondaryProfile != 0) {
			[self.browser listExtensionsForProfile:secondaryProfile tab:0 outList:&secList];
		}
		extDict[@"secondary_count"] = @(secList ? secList.count : 0);
		extDict[@"pin_status"] = @([self.browser setExtension:self.smokeExtensionID
													   pinned:YES
												   forProfile:primaryProfile]);
		extDict[@"move_pin_status"] = @([self.browser movePinnedExtension:self.smokeExtensionID
																  toIndex:0
															   forProfile:primaryProfile]);
		NSDictionary *pinnedEntry = [self extensionEntryWithID:self.smokeExtensionID
														  name:nil
													   profile:primaryProfile
														   tab:self.testTab];
		extDict[@"pinned_after_pin"] = pinnedEntry[@"pinned"] ?: @NO;
		extDict[@"pinned_index_after_pin"] = pinnedEntry[@"pinned_index"] ?: @(-1);

		self.wave1BStage = 3;
		self.extTab = [self.browser createTabInProfile:primaryProfile URL:self.testURL];
		[self.browser attachTab:self.testTab toView:nil];
		[self.browser attachTab:self.extTab toView:self.content];
		[self.browser setTab:self.extTab visible:YES];
		[self.browser focusTab:self.extTab];
		if (self.registeredWindow != 0) {
			[self.browser syncTabs:@[@(self.testTab), @(self.extTab)]
						 activeTab:self.extTab
						 forWindow:self.registeredWindow];
			[self.browser setWindow:self.registeredWindow active:YES];
		}
	} else if (self.wave1BStage == 5) {
		if ([badge hasPrefix:@"POP:"]) {
			extDict[@"badge_after_popup"] = badge;
			extDict[@"tabs_events_title"] = entry[@"action_title"] ?: @"";
			self.extPopupBadgeUpdated = YES;
			[self maybeCloseExtensionPopup];
		}
	} else if (self.wave1BStage == 7) {
		if ([badge isEqualToString:@"MENU:riarc-action-item"]) {
			extDict[@"badge_after_action_menu"] = badge;
			[self startWave1BPageContextMenuProbe];
		}
	} else if (self.wave1BStage == 9) {
		if ([badge isEqualToString:@"MENU:riarc-page-item"]) {
			extDict[@"badge_after_page_menu"] = badge;
			[self startWave1BCommandsProbe];
		}
	} else if (self.wave1BStage == 10) {
		if ([badge isEqualToString:@"CMD"]) {
			extDict[@"badge_after_command"] = badge;
			if (self.smokeGlobalCmdKeyCode != 0) {
				self.wave1BStage = 105;
				BOOL handled = NO;
				extDict[@"global_command_accel_status"] =
					@([self.browser dispatchExtensionAcceleratorKeyCode:self.smokeGlobalCmdKeyCode
															  modifiers:self.smokeGlobalCmdModifiers
															 forProfile:primaryProfile
																 window:self.registeredWindow
															 outHandled:&handled]);
				extDict[@"global_command_accel_handled"] = @(handled);
				[self handleWave1BExtensionsChanged];
			} else {
				[self startWave1BOmniboxProbe];
			}
		}
	} else if (self.wave1BStage == 105) {
		if ([badge isEqualToString:@"GCMD"]) {
			extDict[@"badge_after_global_command"] = badge;
			[self startWave1BOmniboxProbe];
		}
	} else if (self.wave1BStage == 11) {
		if ([badge isEqualToString:@"OMNI:testarg"]) {
			extDict[@"badge_after_omnibox"] = badge;
			[self startWave1BTabClosePopupProbe];
		}
	} else if (self.wave1BStage == 22) {
		if (!entry) {
			extDict[@"uninstalled_after_accept"] = @YES;
			NSArray<NSString *> *unexpected = [self unexpectedWindowClasses];
			extDict[@"unexpected_nswindow_count"] = @(unexpected.count);
			extDict[@"unexpected_nswindow_classes"] = unexpected;
			[self finishWave1BExtensionProbes];
		}
	}
}
- (void)startWave1BPopupProbe {
	NSMutableDictionary *extDict = self.v2Validation[@"wave1b_extensions"];
	self.wave1BStage = 5;
	self.extPopupResizedTarget = NO;
	self.extPopupBadgeUpdated = NO;
	self.extensionPopupContainer = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 440, 300)];
	[self.window.contentView addSubview:self.extensionPopupContainer];
	ri_handle popupHandle = 0;
	extDict[@"invoke_action_status"] = @([self.browser invokeExtensionAction:self.smokeExtensionID
																	  forTab:self.extTab
																	outPopup:&popupHandle]);
	self.extensionPopupHandle = popupHandle;
	extDict[@"popup_handle_nonzero"] = @(popupHandle != 0);
}
- (void)maybeCloseExtensionPopup {
	if (self.wave1BStage == 5 && self.extPopupResizedTarget && self.extPopupBadgeUpdated &&
		self.extensionPopupHandle != 0) {
		self.wave1BStage = 6;
		NSMutableDictionary *extDict = self.v2Validation[@"wave1b_extensions"];
		extDict[@"popup_detach_status"] =
			@([self.browser detachExtensionPopup:self.extensionPopupHandle]);
		extDict[@"popup_close_status"] =
			@([self.browser closeExtensionPopup:self.extensionPopupHandle]);
	}
}
- (void)startWave1BActionContextMenuProbe {
	self.wave1BStage = 7;
	NSMutableDictionary *extDict = self.v2Validation[@"wave1b_extensions"];
	NSDictionary<NSString *, id> *menu = nil;
	extDict[@"action_menu_query_status"] =
		@([self.browser queryExtensionActionMenu:self.smokeExtensionID
										  forTab:self.extTab
										 outMenu:&menu]);
	NSArray<NSDictionary *> *items = menu[@"items"] ?: @[];
	extDict[@"action_menu_item_count"] = @(items.count);
	int32_t customCmdID = FindMenuCommandID(items, @"RiArc Action Item");
	extDict[@"action_menu_found_custom_item"] = @(customCmdID != 0);
	uint64_t reqID = [menu[@"request_id"] unsignedLongLongValue];
	if (customCmdID != 0) {
		extDict[@"action_menu_execute_status"] =
			@([self.browser executeExtensionActionMenu:reqID commandID:customCmdID]);
	} else if (reqID != 0) {
		[self.browser dismissExtensionActionMenu:reqID];
	}
	NSDictionary<NSString *, id> *menu2 = nil;
	if ([self.browser queryExtensionActionMenu:self.smokeExtensionID
										forTab:self.extTab
									   outMenu:&menu2] == RI_OK &&
		menu2) {
		extDict[@"action_menu_dismiss_status"] = @(
			[self.browser dismissExtensionActionMenu:[menu2[@"request_id"] unsignedLongLongValue]]);
	}
	[self handleWave1BExtensionsChanged];
}
- (void)startWave1BPageContextMenuProbe {
	self.wave1BStage = 8;
	NSPoint winPoint =
		NSMakePoint(self.content.frame.origin.x + 100.0, self.content.frame.origin.y + 100.0);
	NSView *target = [self.content hitTest:winPoint];
	if (!target)
		target = self.content.subviews.firstObject;
	NSTimeInterval ts = NSProcessInfo.processInfo.systemUptime;
	NSEvent *down = [NSEvent mouseEventWithType:NSEventTypeRightMouseDown
									   location:winPoint
								  modifierFlags:0
									  timestamp:ts
								   windowNumber:self.window.windowNumber
										context:nil
									eventNumber:1
									 clickCount:1
									   pressure:1.0];
	NSEvent *up = [NSEvent mouseEventWithType:NSEventTypeRightMouseUp
									 location:winPoint
								modifierFlags:0
									timestamp:ts + 0.01
								 windowNumber:self.window.windowNumber
									  context:nil
								  eventNumber:2
								   clickCount:1
									 pressure:0.0];
	[target rightMouseDown:down];
	[target rightMouseUp:up];
}
- (void)startWave1BCommandsProbe {
	uint64_t caps = [self.browser.information[@"capabilities"] unsignedLongLongValue];
	if ((caps & RI_CAP_EXTENSION_COMMANDS) == 0) {
		[self startWave1BOmniboxProbe];
		return;
	}
	self.wave1BStage = 10;
	ri_handle primaryProfile = self.profiles.firstObject.unsignedLongLongValue;
	NSMutableDictionary *extDict = self.v2Validation[@"wave1b_extensions"];
	NSArray<NSDictionary<NSString *, id> *> *cmds = nil;
	extDict[@"commands_list_status"] =
		@([self.browser listExtensionCommandsForProfile:primaryProfile outList:&cmds]);
	for (NSDictionary *c in cmds) {
		if ([c[@"extension_id"] isEqualToString:self.smokeExtensionID] &&
			[c[@"command_name"] isEqualToString:@"smoke-cmd"]) {
			extDict[@"smoke_command"] = c;
		} else if ([c[@"extension_id"] isEqualToString:self.smokeExtensionID] &&
				   [c[@"command_name"] isEqualToString:@"smoke-global-cmd"]) {
			extDict[@"smoke_global_command"] = c;
			self.smokeGlobalCmdKeyCode = [c[@"key_code"] intValue];
			self.smokeGlobalCmdModifiers = [c[@"modifiers"] unsignedIntValue];
		}
	}
	extDict[@"command_dispatch_status"] =
		@([self.browser dispatchExtensionCommand:@"smoke-cmd"
									 extensionID:self.smokeExtensionID
									  forProfile:primaryProfile
										  window:self.registeredWindow]);
	[self handleWave1BExtensionsChanged];
}
- (void)startWave1BOmniboxProbe {
	uint64_t caps = [self.browser.information[@"capabilities"] unsignedLongLongValue];
	if ((caps & RI_CAP_EXTENSION_OMNIBOX) == 0) {
		[self startWave1BTabClosePopupProbe];
		return;
	}
	self.wave1BStage = 11;
	ri_handle primaryProfile = self.profiles.firstObject.unsignedLongLongValue;
	NSMutableDictionary *extDict = self.v2Validation[@"wave1b_extensions"];
	ri_handle session = 0;
	__weak RiarcSample *weak = self;
	ri_status openStatus = [self.browser
		openOmnibarInProfile:primaryProfile
					 handler:^(NSDictionary<NSString *, id> *snapshot) {
						 RiarcSample *sample = weak;
						 if (!sample || sample.wave1BStage != 11)
							 return;
						 if (![snapshot[@"done"] boolValue])
							 return;
						 uint64_t reqID = [snapshot[@"request_id"] unsignedLongLongValue];
						 if (reqID != 101)
							 return;
						 NSMutableDictionary *dict = sample.v2Validation[@"wave1b_extensions"];
						 if (dict[@"omnibox_accept_status"])
							 return;
						 NSArray<NSDictionary *> *cands = snapshot[@"candidates"] ?: @[];
						 uint64_t chosenID = 0;
						 for (NSDictionary *c in cands) {
							 NSString *desc = c[@"description"] ?: @"";
							 NSString *fill = c[@"fill_into_edit"] ?: @"";
							 if ([desc containsString:@"RiArc MV3 Smoke Extension"] ||
								 ([fill hasPrefix:@"rimv3 "] &&
								  ![c[@"url"] containsString:@"google.com"])) {
								 chosenID = [c[@"candidate_id"] unsignedLongLongValue];
								 break;
							 }
						 }
						 dict[@"omnibox_found_candidate"] = @(chosenID != 0);
						 if (chosenID != 0) {
							 ri_handle outTab = 0;
							 dict[@"omnibox_accept_status"] = @([sample.browser
								 acceptOmnibar:sample.extOmnibarSession
									generation:[snapshot[@"generation"] unsignedLongLongValue]
									 candidate:chosenID
									 targetTab:sample.extTab
										outTab:&outTab]);
						 }
						 ri_handle s = sample.extOmnibarSession;
						 sample.extOmnibarSession = 0;
						 dict[@"omnibox_close_status"] = @([sample.browser closeOmnibar:s]);
					 }
				  outSession:&session];
	extDict[@"omnibox_open_status"] = @(openStatus);
	if (openStatus == RI_OK) {
		self.extOmnibarSession = session;
		extDict[@"omnibox_query_status"] = @([self.browser queryOmnibar:session
																request:101
																   text:@"rimv3 testarg"
															  activeTab:self.extTab]);
	}
}
- (void)startWave1BTabClosePopupProbe {
	self.wave1BStage = 13;
	ri_handle primaryProfile = self.profiles.firstObject.unsignedLongLongValue;
	self.extPopupCloseTab = [self.browser createTabInProfile:primaryProfile URL:self.testURL];
}
- (void)startWave1BProfileClosePendingPromptProbe {
	self.wave1BStage = 16;
	ri_handle promptProfile = [self.browser openProfile:@"ext_prompt_close"];
	self.extPromptCloseProfile = promptProfile;
	NSMutableDictionary *extDict = self.v2Validation[@"wave1b_extensions"];
	if (extDict) {
		extDict[@"profile_close_prompt_open_status"] = @(promptProfile != 0 ? RI_OK : RI_FAILED);
	}
}
- (void)finishWave1BWriteEnableDisableAndCheck {
	self.wave1BStage = 12;
	ri_handle primaryProfile = self.profiles.firstObject.unsignedLongLongValue;
	NSMutableDictionary *extDict = self.v2Validation[@"wave1b_extensions"];
	extDict[@"disable_status"] = @([self.browser setExtension:self.smokeExtensionID
													  enabled:NO
												   forProfile:primaryProfile]);
	NSDictionary *disabledEntry = [self extensionEntryWithID:self.smokeExtensionID
														name:nil
													 profile:primaryProfile
														 tab:self.extTab];
	extDict[@"enabled_after_disable"] = disabledEntry[@"enabled"] ?: @YES;
	extDict[@"enable_status"] = @([self.browser setExtension:self.smokeExtensionID
													 enabled:YES
												  forProfile:primaryProfile]);
	NSDictionary *enabledEntry = [self extensionEntryWithID:self.smokeExtensionID
													   name:nil
													profile:primaryProfile
														tab:self.extTab];
	extDict[@"enabled_after_enable"] = enabledEntry[@"enabled"] ?: @NO;
	extDict[@"pinned_after_enable"] = enabledEntry[@"pinned"] ?: @NO;
	NSArray<NSString *> *unexpected = [self unexpectedWindowClasses];
	extDict[@"unexpected_nswindow_count"] = @(unexpected.count);
	extDict[@"unexpected_nswindow_classes"] = unexpected;
	[self finishWave1BExtensionProbes];
}
- (void)finishWave1BExtensionProbes {
	if (self.extensionPopupHandle != 0) {
		ri_handle popup = self.extensionPopupHandle;
		self.extensionPopupHandle = 0;
		[self.browser detachExtensionPopup:popup];
		[self.browser closeExtensionPopup:popup];
	}
	[self.extensionPopupContainer removeFromSuperview];
	self.extensionPopupContainer = nil;
	if (self.extOmnibarSession != 0) {
		ri_handle s = self.extOmnibarSession;
		self.extOmnibarSession = 0;
		[self.browser closeOmnibar:s];
	}
	if (self.extPopupCloseTab != 0) {
		ri_handle tab = self.extPopupCloseTab;
		self.extPopupCloseTab = 0;
		[self closeTab:tab];
	}
	if (self.extPromptCloseProfile != 0) {
		ri_handle prof = self.extPromptCloseProfile;
		self.extPromptCloseProfile = 0;
		[self.browser closeProfile:prof];
	}
	if (self.extTab != 0) {
		ri_handle tab = self.extTab;
		self.extTab = 0;
		[self closeTab:tab];
		[self.browser attachTab:self.testTab toView:self.content];
	}
	[self unregisterRegisteredWindowIfNeeded];
	self.wave1BDone = YES;
	if (!self.browserImportStarted) {
		[self startBrowserImportProbes];
	}
}
static NSData *BuildSmokePNGBytes(void) {
	NSBitmapImageRep *rep =
		[[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL
												pixelsWide:16
												pixelsHigh:16
											 bitsPerSample:8
										   samplesPerPixel:4
												  hasAlpha:YES
												  isPlanar:NO
											colorSpaceName:NSCalibratedRGBColorSpace
											   bytesPerRow:0
											  bitsPerPixel:0];
	for (NSInteger y = 0; y < 16; ++y) {
		for (NSInteger x = 0; x < 16; ++x) {
			[rep setColor:[NSColor colorWithCalibratedRed:0.2 green:0.5 blue:0.9 alpha:1.0]
					  atX:x
						y:y];
		}
	}
	return [rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
}
- (void)startBrowserImportProbes {
	self.browserImportStarted = YES;
	uint64_t caps = [self.browser.information[@"capabilities"] unsignedLongLongValue];
	if ((caps & (RI_CAP_UNLIMITED_HISTORY | RI_CAP_BROWSER_IMPORT)) == 0 ||
		self.profiles.count == 0) {
		self.browserImportDone = YES;
		self.extendedV2Done = YES;
		[self writeReportIfReady];
		return;
	}

	NSMutableDictionary *imp = [NSMutableDictionary dictionary];
	self.v2Validation[@"browser_import"] = imp;
	ri_handle primaryProfile = self.profiles.firstObject.unsignedLongLongValue;

	imp[@"invalid_handle_history"] = @([self.browser importHistory:NULL
															 count:0
														forProfile:0
														   request:9000
														completion:^(NSDictionary *){
														}]);

	if ([self.storagePhase isEqualToString:@"write"]) {
		[self startBrowserImportWriteProbesForProfile:primaryProfile];
	} else {
		[self startBrowserImportVerifyProbesForProfile:primaryProfile];
	}
}
- (void)startBrowserImportWriteProbesForProfile:(ri_handle)primaryProfile {
	NSMutableDictionary *imp = self.v2Validation[@"browser_import"];
	const int64_t nowUs = (int64_t)([[NSDate date] timeIntervalSince1970] * 1000000.0);
	const int64_t dayUs = 86400LL * 1000000LL;
	const int64_t visit200Us = nowUs - 200LL * dayUs;
	const int64_t visit400Us = nowUs - 400LL * dayUs;

	ri_import_history_entry histEntries[3] = {};
	histEntries[0].struct_size = sizeof(ri_import_history_entry);
	histEntries[0].url = "https://riarc-ancient.example/200days";
	histEntries[0].title = "RiArc Ancient 200 Days";
	histEntries[0].visit_time_us = visit200Us;
	histEntries[0].visit_count = 3;
	histEntries[0].typed_count = 2;
	histEntries[0].transition = RI_HISTORY_VISIT_DEFAULT;

	histEntries[1].struct_size = sizeof(ri_import_history_entry);
	histEntries[1].url = "https://riarc-ancient.example/400days";
	histEntries[1].title = "RiArc Ancient 400 Days";
	histEntries[1].visit_time_us = visit400Us;
	histEntries[1].visit_count = 1;
	histEntries[1].typed_count = 1;
	histEntries[1].transition = RI_HISTORY_VISIT_TYPED;

	histEntries[2].struct_size = sizeof(ri_import_history_entry);
	histEntries[2].url = "not a valid url";
	histEntries[2].title = "Invalid";
	histEntries[2].visit_time_us = 0;

	__weak RiarcSample *weak = self;
	imp[@"history_submit"] = @([self.browser
		importHistory:histEntries
				count:3
		   forProfile:primaryProfile
			  request:401
		   completion:^(NSDictionary<NSString *, id> *result) {
			   RiarcSample *sample = weak;
			   if (!sample)
				   return;
			   sample.v2Validation[@"browser_import"][@"history_first"] = result;
			   ri_import_history_entry dupEntries[2] = {};
			   dupEntries[0].struct_size = sizeof(ri_import_history_entry);
			   dupEntries[0].url = "https://riarc-ancient.example/200days";
			   dupEntries[0].title = "RiArc Ancient 200 Days";
			   dupEntries[0].visit_time_us = visit200Us;
			   dupEntries[0].visit_count = 3;
			   dupEntries[0].typed_count = 2;
			   dupEntries[1].struct_size = sizeof(ri_import_history_entry);
			   dupEntries[1].url = "https://riarc-ancient.example/400days";
			   dupEntries[1].title = "RiArc Ancient 400 Days";
			   dupEntries[1].visit_time_us = visit400Us;
			   dupEntries[1].visit_count = 1;
			   dupEntries[1].typed_count = 1;
			   sample.v2Validation[@"browser_import"][@"history_dedup_submit"] = @([sample.browser
				   importHistory:dupEntries
						   count:2
					  forProfile:primaryProfile
						 request:402
					  completion:^(NSDictionary<NSString *, id> *dupResult) {
						  RiarcSample *s2 = weak;
						  if (!s2)
							  return;
						  s2.v2Validation[@"browser_import"][@"history_dedup"] = dupResult;
						  [s2 queryImportedHistoryForProfile:primaryProfile
												  completion:^{
													  [s2 runFaviconImportWriteForProfile:
															  primaryProfile];
												  }];
					  }]);
		   }]);
}
- (void)queryImportedHistoryForProfile:(ri_handle)primaryProfile completion:(void (^)(void))done {
	NSMutableDictionary *imp = self.v2Validation[@"browser_import"];
	ri_handle session = 0;
	__weak RiarcSample *weak = self;
	ri_status openStatus = [self.browser
		openHistoryInProfile:primaryProfile
					 handler:^(NSDictionary<NSString *, id> *page) {
						 RiarcSample *sample = weak;
						 if (!sample)
							 return;
						 BOOL found200 = NO;
						 BOOL found400 = NO;
						 NSArray<NSDictionary *> *entries = page[@"entries"] ?: @[];
						 for (NSDictionary *entry in entries) {
							 NSString *url = entry[@"url"] ?: @"";
							 if ([url isEqualToString:@"https://riarc-ancient.example/200days"])
								 found200 = YES;
							 if ([url isEqualToString:@"https://riarc-ancient.example/400days"])
								 found400 = YES;
						 }
						 NSMutableDictionary *dict = sample.v2Validation[@"browser_import"];
						 dict[@"history_query_found_200d"] = @(found200);
						 dict[@"history_query_found_400d"] = @(found400);
						 dict[@"history_query_count"] = @(entries.count);
						 ri_handle s = sample.importHistorySession;
						 sample.importHistorySession = 0;
						 if (s != 0)
							 [sample.browser closeHistory:s];
						 done();
					 }
				  outSession:&session];
	imp[@"history_session_open"] = @(openStatus);
	if (openStatus == RI_OK) {
		self.importHistorySession = session;
		imp[@"history_query_submit"] = @([self.browser queryHistory:session
															request:403
															  query:@"riarc-ancient.example"
														  endTimeUs:0
														   maxCount:50]);
	} else {
		done();
	}
}
- (void)runFaviconImportWriteForProfile:(ri_handle)primaryProfile {
	NSMutableDictionary *imp = self.v2Validation[@"browser_import"];
	NSData *png = BuildSmokePNGBytes();
	const uint8_t badBytes[] = {0x01, 0x02, 0x03, 0x04};
	ri_import_favicon_entry favEntries[2] = {};
	favEntries[0].struct_size = sizeof(ri_import_favicon_entry);
	favEntries[0].page_url = "https://dormant-favorite.example/app";
	favEntries[0].icon_url = "https://dormant-favorite.example/favicon.png";
	favEntries[0].image_bytes = (const uint8_t *)png.bytes;
	favEntries[0].image_bytes_size = png.length;

	favEntries[1].struct_size = sizeof(ri_import_favicon_entry);
	favEntries[1].page_url = "https://corrupt-favorite.example/";
	favEntries[1].image_bytes = badBytes;
	favEntries[1].image_bytes_size = sizeof(badBytes);

	__weak RiarcSample *weak = self;
	imp[@"favicon_submit"] = @([self.browser
		importFavicons:favEntries
				 count:2
			forProfile:primaryProfile
			   request:404
			completion:^(NSDictionary<NSString *, id> *result) {
				RiarcSample *sample = weak;
				if (!sample)
					return;
				sample.v2Validation[@"browser_import"][@"favicon_import"] = result;
				[sample
					queryImportedFaviconForProfile:primaryProfile
										completion:^{
											[sample
												runPasswordImportWriteForProfile:primaryProfile];
										}];
			}]);
}
- (void)queryImportedFaviconForProfile:(ri_handle)primaryProfile completion:(void (^)(void))done {
	NSMutableDictionary *imp = self.v2Validation[@"browser_import"];
	ri_handle session = 0;
	__weak RiarcSample *weak = self;
	ri_status openStatus = [self.browser
		openFaviconInProfile:primaryProfile
					 handler:^(NSDictionary<NSString *, id> *result) {
						 RiarcSample *sample = weak;
						 if (!sample)
							 return;
						 sample.v2Validation[@"browser_import"][@"favicon_query"] = result;
						 ri_handle s = sample.importFaviconSession;
						 sample.importFaviconSession = 0;
						 if (s != 0)
							 [sample.browser closeFavicon:s];
						 done();
					 }
				  outSession:&session];
	imp[@"favicon_session_open"] = @(openStatus);
	if (openStatus == RI_OK) {
		self.importFaviconSession = session;
		imp[@"favicon_query_submit"] =
			@([self.browser queryFavicon:session
								 request:405
								 pageURL:@"https://dormant-favorite.example/app"]);
	} else {
		done();
	}
}
- (void)runPasswordImportWriteForProfile:(ri_handle)primaryProfile {
	NSMutableDictionary *imp = self.v2Validation[@"browser_import"];
	ri_import_password_entry pwEntries[3] = {};
	pwEntries[0].struct_size = sizeof(ri_import_password_entry);
	pwEntries[0].origin_url = "https://login.riarc-import.example/signin";
	pwEntries[0].signon_realm = "https://login.riarc-import.example/";
	pwEntries[0].username = "alice@example.com";
	pwEntries[0].password = "s3cr3t-pass-one";
	pwEntries[0].note = "migrated account";

	pwEntries[1].struct_size = sizeof(ri_import_password_entry);
	pwEntries[1].origin_url = "https://portal.riarc-import.example/auth";
	pwEntries[1].username = "bob@example.com";
	pwEntries[1].password = "s3cr3t-pass-two";

	pwEntries[2].struct_size = sizeof(ri_import_password_entry);
	pwEntries[2].origin_url = "https://invalid.riarc-import.example/";
	pwEntries[2].username = "empty";
	pwEntries[2].password = "";

	__weak RiarcSample *weak = self;
	imp[@"password_submit"] = @([self.browser
		importPasswords:pwEntries
				  count:3
			 forProfile:primaryProfile
				request:406
			 completion:^(NSDictionary<NSString *, id> *result) {
				 RiarcSample *sample = weak;
				 if (!sample)
					 return;
				 sample.v2Validation[@"browser_import"][@"password_import"] = result;
				 [sample runCookieImportWriteForProfile:primaryProfile];
			 }]);
}
- (void)runCookieImportWriteForProfile:(ri_handle)primaryProfile {
	NSMutableDictionary *imp = self.v2Validation[@"browser_import"];
	const int64_t nowUs = (int64_t)([[NSDate date] timeIntervalSince1970] * 1000000.0);
	const int64_t futureUs = nowUs + 7LL * 86400LL * 1000000LL;
	const int64_t pastUs = nowUs - 3600LL * 1000000LL;

	ri_import_cookie_entry cookieEntries[6] = {};
	// Host-only cookie (empty domain parameter) visible on loopback fixture.
	cookieEntries[0].struct_size = sizeof(ri_import_cookie_entry);
	cookieEntries[0].url = self.testURL.UTF8String;
	cookieEntries[0].name = "riarc_imported_cookie";
	cookieEntries[0].value = "from_import_ok";
	cookieEntries[0].domain = "";
	cookieEntries[0].path = "/";
	cookieEntries[0].creation_time_us = nowUs;
	cookieEntries[0].expiry_time_us = futureUs;
	cookieEntries[0].last_access_time_us = nowUs;
	cookieEntries[0].secure = 0;
	cookieEntries[0].http_only = 0;
	cookieEntries[0].same_site = RI_COOKIE_SAME_SITE_LAX;

	// Domain cookie (leading dot) scoped across subdomains.
	cookieEntries[1].struct_size = sizeof(ri_import_cookie_entry);
	cookieEntries[1].url = "https://sub.domain-import.example/path";
	cookieEntries[1].name = "riarc_domain_cookie";
	cookieEntries[1].value = "domain_ok";
	cookieEntries[1].domain = ".domain-import.example";
	cookieEntries[1].path = "/";
	cookieEntries[1].creation_time_us = nowUs;
	cookieEntries[1].expiry_time_us = futureUs;
	cookieEntries[1].last_access_time_us = nowUs;
	cookieEntries[1].secure = 1;
	cookieEntries[1].http_only = 1;
	cookieEntries[1].same_site = RI_COOKIE_SAME_SITE_STRICT;

	// __Host- prefixed secure host-only cookie (empty domain, path="/", secure=1).
	cookieEntries[2].struct_size = sizeof(ri_import_cookie_entry);
	cookieEntries[2].url = "https://host-prefix.example/";
	cookieEntries[2].name = "__Host-riarc_token";
	cookieEntries[2].value = "host_only_secret";
	cookieEntries[2].domain = "";
	cookieEntries[2].path = "/";
	cookieEntries[2].creation_time_us = nowUs;
	cookieEntries[2].expiry_time_us = futureUs;
	cookieEntries[2].last_access_time_us = nowUs;
	cookieEntries[2].secure = 1;
	cookieEntries[2].http_only = 1;
	cookieEntries[2].same_site = RI_COOKIE_SAME_SITE_LAX;

	// Invalid __Host- cookie carrying a leading-dot domain must be rejected.
	cookieEntries[3].struct_size = sizeof(ri_import_cookie_entry);
	cookieEntries[3].url = "https://host-prefix.example/";
	cookieEntries[3].name = "__Host-bad_domain";
	cookieEntries[3].value = "must_reject";
	cookieEntries[3].domain = ".host-prefix.example";
	cookieEntries[3].path = "/";
	cookieEntries[3].creation_time_us = nowUs;
	cookieEntries[3].expiry_time_us = futureUs;
	cookieEntries[3].last_access_time_us = nowUs;
	cookieEntries[3].secure = 1;

	cookieEntries[4].struct_size = sizeof(ri_import_cookie_entry);
	cookieEntries[4].url = "https://expired.example/";
	cookieEntries[4].name = "old_cookie";
	cookieEntries[4].value = "stale";
	cookieEntries[4].domain = "expired.example";
	cookieEntries[4].path = "/";
	cookieEntries[4].expiry_time_us = pastUs;

	cookieEntries[5].struct_size = sizeof(ri_import_cookie_entry);
	cookieEntries[5].url = "not-a-url";
	cookieEntries[5].name = "";
	cookieEntries[5].value = "bad";

	__weak RiarcSample *weak = self;
	imp[@"cookie_submit"] =
		@([self.browser importCookies:cookieEntries
								count:6
						   forProfile:primaryProfile
							  request:407
						   completion:^(NSDictionary<NSString *, id> *result) {
							   RiarcSample *sample = weak;
							   if (!sample)
								   return;
							   sample.v2Validation[@"browser_import"][@"cookie_import"] = result;
							   [sample.browser evaluateTab:sample.testTab
												   request:410
													script:@"({cookie:document.cookie})"];
						   }]);
}
- (void)continueBrowserImportWriteAfterCookies {
	ri_handle primaryProfile = self.profiles.firstObject.unsignedLongLongValue;
	NSMutableDictionary *imp = self.v2Validation[@"browser_import"];

	ri_import_search_engine_entry seEntries[3] = {};
	seEntries[0].struct_size = sizeof(ri_import_search_engine_entry);
	seEntries[0].short_name = "RiArc Search";
	seEntries[0].keyword = "riarcsearch";
	seEntries[0].search_url = "https://search.riarc.example/?q={searchTerms}";
	seEntries[0].suggest_url = "https://search.riarc.example/suggest?q={searchTerms}";

	seEntries[1].struct_size = sizeof(ri_import_search_engine_entry);
	seEntries[1].short_name = "RiArc Docs";
	seEntries[1].keyword = "riarcdocs";
	seEntries[1].search_url = "https://docs.riarc.example/search?q={searchTerms}";

	seEntries[2].struct_size = sizeof(ri_import_search_engine_entry);
	seEntries[2].short_name = "Bad Engine";
	seEntries[2].keyword = "";
	seEntries[2].search_url = "not-a-url";

	__weak RiarcSample *weak = self;
	imp[@"search_engine_submit"] = @([self.browser
		importSearchEngines:seEntries
					  count:3
				 forProfile:primaryProfile
					request:408
				 completion:^(NSDictionary<NSString *, id> *result) {
					 RiarcSample *sample = weak;
					 if (!sample)
						 return;
					 sample.v2Validation[@"browser_import"][@"search_engine_import"] = result;
					 ri_import_search_engine_entry dupSE = {};
					 dupSE.struct_size = sizeof(ri_import_search_engine_entry);
					 dupSE.short_name = "RiArc Search";
					 dupSE.keyword = "riarcsearch";
					 dupSE.search_url = "https://search.riarc.example/?q={searchTerms}";
					 sample.v2Validation[@"browser_import"][@"search_engine_dedup_submit"] =
						 @([sample.browser
							 importSearchEngines:&dupSE
										   count:1
									  forProfile:primaryProfile
										 request:409
									  completion:^(NSDictionary<NSString *, id> *dupResult) {
										  RiarcSample *s2 = weak;
										  if (!s2)
											  return;
										  s2.v2Validation[@"browser_import"]
														 [@"search_engine_dedup"] = dupResult;
										  [s2 runAutofillImportWriteForProfile:primaryProfile];
									  }]);
				 }]);
}
- (void)runAutofillImportWriteForProfile:(ri_handle)primaryProfile {
	NSMutableDictionary *imp = self.v2Validation[@"browser_import"];
	ri_import_autofill_address addrs[2] = {};
	addrs[0].struct_size = sizeof(ri_import_autofill_address);
	addrs[0].full_name = "Ada Lovelace";
	addrs[0].company_name = "Analytical Engines";
	addrs[0].street_address = "12 St James Square";
	addrs[0].city = "London";
	addrs[0].postal_code = "SW1Y 4LB";
	addrs[0].country_code = "GB";
	addrs[0].email_address = "ada@riarc.example";

	addrs[1].struct_size = sizeof(ri_import_autofill_address);

	ri_import_autofill_card cards[2] = {};
	cards[0].struct_size = sizeof(ri_import_autofill_card);
	cards[0].name_on_card = "Ada Lovelace";
	cards[0].card_number = "4111 1111 1111 1111";
	cards[0].expiration_month = 12;
	cards[0].expiration_year = 2032;
	cards[0].nickname = "Work Visa";

	cards[1].struct_size = sizeof(ri_import_autofill_card);
	cards[1].name_on_card = "Invalid";
	cards[1].card_number = "123";

	__weak RiarcSample *weak = self;
	imp[@"autofill_submit"] = @([self.browser
		importAutofillAddresses:addrs
				   addressCount:2
						  cards:cards
					  cardCount:2
					 forProfile:primaryProfile
						request:412
					 completion:^(NSDictionary<NSString *, id> *result) {
						 RiarcSample *sample = weak;
						 if (!sample)
							 return;
						 sample.v2Validation[@"browser_import"][@"autofill_import"] = result;
						 [sample runExtensionImportWriteForProfile:primaryProfile];
					 }]);
}
- (void)runExtensionImportWriteForProfile:(ri_handle)primaryProfile {
	NSMutableDictionary *imp = self.v2Validation[@"browser_import"];
	NSString *localUpdateURL = [self.testURL stringByAppendingString:@"?ext_update=1"];
	ri_import_extension_entry extEntries[6] = {};
	extEntries[0].struct_size = sizeof(ri_import_extension_entry);
	extEntries[0].extension_id = "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa";
	extEntries[0].pinned = 1;
	extEntries[0].pinned_index = 0;

	extEntries[1].struct_size = sizeof(ri_import_extension_entry);
	extEntries[1].extension_id = self.smokeExtensionID.length > 0
									 ? self.smokeExtensionID.UTF8String
									 : "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa";
	extEntries[1].pinned = 1;
	extEntries[1].pinned_index = 1;

	extEntries[2].struct_size = sizeof(ri_import_extension_entry);
	extEntries[2].extension_id = "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb";
	extEntries[2].update_url = localUpdateURL.UTF8String;

	extEntries[3].struct_size = sizeof(ri_import_extension_entry);
	extEntries[3].extension_id = "cccccccccccccccccccccccccccccccc";
	extEntries[3].update_url = "https://evil.example/update2/crx";

	extEntries[4].struct_size = sizeof(ri_import_extension_entry);
	extEntries[4].extension_id = "dddddddddddddddddddddddddddddddd";
	extEntries[4].update_url = "http://clients2.google.com/service/update2/crx";

	extEntries[5].struct_size = sizeof(ri_import_extension_entry);
	extEntries[5].extension_id = "invalid-extension-id";

	__weak RiarcSample *weak = self;
	imp[@"extension_submit"] = @([self.browser
		importExtensions:extEntries
				   count:6
			  forProfile:primaryProfile
				 request:413
			  completion:^(NSDictionary<NSString *, id> *result) {
				  RiarcSample *sample = weak;
				  if (!sample)
					  return;
				  sample.v2Validation[@"browser_import"][@"extension_import"] = result;
				  sample.importCancelProfile = [sample.browser openProfile:@"import_cancel_probe"];
				  sample.v2Validation[@"browser_import"][@"cancel_profile_open"] =
					  @(sample.importCancelProfile != 0 ? RI_OK : RI_FAILED);
				  if (sample.importCancelProfile == 0) {
					  [sample finishBrowserImportProbes];
				  }
			  }]);
}
- (void)runImportCancelCloseProbe {
	ri_handle cancelProfile = self.importCancelProfile;
	self.importCancelProfile = 0;
	if (cancelProfile == 0) {
		[self finishBrowserImportProbes];
		return;
	}
	const int64_t nowUs = (int64_t)([[NSDate date] timeIntervalSince1970] * 1000000.0);
	ri_import_history_entry entry = {};
	entry.struct_size = sizeof(entry);
	entry.url = "https://cancel-probe.example/visit";
	entry.title = "Cancel Probe";
	entry.visit_time_us = nowUs;
	entry.visit_count = 1;
	self.importCancelCallbackFired = NO;
	self.importCancelCallbackCount = 0;
	self.importCancelCallbackResult = nil;
	__weak RiarcSample *weak = self;
	ri_status submitStatus = [self.browser importHistory:&entry
												   count:1
											  forProfile:cancelProfile
												 request:414
											  completion:^(NSDictionary<NSString *, id> *result) {
												  RiarcSample *sample = weak;
												  if (!sample)
													  return;
												  sample.importCancelCallbackFired = YES;
												  sample.importCancelCallbackCount += 1;
												  sample.importCancelCallbackResult = result;
											  }];
	ri_status closeStatus = [self.browser closeProfile:cancelProfile];
	[self.events addObject:@{
		@"type": @"profile_closed",
		@"profile": @(cancelProfile),
		@"code": @(closeStatus)
	}];
	ri_status deleteStatus = [self.browser deleteProfileData:@"import_cancel_probe"];
	NSMutableDictionary *imp = self.v2Validation[@"browser_import"];
	imp[@"cancel_probe_submit"] = @(submitStatus);
	imp[@"cancel_probe_close"] = @(closeStatus);
	imp[@"cancel_probe_delete"] = @(deleteStatus);
	imp[@"cancel_probe_callback_fired"] = @(self.importCancelCallbackFired);
	imp[@"cancel_probe_callback_count"] = @(self.importCancelCallbackCount);
	if (self.importCancelCallbackResult)
		imp[@"cancel_probe_callback_result"] = self.importCancelCallbackResult;
	[self finishBrowserImportProbes];
}
- (void)startBrowserImportVerifyProbesForProfile:(ri_handle)primaryProfile {
	__weak RiarcSample *weak = self;
	[self queryImportedHistoryForProfile:primaryProfile
							  completion:^{
								  RiarcSample *sample = weak;
								  if (!sample)
									  return;
								  [sample
									  queryImportedFaviconForProfile:primaryProfile
														  completion:^{
															  RiarcSample *s2 = weak;
															  if (!s2)
																  return;
															  [s2.browser
																  evaluateTab:s2.testTab
																	  request:411
																	   script:@"({cookie:document."
																			  @"cookie})"];
														  }];
							  }];
}
- (void)continueBrowserImportVerifyAfterCookies {
	ri_handle primaryProfile = self.profiles.firstObject.unsignedLongLongValue;
	__weak RiarcSample *weak = self;

	ri_import_password_entry pwDup = {};
	pwDup.struct_size = sizeof(ri_import_password_entry);
	pwDup.origin_url = "https://login.riarc-import.example/signin";
	pwDup.signon_realm = "https://login.riarc-import.example/";
	pwDup.username = "alice@example.com";
	pwDup.password = "s3cr3t-pass-one";

	self.v2Validation[@"browser_import"][@"password_verify_submit"] = @([self.browser
		importPasswords:&pwDup
				  count:1
			 forProfile:primaryProfile
				request:420
			 completion:^(NSDictionary<NSString *, id> *pwResult) {
				 RiarcSample *sample = weak;
				 if (!sample)
					 return;
				 sample.v2Validation[@"browser_import"][@"password_verify_dedup"] = pwResult;
				 ri_import_search_engine_entry seDup = {};
				 seDup.struct_size = sizeof(ri_import_search_engine_entry);
				 seDup.short_name = "RiArc Search";
				 seDup.keyword = "riarcsearch";
				 seDup.search_url = "https://search.riarc.example/?q={searchTerms}";
				 sample.v2Validation[@"browser_import"]
									[@"search_engine_verify_submit"] = @([sample.browser
					 importSearchEngines:&seDup
								   count:1
							  forProfile:primaryProfile
								 request:421
							  completion:^(NSDictionary<NSString *, id> *seResult) {
								  RiarcSample *s2 = weak;
								  if (!s2)
									  return;
								  s2.v2Validation[@"browser_import"]
												 [@"search_engine_verify_dedup"] = seResult;
								  ri_import_autofill_address addrDup = {};
								  addrDup.struct_size = sizeof(ri_import_autofill_address);
								  addrDup.full_name = "Ada Lovelace";
								  addrDup.company_name = "Analytical Engines";
								  addrDup.street_address = "12 St James Square";
								  addrDup.city = "London";
								  addrDup.postal_code = "SW1Y 4LB";
								  addrDup.country_code = "GB";
								  addrDup.email_address = "ada@riarc.example";

								  ri_import_autofill_card cardDup = {};
								  cardDup.struct_size = sizeof(ri_import_autofill_card);
								  cardDup.name_on_card = "Ada Lovelace";
								  cardDup.card_number = "4111 1111 1111 1111";
								  cardDup.expiration_month = 12;
								  cardDup.expiration_year = 2032;
								  cardDup.nickname = "Work Visa";

								  s2.v2Validation[@"browser_import"]
												 [@"autofill_verify_submit"] = @([s2.browser
									  importAutofillAddresses:&addrDup
												 addressCount:1
														cards:&cardDup
													cardCount:1
												   forProfile:primaryProfile
													  request:422
												   completion:^(
													   NSDictionary<NSString *, id> *afResult) {
													   RiarcSample *s3 = weak;
													   if (!s3)
														   return;
													   s3.v2Validation[@"browser_import"]
																	  [@"autofill_verify_dedup"] =
														   afResult;
													   [s3 finishBrowserImportProbes];
												   }]);
							  }]);
			 }]);
}
- (void)finishBrowserImportProbes {
	NSMutableDictionary *imp = self.v2Validation[@"browser_import"];
	if (imp) {
		NSArray<NSString *> *unexpected = [self unexpectedWindowClasses];
		imp[@"unexpected_nswindow_count"] = @(unexpected.count);
		imp[@"unexpected_nswindow_classes"] = unexpected;
	}
	self.browserImportDone = YES;
	if (!self.stabilityStarted) {
		[self startStabilityProbes];
		return;
	}
	[self writeReportIfReady];
}
- (void)startStabilityProbes {
	self.stabilityStarted = YES;
	if (![self.storagePhase isEqualToString:@"write"] || self.profiles.count == 0) {
		self.stabilityDone = YES;
		if (!self.wave2BDone && [self.storagePhase isEqualToString:@"verify"]) {
			[self startWave2BProbes];
			return;
		}
		self.extendedV2Done = YES;
		[self writeReportIfReady];
		return;
	}
	NSMutableDictionary *stab = [NSMutableDictionary dictionary];
	self.v2Validation[@"stability"] = stab;
	NSMenuItem *aboutItem =
		[[NSMenuItem alloc] initWithTitle:@"About RiArc"
								   action:@selector(orderFrontStandardAboutPanel:)
							keyEquivalent:@""];
	id delegate = NSApp.delegate;
	BOOL validatesAbout =
		[delegate respondsToSelector:@selector(validateUserInterfaceItem:)] &&
		[(id<NSUserInterfaceValidations>)delegate validateUserInterfaceItem:aboutItem];
	stab[@"about_menu_validated"] = @(validatesAbout);
	self.stabilityStage = 1;
	self.stabilityProfile = [self.browser openProfile:@"stability"];
	stab[@"profile_open_status"] = @(self.stabilityProfile != 0 ? RI_OK : RI_FAILED);
	if (self.stabilityProfile == 0) {
		self.stabilityDone = YES;
		self.extendedV2Done = YES;
		[self writeReportIfReady];
	}
}
- (void)startStabilityCrashProbe {
	NSMutableDictionary *stab = self.v2Validation[@"stability"];
	self.crashTab = [self.browser createTabInProfile:self.stabilityProfile URL:self.testURL];
	stab[@"crash_tab_created"] = @(self.crashTab != 0);
	if (self.crashTab == 0) {
		[self finishStabilityProbesWithPermissionResult:@{}];
		return;
	}
	self.stabilityStage = 2;
}
- (void)handleStabilityCrashTerminated:(NSDictionary *)event {
	NSMutableDictionary *stab = self.v2Validation[@"stability"];
	self.crashTerminatedSeen = YES;
	self.crashExitReason = [event[@"code"] intValue];
	stab[@"crash_terminated"] = @YES;
	stab[@"crash_exit_reason"] = @(self.crashExitReason);
	stab[@"eval_while_dead_status"] = @([self.browser evaluateTab:self.crashTab
														  request:501
														   script:@"1+1"]);
	self.stabilityStage = 5;
	stab[@"crash_reload_status"] = @([self.browser reload:self.crashTab]);
}
- (void)startStabilityUnsupportedPermAndChurn {
	self.unsupportedPermRequestedSeen = NO;
	self.stabilityMidiSettled = NO;
	self.stabilityChurnDone = NO;
	self.stabilityEval504Done = NO;
	self.stabilityExpectedPopups = 0;
	self.stabilityPermResult = nil;
	self.churnPopupOpenedCount = 0;
	self.churnPopupClosedCount = 0;
	[self.churnPopupHandles removeAllObjects];
	self.stabilityStage = 7;
	[self.browser attachTab:self.activeTab toView:nil];
	[self.browser attachTab:self.crashTab toView:self.content];
	[self.browser setTab:self.crashTab visible:YES];
	self.activeTab = self.crashTab;
	[self.browser
		evaluateTab:self.crashTab
			request:503
			 script:@"(() => {"
					@" window.__riarcMidiState = 'pending';"
					@" window.__riarcMidiError = '';"
					@" const finish = (state, errName) => {"
					@"   window.__riarcMidiState = state;"
					@"   window.__riarcMidiError = errName || '';"
					@"   document.title = 'midi-settled:' + state + ':' + (errName || '');"
					@" };"
					@" if (!navigator.requestMIDIAccess) {"
					@"   finish('unavailable', '');"
					@"   return 'unavailable';"
					@" }"
					@" navigator.requestMIDIAccess({ sysex: true })"
					@"   .then(() => finish('resolved', ''))"
					@"   .catch((err) => finish('rejected', (err && err.name) ? String(err.name) : "
					@"String(err)));"
					@" return 'started';"
					@"})()"];
}
- (void)runStabilityChurnAndFinish {
	if (self.stabilityChurnDone)
		return;
	self.stabilityChurnDone = YES;
	[self.browser attachTab:self.crashTab toView:nil];
	[self.browser attachTab:self.testTab toView:self.content];
	self.activeTab = self.testTab;
	NSMutableDictionary *stab = self.v2Validation[@"stability"];
	NSString *nextURL = [NSURL URLWithString:@"/next"
							   relativeToURL:[NSURL URLWithString:self.testURL]]
							.absoluteURL.absoluteString;
	NSInteger tabCycles = 10;
	NSInteger tabClosedOK = 0;
	NSInteger tabStaleOK = 0;
	for (NSInteger i = 0; i < tabCycles; ++i) {
		ri_handle t = [self.browser createTabInProfile:self.stabilityProfile URL:self.testURL];
		if (t == 0)
			continue;
		[self.browser navigateTab:t URL:nextURL];
		[self.browser attachTab:self.activeTab toView:nil];
		[self.browser attachTab:t toView:self.content];
		[self.browser setTab:t visible:YES];
		[self.browser attachTab:t toView:nil];
		[self.browser attachTab:self.testTab toView:self.content];
		self.activeTab = self.testTab;
		ri_status cs = [self.browser closeTab:t];
		[self.closedTabs addObject:@(t)];
		[self.events addObject:@{@"type": @"tab_closed", @"tab": @(t), @"code": @(cs)}];
		ri_status stale = [self.browser reload:t];
		[self.events
			addObject:@{@"type": @"closed_handle_rejected", @"tab": @(t), @"code": @(stale)}];
		if (cs == RI_OK)
			tabClosedOK += 1;
		if (stale == RI_INVALID_HANDLE)
			tabStaleOK += 1;
	}
	stab[@"churn_tab_cycles"] = @(tabCycles);
	stab[@"churn_tab_closed_ok"] = @(tabClosedOK);
	stab[@"churn_tab_stale_ok"] = @(tabStaleOK);

	const ri_devtools_dock_side sides[4] = {RI_DEVTOOLS_DOCK_RIGHT, RI_DEVTOOLS_DOCK_BOTTOM,
											RI_DEVTOOLS_DOCK_LEFT, RI_DEVTOOLS_DOCK_UNDOCKED};
	NSInteger dtCycles = 6;
	NSInteger dtOpenOK = 0;
	NSInteger dtDockOK = 0;
	NSInteger dtCloseOK = 0;
	for (NSInteger i = 0; i < dtCycles; ++i) {
		if ([self.browser devtoolsAction:RI_DEVTOOLS_ACTION_SHOW forTab:self.crashTab] == RI_OK)
			dtOpenOK += 1;
		if ([self.browser setDevToolsDockSide:sides[i % 4] forTab:self.crashTab] == RI_OK)
			dtDockOK += 1;
		if ([self.browser setDevToolsDockSide:sides[(i + 1) % 4] forTab:self.crashTab] == RI_OK)
			dtDockOK += 1;
		if ([self.browser closeDevToolsForTab:self.crashTab] == RI_OK)
			dtCloseOK += 1;
	}
	NSDictionary *dtState = nil;
	ri_status dtStateStatus = [self.browser devtoolsStateForTab:self.crashTab outState:&dtState];
	stab[@"churn_devtools_cycles"] = @(dtCycles);
	stab[@"churn_devtools_open_ok"] = @(dtOpenOK);
	stab[@"churn_devtools_dock_ok"] = @(dtDockOK);
	stab[@"churn_devtools_close_ok"] = @(dtCloseOK);
	stab[@"churn_devtools_final_state_status"] = @(dtStateStatus);
	stab[@"churn_devtools_final_open"] = dtState[@"is_open"] ?: @NO;

	uint64_t caps = [self.browser.information[@"capabilities"] unsignedLongLongValue];
	BOOL runExtChurn = (caps & RI_CAP_EXTENSIONS) != 0 && self.smokeExtensionID.length > 0;
	stab[@"churn_popup_tested"] = @(runExtChurn);
	if (runExtChurn) {
		NSView *container = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 420, 320)];
		[self.window.contentView addSubview:container];
		NSInteger popupCycles = 6;
		NSInteger popupInvokeOK = 0;
		NSInteger popupAttachOK = 0;
		NSInteger popupDetachOK = 0;
		NSInteger popupCloseOK = 0;
		NSInteger popupStaleOK = 0;
		for (NSInteger i = 0; i < popupCycles; ++i) {
			ri_handle popup = 0;
			if ([self.browser invokeExtensionAction:self.smokeExtensionID
											 forTab:self.testTab
										   outPopup:&popup] == RI_OK &&
				popup != 0) {
				popupInvokeOK += 1;
				if ([self.browser attachExtensionPopup:popup toView:container] == RI_OK)
					popupAttachOK += 1;
				if ([self.browser detachExtensionPopup:popup] == RI_OK)
					popupDetachOK += 1;
				if ([self.browser closeExtensionPopup:popup] == RI_OK)
					popupCloseOK += 1;
				if ([self.browser closeExtensionPopup:popup] == RI_INVALID_HANDLE)
					popupStaleOK += 1;
			}
		}
		[container removeFromSuperview];
		stab[@"churn_popup_cycles"] = @(popupCycles);
		stab[@"churn_popup_invoke_ok"] = @(popupInvokeOK);
		stab[@"churn_popup_attach_ok"] = @(popupAttachOK);
		stab[@"churn_popup_detach_ok"] = @(popupDetachOK);
		stab[@"churn_popup_close_ok"] = @(popupCloseOK);
		stab[@"churn_popup_stale_ok"] = @(popupStaleOK);
		self.stabilityExpectedPopups = popupInvokeOK;
	}

	[self.browser evaluateTab:self.crashTab
					  request:504
					   script:@"({ready: document.readyState, "
							  @"midi_state: window.__riarcMidiState || 'missing', "
							  @"midi_error: window.__riarcMidiError || ''})"];
}
- (void)maybeFinishStabilityProbes {
	if (self.stabilityStage != 7 || !self.stabilityEval504Done)
		return;
	if (self.churnPopupClosedCount < self.stabilityExpectedPopups)
		return;
	NSMutableDictionary *stab = self.v2Validation[@"stability"];
	if ([stab[@"churn_popup_tested"] boolValue]) {
		stab[@"churn_popup_opened_events"] = @(self.churnPopupOpenedCount);
		stab[@"churn_popup_closed_events"] = @(self.churnPopupClosedCount);
	}
	[self finishStabilityProbesWithPermissionResult:self.stabilityPermResult ?: @{}];
}
- (void)finishStabilityProbesWithPermissionResult:(NSDictionary *)permResult {
	NSMutableDictionary *stab = self.v2Validation[@"stability"];
	stab[@"unsupported_permission_result"] = permResult ?: @{};
	stab[@"unsupported_permission_prompt_emitted"] = @(self.unsupportedPermRequestedSeen);
	if (self.wave2ASourceTab != 0) {
		ri_handle tab = self.wave2ASourceTab;
		self.wave2ASourceTab = 0;
		[self closeTab:tab];
	}
	if (self.wave2ATab != 0) {
		ri_handle tab = self.wave2ATab;
		self.wave2ATab = 0;
		[self closeTab:tab];
	}
	if (self.crashTab != 0) {
		ri_handle tab = self.crashTab;
		self.crashTab = 0;
		[self closeTab:tab];
		stab[@"crash_tab_closed"] = @YES;
		stab[@"crash_tab_stale_reload"] = @([self.browser reload:tab]);
	}
	if (self.stabilityProfile != 0) {
		ri_handle prof = self.stabilityProfile;
		self.stabilityProfile = 0;
		ri_status closeStatus = [self.browser closeProfile:prof];
		[self.events
			addObject:@{@"type": @"profile_closed", @"profile": @(prof), @"code": @(closeStatus)}];
		ri_status staleClose = [self.browser closeProfile:prof];
		ri_status deleteStatus = [self.browser deleteProfileData:@"stability"];
		stab[@"profile_close_status"] = @(closeStatus);
		stab[@"profile_stale_close_status"] = @(staleClose);
		stab[@"profile_delete_status"] = @(deleteStatus);
	}
	[self.browser attachTab:self.testTab toView:self.content];
	self.activeTab = self.testTab;
	NSArray<NSString *> *unexpected = [self unexpectedWindowClasses];
	stab[@"unexpected_nswindow_count"] = @(unexpected.count);
	stab[@"unexpected_nswindow_classes"] = unexpected;
	self.stabilityStage = 8;
	self.stabilityDone = YES;
	if (!self.wave2ADone) {
		[self startWave2AProbes];
		return;
	}
	self.extendedV2Done = YES;
	[self writeReportIfReady];
}
- (void)triggerLeftClickInContentAtWebX:(CGFloat)webX webY:(CGFloat)webY {
	NSRect cf = self.content.frame;
	NSPoint winPoint = NSMakePoint(cf.origin.x + webX, cf.origin.y + cf.size.height - webY);
	NSView *target = [self.content hitTest:winPoint];
	if (!target)
		target = self.content.subviews.firstObject;
	NSTimeInterval ts = NSProcessInfo.processInfo.systemUptime;
	NSEvent *down = [NSEvent mouseEventWithType:NSEventTypeLeftMouseDown
									   location:winPoint
								  modifierFlags:0
									  timestamp:ts
								   windowNumber:self.window.windowNumber
										context:nil
									eventNumber:20
									 clickCount:1
									   pressure:1.0];
	NSEvent *up = [NSEvent mouseEventWithType:NSEventTypeLeftMouseUp
									 location:winPoint
								modifierFlags:0
									timestamp:ts + 0.01
								 windowNumber:self.window.windowNumber
									  context:nil
								  eventNumber:21
								   clickCount:1
									 pressure:0.0];
	[target mouseDown:down];
	[target mouseUp:up];
}
- (void)triggerRightClickInContentAtWebX:(CGFloat)webX webY:(CGFloat)webY {
	NSRect cf = self.content.frame;
	NSPoint winPoint = NSMakePoint(cf.origin.x + webX, cf.origin.y + cf.size.height - webY);
	NSView *target = [self.content hitTest:winPoint];
	if (!target)
		target = self.content.subviews.firstObject;
	NSTimeInterval ts = NSProcessInfo.processInfo.systemUptime;
	NSEvent *down = [NSEvent mouseEventWithType:NSEventTypeRightMouseDown
									   location:winPoint
								  modifierFlags:0
									  timestamp:ts
								   windowNumber:self.window.windowNumber
										context:nil
									eventNumber:10
									 clickCount:1
									   pressure:1.0];
	NSEvent *up = [NSEvent mouseEventWithType:NSEventTypeRightMouseUp
									 location:winPoint
								modifierFlags:0
									timestamp:ts + 0.01
								 windowNumber:self.window.windowNumber
									  context:nil
								  eventNumber:11
								   clickCount:1
									 pressure:0.0];
	[target rightMouseDown:down];
	[target rightMouseUp:up];
}
- (void)startWave2AProbes {
	uint64_t caps = [self.browser.information[@"capabilities"] unsignedLongLongValue];
	const uint64_t needed = RI_CAP_HTTP_AUTH | RI_CAP_JS_DIALOGS | RI_CAP_PICTURE_IN_PICTURE |
							RI_CAP_SAVE_PAGE | RI_CAP_DOWNLOAD_PREFS;
	if ((caps & needed) != needed || self.profiles.count == 0) {
		self.wave2ADone = YES;
		self.extendedV2Done = YES;
		[self writeReportIfReady];
		return;
	}
	ri_handle primary = self.profiles.firstObject.unsignedLongLongValue;
	NSMutableDictionary *w2a = [NSMutableDictionary dictionary];
	self.v2Validation[@"wave2a"] = w2a;

	// 1. Profile download prefs round-trip (default -> custom -> nil unchanged -> "" reset)
	NSString *defaultDlDir = nil;
	w2a[@"download_prefs_default_status"] = @([self.browser getDownloadPrefsForProfile:primary
																				outDir:&defaultDlDir
																			 outPrompt:nil]);
	w2a[@"download_prefs_default_dir"] = defaultDlDir ?: @"";
	NSString *argDlDir = Argument(@"--riarc-test-download-dir");
	NSString *dlDir =
		argDlDir.length > 0
			? argDlDir
			: [NSTemporaryDirectory()
				  stringByAppendingPathComponent:[NSString stringWithFormat:@"riarc-wave2a-dl-%d",
																			getpid()]];
	[[NSFileManager defaultManager] createDirectoryAtPath:dlDir
							  withIntermediateDirectories:YES
											   attributes:nil
													error:nil];
	self.wave2ADownloadDir = dlDir;
	w2a[@"download_prefs_set_prompt1_status"] = @([self.browser setDownloadPrefsForProfile:primary
																			   downloadDir:dlDir
																		 promptForDownload:1]);
	NSString *readDir1 = nil;
	BOOL readPrompt1 = NO;
	w2a[@"download_prefs_get1_status"] = @([self.browser getDownloadPrefsForProfile:primary
																			 outDir:&readDir1
																		  outPrompt:&readPrompt1]);
	w2a[@"download_prefs_read_dir"] = readDir1 ?: @"";
	w2a[@"download_prefs_expected_dir"] = dlDir;
	w2a[@"download_prefs_prompt1"] = @(readPrompt1);
	w2a[@"download_prefs_set_prompt0_status"] = @([self.browser setDownloadPrefsForProfile:primary
																			   downloadDir:nil
																		 promptForDownload:0]);
	NSString *readDirUnchanged = nil;
	BOOL readPrompt0 = YES;
	[self.browser getDownloadPrefsForProfile:primary
									  outDir:&readDirUnchanged
								   outPrompt:&readPrompt0];
	w2a[@"download_prefs_dir_after_nil"] = readDirUnchanged ?: @"";
	w2a[@"download_prefs_prompt0"] = @(readPrompt0);
	w2a[@"download_prefs_reset_status"] = @([self.browser setDownloadPrefsForProfile:primary
																		 downloadDir:@""
																   promptForDownload:-1]);
	NSString *readDirReset = nil;
	BOOL readPromptReset = YES;
	w2a[@"download_prefs_get_reset_status"] =
		@([self.browser getDownloadPrefsForProfile:primary
											outDir:&readDirReset
										 outPrompt:&readPromptReset]);
	w2a[@"download_prefs_dir_after_reset"] = readDirReset ?: @"";
	w2a[@"download_prefs_prompt_after_reset"] = @(readPromptReset);

	// Restore the isolated temporary download directory after verifying reset-to-default so
	// subsequent probes (e.g. Save Link As) never write to the user's ~/Downloads directory.
	w2a[@"download_prefs_reisolate_status"] = @([self.browser setDownloadPrefsForProfile:primary
																			 downloadDir:dlDir
																	   promptForDownload:0]);
	NSString *readDirReisolated = nil;
	[self.browser getDownloadPrefsForProfile:primary outDir:&readDirReisolated outPrompt:nil];
	w2a[@"download_prefs_reisolate_dir"] = readDirReisolated ?: @"";

	// 2. Expanded permission ContentSettings round-trip (clipboard + auto-downloads)
	ri_site_permission_setting clipSetting = RI_SITE_PERMISSION_ASK;
	w2a[@"clipboard_perm_set_status"] =
		@([self.browser setSitePermissionForProfile:primary
											 origin:@"http://127.0.0.1"
											   type:RI_PERMISSION_CLIPBOARD_READ_WRITE
											setting:RI_SITE_PERMISSION_ALLOW]);
	w2a[@"clipboard_perm_get_status"] =
		@([self.browser sitePermissionForProfile:primary
										  origin:@"http://127.0.0.1"
											type:RI_PERMISSION_CLIPBOARD_READ_WRITE
									  outSetting:&clipSetting]);
	w2a[@"clipboard_perm_setting"] = @(clipSetting);
	[self.browser setSitePermissionForProfile:primary
									   origin:@"http://127.0.0.1"
										 type:RI_PERMISSION_CLIPBOARD_READ_WRITE
									  setting:RI_SITE_PERMISSION_ASK];

	ri_site_permission_setting autoDlSetting = RI_SITE_PERMISSION_ASK;
	w2a[@"auto_dl_perm_set_status"] =
		@([self.browser setSitePermissionForProfile:primary
											 origin:@"http://127.0.0.1"
											   type:RI_PERMISSION_AUTOMATIC_DOWNLOADS
											setting:RI_SITE_PERMISSION_BLOCK]);
	w2a[@"auto_dl_perm_get_status"] =
		@([self.browser sitePermissionForProfile:primary
										  origin:@"http://127.0.0.1"
											type:RI_PERMISSION_AUTOMATIC_DOWNLOADS
									  outSetting:&autoDlSetting]);
	w2a[@"auto_dl_perm_setting"] = @(autoDlSetting);
	[self.browser setSitePermissionForProfile:primary
									   origin:@"http://127.0.0.1"
										 type:RI_PERMISSION_AUTOMATIC_DOWNLOADS
									  setting:RI_SITE_PERMISSION_ASK];

	// 3. Create dedicated Wave 2A tab and start HTTP 401 auth probe
	NSURL *authURL = [NSURL URLWithString:@"/auth"
							relativeToURL:[NSURL URLWithString:self.testURL]];
	self.wave2AStage = 1;
	self.wave2ATab = [self.browser createTabInProfile:primary
												  URL:authURL.absoluteURL.absoluteString];
	[self.browser attachTab:self.testTab toView:nil];
	[self.browser attachTab:self.wave2ATab toView:self.content];
	[self.browser setTab:self.wave2ATab visible:YES];
	self.activeTab = self.wave2ATab;

	// 4. PiP state query & exit smoke check
	BOOL isPip = YES;
	w2a[@"pip_query_status"] = @([self.browser isPictureInPictureForTab:self.wave2ATab
															   outIsPip:&isPip]);
	w2a[@"pip_initial_state"] = @(isPip);
	w2a[@"pip_exit_status"] = @([self.browser exitPictureInPictureForTab:self.wave2ATab]);

	// 5. Color chooser honest unsupported status on Chromium 155 macOS
	w2a[@"color_chooser_cap_set"] = @((caps & RI_CAP_COLOR_CHOOSER) != 0);
	w2a[@"color_chooser_respond_status"] = @([self.browser respondColorChooser:999999
																		accept:NO
																			 r:0
																			 g:0
																			 b:0
																			 a:255]);
}
- (void)startWave2ASavePageProbe {
	self.wave2AStage = 6;
	self.wave2ASavePath = [self.wave2ADownloadDir stringByAppendingPathComponent:@"saved.html"];
	NSURL *saveURL = [NSURL URLWithString:@"/save-page"
							relativeToURL:[NSURL URLWithString:self.testURL]];
	// DispatchBeforeUnload(proceed=true) marks the previous WebContents for close,
	// so close it cleanly and open a fresh tab for Save Page and context menu checks.
	if (self.wave2ATab != 0) {
		ri_handle oldTab = self.wave2ATab;
		self.wave2ATab = 0;
		[self closeTab:oldTab];
	}
	ri_handle primary = self.profiles.firstObject.unsignedLongLongValue;
	self.wave2ATab = [self.browser createTabInProfile:primary
												  URL:saveURL.absoluteURL.absoluteString];
	[self.browser attachTab:self.wave2ATab toView:self.content];
	[self.browser setTab:self.wave2ATab visible:YES];
	self.activeTab = self.wave2ATab;
}
- (void)startWave2AContextMenuProbe {
	self.wave2AStage = 7;
	NSURL *mediaURL = [NSURL URLWithString:@"/wave2a-media"
							 relativeToURL:[NSURL URLWithString:self.testURL]];
	[self.browser navigateTab:self.wave2ATab URL:mediaURL.absoluteURL.absoluteString];
}
- (void)startWave2ASubframeReloadProbe {
	self.wave2AStage = 10;
	[self.browser evaluateTab:self.wave2ATab
					  request:603
					   script:@"(function() { window.__mainReloadToken = 'alive'; "
							  @"var sub = document.getElementById('sub'); "
							  @"if (!sub || !sub.contentWindow) return false; "
							  @"sub.contentWindow.__subReloadToken = 'before'; "
							  @"document.getElementById('txt').focus(); return true; })()"];
}
- (void)startWave2AViewSourceContextMenuProbe {
	self.wave2AStage = 12;
	[self triggerRightClickInContentAtWebX:30 webY:250];
}
- (void)finishWave2AProbes {
	NSMutableDictionary *w2a = self.v2Validation[@"wave2a"];
	w2a[@"js_alert_seen"] = @(self.wave2AAlertSeen);
	w2a[@"js_confirm_seen"] = @(self.wave2AConfirmSeen);
	w2a[@"js_prompt_seen"] = @(self.wave2APromptSeen);
	w2a[@"beforeunload_stay_seen"] = @(self.wave2ABeforeUnloadStaySeen);
	w2a[@"beforeunload_leave_seen"] = @(self.wave2ABeforeUnloadLeaveSeen);
	w2a[@"save_page_file_ok"] = @(self.wave2ASavePageFileOK);
	w2a[@"image_menu_flags_ok"] = @(self.wave2AImageMenuFlagsOK);
	w2a[@"copy_image_pasteboard_ok"] = @(self.wave2ACopyImagePasteboardOK);
	w2a[@"link_menu_flags_ok"] = @(self.wave2ALinkMenuFlagsOK);
	w2a[@"save_link_download_seen"] = @(self.wave2ASaveLinkDownloadSeen);
	w2a[@"view_page_source_ok"] = @(self.wave2AViewSourceOK);
	if (self.wave2ASourceTab != 0) {
		ri_handle tab = self.wave2ASourceTab;
		self.wave2ASourceTab = 0;
		[self closeTab:tab];
	}
	if (self.wave2ATab != 0) {
		ri_handle tab = self.wave2ATab;
		self.wave2ATab = 0;
		[self closeTab:tab];
	}
	if (self.wave2ADownloadDir.length > 0) {
		[[NSFileManager defaultManager] removeItemAtPath:self.wave2ADownloadDir error:nil];
	}
	[self.browser attachTab:self.testTab toView:self.content];
	self.activeTab = self.testTab;
	NSArray<NSString *> *unexpected = [self unexpectedWindowClasses];
	w2a[@"unexpected_nswindow_count"] = @(unexpected.count);
	w2a[@"unexpected_nswindow_classes"] = unexpected;
	self.wave2AStage = 14;
	self.wave2ADone = YES;
	if (!self.wave2BDone) {
		[self startWave2BProbes];
		return;
	}
	self.extendedV2Done = YES;
	[self writeReportIfReady];
}
- (void)startWave2BProbes {
	NSMutableDictionary *w2b = [NSMutableDictionary dictionary];
	self.v2Validation[@"wave2b"] = w2b;
	w2b[@"storage_phase"] = self.storagePhase ?: @"write";
	ri_handle profile =
		self.profiles.count > 0 ? [self.profiles.firstObject unsignedLongLongValue] : 0;
	if (profile == 0 || !self.testURL) {
		self.wave2BDone = YES;
		self.extendedV2Done = YES;
		[self writeReportIfReady];
		return;
	}
	NSURL *loginURL = [NSURL URLWithString:@"/login"
							 relativeToURL:[NSURL URLWithString:self.testURL]];
	ri_handle tab = [self.browser createTabInProfile:profile
												 URL:loginURL.absoluteURL.absoluteString];
	ri_status createStatus = (tab != 0) ? RI_OK : RI_FAILED;
	w2b[@"create_tab_status"] = @(createStatus);
	w2b[@"invalid_password_respond_status"] =
		@([self.browser respondPasswordPrompt:99999999
									 decision:RI_PASSWORD_PROMPT_DISMISS
							   editedUsername:nil]);
	w2b[@"invalid_autofill_respond_status"] =
		@([self.browser respondAutofillPrompt:99999999 decision:RI_AUTOFILL_PROMPT_DISMISS]);
	if (createStatus != RI_OK || tab == 0) {
		[self finishWave2BProbes];
		return;
	}
	if ([self.storagePhase isEqualToString:@"verify"]) {
		self.wave2BTab = tab;
	} else {
		self.wave2BCancelTab = tab;
	}
	self.wave2BStage = 1;
	[self.browser attachTab:tab toView:self.content];
	[self.browser setTab:tab visible:YES];
	self.activeTab = tab;
	__weak RiarcSample *weakSelf = self;
	dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(12 * NSEC_PER_SEC)),
				   dispatch_get_main_queue(), ^{
					   RiarcSample *s = weakSelf;
					   if (!s || s.wave2BDone)
						   return;
					   NSMutableDictionary *d = s.v2Validation[@"wave2b"];
					   d[@"timed_out"] = @YES;
					   [s finishWave2BProbes];
				   });
}
- (void)finishWave2BProbes {
	if (self.wave2BDone)
		return;
	NSMutableDictionary *w2b = self.v2Validation[@"wave2b"];
	if (self.wave2BTab != 0) {
		ri_handle tab = self.wave2BTab;
		self.wave2BTab = 0;
		[self closeTab:tab];
	}
	if (self.wave2BCancelTab != 0) {
		ri_handle tab = self.wave2BCancelTab;
		self.wave2BCancelTab = 0;
		[self closeTab:tab];
	}
	[self.browser attachTab:self.testTab toView:self.content];
	self.activeTab = self.testTab;
	NSArray<NSString *> *unexpected = [self unexpectedWindowClasses];
	w2b[@"unexpected_nswindow_count"] = @(unexpected.count);
	w2b[@"unexpected_nswindow_classes"] = unexpected;
	self.wave2BStage = 4;
	self.wave2BDone = YES;
	self.extendedV2Done = YES;
	[self writeReportIfReady];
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
	if (self.extensionPopupHandle != 0) {
		ri_handle popup = self.extensionPopupHandle;
		self.extensionPopupHandle = 0;
		[self.browser detachExtensionPopup:popup];
		[self.browser closeExtensionPopup:popup];
	}
	[self.extensionPopupContainer removeFromSuperview];
	self.extensionPopupContainer = nil;
	if (self.extOmnibarSession != 0) {
		[self.browser closeOmnibar:self.extOmnibarSession];
		self.extOmnibarSession = 0;
	}
	if (self.extPopupCloseTab != 0) {
		ri_handle tab = self.extPopupCloseTab;
		self.extPopupCloseTab = 0;
		[self closeTab:tab];
	}
	if (self.extPromptCloseProfile != 0) {
		ri_handle prof = self.extPromptCloseProfile;
		self.extPromptCloseProfile = 0;
		[self.browser closeProfile:prof];
	}
	if (self.extTab != 0) {
		ri_handle tab = self.extTab;
		self.extTab = 0;
		[self closeTab:tab];
	}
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
	if (self.importHistorySession != 0) {
		[self.browser closeHistory:self.importHistorySession];
		self.importHistorySession = 0;
	}
	if (self.importFaviconSession != 0) {
		[self.browser closeFavicon:self.importFaviconSession];
		self.importFaviconSession = 0;
	}
	if (self.wave2ASourceTab != 0) {
		ri_handle tab = self.wave2ASourceTab;
		self.wave2ASourceTab = 0;
		[self closeTab:tab];
	}
	if (self.wave2ATab != 0) {
		ri_handle tab = self.wave2ATab;
		self.wave2ATab = 0;
		[self closeTab:tab];
	}
	if (self.crashTab != 0) {
		ri_handle tab = self.crashTab;
		self.crashTab = 0;
		[self closeTab:tab];
	}
	if (self.stabilityProfile != 0) {
		ri_handle prof = self.stabilityProfile;
		self.stabilityProfile = 0;
		[self.browser closeProfile:prof];
	}
	if (self.importCancelProfile != 0) {
		ri_handle prof = self.importCancelProfile;
		self.importCancelProfile = 0;
		[self.browser closeProfile:prof];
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
