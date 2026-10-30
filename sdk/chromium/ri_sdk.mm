#include "base/files/file_path.h"
#include "base/functional/bind.h"
#include "base/json/json_writer.h"
#include "base/memory/raw_ptr.h"
#include "base/memory/weak_ptr.h"
#include "base/no_destructor.h"
#include "base/process/kill.h"
#include "base/strings/utf_string_conversions.h"
#include "base/task/single_thread_task_runner.h"
#include "base/values.h"
#include "base/version_info/version_info.h"
#include "chrome/browser/browser_process.h"
#include "chrome/browser/favicon/favicon_utils.h"
#include "chrome/browser/lifetime/application_lifetime.h"
#include "chrome/browser/profiles/keep_alive/profile_keep_alive_types.h"
#include "chrome/browser/profiles/keep_alive/scoped_profile_keep_alive.h"
#include "chrome/browser/profiles/profile.h"
#include "chrome/browser/profiles/profile_manager.h"
#include "components/favicon/content/content_favicon_driver.h"
#include "components/favicon/core/favicon_driver_observer.h"
#include "content/public/browser/browser_thread.h"
#include "content/public/browser/navigation_controller.h"
#include "content/public/browser/navigation_handle.h"
#include "content/public/browser/render_frame_host.h"
#include "content/public/browser/web_contents.h"
#include "content/public/browser/web_contents_delegate.h"
#include "content/public/browser/web_contents_observer.h"
#include "content/public/common/isolated_world_ids.h"
#include "content/public/common/referrer.h"
#include "riarc/sdk/chromium/ri_application_events.h"
#include "riarc/sdk/chromium/ri_chrome_main_extra_parts.h"
#include "riarc/sdk/include/riarc.h"
#include "ui/base/page_transition_types.h"
#include "ui/base/window_open_disposition.h"
#include "ui/gfx/codec/png_codec.h"
#include "ui/gfx/image/image.h"
#include "ui/gfx/image/image_skia.h"
#include "ui/gfx/image/image_skia_rep.h"
#include "url/gurl.h"
#import <AppKit/AppKit.h>
#include <map>
#include <memory>
#include <string>
#include <utility>
#include <vector>

