#include "riarc/sdk/chromium/ri_extensions.h"

#include "base/functional/bind.h"
#include "base/memory/raw_ptr.h"
#include "base/memory/weak_ptr.h"
#include "base/no_destructor.h"
#include "base/scoped_observation.h"
#include "base/strings/utf_string_conversions.h"
#include "base/task/single_thread_task_runner.h"
#include "chrome/browser/extensions/browser_extension_window_controller.h"
#include "chrome/browser/extensions/context_menu_helpers.h"
#include "chrome/browser/extensions/context_menu_matcher.h"
#include "chrome/browser/extensions/extension_action_runner.h"
#include "chrome/browser/extensions/extension_context_menu_model.h"
#include "chrome/browser/extensions/extension_view.h"
#include "chrome/browser/extensions/extension_view_host.h"
#include "chrome/browser/profiles/profile.h"
#include "chrome/browser/ui/extensions/extension_popup_types.h"
#include "chrome/browser/ui/toolbar/toolbar_actions_model.h"
#include "components/sessions/content/session_tab_helper.h"
#include "content/public/browser/devtools_agent_host.h"
#include "content/public/browser/eye_dropper.h"
#include "content/public/browser/global_routing_id.h"
#include "content/public/browser/keyboard_event_processing_result.h"
#include "content/public/browser/render_frame_host.h"
#include "content/public/browser/render_widget_host_view.h"
#include "content/public/browser/web_contents.h"
#include "content/public/browser/web_contents_observer.h"
#include "extensions/browser/extension_action.h"
#include "extensions/browser/extension_action_manager.h"
#include "extensions/browser/extension_host.h"
#include "extensions/browser/extension_registry.h"
#include "extensions/browser/extension_registry_observer.h"
#include "extensions/common/extension.h"
#include "extensions/common/mojom/view_type.mojom.h"
#include "riarc/sdk/chromium/ri_browser_host.h"
#include "riarc/sdk/chromium/ri_platform.h"
#include "riarc/sdk/chromium/ri_sdk_internal.h"
#include "ui/base/models/image_model.h"
#include "ui/base/models/menu_model.h"
#include "ui/color/color_provider_manager.h"
#include "ui/gfx/codec/png_codec.h"
#include "ui/gfx/geometry/size.h"
#include "ui/gfx/image/image.h"
#include "ui/gfx/image/image_skia.h"
#include "ui/gfx/image/image_skia_rep.h"
#include "ui/menus/simple_menu_model.h"
#include "ui/native_theme/native_theme.h"
#include <algorithm>
#include <deque>
#include <map>
#include <memory>
#include <set>
#include <string>
#include <utility>
#include <vector>

namespace riarc::sdk {
namespace {

std::vector<uint8_t> EncodeMenuIcon(const ui::ImageModel &icon_model) {
	if (icon_model.IsEmpty())
		return {};
	const ui::ColorProvider *cp = ui::ColorProviderManager::Get().GetColorProviderFor(
		ui::NativeTheme::GetInstanceForNativeUi()->GetColorProviderKey(nullptr));
	gfx::ImageSkia skia = icon_model.Rasterize(cp);
	if (skia.isNull())
		return {};
	gfx::ImageSkiaRep rep = skia.GetRepresentation(2.0f);
	if (rep.is_null())
		rep = skia.GetRepresentation(1.0f);
	if (rep.is_null())
		return {};
	auto png = gfx::PNGCodec::EncodeBGRASkBitmap(rep.GetBitmap(), false);
	return png ? std::move(*png) : std::vector<uint8_t>();
}

std::vector<DynamicContextMenuItem> SerializeMenuModel(ui::MenuModel *model,
													   std::set<int32_t> *command_ids) {
	std::vector<DynamicContextMenuItem> result;
	if (!model)
		return result;
	const size_t count = model->GetItemCount();
	for (size_t i = 0; i < count; ++i) {
		if (!model->IsVisibleAt(i))
			continue;
		const ui::MenuModel::ItemType type = model->GetTypeAt(i);
		DynamicContextMenuItem item;
		item.command_id = model->GetCommandIdAt(i);
		item.label = base::UTF16ToUTF8(model->GetLabelAt(i));
		item.enabled = model->IsEnabledAt(i);
		item.checked = model->IsItemCheckedAt(i);
		item.icon_png = EncodeMenuIcon(model->GetIconAt(i));
		switch (type) {
		case ui::MenuModel::TYPE_SEPARATOR:
			item.type = RI_CONTEXT_ITEM_SEPARATOR;
			break;
		case ui::MenuModel::TYPE_CHECK:
			item.type = RI_CONTEXT_ITEM_CHECK;
			if (command_ids)
				command_ids->insert(item.command_id);
			break;
		case ui::MenuModel::TYPE_RADIO:
			item.type = RI_CONTEXT_ITEM_RADIO;
			if (command_ids)
				command_ids->insert(item.command_id);
			break;
		case ui::MenuModel::TYPE_SUBMENU:
			item.type = RI_CONTEXT_ITEM_SUBMENU;
			item.children = SerializeMenuModel(model->GetSubmenuModelAt(i), command_ids);
			break;
		default:
			item.type = RI_CONTEXT_ITEM_COMMAND;
			if (command_ids)
				command_ids->insert(item.command_id);
			break;
		}
		result.push_back(std::move(item));
	}
	return result;
}

bool ExecuteCommandInMenuModel(ui::MenuModel *model, int32_t command_id) {
	if (!model)
		return false;
	const size_t count = model->GetItemCount();
	for (size_t i = 0; i < count; ++i) {
		if (model->GetTypeAt(i) == ui::MenuModel::TYPE_SUBMENU) {
			if (ExecuteCommandInMenuModel(model->GetSubmenuModelAt(i), command_id))
				return true;
		} else if (model->GetTypeAt(i) != ui::MenuModel::TYPE_SEPARATOR &&
				   model->GetCommandIdAt(i) == command_id) {
			if (!model->IsEnabledAt(i))
				return false;
			model->ActivatedAt(i, /*event_flags=*/0);
			return true;
		}
	}
	return false;
}

gfx::Size ClampPopupSize(const gfx::Size &size) {
	return gfx::Size(std::clamp(size.width(), extensions::kExtensionPopupMinSize.width(),
								extensions::kExtensionPopupMaxSize.width()),
					 std::clamp(size.height(), extensions::kExtensionPopupMinSize.height(),
								extensions::kExtensionPopupMaxSize.height()));
}

class SdkExtensionViewHostDelegate final : public extensions::ExtensionViewHost::Delegate {
public:
	explicit SdkExtensionViewHostDelegate(SdkBrowserHost *browser_host)
		: browser_host_(browser_host) {}
	~SdkExtensionViewHostDelegate() override = default;

