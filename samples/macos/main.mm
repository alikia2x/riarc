#import <AppKit/AppKit.h>
#import "RIBrowser.h"

static NSString* Argument(NSString* flag) {
  NSArray<NSString*>* args = NSProcessInfo.processInfo.arguments;
  NSString* prefix = [flag stringByAppendingString:@"="];
  for (NSUInteger i = 0; i < args.count; ++i) {
    if ([args[i] hasPrefix:prefix])
      return [args[i] substringFromIndex:prefix.length];
    if ([args[i] isEqualToString:flag] && i + 1 < args.count)
      return args[i + 1];
  }
  return nil;
}
static NSDictionary* ResultObject(NSString* json) {
  id value = [NSJSONSerialization
      JSONObjectWithData:[json dataUsingEncoding:NSUTF8StringEncoding]
                 options:NSJSONReadingFragmentsAllowed
                   error:nil];
  return [value isKindOfClass:NSDictionary.class] ? value : @{};
}
@interface RiarcSample : NSObject <NSWindowDelegate>
@property(nonatomic, strong) RIBrowser* browser;
@property(nonatomic, strong) NSWindow* window;
@property(nonatomic, strong) NSView* content;
@property(nonatomic, strong) NSTextField* address;
@property(nonatomic, strong) NSMutableArray<NSDictionary*>* events;
@property(nonatomic, strong) NSMutableDictionary<NSNumber*, NSWindow*>* popups;
@property(nonatomic, strong)
    NSMutableDictionary<NSNumber*, NSNumber*>* profileTabs;