namespace riarc {
namespace {
struct PendingEvent {
	ri_event_type type;
	ri_handle profile = 0, tab = 0, related = 0;
	uint64_t request = 0;
	int code = 0;
	std::string text, url;
	std::vector<uint8_t> favicon_png;
	uint64_t document_epoch = 0;
};
struct ProfileLease {
	std::string key;
	std::unique_ptr<ScopedProfileKeepAlive> keep_alive;
	// Clear this non-owning reference before releasing the lease, which can
	// destroy the Profile allocation owned by ProfileManager.
	raw_ptr<Profile> profile = nullptr;
};
class Tab;
class Engine {
public:
	static Engine &Get();
	ri_handle Next() { return ++next_; } // No ID is ever reused in this process.
	void Emit(PendingEvent event);
	std::map<ri_handle, ProfileLease> profiles;
	std::map<ri_handle, std::unique_ptr<Tab>> tabs;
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
				   [NSThread isMainThread]
			   ? RI_OK
			   : RI_WRONG_THREAD;
}
class Tab final : public content::WebContentsObserver,
				  public content::WebContentsDelegate,
				  public favicon::FaviconDriverObserver {
public:
	Tab(ri_handle id, ri_handle profile, std::unique_ptr<content::WebContents> contents)
		: content::WebContentsObserver(contents.get()), id_(id), profile_(profile),
		  contents_(std::move(contents)) {
		contents_->SetDelegate(this);
		favicon::CreateContentFaviconDriverForWebContents(contents_.get());
		auto *driver = favicon::ContentFaviconDriver::FromWebContents(contents_.get());
		driver->AddObserver(this);
	}
	~Tab() override {
		weak_.InvalidateWeakPtrs();
		favicon::ContentFaviconDriver::FromWebContents(contents_.get())->RemoveObserver(this);
		contents_->SetDelegate(nullptr);
		[contents_->GetNativeView().GetNativeNSView() removeFromSuperview];
		Observe(nullptr);
	}
	content::WebContents *contents() { return contents_.get(); }
	ri_handle profile() const { return profile_; }
	uint64_t document_epoch() const { return document_epoch_; }
	void PublishCurrentFavicon() {
		auto *driver = favicon::ContentFaviconDriver::FromWebContents(contents_.get());
		if (driver->FaviconIsValid())
			PublishFavicon({}, driver->GetFavicon());
	}
	void OnFaviconUpdated(favicon::FaviconDriver *driver, NotificationIconType type,
						  const GURL &url, bool, const gfx::Image &image) override {
		if (type == NON_TOUCH_16_DIP && driver->GetActiveURL() == contents_->GetVisibleURL())
			PublishFavicon(url, image);
	}
	void PublishFavicon(const GURL &url, const gfx::Image &image) {
		PendingEvent event{RI_FAVICON_CHANGED, profile_, id_, 0, 0, RI_OK, {}, url.spec()};
		event.document_epoch = document_epoch_;
		if (!image.IsEmpty()) {
			const auto &bitmap = image.ToImageSkia()->GetRepresentation(2.0f).GetBitmap();
			if (auto png = gfx::PNGCodec::EncodeBGRASkBitmap(bitmap, false))
				event.favicon_png = std::move(*png);
		}
		Engine::Get().Emit(std::move(event));
	}
	void Event(ri_event_type type, int code = 0, std::string text = {}, uint64_t request = 0,
			   ri_handle related = 0) {
		Engine::Get().Emit({type, profile_, id_, related, request, code, std::move(text),
							contents_->GetVisibleURL().spec()});
	}
	void DidStartNavigation(content::NavigationHandle *navigation) override {
		if (navigation->IsInPrimaryMainFrame()) {
			++document_epoch_;
			last_error_ = 0;
			if (!navigation->IsSameDocument())
				PublishFavicon({}, {});
			Engine::Get().Emit(
				{RI_NAVIGATION_STARTED, profile_, id_, 0, 0, 0, {}, navigation->GetURL().spec()});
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
	void DidFinishNavigation(content::NavigationHandle *navigation) override {
		if (!navigation->IsInPrimaryMainFrame())
			return;
		last_error_ = navigation->GetNetErrorCode();
		PublishNavigationState();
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
		Event(RI_RENDERER_TERMINATED, reason);
	}
	void CloseContents(content::WebContents *) override { Event(RI_CLOSE_REQUESTED); }
	content::WebContents *
	OpenURLFromTab(content::WebContents *source, const content::OpenURLParams &params,
				   base::OnceCallback<void(content::NavigationHandle &)> callback) override {
		if (params.disposition != WindowOpenDisposition::CURRENT_TAB)
			return nullptr;
		auto handle = source->GetController().LoadURLWithParams(
			content::NavigationController::LoadURLParams(params));
		if (handle && callback)
			std::move(callback).Run(*handle);
		return source;
	}
	content::WebContents *AddNewContents(content::WebContents *,
										 std::unique_ptr<content::WebContents> contents,
										 const GURL &, WindowOpenDisposition,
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
		Event(RI_POPUP_CREATED, 0, {}, 0, id);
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

private:
	ri_handle id_, profile_;
	int last_error_ = 0;
	uint64_t document_epoch_ = 0;
	std::unique_ptr<content::WebContents> contents_;
	base::WeakPtrFactory<Tab> weak_{this};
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
				if (!popup && value.tab && !e.tabs.contains(value.tab))
					return;
				if (value.type == RI_FAVICON_CHANGED &&
					e.tabs.at(value.tab)->document_epoch() != value.document_epoch)
					return;
				ri_event public_event{sizeof(ri_event), value.type,			value.profile,
									  value.tab,		value.related,		value.request,
									  value.code,		value.text.c_str(), value.url.c_str()};
				public_event.favicon_png = value.favicon_png.data();
				public_event.favicon_png_size = value.favicon_png.size();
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
				 RI_CAP_FAVICON,
			 "chromium",
			 version_info::GetVersionNumber().data(),
			 version_info::GetLastChange().data()};
	return RI_OK;
}
ri_status SetCallback(ri_event_callback callback, void *context) {
	if (auto status = UI(); status != RI_OK)
		return status;
	auto &e = Engine::Get();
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
				if (profile)
					it->second.keep_alive = std::make_unique<ScopedProfileKeepAlive>(
						profile, ProfileKeepAliveOrigin::kAppWindow);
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
	NSView *view = tab->contents()->GetNativeView().GetNativeNSView();
	[view removeFromSuperview];
	if (parent) {
		NSView *container = (__bridge NSView *)parent;
		view.frame = container.bounds;
		view.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
		[container addSubview:view];
		// initially_hidden hides the outer Cocoa view as well as the renderer.
		// WasShown() alone does not undo that NSView hidden state.
		view.hidden = NO;
		tab->contents()->WasShown();
	} else {
		view.hidden = YES;
		tab->contents()->WasHidden();
	}
	return RI_OK;
}
ri_status Visible(ri_handle id, int visible) {
	if (auto status = UI(); status != RI_OK)
		return status;
	auto *tab = Find(id);
	if (!tab)
		return RI_INVALID_HANDLE;
	tab->contents()->GetNativeView().GetNativeNSView().hidden = !visible;
	if (visible)
		tab->contents()->WasShown();
	else
		tab->contents()->WasHidden();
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
	api.tab_navigate = Navigate;
	api.tab_reload = ReloadV2;
	api.tab_back = Back;
	api.tab_forward = Forward;
	api.tab_evaluate_javascript = Evaluate;
	api.request_quit = Quit;
	return api;
}();
} // namespace
void EmitApplicationEvent(ri_event_type type, std::string url) {
	Engine::Get().Emit({type, 0, 0, 0, 0, RI_OK, {}, std::move(url)});
}
void ShutdownSDK() {
	auto &e = Engine::Get();
	e.callback = nullptr;
	e.context = nullptr;
	++e.callback_epoch;
	ApplicationEventCallbackChanged(false);
	e.tabs.clear();
	e.profiles.clear();
}
} // namespace riarc
extern "C" const void *ri_get_api_versioned(uint32_t version) {
	return version == RI_API_VERSION_2 ? &riarc::kAPIv2 : nullptr;
}
extern "C" ri_status ri_engine_init(int argc, const char *argv[]) {
	return RI_OK;
}
extern "C" ri_status ri_engine_shutdown(void) {
	riarc::ShutdownSDK();
	return RI_OK;
}
