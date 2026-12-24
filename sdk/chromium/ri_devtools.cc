#include "riarc/sdk/chromium/ri_sdk_internal.h"

#include "base/auto_reset.h"
#include "base/base64.h"
#include "base/command_line.h"
#include "base/functional/bind.h"
#include "base/functional/callback_helpers.h"
#include "base/json/json_reader.h"
#include "base/memory/raw_ptr.h"
#include "base/memory/weak_ptr.h"
#include "base/strings/utf_string_conversions.h"
#include "base/task/single_thread_task_runner.h"
#include "base/values.h"
#include "build/build_config.h"
#include "chrome/browser/browser_process.h"
#include "chrome/browser/devtools/devtools_availability_checker.h"
#include "chrome/browser/devtools/devtools_contents_resizing_strategy.h"
#include "chrome/browser/devtools/devtools_dock_side.h"
#include "chrome/browser/devtools/devtools_eye_dropper.h"
#include "chrome/browser/devtools/devtools_settings.h"
#include "chrome/browser/devtools/devtools_ui_bindings.h"
#include "chrome/browser/file_select_helper.h"
#include "chrome/browser/profiles/profile.h"
#include "chrome/browser/search_engines/template_url_service_factory.h"
#include "chrome/browser/ui/prefs/prefs_tab_helper.h"
#include "chrome/browser/ui/webui/devtools/devtools_ui.h"
#include "chrome/common/chrome_switches.h"
#include "chrome/common/pref_names.h"
#include "components/input/native_web_keyboard_event.h"
#include "components/javascript_dialogs/app_modal_dialog_manager.h"
#include "components/language/core/browser/pref_names.h"
#include "components/prefs/pref_change_registrar.h"
#include "components/prefs/pref_service.h"
#include "components/prefs/scoped_user_pref_update.h"
#include "components/search_engines/util.h"
#include "components/zoom/page_zoom.h"
#include "components/zoom/zoom_controller.h"
#include "content/public/browser/child_process_host.h"
#include "content/public/browser/child_process_security_policy.h"
#include "content/public/browser/devtools_agent_host.h"
#include "content/public/browser/file_select_listener.h"
#include "content/public/browser/keyboard_event_processing_result.h"
#include "content/public/browser/navigation_controller.h"
#include "content/public/browser/navigation_handle.h"
#include "content/public/browser/page_navigator.h"
#include "content/public/browser/render_frame_host.h"
#include "content/public/browser/render_process_host.h"
#include "content/public/browser/render_view_host.h"
#include "content/public/browser/render_widget_host_view.h"
#include "content/public/browser/web_contents.h"
#include "content/public/browser/web_contents_delegate.h"
#include "content/public/browser/web_contents_observer.h"
#include "content/public/common/referrer.h"
#include "content/public/common/url_constants.h"
#include "net/cert/x509_certificate.h"
#include "riarc/sdk/chromium/ri_platform.h"
#include "third_party/blink/public/common/input/web_input_event.h"
#include "third_party/blink/public/common/renderer_preferences/renderer_preferences.h"
#include "ui/base/page_transition_types.h"
#include "ui/base/window_open_disposition.h"
#include "ui/events/keycodes/dom/keycode_converter.h"
#include "ui/events/keycodes/keyboard_code_conversion.h"
#include "ui/events/keycodes/keyboard_codes.h"
#include "ui/gfx/geometry/rect.h"
#include "url/gurl.h"
#include "url/url_constants.h"
#include <optional>
#include <set>
#include <string>
#include <string_view>
#include <utility>
#include <vector>

#if BUILDFLAG(IS_MAC)
#include "chrome/browser/renderer_host/chrome_render_widget_host_view_mac_history_swiping_control.h"
#endif

namespace riarc::sdk {
namespace {

constexpr char kDefaultFrontendURL[] = "devtools://devtools/bundled/devtools_app.html";
constexpr char kWorkerFrontendURL[] = "devtools://devtools/bundled/worker_app.html";
constexpr char kKeyUpEventName[] = "keyup";
constexpr char kKeyDownEventName[] = "keydown";

bool IsValidDockSide(ri_devtools_dock_side side) {
	switch (side) {
	case RI_DEVTOOLS_DOCK_UNDOCKED:
	case RI_DEVTOOLS_DOCK_RIGHT:
	case RI_DEVTOOLS_DOCK_BOTTOM:
	case RI_DEVTOOLS_DOCK_LEFT:
		return true;
	default:
		return false;
	}
}

ri_devtools_dock_side FromChromiumDockSide(devtools::DockSide side) {
	switch (side) {
	case devtools::DockSide::kRight:
		return RI_DEVTOOLS_DOCK_RIGHT;
	case devtools::DockSide::kBottom:
		return RI_DEVTOOLS_DOCK_BOTTOM;
	case devtools::DockSide::kLeft:
		return RI_DEVTOOLS_DOCK_LEFT;
	case devtools::DockSide::kNone:
		return RI_DEVTOOLS_DOCK_UNDOCKED;
	}
	return RI_DEVTOOLS_DOCK_UNDOCKED;
}

devtools::DockSide ToChromiumDockSide(ri_devtools_dock_side side) {
	switch (side) {
	case RI_DEVTOOLS_DOCK_RIGHT:
		return devtools::DockSide::kRight;
	case RI_DEVTOOLS_DOCK_BOTTOM:
		return devtools::DockSide::kBottom;
	case RI_DEVTOOLS_DOCK_LEFT:
		return devtools::DockSide::kLeft;
	case RI_DEVTOOLS_DOCK_UNDOCKED:
		return devtools::DockSide::kNone;
	}
	return devtools::DockSide::kNone;
}

const char *DockSidePrefValue(ri_devtools_dock_side side) {
	switch (side) {
	case RI_DEVTOOLS_DOCK_RIGHT:
		return "\"right\"";
	case RI_DEVTOOLS_DOCK_BOTTOM:
		return "\"bottom\"";
	case RI_DEVTOOLS_DOCK_LEFT:
		return "\"left\"";
	case RI_DEVTOOLS_DOCK_UNDOCKED:
		return "\"undocked\"";
	}
	return "\"right\"";
}

void PersistDockSidePref(Profile *profile, ri_devtools_dock_side side) {
	if (!profile || !profile->GetPrefs())
		return;
	const char *value = DockSidePrefValue(side);
	PrefService *prefs = profile->GetPrefs();
	{
		ScopedDictPrefUpdate update(prefs, prefs::kDevToolsPreferences);
		update->Set("currentDockState", value);
	}
	const bool sync_enabled = prefs->GetBoolean(prefs::kDevToolsSyncPreferences);
	const char *synced_dict = sync_enabled ? prefs::kDevToolsSyncedPreferencesSyncEnabled
										   : prefs::kDevToolsSyncedPreferencesSyncDisabled;
	if (prefs->GetDict(synced_dict).FindString("currentDockState")) {
		ScopedDictPrefUpdate update(prefs, synced_dict);
		update->Set("currentDockState", value);
	}
}

ri_devtools_state ClosedDevToolsState() {
	ri_devtools_state state{};
	state.struct_size = sizeof(state);
	state.is_open = 0;
	state.is_docked = 0;
	state.dock_side = RI_DEVTOOLS_DOCK_UNDOCKED;
	return state;
}

bool DevToolsStateEquals(const ri_devtools_state &a, const ri_devtools_state &b) {
	return a.is_open == b.is_open && a.is_docked == b.is_docked && a.dock_side == b.dock_side &&
		   a.has_toolbox == b.has_toolbox && a.has_inspected_bounds == b.has_inspected_bounds &&
		   a.hide_inspected_contents == b.hide_inspected_contents &&
		   a.inspected_x == b.inspected_x && a.inspected_y == b.inspected_y &&
		   a.inspected_width == b.inspected_width && a.inspected_height == b.inspected_height;
}

GURL BuildDevToolsFrontendURL(const std::string &panel, bool has_other_clients) {
	std::string url = std::string(kDefaultFrontendURL) +
					  "?remoteBase=" + DevToolsUI::GetRemoteBaseURL().spec() +
					  "&targetType=tab&can_dock=true";
	if (!panel.empty()) {
		url += "&panel=" + panel;
	}
	if (has_other_clients) {
		url += "&hasOtherClients=true";
	}
	base::CommandLine *command_line = base::CommandLine::ForCurrentProcess();
	if (command_line->HasSwitch(switches::kUnsafelyDisableDevToolsSelfXssWarnings)) {
		url += "&disableSelfXssWarnings=true";
	}
	GURL sanitized = DevToolsUIBindings::SanitizeFrontendURL(GURL(url));
	std::string decorated = sanitized.spec();
	if (command_line->HasSwitch(switches::kDevToolsFlags)) {
		decorated += (decorated.find('?') == std::string::npos ? "?" : "&") +
					 command_line->GetSwitchValueASCII(switches::kDevToolsFlags);
	}
	if (command_line->HasSwitch(switches::kCustomDevtoolsFrontend)) {
		decorated += (decorated.find('?') == std::string::npos ? "?" : "&");
		decorated += "debugFrontend=true";
	}
	return GURL(decorated);
}

bool KeyWhitelistingAllowed(int key_code, int modifiers) {
	return (ui::VKEY_F1 <= key_code && key_code <= ui::VKEY_F12) || modifiers != 0;
}

int CombineKeyCodeAndModifiers(int key_code, int modifiers) {
	return key_code | (modifiers << 16);
}

} // namespace

class SdkDevToolsSession final : public content::WebContentsDelegate {
public:
	static std::unique_ptr<SdkDevToolsSession, SdkDevToolsSessionDeleter>
	Create(Tab *tab, uint64_t generation, const std::string &initial_panel,
		   std::optional<ri_devtools_dock_side> requested_dock_side) {
		if (!tab || !tab->contents())
			return nullptr;
		Profile *raw_profile = Profile::FromBrowserContext(tab->contents()->GetBrowserContext());
		if (!raw_profile)
			return nullptr;
		Profile *profile =
			(raw_profile->IsPrimaryOTRProfile() || raw_profile->IsDevToolsOTRProfile())
				? raw_profile
				: raw_profile->GetOriginalProfile();
		if (!profile || !IsInspectionAllowed(profile, tab->contents()))
			return nullptr;

		if (requested_dock_side) {
			PersistDockSidePref(profile, *requested_dock_side);
		}

		scoped_refptr<content::DevToolsAgentHost> agent =
			content::DevToolsAgentHost::GetOrCreateForTab(tab->contents());
		if (!agent)
			return nullptr;

		GURL url = BuildDevToolsFrontendURL(initial_panel, agent->IsAttached());
		std::unique_ptr<content::WebContents> main_web_contents =
			content::WebContents::Create(content::WebContents::CreateParams(profile));
		main_web_contents->GetController().LoadURL(url, content::Referrer(),
												   ui::PAGE_TRANSITION_AUTO_TOPLEVEL, {});
		DevToolsUIBindings *bindings = DevToolsUIBindings::ForWebContents(main_web_contents.get());
		if (!bindings)
			return nullptr;

		std::unique_ptr<SdkDevToolsSession, SdkDevToolsSessionDeleter> session(
			new SdkDevToolsSession(tab, generation, profile, std::move(main_web_contents), bindings,
								   initial_panel, requested_dock_side));
		bindings->AttachTo(agent.get());
		return session;
	}

