#ifndef RIARC_SDK_CHROMIUM_RI_SDK_INTERNAL_H_
#define RIARC_SDK_CHROMIUM_RI_SDK_INTERNAL_H_

#include "base/callback_list.h"
#include "base/memory/raw_ptr.h"
#include "base/memory/weak_ptr.h"
#include "base/task/cancelable_task_tracker.h"
#include "chrome/browser/profiles/keep_alive/scoped_profile_keep_alive.h"
#include "components/download/public/common/download_item.h"
#include "components/favicon/core/favicon_driver_observer.h"
#include "components/omnibox/browser/autocomplete_controller.h"
#include "components/omnibox/browser/autocomplete_match.h"
#include "components/permissions/permission_prompt.h"
#include "content/public/browser/context_menu_params.h"
#include "content/public/browser/download_manager.h"
#include "content/public/browser/global_routing_id.h"
#include "content/public/browser/host_zoom_map.h"
#include "content/public/browser/media_stream_request.h"
#include "content/public/browser/navigation_controller.h"
#include "content/public/browser/navigation_throttle.h"
#include "content/public/browser/web_contents_delegate.h"
#include "content/public/browser/web_contents_observer.h"
#include "riarc/sdk/include/riarc.h"
#include "ui/base/window_open_disposition.h"
#include <cstdint>
#include <deque>
#include <functional>
#include <map>
#include <memory>
#include <optional>
#include <set>
#include <string>
#include <unordered_map>
#include <vector>

class GURL;
namespace extensions {
class AppTabHelper;
}
class ManagePasswordsUIController;
class OneTimePermissionsTrackerHelper;
class Profile;
class RecentlyAudibleHelper;
class TabListInterface;

namespace autofill {
class AutofillBubbleHandler;
} // namespace autofill

namespace content {
class DevToolsAgentHost;
class FileSelectListener;
class JavaScriptDialogManager;
class NavigationHandle;
class NavigationThrottleRegistry;
class RenderFrameHost;
class SiteInstance;
class WebContents;
} // namespace content

namespace favicon {
class FaviconService;
} // namespace favicon

namespace favicon_base {
struct FaviconImageResult;
} // namespace favicon_base

namespace gfx {
class Image;
} // namespace gfx

namespace history {
class HistoryService;
class QueryResults;
} // namespace history

namespace input {
struct NativeWebKeyboardEvent;
} // namespace input

namespace ui {
class UnownedUserDataHost;
} // namespace ui

