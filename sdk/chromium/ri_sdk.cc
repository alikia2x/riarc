#include "base/callback_list.h"
#include "base/containers/span.h"
#include "base/files/file_path.h"
#include "base/functional/bind.h"
#include "base/json/json_writer.h"
#include "base/memory/raw_ptr.h"
#include "base/memory/raw_ref.h"
#include "base/memory/weak_ptr.h"
#include "base/no_destructor.h"
#include "base/process/kill.h"
#include "base/strings/string_util.h"
#include "base/strings/utf_string_conversions.h"
#include "base/task/cancelable_task_tracker.h"
#include "base/task/single_thread_task_runner.h"
#include "base/values.h"
#include "base/version_info/version_info.h"
#include "chrome/browser/autocomplete/chrome_autocomplete_provider_client.h"
#include "chrome/browser/browser_process.h"
#include "chrome/browser/content_settings/host_content_settings_map_factory.h"
#include "chrome/browser/devtools/devtools_window.h"
#include "chrome/browser/favicon/favicon_service_factory.h"
#include "chrome/browser/favicon/favicon_utils.h"
#include "chrome/browser/history/history_tab_helper.h"
#include "chrome/browser/lifetime/application_lifetime.h"
#include "chrome/browser/media/webrtc/media_capture_devices_dispatcher.h"
#include "chrome/browser/printing/print_view_manager_common.h"
#include "chrome/browser/printing/printing_init.h"
#include "chrome/browser/profiles/keep_alive/profile_keep_alive_types.h"
#include "chrome/browser/profiles/keep_alive/scoped_profile_keep_alive.h"
#include "chrome/browser/profiles/profile.h"
#include "chrome/browser/profiles/profile_manager.h"
#include "chrome/browser/search_engines/template_url_service_factory.h"
#include "chrome/browser/ui/omnibox/chrome_omnibox_client.h"
#include "components/content_settings/core/browser/host_content_settings_map.h"
#include "components/content_settings/core/common/content_settings.h"
#include "components/content_settings/core/common/content_settings_types.h"
#include "components/download/public/common/download_item.h"
#include "components/favicon/content/content_favicon_driver.h"
#include "components/favicon/core/favicon_driver_observer.h"
#include "components/favicon/core/favicon_service.h"
#include "components/input/native_web_keyboard_event.h"
#include "components/omnibox/browser/autocomplete_controller.h"
#include "components/omnibox/browser/autocomplete_input.h"
#include "components/search_engines/template_url.h"
#include "components/search_engines/template_url_service.h"
#include "components/shared_highlighting/core/common/disabled_sites.h"
#include "components/shared_highlighting/core/common/fragment_directives_utils.h"
#include "components/shared_highlighting/core/common/shared_highlighting_metrics.h"
#include "content/public/browser/browser_thread.h"
#include "content/public/browser/context_menu_params.h"
#include "content/public/browser/download_item_utils.h"
#include "content/public/browser/download_manager.h"
#include "content/public/browser/favicon_status.h"
#include "content/public/browser/host_zoom_map.h"
#include "content/public/browser/keyboard_event_processing_result.h"
#include "content/public/browser/media_stream_request.h"
#include "content/public/browser/navigation_controller.h"
#include "content/public/browser/navigation_entry.h"
#include "content/public/browser/navigation_handle.h"
#include "content/public/browser/navigation_throttle.h"
#include "content/public/browser/navigation_throttle_registry.h"
#include "content/public/browser/page_navigator.h"
#include "content/public/browser/render_frame_host.h"
#include "content/public/browser/web_contents.h"
#include "content/public/browser/web_contents_delegate.h"
#include "content/public/browser/web_contents_observer.h"
#include "content/public/common/isolated_world_ids.h"
#include "content/public/common/referrer.h"
#include "content/public/common/stop_find_action.h"
#include "content/public/common/url_constants.h"
#include "mojo/public/cpp/bindings/remote.h"
#include "printing/buildflags/buildflags.h"
#include "riarc/sdk/chromium/ri_application_events.h"
#include "riarc/sdk/chromium/ri_chrome_main_extra_parts.h"
#include "riarc/sdk/chromium/ri_platform.h"
#include "riarc/sdk/include/riarc.h"
#include "services/network/public/cpp/resource_request_body.h"
#include "services/service_manager/public/cpp/interface_provider.h"
#include "third_party/blink/public/common/context_menu_data/edit_flags.h"
#include "third_party/blink/public/common/page/page_zoom.h"
#include "third_party/blink/public/mojom/context_menu/context_menu.mojom-shared.h"
#include "third_party/blink/public/mojom/frame/find_in_page.mojom.h"
#include "third_party/blink/public/mojom/link_to_text/link_to_text.mojom.h"
#include "third_party/blink/public/mojom/mediastream/media_stream.mojom.h"
#include "ui/base/page_transition_types.h"
#include "ui/base/window_open_disposition.h"
#include "ui/gfx/codec/png_codec.h"
#include "ui/gfx/image/image.h"
#include "ui/gfx/image/image_skia.h"
#include "ui/gfx/image/image_skia_rep.h"
#include "url/gurl.h"
#include <algorithm>
#include <cmath>
#include <deque>
#include <functional>
#include <limits>
#include <map>
#include <memory>
#include <optional>
#include <set>
#include <string>
#include <string_view>
#include <utility>
#include <vector>

namespace riarc {
namespace {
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
	ri_handle profile = 0, tab = 0, related = 0;
	uint64_t request = 0;
	int code = 0;
	std::string text, url;
	std::vector<uint8_t> favicon_png;
	uint64_t document_epoch = 0;
	int32_t boolean_flag = 0;
	std::optional<ri_context_menu_data> context_menu_data;
	std::string context_menu_link_url;
	std::string context_menu_src_url;
	std::string context_menu_selection;
	std::string context_menu_search_provider;
	std::vector<DynamicContextMenuItem> context_menu_dynamic_items;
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
};
const ri_context_menu_item *
MarshalDynamicMenuItems(const std::vector<DynamicContextMenuItem> &items,
						std::deque<std::vector<ri_context_menu_item>> &storage) {
	if (items.empty())
		return nullptr;
	auto &out = storage.emplace_back();
	out.reserve(items.size());
	for (const auto &item : items) {
		ri_context_menu_item c_item{};
		c_item.command_id = item.command_id;
		c_item.type = item.type;
		c_item.label = item.label.c_str();
		c_item.enabled = item.enabled ? 1 : 0;
		c_item.checked = item.checked ? 1 : 0;
		c_item.icon_png = item.icon_png.empty() ? nullptr : item.icon_png.data();
		c_item.icon_png_size = item.icon_png.size();
		c_item.children = MarshalDynamicMenuItems(item.children, storage);
		c_item.child_count = item.children.size();
		out.push_back(c_item);
	}
	return out.data();
}
class ProfileDownloadObserver;
struct ProfileLease {
	std::string key;
	std::unique_ptr<ScopedProfileKeepAlive> keep_alive;
	// Clear this non-owning reference before releasing the lease, which can
	// destroy the Profile allocation owned by ProfileManager.
	raw_ptr<Profile> profile = nullptr;
	std::unique_ptr<ProfileDownloadObserver> download_observer;
};
struct PendingPermissionRequest {
	ri_handle profile = 0;
	ri_handle tab = 0;
	content::MediaStreamRequest request;
	content::MediaResponseCallback callback;
	std::deque<ri_permission_type> remaining_types;
	std::vector<ri_permission_type> persist_types;
	std::vector<ri_permission_type> allow_once_types;
	std::string origin_spec;
};
class FaviconSession;
class OmnibarSession;
class RiNavigationPolicyThrottle;
class Tab;
class Engine {
public:
	static Engine &Get();
	ri_handle Next() { return ++next_; } // No ID is ever reused in this process.
	void Emit(PendingEvent event);
	std::map<ri_handle, std::unique_ptr<FaviconSession>> favicons;
	std::map<ri_handle, std::unique_ptr<OmnibarSession>> omnibars;
	std::map<ri_handle, ProfileLease> profiles;
	std::map<ri_handle, std::unique_ptr<Tab>> tabs;
	std::map<uint64_t, raw_ptr<download::DownloadItem>> downloads;
	std::map<uint64_t, PendingPermissionRequest> pending_permissions;
	std::map<uint64_t, base::WeakPtr<RiNavigationPolicyThrottle>> pending_navigation_policies;
	ri_event_callback callback = nullptr;
	raw_ptr<void> context = nullptr;
	uint64_t callback_epoch = 0;

private:
	friend class base::NoDestructor<Engine>;
	Engine();
	~Engine();
	ri_handle next_ = 0;
};
ri_status UI() {
	return content::BrowserThread::CurrentlyOn(content::BrowserThread::UI) &&
				   platform::IsMainUIThread()
			   ? RI_OK
			   : RI_WRONG_THREAD;
}
std::vector<uint8_t> EncodeFaviconPNG(const gfx::Image &image) {
	if (image.IsEmpty() || !image.ToImageSkia())
		return {};
	auto rep = image.ToImageSkia()->GetRepresentation(2.0f);
	if (rep.is_null())
		rep = image.ToImageSkia()->GetRepresentation(1.0f);
	if (rep.is_null())
		return {};
	auto png = gfx::PNGCodec::EncodeBGRASkBitmap(rep.GetBitmap(), false);
	return png ? std::move(*png) : std::vector<uint8_t>();
}
std::optional<ContentSettingsType> MediaContentSettingType(ri_permission_type type) {
	switch (type) {
	case RI_PERMISSION_AUDIO_CAPTURE:
		return ContentSettingsType::MEDIASTREAM_MIC;
	case RI_PERMISSION_VIDEO_CAPTURE:
		return ContentSettingsType::MEDIASTREAM_CAMERA;
	default:
		return std::nullopt;
	}
}
void GrantMediaAccess(content::WebContents *contents, const content::MediaStreamRequest &request,
					  content::MediaResponseCallback callback,
					  const std::vector<ri_permission_type> &persist_types,
					  const std::vector<ri_permission_type> &allow_once_types) {
	HostContentSettingsMap *settings_map = nullptr;
	std::vector<std::pair<ContentSettingsType, ContentSetting>> restore_settings;
	if (auto *profile_ptr = Profile::FromBrowserContext(contents->GetBrowserContext()))
		settings_map = HostContentSettingsMapFactory::GetForProfile(profile_ptr);
	if (settings_map && request.security_origin.is_valid()) {
		for (ri_permission_type type : persist_types) {
			if (auto cs_type = MediaContentSettingType(type)) {
				settings_map->SetContentSettingDefaultScope(request.security_origin,
															request.security_origin, *cs_type,
															CONTENT_SETTING_ALLOW);
			}
		}
		for (ri_permission_type type : allow_once_types) {
			if (auto cs_type = MediaContentSettingType(type)) {
				const ContentSetting prev = settings_map->GetContentSetting(
					request.security_origin, request.security_origin, *cs_type);
				restore_settings.emplace_back(*cs_type, prev);
				settings_map->SetContentSettingDefaultScope(request.security_origin,
															request.security_origin, *cs_type,
															CONTENT_SETTING_ALLOW);
			}
		}
	}
	MediaCaptureDevicesDispatcher::GetInstance()->ProcessMediaAccessRequest(
		contents, request, std::move(callback), nullptr);
	if (settings_map && request.security_origin.is_valid()) {
		for (const auto &[cs_type, prev] : restore_settings) {
			const ContentSetting restore =
				(prev == CONTENT_SETTING_ASK) ? CONTENT_SETTING_DEFAULT : prev;
			settings_map->SetContentSettingDefaultScope(request.security_origin,
														request.security_origin, cs_type, restore);
		}
	}
}
int PopupDispositionCode(WindowOpenDisposition disposition) {
	switch (disposition) {
	case WindowOpenDisposition::NEW_BACKGROUND_TAB:
		return 1;
	case WindowOpenDisposition::NEW_POPUP:
		return 2;
	case WindowOpenDisposition::NEW_WINDOW:
		return 3;
	default:
		return 0;
	}
}
class SdkNavigationThrottleRegistry final : public content::NavigationThrottleRegistry {
public:
	explicit SdkNavigationThrottleRegistry(content::NavigationHandle &handle) : handle_(&handle) {}
	~SdkNavigationThrottleRegistry() override = default;