	~SdkDevToolsSession() override { Shutdown(/*emit_closed_state=*/false); }

	bool IsOpen() const { return life_stage_ != LifeStage::kClosing && main_web_contents_; }
	bool IsLoaded() const { return life_stage_ == LifeStage::kLoadCompleted && bindings_; }

	ri_devtools_state BuildState() const {
		if (!IsOpen())
			return ClosedDevToolsState();
		ri_devtools_state state{};
		state.struct_size = sizeof(state);
		state.is_open = 1;
		state.is_docked = is_docked_ ? 1 : 0;
		state.dock_side = is_docked_ ? dock_side_ : RI_DEVTOOLS_DOCK_UNDOCKED;
		state.has_toolbox = (!is_docked_ && toolbox_web_contents_ != nullptr) ? 1 : 0;
		const bool in_tab_layout = is_docked_ || toolbox_web_contents_ != nullptr;
		if (in_tab_layout && has_inspected_bounds_) {
			const gfx::Rect &bounds = contents_resizing_strategy_.bounds();
			const bool hide = contents_resizing_strategy_.hide_inspected_contents();
			if (!bounds.IsEmpty() || hide) {
				state.has_inspected_bounds = 1;
				state.hide_inspected_contents = hide ? 1 : 0;
				state.inspected_x = bounds.x();
				state.inspected_y = bounds.y();
				state.inspected_width = bounds.width();
				state.inspected_height = bounds.height();
			}
		}
		return state;
	}

	void ShowPanel(const std::string &panel_id) {
		if (!IsOpen())
			return;
		active_panel_ = panel_id;
		if (life_stage_ == LifeStage::kLoadCompleted && bindings_) {
			bindings_->CallClientMethod("DevToolsAPI", "showPanel", base::Value(panel_id));
		} else {
			pending_panel_ = panel_id;
		}
	}

	void EnterInspectElementMode() {
		if (!IsOpen())
			return;
		if (life_stage_ == LifeStage::kLoadCompleted && bindings_) {
			bindings_->CallClientMethod("DevToolsAPI", "enterInspectElementMode");
		} else {
			pending_inspect_mode_ = true;
		}
	}

	void RequestDockSide(ri_devtools_dock_side side) {
		if (!IsOpen())
			return;
		{
			base::AutoReset<bool> guard(&updating_dock_pref_, true);
			PersistDockSidePref(profile_, side);
		}
		if (life_stage_ == LifeStage::kLoadCompleted) {
			if ((side != RI_DEVTOOLS_DOCK_UNDOCKED) == is_docked_ && side == dock_side_)
				return;
			ApplyDockSideToFrontend(side);
		} else {
			pending_dock_side_ = side;
		}
	}

	void Attach(void *parent_view) {
		if (!main_web_contents_)
			return;
		platform::AttachWebContentsView(main_web_contents_.get(), parent_view);
	}

	void SetVisible(bool visible) {
		if (!main_web_contents_)
			return;
		platform::SetWebContentsViewVisible(main_web_contents_.get(), visible);
	}

	void Focus() {
		if (!main_web_contents_)
			return;
		main_web_contents_->Focus();
	}

	ri_status ExecuteEditCommand(const char *command) {
		if (!main_web_contents_)
			return RI_NOT_READY;
		return ExecuteEditCommandOnContents(main_web_contents_.get(), command,
											/*allow_print=*/false);
	}

	bool ReloadInspectedWebContents(bool bypass_cache) {
		if (!IsLoaded() || !tab_ || !tab_->contents())
			return false;
		if (tab_->contents()->GetCrashedStatus() != base::TERMINATION_STATUS_STILL_RUNNING)
			return false;
		bindings_->CallClientMethod("DevToolsAPI", "reloadInspectedPage",
									base::Value(bypass_cache));
		return true;
	}

	bool ForwardKeyboardEvent(const input::NativeWebKeyboardEvent &event) {
		if (!IsLoaded() || !bindings_)
			return false;
		std::string event_type;
		switch (event.GetType()) {
		case blink::WebInputEvent::Type::kKeyDown:
		case blink::WebInputEvent::Type::kRawKeyDown:
			event_type = kKeyDownEventName;
			break;
		case blink::WebInputEvent::Type::kKeyUp:
			event_type = kKeyUpEventName;
			break;
		default:
			return false;
		}
		const int key_code = ui::LocatedToNonLocatedKeyboardCode(
			static_cast<ui::KeyboardCode>(event.windows_key_code));
		const int modifiers = event.GetModifiers() &
							  (blink::WebInputEvent::kShiftKey | blink::WebInputEvent::kControlKey |
							   blink::WebInputEvent::kAltKey | blink::WebInputEvent::kMetaKey);
		if (!whitelisted_keys_.contains(CombineKeyCodeAndModifiers(key_code, modifiers)))
			return false;
		base::DictValue event_data;
		event_data.Set("type", event_type);
		event_data.Set("key", ui::KeycodeConverter::DomKeyToKeyString(ui::DomKey(event.dom_key)));
		event_data.Set("code", ui::KeycodeConverter::DomCodeToCodeString(
								   static_cast<ui::DomCode>(event.dom_code)));
		event_data.Set("keyCode", key_code);
		event_data.Set("modifiers", modifiers);
		bindings_->CallClientMethod("DevToolsAPI", "keyEventUnhandled",
									base::Value(std::move(event_data)));
		return true;
	}