namespace riarc::sdk {

class FaviconSession;
class BrowsingDataClearTracker;
struct BrowsingDataClearTrackerDeleter {
	void operator()(BrowsingDataClearTracker *ptr) const;
};
class HistorySession;
class OmnibarSession;
class ProfileDeletionObserver;
struct ProfileDeletionObserverDeleter {
	void operator()(ProfileDeletionObserver *ptr) const;
};
class ProfileDownloadObserver;
class ProfileExtensionObserver;
struct ProfileExtensionObserverDeleter {
	void operator()(ProfileExtensionObserver *ptr) const;
};
class ProfileImportTracker;
struct ProfileImportTrackerDeleter {
	void operator()(ProfileImportTracker *ptr) const;
};
class RiNavigationPolicyThrottle;
class SdkBrowserHost;
class SdkDevToolsSession;
struct SdkDevToolsSessionDeleter {
	void operator()(SdkDevToolsSession *ptr) const;
};
class SdkJavaScriptDialogManager;
struct SdkJavaScriptDialogManagerDeleter {
	void operator()(SdkJavaScriptDialogManager *ptr) const;
};
class SdkLoginDelegate;
class SdkPermissionPrompt;
class SdkTabInterface;
class Tab;
class TabCaptureOperation;

struct OwnedExtensionPopupData {
	ri_handle popup = 0;
	std::string extension_id;
	int32_t width = 0;
	int32_t height = 0;
};

struct OwnedExtensionPromptData {
	ri_extension_prompt_kind kind = RI_EXTENSION_PROMPT_INSTALL;
	std::string extension_id;
	std::string extension_name;
	std::string extension_version;
	std::string title;
	std::string message;
	std::string accept_label;
	std::string cancel_label;
	std::string permissions_heading;
	std::vector<std::string> permission_warnings;
	std::vector<uint8_t> icon_png;
	bool show_checkbox = false;
	std::string checkbox_label;
};

struct OwnedAuthChallengeData {
	std::string origin;
	std::string host;
	int32_t port = 0;
	std::string realm;
	std::string scheme;
	bool is_proxy = false;
};

struct OwnedJsDialogData {
	ri_js_dialog_type type = RI_JS_DIALOG_ALERT;
	std::string message;
	std::string default_prompt_text;
	bool is_reload = false;
};

struct OwnedPasswordPromptData {
	ri_password_prompt_kind kind = RI_PASSWORD_PROMPT_SAVE;
	std::string origin;
	std::string username;
	uint32_t password_length = 0;
	bool can_never_save = false;
};

struct OwnedAutofillPromptData {
	ri_autofill_prompt_kind kind = RI_AUTOFILL_PROMPT_SAVE_ADDRESS;
	std::string title;
	std::string summary;
	std::string detail;
	std::string accept_label;
	std::string decline_label;
	std::string full_name;
	std::string street_address;
	std::string city;
	std::string state;
	std::string postal_code;
	std::string country_code;
	std::string phone_number;
	std::string email_address;
	std::string card_holder_name;
	std::string card_last_four;
	std::string card_network;
	int32_t card_exp_month = 0;
	int32_t card_exp_year = 0;
	bool is_upload_save = false;
};

struct DynamicContextMenuItem {
	int32_t command_id = 0;
	ri_context_menu_item_type type = RI_CONTEXT_ITEM_COMMAND;
	std::string label;
	bool enabled = true;
	bool checked = false;
	std::vector<uint8_t> icon_png;
	std::vector<DynamicContextMenuItem> children;
};

struct PendingEvent {
	ri_event_type type;
	ri_handle profile = 0;
	ri_handle tab = 0;
	ri_handle related = 0;
	uint64_t request = 0;
	int code = 0;
	std::string text;
	std::string url;
	std::vector<uint8_t> favicon_png;
	uint64_t document_epoch = 0;
	int32_t boolean_flag = 0;
	std::optional<ri_context_menu_data> context_menu_data;
	std::string context_menu_link_url;
	std::string context_menu_src_url;
	std::string context_menu_selection;
	std::string context_menu_search_provider;
	std::vector<DynamicContextMenuItem> context_menu_dynamic_items;
	std::string context_menu_page_url;
	std::string context_menu_frame_url;
	std::string context_menu_misspelled_word;
	std::vector<std::string> context_menu_dictionary_suggestions;
	double progress = 0.0;
	std::optional<ri_find_data> find_result;
	bool has_download = false;
	uint64_t download_id = 0;
	ri_download_state download_state = RI_DOWNLOAD_IN_PROGRESS;
	int64_t received_bytes = 0;
	int64_t total_bytes = 0;
	std::string target_path;
	std::string mime_type;
	std::string file_name;
	std::optional<ri_devtools_state> devtools_state;
	std::optional<ri_theme_color> theme_color;
	std::optional<ri_navigation_data> navigation;
	std::string page_url;
	std::optional<OwnedExtensionPopupData> extension_popup;
	std::optional<OwnedExtensionPromptData> extension_prompt;
	std::optional<OwnedAuthChallengeData> auth_challenge;
	std::optional<OwnedJsDialogData> js_dialog;
	std::optional<ri_color_chooser_data> color_chooser;
	std::optional<OwnedPasswordPromptData> password_prompt;
	std::optional<OwnedAutofillPromptData> autofill_prompt;
};

struct ProfileLease {
	std::string key;
	std::unique_ptr<ScopedProfileKeepAlive> keep_alive;
	// Clear this non-owning reference before releasing the lease, which can
	// destroy the Profile allocation owned by ProfileManager.
	raw_ptr<Profile> profile = nullptr;
	std::unique_ptr<ProfileDownloadObserver> download_observer;
	std::unique_ptr<base::CancelableTaskTracker> history_task_tracker;
	std::unique_ptr<BrowsingDataClearTracker, BrowsingDataClearTrackerDeleter>
		browsing_data_tracker;
	std::unique_ptr<SdkBrowserHost> default_browser_host;
	std::unique_ptr<ProfileExtensionObserver, ProfileExtensionObserverDeleter> extension_observer;
	std::unique_ptr<ProfileImportTracker, ProfileImportTrackerDeleter> import_tracker;
};

struct PendingPermissionRequest {
	enum class Kind {
		kMediaStream,
		kPromptDelegate,
	};

	Kind kind = Kind::kMediaStream;
	ri_handle profile = 0;
	ri_handle tab = 0;
	std::optional<content::MediaStreamRequest> request;
	content::MediaResponseCallback callback;
	std::deque<ri_permission_type> remaining_types;
	std::vector<ri_permission_type> persist_types;
	std::vector<ri_permission_type> allow_once_types;
	base::WeakPtr<permissions::PermissionPrompt::Delegate> prompt_delegate;
	base::WeakPtr<SdkPermissionPrompt> prompt;
	bool prompt_allow_once = false;
	std::string origin_spec;
};

class Engine {
public:
	static Engine &Get();
	static ri_status UI();

	ri_handle Next() { return ++next_; } // No ID is ever reused in this process.
	void Emit(PendingEvent event);
	Tab *FindTab(ri_handle id);
	Tab *FindTabByContents(content::WebContents *contents);
	ri_handle FindProfileHandle(const Profile *profile) const;
	SdkBrowserHost *FindActiveOrDefaultBrowserHost(ri_handle profile_id);
	SdkBrowserHost *EnsureDefaultBrowserHost(ri_handle profile_id);
	void CancelAllThrottlesForTab(ri_handle tab_id);
	void CancelAllPendingPermissions();
	void CancelPendingAuthForTab(ri_handle tab_id);
	void CancelAllPendingAuth();
	bool HasPendingAuth(uint64_t request_id) const;
	bool HasPendingJsDialog(uint64_t request_id) const;
	SdkJavaScriptDialogManager *js_dialog_manager();