@property(nonatomic, strong) NSMutableArray<NSNumber*>* profiles;
@property(nonatomic) ri_handle activeTab;
@property(nonatomic) ri_handle testTab;
@property(nonatomic) NSInteger testStage;
@property(nonatomic) BOOL scriptDone;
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
@property(nonatomic, strong) NSMutableSet<NSNumber*>* closedTabs;
@property(nonatomic, copy) NSString* testURL;
@property(nonatomic, copy) NSString* reportPath;
@property(nonatomic, copy) NSString* storagePhase;
@end
@implementation RiarcSample
- (void)addMenuItem:(NSString*)title
            action:(SEL)action
               key:(NSString*)key
              menu:(NSMenu*)menu
            target:(id)target {
  NSMenuItem* item = [[NSMenuItem alloc] initWithTitle:title
                                             action:action
                                      keyEquivalent:key];
  item.target = target;
  [menu addItem:item];
}
- (void)installMainMenu {
  NSMenu* main = [[NSMenu alloc] initWithTitle:@"Riarc"];
  for (NSString* title in @[@"Riarc", @"File", @"Edit", @"Navigate"]) {
    NSMenuItem* item = [[NSMenuItem alloc] initWithTitle:title action:nil keyEquivalent:@""];
    item.submenu = [[NSMenu alloc] initWithTitle:title];
    [main addItem:item];
  }
  [self addMenuItem:@"Quit Riarc" action:@selector(quit:) key:@"q"
              menu:[main itemAtIndex:0].submenu target:self];
  NSMenu* file = [main itemAtIndex:1].submenu;
  [self addMenuItem:@"Open Location…" action:@selector(openLocation:) key:@"l"
              menu:file target:self];
  [self addMenuItem:@"Close Window" action:@selector(performClose:) key:@"w"
              menu:file target:nil];
  NSMenu* edit = [main itemAtIndex:2].submenu;
  [self addMenuItem:@"Undo" action:@selector(undo:) key:@"z" menu:edit target:nil];
  [self addMenuItem:@"Cut" action:@selector(cut:) key:@"x" menu:edit target:nil];
  [self addMenuItem:@"Copy" action:@selector(copy:) key:@"c" menu:edit target:nil];
  [self addMenuItem:@"Paste" action:@selector(paste:) key:@"v" menu:edit target:nil];
  [self addMenuItem:@"Select All" action:@selector(selectAll:) key:@"a" menu:edit target:nil];
  NSMenu* navigate = [main itemAtIndex:3].submenu;
  [self addMenuItem:@"Back" action:@selector(back:) key:@"[" menu:navigate target:self];
  [self addMenuItem:@"Forward" action:@selector(forward:) key:@"]" menu:navigate target:self];
  [self addMenuItem:@"Reload" action:@selector(reload:) key:@"r" menu:navigate target:self];
  NSApp.mainMenu = main;
}
- (NSButton*)button:(NSString*)title action:(SEL)action frame:(NSRect)frame {
  NSButton* button = [NSButton buttonWithTitle:title target:self action:action];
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
  self.background =
      self.testURL.length > 0 || [NSProcessInfo.processInfo.arguments
                                     containsObject:@"--riarc-background"];
  self.window = [[NSWindow alloc]
      initWithContentRect:NSMakeRect(100, 100, 1180, 780)
                styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable |
                          NSWindowStyleMaskMiniaturizable |
                          NSWindowStyleMaskResizable
                  backing:NSBackingStoreBuffered
                    defer:NO];
  self.window.title = @"Riarc · native Chromium SDK";
  self.window.delegate = self;
  self.window.releasedWhenClosed = NO;
  NSView* root = self.window.contentView;
  NSVisualEffectView* sidebar =
      [[NSVisualEffectView alloc] initWithFrame:NSMakeRect(0, 0, 180, 780)];
  sidebar.material = NSVisualEffectMaterialSidebar;
  sidebar.autoresizingMask = NSViewHeightSizable;
  [root addSubview:sidebar];
  NSTextField* brand = [NSTextField labelWithString:@"RIARC"];
  brand.font = [NSFont systemFontOfSize:22 weight:NSFontWeightSemibold];
  brand.frame = NSMakeRect(20, 720, 150, 32);
  brand.autoresizingMask = NSViewMinYMargin;
  [sidebar addSubview:brand];
  NSButton* personal = [self button:@"Personal"
                             action:@selector(profileOne:)
                              frame:NSMakeRect(12, 660, 156, 34)];
  NSButton* work = [self button:@"Work"
                         action:@selector(profileTwo:)
                          frame:NSMakeRect(12, 616, 156, 34)];
  personal.autoresizingMask = work.autoresizingMask = NSViewMinYMargin;
  [sidebar addSubview:personal];
  [sidebar addSubview:work];
  NSButton* immersive = [self button:@"Focus mode"
                              action:@selector(toggleSidebar:)
                               frame:NSMakeRect(12, 560, 156, 34)];
  immersive.autoresizingMask = NSViewMinYMargin;
  [sidebar addSubview:immersive];
  NSView* toolbar =
      [[NSView alloc] initWithFrame:NSMakeRect(180, 730, 1000, 50)];
  toolbar.autoresizingMask = NSViewWidthSizable | NSViewMinYMargin;
  [root addSubview:toolbar];
  [toolbar addSubview:[self button:@"‹"
                            action:@selector(back:)
                             frame:NSMakeRect(8, 10, 36, 30)]];
  [toolbar addSubview:[self button:@"›"
                            action:@selector(forward:)
                             frame:NSMakeRect(48, 10, 36, 30)]];
  [toolbar addSubview:[self button:@"↻"
                            action:@selector(reload:)
                             frame:NSMakeRect(88, 10, 36, 30)]];
  [toolbar addSubview:[self button:@"Focus"
                            action:@selector(toggleSidebar:)
                             frame:NSMakeRect(128, 10, 64, 30)]];
  self.address =
      [[NSTextField alloc] initWithFrame:NSMakeRect(200, 10, 786, 30)];
  self.address.autoresizingMask = NSViewWidthSizable;
  self.address.target = self;
  self.address.action = @selector(navigate:);
  self.address.placeholderString = @"Enter a URL";
  [toolbar addSubview:self.address];
  self.content = [[NSView alloc] initWithFrame:NSMakeRect(180, 0, 1000, 730)];
  self.content.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
  [root addSubview:self.content];
  [self installMainMenu];
  __weak RiarcSample* weak = self;
  self.browser.eventHandler = ^(NSDictionary* event) {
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
  NSView* view = self.content.subviews.firstObject;
  if (view)
    [self.events addObject:@{
      @"type" : @"native_attached",
      @"tab" : @(tab),
      @"view_class" : NSStringFromClass(view.class),
      @"is_nsview" : @([view isKindOfClass:NSView.class]),
      @"is_hidden" : @(view.hiddenOrHasHiddenAncestor),
      @"frame" : @{
        @"width" : @(view.frame.size.width),
        @"height" : @(view.frame.size.height)
      }
    }];
}
- (void)receive:(NSDictionary*)event {
  [self.events addObject:event];
  NSString* type = event[@"type"];
  ri_handle tab = [event[@"tab"] unsignedLongLongValue];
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
    [self.events
        addObject:@{@"type" : @"callback_after_close", @"tab" : @(tab)}];
  if ([type isEqualToString:@"profile_ready"] &&
      [event[@"code"] intValue] == 0) {
    NSNumber* profile = event[@"profile"];
    BOOL first = [profile isEqual:self.profiles.firstObject];
    ri_handle created = [self.browser
        createTabInProfile:profile.unsignedLongLongValue
                       URL:self.testURL
                               ?: (first ? @"https://example.com"
                                         : @"https://example.org")];
    self.profileTabs[profile] = @(created);
    if (first) {
      self.testTab = created;
      [self activateTab:created];
    }
  }
  if ([type isEqualToString:@"title_changed"]) {
    if (tab == self.activeTab)
      self.window.title = event[@"title"];
    if (self.popups[@(tab)])
      self.popups[@(tab)].title = event[@"title"];
    if (self.popups[@(tab)] &&
        [event[@"title"] isEqualToString:@"Riarc Fixture Popup"])
      self.popupTitleDone = YES;
  }
  if ([type isEqualToString:@"popup_created"]) {
    ri_handle child = [event[@"related_tab"] unsignedLongLongValue];
    NSWindow* popup =
        [[NSWindow alloc] initWithContentRect:NSMakeRect(220, 200, 640, 480)
                                    styleMask:NSWindowStyleMaskTitled |
                                              NSWindowStyleMaskClosable |
                                              NSWindowStyleMaskResizable
                                      backing:NSBackingStoreBuffered
                                        defer:NO];
    popup.releasedWhenClosed = NO;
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
    if (self.testURL && tab == self.testTab && [event[@"code"] intValue] == 0) {
      switch (self.testStage++) {
        case 0: {
          NSURL* next =
              [NSURL URLWithString:@"/next"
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
          [self.browser
              evaluateTab:tab
                  request:2
                   script:
                       @"window.open(new "
                       @"URL('/popup',location.href).href,'riarc-sdk-popup'); "
                       @"true"];
          break;
        default:
          break;
      }
    }
  }
  if ([type isEqualToString:@"script_result"] &&
      [event[@"request_id"] intValue] == 1)
    self.scriptDone = YES;
  if ([type isEqualToString:@"script_result"] && self.testFinishing &&
      [event[@"request_id"] intValue] == 100 && !self.closeBarrierDone) {
    self.closeBarrierDone = YES;
    [self.events addObject:@{
      @"type" : @"close_probe_barrier",
      @"tab" : @(tab),
      @"closed_tab" : @(self.testTab),
      @"code" : event[@"code"]
    }];
    // Keep the original Profile, the callback, and another tab alive while
    // probing callbacks from the closed tab. Profile/callback teardown must
    // not mask failures in tab-specific cancellation.
    __weak RiarcSample* weak = self;
    [NSTimer scheduledTimerWithTimeInterval:0.1
                                   repeats:NO
                                     block:^(NSTimer*) {
                                       RiarcSample* sample = weak;
                                       if (!sample)
                                         return;
                                       [sample cleanup];
                                       [sample.browser stopEvents];
                                       [sample.browser quit];
                                     }];
  }
  if ([type isEqualToString:@"script_result"] && self.testURL) {
    const int request = [event[@"request_id"] intValue];
    ri_handle work =
        self.profiles.count > 1
            ? [self.profileTabs[self.profiles[1]] unsignedLongLongValue]
            : 0;
    if (request == 10) {
      [self.browser evaluateTab:work
                        request:11
                         script:@"({cookie:document.cookie,storage:"
                                @"localStorage.getItem('riarc_sdk_profile')})"];
    } else if (request == 11) {
      NSDictionary* value = ResultObject(event[@"json"]);
      self.secondaryUnchanged = [self.storagePhase isEqualToString:@"verify"]
          ? [value[@"storage"] isEqual:@"work"] &&
                [value[@"cookie"] containsString:@"riarc_sdk_profile=work"]
          : value[@"storage"] == NSNull.null &&
                ![value[@"cookie"] containsString:@"riarc_sdk_profile=personal"];
      [self.browser
          evaluateTab:work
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
      NSDictionary* value = ResultObject(event[@"json"]);
      BOOL isolated =
          self.secondaryUnchanged && [value[@"storage"] isEqual:@"personal"] &&
          [value[@"cookie"] containsString:@"riarc_sdk_profile=personal"];
      [self.events addObject:@{
        @"type" : @"profile_isolation",
        @"passed" : @(isolated),
        @"primary_tab" : @(self.testTab),
        @"secondary_tab" : @(work)
      }];
      self.isolationDone = YES;
    } else if (request == 20) {
      NSDictionary* value = ResultObject(event[@"json"]);
      self.primaryPersisted =
          [value[@"storage"] isEqual:@"personal"] &&
          [value[@"cookie"] containsString:@"riarc_sdk_profile=personal"];
      [self.browser evaluateTab:work
                        request:21
                         script:@"({cookie:document.cookie,storage:"
                                @"localStorage.getItem('riarc_sdk_profile')})"];
    } else if (request == 21) {
      NSDictionary* value = ResultObject(event[@"json"]);
      BOOL persisted = self.primaryPersisted &&
          [value[@"storage"] isEqual:@"work"] &&
          [value[@"cookie"] containsString:@"riarc_sdk_profile=work"];
      [self.events addObject:@{
        @"type" : @"profile_persistence", @"passed" : @(persisted),
        @"primary_tab" : @(self.testTab), @"secondary_tab" : @(work)
      }];
      self.persistenceDone = YES;
    }
  }
  if ([type isEqualToString:@"close_requested"])
    [self closeTab:tab];
  [self writeReportIfReady];
}
- (void)writeReportIfReady {
  if (self.testFinishing || !self.reportPath || !self.scriptDone ||
      !self.popupDone || !self.popupTitleDone || self.profileTabs.count < 2 ||
      !self.secondaryLoaded)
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
    [self.browser
        evaluateTab:self.testTab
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
    if ([delegate respondsToSelector:@selector(applicationShouldHandleReopen:hasVisibleWindows:)])
      [delegate applicationShouldHandleReopen:NSApp hasVisibleWindows:YES];
    if ([delegate respondsToSelector:@selector(application:openURLs:)]) {
      NSURL* url = [NSURL URLWithString:@"/host-request"
                         relativeToURL:[NSURL URLWithString:self.testURL]].absoluteURL;
      [delegate application:NSApp openURLs:@[url]];
    }
    return;
  }
  if (!self.appReopenReceived || !self.appURLReceived)
    return;
  self.testFinishing = YES;
  [self writeReport];
  // Queue a JS result and close its owning tab immediately. Any callback after
  // close is recorded as a contract failure; the SDK must invalidate it.
  ri_status probe = [self.browser evaluateTab:self.testTab
                                     request:99
                                      script:@"document.title"];
  [self.events addObject:@{
    @"type" : @"close_probe_submitted", @"tab" : @(self.testTab),
    @"request_id" : @99, @"code" : @(probe)
  }];
  [self closeTab:self.testTab];
  ri_handle survivor = self.popups.allKeys.firstObject.unsignedLongLongValue;
  ri_status barrier = [self.browser evaluateTab:survivor
                                       request:100
                                        script:@"document.readyState"];
  [self.events addObject:@{
    @"type" : @"close_barrier_submitted", @"tab" : @(survivor),
    @"request_id" : @100, @"code" : @(barrier)
  }];
}
- (void)writeReport {
  if (!self.reportPath)
    return;
  NSDictionary* report = @{
    @"schema_version" : @1,
    @"storage_phase" : self.storagePhase,
    @"sdk" : self.browser.information,
    @"events" : self.events,
    @"lifecycle" : @{@"client_stop_complete" : @(self.stopComplete)}
  };
  NSData* data =
      [NSJSONSerialization dataWithJSONObject:report
                                      options:NSJSONWritingPrettyPrinted
                                        error:nil];
  [data writeToFile:self.reportPath options:NSDataWritingAtomic error:nil];
}
- (void)closeTab:(ri_handle)tab {
  [self.browser attachTab:tab toView:nil];
  ri_status status = [self.browser closeTab:tab];
  [self.closedTabs addObject:@(tab)];
  [self.events addObject:@{
    @"type" : @"tab_closed",
    @"tab" : @(tab),
    @"code" : @(status)
  }];
  ri_status stale = [self.browser reload:tab];
  [self.events addObject:@{
    @"type" : @"closed_handle_rejected",
    @"tab" : @(tab),
    @"code" : @(stale)
  }];
  NSWindow* popup = self.popups[@(tab)];
  popup.delegate = nil;
  [popup close];
  [self.popups removeObjectForKey:@(tab)];
  for (NSNumber* profile in self.profileTabs.allKeys)
    if ([self.profileTabs[profile] unsignedLongLongValue] == tab)
      [self.profileTabs removeObjectForKey:profile];
}
- (void)profileOne:(id)sender {
  if (self.profiles.count)
    [self
        activateTab:[self.profileTabs[self.profiles[0]] unsignedLongLongValue]];
}
- (void)profileTwo:(id)sender {
  if (self.profiles.count > 1)
    [self
        activateTab:[self.profileTabs[self.profiles[1]] unsignedLongLongValue]];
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
  NSString* url = self.address.stringValue;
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
- (BOOL)windowShouldClose:(NSWindow*)window {
  if (window == self.window) {
    [self.browser quit];
    return NO;
  }
  for (NSNumber* tab in self.popups.allKeys)
    if (self.popups[tab] == window) {
      [self closeTab:tab.unsignedLongLongValue];
      return NO;
    }
  return YES;
}
- (void)cleanup {
  for (NSNumber* tab in self.popups.allKeys)
    [self closeTab:tab.unsignedLongLongValue];
  for (NSNumber* tab in self.profileTabs.allValues)
    [self closeTab:tab.unsignedLongLongValue];
  [self.profileTabs removeAllObjects];
  for (NSNumber* profile in self.profiles) {
    ri_status status =
        [self.browser closeProfile:profile.unsignedLongLongValue];
    [self.events addObject:@{
      @"type" : @"profile_closed",
      @"profile" : profile,
      @"code" : @(status)
    }];
  }
  [self.profiles removeAllObjects];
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
static RiarcSample* gSample;
extern "C" __attribute__((visibility("default"))) int riarc_client_start(
    const ri_api_v1* api) {
  @autoreleasepool {
    RIBrowser* browser = [[RIBrowser alloc] initWithAPI:api];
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