	void SyncToolboxAttachment() {
		if (!toolbox_web_contents_)
			return;
		if (!is_docked_ && tab_ && tab_->contents() &&
			platform::IsWebContentsViewAttached(tab_->contents())) {
			platform::AttachWebContentsViewBelow(toolbox_web_contents_.get(), tab_->contents());
		} else {
			platform::DetachWebContentsView(toolbox_web_contents_.get());
		}
	}

	void SyncToolboxVisibility(bool visible) {
		if (!toolbox_web_contents_ || is_docked_)
			return;
		platform::SetWebContentsViewVisible(toolbox_web_contents_.get(), visible);
	}

	void CloseExplicitly() { Shutdown(/*emit_closed_state=*/true); }

private:
	enum class LifeStage {
		kNotLoaded,
		kOnLoadFired,
		kIsDockedSet,
		kLoadCompleted,
		kClosing,
	};

	class DelegateBridge final : public DevToolsUIBindings::Delegate {
	public:
		explicit DelegateBridge(base::WeakPtr<SdkDevToolsSession> session)
			: session_(std::move(session)) {}
		~DelegateBridge() override = default;

		content::WebContents *GetInspectedWebContents() override {
			return session_ ? session_->GetInspectedWebContents() : nullptr;
		}
		void ActivateWindow() override {
			if (session_)
				session_->OnActivateWindow();
		}
		void CloseWindow() override {
			if (session_)
				session_->OnCloseWindow();
		}
		void Inspect(scoped_refptr<content::DevToolsAgentHost> host) override {
			if (session_)
				session_->OnInspect(std::move(host));
		}
		void SetInspectedPageBounds(const gfx::Rect &rect) override {
			if (session_)
				session_->OnSetInspectedPageBounds(rect);
		}
		void InspectElementCompleted() override {}
		void SetIsDocked(bool is_docked) override {
			if (session_)
				session_->OnSetIsDocked(is_docked);
		}
		void OpenInNewTab(const std::string &url,
						  const std::optional<std::string> & /*initiator_id*/) override {
			if (session_)
				session_->OnOpenInNewTab(url);
		}
		void OpenSearchResultsInNewTab(const std::string &query) override {
			if (session_)
				session_->OnOpenSearchResultsInNewTab(query);
		}
		void SetWhitelistedShortcuts(const std::string &message) override {
			if (session_)
				session_->OnSetWhitelistedShortcuts(message);
		}
		void SetEyeDropperActive(bool active) override {
			if (session_)
				session_->OnSetEyeDropperActive(active);
		}
		void OpenNodeFrontend() override {}
		void InspectedContentsClosing() override {
			if (session_)
				session_->OnInspectedContentsClosing();
		}
		void OnLoadCompleted() override {
			if (session_)
				session_->OnFrontendLoadCompleted();
		}
		void ReadyForTest() override {}
		void ConnectionReady() override {}
		void SetOpenNewWindowForPopups(bool value) override {
			if (session_)
				session_->open_new_window_for_popups_ = value;
		}
		infobars::ContentInfoBarManager *GetInfoBarManager() override { return nullptr; }
		void RenderProcessGone(bool crashed) override {
			if (session_)
				session_->OnFrontendRenderProcessGone(crashed);
		}
		void ShowCertificateViewer(const std::string &cert_chain) override {
			if (session_)
				session_->OnShowCertificateViewer(cert_chain);
		}
		int GetDockStateForLogging() override {
			return session_ ? session_->GetDockStateForLogging() : 0;
		}
		int GetOpenedByForLogging() override { return 1; }
		int GetClosedByForLogging() override { return 3; }

	private:
		base::WeakPtr<SdkDevToolsSession> session_;
	};

	class ToolboxDelegate final : public content::WebContentsDelegate,
								  public content::WebContentsObserver {
	public:
		ToolboxDelegate(content::WebContents *toolbox_contents,
						base::WeakPtr<SdkDevToolsSession> session)
			: content::WebContentsObserver(toolbox_contents), session_(std::move(session)) {}
		~ToolboxDelegate() override = default;

		content::WebContents *
		OpenURLFromTab(content::WebContents *source, const content::OpenURLParams &params,
					   base::OnceCallback<void(content::NavigationHandle &)> callback) override {
			if (source != web_contents() || !params.url.SchemeIs(content::kChromeDevToolsScheme))
				return nullptr;
			auto handle = source->GetController().LoadURLWithParams(
				content::NavigationController::LoadURLParams(params));
			if (handle && callback)
				std::move(callback).Run(*handle);
			return source;
		}

		bool HandleKeyboardEvent(content::WebContents *source,
								 const input::NativeWebKeyboardEvent &event) override {
			return platform::HandleUnhandledKeyboardEvent(source, event);
		}

		void CloseContents(content::WebContents *source) override {
			if (session_)
				session_->OnToolboxClosed();
		}

		void WebContentsDestroyed() override {
			if (session_)
				session_->OnToolboxDestroyed();
		}

	private:
		base::WeakPtr<SdkDevToolsSession> session_;
	};

	SdkDevToolsSession(Tab *tab, uint64_t generation, Profile *profile,
					   std::unique_ptr<content::WebContents> main_web_contents,
					   DevToolsUIBindings *bindings, const std::string &initial_panel,
					   std::optional<ri_devtools_dock_side> requested_dock_side)
		: tab_(tab->GetWeakPtr()), generation_(generation), profile_(profile),
		  main_web_contents_(std::move(main_web_contents)), bindings_(bindings),
		  active_panel_(initial_panel) {
		const devtools::DockSide persisted = DevToolsSettings::GetDockSide(profile_);
		dock_side_ = requested_dock_side.value_or(FromChromiumDockSide(persisted));
		is_docked_ = (dock_side_ != RI_DEVTOOLS_DOCK_UNDOCKED);
		if (!initial_panel.empty())
			pending_panel_ = initial_panel;

		ConfigureMainWebContents();

		if (PrefService *prefs = profile_->GetPrefs()) {
			pref_change_registrar_.Init(prefs);
			pref_change_registrar_.Add(
				language::prefs::kAcceptLanguages,
				base::BindRepeating(&SdkDevToolsSession::OverrideAndSyncDevToolsRendererPrefs,
									base::Unretained(this)));
			pref_change_registrar_.Add(
				prefs::kDevToolsPreferences,
				base::BindRepeating(&SdkDevToolsSession::OnDevToolsPrefsChanged,
									base::Unretained(this)));
			pref_change_registrar_.Add(
				prefs::kDevToolsSyncedPreferencesSyncEnabled,
				base::BindRepeating(&SdkDevToolsSession::OnDevToolsPrefsChanged,
									base::Unretained(this)));
			pref_change_registrar_.Add(
				prefs::kDevToolsSyncedPreferencesSyncDisabled,
				base::BindRepeating(&SdkDevToolsSession::OnDevToolsPrefsChanged,
									base::Unretained(this)));
		}
	}

	void Shutdown(bool emit_closed_state) {
		if (shutdown_started_)
			return;
		shutdown_started_ = true;
		life_stage_ = LifeStage::kClosing;
		pref_change_registrar_.RemoveAll();
		eye_dropper_.reset();
		toolbox_capture_handle_.RunAndReset();
		weak_.InvalidateWeakPtrs();

		if (owned_toolbox_web_contents_) {
			platform::DetachWebContentsView(owned_toolbox_web_contents_.get());
			owned_toolbox_web_contents_->SetDelegate(nullptr);
		}
		toolbox_delegate_.reset();
		toolbox_web_contents_ = nullptr;
		owned_toolbox_web_contents_.reset();

		if (bindings_) {
			auto *raw_bindings = bindings_.get();
			bindings_ = nullptr;
			raw_bindings->Detach();
		}

		if (main_web_contents_) {
			javascript_dialogs::AppModalDialogManager::GetInstance()->CancelDialogs(
				main_web_contents_.get(), /*reset_state=*/true);
			platform::DetachWebContentsView(main_web_contents_.get());
			main_web_contents_->SetDelegate(nullptr);
			main_web_contents_.reset();
		}

		if (emit_closed_state && tab_) {
			EmitClosedStateIfNeeded();
		}
	}