	std::map<ri_handle, std::unique_ptr<FaviconSession>> favicons;
	std::map<ri_handle, std::unique_ptr<HistorySession>> histories;
	std::map<ri_handle, std::unique_ptr<OmnibarSession>> omnibars;
	std::map<ri_handle, ProfileLease> profiles;
	std::map<ri_handle, std::unique_ptr<SdkBrowserHost>> windows;
	std::set<std::string> opening_profiles;
	std::set<std::string> deleting_profiles;
	std::map<std::string, std::unique_ptr<ProfileDeletionObserver, ProfileDeletionObserverDeleter>>
		pending_profile_deletions;
	std::map<ri_handle, std::unique_ptr<Tab>> tabs;
	std::unordered_map<const content::WebContents *, Tab *> contents_to_tab;
	std::map<uint64_t, raw_ptr<download::DownloadItem>> downloads;
	std::map<uint64_t, PendingPermissionRequest> pending_permissions;
	std::map<uint64_t, base::WeakPtr<RiNavigationPolicyThrottle>> pending_navigation_policies;
	std::map<uint64_t, base::WeakPtr<SdkLoginDelegate>> pending_auth_requests;
	std::unique_ptr<SdkJavaScriptDialogManager, SdkJavaScriptDialogManagerDeleter>
		js_dialog_manager_;
	ri_event_callback callback = nullptr;
	raw_ptr<void> context = nullptr;
	uint64_t callback_epoch = 0;

private:
	Engine();
	~Engine();
	template <typename T> friend class base::NoDestructor;

	ri_handle next_ = 0;
};

class RiNavigationPolicyThrottle final : public content::NavigationThrottle {
public:
	RiNavigationPolicyThrottle(content::NavigationThrottleRegistry &registry,
							   base::WeakPtr<Tab> tab, ri_handle profile_id, ri_handle tab_id,
							   int64_t navigation_id, std::string tab_visible_url);
	~RiNavigationPolicyThrottle() override;

	ThrottleCheckResult WillStartRequest() override;
	ThrottleCheckResult WillRedirectRequest() override;
	const char *GetNameForLogging() override;

	ri_handle tab_id() const { return tab_id_; }
	void Resolve(ri_navigation_policy_decision decision);
	void CancelDeferred();
	void ClearPendingRequestId() { request_id_ = 0; }

private:
	ThrottleCheckResult RequestPolicyOrProceed(bool is_start);
	void CancelRegistration();

