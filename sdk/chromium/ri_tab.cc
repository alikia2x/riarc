#include "riarc/sdk/chromium/ri_sdk_internal.h"

#include "base/functional/bind.h"
#include "base/json/json_writer.h"
#include "base/process/kill.h"
#include "base/strings/string_util.h"
#include "base/strings/utf_string_conversions.h"
#include "base/task/single_thread_task_runner.h"
#include "base/values.h"
#include "chrome/browser/devtools/devtools_window.h"
#include "chrome/browser/favicon/favicon_utils.h"
#include "chrome/browser/history/history_tab_helper.h"
#include "chrome/browser/permissions/one_time_permissions_tracker_helper.h"
#include "chrome/browser/printing/print_view_manager_common.h"
#include "chrome/browser/printing/printing_init.h"
#include "chrome/browser/profiles/profile.h"
#include "chrome/browser/ui/omnibox/chrome_omnibox_client.h"
#include "components/favicon/content/content_favicon_driver.h"
#include "components/input/native_web_keyboard_event.h"
#include "content/public/browser/devtools_agent_host.h"
#include "content/public/browser/favicon_status.h"
#include "content/public/browser/host_zoom_map.h"
#include "content/public/browser/keyboard_event_processing_result.h"
#include "content/public/browser/navigation_entry.h"
#include "content/public/browser/navigation_handle.h"
#include "content/public/browser/navigation_throttle_registry.h"
#include "content/public/browser/page_navigator.h"
#include "content/public/browser/render_frame_host.h"
#include "content/public/browser/render_process_host.h"
#include "content/public/browser/render_widget_host.h"
#include "content/public/browser/site_instance.h"
#include "content/public/browser/web_contents.h"
#include "content/public/common/isolated_world_ids.h"
#include "content/public/common/referrer.h"
#include "content/public/common/stop_find_action.h"
#include "printing/buildflags/buildflags.h"
#include "riarc/sdk/chromium/ri_chrome_main_extra_parts.h"
#include "riarc/sdk/chromium/ri_platform.h"
#include "third_party/blink/public/common/page/page_zoom.h"
#include "third_party/blink/public/mojom/frame/find_in_page.mojom.h"
#include "ui/base/page_transition_types.h"
#include "ui/gfx/image/image.h"
#include "url/gurl.h"
#include <algorithm>
#include <cmath>
#include <limits>
#include <string_view>
#include <utility>