	void ScheduleDestroy() {
		if (life_stage_ == LifeStage::kClosing && destroy_scheduled_)
			return;
		life_stage_ = LifeStage::kClosing;
		destroy_scheduled_ = true;
		pref_change_registrar_.RemoveAll();
		eye_dropper_.reset();
		toolbox_capture_handle_.RunAndReset();

		if (owned_toolbox_web_contents_) {
			platform::DetachWebContentsView(owned_toolbox_web_contents_.get());
			owned_toolbox_web_contents_->SetDelegate(nullptr);
		}
		toolbox_delegate_.reset();
		toolbox_web_contents_ = nullptr;
		if (owned_toolbox_web_contents_) {
			base::SingleThreadTaskRunner::GetCurrentDefault()->DeleteSoon(
				FROM_HERE, std::move(owned_toolbox_web_contents_));
		}

		if (bindings_) {
			auto *raw_bindings = bindings_.get();
			bindings_ = nullptr;
			raw_bindings->Detach();
		}
		if (main_web_contents_) {
			platform::DetachWebContentsView(main_web_contents_.get());
		}

		EmitClosedStateIfNeeded();

		if (tab_) {
			base::SingleThreadTaskRunner::GetCurrentDefault()->PostTask(
				FROM_HERE, base::BindOnce(&Tab::DestroyDevToolsSession, tab_, generation_));
		}
	}

	void EmitClosedStateIfNeeded() {
		if (!tab_)
			return;
		const ri_devtools_state closed = ClosedDevToolsState();
		if (!last_emitted_state_ || !DevToolsStateEquals(*last_emitted_state_, closed)) {
			last_emitted_state_ = closed;
			tab_->EmitDevToolsState(closed);
		}
	}

	void EmitStateIfChanged() {
		if (!tab_)
			return;
		const ri_devtools_state state = BuildState();
		if (!last_emitted_state_ || !DevToolsStateEquals(*last_emitted_state_, state)) {
			last_emitted_state_ = state;
			tab_->EmitDevToolsState(state);
		}
	}

	void SyncDockSideFromPrefs() {
		if (life_stage_ == LifeStage::kClosing)
			return;
		const ri_devtools_dock_side persisted =
			FromChromiumDockSide(DevToolsSettings::GetDockSide(profile_));
		if (is_docked_) {
			if (persisted != RI_DEVTOOLS_DOCK_UNDOCKED)
				dock_side_ = persisted;
			else if (dock_side_ == RI_DEVTOOLS_DOCK_UNDOCKED)
				dock_side_ = RI_DEVTOOLS_DOCK_RIGHT;
		} else {
			dock_side_ = RI_DEVTOOLS_DOCK_UNDOCKED;
		}
	}

	void OnDevToolsPrefsChanged() {
		if (updating_dock_pref_ || life_stage_ != LifeStage::kLoadCompleted)
			return;
		const ri_devtools_dock_side persisted =
			FromChromiumDockSide(DevToolsSettings::GetDockSide(profile_));
		if (is_docked_ && persisted != RI_DEVTOOLS_DOCK_UNDOCKED && persisted != dock_side_) {
			dock_side_ = persisted;
			if (has_inspected_bounds_) {
				contents_resizing_strategy_.CopyFrom(DevToolsContentsResizingStrategy(
					ToChromiumDockSide(dock_side_), contents_resizing_strategy_.bounds()));
			}
			EmitStateIfChanged();
		}
	}

	void OverrideAndSyncDevToolsRendererPrefs() {
		if (!main_web_contents_)
			return;
		main_web_contents_->GetMutableRendererPrefs()->can_accept_load_drops = false;
		main_web_contents_->GetMutableRendererPrefs()->accept_languages =
			g_browser_process->GetApplicationLocale();
		main_web_contents_->SyncRendererPrefs();
	}

	void ConfigureMainWebContents() {
		main_web_contents_->SetDelegate(this);
		main_web_contents_->SetIgnoreZoomGestures(true);
		bindings_->SetDelegate(new DelegateBridge(weak_.GetWeakPtr()));

		zoom::ZoomController::CreateForWebContents(main_web_contents_.get());
		zoom::ZoomController::FromWebContents(main_web_contents_.get())
			->SetShowsNotificationBubble(false);
		PrefsTabHelper::CreateForWebContents(main_web_contents_.get());
#if BUILDFLAG(IS_MAC)
		history_swiper::HistorySwipingControl::CreateForWebContents(
			main_web_contents_.get(), base::BindRepeating([] { return false; }));
#endif

		if (tab_ && tab_->contents()) {
			auto *inspected_view = tab_->contents()->GetRenderWidgetHostView();
			auto *devtools_view = main_web_contents_->GetRenderWidgetHostView();
			if (inspected_view && devtools_view) {
				const gfx::Size size = inspected_view->GetViewBounds().size();
				if (!size.IsEmpty())
					devtools_view->SetSize(size);
			}
		}
	}

	void ApplyDockSideToFrontend(ri_devtools_dock_side side) {
		if (!main_web_contents_ || !tab_ || !tab_->contents() ||
			life_stage_ != LifeStage::kLoadCompleted)
			return;
		if ((side != RI_DEVTOOLS_DOCK_UNDOCKED) == is_docked_ && side == dock_side_)
			return;
		scoped_refptr<content::DevToolsAgentHost> agent =
			content::DevToolsAgentHost::GetOrCreateForTab(tab_->contents());
		if (!agent)
			return;

		void *parent_view = platform::GetWebContentsParentView(main_web_contents_.get());
		const bool was_attached = parent_view != nullptr;
		const bool was_visible =
			was_attached && platform::IsWebContentsViewVisible(main_web_contents_.get());

		// Recreate the DevTools frontend WebContents and DevToolsUIBindings so
		// DockController boots with the persisted currentDockState preference
		// and DevToolsFrontendHost binds cleanly to the new RenderFrameHost.
		life_stage_ = LifeStage::kNotLoaded;
		eye_dropper_.reset();
		if (bindings_) {
			auto *raw_bindings = bindings_.get();
			bindings_ = nullptr;
			raw_bindings->Detach();
		}
		javascript_dialogs::AppModalDialogManager::GetInstance()->CancelDialogs(
			main_web_contents_.get(), /*reset_state=*/true);
		platform::DetachWebContentsView(main_web_contents_.get());
		main_web_contents_->SetDelegate(nullptr);
		main_web_contents_.reset();

		GURL url = BuildDevToolsFrontendURL(active_panel_, agent->IsAttached());
		std::unique_ptr<content::WebContents> replacement =
			content::WebContents::Create(content::WebContents::CreateParams(profile_));
		replacement->GetController().LoadURL(url, content::Referrer(),
											 ui::PAGE_TRANSITION_AUTO_TOPLEVEL, {});
		DevToolsUIBindings *new_bindings = DevToolsUIBindings::ForWebContents(replacement.get());
		if (!new_bindings) {
			ScheduleDestroy();
			return;
		}

		main_web_contents_ = std::move(replacement);
		bindings_ = new_bindings;
		ConfigureMainWebContents();
		bindings_->AttachTo(agent.get());
		if (was_attached) {
			platform::AttachWebContentsView(main_web_contents_.get(), parent_view);
			if (!was_visible)
				platform::SetWebContentsViewVisible(main_web_contents_.get(), false);
		}
	}

	void HandleLoadCompleted() {
		OverrideAndSyncDevToolsRendererPrefs();
		SyncDockSideFromPrefs();
		SyncToolboxAttachment();
		EmitStateIfChanged();

		if (pending_dock_side_) {
			const ri_devtools_dock_side side = *pending_dock_side_;
			pending_dock_side_.reset();
			if ((side != RI_DEVTOOLS_DOCK_UNDOCKED) != is_docked_ || side != dock_side_) {
				ApplyDockSideToFrontend(side);
			}
		}
		if (pending_panel_ && bindings_) {
			std::string panel = std::move(*pending_panel_);
			pending_panel_.reset();
			bindings_->CallClientMethod("DevToolsAPI", "showPanel", base::Value(panel));
		}
		if (pending_inspect_mode_ && bindings_) {
			pending_inspect_mode_ = false;
			bindings_->CallClientMethod("DevToolsAPI", "enterInspectElementMode");
		}
	}

	content::WebContents *GetInspectedWebContents() { return tab_ ? tab_->contents() : nullptr; }

	void OnActivateWindow() {
		if (life_stage_ != LifeStage::kLoadCompleted || !tab_)
			return;
		tab_->EmitDevToolsActivateRequested(BuildState());
		if (is_docked_ && main_web_contents_ &&
			platform::IsWebContentsViewAttached(main_web_contents_.get())) {
			main_web_contents_->Focus();
		}
	}

	void OnCloseWindow() {
		if (life_stage_ == LifeStage::kClosing || close_requested_)
			return;
		if (life_stage_ == LifeStage::kLoadCompleted && main_web_contents_) {
			close_requested_ = true;
			main_web_contents_->DispatchBeforeUnload(/*auto_cancel=*/false);
		} else {
			ScheduleDestroy();
		}
	}

