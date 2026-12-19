#include "riarc.h"
#import <AppKit/AppKit.h>
NS_ASSUME_NONNULL_BEGIN
typedef void (^RIEventHandler)(NSDictionary<NSString *, id> *event);
typedef void (^RICaptureHandler)(NSDictionary<NSString *, id> *result);
typedef void (^RIOmnibarHandler)(NSDictionary<NSString *, id> *snapshot);
typedef void (^RIFaviconHandler)(NSDictionary<NSString *, id> *result);
typedef void (^RIHistoryHandler)(NSDictionary<NSString *, id> *page);
typedef void (^RIImportHandler)(NSDictionary<NSString *, id> *result);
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
- (ri_status)setSitePermissionForProfile:(ri_handle)profile
								  origin:(NSString *)origin
									type:(ri_permission_type)type
								 setting:(ri_site_permission_setting)setting;
- (ri_status)openOmnibarInProfile:(ri_handle)profile
						  handler:(RIOmnibarHandler)handler
					   outSession:(ri_handle *)outSession;
- (ri_status)queryOmnibar:(ri_handle)session
				  request:(uint64_t)request
					 text:(NSString *)text
				activeTab:(ri_handle)activeTab;
- (ri_status)acceptOmnibar:(ri_handle)session
				generation:(uint64_t)generation
				 candidate:(uint64_t)candidate
				 targetTab:(ri_handle)targetTab
					outTab:(ri_handle *)outTab;
- (ri_status)closeOmnibar:(ri_handle)session;
- (ri_status)executeContextMenuForTab:(ri_handle)tab
							requestID:(uint64_t)requestID
							   action:(ri_context_menu_action)action
					 dynamicCommandID:(int32_t)dynamicCommandID
							   outTab:(nullable ri_handle *)outTab;
- (ri_status)dismissContextMenuForTab:(ri_handle)tab requestID:(uint64_t)requestID;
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

/* Extensions runtime */
- (ri_status)
	listExtensionsForProfile:(ri_handle)profile
						 tab:(ri_handle)tab
					 outList:(NSArray<NSDictionary<NSString *, id> *> *_Nullable *_Nullable)outList;
- (ri_status)setExtension:(NSString *)extensionID pinned:(BOOL)pinned forProfile:(ri_handle)profile;
- (ri_status)movePinnedExtension:(NSString *)extensionID
						 toIndex:(size_t)targetIndex
					  forProfile:(ri_handle)profile;
- (ri_status)setExtension:(NSString *)extensionID
				  enabled:(BOOL)enabled
			   forProfile:(ri_handle)profile;
- (ri_status)uninstallExtension:(NSString *)extensionID
					 showPrompt:(BOOL)showPrompt
					 forProfile:(ri_handle)profile;
- (ri_status)installUnpackedExtensionAtPath:(NSString *)directoryPath forProfile:(ri_handle)profile;
- (ri_status)installCrxExtensionAtPath:(NSString *)crxPath forProfile:(ri_handle)profile;
- (ri_status)invokeExtensionAction:(NSString *)extensionID
							forTab:(ri_handle)tab
						  outPopup:(ri_handle *)outPopup;
- (ri_status)attachExtensionPopup:(ri_handle)popup toView:(nullable NSView *)view;
- (ri_status)detachExtensionPopup:(ri_handle)popup;
- (ri_status)focusExtensionPopup:(ri_handle)popup;
- (ri_status)closeExtensionPopup:(ri_handle)popup;
- (ri_status)inspectExtensionPopup:(ri_handle)popup;
- (ri_status)queryExtensionActionMenu:(NSString *)extensionID
							   forTab:(ri_handle)tab
							  outMenu:(NSDictionary<NSString *, id> *_Nullable *_Nullable)outMenu;
- (ri_status)executeExtensionActionMenu:(uint64_t)requestID commandID:(int32_t)commandID;
- (ri_status)dismissExtensionActionMenu:(uint64_t)requestID;
- (ri_status)respondExtensionPrompt:(uint64_t)requestID
						   decision:(ri_extension_prompt_decision)decision;
- (ri_status)
	listExtensionCommandsForProfile:(ri_handle)profile
							outList:(NSArray<NSDictionary<NSString *, id> *> *_Nullable *_Nullable)
										outList;
- (ri_status)dispatchExtensionCommand:(NSString *)commandName
						  extensionID:(NSString *)extensionID
						   forProfile:(ri_handle)profile
							   window:(ri_handle)window;
- (ri_status)dispatchExtensionAcceleratorKeyCode:(int32_t)keyCode
									   modifiers:(uint32_t)modifiers
									  forProfile:(ri_handle)profile
										  window:(ri_handle)window
									  outHandled:(nullable BOOL *)outHandled;