	void DetachHandle() { handle_ = nullptr; }

	content::NavigationHandle &GetNavigationHandle() override { return *handle_; }
	void AddThrottle(std::unique_ptr<content::NavigationThrottle> throttle) override {
		if (handle_)
			handle_->RegisterThrottleForTesting(std::move(throttle));
	}
	bool HasThrottle(const std::string &) override { return false; }
	bool EraseThrottleForTesting(const std::string &) override { return false; }

private:
	raw_ptr<content::NavigationHandle> handle_ = nullptr;
};
class RiNavigationPolicyThrottle final : public content::NavigationThrottle {
public:
	RiNavigationPolicyThrottle(content::NavigationThrottleRegistry &registry, ri_handle profile_id,
							   ri_handle tab_id, std::string tab_visible_url)
		: content::NavigationThrottle(registry), profile_id_(profile_id), tab_id_(tab_id),
		  tab_visible_url_(std::move(tab_visible_url)) {}
	~RiNavigationPolicyThrottle() override { CancelRegistration(); }

	ThrottleCheckResult WillStartRequest() override {
		auto &e = Engine::Get();
		if (!e.callback)
			return PROCEED;
		request_id_ = e.Next();
		e.pending_navigation_policies.emplace(request_id_, weak_.GetWeakPtr());
		PendingEvent event{RI_NAVIGATION_POLICY_REQUESTED,
						   profile_id_,
						   tab_id_,
						   0,
						   request_id_,
						   0,
						   tab_visible_url_,
						   navigation_handle()->GetURL().spec()};
		e.Emit(std::move(event));
		return DEFER;
	}

	const char *GetNameForLogging() override { return "RiNavigationPolicyThrottle"; }

	ri_handle tab_id() const { return tab_id_; }

	void Resolve(ri_navigation_policy_decision decision) {
		request_id_ = 0;
		if (decision == RI_NAV_DECISION_ALLOW)
			Resume();
		else
			CancelDeferredNavigation(CANCEL_AND_IGNORE);
	}

	void CancelDeferred() {
		request_id_ = 0;
		CancelDeferredNavigation(CANCEL_AND_IGNORE);
	}

	void ClearPendingRequestId() { request_id_ = 0; }

private:
	void CancelRegistration() {
		if (request_id_ != 0) {
			Engine::Get().pending_navigation_policies.erase(request_id_);
			request_id_ = 0;
		}
	}