	void OnInspect(scoped_refptr<content::DevToolsAgentHost> host) {
		if (!host || !host->GetWebContents())
			return;
		if (auto *target_tab = Engine::Get().FindTabByContents(host->GetWebContents())) {
			target_tab->ShowDevTools(/*detached=*/false);
		}
	}

	void OnSetInspectedPageBounds(const gfx::Rect &rect) {
		if (life_stage_ == LifeStage::kClosing)
			return;
		SyncDockSideFromPrefs();
		const devtools::DockSide dock_side =
			is_docked_ ? ToChromiumDockSide(dock_side_) : devtools::DockSide::kNone;
		DevToolsContentsResizingStrategy strategy(dock_side, rect);
		if (has_inspected_bounds_ && contents_resizing_strategy_.Equals(strategy))
			return;
		has_inspected_bounds_ = true;
		contents_resizing_strategy_.CopyFrom(strategy);
		if (life_stage_ == LifeStage::kLoadCompleted) {
			EmitStateIfChanged();
		}
	}

	void OnSetIsDocked(bool dock_requested) {
		if (life_stage_ == LifeStage::kClosing)
			return;
		const bool was_docked = is_docked_;
		is_docked_ = dock_requested;
		SyncDockSideFromPrefs();
		if (was_docked != is_docked_ && !is_docked_ && !toolbox_web_contents_) {
			has_inspected_bounds_ = false;
			contents_resizing_strategy_.CopyFrom(DevToolsContentsResizingStrategy());
		}

		if (life_stage_ != LifeStage::kLoadCompleted) {
			life_stage_ = (life_stage_ == LifeStage::kOnLoadFired) ? LifeStage::kLoadCompleted
																   : LifeStage::kIsDockedSet;
			if (life_stage_ == LifeStage::kLoadCompleted) {
				HandleLoadCompleted();
			}
			return;
		}

		if (was_docked != is_docked_) {
			SyncToolboxAttachment();
		}
		EmitStateIfChanged();
	}

	void OnOpenInNewTab(const std::string &url_str) {
		if (!tab_ || !tab_->contents())
			return;
		GURL fixed_url(url_str);
		int child_id = content::ChildProcessHost::kInvalidUniqueID;
		if (auto *rvh = tab_->contents()->GetPrimaryMainFrame()->GetRenderViewHost()) {
			if (rvh->GetProcess())
				child_id = rvh->GetProcess()->GetDeprecatedID();
		}
		if (!fixed_url.is_valid() ||
			!content::ChildProcessSecurityPolicy::GetInstance()->CanRequestURL(child_id,
																			   fixed_url)) {
			fixed_url = GURL(url::kAboutBlankURL);
		}
		content::OpenURLParams params = content::OpenURLParams::CreateBrowserInitiated(
			fixed_url, WindowOpenDisposition::kNewForegroundTab, ui::PAGE_TRANSITION_LINK);
		tab_->OpenNewTab(content::NavigationController::LoadURLParams(params), nullptr, {},
						 WindowOpenDisposition::kNewForegroundTab);
	}

	void OnOpenSearchResultsInNewTab(const std::string &query) {
		if (!profile_)
			return;
		TemplateURLService *url_service = TemplateURLServiceFactory::GetForProfile(profile_);
		if (!url_service)
			return;
		const GURL url = GetDefaultSearchURLForSearchTerms(url_service, base::UTF8ToUTF16(query));
		if (url.is_valid())
			OnOpenInNewTab(url.spec());
	}

	void OnSetWhitelistedShortcuts(const std::string &message) {
		std::optional<base::Value> parsed =
			base::JSONReader::Read(message, base::JSON_PARSE_CHROMIUM_EXTENSIONS);
		if (!parsed || !parsed->is_list())
			return;
		for (const auto &item : parsed->GetList()) {
			if (!item.is_dict())
				continue;
			const int key_code = item.GetDict().FindInt("keyCode").value_or(0);
			if (key_code == 0)
				continue;
			const int modifiers = item.GetDict().FindInt("modifiers").value_or(0);
			if (!KeyWhitelistingAllowed(key_code, modifiers))
				continue;
			whitelisted_keys_.insert(CombineKeyCodeAndModifiers(key_code, modifiers));
		}
	}

	void OnSetEyeDropperActive(bool active) {
		content::WebContents *inspected = GetInspectedWebContents();
		if (!inspected) {
			eye_dropper_.reset();
			return;
		}
		if (active) {
			eye_dropper_ = std::make_unique<DevToolsEyeDropper>(
				inspected, base::BindRepeating(&SdkDevToolsSession::ColorPickedInEyeDropper,
											   weak_.GetWeakPtr()));
		} else {
			eye_dropper_.reset();
		}
	}

	void ColorPickedInEyeDropper(int r, int g, int b, int a) {
		if (!bindings_)
			return;
		base::DictValue color;
		color.Set("r", r);
		color.Set("g", g);
		color.Set("b", b);
		color.Set("a", a);
		bindings_->CallClientMethod("DevToolsAPI", "eyeDropperPickedColor",
									base::Value(std::move(color)));
	}

	void OnInspectedContentsClosing() { ScheduleDestroy(); }

	void OnFrontendLoadCompleted() {
		if (life_stage_ == LifeStage::kClosing)
			return;
		if (life_stage_ != LifeStage::kLoadCompleted) {
			life_stage_ = (life_stage_ == LifeStage::kIsDockedSet) ? LifeStage::kLoadCompleted
																   : LifeStage::kOnLoadFired;
		}
		if (life_stage_ == LifeStage::kLoadCompleted) {
			HandleLoadCompleted();
		}
	}

	void OnFrontendRenderProcessGone(bool /*crashed*/) { ScheduleDestroy(); }

	void OnShowCertificateViewer(const std::string &cert_chain) {
		std::optional<base::Value> value =
			base::JSONReader::Read(cert_chain, base::JSON_PARSE_CHROMIUM_EXTENSIONS);
		if (!value || !value->is_list())
			return;
		std::vector<std::string> decoded;
		for (const auto &item : value->GetList()) {
			if (!item.is_string())
				return;
			std::string raw;
			if (!base::Base64Decode(item.GetString(), &raw))
				return;
			decoded.push_back(std::move(raw));
		}
		std::vector<std::string_view> pieces;
		pieces.reserve(decoded.size());
		for (const auto &entry : decoded)
			pieces.push_back(entry);
		scoped_refptr<net::X509Certificate> cert =
			net::X509Certificate::CreateFromDERCertChain(pieces);
		if (!cert)
			return;
		content::WebContents *target =
			is_docked_ ? GetInspectedWebContents() : main_web_contents_.get();
		platform::ShowCertificateViewer(target ? target : main_web_contents_.get(), cert.get());
	}

	int GetDockStateForLogging() const {
		if (!is_docked_)
			return 0;
		switch (dock_side_) {
		case RI_DEVTOOLS_DOCK_LEFT:
			return 1;
		case RI_DEVTOOLS_DOCK_BOTTOM:
			return 2;
		case RI_DEVTOOLS_DOCK_RIGHT:
			return 3;
		case RI_DEVTOOLS_DOCK_UNDOCKED:
			return 0;
		}
		return 0;
	}

	void OnToolboxClosed() {
		toolbox_capture_handle_.RunAndReset();
		if (owned_toolbox_web_contents_) {
			platform::DetachWebContentsView(owned_toolbox_web_contents_.get());
			owned_toolbox_web_contents_->SetDelegate(nullptr);
			base::SingleThreadTaskRunner::GetCurrentDefault()->DeleteSoon(
				FROM_HERE, std::move(owned_toolbox_web_contents_));
		}
		toolbox_delegate_.reset();
		toolbox_web_contents_ = nullptr;
		if (!is_docked_) {
			has_inspected_bounds_ = false;
			contents_resizing_strategy_.CopyFrom(DevToolsContentsResizingStrategy());
		}
		if (life_stage_ == LifeStage::kLoadCompleted) {
			EmitStateIfChanged();
		}
	}

	void OnToolboxDestroyed() {
		toolbox_capture_handle_.RunAndReset();
		toolbox_web_contents_ = nullptr;
		if (!is_docked_) {
			has_inspected_bounds_ = false;
			contents_resizing_strategy_.CopyFrom(DevToolsContentsResizingStrategy());
		}
		if (life_stage_ == LifeStage::kLoadCompleted) {
			EmitStateIfChanged();
		}
	}