	base::WeakPtr<Tab> tab_;
	ri_handle profile_id_ = 0;
	ri_handle tab_id_ = 0;
	int64_t navigation_id_ = 0;
	std::string tab_visible_url_;
	uint64_t request_id_ = 0;
	base::WeakPtrFactory<RiNavigationPolicyThrottle> weak_{this};
};

class Tab final : public content::WebContentsObserver,
				  public content::WebContentsDelegate,
				  public favicon::FaviconDriverObserver {
public:
	Tab(ri_handle id, ri_handle profile, std::unique_ptr<content::WebContents> contents);
	~Tab() override;

	content::WebContents *contents() { return contents_.get(); }
	ri_handle id() const { return id_; }
	ri_handle profile() const { return profile_; }
	uint64_t document_epoch() const { return document_epoch_; }
	SdkTabInterface *tab_interface() { return tab_interface_.get(); }
	SdkDevToolsSession *devtools_session() { return devtools_session_.get(); }
	const SdkDevToolsSession *devtools_session() const { return devtools_session_.get(); }
	base::WeakPtr<Tab> GetWeakPtr() { return weak_.GetWeakPtr(); }

	void PublishCurrentFavicon();
	void OnFaviconUpdated(favicon::FaviconDriver *driver, NotificationIconType type,
						  const GURL &url, bool, const gfx::Image &image) override;
	void PublishFavicon(const GURL &page_url, const GURL &icon_url, const gfx::Image &image);
	void Event(ri_event_type type, int code = 0, std::string text = {}, uint64_t request = 0,
			   ri_handle related = 0);
	void EmitPopupCreated(ri_handle child_id, const GURL &url, WindowOpenDisposition disposition);

	static bool ShouldCheckNavigationPolicy(content::NavigationHandle &navigation);
	void AddNavigationPolicyThrottle(content::NavigationThrottleRegistry &registry);
	void DidStartNavigation(content::NavigationHandle *navigation) override;
	void CommitDeferredNavigationStart(int64_t navigation_id, const GURL &url);
	void PublishNavigationState();
	void NavigationStateChanged(content::WebContents *, content::InvalidateTypes) override;
	void DidStartLoading() override;
	void LoadProgressChanged(double progress) override;
	void OnZoomLevelChanged(const content::HostZoomMap::ZoomLevelChange &);
	void PublishZoomIfChanged();
	void NavigateMatch(const content::NavigationController::LoadURLParams &params,
					   const std::u16string &text, const AutocompleteMatch &match);
	void DidFinishNavigation(content::NavigationHandle *navigation) override;
	void DidStopLoading() override;
	void DidChangeThemeColor() override;
	void OnBackgroundColorChanged() override;
	ri_theme_color GetThemeColor() const;
	void PublishThemeColorIfChanged();
	void TitleWasSet(content::NavigationEntry *) override;
	void OnAudioStateChanged(bool audible) override;
	void PrimaryMainFrameRenderProcessGone(base::TerminationStatus status) override;
	void RendererUnresponsive(content::WebContents *source,
							  content::RenderWidgetHost *render_widget_host,
							  base::RepeatingClosure hang_monitor_restarter) override;
	void RendererResponsive(content::WebContents *source,
							content::RenderWidgetHost *render_widget_host) override;
	ri_status WaitForRenderer();
	void RenderFrameDeleted(content::RenderFrameHost *render_frame_host) override;

	content::JavaScriptDialogManager *
	GetJavaScriptDialogManager(content::WebContents *source) override;
	void RunFileChooser(content::RenderFrameHost *render_frame_host,
						scoped_refptr<content::FileSelectListener> listener,
						const blink::mojom::FileChooserParams &params) override;
	void EnumerateDirectory(content::WebContents *web_contents,
							scoped_refptr<content::FileSelectListener> listener,
							const base::FilePath &path) override;
	void EnterFullscreenModeForTab(content::RenderFrameHost *requesting_frame,
								   const blink::mojom::FullscreenOptions &options) override;
	void ExitFullscreenModeForTab(content::WebContents *web_contents) override;
	bool IsFullscreenForTabOrPending(const content::WebContents *web_contents) override;
	using content::WebContentsObserver::BeforeUnloadFired;
	void BeforeUnloadFired(content::WebContents *tab, bool proceed,
						   bool *proceed_to_fire_unload) override;
	void MediaPictureInPictureChanged(bool is_picture_in_picture) override;

	ri_status ShowDevTools(bool detached);
	ri_status CloseDevTools();
	ri_status InspectElement(content::RenderFrameHost *frame, int x, int y);
	ri_status DevToolsAction(ri_devtools_action action);
	bool IsDevToolsOpen() const;
	ri_devtools_state GetDevToolsState() const;
	ri_status AttachDevTools(void *parent_view);
	ri_status SetDevToolsVisible(bool visible);
	ri_status FocusDevTools();
	ri_status SetDevToolsDockSide(ri_devtools_dock_side dock_side);
	ri_status ExecuteDevToolsEditCommand(const char *command);
	bool ReloadViaDevTools(bool ignore_cache);
	bool ForwardKeyboardEventToDevTools(const input::NativeWebKeyboardEvent &event);
	void SyncDevToolsToolboxAttachment();
	void SyncDevToolsToolboxVisibility(bool visible);
	void DestroyDevToolsSession(uint64_t generation);
	void EmitDevToolsState(const ri_devtools_state &state);
	void EmitDevToolsActivateRequested(const ri_devtools_state &state);

	void FindInPage(const char *query, bool forward, bool match_case, bool find_next);
	void DidReceiveFindReply(int request_id, int number_of_matches, const gfx::Rect &,
							 int active_match_ordinal, bool final_update) override;

	void RequestMediaAccessPermission(content::WebContents *web_contents,
									  const content::MediaStreamRequest &request,
									  content::MediaResponseCallback callback) override;
	bool CheckMediaAccessPermission(content::RenderFrameHost *render_frame_host,
									const url::Origin &security_origin,
									blink::mojom::MediaStreamType type) override;
	void CancelPendingNavigationPolicies();
	void
	CancelPendingPermissions(std::optional<content::GlobalRenderFrameHostId> rfh_id = std::nullopt,
							 bool emit_cancelled = false);

	void CloseContents(content::WebContents *) override;
	content::WebContents *
	OpenURLFromTab(content::WebContents *source, const content::OpenURLParams &params,
				   base::OnceCallback<void(content::NavigationHandle &)> callback) override;
	content::WebContents *AddNewContents(content::WebContents *,
										 std::unique_ptr<content::WebContents> contents,
										 const GURL &target_url, WindowOpenDisposition disposition,
										 const blink::mojom::WindowFeatures &, bool,
										 bool *blocked) override;
	void Evaluate(uint64_t request, const char *script);
	content::KeyboardEventProcessingResult
	PreHandleKeyboardEvent(content::WebContents *, const input::NativeWebKeyboardEvent &) override;
	bool HandleKeyboardEvent(content::WebContents *,
							 const input::NativeWebKeyboardEvent &event) override;

	bool HandleContextMenu(content::RenderFrameHost &render_frame_host,
						   const content::ContextMenuParams &params) override;
	void FinishContextMenu(bool link_followed);
	void CancelActiveContextMenu();
	bool HasContextMenuRequest(uint64_t request_id, uint64_t document_epoch) const;

	ri_handle OpenNewTab(const content::NavigationController::LoadURLParams &navigation,
						 content::SiteInstance *site_instance,
						 base::OnceCallback<void(content::NavigationHandle &)> callback = {},
						 std::optional<WindowOpenDisposition> popup_disposition = std::nullopt);
	ri_status ExecuteEditCommand(const char *command);
	ri_status ContextMenuExecute(uint64_t request_id, ri_context_menu_action action,
								 int32_t dynamic_command_id, ri_handle *out_tab);
	ri_status ContextMenuDismiss(uint64_t request_id);
	ri_status CapturePage(uint64_t request_id, const ri_capture_options &options,
						  ri_capture_callback callback, void *context);
	ri_status CancelCapture(uint64_t request_id);
	void FinishCaptureOperation(uint64_t generation, uint64_t request_id, ri_status status,
								std::vector<uint8_t> png, int32_t pixel_width,
								int32_t pixel_height);
	void CancelActiveCapture(bool notify_cancelled = false);

private:
	struct ContextMenuRequest {
		uint64_t request_id = 0;
		content::GlobalRenderFrameHostId rfh_id;
		uint64_t document_epoch = 0;
		content::ContextMenuParams params;
		bool showing = false;
		std::vector<DynamicContextMenuItem> dynamic_items;
		std::set<int32_t> dynamic_command_ids;
		std::function<bool(int32_t, ri_handle *)> dynamic_executor;
	};

	struct HungWidgetKey {
		int process_id = 0;
		int routing_id = 0;
		bool operator==(const HungWidgetKey &) const = default;
	};

	static bool CanOpenContextImage(const content::ContextMenuParams &params);
	bool CanCopyLinkToHighlight(content::RenderFrameHost &rfh,
								const content::ContextMenuParams &params) const;
	GURL ResolveSearchSelection(const std::u16string &selection,
								std::string *out_provider_name) const;
	content::RenderFrameHost *ValidateContextMenuRequest(uint64_t request_id,
														 ri_status *out_status);
	static content::NavigationController::LoadURLParams
	ContextMenuNavigation(const GURL &url, const content::ContextMenuParams &params,
						  content::RenderFrameHost &frame, WindowOpenDisposition disposition);
	void ApplyDeferredNavigationStart(const GURL &url);
	void ResetHangState();

	std::unique_ptr<ContextMenuRequest> active_context_menu_;
	std::unique_ptr<OneTimePermissionsTrackerHelper> one_time_permissions_tracker_;
	std::unique_ptr<extensions::AppTabHelper> app_tab_helper_;
	std::unique_ptr<ManagePasswordsUIController> manage_passwords_ui_controller_;
	std::unique_ptr<RecentlyAudibleHelper> recently_audible_helper_;
	ri_handle id_;
	ri_handle profile_;
	std::optional<AutocompleteMatch> accepted_match_;
	std::u16string accepted_text_;
	int64_t accepted_navigation_ = 0;
	int last_error_ = 0;
	bool has_unstopped_started_navigation_ = false;
	int next_find_request_id_ = 0;
	double last_zoom_factor_ = 1.0;
	std::optional<int> last_nav_state_flags_;
	std::optional<ri_theme_color> last_theme_color_;
	uint64_t document_epoch_ = 0;
	bool is_unresponsive_ = false;
	std::optional<HungWidgetKey> hung_widget_key_;
	bool hung_widget_is_primary_main_frame_ = false;
	base::RepeatingClosure hang_monitor_restarter_;
	bool is_fullscreen_ = false;
	std::set<int64_t> deferred_start_navigation_ids_;
	std::unique_ptr<content::WebContents> contents_;
	std::unique_ptr<SdkTabInterface> tab_interface_;
	std::unique_ptr<SdkDevToolsSession, SdkDevToolsSessionDeleter> devtools_session_;
	uint64_t devtools_generation_ = 0;
	std::unique_ptr<TabCaptureOperation> active_capture_;
	uint64_t capture_generation_ = 0;
	std::set<uint64_t> pending_crash_cancelled_captures_;
	base::CallbackListSubscription zoom_subscription_;
	base::WeakPtrFactory<Tab> weak_{this};
};

class OmnibarSession final : public AutocompleteController::Observer {
public:
	OmnibarSession(ri_handle id, ri_handle profile, Profile *native_profile,
				   ri_omnibar_callback callback, void *context);
	~OmnibarSession() override;