	ri_handle profile_id_ = 0;
	ri_handle tab_id_ = 0;
	std::string tab_visible_url_;
	uint64_t request_id_ = 0;
	base::WeakPtrFactory<RiNavigationPolicyThrottle> weak_{this};
};
class Tab final : public content::WebContentsObserver,
				  public content::WebContentsDelegate,
				  public favicon::FaviconDriverObserver {
public:
	Tab(ri_handle id, ri_handle profile, std::unique_ptr<content::WebContents> contents)
		: content::WebContentsObserver(contents.get()), id_(id), profile_(profile),
		  contents_(std::move(contents)) {
		contents_->SetDelegate(this);
		HistoryTabHelper::CreateForWebContents(contents_.get());
#if BUILDFLAG(ENABLE_PRINTING)
		printing::InitializePrintingForWebContents(contents_.get());
#endif
		favicon::CreateContentFaviconDriverForWebContents(contents_.get());
		auto *driver = favicon::ContentFaviconDriver::FromWebContents(contents_.get());
		driver->AddObserver(this);
		last_zoom_factor_ =
			blink::ZoomLevelToZoomFactor(content::HostZoomMap::GetZoomLevel(contents_.get()));
		if (auto *zoom_map = content::HostZoomMap::GetForWebContents(contents_.get())) {
			zoom_subscription_ = zoom_map->AddZoomLevelChangedCallback(
				base::BindRepeating(&Tab::OnZoomLevelChanged, weak_.GetWeakPtr()));
		}
	}
	~Tab() override {
		CancelActiveContextMenu();
		CancelPendingPermissions();
		CancelPendingNavigationPolicies();
		zoom_subscription_ = {};
		weak_.InvalidateWeakPtrs();
		favicon::ContentFaviconDriver::FromWebContents(contents_.get())->RemoveObserver(this);
		contents_->SetDelegate(nullptr);
		platform::DetachWebContentsView(contents_.get());
		Observe(nullptr);
		for (auto &entry : navigation_registries_)
			entry.second->DetachHandle();
	}
	content::WebContents *contents() { return contents_.get(); }
	ri_handle profile() const { return profile_; }
	uint64_t document_epoch() const { return document_epoch_; }
	void PublishCurrentFavicon() {
		auto *driver = favicon::ContentFaviconDriver::FromWebContents(contents_.get());
		auto *entry = contents_->GetController().GetLastCommittedEntry();
		if (driver->FaviconIsValid() && entry)
			PublishFavicon(entry->GetFavicon().url, driver->GetFavicon());
	}
	void OnFaviconUpdated(favicon::FaviconDriver *driver, NotificationIconType type,
						  const GURL &url, bool, const gfx::Image &image) override {
		if (type == NON_TOUCH_16_DIP && driver->GetActiveURL() == contents_->GetVisibleURL())
			PublishFavicon(url, image);
	}
	void PublishFavicon(const GURL &url, const gfx::Image &image) {
		PendingEvent event{RI_FAVICON_CHANGED, profile_, id_, 0, 0, RI_OK, {}, url.spec()};
		event.document_epoch = document_epoch_;
		event.favicon_png = EncodeFaviconPNG(image);
		Engine::Get().Emit(std::move(event));
	}
	void Event(ri_event_type type, int code = 0, std::string text = {}, uint64_t request = 0,
			   ri_handle related = 0) {
		Engine::Get().Emit({type, profile_, id_, related, request, code, std::move(text),
							contents_->GetVisibleURL().spec()});
	}
	void EmitPopupCreated(ri_handle child_id, const GURL &url, WindowOpenDisposition disposition) {
		PendingEvent event{
			RI_POPUP_CREATED, profile_, id_, child_id, 0, PopupDispositionCode(disposition), {},
			url.spec()};
		event.boolean_flag = (disposition == WindowOpenDisposition::NEW_BACKGROUND_TAB) ? 1 : 0;
		Engine::Get().Emit(std::move(event));
	}
	void DidStartNavigation(content::NavigationHandle *navigation) override {
		if (!navigation->IsInPrimaryMainFrame())
			return;
		CancelActiveContextMenu();
		++document_epoch_;
		last_error_ = 0;
		if (!navigation->IsSameDocument())
			PublishFavicon({}, {});
		Engine::Get().Emit(
			{RI_NAVIGATION_STARTED, profile_, id_, 0, 0, 0, {}, navigation->GetURL().spec()});
		if (navigation->IsSameDocument() || navigation->IsPageActivation())
			return;
		if (navigation->IsRendererInitiated() && navigation->HasUserGesture() &&
			ui::PageTransitionCoreTypeIs(navigation->GetPageTransition(),
										 ui::PAGE_TRANSITION_LINK)) {
			auto registry = std::make_unique<SdkNavigationThrottleRegistry>(*navigation);
			auto throttle = std::make_unique<RiNavigationPolicyThrottle>(
				*registry, profile_, id_, contents_->GetVisibleURL().spec());
			navigation_registries_.insert_or_assign(navigation->GetNavigationId(),
													std::move(registry));
			navigation->RegisterThrottleForTesting(std::move(throttle));
		}
	}
	void PublishNavigationState() {
		auto &controller = contents_->GetController();
		const int flags = (controller.CanGoBack() ? RI_NAV_CAN_GO_BACK : 0) |
						  (controller.CanGoForward() ? RI_NAV_CAN_GO_FORWARD : 0) |
						  (contents_->IsLoading() ? RI_NAV_IS_LOADING : 0);
		Event(RI_NAV_STATE_CHANGED, flags);
	}
	void NavigationStateChanged(content::WebContents *, content::InvalidateTypes) override {
		PublishNavigationState();
	}
	void DidStartLoading() override { PublishNavigationState(); }
	void LoadProgressChanged(double progress) override {
		PendingEvent event{RI_LOAD_PROGRESS_CHANGED,		 profile_, id_, 0, 0, 0, {},
						   contents_->GetVisibleURL().spec()};
		event.progress = progress;
		Engine::Get().Emit(std::move(event));
	}
	void OnZoomLevelChanged(const content::HostZoomMap::ZoomLevelChange &) {
		PublishZoomIfChanged();
	}
	void PublishZoomIfChanged() {
		const double factor =
			blink::ZoomLevelToZoomFactor(content::HostZoomMap::GetZoomLevel(contents_.get()));
		if (!blink::ZoomValuesEqual(factor, last_zoom_factor_)) {
			last_zoom_factor_ = factor;
			PendingEvent event{
				RI_ZOOM_CHANGED, profile_, id_, 0, 0, 0, {}, contents_->GetVisibleURL().spec()};
			event.progress = factor;
			Engine::Get().Emit(std::move(event));
		}
	}
	void NavigateMatch(const content::NavigationController::LoadURLParams &params,
					   const std::u16string &text, const AutocompleteMatch &match) {
		auto navigation = contents_->GetController().LoadURLWithParams(params);
		if (navigation) {
			accepted_navigation_ = navigation->GetNavigationId();
			accepted_text_ = text;
			accepted_match_ = match;
			// Shortcut learning needs match metadata after the query session can
			// close. None of the enabled providers is a zero-suggest provider.
			accepted_match_->provider = nullptr;
			accepted_match_->duplicate_matches.clear();
		}
	}
	void DidFinishNavigation(content::NavigationHandle *navigation) override {
		if (!navigation->IsInPrimaryMainFrame())
			return;
		if (auto it = navigation_registries_.find(navigation->GetNavigationId());
			it != navigation_registries_.end()) {
			it->second->DetachHandle();
			base::SingleThreadTaskRunner::GetCurrentDefault()->DeleteSoon(FROM_HERE,
																		  std::move(it->second));
			navigation_registries_.erase(it);
		}
		if (accepted_match_ && navigation->GetNavigationId() == accepted_navigation_) {
			if (navigation->HasCommitted() && !navigation->IsErrorPage() &&
				navigation->GetNetErrorCode() == 0)
				ChromeOmniboxClient::OnSuccessfulNavigation(
					Profile::FromBrowserContext(contents_->GetBrowserContext()), accepted_text_,
					*accepted_match_);
			accepted_match_.reset();
		}
		last_error_ = navigation->GetNetErrorCode();
		PublishNavigationState();
		PublishZoomIfChanged();
		// Run after ContentFaviconDriver observes the navigation. Same-document
		// navigations and restored entries can retain an icon without another update.
		base::SingleThreadTaskRunner::GetCurrentDefault()->PostTask(
			FROM_HERE, base::BindOnce(
						   [](base::WeakPtr<Tab> tab, uint64_t epoch) {
							   if (tab && tab->document_epoch_ == epoch)
								   tab->PublishCurrentFavicon();
						   },
						   weak_.GetWeakPtr(), document_epoch_));
	}
	void DidStopLoading() override {
		Event(RI_NAVIGATION_FINISHED, last_error_);
		PublishNavigationState();
	}
	void TitleWasSet(content::NavigationEntry *) override {
		Event(RI_TITLE_CHANGED, 0, base::UTF16ToUTF8(contents_->GetTitle()));
	}
	void OnAudioStateChanged(bool audible) override {
		PendingEvent event{RI_AUDIO_STATE_CHANGED,			 profile_, id_, 0, 0, 0, {},
						   contents_->GetVisibleURL().spec()};
		event.boolean_flag = audible ? 1 : 0;
		Engine::Get().Emit(std::move(event));
	}
	void PrimaryMainFrameRenderProcessGone(base::TerminationStatus status) override {
		ri_renderer_exit_reason reason = RI_RENDERER_EXIT_UNKNOWN;
		switch (status) {
		case base::TERMINATION_STATUS_NORMAL_TERMINATION:
			reason = RI_RENDERER_EXIT_NORMAL;
			break;
		case base::TERMINATION_STATUS_ABNORMAL_TERMINATION:
			reason = RI_RENDERER_EXIT_ABNORMAL;
			break;
		case base::TERMINATION_STATUS_PROCESS_CRASHED:
			reason = RI_RENDERER_EXIT_CRASHED;
			break;
		case base::TERMINATION_STATUS_PROCESS_WAS_KILLED:
			reason = RI_RENDERER_EXIT_KILLED;
			break;
		case base::TERMINATION_STATUS_OOM:
		case base::TERMINATION_STATUS_EVICTED_FOR_MEMORY:
			reason = RI_RENDERER_EXIT_OUT_OF_MEMORY;
			break;
		case base::TERMINATION_STATUS_LAUNCH_FAILED:
			reason = RI_RENDERER_EXIT_LAUNCH_FAILED;
			break;
		default:
			break;
		}
		CancelActiveContextMenu();
		CancelPendingPermissions();
		Event(RI_RENDERER_TERMINATED, reason);
	}
	void RenderFrameDeleted(content::RenderFrameHost *render_frame_host) override {
		if (active_context_menu_ &&
			active_context_menu_->rfh_id == render_frame_host->GetGlobalId()) {
			CancelActiveContextMenu();
		}
		CancelPendingPermissions(render_frame_host->GetGlobalId());
	}
	void FindInPage(const char *query, bool forward, bool match_case, bool find_next) {
		if (query[0] == '\0') {
			contents_->StopFinding(content::STOP_FIND_ACTION_CLEAR_SELECTION);
			return;
		}
		if (next_find_request_id_ == std::numeric_limits<int>::max())
			next_find_request_id_ = 1;
		else
			++next_find_request_id_;
		const int req_id = next_find_request_id_;
		auto options = blink::mojom::FindOptions::New();
		options->forward = forward;
		options->match_case = match_case;
		options->new_session = !find_next;
		options->find_match = true;
		contents_->Find(req_id, base::UTF8ToUTF16(query), std::move(options), false);
	}
	void FindReply(content::WebContents *web_contents, int request_id, int number_of_matches,
				   const gfx::Rect &, int active_match_ordinal, bool final_update) override {
		if (web_contents != contents_.get())
			return;
		PendingEvent event{RI_FIND_RESULT,
						   profile_,
						   id_,
						   0,
						   static_cast<uint64_t>(request_id),
						   0,
						   {},
						   contents_->GetVisibleURL().spec()};
		event.find_result = ri_find_data{static_cast<uint64_t>(request_id), number_of_matches,
										 active_match_ordinal, final_update ? 1 : 0};
		Engine::Get().Emit(std::move(event));
	}
	void RequestMediaAccessPermission(content::WebContents *web_contents,
									  const content::MediaStreamRequest &request,
									  content::MediaResponseCallback callback) override {
		if (web_contents != contents_.get()) {
			std::move(callback).Run(blink::mojom::StreamDevicesSet(),
									blink::mojom::MediaStreamRequestResult::INVALID_STATE, nullptr);
			return;
		}
		const bool wants_audio =
			request.audio_type == blink::mojom::MediaStreamType::DEVICE_AUDIO_CAPTURE;
		const bool wants_video =
			request.video_type == blink::mojom::MediaStreamType::DEVICE_VIDEO_CAPTURE;
		if (!wants_audio && !wants_video) {
			MediaCaptureDevicesDispatcher::GetInstance()->ProcessMediaAccessRequest(
				contents_.get(), request, std::move(callback), nullptr);
			return;
		}
		HostContentSettingsMap *settings_map = nullptr;
		if (auto *profile_ptr = Profile::FromBrowserContext(contents_->GetBrowserContext()))
			settings_map = HostContentSettingsMapFactory::GetForProfile(profile_ptr);
		bool audio_allowed = false;
		bool video_allowed = false;
		if (settings_map && request.security_origin.is_valid()) {
			if (wants_audio) {
				const ContentSetting audio_setting = settings_map->GetContentSetting(
					request.security_origin, request.security_origin,
					ContentSettingsType::MEDIASTREAM_MIC);
				if (audio_setting == CONTENT_SETTING_BLOCK) {
					std::move(callback).Run(
						blink::mojom::StreamDevicesSet(),
						blink::mojom::MediaStreamRequestResult::PERMISSION_DENIED, nullptr);
					return;
				}
				audio_allowed = (audio_setting == CONTENT_SETTING_ALLOW);
			}
			if (wants_video) {
				const ContentSetting video_setting = settings_map->GetContentSetting(
					request.security_origin, request.security_origin,
					ContentSettingsType::MEDIASTREAM_CAMERA);
				if (video_setting == CONTENT_SETTING_BLOCK) {
					std::move(callback).Run(
						blink::mojom::StreamDevicesSet(),
						blink::mojom::MediaStreamRequestResult::PERMISSION_DENIED, nullptr);
					return;
				}
				video_allowed = (video_setting == CONTENT_SETTING_ALLOW);
			}
		}
		if ((!wants_audio || audio_allowed) && (!wants_video || video_allowed)) {
			MediaCaptureDevicesDispatcher::GetInstance()->ProcessMediaAccessRequest(
				contents_.get(), request, std::move(callback), nullptr);
			return;
		}
		auto &engine = Engine::Get();
		const std::string origin_spec = request.security_origin.spec();
		PendingPermissionRequest pending{profile_, id_, request, std::move(callback),
										 {},	   {},	{},		 origin_spec};
		if (wants_audio && !audio_allowed)
			pending.remaining_types.push_back(RI_PERMISSION_AUDIO_CAPTURE);
		if (wants_video && !video_allowed)
			pending.remaining_types.push_back(RI_PERMISSION_VIDEO_CAPTURE);
		const uint64_t request_id = engine.Next();
		const ri_permission_type reported_type = pending.remaining_types.front();
		engine.pending_permissions.emplace(request_id, std::move(pending));
		PendingEvent event{RI_PERMISSION_REQUESTED,			profile_, id_,		  0, request_id,
						   static_cast<int>(reported_type), {},		  origin_spec};
		engine.Emit(std::move(event));
	}
	bool CheckMediaAccessPermission(content::RenderFrameHost *render_frame_host,
									const url::Origin &security_origin,
									blink::mojom::MediaStreamType type) override {
		return MediaCaptureDevicesDispatcher::GetInstance()->CheckMediaAccessPermission(
			render_frame_host, security_origin, type);
	}
	void CancelPendingNavigationPolicies() {
		auto &pending = Engine::Get().pending_navigation_policies;
		for (auto it = pending.begin(); it != pending.end();) {
			if (it->second && it->second->tab_id() == id_) {
				it->second->ClearPendingRequestId();
				it = pending.erase(it);
			} else if (!it->second) {
				it = pending.erase(it);
			} else {
				++it;
			}
		}
	}
	void CancelPendingPermissions(
		std::optional<content::GlobalRenderFrameHostId> rfh_id = std::nullopt) {
		auto &pending = Engine::Get().pending_permissions;
		std::vector<content::MediaResponseCallback> to_deny;
		for (auto it = pending.begin(); it != pending.end();) {
			const bool matches_tab = it->second.tab == id_;
			const bool matches_rfh = !rfh_id || content::GlobalRenderFrameHostId(
													it->second.request.render_process_id,
													it->second.request.render_frame_id) == *rfh_id;
			if (matches_tab && matches_rfh) {
				to_deny.push_back(std::move(it->second.callback));
				it = pending.erase(it);
			} else {
				++it;
			}
		}
		for (auto &cb : to_deny) {
			std::move(cb).Run(blink::mojom::StreamDevicesSet(),
							  blink::mojom::MediaStreamRequestResult::PERMISSION_DENIED, nullptr);
		}
	}
	void CloseContents(content::WebContents *) override { Event(RI_CLOSE_REQUESTED); }
	content::WebContents *
	OpenURLFromTab(content::WebContents *source, const content::OpenURLParams &params,
				   base::OnceCallback<void(content::NavigationHandle &)> callback) override {
		if (source && source != contents_.get())
			return nullptr;
		switch (params.disposition) {
		case WindowOpenDisposition::CURRENT_TAB: {
			auto weak = weak_.GetWeakPtr();
			auto handle = contents_->GetController().LoadURLWithParams(
				content::NavigationController::LoadURLParams(params));
			if (handle && callback)
				std::move(callback).Run(*handle);
			return weak && handle ? weak->contents_.get() : nullptr;
		}
		case WindowOpenDisposition::NEW_BACKGROUND_TAB:
		case WindowOpenDisposition::NEW_FOREGROUND_TAB:
		case WindowOpenDisposition::NEW_POPUP:
		case WindowOpenDisposition::NEW_WINDOW: {
			const ri_handle new_id = OpenNewTab(
				content::NavigationController::LoadURLParams(params),
				params.source_site_instance.get(), std::move(callback), params.disposition);
			if (!new_id)
				return nullptr;
			auto &tabs = Engine::Get().tabs;
			auto it = tabs.find(new_id);
			return it == tabs.end() ? nullptr : it->second->contents();
		}
		default:
			return nullptr;
		}
	}
	content::WebContents *AddNewContents(content::WebContents *,
										 std::unique_ptr<content::WebContents> contents,
										 const GURL &target_url, WindowOpenDisposition disposition,
										 const blink::mojom::WindowFeatures &, bool,
										 bool *blocked) override {
		auto &engine = Engine::Get();
		const auto id = engine.Next();
		auto child = std::make_unique<Tab>(id, profile_, std::move(contents));
		auto *child_tab = child.get();
		auto *result = child->contents();
		engine.tabs.emplace(id, std::move(child));
		if (blocked)
			*blocked = false;
		const GURL &popup_url = target_url.is_empty() ? result->GetVisibleURL() : target_url;
		EmitPopupCreated(id, popup_url, disposition);
		child_tab->PublishNavigationState();
		child_tab->PublishCurrentFavicon();
		return result; // Preserve Chromium's original popup/opener/partition
					   // objects.
	}
	void Evaluate(uint64_t request, const char *script) {
		// An embedder-owned isolated world, not the page's main world. This uses
		// Chromium's production API; no ExecuteJavaScriptForTests escape hatch.
		contents_->GetPrimaryMainFrame()->ExecuteJavaScriptInIsolatedWorld(
			base::UTF8ToUTF16(script),
			base::BindOnce(
				[](base::WeakPtr<Tab> tab, uint64_t epoch, uint64_t request, base::Value result) {
					if (!tab || tab->document_epoch_ != epoch)
						return;
					std::string json;
					base::JSONWriter::Write(result, &json);
					tab->Event(RI_SCRIPT_RESULT, 0, std::move(json), request);
				},
				weak_.GetWeakPtr(), document_epoch_, request),
			content::ISOLATED_WORLD_ID_CONTENT_END);
	}
	content::KeyboardEventProcessingResult
	PreHandleKeyboardEvent(content::WebContents *, const input::NativeWebKeyboardEvent &) override {
		return content::KeyboardEventProcessingResult::NOT_HANDLED;
	}
	bool HandleKeyboardEvent(content::WebContents *,
							 const input::NativeWebKeyboardEvent &event) override {
		return platform::HandleUnhandledKeyboardEvent(contents_.get(), event);
	}
	bool HandleContextMenu(content::RenderFrameHost &render_frame_host,
						   const content::ContextMenuParams &params) override {
		if (!Engine::Get().callback)
			return true;
		CancelActiveContextMenu();
		if (!platform::IsWebContentsViewAttached(contents_.get()))
			return true;

		const uint64_t request_id = Engine::Get().Next();
		active_context_menu_ = std::make_unique<ContextMenuRequest>();
		active_context_menu_->request_id = request_id;
		active_context_menu_->rfh_id = render_frame_host.GetGlobalId();
		active_context_menu_->document_epoch = document_epoch_;
		active_context_menu_->params = params;
		active_context_menu_->showing = true;
		contents_->SetShowingContextMenu(true);

		std::string provider_name;
		const bool can_search =
			!params.is_editable &&
			params.form_control_type != blink::mojom::FormControlType::kInputPassword &&
			ResolveSearchSelection(params.selection_text, &provider_name).is_valid();
		const bool can_look_up =
			!params.selection_text.empty() && params.link_url.is_empty() &&
			params.form_control_type != blink::mojom::FormControlType::kInputPassword &&
			platform::CanLookUpSelection(&render_frame_host);
		const bool can_link_to_highlight = CanCopyLinkToHighlight(render_frame_host, params);
#if BUILDFLAG(ENABLE_PRINTING)
		const bool can_print = !contents_->IsCrashed();
#else
		const bool can_print = false;
#endif
		const bool can_inspect = render_frame_host.IsRenderFrameLive();

		uint64_t flags = 0;
		if (params.is_editable)
			flags |= RI_CONTEXT_FLAG_EDITABLE;
		if ((params.edit_flags & blink::ContextMenuDataEditFlags::kCanUndo) != 0)
			flags |= RI_CONTEXT_FLAG_CAN_UNDO;
		if ((params.edit_flags & blink::ContextMenuDataEditFlags::kCanRedo) != 0)
			flags |= RI_CONTEXT_FLAG_CAN_REDO;
		if ((params.edit_flags & blink::ContextMenuDataEditFlags::kCanCut) != 0)
			flags |= RI_CONTEXT_FLAG_CAN_CUT;
		if ((params.edit_flags & blink::ContextMenuDataEditFlags::kCanCopy) != 0)
			flags |= RI_CONTEXT_FLAG_CAN_COPY;
		if ((params.edit_flags & blink::ContextMenuDataEditFlags::kCanPaste) != 0)
			flags |= RI_CONTEXT_FLAG_CAN_PASTE;
		if (CanOpenContextImage(params))
			flags |= RI_CONTEXT_FLAG_CAN_OPEN_IMAGE;
		if (can_look_up)
			flags |= RI_CONTEXT_FLAG_CAN_LOOK_UP;
		if (can_search)
			flags |= RI_CONTEXT_FLAG_CAN_SEARCH_WEB;
		if (can_link_to_highlight)
			flags |= RI_CONTEXT_FLAG_CAN_COPY_LINK_TO_HIGHLIGHT;
		if (can_print)
			flags |= RI_CONTEXT_FLAG_CAN_PRINT;
		if (can_inspect)
			flags |= RI_CONTEXT_FLAG_CAN_INSPECT;

		ri_context_menu_data data{};
		data.x = params.x;
		data.y = params.y;
		data.flags = flags;

		PendingEvent event{RI_CONTEXT_MENU_REQUESTED, profile_, id_, 0, request_id, RI_OK, {}, {}};
		event.context_menu_data = data;
		event.context_menu_link_url = params.link_url.is_valid() ? params.link_url.spec() : "";
		event.context_menu_src_url = params.src_url.is_valid() ? params.src_url.spec() : "";
		event.context_menu_selection = base::UTF16ToUTF8(params.selection_text);
		event.context_menu_search_provider = std::move(provider_name);
		event.context_menu_dynamic_items = active_context_menu_->dynamic_items;
		event.document_epoch = document_epoch_;
		Engine::Get().Emit(std::move(event));
		return true;
	}
	void FinishContextMenu(bool link_followed) {
		if (active_context_menu_) {
			if (active_context_menu_->showing) {
				active_context_menu_->showing = false;
				contents_->SetShowingContextMenu(false);
				GURL link = link_followed ? active_context_menu_->params.link_url : GURL();
				contents_->NotifyContextMenuClosed(link);
			}
			active_context_menu_.reset();
		}
	}
	void CancelActiveContextMenu() { FinishContextMenu(false); }
	bool HasContextMenuRequest(uint64_t request_id, uint64_t document_epoch) const {
		return active_context_menu_ && active_context_menu_->request_id == request_id &&
			   document_epoch_ == document_epoch;
	}
	static bool CanOpenContextImage(const content::ContextMenuParams &params) {
		return params.media_type == blink::mojom::ContextMenuDataMediaType::kImage &&
			   params.src_url.is_valid() && !params.src_url.SchemeIs(content::kChromeUIScheme);
	}
	bool CanCopyLinkToHighlight(content::RenderFrameHost &rfh,
								const content::ContextMenuParams &params) const {
		return !params.selection_text.empty() && !params.is_editable &&
			   &rfh == contents_->GetPrimaryMainFrame() && params.page_url.SchemeIsHTTPOrHTTPS() &&
			   shared_highlighting::ShouldOfferLinkToText(params.page_url);
	}
	GURL ResolveSearchSelection(const std::u16string &selection,
								std::string *out_provider_name) const {
		std::u16string trimmed;
		base::TrimWhitespace(selection, base::TRIM_ALL, &trimmed);
		if (trimmed.empty())
			return GURL();
		auto *profile_ptr = Profile::FromBrowserContext(contents_->GetBrowserContext());
		auto *service =
			profile_ptr ? TemplateURLServiceFactory::GetForProfile(profile_ptr) : nullptr;
		const TemplateURL *provider = service ? service->GetDefaultSearchProvider() : nullptr;
		if (!provider)
			return GURL();
		if (out_provider_name)
			*out_provider_name = base::UTF16ToUTF8(provider->short_name());
		return service->GenerateSearchURLForDefaultSearchProvider(trimmed);
	}
	ri_handle OpenNewTab(const content::NavigationController::LoadURLParams &navigation,
						 content::SiteInstance *site_instance,
						 base::OnceCallback<void(content::NavigationHandle &)> callback = {},
						 std::optional<WindowOpenDisposition> popup_disposition = std::nullopt) {
		auto &e = Engine::Get();
		auto profile_it = e.profiles.find(profile_);
		if (profile_it == e.profiles.end() || !profile_it->second.profile)
			return 0;
		const auto new_id = e.Next();
		content::WebContents::CreateParams create_params(profile_it->second.profile, site_instance);
		create_params.initially_hidden = true;
		auto new_contents = content::WebContents::Create(create_params);
		auto child = std::make_unique<Tab>(new_id, profile_, std::move(new_contents));
		auto *child_tab = child.get();
		e.tabs.emplace(new_id, std::move(child));
		if (popup_disposition)
			EmitPopupCreated(new_id, navigation.url, *popup_disposition);
		auto handle = child_tab->contents()->GetController().LoadURLWithParams(navigation);
		if (handle && callback)
			std::move(callback).Run(*handle);
		return new_id;
	}
	content::RenderFrameHost *ValidateContextMenuRequest(uint64_t request_id,
														 ri_status *out_status) {
		if (!active_context_menu_ || active_context_menu_->request_id != request_id ||
			active_context_menu_->document_epoch != document_epoch_) {
			*out_status = RI_CANCELLED;
			return nullptr;
		}
		auto *rfh = content::RenderFrameHost::FromID(active_context_menu_->rfh_id);
		if (!rfh || !rfh->IsRenderFrameLive()) {
			CancelActiveContextMenu();
			*out_status = RI_CANCELLED;
			return nullptr;
		}
		*out_status = RI_OK;
		return rfh;
	}
	static content::NavigationController::LoadURLParams
	ContextMenuNavigation(const GURL &url, const content::ContextMenuParams &params,
						  content::RenderFrameHost &frame, WindowOpenDisposition disposition) {
		const auto id = frame.GetGlobalId();
		auto referrer = content::Referrer::SanitizeForRequest(
			url, content::Referrer(params.frame_url.GetAsReferrer(), params.referrer_policy));
		auto navigation = content::OpenURLParams::CreateBrowserInitiated(
			url, disposition, ui::PAGE_TRANSITION_LINK, referrer,
			/*started_from_context_menu=*/true);
		navigation.source_render_process_id = id.child_id.value();
		navigation.source_render_frame_id = id.frame_routing_id;
		navigation.initiator_process_id = id.child_id.value();
		navigation.initiator_frame_token = frame.GetFrameToken();
		navigation.initiator_origin = params.frame_origin;
		navigation.source_site_instance = frame.GetSiteInstance();
		return content::NavigationController::LoadURLParams(navigation);
	}
	ri_status ExecuteEditCommand(const char *command) {
		if (!command)
			return RI_INVALID_ARGUMENT;
		auto *frame = contents_->GetPrimaryMainFrame();
		if (!frame || !frame->IsRenderFrameLive())
			return RI_NOT_READY;
		std::string_view cmd(command);
		if (cmd == "Undo") {
			contents_->Undo();
		} else if (cmd == "Redo") {
			contents_->Redo();
		} else if (cmd == "Cut") {
			contents_->Cut();
		} else if (cmd == "Copy") {
			contents_->Copy();
		} else if (cmd == "Paste") {
			contents_->Paste();
		} else if (cmd == "PasteAndMatchStyle") {
			contents_->PasteAndMatchStyle();
		} else if (cmd == "Delete") {
			contents_->Delete();
		} else if (cmd == "SelectAll") {
			contents_->SelectAll();
		} else if (cmd == "Unselect") {
			contents_->CollapseSelection();
		} else if (cmd == "Print") {
#if BUILDFLAG(ENABLE_PRINTING)
			printing::StartPrint(contents_.get(), /*print_preview_disabled=*/true, false);
#else
			return RI_UNSUPPORTED;
#endif
		} else {
			return RI_INVALID_ARGUMENT;
		}
		return RI_OK;
	}
	ri_status ContextMenuExecute(uint64_t request_id, ri_context_menu_action action,
								 int32_t dynamic_command_id, ri_handle *out_tab) {
		ri_status validation = RI_OK;
		auto *rfh = ValidateContextMenuRequest(request_id, &validation);
		if (!rfh)
			return validation;

		if (action == RI_CONTEXT_ACTION_DYNAMIC) {
			if (!active_context_menu_->dynamic_command_ids.contains(dynamic_command_id) ||
				!active_context_menu_->dynamic_executor) {
				return RI_INVALID_ARGUMENT;
			}
			if (out_tab)
				*out_tab = id_;
			const bool handled =
				active_context_menu_->dynamic_executor(dynamic_command_id, out_tab);
			FinishContextMenu(false);
			return handled ? RI_OK : RI_FAILED;
		}

		const auto &params = active_context_menu_->params;
		bool link_followed = false;

		switch (action) {
		case RI_CONTEXT_ACTION_BACK: {
			auto &controller = contents_->GetController();
			if (controller.CanGoBack()) {
				controller.GoBack();
			}
			if (out_tab)
				*out_tab = id_;
			break;
		}
		case RI_CONTEXT_ACTION_FORWARD: {
			auto &controller = contents_->GetController();
			if (controller.CanGoForward()) {
				controller.GoForward();
			}
			if (out_tab)
				*out_tab = id_;
			break;
		}
		case RI_CONTEXT_ACTION_RELOAD: {
			contents_->GetController().Reload(content::ReloadType::NORMAL, false);
			if (out_tab)
				*out_tab = id_;
			break;
		}
		case RI_CONTEXT_ACTION_OPEN_LINK_CURRENT_TAB: {
			if (!params.link_url.is_valid())
				return RI_NOT_READY;
			auto navigation = ContextMenuNavigation(params.link_url, params, *rfh,
													WindowOpenDisposition::CURRENT_TAB);
			// Starting navigation invalidates the active request synchronously.
			FinishContextMenu(true);
			contents_->GetController().LoadURLWithParams(navigation);
			if (out_tab)
				*out_tab = id_;
			return RI_OK;
		}
		case RI_CONTEXT_ACTION_OPEN_LINK_NEW_TAB:
		case RI_CONTEXT_ACTION_OPEN_IMAGE_NEW_TAB: {
			const bool open_image = action == RI_CONTEXT_ACTION_OPEN_IMAGE_NEW_TAB;
			const GURL &url = open_image ? params.src_url : params.link_url;
			if (open_image ? !CanOpenContextImage(params) : !url.is_valid())
				return RI_NOT_READY;
			if (!out_tab)
				return RI_INVALID_ARGUMENT;
			auto navigation =
				ContextMenuNavigation(url, params, *rfh, WindowOpenDisposition::NEW_BACKGROUND_TAB);
			const ri_handle new_id = OpenNewTab(navigation, rfh->GetSiteInstance());
			if (!new_id)
				return RI_NOT_READY;
			*out_tab = new_id;
			link_followed = !open_image;
			break;
		}
		case RI_CONTEXT_ACTION_COPY_LINK_ADDRESS: {
			const std::string text = params.unfiltered_link_url.is_valid()
										 ? params.unfiltered_link_url.spec()
										 : params.link_url.spec();
			platform::WriteClipboardText(text);
			if (out_tab)
				*out_tab = id_;
			break;
		}
		case RI_CONTEXT_ACTION_COPY_IMAGE_ADDRESS: {
			if (params.src_url.is_valid())
				platform::WriteClipboardText(params.src_url.spec());
			if (out_tab)
				*out_tab = id_;
			break;
		}
		case RI_CONTEXT_ACTION_LOOK_UP: {
			platform::LookUpSelection(rfh);
			if (out_tab)
				*out_tab = id_;
			break;
		}
		case RI_CONTEXT_ACTION_SEARCH_WEB: {
			if (!out_tab)
				return RI_INVALID_ARGUMENT;
			const GURL search_url = ResolveSearchSelection(params.selection_text, nullptr);
			if (!search_url.is_valid())
				return RI_NOT_READY;
			auto navigation = ContextMenuNavigation(search_url, params, *rfh,
													WindowOpenDisposition::NEW_FOREGROUND_TAB);
			const ri_handle new_id = OpenNewTab(navigation, rfh->GetSiteInstance());
			if (!new_id)
				return RI_NOT_READY;
			*out_tab = new_id;
			break;
		}
		case RI_CONTEXT_ACTION_COPY_LINK_TO_HIGHLIGHT: {
			if (!CanCopyLinkToHighlight(*rfh, params))
				return RI_NOT_READY;
			GURL base_url = shared_highlighting::RemoveFragmentSelectorDirectives(params.page_url);
			mojo::Remote<blink::mojom::TextFragmentReceiver> remote;
			rfh->GetRemoteInterfaces()->GetInterface(remote.BindNewPipeAndPassReceiver());
			auto *raw = remote.get();
			raw->RequestSelectorForSelection(base::BindOnce(
				[](mojo::Remote<blink::mojom::TextFragmentReceiver>, GURL target_url,
				   const std::string &selector, shared_highlighting::LinkGenerationError,
				   shared_highlighting::LinkGenerationReadyStatus) {
					if (selector.empty())
						return;
					GURL link = shared_highlighting::AppendSelectors(target_url, {selector});
					if (link.is_valid())
						platform::WriteClipboardText(link.spec());
				},
				std::move(remote), std::move(base_url)));
			if (out_tab)
				*out_tab = id_;
			break;
		}
		case RI_CONTEXT_ACTION_PRINT: {
#if BUILDFLAG(ENABLE_PRINTING)
			printing::StartPrint(contents_.get(), /*print_preview_disabled=*/true,
								 !params.selection_text.empty());
			if (out_tab)
				*out_tab = id_;
			break;
#else
			return RI_UNSUPPORTED;
#endif
		}
		case RI_CONTEXT_ACTION_INSPECT: {
			DevToolsWindow::InspectElement(rfh, params.x, params.y);
			if (out_tab)
				*out_tab = id_;
			break;
		}
		case RI_CONTEXT_ACTION_UNDO:
			contents_->Undo();
			if (out_tab)
				*out_tab = id_;
			break;
		case RI_CONTEXT_ACTION_REDO:
			contents_->Redo();
			if (out_tab)
				*out_tab = id_;
			break;
		case RI_CONTEXT_ACTION_CUT:
			contents_->Cut();
			if (out_tab)
				*out_tab = id_;
			break;
		case RI_CONTEXT_ACTION_COPY:
			contents_->Copy();
			if (out_tab)
				*out_tab = id_;
			break;
		case RI_CONTEXT_ACTION_PASTE:
			contents_->Paste();
			if (out_tab)
				*out_tab = id_;
			break;
		case RI_CONTEXT_ACTION_PASTE_AND_MATCH_STYLE:
			contents_->PasteAndMatchStyle();
			if (out_tab)
				*out_tab = id_;
			break;
		case RI_CONTEXT_ACTION_DELETE:
			contents_->Delete();
			if (out_tab)
				*out_tab = id_;
			break;
		case RI_CONTEXT_ACTION_SELECT_ALL:
			contents_->SelectAll();
			if (out_tab)
				*out_tab = id_;
			break;
		default:
			return RI_INVALID_ARGUMENT;
		}

		FinishContextMenu(link_followed);
		return RI_OK;
	}
	ri_status ContextMenuDismiss(uint64_t request_id) {
		if (!active_context_menu_ || active_context_menu_->request_id != request_id) {
			return RI_CANCELLED;
		}
		FinishContextMenu(false);
		return RI_OK;
	}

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
	std::unique_ptr<ContextMenuRequest> active_context_menu_;
	ri_handle id_, profile_;
	std::optional<AutocompleteMatch> accepted_match_;
	std::u16string accepted_text_;
	int64_t accepted_navigation_ = 0;
	int last_error_ = 0;
	int next_find_request_id_ = 0;
	double last_zoom_factor_ = 1.0;
	uint64_t document_epoch_ = 0;
	std::map<int64_t, std::unique_ptr<SdkNavigationThrottleRegistry>> navigation_registries_;
	std::unique_ptr<content::WebContents> contents_;
	base::CallbackListSubscription zoom_subscription_;
	base::WeakPtrFactory<Tab> weak_{this};
};
class OmnibarSession final : public AutocompleteController::Observer {
public:
	OmnibarSession(ri_handle id, ri_handle profile, Profile *native_profile,
				   ri_omnibar_callback callback, void *context)
		: id(id), profile(profile), callback(callback), context(context) {
		auto client = std::make_unique<ChromeAutocompleteProviderClient>(
			native_profile, base::BindRepeating(
								[](ri_handle session_id) -> content::WebContents * {
									auto &engine = Engine::Get();
									auto session = engine.omnibars.find(session_id);
									if (session == engine.omnibars.end())
										return nullptr;
									auto tab = engine.tabs.find(session->second->active_tab);
									return tab == engine.tabs.end() ? nullptr
																	: tab->second->contents();
								},
								id));
		AutocompleteControllerConfig config;
		config.provider_types =
			AutocompleteProvider::TYPE_HISTORY_URL | AutocompleteProvider::TYPE_HISTORY_QUICK |
			AutocompleteProvider::TYPE_SEARCH | AutocompleteProvider::TYPE_KEYWORD |
			AutocompleteProvider::TYPE_SHORTCUTS | AutocompleteProvider::TYPE_BOOKMARK;
		controller = std::make_unique<AutocompleteController>(std::move(client), config);
		controller->AddObserver(this);
	}
	~OmnibarSession() override { controller->RemoveObserver(this); }
	void BeginQuery() {
		// Start() supersedes provider work while retaining Chromium's cached
		// matches. Invalidate our payloads without clearing that engine state.
		++epoch;
		snapshots.clear();
	}
	void Cancel() {
		++epoch;
		controller->Stop(AutocompleteStopReason::kClobbered);
		++epoch;
		snapshots.clear();
	}
	void OnResultChanged(AutocompleteController *, bool) override {
		const auto generation = ++next_generation;
		auto matches = std::make_shared<std::vector<AutocompleteMatch>>();
		for (const auto &match : controller->result()) {
			// Chromium also emits instructional keyword placeholders without a
			// navigable destination. Only actionable candidates cross the ABI.
			if (match.destination_url.is_valid())
				matches->push_back(match);
		}
		const bool done = controller->done();
		base::SingleThreadTaskRunner::GetCurrentDefault()->PostTask(
			FROM_HERE,
			base::BindOnce(
				[](base::WeakPtr<OmnibarSession> session, uint64_t epoch, uint64_t request,
				   uint64_t generation, bool done,
				   std::shared_ptr<std::vector<AutocompleteMatch>> matches) {
					if (!session || session->epoch != epoch || session->request != request ||
						generation != session->next_generation)
						return;
					session->snapshots.clear();
					session->snapshots[generation] = matches;
					std::vector<std::string> strings;
					strings.reserve(matches->size() * 4);
					std::vector<ri_omnibar_candidate> candidates;
					for (size_t i = 0; i < matches->size(); ++i) {
						const auto &m = (*matches)[i];
						strings.push_back(m.destination_url.spec());
						strings.push_back(base::UTF16ToUTF8(m.contents));
						strings.push_back(base::UTF16ToUTF8(m.description));
						strings.push_back(base::UTF16ToUTF8(m.fill_into_edit));
						const auto n = i * 4;
						candidates.push_back({i + 1, strings[n].c_str(), strings[n + 1].c_str(),
											  strings[n + 2].c_str(), strings[n + 3].c_str(),
											  i == 0 && m.allowed_to_be_default_match,
											  AutocompleteMatch::IsSearchType(m.type)});
					}
					ri_omnibar_snapshot snapshot{session->id,		request,		   generation,
												 candidates.data(), candidates.size(), done};
					// Copy these before calling out: the callback may close this session.
					auto callback = session->callback;
					void *context = session->context;
					callback(context, &snapshot);
				},
				weak.GetWeakPtr(), epoch, request, generation, done, matches));
	}
	ri_handle id, profile, active_tab = 0;
	uint64_t epoch = 0, request = 0, next_generation = 0;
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
				   ri_favicon_callback callback, void *context)
		: id(id), profile(profile), callback(callback), context(context),
		  service(FaviconServiceFactory::GetForProfile(native_profile,
													   ServiceAccessType::EXPLICIT_ACCESS)) {}
	~FaviconSession() {
		++epoch;
		weak.InvalidateWeakPtrs();
		tracker.TryCancelAll();
	}
	void Query(uint64_t request, const GURL &page_url) {
		const uint64_t request_epoch = epoch;
		if (!service) {
			base::SingleThreadTaskRunner::GetCurrentDefault()->PostTask(
				FROM_HERE,
				base::BindOnce(&FaviconSession::Deliver, weak.GetWeakPtr(), request_epoch, request,
							   page_url.spec(), std::string(), std::vector<uint8_t>()));
			return;
		}
		service->GetFaviconImageForPageURL(page_url,
										   base::BindOnce(&FaviconSession::OnFavicon,
														  weak.GetWeakPtr(), request_epoch, request,
														  page_url.spec()),
										   &tracker);
	}
	void Cancel() {
		++epoch;
		tracker.TryCancelAll();
	}
	ri_handle profile_handle() const { return profile; }

private:
	void OnFavicon(uint64_t request_epoch, uint64_t request, std::string page_url,
				   const favicon_base::FaviconImageResult &result) {
		if (request_epoch != epoch)
			return;
		auto png = EncodeFaviconPNG(result.image);
		base::SingleThreadTaskRunner::GetCurrentDefault()->PostTask(
			FROM_HERE,
			base::BindOnce(&FaviconSession::Deliver, weak.GetWeakPtr(), request_epoch, request,
						   std::move(page_url), result.icon_url.spec(), std::move(png)));
	}
	void Deliver(uint64_t request_epoch, uint64_t request, std::string page_url,
				 std::string icon_url, std::vector<uint8_t> png) {
		if (request_epoch != epoch)
			return;
		ri_favicon_result result{};
		result.struct_size = sizeof(result);
		result.session = id;
		result.request_id = request;
		result.page_url = page_url.c_str();
		result.icon_url = icon_url.c_str();
		result.png = png.empty() ? nullptr : png.data();
		result.png_size = png.size();
		result.found = png.empty() ? 0 : 1;
		// Copy these before calling out: the callback may close this session.
		auto completion = callback;
		void *completion_context = context;
		completion(completion_context, &result);
	}
	ri_handle id, profile;
	uint64_t epoch = 0;
	ri_favicon_callback callback;
	raw_ptr<void> context;
	raw_ptr<favicon::FaviconService> service;
	base::CancelableTaskTracker tracker;
	base::WeakPtrFactory<FaviconSession> weak{this};
};
ri_download_state MapDownloadState(download::DownloadItem::DownloadState state) {
	switch (state) {
	case download::DownloadItem::IN_PROGRESS:
		return RI_DOWNLOAD_IN_PROGRESS;
	case download::DownloadItem::COMPLETE:
		return RI_DOWNLOAD_COMPLETED;
	case download::DownloadItem::CANCELLED:
		return RI_DOWNLOAD_CANCELLED;
	case download::DownloadItem::INTERRUPTED:
		return RI_DOWNLOAD_FAILED;
	default:
		return RI_DOWNLOAD_FAILED;
	}
}
ri_handle ResolveDownloadTab(const download::DownloadItem *item) {
	content::WebContents *wc = content::DownloadItemUtils::GetWebContents(item);
	if (!wc)
		wc = content::DownloadItemUtils::GetOriginalWebContents(item);
	if (!wc)
		return 0;
	for (const auto &[tab_id, tab] : Engine::Get().tabs) {
		if (tab->contents() == wc)
			return tab_id;
	}
	return 0;
}
class ProfileDownloadObserver final : public content::DownloadManager::Observer,
									  public download::DownloadItem::Observer {
public:
	ProfileDownloadObserver(ri_handle profile_handle, content::DownloadManager *manager)
		: profile_handle_(profile_handle), manager_(manager) {
		if (manager_)
			manager_->AddObserver(this);
	}
	~ProfileDownloadObserver() override { DetachAll(); }
	void OnDownloadCreated(content::DownloadManager *, download::DownloadItem *item) override {
		if (!item || item_to_id_.contains(item))
			return;
		auto &e = Engine::Get();
		const uint64_t dl_id = e.Next();
		item_to_id_.emplace(item, dl_id);
		e.downloads.emplace(dl_id, item);
		item->AddObserver(this);
		EmitDownload(dl_id, item);
	}
	void OnDownloadUpdated(download::DownloadItem *item) override {
		auto it = item_to_id_.find(item);
		if (it == item_to_id_.end())
			return;
		EmitDownload(it->second, item);
	}
	void OnDownloadDestroyed(download::DownloadItem *item) override {
		auto it = item_to_id_.find(item);
		if (it == item_to_id_.end())
			return;
		Engine::Get().downloads.erase(it->second);
		item->RemoveObserver(this);
		item_to_id_.erase(it);
	}
	void ManagerGoingDown(content::DownloadManager *manager) override {
		if (manager == manager_)
			DetachAll();
	}

private:
	void DetachAll() {
		auto &e = Engine::Get();
		for (auto &[item, dl_id] : item_to_id_) {
			e.downloads.erase(dl_id);
			item->RemoveObserver(this);
		}
		item_to_id_.clear();
		if (manager_) {
			manager_->RemoveObserver(this);
			manager_ = nullptr;
		}
	}
	void EmitDownload(uint64_t dl_id, const download::DownloadItem *item) {
		PendingEvent event{
			RI_DOWNLOAD_UPDATED,  profile_handle_, ResolveDownloadTab(item), 0, 0, 0, {},
			item->GetURL().spec()};
		event.boolean_flag = item->IsPaused() ? 1 : 0;
		event.has_download = true;
		event.download_id = dl_id;
		event.download_state = MapDownloadState(item->GetState());
		event.received_bytes = item->GetReceivedBytes();
		event.total_bytes = item->GetTotalBytes();
		event.target_path = item->GetTargetFilePath().AsUTF8Unsafe();
		event.mime_type = item->GetMimeType();
		event.file_name = item->GetFileNameToReportUser().AsUTF8Unsafe();
		Engine::Get().Emit(std::move(event));
	}
	ri_handle profile_handle_ = 0;
	raw_ptr<content::DownloadManager> manager_ = nullptr;
	std::map<download::DownloadItem *, uint64_t> item_to_id_;
};
Engine::Engine() = default;
Engine::~Engine() = default;
Engine &Engine::Get() {
	static base::NoDestructor<Engine> instance;
	return *instance;
}
void Engine::Emit(PendingEvent event) {
	const uint64_t epoch = callback_epoch;
	base::SingleThreadTaskRunner::GetCurrentDefault()->PostTask(
		FROM_HERE,
		base::BindOnce(
			[](PendingEvent value, uint64_t epoch) {
				auto &e = Get();
				const bool popup = value.type == RI_POPUP_CREATED;
				if (popup && !e.tabs.contains(value.related))
					return;
				if (!e.callback || epoch != e.callback_epoch ||
					(value.profile && !e.profiles.contains(value.profile))) {
					// A popup not yet handed to a client has no external owner.
					// Retire it when its queued handoff is cancelled, so
					// profile_close cannot leak.
					if (popup)
						e.tabs.erase(value.related);
					return;
				}
				if (!popup && value.tab && !e.tabs.contains(value.tab)) {
					if (value.type == RI_DOWNLOAD_UPDATED)
						value.tab = 0;
					else
						return;
				}
				if (value.type == RI_CONTEXT_MENU_REQUESTED &&
					!e.tabs.at(value.tab)->HasContextMenuRequest(value.request,
																 value.document_epoch))
					return;
				if (value.type == RI_PERMISSION_REQUESTED &&
					!e.pending_permissions.contains(value.request))
					return;
				if (value.type == RI_NAVIGATION_POLICY_REQUESTED &&
					!e.pending_navigation_policies.contains(value.request))
					return;
				if (value.type == RI_FAVICON_CHANGED &&
					e.tabs.at(value.tab)->document_epoch() != value.document_epoch)
					return;
				ri_event public_event{sizeof(ri_event), value.type,			value.profile,
									  value.tab,		value.related,		value.request,
									  value.code,		value.text.c_str(), value.url.c_str()};
				public_event.progress = value.progress;
				public_event.boolean_flag = value.boolean_flag;
				public_event.favicon_png = value.favicon_png.data();
				public_event.favicon_png_size = value.favicon_png.size();
				ri_find_data find_copy{};
				if (value.find_result.has_value()) {
					find_copy = *value.find_result;
					public_event.find_result = &find_copy;
				}
				ri_download_data dl_copy{};
				if (value.has_download) {
					dl_copy.download_id = value.download_id;
					dl_copy.state = value.download_state;
					dl_copy.received_bytes = value.received_bytes;
					dl_copy.total_bytes = value.total_bytes;
					dl_copy.target_path = value.target_path.c_str();
					dl_copy.mime_type = value.mime_type.c_str();
					dl_copy.file_name = value.file_name.c_str();
					public_event.download = &dl_copy;
				}
				ri_context_menu_data menu_data{};
				std::deque<std::vector<ri_context_menu_item>> dynamic_storage;
				if (value.context_menu_data) {
					menu_data = *value.context_menu_data;
					menu_data.link_url = value.context_menu_link_url.c_str();
					menu_data.src_url = value.context_menu_src_url.c_str();
					menu_data.selection_text = value.context_menu_selection.c_str();
					menu_data.search_provider_name =
						value.context_menu_search_provider.empty()
							? nullptr
							: value.context_menu_search_provider.c_str();
					menu_data.dynamic_items =
						MarshalDynamicMenuItems(value.context_menu_dynamic_items, dynamic_storage);
					menu_data.dynamic_item_count = value.context_menu_dynamic_items.size();
					public_event.context_menu = &menu_data;
				}
				e.callback(e.context, &public_event);
			},
			std::move(event), epoch));
}