	content::WebContents *OpenURL(
		const content::OpenURLParams &params,
		base::OnceCallback<void(content::NavigationHandle &)> navigation_handle_callback) override {
		return browser_host_ ? browser_host_->OpenURL(params, std::move(navigation_handle_callback))
							 : nullptr;
	}

	content::KeyboardEventProcessingResult
	PreHandleKeyboardEvent(content::WebContents *, const input::NativeWebKeyboardEvent &) override {
		return content::KeyboardEventProcessingResult::NOT_HANDLED;
	}

	std::unique_ptr<content::EyeDropper> OpenEyeDropper(content::RenderFrameHost *,
														content::EyeDropperListener *) override {
		return nullptr;
	}

	extensions::WindowController *GetExtensionWindowController() override {
		return browser_host_ ? extensions::BrowserExtensionWindowController::From(browser_host_)
							 : nullptr;
	}

private:
	raw_ptr<SdkBrowserHost> browser_host_ = nullptr;
};

class SdkExtensionPopup final : public extensions::ExtensionView,
								public extensions::ExtensionRegistryObserver,
								public content::WebContentsObserver {
public:
	SdkExtensionPopup(ri_handle popup_id, ri_handle profile_id, ri_handle tab_id, Profile *profile,
					  SdkBrowserHost *browser_host, const extensions::Extension &extension,
					  const GURL &popup_url, ShowPopupCallback api_callback);
	SdkExtensionPopup(const SdkExtensionPopup &) = delete;
	SdkExtensionPopup &operator=(const SdkExtensionPopup &) = delete;
	~SdkExtensionPopup() override;

	ri_handle id() const { return popup_id_; }
	ri_handle profile_id() const { return profile_id_; }
	ri_handle tab_id() const { return tab_id_; }
	SdkBrowserHost *browser_host() const { return browser_host_; }
	const std::string &extension_id() const { return extension_id_; }
	extensions::ExtensionViewHost *host() { return host_.get(); }
	content::WebContents *contents() { return host_ ? host_->host_contents() : nullptr; }

	void Start();
	ri_status Attach(void *parent_view);
	void Detach();
	ri_status Focus();
	ri_status Inspect();
	void RequestClose();

	// extensions::ExtensionView:
	gfx::NativeView GetNativeView() override {
		return contents() ? contents()->GetNativeView() : gfx::NativeView();
	}
	void ResizeDueToAutoResize(content::WebContents *web_contents,
							   const gfx::Size &new_size) override;
	void RenderFrameCreated(content::RenderFrameHost *render_frame_host) override;
	bool HandleKeyboardEvent(content::WebContents *source,
							 const input::NativeWebKeyboardEvent &event) override {
		return platform::HandleUnhandledKeyboardEvent(source, event);
	}
	void OnLoaded() override;

	// extensions::ExtensionRegistryObserver:
	void OnExtensionUnloaded(content::BrowserContext *, const extensions::Extension *extension,
							 extensions::UnloadedExtensionReason) override;

	// content::WebContentsObserver:
	void RenderFrameHostChanged(content::RenderFrameHost *old_host,
								content::RenderFrameHost *new_host) override;
	void PrimaryMainFrameRenderProcessGone(base::TerminationStatus status) override;
	void WebContentsDestroyed() override;

private:
	void EnableAutoResizeOnFrame(content::RenderFrameHost *rfh);
	void OnHostCloseRequested(extensions::ExtensionHost *host);
	void ReleaseActiveHold();
	void ScheduleClose(ri_status close_status);
	void EmitClosedIfNeeded();

	ri_handle popup_id_ = 0;
	ri_handle profile_id_ = 0;
	ri_handle tab_id_ = 0;
	raw_ptr<Profile> profile_ = nullptr;
	raw_ptr<SdkBrowserHost> browser_host_ = nullptr;
	bool holding_browser_active_ = false;
	bool close_scheduled_ = false;
	ri_status close_status_ = RI_OK;
	std::string extension_id_;
	GURL popup_url_;
	gfx::Size current_size_{320, 240};
	bool closed_emitted_ = false;
	ShowPopupCallback api_callback_;
	std::unique_ptr<extensions::ExtensionViewHost> host_;
	base::ScopedObservation<extensions::ExtensionRegistry, extensions::ExtensionRegistryObserver>
		registry_observation_{this};
	base::WeakPtrFactory<SdkExtensionPopup> weak_{this};
};

std::map<ri_handle, std::unique_ptr<SdkExtensionPopup>> &LivePopups() {
	static base::NoDestructor<std::map<ri_handle, std::unique_ptr<SdkExtensionPopup>>> popups;
	return *popups;
}

void DestroyPopupById(ri_handle popup_id) {
	auto &popups = LivePopups();
	auto it = popups.find(popup_id);
	if (it == popups.end())
		return;
	std::unique_ptr<SdkExtensionPopup> popup = std::move(it->second);
	popups.erase(it);
	popup.reset();
}

SdkExtensionPopup::SdkExtensionPopup(ri_handle popup_id, ri_handle profile_id, ri_handle tab_id,
									 Profile *profile, SdkBrowserHost *browser_host,
									 const extensions::Extension &extension, const GURL &popup_url,
									 ShowPopupCallback api_callback)
	: popup_id_(popup_id), profile_id_(profile_id), tab_id_(tab_id), profile_(profile),
	  browser_host_(browser_host), extension_id_(extension.id()), popup_url_(popup_url),
	  api_callback_(std::move(api_callback)) {
	if (browser_host_) {
		browser_host_->IncrementPopupActiveHold();
		holding_browser_active_ = true;
	}
	auto delegate = std::make_unique<SdkExtensionViewHostDelegate>(browser_host_);
	host_ = std::make_unique<extensions::ExtensionViewHost>(
		&extension, profile_, popup_url_, extensions::mojom::ViewType::kExtensionPopup,
		std::move(delegate));
	host_->set_view(this);
	host_->SetCloseHandler(
		base::BindOnce(&SdkExtensionPopup::OnHostCloseRequested, weak_.GetWeakPtr()));
	if (content::WebContents *wc = host_->host_contents()) {
		Observe(wc);
	}
	if (auto *registry = extensions::ExtensionRegistry::Get(profile_)) {
		registry_observation_.Observe(registry);
	}
}

SdkExtensionPopup::~SdkExtensionPopup() {
	weak_.InvalidateWeakPtrs();
	registry_observation_.Reset();
	Observe(nullptr);
	if (api_callback_) {
		std::move(api_callback_).Run(nullptr);
	}
	if (content::WebContents *wc = contents()) {
		platform::DetachWebContentsView(wc);
	}
	if (host_) {
		host_->set_view(nullptr);
		host_.reset();
	}
	ReleaseActiveHold();
	EmitClosedIfNeeded();
}

void SdkExtensionPopup::Start() {
	if (!host_)
		return;
	host_->CreateRendererSoon();
	if (content::WebContents *wc = contents()) {
		EnableAutoResizeOnFrame(wc->GetPrimaryMainFrame());
	}
	PendingEvent event{
		RI_EXTENSION_POPUP_OPENED, profile_id_, tab_id_, popup_id_, 0, RI_OK, extension_id_,
		popup_url_.spec()};
	event.extension_popup = OwnedExtensionPopupData{popup_id_, extension_id_, current_size_.width(),
													current_size_.height()};
	Engine::Get().Emit(std::move(event));
}

ri_status SdkExtensionPopup::Attach(void *parent_view) {
	if (parent_view && close_scheduled_)
		return RI_NOT_READY;
	if (content::WebContents *wc = contents()) {
		platform::AttachWebContentsView(wc, parent_view);
		if (parent_view) {
			wc->WasShown();
			EnableAutoResizeOnFrame(wc->GetPrimaryMainFrame());
		}
	}
	return RI_OK;
}

void SdkExtensionPopup::Detach() {
	if (content::WebContents *wc = contents()) {
		platform::DetachWebContentsView(wc);
	}
}

ri_status SdkExtensionPopup::Focus() {
	if (close_scheduled_)
		return RI_NOT_READY;
	if (content::WebContents *wc = contents()) {
		wc->Focus();
	}
	return RI_OK;
}

ri_status SdkExtensionPopup::Inspect() {
	if (close_scheduled_)
		return RI_NOT_READY;
	content::WebContents *wc = contents();
	if (!wc || !profile_)
		return RI_NOT_READY;
	auto agent = content::DevToolsAgentHost::GetOrCreateForTab(wc);
	if (!agent)
		return RI_FAILED;
	const ri_handle inspector_tab =
		OpenDevToolsTabForAgentHost(profile_, std::move(agent), /*is_worker=*/false);
	return inspector_tab != 0 ? RI_OK : RI_FAILED;
}

void SdkExtensionPopup::RequestClose() {
	DestroyPopupById(popup_id_);
}

void SdkExtensionPopup::EnableAutoResizeOnFrame(content::RenderFrameHost *rfh) {
	if (!rfh || !rfh->IsRenderFrameLive())
		return;
	if (auto *rwhv = rfh->GetView()) {
		rwhv->EnableAutoResize(extensions::kExtensionPopupMinSize,
							   extensions::kExtensionPopupMaxSize);
	}
}

void SdkExtensionPopup::RenderFrameCreated(content::RenderFrameHost *render_frame_host) {
	EnableAutoResizeOnFrame(render_frame_host);
}

void SdkExtensionPopup::RenderFrameHostChanged(content::RenderFrameHost *,
											   content::RenderFrameHost *new_host) {
	EnableAutoResizeOnFrame(new_host);
}

void SdkExtensionPopup::ResizeDueToAutoResize(content::WebContents *, const gfx::Size &new_size) {
	const gfx::Size clamped = ClampPopupSize(new_size);
	if (clamped == current_size_)
		return;
	current_size_ = clamped;
	PendingEvent event{
		RI_EXTENSION_POPUP_RESIZED, profile_id_, tab_id_, popup_id_, 0, RI_OK, extension_id_,
		popup_url_.spec()};
	event.extension_popup =
		OwnedExtensionPopupData{popup_id_, extension_id_, clamped.width(), clamped.height()};
	Engine::Get().Emit(std::move(event));
}

void SdkExtensionPopup::OnLoaded() {
	if (content::WebContents *wc = contents()) {
		EnableAutoResizeOnFrame(wc->GetPrimaryMainFrame());
	}
	if (api_callback_) {
		std::move(api_callback_).Run(host_.get());
	}
}

void SdkExtensionPopup::OnExtensionUnloaded(content::BrowserContext *,
											const extensions::Extension *extension,
											extensions::UnloadedExtensionReason) {
	if (extension && extension->id() == extension_id_) {
		ScheduleClose(RI_OK);
	}
}

void SdkExtensionPopup::PrimaryMainFrameRenderProcessGone(base::TerminationStatus status) {
	const ri_status close_status =
		(status == base::TERMINATION_STATUS_NORMAL_TERMINATION) ? RI_OK : RI_FAILED;
	ScheduleClose(close_status);
}

void SdkExtensionPopup::WebContentsDestroyed() {
	ScheduleClose(RI_OK);
}

void SdkExtensionPopup::OnHostCloseRequested(extensions::ExtensionHost *) {
	ScheduleClose(RI_OK);
}

void SdkExtensionPopup::ReleaseActiveHold() {
	if (holding_browser_active_ && browser_host_) {
		holding_browser_active_ = false;
		browser_host_->DecrementPopupActiveHold();
	}
}

void SdkExtensionPopup::ScheduleClose(ri_status close_status) {
	if (close_status_ == RI_OK && close_status != RI_OK) {
		close_status_ = close_status;
	}
	ReleaseActiveHold();
	if (content::WebContents *wc = contents()) {
		platform::DetachWebContentsView(wc);
	}
	if (close_scheduled_)
		return;
	close_scheduled_ = true;
	const ri_handle id = popup_id_;
	base::SingleThreadTaskRunner::GetCurrentDefault()->PostTask(
		FROM_HERE, base::BindOnce(&DestroyPopupById, id));
}

void SdkExtensionPopup::EmitClosedIfNeeded() {
	if (closed_emitted_)
		return;
	closed_emitted_ = true;
	PendingEvent event{RI_EXTENSION_POPUP_CLOSED,
					   profile_id_,
					   tab_id_,
					   popup_id_,
					   0,
					   close_status_,
					   extension_id_,
					   {}};
	event.extension_popup = OwnedExtensionPopupData{popup_id_, extension_id_, 0, 0};
	Engine::Get().Emit(std::move(event));
}

ri_handle OpenExtensionPopupInternal(ri_handle profile_id, ri_handle tab_id, Profile *profile,
									 SdkBrowserHost *browser_host,
									 const extensions::Extension &extension, const GURL &popup_url,
									 ShowPopupCallback api_callback, bool inspect_immediately) {
	// Close any existing popup on the same browser host before opening a new one.
	CloseExtensionPopupsForHost(browser_host);
	const ri_handle popup_id = Engine::Get().Next();
	auto popup =
		std::make_unique<SdkExtensionPopup>(popup_id, profile_id, tab_id, profile, browser_host,
											extension, popup_url, std::move(api_callback));
	SdkExtensionPopup *raw = popup.get();
	LivePopups().emplace(popup_id, std::move(popup));
	raw->Start();
	if (inspect_immediately) {
		raw->Inspect();
	}
	return popup_id;
}

// -----------------------------------------------------------------------------
// Active Extension Action Right-Click Menus
// -----------------------------------------------------------------------------

struct ActiveActionMenu : public extensions::ExtensionContextMenuModel::PopupDelegate {
	ri_handle profile_id = 0;
	ri_handle tab_id = 0;
	raw_ptr<Profile> profile = nullptr;
	raw_ptr<SdkBrowserHost> browser_host = nullptr;
	std::string extension_id;
	std::unique_ptr<extensions::ExtensionContextMenuModel> model;
	std::set<int32_t> command_ids;