	void BeginQuery();
	void Cancel();
	void OnResultChanged(AutocompleteController *, bool) override;

	ri_handle id;
	ri_handle profile;
	ri_handle active_tab = 0;
	uint64_t epoch = 0;
	uint64_t request = 0;
	uint64_t next_generation = 0;
	std::u16string text;
	ri_omnibar_callback callback;
	raw_ptr<void> context;
	std::unique_ptr<AutocompleteController> controller;
	std::map<uint64_t, std::shared_ptr<std::vector<AutocompleteMatch>>> snapshots;
	base::WeakPtrFactory<OmnibarSession> weak{this};
};

class FaviconSession final {
public:
	FaviconSession(ri_handle id, ri_handle profile, Profile *native_profile,
				   ri_favicon_callback callback, void *context);
	~FaviconSession();

	void Query(uint64_t request, const GURL &page_url);
	void Cancel();
	ri_handle profile_handle() const { return profile; }

private:
	void OnFavicon(uint64_t request_epoch, uint64_t request, std::string page_url,
				   const favicon_base::FaviconImageResult &result);
	void Deliver(uint64_t request_epoch, uint64_t request, std::string page_url,
				 std::string icon_url, std::vector<uint8_t> png);

	ri_handle id;
	ri_handle profile;
	uint64_t epoch = 0;
	ri_favicon_callback callback;
	raw_ptr<void> context;
	raw_ptr<favicon::FaviconService> service;
	base::CancelableTaskTracker tracker;
	base::WeakPtrFactory<FaviconSession> weak{this};
};

class HistorySession final {
public:
	HistorySession(ri_handle id, ri_handle profile, Profile *native_profile,
				   ri_history_callback callback, void *context);
	~HistorySession();

	void Query(uint64_t request, const std::string &query_utf8, int64_t end_time_us,
			   uint32_t max_count);
	void Cancel();
	ri_handle profile_handle() const { return profile_; }

private:
	struct OwnedEntry {
		std::string url;
		std::string title;
		int64_t visit_time_us = 0;
		int32_t visit_count = 0;
	};

	void OnHistoryResults(uint64_t request_epoch, uint64_t request, std::string query_utf8,
						  int64_t requested_end_time_us, uint32_t effective_max_count,
						  history::QueryResults results);
	void OnBoundaryHistoryResults(uint64_t request_epoch, uint64_t request,
								  std::vector<OwnedEntry> base_entries, int64_t boundary_time_us,
								  history::QueryResults boundary_results);
	void Deliver(uint64_t request_epoch, uint64_t request, std::vector<OwnedEntry> entries,
				 int64_t next_end_time_us, bool has_more);