	// content::WebContentsDelegate overrides
	void ActivateContents(content::WebContents *) override { OnActivateWindow(); }

	content::WebContents *
	OpenURLFromTab(content::WebContents *source, const content::OpenURLParams &params,
				   base::OnceCallback<void(content::NavigationHandle &)> callback) override {
		if (source != main_web_contents_.get())
			return nullptr;
		if (!params.url.SchemeIs(content::kChromeDevToolsScheme)) {
			if (tab_) {
				content::OpenURLParams modified = params;
				modified.referrer = content::Referrer();
				return tab_->OpenURLFromTab(tab_->contents(), modified, std::move(callback));
			}
			return nullptr;
		}
		main_web_contents_->GetController().Reload(content::ReloadType::NORMAL, false);
		return main_web_contents_.get();
	}

	void WebContentsCreated(content::WebContents *, const content::GlobalRenderFrameHostId &,
							const std::string &, const GURL &target_url,
							content::WebContents *new_contents) override {
		if (target_url.SchemeIs(content::kChromeDevToolsScheme) &&
			target_url.GetPath().rfind("device_mode_emulation_frame.html") != std::string::npos) {
			toolbox_capture_handle_.RunAndReset();
			if (owned_toolbox_web_contents_) {
				platform::DetachWebContentsView(owned_toolbox_web_contents_.get());
				owned_toolbox_web_contents_->SetDelegate(nullptr);
				owned_toolbox_web_contents_.reset();
			}
			toolbox_delegate_.reset();
			toolbox_web_contents_ = new_contents;
#if BUILDFLAG(IS_MAC)
			history_swiper::HistorySwipingControl::CreateForWebContents(
				toolbox_web_contents_.get(), base::BindRepeating([] { return false; }));
#endif
			toolbox_capture_handle_ = toolbox_web_contents_->IncrementCapturerCount(
				gfx::Size(), /*stay_hidden=*/false, /*stay_awake=*/false, /*is_activity=*/true);
		}
	}

	content::WebContents *AddNewContents(content::WebContents *source,
										 std::unique_ptr<content::WebContents> new_contents,
										 const GURL &target_url, WindowOpenDisposition disposition,
										 const blink::mojom::WindowFeatures &window_features,
										 bool user_gesture, bool *was_blocked) override {
		if (new_contents.get() == toolbox_web_contents_) {
			owned_toolbox_web_contents_ = std::move(new_contents);
			toolbox_delegate_ =
				std::make_unique<ToolboxDelegate>(toolbox_web_contents_.get(), weak_.GetWeakPtr());
			toolbox_web_contents_->SetDelegate(toolbox_delegate_.get());
			if (auto *inspected = GetInspectedWebContents();
				inspected && inspected->GetRenderWidgetHostView() &&
				toolbox_web_contents_->GetRenderWidgetHostView()) {
				const gfx::Size size = inspected->GetRenderWidgetHostView()->GetViewBounds().size();
				if (!size.IsEmpty())
					toolbox_web_contents_->GetRenderWidgetHostView()->SetSize(size);
			}
			SyncToolboxAttachment();
			if (life_stage_ == LifeStage::kLoadCompleted)
				EmitStateIfChanged();
			return nullptr;
		}
		if (tab_) {
			return tab_->AddNewContents(source, std::move(new_contents), target_url, disposition,
										window_features, user_gesture, was_blocked);
		}
		return nullptr;
	}

	void CloseContents(content::WebContents *) override { ScheduleDestroy(); }

	void ContentsZoomChange(bool zoom_in) override {
		if (!main_web_contents_)
			return;
		zoom::PageZoom::Zoom(main_web_contents_.get(),
							 zoom_in ? content::PAGE_ZOOM_IN : content::PAGE_ZOOM_OUT);
	}

	void BeforeUnloadFired(content::WebContents *, bool proceed,
						   bool *proceed_to_fire_unload) override {
		close_requested_ = false;
		if (proceed) {
			life_stage_ = LifeStage::kClosing;
			if (bindings_) {
				auto *raw_bindings = bindings_.get();
				bindings_ = nullptr;
				raw_bindings->Detach();
			}
		}
		*proceed_to_fire_unload = proceed;
	}

	content::JavaScriptDialogManager *GetJavaScriptDialogManager(content::WebContents *) override {
		return javascript_dialogs::AppModalDialogManager::GetInstance();
	}

	void RunFileChooser(content::RenderFrameHost *render_frame_host,
						scoped_refptr<content::FileSelectListener> listener,
						const blink::mojom::FileChooserParams &params) override {
		FileSelectHelper::RunFileChooser(render_frame_host, std::move(listener), params);
	}

	void EnumerateDirectory(content::WebContents *web_contents,
							scoped_refptr<content::FileSelectListener> listener,
							const base::FilePath &path) override {
		FileSelectHelper::EnumerateDirectory(web_contents, std::move(listener), path);
	}

	bool HandleContextMenu(content::RenderFrameHost &,
						   const content::ContextMenuParams &params) override {
		if (main_web_contents_)
			platform::ShowDevToolsContextMenu(main_web_contents_.get(), params);
		return true;
	}

	content::KeyboardEventProcessingResult
	PreHandleKeyboardEvent(content::WebContents *, const input::NativeWebKeyboardEvent &) override {
		return content::KeyboardEventProcessingResult::NOT_HANDLED;
	}

	bool HandleKeyboardEvent(content::WebContents *source,
							 const input::NativeWebKeyboardEvent &event) override {
		return platform::HandleUnhandledKeyboardEvent(source, event);
	}