	void InspectPopup() override {
		if (!profile || !browser_host)
			return;
		auto *registry = extensions::ExtensionRegistry::Get(profile);
		auto *action_manager = extensions::ExtensionActionManager::Get(profile);
		if (!registry || !action_manager)
			return;
		const extensions::Extension *ext = registry->enabled_extensions().GetByID(extension_id);
		if (!ext)
			return;
		extensions::ExtensionAction *action = action_manager->GetExtensionAction(*ext);
		if (!action)
			return;
		Tab *tab = Engine::Get().FindTab(tab_id);
		const int chrome_tab_id = (tab && tab->contents())
									  ? sessions::SessionTabHelper::IdForTab(tab->contents()).id()
									  : extensions::ExtensionAction::kDefaultTabId;
		GURL popup_url = action->GetPopupUrl(chrome_tab_id);
		if (!popup_url.is_valid())
			return;
		OpenExtensionPopupInternal(profile_id, tab_id, profile, browser_host, *ext, popup_url, {},
								   /*inspect_immediately=*/true);
	}
};

std::map<uint64_t, std::unique_ptr<ActiveActionMenu>> &ActiveActionMenus() {
	static base::NoDestructor<std::map<uint64_t, std::unique_ptr<ActiveActionMenu>>> menus;
	return *menus;
}

// -----------------------------------------------------------------------------
// Page Context Menu State (chrome.contextMenus)
// -----------------------------------------------------------------------------

struct PageExtensionMenuState final : public ui::SimpleMenuModel::Delegate {
	content::GlobalRenderFrameHostId rfh_id;
	content::ContextMenuParams params;
	std::unique_ptr<ui::SimpleMenuModel> model;
	std::unique_ptr<extensions::ContextMenuMatcher> matcher;