Tab *Find(ri_handle id) {
	auto &tabs = Engine::Get().tabs;
	auto it = tabs.find(id);
	return it == tabs.end() ? nullptr : it->second.get();
}
ri_status Info(ri_sdk_info *info) {
	if (!info || info->struct_size < sizeof(ri_sdk_info))
		return RI_INVALID_ARGUMENT;
	*info = {sizeof(ri_sdk_info),
			 RI_API_VERSION_2,
			 RI_CAP_NATIVE_VIEW | RI_CAP_PERSISTENT_PROFILES | RI_CAP_NAVIGATION |
				 RI_CAP_JAVASCRIPT | RI_CAP_POPUP_CONTENTS | RI_CAP_APPLICATION_EVENTS |
				 RI_CAP_FAVICON | RI_CAP_AUDIO_MONITOR | RI_CAP_MUTING | RI_CAP_FIND_IN_PAGE |
				 RI_CAP_DOWNLOADS | RI_CAP_PERMISSIONS | RI_CAP_CONTEXT_MENU | RI_CAP_DEVTOOLS |
				 RI_CAP_ZOOM | RI_CAP_NAVIGATION_POLICY,
			 "chromium",
			 version_info::GetVersionNumber().data(),
			 version_info::GetLastChange().data()};
	return RI_OK;
}
ri_status SetCallback(ri_event_callback callback, void *context) {
	if (auto status = UI(); status != RI_OK)
		return status;
	auto &e = Engine::Get();
	for (auto &[_, tab] : e.tabs)
		tab->CancelActiveContextMenu();
	std::vector<base::WeakPtr<RiNavigationPolicyThrottle>> pending_policies;
	for (const auto &[_, throttle] : e.pending_navigation_policies) {
		if (throttle) {
			throttle->ClearPendingRequestId();
			pending_policies.push_back(throttle);
		}
	}
	e.pending_navigation_policies.clear();
	for (const auto &throttle : pending_policies) {
		if (throttle)
			throttle->CancelDeferred();
	}
	++e.callback_epoch;
	e.callback = callback;
	e.context = context;
	ApplicationEventCallbackChanged(callback != nullptr);
	return RI_OK;
}
ri_status OpenProfile(const char *key, ri_handle *out) {
	if (auto status = UI(); status != RI_OK)
		return status;
	if (!key || !out)
		return RI_INVALID_ARGUMENT;
	std::string name(key);
	if (name.empty() || name.size() > 64 ||
		name.find_first_not_of(
			"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789_-") !=
			std::string::npos)
		return RI_INVALID_ARGUMENT;
	auto &e = Engine::Get();
	for (const auto &[id, lease] : e.profiles)
		if (lease.key == name)
			return RI_BUSY;
	auto *manager = g_browser_process->profile_manager();
	if (!manager)
		return RI_NOT_READY;
	const ri_handle id = e.Next();
	e.profiles.emplace(id, ProfileLease{name, nullptr, nullptr});
	*out = id;
	manager->CreateProfileAsync(
		manager->user_data_dir().AppendASCII("Riarc-" + name),
		base::BindOnce(
			[](ri_handle id, Profile *profile) {
				auto &e = Engine::Get();
				auto it = e.profiles.find(id);
				if (it == e.profiles.end())
					return;
				it->second.profile = profile;
				if (profile) {
					it->second.keep_alive = std::make_unique<ScopedProfileKeepAlive>(
						profile, ProfileKeepAliveOrigin::kAppWindow);
					if (auto *dm = profile->GetDownloadManager()) {
						it->second.download_observer =
							std::make_unique<ProfileDownloadObserver>(id, dm);
					}
				}
				e.Emit({RI_PROFILE_READY, id, 0, 0, 0, profile ? RI_OK : RI_NOT_READY, {}, {}});
			},
			id));
	return RI_OK;
}
ri_status CloseProfile(ri_handle id) {
	if (auto status = UI(); status != RI_OK)
		return status;
	auto &e = Engine::Get();
	if (!e.profiles.contains(id))
		return RI_INVALID_HANDLE;
	for (auto &[tab_id, tab] : e.tabs)
		if (tab->profile() == id)
			return RI_BUSY;
	std::erase_if(e.omnibars, [id](const auto &entry) { return entry.second->profile == id; });
	std::erase_if(e.favicons,
				  [id](const auto &entry) { return entry.second->profile_handle() == id; });
	e.profiles.erase(id);
	return RI_OK;
}
ri_status CreateTab(ri_handle profile, const char *url, ri_handle *out) {
	if (auto status = UI(); status != RI_OK)
		return status;
	if (!url || !out || !GURL(url).is_valid())
		return RI_INVALID_ARGUMENT;
	auto &e = Engine::Get();
	auto it = e.profiles.find(profile);
	if (it == e.profiles.end())
		return RI_INVALID_HANDLE;
	if (!it->second.profile)
		return RI_NOT_READY;
	const ri_handle id = e.Next();
	content::WebContents::CreateParams params(it->second.profile);
	params.initially_hidden = true;
	auto contents = content::WebContents::Create(params);
	auto tab = std::make_unique<Tab>(id, profile, std::move(contents));
	auto *raw = tab.get();
	e.tabs.emplace(id, std::move(tab));
	*out = id;
	raw->contents()->GetController().LoadURL(GURL(url), content::Referrer(),
											 ui::PAGE_TRANSITION_TYPED, {});
	return RI_OK;
}
ri_status CloseTab(ri_handle id) {
	if (auto status = UI(); status != RI_OK)
		return status;
	return Engine::Get().tabs.erase(id) ? RI_OK : RI_INVALID_HANDLE;
}
ri_status Attach(ri_handle id, void *parent) {
	if (auto status = UI(); status != RI_OK)
		return status;
	auto *tab = Find(id);
	if (!tab)
		return RI_INVALID_HANDLE;
	if (!parent)
		tab->CancelActiveContextMenu();
	platform::AttachWebContentsView(tab->contents(), parent);
	return RI_OK;
}
ri_status Visible(ri_handle id, int visible) {
	if (auto status = UI(); status != RI_OK)
		return status;
	auto *tab = Find(id);
	if (!tab)
		return RI_INVALID_HANDLE;
	platform::SetWebContentsViewVisible(tab->contents(), visible != 0);
	return RI_OK;
}
ri_status Focus(ri_handle id) {
	if (auto status = UI(); status != RI_OK)
		return status;
	auto *tab = Find(id);
	if (!tab)
		return RI_INVALID_HANDLE;
	tab->contents()->Focus();
	return RI_OK;
}
ri_status TabResignFocus(ri_handle id) {
	if (auto status = UI(); status != RI_OK)
		return status;
	auto *tab = Find(id);
	if (!tab)
		return RI_INVALID_HANDLE;
	platform::ResignFocusWebContentsView(tab->contents());
	return RI_OK;
}
ri_status Navigate(ri_handle id, const char *url) {
	if (auto status = UI(); status != RI_OK)
		return status;
	if (!url || !GURL(url).is_valid())
		return RI_INVALID_ARGUMENT;
	auto *tab = Find(id);
	if (!tab)
		return RI_INVALID_HANDLE;
	tab->contents()->GetController().LoadURL(GURL(url), content::Referrer(),
											 ui::PAGE_TRANSITION_TYPED, {});
	return RI_OK;
}
ri_status Back(ri_handle id) {
	if (auto status = UI(); status != RI_OK)
		return status;
	auto *tab = Find(id);
	if (!tab)
		return RI_INVALID_HANDLE;
	if (!tab->contents()->GetController().CanGoBack())
		return RI_NOT_READY;
	tab->contents()->GetController().GoBack();
	return RI_OK;
}
ri_status Forward(ri_handle id) {
	if (auto status = UI(); status != RI_OK)
		return status;
	auto *tab = Find(id);
	if (!tab)
		return RI_INVALID_HANDLE;
	if (!tab->contents()->GetController().CanGoForward())
		return RI_NOT_READY;
	tab->contents()->GetController().GoForward();
	return RI_OK;
}
ri_status Evaluate(ri_handle id, uint64_t request, const char *script) {
	if (auto status = UI(); status != RI_OK)
		return status;
	if (!script)
		return RI_INVALID_ARGUMENT;
	auto *tab = Find(id);
	if (!tab)
		return RI_INVALID_HANDLE;
	if (!tab->contents()->GetPrimaryMainFrame()->IsRenderFrameLive())
		return RI_NOT_READY;
	tab->Evaluate(request, script);
	return RI_OK;
}
ri_status Quit() {
	if (auto status = UI(); status != RI_OK)
		return status;
	ReleaseAppKeepAlive();
	chrome::AttemptExit();
	return RI_OK;
}
ri_status Detach(ri_handle tab) {
	return Attach(tab, nullptr);
}
ri_status ReloadV2(ri_handle id, int ignore_cache) {
	if (auto status = UI(); status != RI_OK)
		return status;
	auto *tab = Find(id);
	if (!tab)
		return RI_INVALID_HANDLE;
	tab->contents()->GetController().Reload(
		ignore_cache ? content::ReloadType::BYPASSING_CACHE : content::ReloadType::NORMAL, false);
	return RI_OK;
}
ri_status OmnibarOpen(ri_handle profile, ri_omnibar_callback callback, void *context,
					  ri_handle *out) {
	if (auto status = UI(); status != RI_OK)
		return status;
	if (!callback || !out)
		return RI_INVALID_ARGUMENT;
	auto &e = Engine::Get();
	auto it = e.profiles.find(profile);
	if (it == e.profiles.end())
		return RI_INVALID_HANDLE;
	if (!it->second.profile)
		return RI_NOT_READY;
	const auto id = e.Next();
	e.omnibars.emplace(
		id, std::make_unique<OmnibarSession>(id, profile, it->second.profile, callback, context));
	*out = id;
	return RI_OK;
}
ri_status OmnibarClose(ri_handle id) {
	if (auto status = UI(); status != RI_OK)
		return status;
	return Engine::Get().omnibars.erase(id) ? RI_OK : RI_INVALID_HANDLE;
}
ri_status OmnibarCancel(ri_handle id) {
	if (auto status = UI(); status != RI_OK)
		return status;
	auto &sessions = Engine::Get().omnibars;
	if (!sessions.contains(id))
		return RI_INVALID_HANDLE;
	sessions.at(id)->Cancel();
	return RI_OK;
}
ri_status OmnibarQuery(ri_handle id, uint64_t request, const char *text, size_t cursor,
					   ri_handle active) {
	if (auto status = UI(); status != RI_OK)
		return status;
	if (!text || !base::IsStringUTF8(text))
		return RI_INVALID_ARGUMENT;
	std::string value(text);
	if (cursor > value.size() || !base::IsStringUTF8(value.substr(0, cursor)))
		return RI_INVALID_ARGUMENT;
	auto &sessions = Engine::Get().omnibars;
	if (!sessions.contains(id))
		return RI_INVALID_HANDLE;
	auto &session = *sessions.at(id);
	auto *tab = active ? Find(active) : nullptr;
	if (active && (!tab || tab->profile() != session.profile))
		return RI_INVALID_HANDLE;
	session.BeginQuery();
	session.active_tab = active;
	session.request = request;
	session.text = base::UTF8ToUTF16(value);
	AutocompleteInput input(
		session.text, base::UTF8ToUTF16(value.substr(0, cursor)).size(),
		metrics::OmniboxEventProto::OTHER,
		session.controller->autocomplete_provider_client()->GetSchemeClassifier());
	if (tab)
		input.set_current_url(tab->contents()->GetLastCommittedURL());
	session.controller->Start(input);
	return RI_OK;
}
ri_status OmnibarAccept(ri_handle id, uint64_t generation, uint64_t candidate, ri_handle target,
						ri_handle *out) {
	if (auto status = UI(); status != RI_OK)
		return status;
	if (!out)
		return RI_INVALID_ARGUMENT;
	auto &e = Engine::Get();
	if (!e.omnibars.contains(id))
		return RI_INVALID_HANDLE;
	auto &session = *e.omnibars.at(id);
	auto it = session.snapshots.find(generation);
	if (it == session.snapshots.end() || candidate == 0 || candidate > it->second->size())
		return RI_CANCELLED;
	AutocompleteMatch match((*it->second)[candidate - 1]);
	if (match.takeover_action)
		return RI_UNSUPPORTED;
	auto *tab = target ? Find(target) : nullptr;
	if (target && (!tab || tab->profile() != session.profile))
		return RI_INVALID_HANDLE;
	if (match.search_terms_args)
		session.controller->SetMatchDestinationURL(&match);
	if (!match.destination_url.is_valid())
		return RI_NOT_READY;
	if (!target) {
		auto status = CreateTab(session.profile, "about:blank", &target);
		if (status != RI_OK)
			return status;
		tab = Find(target);
	}
	content::NavigationController::LoadURLParams params(match.destination_url);
	params.transition_type = match.transition;
	if (match.post_content) {
		params.load_type = content::NavigationController::LOAD_TYPE_HTTP_POST;
		params.post_data = network::ResourceRequestBody::CreateFromCopyOfBytes(
			base::as_byte_span(match.post_content->second));
		params.extra_headers = "Content-Type: " + match.post_content->first;
	}
	for (const auto &[name, value] : match.extra_headers) {
		if (!params.extra_headers.empty())
			params.extra_headers += "\r\n";
		params.extra_headers += name + ": " + value;
	}
	tab->NavigateMatch(params, session.text, match);
	session.Cancel();
	*out = target;
	return RI_OK;
}
ri_status FaviconOpen(ri_handle profile, ri_favicon_callback callback, void *context,
					  ri_handle *out) {
	if (auto status = UI(); status != RI_OK)
		return status;
	if (!callback || !out)
		return RI_INVALID_ARGUMENT;
	auto &e = Engine::Get();
	auto it = e.profiles.find(profile);
	if (it == e.profiles.end())
		return RI_INVALID_HANDLE;
	if (!it->second.profile)
		return RI_NOT_READY;
	const auto id = e.Next();
	e.favicons.emplace(
		id, std::make_unique<FaviconSession>(id, profile, it->second.profile, callback, context));
	*out = id;
	return RI_OK;
}
ri_status FaviconClose(ri_handle id) {
	if (auto status = UI(); status != RI_OK)
		return status;
	return Engine::Get().favicons.erase(id) ? RI_OK : RI_INVALID_HANDLE;
}
ri_status FaviconQuery(ri_handle id, uint64_t request, const char *page_url) {
	if (auto status = UI(); status != RI_OK)
		return status;
	if (!page_url || !base::IsStringUTF8(page_url))
		return RI_INVALID_ARGUMENT;
	GURL url(page_url);
	if (!url.is_valid())
		return RI_INVALID_ARGUMENT;
	auto &sessions = Engine::Get().favicons;
	if (!sessions.contains(id))
		return RI_INVALID_HANDLE;
	sessions.at(id)->Query(request, url);
	return RI_OK;
}
ri_status FaviconCancel(ri_handle id) {
	if (auto status = UI(); status != RI_OK)
		return status;
	auto &sessions = Engine::Get().favicons;
	if (!sessions.contains(id))
		return RI_INVALID_HANDLE;
	sessions.at(id)->Cancel();
	return RI_OK;
}
ri_status TabStop(ri_handle id) {
	if (auto status = UI(); status != RI_OK)
		return status;
	auto *tab = Find(id);
	if (!tab)
		return RI_INVALID_HANDLE;
	tab->contents()->Stop();
	return RI_OK;
}
ri_status TabSetMuted(ri_handle id, int muted) {
	if (auto status = UI(); status != RI_OK)
		return status;
	auto *tab = Find(id);
	if (!tab)
		return RI_INVALID_HANDLE;
	tab->contents()->SetAudioMuted(muted != 0);
	return RI_OK;
}
ri_status TabIsMuted(ri_handle id, int *muted) {
	if (auto status = UI(); status != RI_OK)
		return status;
	if (!muted)
		return RI_INVALID_ARGUMENT;
	auto *tab = Find(id);
	if (!tab)
		return RI_INVALID_HANDLE;
	*muted = tab->contents()->IsAudioMuted() ? 1 : 0;
	return RI_OK;
}
ri_status TabFind(ri_handle id, const char *query, int forward, int match_case, int find_next) {
	if (auto status = UI(); status != RI_OK)
		return status;
	if (!query || !base::IsStringUTF8(query))
		return RI_INVALID_ARGUMENT;
	auto *tab = Find(id);
	if (!tab)
		return RI_INVALID_HANDLE;
	tab->FindInPage(query, forward != 0, match_case != 0, find_next != 0);
	return RI_OK;
}
ri_status TabStopFind(ri_handle id, int clear_selection) {
	if (auto status = UI(); status != RI_OK)
		return status;
	auto *tab = Find(id);
	if (!tab)
		return RI_INVALID_HANDLE;
	tab->contents()->StopFinding(clear_selection ? content::STOP_FIND_ACTION_CLEAR_SELECTION
												 : content::STOP_FIND_ACTION_KEEP_SELECTION);
	return RI_OK;
}
ri_status TabRespondNavigationPolicy(uint64_t request_id, ri_navigation_policy_decision decision) {
	if (auto status = UI(); status != RI_OK)
		return status;
	if (decision != RI_NAV_DECISION_ALLOW && decision != RI_NAV_DECISION_CANCEL &&
		decision != RI_NAV_DECISION_OPEN_IN_NEW_TAB && decision != RI_NAV_DECISION_OPEN_IN_PEEK)
		return RI_INVALID_ARGUMENT;
	auto &pending = Engine::Get().pending_navigation_policies;
	auto it = pending.find(request_id);
	if (it == pending.end())
		return RI_INVALID_HANDLE;
	base::WeakPtr<RiNavigationPolicyThrottle> throttle = it->second;
	pending.erase(it);
	if (!throttle)
		return RI_INVALID_HANDLE;
	throttle->Resolve(decision);
	return RI_OK;
}
ri_status TabRespondPermission(uint64_t request_id, ri_permission_decision decision) {
	if (auto status = UI(); status != RI_OK)
		return status;
	if (decision != RI_PERMISSION_DENY && decision != RI_PERMISSION_ALLOW_ONCE &&
		decision != RI_PERMISSION_ALLOW_PERSISTENT)
		return RI_INVALID_ARGUMENT;
	auto &e = Engine::Get();
	auto it = e.pending_permissions.find(request_id);
	if (it == e.pending_permissions.end())
		return RI_INVALID_HANDLE;
	PendingPermissionRequest pending = std::move(it->second);
	e.pending_permissions.erase(it);
	auto *tab = Find(pending.tab);
	if (!tab) {
		std::move(pending.callback)
			.Run(blink::mojom::StreamDevicesSet(),
				 blink::mojom::MediaStreamRequestResult::PERMISSION_DENIED, nullptr);
		return RI_INVALID_HANDLE;
	}
	if (decision == RI_PERMISSION_DENY) {
		std::move(pending.callback)
			.Run(blink::mojom::StreamDevicesSet(),
				 blink::mojom::MediaStreamRequestResult::PERMISSION_DENIED, nullptr);
		return RI_OK;
	}
	const ri_permission_type current_type = pending.remaining_types.front();
	pending.remaining_types.pop_front();
	if (decision == RI_PERMISSION_ALLOW_PERSISTENT)
		pending.persist_types.push_back(current_type);
	else
		pending.allow_once_types.push_back(current_type);
	if (!pending.remaining_types.empty()) {
		const uint64_t next_request_id = e.Next();
		const ri_permission_type next_type = pending.remaining_types.front();
		const ri_handle profile_id = pending.profile;
		const ri_handle tab_id = pending.tab;
		const std::string origin_spec = pending.origin_spec;
		e.pending_permissions.emplace(next_request_id, std::move(pending));
		PendingEvent event{RI_PERMISSION_REQUESTED,		profile_id, tab_id,		0, next_request_id,
						   static_cast<int>(next_type), {},			origin_spec};
		e.Emit(std::move(event));
		return RI_OK;
	}
	GrantMediaAccess(tab->contents(), pending.request, std::move(pending.callback),
					 pending.persist_types, pending.allow_once_types);
	return RI_OK;
}
ri_status DownloadCancel(uint64_t download_id) {
	if (auto status = UI(); status != RI_OK)
		return status;
	auto &downloads = Engine::Get().downloads;
	auto it = downloads.find(download_id);
	if (it == downloads.end() || !it->second)
		return RI_INVALID_HANDLE;
	it->second->Cancel(true);
	return RI_OK;
}
ri_status DownloadPause(uint64_t download_id) {
	if (auto status = UI(); status != RI_OK)
		return status;
	auto &downloads = Engine::Get().downloads;
	auto it = downloads.find(download_id);
	if (it == downloads.end() || !it->second)
		return RI_INVALID_HANDLE;
	it->second->Pause();
	return RI_OK;
}
ri_status DownloadResume(uint64_t download_id) {
	if (auto status = UI(); status != RI_OK)
		return status;
	auto &downloads = Engine::Get().downloads;
	auto it = downloads.find(download_id);
	if (it == downloads.end() || !it->second)
		return RI_INVALID_HANDLE;
	it->second->Resume(true);
	return RI_OK;
}
ri_status TabSetZoom(ri_handle id, double factor) {
	if (auto status = UI(); status != RI_OK)
		return status;
	if (!std::isfinite(factor) || factor <= 0.0)
		return RI_INVALID_ARGUMENT;
	auto *tab = Find(id);
	if (!tab)
		return RI_INVALID_HANDLE;
	const double clamped =
		std::clamp(factor, blink::kMinimumBrowserZoomFactor, blink::kMaximumBrowserZoomFactor);
	content::HostZoomMap::SetZoomLevel(tab->contents(), blink::ZoomFactorToZoomLevel(clamped));
	tab->PublishZoomIfChanged();
	return RI_OK;
}
ri_status TabGetZoom(ri_handle id, double *factor) {
	if (auto status = UI(); status != RI_OK)
		return status;
	if (!factor)
		return RI_INVALID_ARGUMENT;
	auto *tab = Find(id);
	if (!tab)
		return RI_INVALID_HANDLE;
	*factor = blink::ZoomLevelToZoomFactor(content::HostZoomMap::GetZoomLevel(tab->contents()));
	return RI_OK;
}
ri_status TabShowDevTools(ri_handle id, int /*detached*/) {
	if (auto status = UI(); status != RI_OK)
		return status;
	auto *tab = Find(id);
	if (!tab)
		return RI_INVALID_HANDLE;
	DevToolsWindow::OpenDevToolsWindow(tab->contents(), DevToolsToggleAction::Show(),
									   DevToolsOpenedByAction::kMainMenuOrMainShortcut);
	return RI_OK;
}
ri_status TabCloseDevTools(ri_handle id) {
	if (auto status = UI(); status != RI_OK)
		return status;
	auto *tab = Find(id);
	if (!tab)
		return RI_INVALID_HANDLE;
	if (auto *win = DevToolsWindow::GetInstanceForInspectedWebContents(tab->contents()))
		static_cast<DevToolsUIBindings::Delegate *>(win)->CloseWindow();
	return RI_OK;
}
ri_status TabInspectElementAt(ri_handle id, int x, int y) {
	if (auto status = UI(); status != RI_OK)
		return status;
	auto *tab = Find(id);
	if (!tab)
		return RI_INVALID_HANDLE;
	auto *frame = tab->contents()->GetPrimaryMainFrame();
	if (!frame || !frame->IsRenderFrameLive())
		return RI_NOT_READY;
	DevToolsWindow::InspectElement(frame, x, y);
	return RI_OK;
}
ri_status TabExecuteEditCommand(ri_handle tab_id, const char *command) {
	if (auto status = UI(); status != RI_OK)
		return status;
	auto *tab = Find(tab_id);
	if (!tab)
		return RI_INVALID_HANDLE;
	return tab->ExecuteEditCommand(command);
}
ri_status TabContextMenuExecute(ri_handle tab_id, uint64_t request_id,
								ri_context_menu_action action, int32_t dynamic_command_id,
								ri_handle *out_tab) {
	if (auto status = UI(); status != RI_OK)
		return status;
	auto *tab = Find(tab_id);
	if (!tab)
		return RI_INVALID_HANDLE;
	return tab->ContextMenuExecute(request_id, action, dynamic_command_id, out_tab);
}
ri_status TabContextMenuDismiss(ri_handle tab_id, uint64_t request_id) {
	if (auto status = UI(); status != RI_OK)
		return status;
	auto *tab = Find(tab_id);
	if (!tab)
		return RI_INVALID_HANDLE;
	return tab->ContextMenuDismiss(request_id);
}
const ri_api_v2 kAPIv2 = [] {
	ri_api_v2 api{};
	api.struct_size = sizeof(api);
	api.api_version = RI_API_VERSION_2;
	api.get_info = Info;
	api.set_event_callback = SetCallback;
	api.profile_open = OpenProfile;
	api.profile_close = CloseProfile;
	api.tab_create = CreateTab;
	api.tab_close = CloseTab;
	api.tab_attach = Attach;
	api.tab_detach = Detach;
	api.tab_set_visible = Visible;
	api.tab_focus = Focus;
	api.tab_resign_focus = TabResignFocus;
	api.tab_navigate = Navigate;
	api.tab_stop = TabStop;
	api.tab_reload = ReloadV2;
	api.tab_back = Back;
	api.tab_forward = Forward;
	api.tab_set_muted = TabSetMuted;
	api.tab_is_muted = TabIsMuted;
	api.tab_respond_navigation_policy = TabRespondNavigationPolicy;
	api.tab_find = TabFind;
	api.tab_stop_find = TabStopFind;
	api.tab_execute_edit_command = TabExecuteEditCommand;
	api.tab_respond_permission = TabRespondPermission;
	api.download_cancel = DownloadCancel;
	api.download_pause = DownloadPause;
	api.download_resume = DownloadResume;
	api.tab_set_zoom = TabSetZoom;
	api.tab_get_zoom = TabGetZoom;
	api.tab_show_devtools = TabShowDevTools;
	api.tab_close_devtools = TabCloseDevTools;
	api.tab_inspect_element_at = TabInspectElementAt;
	api.tab_evaluate_javascript = Evaluate;
	api.request_quit = Quit;
	api.omnibar_open = OmnibarOpen;
	api.omnibar_close = OmnibarClose;
	api.omnibar_query = OmnibarQuery;
	api.omnibar_cancel = OmnibarCancel;
	api.omnibar_accept = OmnibarAccept;
	api.favicon_open = FaviconOpen;
	api.favicon_close = FaviconClose;
	api.favicon_query = FaviconQuery;
	api.favicon_cancel = FaviconCancel;
	api.tab_context_menu_execute = TabContextMenuExecute;
	api.tab_context_menu_dismiss = TabContextMenuDismiss;
	return api;
}();
} // namespace
bool IsSDKWebContents(content::WebContents *contents) {
	for (const auto &[id, tab] : Engine::Get().tabs)
		if (tab->contents() == contents)
			return true;
	return false;
}
void EmitApplicationEvent(ri_event_type type, std::string url) {
	Engine::Get().Emit({type, 0, 0, 0, 0, RI_OK, {}, std::move(url)});
}
void ShutdownSDK() {
	auto &e = Engine::Get();
	e.callback = nullptr;
	e.context = nullptr;
	++e.callback_epoch;
	ApplicationEventCallbackChanged(false);
	e.favicons.clear();
	e.omnibars.clear();
	e.tabs.clear();
	e.pending_permissions.clear();
	e.pending_navigation_policies.clear();
	e.profiles.clear();
	e.downloads.clear();
}
} // namespace riarc
extern "C" const void *ri_get_api_versioned(uint32_t version) {
	return version == RI_API_VERSION_2 ? &riarc::kAPIv2 : nullptr;
}
extern "C" __attribute__((visibility("default"))) ri_status
ri_engine_run(const ri_engine_config *config) {
	if (!config || config->struct_size < sizeof(ri_engine_config) || !config->on_engine_ready ||
		config->argc <= 0 || !config->argv)
		return RI_INVALID_ARGUMENT;
	riarc::SetForwardEngineConfig(config);
	return riarc::platform::RunEngineMain(config->argc, config->argv) == 0 ? RI_OK : RI_FAILED;
}