	base::WeakPtr<Tab> tab_;
	uint64_t generation_ = 0;
	raw_ptr<Profile> profile_ = nullptr;
	std::unique_ptr<content::WebContents> main_web_contents_;
	raw_ptr<DevToolsUIBindings> bindings_ = nullptr;
	raw_ptr<content::WebContents> toolbox_web_contents_ = nullptr;
	std::unique_ptr<content::WebContents> owned_toolbox_web_contents_;
	std::unique_ptr<ToolboxDelegate> toolbox_delegate_;
	base::ScopedClosureRunner toolbox_capture_handle_;
	LifeStage life_stage_ = LifeStage::kNotLoaded;
	bool is_docked_ = true;
	ri_devtools_dock_side dock_side_ = RI_DEVTOOLS_DOCK_RIGHT;
	bool has_inspected_bounds_ = false;
	DevToolsContentsResizingStrategy contents_resizing_strategy_;
	std::optional<ri_devtools_state> last_emitted_state_;
	std::string active_panel_;
	std::optional<std::string> pending_panel_;
	std::optional<ri_devtools_dock_side> pending_dock_side_;
	bool pending_inspect_mode_ = false;
	bool open_new_window_for_popups_ = false;
	bool shutdown_started_ = false;
	bool destroy_scheduled_ = false;
	bool close_requested_ = false;
	bool updating_dock_pref_ = false;
	std::set<int> whitelisted_keys_;
	std::unique_ptr<DevToolsEyeDropper> eye_dropper_;
	PrefChangeRegistrar pref_change_registrar_;
	base::WeakPtrFactory<SdkDevToolsSession> weak_{this};
};

void SdkDevToolsSessionDeleter::operator()(SdkDevToolsSession *ptr) const {
	delete ptr;
}

ri_status Tab::ShowDevTools(bool detached) {
	const std::optional<ri_devtools_dock_side> requested_side =
		detached ? std::optional<ri_devtools_dock_side>(RI_DEVTOOLS_DOCK_UNDOCKED) : std::nullopt;
	if (devtools_session_ && devtools_session_->IsOpen()) {
		if (requested_side)
			devtools_session_->RequestDockSide(*requested_side);
		EmitDevToolsActivateRequested(devtools_session_->BuildState());
		return RI_OK;
	}
	devtools_session_.reset();
	const uint64_t gen = ++devtools_generation_;
	devtools_session_ = SdkDevToolsSession::Create(this, gen, {}, requested_side);
	return devtools_session_ ? RI_OK : RI_UNSUPPORTED;
}

ri_status Tab::CloseDevTools() {
	if (!devtools_session_)
		return RI_OK;
	++devtools_generation_;
	auto session = std::move(devtools_session_);
	session->CloseExplicitly();
	return RI_OK;
}

ri_status Tab::InspectElement(content::RenderFrameHost *frame, int x, int y) {
	if (!frame || !frame->IsRenderFrameLive())
		return RI_NOT_READY;
	scoped_refptr<content::DevToolsAgentHost> agent =
		content::DevToolsAgentHost::GetOrCreateForTab(contents_.get());
	if (!agent)
		return RI_FAILED;
	agent->InspectElement(frame, x, y);
	if (devtools_session_ && devtools_session_->IsOpen()) {
		devtools_session_->ShowPanel("elements");
		EmitDevToolsActivateRequested(devtools_session_->BuildState());
		return RI_OK;
	}
	devtools_session_.reset();
	const uint64_t gen = ++devtools_generation_;
	devtools_session_ = SdkDevToolsSession::Create(this, gen, "elements", std::nullopt);
	return devtools_session_ ? RI_OK : RI_UNSUPPORTED;
}

ri_status Tab::DevToolsAction(ri_devtools_action action) {
	const bool is_open = IsDevToolsOpen();
	if (action == RI_DEVTOOLS_ACTION_TOGGLE && is_open) {
		return CloseDevTools();
	}
	if (action == RI_DEVTOOLS_ACTION_INSPECT) {
		auto *frame = contents_->GetPrimaryMainFrame();
		if (!frame || !frame->IsRenderFrameLive())
			return RI_NOT_READY;
	}

	std::string panel;
	bool inspect_mode = false;
	switch (action) {
	case RI_DEVTOOLS_ACTION_TOGGLE:
	case RI_DEVTOOLS_ACTION_SHOW:
		break;
	case RI_DEVTOOLS_ACTION_SHOW_CONSOLE:
		panel = "console";
		break;
	case RI_DEVTOOLS_ACTION_SHOW_NETWORK:
		panel = "network";
		break;
	case RI_DEVTOOLS_ACTION_SHOW_ELEMENTS:
		panel = "elements";
		break;
	case RI_DEVTOOLS_ACTION_INSPECT:
		panel = "elements";
		inspect_mode = true;
		break;
	default:
		return RI_INVALID_ARGUMENT;
	}

	if (!is_open) {
		devtools_session_.reset();
		const uint64_t gen = ++devtools_generation_;
		devtools_session_ = SdkDevToolsSession::Create(this, gen, panel, std::nullopt);
		if (!devtools_session_)
			return RI_UNSUPPORTED;
	} else {
		if (!panel.empty())
			devtools_session_->ShowPanel(panel);
		EmitDevToolsActivateRequested(devtools_session_->BuildState());
	}
	if (inspect_mode) {
		devtools_session_->EnterInspectElementMode();
	}
	return RI_OK;
}

bool Tab::IsDevToolsOpen() const {
	return devtools_session_ && devtools_session_->IsOpen();
}

ri_devtools_state Tab::GetDevToolsState() const {
	return devtools_session_ ? devtools_session_->BuildState() : ClosedDevToolsState();
}

ri_status Tab::AttachDevTools(void *parent_view) {
	if (!devtools_session_ || !devtools_session_->IsOpen()) {
		return parent_view ? RI_NOT_READY : RI_OK;
	}
	devtools_session_->Attach(parent_view);
	return RI_OK;
}

ri_status Tab::SetDevToolsVisible(bool visible) {
	if (!devtools_session_ || !devtools_session_->IsOpen())
		return RI_NOT_READY;
	devtools_session_->SetVisible(visible);
	return RI_OK;
}

ri_status Tab::FocusDevTools() {
	if (!devtools_session_ || !devtools_session_->IsOpen())
		return RI_NOT_READY;
	devtools_session_->Focus();
	return RI_OK;
}

ri_status Tab::SetDevToolsDockSide(ri_devtools_dock_side dock_side) {
	if (!IsValidDockSide(dock_side))
		return RI_INVALID_ARGUMENT;
	if (devtools_session_ && devtools_session_->IsOpen()) {
		devtools_session_->RequestDockSide(dock_side);
	} else if (auto *profile_ptr = Profile::FromBrowserContext(contents_->GetBrowserContext())) {
		PersistDockSidePref(profile_ptr->GetOriginalProfile(), dock_side);
	}
	return RI_OK;
}

ri_status Tab::ExecuteDevToolsEditCommand(const char *command) {
	if (!command)
		return RI_INVALID_ARGUMENT;
	if (!devtools_session_ || !devtools_session_->IsOpen())
		return RI_NOT_READY;
	return devtools_session_->ExecuteEditCommand(command);
}

bool Tab::ReloadViaDevTools(bool ignore_cache) {
	return devtools_session_ && devtools_session_->ReloadInspectedWebContents(ignore_cache);
}

bool Tab::ForwardKeyboardEventToDevTools(const input::NativeWebKeyboardEvent &event) {
	return devtools_session_ && devtools_session_->ForwardKeyboardEvent(event);
}

void Tab::SyncDevToolsToolboxAttachment() {
	if (devtools_session_)
		devtools_session_->SyncToolboxAttachment();
}

void Tab::SyncDevToolsToolboxVisibility(bool visible) {
	if (devtools_session_)
		devtools_session_->SyncToolboxVisibility(visible);
}

void Tab::DestroyDevToolsSession(uint64_t generation) {
	if (generation != devtools_generation_)
		return;
	devtools_session_.reset();
}

void Tab::EmitDevToolsState(const ri_devtools_state &state) {
	PendingEvent event{RI_DEVTOOLS_STATE_CHANGED,		 profile_, id_, 0, 0, 0, {},
					   contents_->GetVisibleURL().spec()};
	event.boolean_flag = state.is_open;
	event.devtools_state = state;
	Engine::Get().Emit(std::move(event));
}

void Tab::EmitDevToolsActivateRequested(const ri_devtools_state &state) {
	PendingEvent event{RI_DEVTOOLS_ACTIVATE_REQUESTED,	 profile_, id_, 0, 0, 0, {},
					   contents_->GetVisibleURL().spec()};
	event.boolean_flag = state.is_docked;
	event.devtools_state = state;
	Engine::Get().Emit(std::move(event));
}

ri_status TabShowDevTools(ri_handle id, int detached) {
	if (auto status = Engine::UI(); status != RI_OK)
		return status;
	auto *tab = Engine::Get().FindTab(id);
	if (!tab)
		return RI_INVALID_HANDLE;
	return tab->ShowDevTools(detached != 0);
}

ri_status TabCloseDevTools(ri_handle id) {
	if (auto status = Engine::UI(); status != RI_OK)
		return status;
	auto *tab = Engine::Get().FindTab(id);
	if (!tab)
		return RI_INVALID_HANDLE;
	return tab->CloseDevTools();
}

ri_status TabInspectElementAt(ri_handle id, int x, int y) {
	if (auto status = Engine::UI(); status != RI_OK)
		return status;
	auto *tab = Engine::Get().FindTab(id);
	if (!tab)
		return RI_INVALID_HANDLE;
	return tab->InspectElement(tab->contents()->GetPrimaryMainFrame(), x, y);
}

ri_status TabIsDevToolsOpen(ri_handle id, int *is_open) {
	if (auto status = Engine::UI(); status != RI_OK)
		return status;
	if (!is_open)
		return RI_INVALID_ARGUMENT;
	auto *tab = Engine::Get().FindTab(id);
	if (!tab)
		return RI_INVALID_HANDLE;
	*is_open = tab->IsDevToolsOpen() ? 1 : 0;
	return RI_OK;
}

ri_status TabDevToolsAction(ri_handle id, ri_devtools_action action) {
	if (auto status = Engine::UI(); status != RI_OK)
		return status;
	switch (action) {
	case RI_DEVTOOLS_ACTION_TOGGLE:
	case RI_DEVTOOLS_ACTION_SHOW:
	case RI_DEVTOOLS_ACTION_SHOW_CONSOLE:
	case RI_DEVTOOLS_ACTION_SHOW_NETWORK:
	case RI_DEVTOOLS_ACTION_SHOW_ELEMENTS:
	case RI_DEVTOOLS_ACTION_INSPECT:
		break;
	default:
		return RI_INVALID_ARGUMENT;
	}
	auto *tab = Engine::Get().FindTab(id);
	if (!tab)
		return RI_INVALID_HANDLE;
	return tab->DevToolsAction(action);
}

ri_status TabGetDevToolsState(ri_handle id, ri_devtools_state *out_state) {
	if (auto status = Engine::UI(); status != RI_OK)
		return status;
	if (!out_state || out_state->struct_size < sizeof(ri_devtools_state))
		return RI_INVALID_ARGUMENT;
	auto *tab = Engine::Get().FindTab(id);
	if (!tab)
		return RI_INVALID_HANDLE;
	*out_state = tab->GetDevToolsState();
	return RI_OK;
}

ri_status TabAttachDevTools(ri_handle id, void *parent_view) {
	if (auto status = Engine::UI(); status != RI_OK)
		return status;
	auto *tab = Engine::Get().FindTab(id);
	if (!tab)
		return RI_INVALID_HANDLE;
	return tab->AttachDevTools(parent_view);
}

ri_status TabSetDevToolsVisible(ri_handle id, int visible) {
	if (auto status = Engine::UI(); status != RI_OK)
		return status;
	auto *tab = Engine::Get().FindTab(id);
	if (!tab)
		return RI_INVALID_HANDLE;
	return tab->SetDevToolsVisible(visible != 0);
}

ri_status TabFocusDevTools(ri_handle id) {
	if (auto status = Engine::UI(); status != RI_OK)
		return status;
	auto *tab = Engine::Get().FindTab(id);
	if (!tab)
		return RI_INVALID_HANDLE;
	return tab->FocusDevTools();
}

ri_status TabDevToolsSetDockSide(ri_handle id, ri_devtools_dock_side dock_side) {
	if (auto status = Engine::UI(); status != RI_OK)
		return status;
	if (!IsValidDockSide(dock_side))
		return RI_INVALID_ARGUMENT;
	auto *tab = Engine::Get().FindTab(id);
	if (!tab)
		return RI_INVALID_HANDLE;
	return tab->SetDevToolsDockSide(dock_side);
}

ri_status TabDevToolsExecuteEditCommand(ri_handle id, const char *command) {
	if (auto status = Engine::UI(); status != RI_OK)
		return status;
	if (!command)
		return RI_INVALID_ARGUMENT;
	auto *tab = Engine::Get().FindTab(id);
	if (!tab)
		return RI_INVALID_HANDLE;
	return tab->ExecuteDevToolsEditCommand(command);
}

namespace {

GURL BuildStandaloneDevToolsFrontendURL(bool is_worker, bool has_other_clients) {
	std::string url = std::string(is_worker ? kWorkerFrontendURL : kDefaultFrontendURL) +
					  "?remoteBase=" + DevToolsUI::GetRemoteBaseURL().spec() + "&can_dock=false";
	if (!is_worker)
		url += "&targetType=tab";
	if (has_other_clients)
		url += "&hasOtherClients=true";
	return DevToolsUIBindings::SanitizeFrontendURL(GURL(url));
}

class StandaloneDevToolsDelegate final : public DevToolsUIBindings::Delegate {
public:
	StandaloneDevToolsDelegate(ri_handle profile_id, ri_handle inspector_tab_id,
							   DevToolsUIBindings *bindings, content::WebContents *inspected)
		: profile_id_(profile_id), inspector_tab_id_(inspector_tab_id), bindings_(bindings),
		  inspected_(inspected ? inspected->GetWeakPtr() : nullptr) {}
	~StandaloneDevToolsDelegate() override = default;