namespace riarc::sdk {
namespace {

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

} // namespace

RiNavigationPolicyThrottle::RiNavigationPolicyThrottle(
	content::NavigationThrottleRegistry &registry, base::WeakPtr<Tab> tab, ri_handle profile_id,
	ri_handle tab_id, int64_t navigation_id, std::string tab_visible_url)
	: content::NavigationThrottle(registry), tab_(std::move(tab)), profile_id_(profile_id),
	  tab_id_(tab_id), navigation_id_(navigation_id), tab_visible_url_(std::move(tab_visible_url)) {
}

RiNavigationPolicyThrottle::~RiNavigationPolicyThrottle() {
	CancelRegistration();
}

content::NavigationThrottle::ThrottleCheckResult
RiNavigationPolicyThrottle::RequestPolicyOrProceed(bool is_start) {
	CancelRegistration();
	auto &e = Engine::Get();
	if (!e.callback) {
		if (is_start && tab_)
			tab_->CommitDeferredNavigationStart(navigation_id_, navigation_handle()->GetURL());
		return PROCEED;
	}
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

content::NavigationThrottle::ThrottleCheckResult RiNavigationPolicyThrottle::WillStartRequest() {
	return RequestPolicyOrProceed(true);
}

content::NavigationThrottle::ThrottleCheckResult RiNavigationPolicyThrottle::WillRedirectRequest() {
	return RequestPolicyOrProceed(false);
}

const char *RiNavigationPolicyThrottle::GetNameForLogging() {
	return "RiNavigationPolicyThrottle";
}

void RiNavigationPolicyThrottle::Resolve(ri_navigation_policy_decision decision) {
	request_id_ = 0;
	if (decision == RI_NAV_DECISION_ALLOW) {
		if (tab_)
			tab_->CommitDeferredNavigationStart(navigation_id_, navigation_handle()->GetURL());
		Resume();
	} else {
		CancelDeferredNavigation(CANCEL_AND_IGNORE);
	}
}

void RiNavigationPolicyThrottle::CancelDeferred() {
	request_id_ = 0;
	CancelDeferredNavigation(CANCEL_AND_IGNORE);
}

void RiNavigationPolicyThrottle::CancelRegistration() {
	if (request_id_ != 0) {
		Engine::Get().pending_navigation_policies.erase(request_id_);
		request_id_ = 0;
	}
}

Tab::Tab(ri_handle id, ri_handle profile, std::unique_ptr<content::WebContents> contents)
	: content::WebContentsObserver(contents.get()), id_(id), profile_(profile),
	  contents_(std::move(contents)) {
	contents_->SetDelegate(this);
	HistoryTabHelper::CreateForWebContents(contents_.get());
	OneTimePermissionsTrackerHelper::CreateForWebContents(contents_.get());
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
	Engine::Get().EnsureDevToolsObserver();
}

Tab::~Tab() {
	CancelActiveContextMenu();
	CancelPendingPermissions();
	CancelPendingNavigationPolicies();
	ResetHangState();
	zoom_subscription_ = {};
	weak_.InvalidateWeakPtrs();
	favicon::ContentFaviconDriver::FromWebContents(contents_.get())->RemoveObserver(this);
	contents_->SetDelegate(nullptr);
	platform::DetachWebContentsView(contents_.get());
	Observe(nullptr);
}

void Tab::PublishCurrentFavicon() {
	auto *driver = favicon::ContentFaviconDriver::FromWebContents(contents_.get());
	auto *entry = contents_->GetController().GetLastCommittedEntry();
	if (driver->FaviconIsValid() && entry)
		PublishFavicon(entry->GetFavicon().url, driver->GetFavicon());
}

void Tab::OnFaviconUpdated(favicon::FaviconDriver *driver, NotificationIconType type,
						   const GURL &url, bool, const gfx::Image &image) {
	if (type == NON_TOUCH_16_DIP && driver->GetActiveURL() == contents_->GetVisibleURL())
		PublishFavicon(url, image);
}

void Tab::PublishFavicon(const GURL &url, const gfx::Image &image) {
	PendingEvent event{RI_FAVICON_CHANGED, profile_, id_, 0, 0, RI_OK, {}, url.spec()};
	event.document_epoch = document_epoch_;
	event.favicon_png = EncodeFaviconPNG(image);
	Engine::Get().Emit(std::move(event));
}

void Tab::Event(ri_event_type type, int code, std::string text, uint64_t request,
				ri_handle related) {
	Engine::Get().Emit({type, profile_, id_, related, request, code, std::move(text),
						contents_->GetVisibleURL().spec()});
}

void Tab::EmitPopupCreated(ri_handle child_id, const GURL &url, WindowOpenDisposition disposition) {
	PendingEvent event{
		RI_POPUP_CREATED, profile_, id_, child_id, 0, PopupDispositionCode(disposition), {},
		url.spec()};
	event.boolean_flag = (disposition == WindowOpenDisposition::NEW_BACKGROUND_TAB) ? 1 : 0;
	Engine::Get().Emit(std::move(event));
}

void Tab::ResetHangState() {
	hang_monitor_restarter_.Reset();
	hung_widget_key_.reset();
	hung_widget_is_primary_main_frame_ = false;
	is_unresponsive_ = false;
}

void Tab::ApplyDeferredNavigationStart(const GURL &url) {
	ResetHangState();
	++document_epoch_;
	last_error_ = 0;
	has_unstopped_started_navigation_ = true;
	PublishFavicon({}, {});
	Engine::Get().Emit({RI_NAVIGATION_STARTED, profile_, id_, 0, 0, 0, {}, url.spec()});
}

void Tab::CommitDeferredNavigationStart(int64_t navigation_id, const GURL &url) {
	if (deferred_start_navigation_ids_.erase(navigation_id) == 0)
		return;
	ApplyDeferredNavigationStart(url);
}

bool Tab::ShouldCheckNavigationPolicy(content::NavigationHandle &navigation) {
	return navigation.IsInPrimaryMainFrame() && !navigation.IsSameDocument() &&
		   !navigation.IsPageActivation() && navigation.IsRendererInitiated() &&
		   navigation.HasUserGesture() && navigation.GetURL().SchemeIsHTTPOrHTTPS() &&
		   ui::PageTransitionCoreTypeIs(navigation.GetPageTransition(), ui::PAGE_TRANSITION_LINK);
}

void Tab::AddNavigationPolicyThrottle(content::NavigationThrottleRegistry &registry) {
	content::NavigationHandle &handle = registry.GetNavigationHandle();
	const int64_t nav_id = handle.GetNavigationId();
	auto throttle = std::make_unique<RiNavigationPolicyThrottle>(
		registry, weak_.GetWeakPtr(), profile_, id_, nav_id, contents_->GetVisibleURL().spec());
	registry.AddThrottle(std::move(throttle));
}

void Tab::DidStartNavigation(content::NavigationHandle *navigation) {
	if (!navigation->IsInPrimaryMainFrame())
		return;
	CancelActiveContextMenu();
	if (ShouldCheckNavigationPolicy(*navigation)) {
		deferred_start_navigation_ids_.insert(navigation->GetNavigationId());
		return;
	}
	if (!navigation->IsSameDocument()) {
		ResetHangState();
	}
	++document_epoch_;
	last_error_ = 0;
	has_unstopped_started_navigation_ = true;
	if (!navigation->IsSameDocument())
		PublishFavicon({}, {});
	Engine::Get().Emit(
		{RI_NAVIGATION_STARTED, profile_, id_, 0, 0, 0, {}, navigation->GetURL().spec()});
}

void Tab::PublishNavigationState() {
	auto &controller = contents_->GetController();
	const int flags = (controller.CanGoBack() ? RI_NAV_CAN_GO_BACK : 0) |
					  (controller.CanGoForward() ? RI_NAV_CAN_GO_FORWARD : 0) |
					  (contents_->IsLoading() ? RI_NAV_IS_LOADING : 0);
	Event(RI_NAV_STATE_CHANGED, flags);
}

void Tab::NavigationStateChanged(content::WebContents *, content::InvalidateTypes) {
	PublishNavigationState();
}

void Tab::DidStartLoading() {
	PublishNavigationState();
}

void Tab::LoadProgressChanged(double progress) {
	PendingEvent event{RI_LOAD_PROGRESS_CHANGED,		 profile_, id_, 0, 0, 0, {},
					   contents_->GetVisibleURL().spec()};
	event.progress = progress;
	Engine::Get().Emit(std::move(event));
}

void Tab::OnZoomLevelChanged(const content::HostZoomMap::ZoomLevelChange &) {
	PublishZoomIfChanged();
}

void Tab::PublishZoomIfChanged() {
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

void Tab::NavigateMatch(const content::NavigationController::LoadURLParams &params,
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

void Tab::DidFinishNavigation(content::NavigationHandle *navigation) {
	if (!navigation->IsInPrimaryMainFrame())
		return;
	const int64_t nav_id = navigation->GetNavigationId();
	if (deferred_start_navigation_ids_.erase(nav_id) > 0) {
		if (!navigation->HasCommitted()) {
			PublishNavigationState();
			return;
		}
		ApplyDeferredNavigationStart(navigation->GetURL());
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

void Tab::DidStopLoading() {
	if (!has_unstopped_started_navigation_) {
		PublishNavigationState();
		return;
	}
	has_unstopped_started_navigation_ = false;
	Event(RI_NAVIGATION_FINISHED, last_error_);
	PublishNavigationState();
}

void Tab::TitleWasSet(content::NavigationEntry *) {
	Event(RI_TITLE_CHANGED, 0, base::UTF16ToUTF8(contents_->GetTitle()));
}

void Tab::OnAudioStateChanged(bool audible) {
	PendingEvent event{RI_AUDIO_STATE_CHANGED,			 profile_, id_, 0, 0, 0, {},
					   contents_->GetVisibleURL().spec()};
	event.boolean_flag = audible ? 1 : 0;
	Engine::Get().Emit(std::move(event));
}

void Tab::PrimaryMainFrameRenderProcessGone(base::TerminationStatus status) {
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
	CancelPendingNavigationPolicies();
	ResetHangState();
	Event(RI_RENDERER_TERMINATED, reason);
}

void Tab::RendererUnresponsive(content::WebContents *source,
							   content::RenderWidgetHost *render_widget_host,
							   base::RepeatingClosure hang_monitor_restarter) {
	if (source != contents_.get())
		return;
	std::optional<HungWidgetKey> key;
	if (render_widget_host && render_widget_host->GetProcess()) {
		key = HungWidgetKey{render_widget_host->GetProcess()->GetDeprecatedID(),
							render_widget_host->GetRoutingID()};
	}
	auto *main_rfh = contents_->GetPrimaryMainFrame();
	const bool is_primary_main =
		main_rfh && render_widget_host && main_rfh->GetRenderWidgetHost() == render_widget_host;
	if (is_unresponsive_ && hung_widget_is_primary_main_frame_ && !is_primary_main)
		return;
	hang_monitor_restarter_ = std::move(hang_monitor_restarter);
	hung_widget_key_ = key;
	hung_widget_is_primary_main_frame_ = is_primary_main;
	if (!is_unresponsive_) {
		is_unresponsive_ = true;
		Event(RI_RENDERER_UNRESPONSIVE);
	}
}

void Tab::RendererResponsive(content::WebContents *source,
							 content::RenderWidgetHost *render_widget_host) {
	if (source != contents_.get() || !is_unresponsive_)
		return;
	if (hung_widget_key_.has_value() && render_widget_host && render_widget_host->GetProcess()) {
		const HungWidgetKey key{render_widget_host->GetProcess()->GetDeprecatedID(),
								render_widget_host->GetRoutingID()};
		if (key != *hung_widget_key_)
			return;
	}
	ResetHangState();
	Event(RI_RENDERER_RESPONSIVE);
}

ri_status Tab::WaitForRenderer() {
	auto restarter = std::move(hang_monitor_restarter_);
	ResetHangState();
	if (restarter) {
		restarter.Run();
	}
	return RI_OK;
}

void Tab::SyncDevToolsState() {
	const bool is_open =
		DevToolsWindow::GetInstanceForInspectedWebContents(contents_.get()) != nullptr;
	if (is_open == last_devtools_open_)
		return;
	last_devtools_open_ = is_open;
	PendingEvent event{RI_DEVTOOLS_STATE_CHANGED,		 profile_, id_, 0, 0, 0, {},
					   contents_->GetVisibleURL().spec()};
	event.boolean_flag = is_open ? 1 : 0;
	Engine::Get().Emit(std::move(event));
}

void Tab::RenderFrameDeleted(content::RenderFrameHost *render_frame_host) {
	if (active_context_menu_ && active_context_menu_->rfh_id == render_frame_host->GetGlobalId()) {
		CancelActiveContextMenu();
	}
	CancelPendingPermissions(render_frame_host->GetGlobalId());
	if (is_unresponsive_ && !hung_widget_is_primary_main_frame_ && hung_widget_key_.has_value()) {
		if (auto *rwh = render_frame_host->GetRenderWidgetHost(); rwh && rwh->GetProcess()) {
			const HungWidgetKey key{rwh->GetProcess()->GetDeprecatedID(), rwh->GetRoutingID()};
			if (key == *hung_widget_key_) {
				ResetHangState();
				Event(RI_RENDERER_RESPONSIVE);
			}
		}
	}
}

SdkDevToolsObserver::SdkDevToolsObserver() {
	content::DevToolsAgentHost::AddObserver(this);
}

SdkDevToolsObserver::~SdkDevToolsObserver() {
	content::DevToolsAgentHost::RemoveObserver(this);
}

bool SdkDevToolsObserver::ShouldForceDevToolsAgentHostCreation() {
	return false;
}

void SdkDevToolsObserver::DevToolsAgentHostAttached(content::DevToolsAgentHost *agent_host) {
	if (!agent_host)
		return;
	if (auto *tab = Engine::Get().FindTabByContents(agent_host->GetWebContents())) {
		tab->SyncDevToolsState();
	}
}

void SdkDevToolsObserver::DevToolsAgentHostDetached(content::DevToolsAgentHost *agent_host) {
	ScheduleDevToolsStateSync(agent_host);
}

void SdkDevToolsObserver::DevToolsAgentHostDestroyed(content::DevToolsAgentHost *agent_host) {
	ScheduleDevToolsStateSync(agent_host);
}

void SdkDevToolsObserver::ScheduleDevToolsStateSync(content::DevToolsAgentHost *agent_host) {
	if (!agent_host)
		return;
	auto *tab = Engine::Get().FindTabByContents(agent_host->GetWebContents());
	if (!tab)
		return;
	tab->SyncDevToolsState();
	if (tab->last_devtools_open()) {
		// DevToolsUIBindings::~DevToolsUIBindings detaches the agent host
		// immediately before destroying its delegate (DevToolsWindow).
		// Re-check on the next UI turn once ~DevToolsWindow completes.
		const ri_handle tab_id = tab->id();
		base::SingleThreadTaskRunner::GetCurrentDefault()->PostTask(
			FROM_HERE, base::BindOnce(
						   [](ri_handle id) {
							   if (auto *target = Engine::Get().FindTab(id))
								   target->SyncDevToolsState();
						   },
						   tab_id));
	}
}

void Tab::FindInPage(const char *query, bool forward, bool match_case, bool find_next) {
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

void Tab::FindReply(content::WebContents *web_contents, int request_id, int number_of_matches,
					const gfx::Rect &, int active_match_ordinal, bool final_update) {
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

void Tab::CancelPendingNavigationPolicies() {
	Engine::Get().CancelAllThrottlesForTab(id_);
}

void Tab::CloseContents(content::WebContents *) {
	Event(RI_CLOSE_REQUESTED);
}

content::WebContents *
Tab::OpenURLFromTab(content::WebContents *source, const content::OpenURLParams &params,
					base::OnceCallback<void(content::NavigationHandle &)> callback) {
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
		const ri_handle new_id =
			OpenNewTab(content::NavigationController::LoadURLParams(params),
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

content::WebContents *Tab::AddNewContents(content::WebContents *,
										  std::unique_ptr<content::WebContents> contents,
										  const GURL &target_url, WindowOpenDisposition disposition,
										  const blink::mojom::WindowFeatures &, bool,
										  bool *blocked) {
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

void Tab::Evaluate(uint64_t request, const char *script) {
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
Tab::PreHandleKeyboardEvent(content::WebContents *, const input::NativeWebKeyboardEvent &) {
	return content::KeyboardEventProcessingResult::NOT_HANDLED;
}

bool Tab::HandleKeyboardEvent(content::WebContents *, const input::NativeWebKeyboardEvent &event) {
	return platform::HandleUnhandledKeyboardEvent(contents_.get(), event);
}

ri_handle Tab::OpenNewTab(const content::NavigationController::LoadURLParams &navigation,
						  content::SiteInstance *site_instance,
						  base::OnceCallback<void(content::NavigationHandle &)> callback,
						  std::optional<WindowOpenDisposition> popup_disposition) {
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

ri_status Tab::ExecuteEditCommand(const char *command) {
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

ri_status CreateTab(ri_handle profile, const char *url, ri_handle *out) {
	if (auto status = Engine::UI(); status != RI_OK)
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
	if (auto status = Engine::UI(); status != RI_OK)
		return status;
	return Engine::Get().tabs.erase(id) ? RI_OK : RI_INVALID_HANDLE;
}

ri_status Attach(ri_handle id, void *parent) {
	if (auto status = Engine::UI(); status != RI_OK)
		return status;
	auto *tab = Engine::Get().FindTab(id);
	if (!tab)
		return RI_INVALID_HANDLE;
	if (!parent)
		tab->CancelActiveContextMenu();
	platform::AttachWebContentsView(tab->contents(), parent);
	return RI_OK;
}

ri_status Detach(ri_handle tab) {
	return Attach(tab, nullptr);
}

ri_status Visible(ri_handle id, int visible) {
	if (auto status = Engine::UI(); status != RI_OK)
		return status;
	auto *tab = Engine::Get().FindTab(id);
	if (!tab)
		return RI_INVALID_HANDLE;
	platform::SetWebContentsViewVisible(tab->contents(), visible != 0);
	return RI_OK;
}

ri_status Focus(ri_handle id) {
	if (auto status = Engine::UI(); status != RI_OK)
		return status;
	auto *tab = Engine::Get().FindTab(id);
	if (!tab)
		return RI_INVALID_HANDLE;
	tab->contents()->Focus();
	return RI_OK;
}

ri_status TabResignFocus(ri_handle id) {
	if (auto status = Engine::UI(); status != RI_OK)
		return status;
	auto *tab = Engine::Get().FindTab(id);
	if (!tab)
		return RI_INVALID_HANDLE;
	platform::ResignFocusWebContentsView(tab->contents());
	return RI_OK;
}

ri_status Navigate(ri_handle id, const char *url) {
	if (auto status = Engine::UI(); status != RI_OK)
		return status;
	if (!url || !GURL(url).is_valid())
		return RI_INVALID_ARGUMENT;
	auto *tab = Engine::Get().FindTab(id);
	if (!tab)
		return RI_INVALID_HANDLE;
	tab->contents()->GetController().LoadURL(GURL(url), content::Referrer(),
											 ui::PAGE_TRANSITION_TYPED, {});
	return RI_OK;
}

ri_status Back(ri_handle id) {
	if (auto status = Engine::UI(); status != RI_OK)
		return status;
	auto *tab = Engine::Get().FindTab(id);
	if (!tab)
		return RI_INVALID_HANDLE;
	if (!tab->contents()->GetController().CanGoBack())
		return RI_NOT_READY;
	tab->contents()->GetController().GoBack();
	return RI_OK;
}

ri_status Forward(ri_handle id) {
	if (auto status = Engine::UI(); status != RI_OK)
		return status;
	auto *tab = Engine::Get().FindTab(id);
	if (!tab)
		return RI_INVALID_HANDLE;
	if (!tab->contents()->GetController().CanGoForward())
		return RI_NOT_READY;
	tab->contents()->GetController().GoForward();
	return RI_OK;
}

ri_status ReloadV2(ri_handle id, int ignore_cache) {
	if (auto status = Engine::UI(); status != RI_OK)
		return status;
	auto *tab = Engine::Get().FindTab(id);
	if (!tab)
		return RI_INVALID_HANDLE;
	tab->contents()->GetController().Reload(
		ignore_cache ? content::ReloadType::BYPASSING_CACHE : content::ReloadType::NORMAL, false);
	return RI_OK;
}

ri_status TabStop(ri_handle id) {
	if (auto status = Engine::UI(); status != RI_OK)
		return status;
	auto *tab = Engine::Get().FindTab(id);
	if (!tab)
		return RI_INVALID_HANDLE;
	tab->contents()->Stop();
	return RI_OK;
}

ri_status TabSetMuted(ri_handle id, int muted) {
	if (auto status = Engine::UI(); status != RI_OK)
		return status;
	auto *tab = Engine::Get().FindTab(id);
	if (!tab)
		return RI_INVALID_HANDLE;
	tab->contents()->SetAudioMuted(muted != 0);
	return RI_OK;
}

ri_status TabIsMuted(ri_handle id, int *muted) {
	if (auto status = Engine::UI(); status != RI_OK)
		return status;
	if (!muted)
		return RI_INVALID_ARGUMENT;
	auto *tab = Engine::Get().FindTab(id);
	if (!tab)
		return RI_INVALID_HANDLE;
	*muted = tab->contents()->IsAudioMuted() ? 1 : 0;
	return RI_OK;
}

ri_status TabRespondNavigationPolicy(uint64_t request_id, ri_navigation_policy_decision decision) {
	if (auto status = Engine::UI(); status != RI_OK)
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

ri_status TabFind(ri_handle id, const char *query, int forward, int match_case, int find_next) {
	if (auto status = Engine::UI(); status != RI_OK)
		return status;
	if (!query || !base::IsStringUTF8(query))
		return RI_INVALID_ARGUMENT;
	auto *tab = Engine::Get().FindTab(id);
	if (!tab)
		return RI_INVALID_HANDLE;
	tab->FindInPage(query, forward != 0, match_case != 0, find_next != 0);
	return RI_OK;
}

ri_status TabStopFind(ri_handle id, int clear_selection) {
	if (auto status = Engine::UI(); status != RI_OK)
		return status;
	auto *tab = Engine::Get().FindTab(id);
	if (!tab)
		return RI_INVALID_HANDLE;
	tab->contents()->StopFinding(clear_selection ? content::STOP_FIND_ACTION_CLEAR_SELECTION
												 : content::STOP_FIND_ACTION_KEEP_SELECTION);
	return RI_OK;
}

ri_status TabExecuteEditCommand(ri_handle tab_id, const char *command) {
	if (auto status = Engine::UI(); status != RI_OK)
		return status;
	auto *tab = Engine::Get().FindTab(tab_id);
	if (!tab)
		return RI_INVALID_HANDLE;
	return tab->ExecuteEditCommand(command);
}

ri_status TabSetZoom(ri_handle id, double factor) {
	if (auto status = Engine::UI(); status != RI_OK)
		return status;
	if (!std::isfinite(factor) || factor <= 0.0)
		return RI_INVALID_ARGUMENT;
	auto *tab = Engine::Get().FindTab(id);
	if (!tab)
		return RI_INVALID_HANDLE;
	const double clamped =
		std::clamp(factor, blink::kMinimumBrowserZoomFactor, blink::kMaximumBrowserZoomFactor);
	content::HostZoomMap::SetZoomLevel(tab->contents(), blink::ZoomFactorToZoomLevel(clamped));
	tab->PublishZoomIfChanged();
	return RI_OK;
}

ri_status TabGetZoom(ri_handle id, double *factor) {
	if (auto status = Engine::UI(); status != RI_OK)
		return status;
	if (!factor)
		return RI_INVALID_ARGUMENT;
	auto *tab = Engine::Get().FindTab(id);
	if (!tab)
		return RI_INVALID_HANDLE;
	*factor = blink::ZoomLevelToZoomFactor(content::HostZoomMap::GetZoomLevel(tab->contents()));
	return RI_OK;
}

ri_status TabShowDevTools(ri_handle id, int /*detached*/) {
	if (auto status = Engine::UI(); status != RI_OK)
		return status;
	auto *tab = Engine::Get().FindTab(id);
	if (!tab)
		return RI_INVALID_HANDLE;
	platform::EnsureBookmarksMenuPlaceholder();
	DevToolsWindow::OpenDevToolsWindow(tab->contents(), DevToolsToggleAction::Show(),
									   DevToolsOpenedByAction::kMainMenuOrMainShortcut);
	return RI_OK;
}

ri_status TabCloseDevTools(ri_handle id) {
	if (auto status = Engine::UI(); status != RI_OK)
		return status;
	auto *tab = Engine::Get().FindTab(id);
	if (!tab)
		return RI_INVALID_HANDLE;
	if (auto *win = DevToolsWindow::GetInstanceForInspectedWebContents(tab->contents()))
		static_cast<DevToolsUIBindings::Delegate *>(win)->CloseWindow();
	return RI_OK;
}

ri_status TabInspectElementAt(ri_handle id, int x, int y) {
	if (auto status = Engine::UI(); status != RI_OK)
		return status;
	auto *tab = Engine::Get().FindTab(id);
	if (!tab)
		return RI_INVALID_HANDLE;
	auto *frame = tab->contents()->GetPrimaryMainFrame();
	if (!frame || !frame->IsRenderFrameLive())
		return RI_NOT_READY;
	DevToolsWindow::InspectElement(frame, x, y);
	return RI_OK;
}

ri_status TabIsDevToolsOpen(ri_handle id, int *is_open) {
	if (auto status = Engine::UI(); status != RI_OK)
		return status;
	if (!is_open)
		return RI_INVALID_ARGUMENT;
	auto *tab = Engine::Get().FindTab(id);
	if (!tab)
		return RI_INVALID_HANDLE;
	*is_open = DevToolsWindow::GetInstanceForInspectedWebContents(tab->contents()) ? 1 : 0;
	return RI_OK;
}

ri_status TabWaitForRenderer(ri_handle id) {
	if (auto status = Engine::UI(); status != RI_OK)
		return status;
	auto *tab = Engine::Get().FindTab(id);
	if (!tab)
		return RI_INVALID_HANDLE;
	return tab->WaitForRenderer();
}

ri_status Evaluate(ri_handle id, uint64_t request, const char *script) {
	if (auto status = Engine::UI(); status != RI_OK)
		return status;
	if (!script)
		return RI_INVALID_ARGUMENT;
	auto *tab = Engine::Get().FindTab(id);
	if (!tab)
		return RI_INVALID_HANDLE;
	if (!tab->contents()->GetPrimaryMainFrame()->IsRenderFrameLive())
		return RI_NOT_READY;
	tab->Evaluate(request, script);
	return RI_OK;
}

} // namespace riarc::sdk

namespace riarc {

void MaybeAddSDKNavigationThrottles(content::NavigationThrottleRegistry &registry) {
	content::NavigationHandle &handle = registry.GetNavigationHandle();
	auto *tab = sdk::Engine::Get().FindTabByContents(handle.GetWebContents());
	if (!tab || !sdk::Tab::ShouldCheckNavigationPolicy(handle))
		return;
	tab->AddNavigationPolicyThrottle(registry);
}

} // namespace riarc