	ri_handle id_;
	ri_handle profile_;
	uint64_t epoch_ = 0;
	ri_history_callback callback_;
	raw_ptr<void> context_;
	raw_ptr<history::HistoryService> service_;
	base::CancelableTaskTracker tracker_;
	base::WeakPtrFactory<HistorySession> weak_{this};
};

class ProfileDownloadObserver final : public content::DownloadManager::Observer,
									  public download::DownloadItem::Observer {
public:
	ProfileDownloadObserver(ri_handle profile_handle, content::DownloadManager *manager);
	~ProfileDownloadObserver() override;

	void OnDownloadCreated(content::DownloadManager *, download::DownloadItem *item) override;
	void OnDownloadUpdated(download::DownloadItem *item) override;
	void OnDownloadDestroyed(download::DownloadItem *item) override;
	void ManagerGoingDown(content::DownloadManager *manager) override;

private:
	void DetachAll();
	void EmitDownload(uint64_t dl_id, const download::DownloadItem *item);

	ri_handle profile_handle_ = 0;
	raw_ptr<content::DownloadManager> manager_ = nullptr;
	std::map<download::DownloadItem *, uint64_t> item_to_id_;
};

// Shared helpers
std::vector<uint8_t> EncodeFaviconPNG(const gfx::Image &image);
const ri_context_menu_item *
MarshalDynamicMenuItems(const std::vector<DynamicContextMenuItem> &items,
						std::deque<std::vector<ri_context_menu_item>> &storage);
ri_status ExecuteEditCommandOnContents(content::WebContents *contents, const char *command,
									   bool allow_print);
void InstallSdkPermissionPromptFactory(content::WebContents *contents, ri_handle profile,
									   ri_handle tab);
Tab *AdoptExternalTab(ri_handle profile_id, std::unique_ptr<content::WebContents> contents,
					  const GURL &url, WindowOpenDisposition disposition, ri_handle opener_tab = 0,
					  SdkBrowserHost *target_host = nullptr);

// Engine / profile C API handlers
ri_status Info(ri_sdk_info *info);
ri_status SetCallback(ri_event_callback callback, void *context);
ri_status SetDockMenuCallback(ri_dock_menu_callback callback, void *context);
ri_status OpenProfile(const char *key, ri_handle *out);
ri_status CloseProfile(ri_handle id);
ri_status ProfileDeleteData(const char *profile_key);
ri_status Quit();

// Headless browser window host C API handlers
ri_status WindowRegister(ri_handle profile, void *native_window, ri_handle *out_window);
ri_status WindowUnregister(ri_handle window);
ri_status WindowSetActive(ri_handle window, int active);
ri_status WindowSyncTabs(ri_handle window, const ri_handle *tabs, size_t tab_count,
						 ri_handle active_tab);

// Tab C API handlers
ri_status CreateTab(ri_handle profile, const char *url, ri_handle *out);
ri_status CloseTab(ri_handle id);
ri_status Attach(ri_handle id, void *parent);
ri_status Detach(ri_handle tab);
ri_status Visible(ri_handle id, int visible);
ri_status Focus(ri_handle id);
ri_status TabResignFocus(ri_handle id);
ri_status Navigate(ri_handle id, const char *url);
ri_status Back(ri_handle id);
ri_status Forward(ri_handle id);
ri_status ReloadV2(ri_handle id, int ignore_cache);
ri_status TabStop(ri_handle id);
ri_status TabSetMuted(ri_handle id, int muted);
ri_status TabIsMuted(ri_handle id, int *muted);
ri_status TabRespondNavigationPolicy(uint64_t request_id, ri_navigation_policy_decision decision);
ri_status TabFind(ri_handle id, const char *query, int forward, int match_case, int find_next);
ri_status TabStopFind(ri_handle id, int clear_selection);
ri_status TabExecuteEditCommand(ri_handle tab_id, const char *command);
ri_status TabSetZoom(ri_handle id, double factor);
ri_status TabGetZoom(ri_handle id, double *factor);
ri_status TabShowDevTools(ri_handle id, int detached);
ri_status TabCloseDevTools(ri_handle id);
ri_status TabInspectElementAt(ri_handle id, int x, int y);
ri_status TabIsDevToolsOpen(ri_handle id, int *is_open);
ri_status TabDevToolsAction(ri_handle id, ri_devtools_action action);
ri_status TabGetDevToolsState(ri_handle id, ri_devtools_state *out_state);
ri_status TabAttachDevTools(ri_handle id, void *parent_view);
ri_status TabSetDevToolsVisible(ri_handle id, int visible);
ri_status TabFocusDevTools(ri_handle id);
ri_status TabDevToolsSetDockSide(ri_handle id, ri_devtools_dock_side dock_side);
ri_status TabDevToolsExecuteEditCommand(ri_handle id, const char *command);
ri_status TabCapturePage(ri_handle id, uint64_t request_id, const ri_capture_options *options,
						 ri_capture_callback callback, void *context);
ri_status TabCancelCapture(ri_handle id, uint64_t request_id);
ri_status TabExitFullscreen(ri_handle id);
ri_status TabGetThemeColor(ri_handle id, ri_theme_color *out_color);
ri_status TabGetSecurityInfo(ri_handle id, ri_security_info_callback callback, void *context);
ri_status TabGetNavigationStack(ri_handle id, ri_navigation_stack_callback callback, void *context);
ri_status TabGoToNavigationIndex(ri_handle id, int32_t index);
ri_status TabWaitForRenderer(ri_handle id);
ri_status TabIsFocusedElementEditable(ri_handle id, int *is_editable);
ri_status Evaluate(ri_handle id, uint64_t request, const char *script);

// Context menu C API handlers
ri_status TabContextMenuExecute(ri_handle tab_id, uint64_t request_id,
								ri_context_menu_action action, int32_t dynamic_command_id,
								ri_handle *out_tab);
ri_status TabContextMenuDismiss(ri_handle tab_id, uint64_t request_id);

// Permissions, site data, and history C API handlers
ri_status TabRespondPermission(uint64_t request_id, ri_permission_decision decision);
ri_status ProfileGetSitePermission(ri_handle profile, const char *origin, ri_permission_type type,
								   ri_site_permission_setting *out_setting);
ri_status ProfileSetSitePermission(ri_handle profile, const char *origin, ri_permission_type type,
								   ri_site_permission_setting setting);
ri_status ProfileClearSiteData(ri_handle profile, const char *origin);
ri_status ProfileClearSiteCache(ri_handle profile, const char *origin);
ri_status ProfileClearSiteCookies(ri_handle profile, const char *origin);
ri_status ProfileDeleteHistoryURL(ri_handle profile, const char *url);
ri_status ProfileClearHistory(ri_handle profile);

// Public Suffix List C API handler
ri_status UrlSameRegistrableDomain(const char *url_a, const char *url_b, int *same_site);

// Downloads C API handlers
ri_status DownloadCancel(uint64_t download_id);
ri_status DownloadPause(uint64_t download_id);
ri_status DownloadResume(uint64_t download_id);
ri_status ProfileGetDownloadPrefs(ri_handle profile, char *dir_buffer, size_t dir_buffer_size,
								  size_t *out_dir_len, int32_t *out_prompt_for_download);
ri_status ProfileSetDownloadPrefs(ri_handle profile, const char *download_dir,
								  int32_t prompt_for_download);

// HTTP Auth, JS Dialogs, BeforeUnload, Color Chooser, PiP, and Save Page C API handlers
ri_status TabRespondAuth(uint64_t request_id, int32_t accept, const char *username,
						 const char *password);
ri_status TabRespondJsDialog(uint64_t request_id, int32_t accept, const char *prompt_text);
ri_status TabNeedBeforeUnload(ri_handle tab, int32_t *out_needed);
ri_status TabDispatchBeforeUnload(ri_handle tab, int32_t auto_cancel);
ri_status TabRespondColorChooser(uint64_t request_id, int32_t accept, uint8_t r, uint8_t g,
								 uint8_t b, uint8_t a);
ri_status TabIsPictureInPicture(ri_handle tab, int32_t *out_is_pip);
ri_status TabExitPictureInPicture(ri_handle tab);
ri_status TabSavePage(ri_handle tab, const char *main_file_path, const char *resources_dir,
					  ri_save_page_type save_type);
void CancelAllPendingJsDialogs();
void CancelJsDialogsForContents(content::WebContents *contents, bool reset_state);

// Password save/update and autofill address/card prompt bridge
class SdkAutofillBubbleHandler;
struct SdkAutofillBubbleHandlerDeleter;
std::unique_ptr<SdkAutofillBubbleHandler, SdkAutofillBubbleHandlerDeleter>
CreateSdkAutofillBubbleHandler(ui::UnownedUserDataHost &unowned_user_data_host);
autofill::AutofillBubbleHandler *GetSdkAutofillBubbleHandlerPtr(SdkAutofillBubbleHandler *handler);
bool HasPendingPasswordPrompt(uint64_t request_id);
bool HasPendingAutofillPrompt(uint64_t request_id);
void CancelPendingPasswordPromptsForTab(ri_handle tab_id);
void CancelPendingPasswordPromptsForProfile(ri_handle profile_id);
void CancelAllPendingPasswordPrompts();
void CancelPendingAutofillPromptsForTab(ri_handle tab_id);
void CancelPendingAutofillPromptsForProfile(ri_handle profile_id);
void CancelAllPendingAutofillPrompts();
ri_status TabRespondPasswordPrompt(uint64_t request_id, ri_password_prompt_decision decision,
								   const char *edited_username);
ri_status TabRespondAutofillPrompt(uint64_t request_id, ri_autofill_prompt_decision decision);

// Omnibar C API handlers
ri_status OmnibarOpen(ri_handle profile, ri_omnibar_callback callback, void *context,
					  ri_handle *out);
ri_status OmnibarClose(ri_handle id);
ri_status OmnibarCancel(ri_handle id);
ri_status OmnibarQuery(ri_handle id, uint64_t request, const char *text, size_t cursor,
					   ri_handle active);
ri_status OmnibarAccept(ri_handle id, uint64_t generation, uint64_t candidate, ri_handle target,
						ri_handle *out);

// Favicon C API handlers
ri_status FaviconOpen(ri_handle profile, ri_favicon_callback callback, void *context,
					  ri_handle *out);
ri_status FaviconClose(ri_handle id);
ri_status FaviconCancel(ri_handle id);
ri_status FaviconQuery(ri_handle id, uint64_t request, const char *page_url);

// History session C API handlers
ri_status HistoryOpen(ri_handle profile, ri_history_callback callback, void *context,
					  ri_handle *out);
ri_status HistoryClose(ri_handle id);
ri_status HistoryQuery(ri_handle id, uint64_t request, const char *query, int64_t end_time_us,
					   uint32_t max_count);
ri_status HistoryCancel(ri_handle id);

// Extension runtime internal lifecycle & integration helpers
class SdkExtensionKeybindingRegistry;
struct SdkExtensionKeybindingRegistryDeleter;

std::unique_ptr<ProfileExtensionObserver, ProfileExtensionObserverDeleter>
CreateProfileExtensionObserver(ri_handle profile_handle, Profile *profile);
std::unique_ptr<SdkExtensionKeybindingRegistry, SdkExtensionKeybindingRegistryDeleter>
CreateSdkExtensionKeybindingRegistry(Profile *profile, TabListInterface *tab_list);

void CloseExtensionPopupsForTab(ri_handle tab_id);
void CloseExtensionPopupsForHost(SdkBrowserHost *host);
void ShutdownExtensionsForProfile(ri_handle profile_id);
void ShutdownAllExtensions();
void CancelAllPendingExtensionPrompts();
void CancelPendingExtensionPromptsForProfile(ri_handle profile_id);
void CancelPendingExtensionPromptsForTab(ri_handle tab_id);
void CancelReloadPagePromptsForTab(ri_handle tab_id);
bool HasPendingExtensionPrompt(uint64_t request_id);

bool DispatchSdkExtensionAccelerator(SdkExtensionKeybindingRegistry *registry, int32_t key_code,
									 uint32_t modifiers);
bool DispatchSdkExtensionNamedCommand(SdkExtensionKeybindingRegistry *registry,
									  const std::string &extension_id,
									  const std::string &command_name);

struct PageExtensionContextMenuResult {
	std::vector<DynamicContextMenuItem> items;
	std::function<bool(int32_t, ri_handle *)> executor;
};

PageExtensionContextMenuResult
PopulatePageExtensionContextMenu(content::WebContents *contents, content::RenderFrameHost *rfh,
								 const content::ContextMenuParams &params);

ri_handle OpenDevToolsTabForAgentHost(Profile *profile,
									  scoped_refptr<content::DevToolsAgentHost> agent_host,
									  bool is_worker);

// Extension C API handlers
ri_status ProfileListExtensions(ri_handle profile, ri_handle tab,
								ri_extension_list_callback callback, void *context);
ri_status ProfileSetExtensionPinned(ri_handle profile, const char *extension_id, int pinned);
ri_status ProfileMovePinnedExtension(ri_handle profile, const char *extension_id,
									 size_t target_index);
ri_status ProfileSetExtensionEnabled(ri_handle profile, const char *extension_id, int enabled);
ri_status ProfileUninstallExtension(ri_handle profile, const char *extension_id, int show_prompt);
ri_status ProfileInstallUnpackedExtension(ri_handle profile, const char *directory_path);
ri_status ProfileInstallCrxExtension(ri_handle profile, const char *crx_path);
ri_status TabInvokeExtensionAction(ri_handle tab, const char *extension_id, ri_handle *out_popup);
ri_status ExtensionPopupAttach(ri_handle popup, void *parent_view);
ri_status ExtensionPopupDetach(ri_handle popup);
ri_status ExtensionPopupFocus(ri_handle popup);
ri_status ExtensionPopupClose(ri_handle popup);
ri_status ExtensionPopupInspect(ri_handle popup);
ri_status TabQueryExtensionActionMenu(ri_handle tab, const char *extension_id,
									  ri_extension_action_menu_callback callback, void *context);
ri_status ExtensionActionMenuExecute(uint64_t request_id, int32_t command_id);
ri_status ExtensionActionMenuDismiss(uint64_t request_id);
ri_status ExtensionRespondPrompt(uint64_t request_id, ri_extension_prompt_decision decision);
ri_status ProfileListExtensionCommands(ri_handle profile,
									   ri_extension_command_list_callback callback, void *context);
ri_status ProfileDispatchExtensionCommand(ri_handle profile, ri_handle window,
										  const char *extension_id, const char *command_name);
ri_status ProfileDispatchExtensionAccelerator(ri_handle profile, ri_handle window, int32_t key_code,
											  uint32_t modifiers, int *out_handled);

// Browser import lifecycle & C API handlers
struct PendingImportCancellation {
	ri_handle profile = 0;
	uint64_t request_id = 0;
	ri_import_callback callback = nullptr;
	raw_ptr<void> context = nullptr;
};
std::vector<PendingImportCancellation> ShutdownImportsForProfile(ri_handle profile_id);
std::vector<PendingImportCancellation> ShutdownAllImports();
void DeliverCancelledImports(std::vector<PendingImportCancellation> cancelled);
ri_status ProfileImportHistory(ri_handle profile, uint64_t request_id,
							   const ri_import_history_entry *entries, size_t count,
							   ri_import_callback callback, void *context);
ri_status ProfileImportFavicons(ri_handle profile, uint64_t request_id,
								const ri_import_favicon_entry *entries, size_t count,
								ri_import_callback callback, void *context);
ri_status ProfileImportExtensions(ri_handle profile, uint64_t request_id,
								  const ri_import_extension_entry *entries, size_t count,
								  ri_import_callback callback, void *context);
ri_status ProfileImportPasswords(ri_handle profile, uint64_t request_id,
								 const ri_import_password_entry *entries, size_t count,
								 ri_import_callback callback, void *context);
ri_status ProfileImportCookies(ri_handle profile, uint64_t request_id,
							   const ri_import_cookie_entry *entries, size_t count,
							   ri_import_callback callback, void *context);
ri_status ProfileImportSearchEngines(ri_handle profile, uint64_t request_id,
									 const ri_import_search_engine_entry *entries, size_t count,
									 ri_import_callback callback, void *context);
ri_status ProfileImportAutofill(ri_handle profile, uint64_t request_id,
								const ri_import_autofill_address *addresses, size_t address_count,
								const ri_import_autofill_card *cards, size_t card_count,
								ri_import_callback callback, void *context);

} // namespace riarc::sdk

#endif // RIARC_SDK_CHROMIUM_RI_SDK_INTERNAL_H_