	bool IsCommandIdChecked(int command_id) const override {
		return matcher && matcher->IsCommandIdChecked(command_id);
	}
	bool IsCommandIdEnabled(int command_id) const override {
		return matcher && matcher->IsCommandIdEnabled(command_id);
	}
	bool IsCommandIdVisible(int command_id) const override {
		return matcher && matcher->IsCommandIdVisible(command_id);
	}
	void ExecuteCommand(int command_id, int) override {
		auto *rfh = content::RenderFrameHost::FromID(rfh_id);
		if (!rfh || !matcher)
			return;
		auto *wc = content::WebContents::FromRenderFrameHost(rfh);
		if (!wc)
			return;
		matcher->ExecuteCommand(command_id, wc, rfh, params);
	}
};

} // namespace

// -----------------------------------------------------------------------------
// Lifecycle Teardown Helpers
// -----------------------------------------------------------------------------

void CloseExtensionPopupsForTab(ri_handle tab_id) {
	CancelPendingExtensionPromptsForTab(tab_id);

	std::vector<ri_handle> ids;
	for (const auto &[id, popup] : LivePopups()) {
		if (popup->tab_id() == tab_id)
			ids.push_back(id);
	}
	for (ri_handle id : ids)
		DestroyPopupById(id);

	std::erase_if(ActiveActionMenus(),
				  [tab_id](const auto &entry) { return entry.second->tab_id == tab_id; });
}

void CloseExtensionPopupsForHost(SdkBrowserHost *host) {
	if (!host)
		return;
	std::vector<ri_handle> ids;
	for (const auto &[id, popup] : LivePopups()) {
		if (popup->browser_host() == host)
			ids.push_back(id);
	}
	for (ri_handle id : ids)
		DestroyPopupById(id);

	std::erase_if(ActiveActionMenus(),
				  [host](const auto &entry) { return entry.second->browser_host == host; });
}

void ShutdownExtensionsForProfile(ri_handle profile_id) {
	auto it = Engine::Get().profiles.find(profile_id);
	if (it != Engine::Get().profiles.end()) {
		it->second.extension_observer.reset();
	}

	std::vector<ri_handle> ids;
	for (const auto &[id, popup] : LivePopups()) {
		if (popup->profile_id() == profile_id)
			ids.push_back(id);
	}
	for (ri_handle id : ids)
		DestroyPopupById(id);

	std::erase_if(ActiveActionMenus(), [profile_id](const auto &entry) {
		return entry.second->profile_id == profile_id;
	});

	CancelPendingExtensionPromptsForProfile(profile_id);
}

void ShutdownAllExtensions() {
	std::map<ri_handle, std::unique_ptr<SdkExtensionPopup>> popups;
	popups.swap(LivePopups());
	popups.clear();
	ActiveActionMenus().clear();
	CancelAllPendingExtensionPrompts();
	for (auto &[_, lease] : Engine::Get().profiles) {
		lease.extension_observer.reset();
	}
}

// -----------------------------------------------------------------------------
// Page Context Menu Integration (chrome.contextMenus)
// -----------------------------------------------------------------------------

PageExtensionContextMenuResult
PopulatePageExtensionContextMenu(content::WebContents *contents, content::RenderFrameHost *rfh,
								 const content::ContextMenuParams &params) {
	PageExtensionContextMenuResult result;
	if (!contents || !rfh)
		return result;
	auto *browser_context = contents->GetBrowserContext();
	if (!browser_context)
		return result;

	auto state = std::make_shared<PageExtensionMenuState>();
	state->rfh_id = rfh->GetGlobalId();
	state->params = params;
	state->model = std::make_unique<ui::SimpleMenuModel>(state.get());
	state->matcher = std::make_unique<extensions::ContextMenuMatcher>(
		browser_context, state.get(), state->model.get(),
		base::BindRepeating(&extensions::context_menu_helpers::MenuItemMatchesParams, params));
	extensions::context_menu_helpers::PopulateExtensionItems(browser_context, params,
															 *state->matcher);
	if (state->model->GetItemCount() == 0)
		return result;

	result.items = SerializeMenuModel(state->model.get(), nullptr);
	result.executor = [state](int32_t command_id, ri_handle *) -> bool {
		return ExecuteCommandInMenuModel(state->model.get(), command_id);
	};
	return result;
}

// -----------------------------------------------------------------------------
// Extension Action Execution, Popups & Action Menus C ABI Handlers
// -----------------------------------------------------------------------------

ri_status TabInvokeExtensionAction(ri_handle tab_handle, const char *extension_id,
								   ri_handle *out_popup) {
	if (auto status = Engine::UI(); status != RI_OK)
		return status;
	if (!extension_id || !*extension_id || !out_popup)
		return RI_INVALID_ARGUMENT;
	*out_popup = 0;

	auto &e = Engine::Get();
	Tab *tab = e.FindTab(tab_handle);
	if (!tab)
		return RI_INVALID_HANDLE;
	auto prof_it = e.profiles.find(tab->profile());
	if (prof_it == e.profiles.end() || !prof_it->second.profile)
		return RI_NOT_READY;
	Profile *profile = prof_it->second.profile;
	content::WebContents *wc = tab->contents();
	if (!wc)
		return RI_NOT_READY;

	auto *registry = extensions::ExtensionRegistry::Get(profile);
	if (!registry)
		return RI_NOT_READY;
	const extensions::Extension *ext = registry->enabled_extensions().GetByID(extension_id);
	if (!ext)
		return RI_INVALID_ARGUMENT;

	auto *action_runner = extensions::ExtensionActionRunner::GetForWebContents(wc);
	if (!action_runner)
		return RI_NOT_READY;

	SdkBrowserHost *host = tab->tab_interface()->browser_host();
	if (!host)
		host = e.FindActiveOrDefaultBrowserHost(tab->profile());
	if (!host)
		return RI_NOT_READY;

	// Ensure this tab is active in its browser host so chrome.tabs.query({active:true,
	// currentWindow:true}) resolves to it during onClicked or popup execution.
	if (host->tab_list()->GetActiveTab() != tab->tab_interface()) {
		if (!host->tab_list()->ContainsTab(tab->tab_interface())) {
			host->tab_list()->AddTab(tab->tab_interface(), /*make_active=*/true);
		} else {
			host->tab_list()->ActivateTab(tab->tab_interface()->GetHandle());
		}
	}

	const auto show_action = action_runner->RunAction(ext, /*grant_tab_permissions=*/true);
	if (show_action == extensions::ExtensionAction::ShowAction::kShowPopup) {
		auto *action_manager = extensions::ExtensionActionManager::Get(profile);
		extensions::ExtensionAction *action =
			action_manager ? action_manager->GetExtensionAction(*ext) : nullptr;
		if (!action)
			return RI_FAILED;
		const int chrome_tab_id = sessions::SessionTabHelper::IdForTab(wc).id();
		const GURL popup_url = action->GetPopupUrl(chrome_tab_id);
		if (!popup_url.is_valid())
			return RI_FAILED;
		*out_popup = OpenExtensionPopupInternal(tab->profile(), tab->id(), profile, host, *ext,
												popup_url, {}, /*inspect_immediately=*/false);
	}
	return RI_OK;
}

ri_status ExtensionPopupAttach(ri_handle popup_id, void *parent_view) {
	if (auto status = Engine::UI(); status != RI_OK)
		return status;
	auto it = LivePopups().find(popup_id);
	if (it == LivePopups().end())
		return RI_INVALID_HANDLE;
	return it->second->Attach(parent_view);
}

ri_status ExtensionPopupDetach(ri_handle popup_id) {
	if (auto status = Engine::UI(); status != RI_OK)
		return status;
	auto it = LivePopups().find(popup_id);
	if (it == LivePopups().end())
		return RI_INVALID_HANDLE;
	it->second->Detach();
	return RI_OK;
}

ri_status ExtensionPopupFocus(ri_handle popup_id) {
	if (auto status = Engine::UI(); status != RI_OK)
		return status;
	auto it = LivePopups().find(popup_id);
	if (it == LivePopups().end())
		return RI_INVALID_HANDLE;
	return it->second->Focus();
}

ri_status ExtensionPopupClose(ri_handle popup_id) {
	if (auto status = Engine::UI(); status != RI_OK)
		return status;
	auto it = LivePopups().find(popup_id);
	if (it == LivePopups().end())
		return RI_INVALID_HANDLE;
	it->second->RequestClose();
	return RI_OK;
}

ri_status ExtensionPopupInspect(ri_handle popup_id) {
	if (auto status = Engine::UI(); status != RI_OK)
		return status;
	auto it = LivePopups().find(popup_id);
	if (it == LivePopups().end())
		return RI_INVALID_HANDLE;
	return it->second->Inspect();
}

ri_status TabQueryExtensionActionMenu(ri_handle tab_handle, const char *extension_id,
									  ri_extension_action_menu_callback callback, void *context) {
	if (auto status = Engine::UI(); status != RI_OK)
		return status;
	if (!extension_id || !*extension_id || !callback)
		return RI_INVALID_ARGUMENT;

	auto &e = Engine::Get();
	Tab *tab = e.FindTab(tab_handle);
	if (!tab)
		return RI_INVALID_HANDLE;
	auto prof_it = e.profiles.find(tab->profile());
	if (prof_it == e.profiles.end() || !prof_it->second.profile)
		return RI_NOT_READY;
	Profile *profile = prof_it->second.profile;
	auto *registry = extensions::ExtensionRegistry::Get(profile);
	if (!registry)
		return RI_NOT_READY;
	const extensions::Extension *ext = registry->enabled_extensions().GetByID(extension_id);
	if (!ext)
		return RI_INVALID_ARGUMENT;

	SdkBrowserHost *host = tab->tab_interface()->browser_host();
	if (!host)
		host = e.FindActiveOrDefaultBrowserHost(tab->profile());
	if (!host)
		return RI_NOT_READY;

	if (host->tab_list()->GetActiveTab() != tab->tab_interface()) {
		if (!host->tab_list()->ContainsTab(tab->tab_interface())) {
			host->tab_list()->AddTab(tab->tab_interface(), /*make_active=*/true);
		} else {
			host->tab_list()->ActivateTab(tab->tab_interface()->GetHandle());
		}
	}

	auto *toolbar_model = ToolbarActionsModel::Get(profile);
	const bool is_pinned = toolbar_model && toolbar_model->IsActionPinned(ext->id());
	const bool can_pin = toolbar_model && toolbar_model->HasAction(ext->id());

	auto active = std::make_unique<ActiveActionMenu>();
	active->profile_id = tab->profile();
	active->tab_id = tab->id();
	active->profile = profile;
	active->browser_host = host;
	active->extension_id = ext->id();
	active->model = std::make_unique<extensions::ExtensionContextMenuModel>(
		ext, host, is_pinned, active.get(), can_pin,
		extensions::ExtensionContextMenuModel::ContextMenuSource::kToolbarAction);
	active->model->OnMenuWillShow(active->model.get());

	std::vector<DynamicContextMenuItem> items =
		SerializeMenuModel(active->model.get(), &active->command_ids);

	const uint64_t request_id = e.Next();
	std::string ext_id_copy = active->extension_id;
	ActiveActionMenus().emplace(request_id, std::move(active));

	std::deque<std::vector<ri_context_menu_item>> storage;
	ri_extension_action_menu menu{};
	menu.struct_size = sizeof(menu);
	menu.request_id = request_id;
	menu.extension_id = ext_id_copy.c_str();
	menu.items = MarshalDynamicMenuItems(items, storage);
	menu.item_count = items.size();
	callback(context, &menu);
	return RI_OK;
}

ri_status ExtensionActionMenuExecute(uint64_t request_id, int32_t command_id) {
	if (auto status = Engine::UI(); status != RI_OK)
		return status;
	auto &menus = ActiveActionMenus();
	auto it = menus.find(request_id);
	if (it == menus.end())
		return RI_CANCELLED;
	auto active = std::move(it->second);
	menus.erase(it);
	if (!active->command_ids.contains(command_id)) {
		active->model->MenuClosed(active->model.get());
		return RI_INVALID_ARGUMENT;
	}
	const bool executed = ExecuteCommandInMenuModel(active->model.get(), command_id);
	active->model->MenuClosed(active->model.get());
	return executed ? RI_OK : RI_FAILED;
}

ri_status ExtensionActionMenuDismiss(uint64_t request_id) {
	if (auto status = Engine::UI(); status != RI_OK)
		return status;
	auto &menus = ActiveActionMenus();
	auto it = menus.find(request_id);
	if (it == menus.end())
		return RI_CANCELLED;
	auto active = std::move(it->second);
	menus.erase(it);
	active->model->MenuClosed(active->model.get());
	return RI_OK;
}

} // namespace riarc::sdk