/* Profile favicon & history query sessions */
- (ri_status)openFaviconInProfile:(ri_handle)profile
						  handler:(RIFaviconHandler)handler
					   outSession:(ri_handle *)outSession;
- (ri_status)queryFavicon:(ri_handle)session request:(uint64_t)request pageURL:(NSString *)pageURL;
- (ri_status)closeFavicon:(ri_handle)session;
- (ri_status)openHistoryInProfile:(ri_handle)profile
						  handler:(RIHistoryHandler)handler
					   outSession:(ri_handle *)outSession;
- (ri_status)queryHistory:(ri_handle)session
				  request:(uint64_t)request
					query:(nullable NSString *)query
				endTimeUs:(int64_t)endTimeUs
				 maxCount:(uint32_t)maxCount;
- (ri_status)closeHistory:(ri_handle)session;

/* Profile-scoped async batch browser import */
- (ri_status)importHistory:(const ri_import_history_entry *_Nullable)entries
					 count:(size_t)count
				forProfile:(ri_handle)profile
				   request:(uint64_t)request
				completion:(RIImportHandler)completion;
- (ri_status)importFavicons:(const ri_import_favicon_entry *_Nullable)entries
					  count:(size_t)count
				 forProfile:(ri_handle)profile
					request:(uint64_t)request
				 completion:(RIImportHandler)completion;
- (ri_status)importExtensions:(const ri_import_extension_entry *_Nullable)entries
						count:(size_t)count
				   forProfile:(ri_handle)profile
					  request:(uint64_t)request
				   completion:(RIImportHandler)completion;
- (ri_status)importPasswords:(const ri_import_password_entry *_Nullable)entries
					   count:(size_t)count
				  forProfile:(ri_handle)profile
					 request:(uint64_t)request
				  completion:(RIImportHandler)completion;
- (ri_status)importCookies:(const ri_import_cookie_entry *_Nullable)entries
					 count:(size_t)count
				forProfile:(ri_handle)profile
				   request:(uint64_t)request
				completion:(RIImportHandler)completion;
- (ri_status)importSearchEngines:(const ri_import_search_engine_entry *_Nullable)entries
						   count:(size_t)count
					  forProfile:(ri_handle)profile
						 request:(uint64_t)request
					  completion:(RIImportHandler)completion;
- (ri_status)importAutofillAddresses:(const ri_import_autofill_address *_Nullable)addresses
						addressCount:(size_t)addressCount
							   cards:(const ri_import_autofill_card *_Nullable)cards
						   cardCount:(size_t)cardCount
						  forProfile:(ri_handle)profile
							 request:(uint64_t)request
						  completion:(RIImportHandler)completion;
/* Wave 2A web platform capabilities */
- (ri_status)respondAuth:(uint64_t)requestID
				  accept:(BOOL)accept
				username:(nullable NSString *)username
				password:(nullable NSString *)password;
- (ri_status)respondJsDialog:(uint64_t)requestID
					  accept:(BOOL)accept
				  promptText:(nullable NSString *)promptText;
- (ri_status)needBeforeUnloadForTab:(ri_handle)tab outNeeded:(nullable BOOL *)outNeeded;
- (ri_status)dispatchBeforeUnloadForTab:(ri_handle)tab autoCancel:(BOOL)autoCancel;
- (ri_status)respondColorChooser:(uint64_t)requestID
						  accept:(BOOL)accept
							   r:(uint8_t)r
							   g:(uint8_t)g
							   b:(uint8_t)b
							   a:(uint8_t)a;
- (ri_status)isPictureInPictureForTab:(ri_handle)tab outIsPip:(nullable BOOL *)outIsPip;
- (ri_status)exitPictureInPictureForTab:(ri_handle)tab;
- (ri_status)savePageForTab:(ri_handle)tab
			   mainFilePath:(NSString *)mainFilePath
			   resourcesDir:(nullable NSString *)resourcesDir
				   saveType:(ri_save_page_type)saveType;
- (ri_status)getDownloadPrefsForProfile:(ri_handle)profile
								 outDir:(NSString *_Nullable *_Nullable)outDir
							  outPrompt:(nullable BOOL *)outPrompt;
- (ri_status)setDownloadPrefsForProfile:(ri_handle)profile
							downloadDir:(nullable NSString *)downloadDir
					  promptForDownload:(int32_t)promptForDownload;
/* Wave 2B headless password and autofill prompt bridges */
- (ri_status)respondPasswordPrompt:(uint64_t)requestID
						  decision:(ri_password_prompt_decision)decision
					editedUsername:(nullable NSString *)editedUsername;
- (ri_status)respondAutofillPrompt:(uint64_t)requestID
						  decision:(ri_autofill_prompt_decision)decision;
- (void)invalidate;
- (void)stopEvents;
- (void)quit;
@end
NS_ASSUME_NONNULL_END