	content::WebContents *GetInspectedWebContents() override { return inspected_.get(); }
	void ActivateWindow() override {}
	void CloseWindow() override {
		if (Tab *tab = Engine::Get().FindTab(inspector_tab_id_))
			tab->Event(RI_CLOSE_REQUESTED);
	}
	void Inspect(scoped_refptr<content::DevToolsAgentHost> host) override {
		if (!host)
			return;
		auto it = Engine::Get().profiles.find(profile_id_);
		if (it == Engine::Get().profiles.end() || !it->second.profile)
			return;
		const bool worker = host->GetType() == content::DevToolsAgentHost::kTypeServiceWorker ||
							host->GetType() == content::DevToolsAgentHost::kTypeSharedWorker;
		OpenDevToolsTabForAgentHost(it->second.profile, std::move(host), worker);
	}
	void SetInspectedPageBounds(const gfx::Rect &) override {}
	void InspectElementCompleted() override {}
	void SetIsDocked(bool) override {
		if (bindings_)
			bindings_->CallClientMethod("DevToolsAPI", "setDockSide", base::Value("undocked"));
	}
	void OpenInNewTab(const std::string &url_str,
					  const std::optional<std::string> & /*initiator_id*/) override {
		GURL url(url_str);
		if (!url.is_valid())
			return;
		Tab *tab = AdoptExternalTab(profile_id_, nullptr, url,
									WindowOpenDisposition::kNewForegroundTab, inspector_tab_id_);
		if (tab && tab->contents()) {
			tab->contents()->GetController().LoadURL(url, content::Referrer(),
													 ui::PAGE_TRANSITION_LINK, {});
		}
	}
	void OpenSearchResultsInNewTab(const std::string &) override {}
	void SetWhitelistedShortcuts(const std::string &) override {}
	void SetEyeDropperActive(bool) override {}
	void OpenNodeFrontend() override {}
	void InspectedContentsClosing() override { CloseWindow(); }
	void OnLoadCompleted() override {
		if (bindings_)
			bindings_->CallClientMethod("DevToolsAPI", "setDockSide", base::Value("undocked"));
	}
	void ReadyForTest() override {}
	void ConnectionReady() override {}
	void SetOpenNewWindowForPopups(bool) override {}
	infobars::ContentInfoBarManager *GetInfoBarManager() override { return nullptr; }
	void RenderProcessGone(bool /*crashed*/) override {
		const ri_handle tab_id = inspector_tab_id_;
		if (bindings_) {
			auto *raw_bindings = bindings_.get();
			bindings_ = nullptr;
			raw_bindings->Detach();
		}
		base::SingleThreadTaskRunner::GetCurrentDefault()->PostTask(
			FROM_HERE, base::BindOnce(
						   [](ri_handle id) {
							   if (Tab *tab = Engine::Get().FindTab(id))
								   tab->Event(RI_CLOSE_REQUESTED);
						   },
						   tab_id));
	}
	void ShowCertificateViewer(const std::string &) override {}
	int GetDockStateForLogging() override { return 0; }
	int GetOpenedByForLogging() override { return 1; }
	int GetClosedByForLogging() override { return 3; }

private:
	ri_handle profile_id_ = 0;
	ri_handle inspector_tab_id_ = 0;
	raw_ptr<DevToolsUIBindings> bindings_ = nullptr;
	base::WeakPtr<content::WebContents> inspected_;
};

} // namespace

ri_handle OpenDevToolsTabForAgentHost(Profile *profile,
									  scoped_refptr<content::DevToolsAgentHost> agent_host,
									  bool is_worker) {
	if (!profile || !agent_host)
		return 0;
	if (!is_worker) {
		if (content::WebContents *wc = agent_host->GetWebContents()) {
			if (Tab *existing_tab = Engine::Get().FindTabByContents(wc)) {
				existing_tab->ShowDevTools(/*detached=*/false);
				return existing_tab->id();
			}
		}
	}
	Profile *target_profile = (profile->IsPrimaryOTRProfile() || profile->IsDevToolsOTRProfile())
								  ? profile
								  : profile->GetOriginalProfile();
	const ri_handle profile_id = Engine::Get().FindProfileHandle(target_profile);
	if (!profile_id)
		return 0;
	const GURL url = BuildStandaloneDevToolsFrontendURL(is_worker, agent_host->IsAttached());
	std::unique_ptr<content::WebContents> inspector_wc =
		content::WebContents::Create(content::WebContents::CreateParams(target_profile));
	inspector_wc->GetController().LoadURL(url, content::Referrer(),
										  ui::PAGE_TRANSITION_AUTO_TOPLEVEL, {});
	DevToolsUIBindings *bindings = DevToolsUIBindings::ForWebContents(inspector_wc.get());
	if (!bindings)
		return 0;
	content::WebContents *inspected_wc = is_worker ? nullptr : agent_host->GetWebContents();
	Tab *inspector_tab = AdoptExternalTab(profile_id, std::move(inspector_wc), url,
										  WindowOpenDisposition::kNewPopup);
	if (!inspector_tab)
		return 0;
	bindings->SetDelegate(
		new StandaloneDevToolsDelegate(profile_id, inspector_tab->id(), bindings, inspected_wc));
	if (is_worker) {
		bindings->AttachViaBrowserTarget(agent_host);
	} else {
		bindings->AttachTo(agent_host.get());
	}
	return inspector_tab->id();
}

} // namespace riarc::sdk