namespace riarc {

bool OpenExtensionPopupForAPI(BrowserWindowInterface &browser,
							  const extensions::Extension &extension, std::string *error,
							  base::OnceCallback<void(extensions::ExtensionHost *)> callback) {
	auto &e = sdk::Engine::Get();
	sdk::SdkBrowserHost *sdk_host = nullptr;
	for (auto &[_, host] : e.windows) {
		if (host.get() == &browser) {
			sdk_host = host.get();
			break;
		}
	}
	if (!sdk_host) {
		for (auto &[_, lease] : e.profiles) {
			if (lease.default_browser_host.get() == &browser) {
				sdk_host = lease.default_browser_host.get();
				break;
			}
		}
	}
	if (!sdk_host) {
		if (error)
			*error = "Unable to find SDK browser host for popup.";
		return false;
	}
	Profile *profile = sdk_host->GetProfile();
	tabs::TabInterface *active_tab = sdk_host->GetActiveTabInterface();
	content::WebContents *wc = active_tab ? active_tab->GetContents() : nullptr;
	sdk::Tab *sdk_tab = wc ? e.FindTabByContents(wc) : nullptr;
	if (!profile || !wc || !sdk_tab) {
		if (error)
			*error = "No active tab for extension popup.";
		return false;
	}
	auto *action_manager = extensions::ExtensionActionManager::Get(profile);
	extensions::ExtensionAction *action =
		action_manager ? action_manager->GetExtensionAction(extension) : nullptr;
	const int chrome_tab_id = sessions::SessionTabHelper::IdForTab(wc).id();
	if (!action || !action->HasPopup(chrome_tab_id)) {
		if (error)
			*error = "Extension does not have a popup on the active tab.";
		return false;
	}
	const GURL popup_url = action->GetPopupUrl(chrome_tab_id);
	if (!popup_url.is_valid()) {
		if (error)
			*error = "Invalid extension popup URL.";
		return false;
	}
	sdk::OpenExtensionPopupInternal(sdk_host->profile_handle(), sdk_tab->id(), profile, sdk_host,
									extension, popup_url, std::move(callback),
									/*inspect_immediately=*/false);
	return true;
}

} // namespace riarc
