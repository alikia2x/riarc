#include "riarc/sdk/chromium/ri_browser_host.h"

#include "base/check.h"
#include "base/compiler_specific.h"
#include "base/containers/span.h"
#include "base/functional/callback.h"
#include "base/no_destructor.h"
#include "chrome/browser/profiles/profile.h"
#include "chrome/browser/tab_list/constants.h"
#include "chrome/browser/tab_list/tab_list_interface_observer.h"
#include "chrome/browser/ui/browser_init_state.h"
#include "chrome/browser/ui/browser_manager_service.h"
#include "chrome/browser/ui/browser_manager_service_factory.h"
#include "chrome/browser/ui/browser_window.h"
#include "chrome/browser/ui/browser_window/public/browser_window_features.h"
#include "chrome/browser/ui/browser_window/public/create_browser_window.h"
#include "chrome/browser/ui/find_bar/find_bar.h"
#include "chrome/browser/ui/tabs/tab_strip_model.h"
#include "chrome/browser/ui/tabs/tab_strip_model_delegate.h"
#include "chrome/browser/ui/unload_controller.h"
#include "components/input/native_web_keyboard_event.h"
#include "components/sessions/content/session_tab_helper.h"
#include "components/tab_groups/tab_group_visual_data.h"
#include "content/public/browser/eye_dropper.h"
#include "content/public/browser/keyboard_event_processing_result.h"
#include "content/public/browser/navigation_controller.h"
#include "content/public/browser/navigation_handle.h"
#include "content/public/browser/web_contents.h"
#include "riarc/sdk/chromium/ri_chrome_main_extra_parts.h"
#include "riarc/sdk/chromium/ri_sdk_internal.h"
#include "ui/base/mojom/window_show_state.mojom.h"
#include "ui/color/color_provider_manager.h"
#include "ui/gfx/geometry/rect.h"
#include "ui/gfx/geometry/size.h"
#include "ui/gfx/range/range.h"
#include "ui/native_theme/native_theme.h"
#include <algorithm>
#include <set>
#include <unordered_set>
#include <utility>

#if BUILDFLAG(ENABLE_EXTENSIONS_CORE)
#include "chrome/browser/extensions/browser_extension_window_controller.h"
#include "chrome/browser/extensions/extension_browser_window_helper.h"
#endif // BUILDFLAG(ENABLE_EXTENSIONS_CORE)

namespace riarc::sdk {
namespace {

std::unordered_set<const BrowserWindowInterface *> &LiveSdkBrowserHosts() {
	static base::NoDestructor<std::unordered_set<const BrowserWindowInterface *>> hosts;
	return *hosts;
}

class SdkEmptyTabStripModelDelegate final : public TabStripModelDelegate {
public:
	explicit SdkEmptyTabStripModelDelegate(BrowserWindowInterface *browser) : browser_(browser) {}
	~SdkEmptyTabStripModelDelegate() override = default;

	void AddTabAt(const GURL &, int, bool, std::optional<tab_groups::TabGroupId>, bool) override {}
	BrowserWindowInterface *CreateNewStripWithTabs(std::vector<NewStripContents>, const gfx::Rect &,
												   bool) override {
		return nullptr;
	}
	void WillAddWebContents(content::WebContents *) override {}
	int GetDragActions() const override { return 0; }
	bool CanDuplicateContentsAt(int) override { return false; }
	bool IsTabStripEditable() override { return true; }
	content::WebContents *DuplicateContentsAt(int) override { return nullptr; }
	void DuplicateSplit(split_tabs::SplitTabId) override {}
	void MoveToExistingWindow(const std::vector<int> &, int) override {}
	bool CanMoveTabsToWindow(const std::vector<int> &) override { return false; }
	void MoveTabsToNewWindow(const std::vector<int> &) override {}
	void MoveGroupToNewWindow(const tab_groups::TabGroupId &) override {}
	std::optional<SessionID> CreateHistoricalTab(content::WebContents *) override {
		return std::nullopt;
	}
	void CreateHistoricalGroup(const tab_groups::TabGroupId &) override {}
	void CreateHistoricalSplit(const split_tabs::SplitTabId &) override {}
	void GroupAdded(const tab_groups::TabGroupId &) override {}
	void WillCloseGroup(const tab_groups::TabGroupId &) override {}
	void WillCloseSplit(const split_tabs::SplitTabId &) override {}
	void GroupCloseStopped(const tab_groups::TabGroupId &) override {}
	void SplitClosed(const split_tabs::SplitTabId &) override {}
	void SplitCloseStopped(const split_tabs::SplitTabId &) override {}
	bool RunUnloadListenerBeforeClosing(content::WebContents *) override { return false; }
	bool ShouldRunUnloadListenerBeforeClosing(content::WebContents *) override { return false; }
	bool CanReload() const override { return true; }
	void AddToReadLater(std::vector<content::WebContents *>) override {}
	bool SupportsReadLater() override { return false; }
	bool IsForWebApp() override { return false; }
	void CopyURL(content::WebContents *) override {}
	void GoBack(content::WebContents *) override {}
	bool CanGoBack(content::WebContents *) override { return false; }
	bool IsNormalWindow() override { return true; }
	BrowserWindowInterface *GetBrowserWindowInterface() override { return browser_; }
	void NewSplitTab(std::vector<int>, split_tabs::SplitTabLayout,
					 split_tabs::SplitTabCreatedSource) override {}
	void OnGroupsDestruction(const std::vector<tab_groups::TabGroupId> &,
							 base::OnceCallback<void()> close_callback, bool) override {
		if (close_callback)
			std::move(close_callback).Run();
	}
	void OnRemovingAllTabsFromGroups(const std::vector<tab_groups::TabGroupId> &,
									 base::OnceCallback<void()> callback) override {
		if (callback)
			std::move(callback).Run();
	}
	void CloseTab(const tabs::TabInterface *, CloseTabSource source,
				  base::OnceCallback<void(CloseTabSource)> on_approved) override {
		if (on_approved)
			std::move(on_approved).Run(source);
	}
	bool IsTabClosable(const tabs::TabInterface *) const override { return true; }

private:
	raw_ptr<BrowserWindowInterface> browser_ = nullptr;
};

} // namespace

// -----------------------------------------------------------------------------
// SdkHeadlessBrowserWindow
// -----------------------------------------------------------------------------

class SdkHeadlessBrowserWindow final : public BrowserWindow {
public:
	explicit SdkHeadlessBrowserWindow(void *native_window) : native_window_(native_window) {}
	~SdkHeadlessBrowserWindow() override = default;

	void set_is_active(bool active) { active_ = active; }
	void set_autofill_bubble_handler(autofill::AutofillBubbleHandler *handler) {
		autofill_bubble_handler_ = handler;
	}

	// ui::BaseWindow:
	bool IsActive() const override {
		platform::NativeWindowMetrics metrics;
		if (native_window_.QueryMetrics(&metrics))
			return metrics.is_active || active_;
		return active_;
	}
	bool IsMaximized() const override {
		platform::NativeWindowMetrics metrics;
		return native_window_.QueryMetrics(&metrics) && metrics.is_maximized;
	}
	bool IsMinimized() const override {
		platform::NativeWindowMetrics metrics;
		return native_window_.QueryMetrics(&metrics) && metrics.is_minimized;
	}
	bool IsFullscreen() const override {
		platform::NativeWindowMetrics metrics;
		return native_window_.QueryMetrics(&metrics) && metrics.is_fullscreen;
	}
	gfx::NativeWindow GetNativeWindow() const override { return gfx::NativeWindow(); }
	gfx::Rect GetRestoredBounds() const override { return GetBounds(); }
	ui::mojom::WindowShowState GetRestoredState() const override {
		return ui::mojom::WindowShowState::kNormal;
	}
	gfx::Rect GetBounds() const override {
		platform::NativeWindowMetrics metrics;
		if (native_window_.QueryMetrics(&metrics))
			return gfx::Rect(metrics.x, metrics.y, metrics.width, metrics.height);
		return bounds_;
	}
	void Show() override { visible_ = true; }
	void Hide() override { visible_ = false; }
	bool IsVisible() const override {
		platform::NativeWindowMetrics metrics;
		if (native_window_.QueryMetrics(&metrics))
			return metrics.is_visible;
		return visible_;
	}
	void ShowInactive() override { visible_ = true; }
	void Close() override { visible_ = false; }
	void Activate() override { active_ = true; }
	void Deactivate() override { active_ = false; }
	void Maximize() override {}
	void Minimize() override {}
	void Restore() override {}
	void SetBounds(const gfx::Rect &bounds) override { bounds_ = bounds; }
	void FlashFrame(bool) override {}
	ui::ZOrderLevel GetZOrderLevel() const override { return ui::ZOrderLevel::kNormal; }
	void SetZOrderLevel(ui::ZOrderLevel) override {}

	// BrowserWindow:
	bool IsOnCurrentWorkspace() const override { return true; }
	bool IsVisibleOnScreen() const override { return IsVisible(); }
	void SetTopControlsShownRatio(content::WebContents *, float) override {}
	bool DoBrowserControlsShrinkRendererSize(const content::WebContents *) const override {
		return false;
	}
	ui::NativeTheme *GetNativeTheme() override { return ui::NativeTheme::GetInstanceForNativeUi(); }
	const ui::ThemeProvider *GetThemeProvider() const override { return nullptr; }
	const ui::ColorProvider *GetColorProvider() const override {
		return ui::ColorProviderManager::Get().GetColorProviderFor(
			ui::NativeTheme::GetInstanceForNativeUi()->GetColorProviderKey(nullptr));
	}
	int GetTopControlsHeight() const override { return 0; }
	void SetTopControlsGestureScrollInProgress(bool) override {}
	std::vector<StatusBubble *> GetStatusBubbles() override { return {}; }
	void UpdateTitleBar() override {}
	void UpdateLoadingAnimations(bool) override {}
	void OnActiveTabChanged(content::WebContents *, content::WebContents *, int, int) override {}
	void OnTabDetached(content::WebContents *, bool) override {}
	gfx::Size GetContentsSize() const override { return GetBounds().size(); }
	void SetContentsSize(const gfx::Size &size) override { bounds_.set_size(size); }
	autofill::AutofillBubbleHandler *GetAutofillBubbleHandler() override {
		return autofill_bubble_handler_;
	}
	LocationBar *GetLocationBar() const override { return nullptr; }
	ui::AcceleratorProvider *GetAcceleratorProvider() override { return nullptr; }
	void SetFocusToLocationBar(bool) override {}
	void UpdateReloadStopState(bool, bool) override {}
	void UpdateToolbar(content::WebContents *) override {}
	bool UpdateToolbarSecurityState() override { return false; }
	void UpdateCustomTabBarVisibility(bool, bool) override {}
	void ResetToolbarTabState(content::WebContents *) override {}
	void FocusToolbar() override {}
	void ToolbarSizeChanged(bool) override {}
	void TabDraggingStatusChanged(bool) override {}
	void LinkOpeningFromGesture(WindowOpenDisposition) override {}
	void FocusAppMenu() override {}
	bool IsTabStripEditable() const override { return true; }
	void DisableTabStripEditingForTesting() override {}
	bool IsToolbarVisible() const override { return false; }
	bool IsToolbarShowing() const override { return false; }
	bool IsLocationBarVisible() const override { return false; }
	void ShowUpdateChromeDialog() override {}
	void ShowIntentPickerBubble(std::vector<apps::IntentPickerAppInfo>, bool, bool,
								apps::IntentPickerBubbleType, const std::optional<url::Origin> &,
								IntentPickerResponse) override {}
	void ShowBookmarkBubble(const GURL &, bool) override {}
	ShowTranslateBubbleResult ShowTranslateBubble(content::WebContents *, translate::TranslateStep,
												  const std::string &, const std::string &,
												  translate::TranslateErrors, bool) override {
		return ShowTranslateBubbleResult::kBrowserWindowNotValid;
	}
	DownloadBubbleUIController *GetDownloadBubbleUIController() override { return nullptr; }
	void ConfirmBrowserCloseWithPendingDownloads(int, DownloadCloseType,
												 base::OnceCallback<void(bool)> callback) override {
		if (callback)
			std::move(callback).Run(true);
	}
	void ShowAppMenu() override {}
	void PreHandleDragUpdate(const content::DropData &, const gfx::PointF &) override {}
	void PreHandleDragExit() override {}
	void HandleDragEnded() override {}
	content::KeyboardEventProcessingResult
	PreHandleKeyboardEvent(const input::NativeWebKeyboardEvent &) override {
		return content::KeyboardEventProcessingResult::NOT_HANDLED;
	}
	bool HandleKeyboardEvent(const input::NativeWebKeyboardEvent &) override { return false; }
	std::unique_ptr<FindBar> CreateFindBar() override { return nullptr; }
	web_modal::WebContentsModalDialogHost *GetWebContentsModalDialogHost() override {
		return nullptr;
	}
	web_modal::WebContentsModalDialogHost *
	GetWebContentsModalDialogHostFor(content::WebContents *) override {
		return nullptr;
	}
	void ShowAvatarBubbleFromAvatarButton(bool) override {}
	PinnedToolbarActions *GetPinnedToolbarActions() override { return nullptr; }
	void ShowHatsDialog(const std::string &, const std::optional<std::string> &,
						const std::optional<uint64_t>, base::OnceClosure, base::OnceClosure,
						const SurveyBitsData &, const SurveyStringData &) override {}
	ExclusiveAccessContext *GetExclusiveAccessContext() override { return nullptr; }
	std::string GetWorkspace() const override { return {}; }
	bool IsVisibleOnAllWorkspaces() const override { return false; }
	void ShowEmojiPanel() override {}
	std::unique_ptr<content::EyeDropper> OpenEyeDropper(content::RenderFrameHost *,
														content::EyeDropperListener *) override {
		return nullptr;
	}
	void ShowCaretBrowsingDialog() override {}
	void CreateTabSearchBubble() override {}
	void CloseTabSearchBubble() override {}
	void ShowIncognitoClearBrowsingDataDialog() override {}
	void ShowIncognitoHistoryDisclaimerDialog() override {}
	bool IsUnframedModeEnabled() const override { return false; }
	bool GetCanResize() override { return true; }
	ui::mojom::WindowShowState GetWindowShowState() const override {
		if (IsFullscreen())
			return ui::mojom::WindowShowState::kFullscreen;
		if (IsMinimized())
			return ui::mojom::WindowShowState::kMinimized;
		if (IsMaximized())
			return ui::mojom::WindowShowState::kMaximized;
		return ui::mojom::WindowShowState::kNormal;
	}
	void ShowChromeLabs() override {}
	BrowserView *AsBrowserView() override { return nullptr; }

protected:
	void DeleteBrowserWindow() override { delete this; }

private:
	platform::WeakNativeWindow native_window_;
	raw_ptr<autofill::AutofillBubbleHandler> autofill_bubble_handler_ = nullptr;
	gfx::Rect bounds_{0, 0, 1280, 800};
	bool visible_ = false;
	bool active_ = false;
};

// -----------------------------------------------------------------------------
// SdkTabInterface
// -----------------------------------------------------------------------------

class SdkTabInterface::ScopedModalImpl final : public tabs::ScopedTabModalUI {
public:
	explicit ScopedModalImpl(base::WeakPtr<SdkTabInterface> tab) : tab_(std::move(tab)) {}
	~ScopedModalImpl() override {
		if (tab_)
			tab_->EndModalUI();
	}

private:
	base::WeakPtr<SdkTabInterface> tab_;
};

SdkTabInterface::SdkTabInterface(Tab *owner, content::WebContents *contents)
	: owner_(owner), contents_(contents), last_active_time_(base::Time::Now()) {
	CHECK(owner_);
	CHECK(contents_);
	tabs::TabLookupFromWebContents::CreateForWebContents(contents_, this);
}

SdkTabInterface::~SdkTabInterface() {
	if (browser_host_) {
		browser_host_->tab_list()->RemoveTab(this, TabRemovedReason::kDeleted);
	}
	weak_factory_.InvalidateWeakPtrs();
	if (contents_) {
		contents_->RemoveUserData(tabs::TabLookupFromWebContents::UserDataKey());
		contents_ = nullptr;
	}
}

void SdkTabInterface::SetBrowserHost(SdkBrowserHost *host) {
	browser_host_ = host;
	if (host && contents_) {
		if (auto *session_helper = sessions::SessionTabHelper::FromWebContents(contents_)) {
			session_helper->SetWindowID(host->GetSessionID());
		}
	}
}

void SdkTabInterface::SetActivated(bool activated) {
	if (is_activated_ == activated)
		return;
	if (!activated) {
		will_deactivate_callbacks_.Notify(this);
		is_activated_ = false;
	} else {
		is_activated_ = true;
		last_active_time_ = base::Time::Now();
		did_activate_callbacks_.Notify(this);
	}
}

void SdkTabInterface::SetVisible(bool visible) {
	if (is_visible_ == visible)
		return;
	if (!visible) {
		will_become_hidden_callbacks_.Notify(this);
		is_visible_ = false;
	} else {
		is_visible_ = true;
		did_become_visible_callbacks_.Notify(this);
	}
}

void SdkTabInterface::NotifyWillDetach(DetachReason reason) {
	will_detach_callbacks_.Notify(this, reason);
}

void SdkTabInterface::NotifyDidInsert() {
	did_insert_callbacks_.Notify(this);
}

void SdkTabInterface::DeleteSelf() {
	// Owned directly by riarc::sdk::Tab.
}

base::WeakPtr<tabs::TabInterface> SdkTabInterface::GetWeakPtr() {
	return weak_factory_.GetWeakPtr();
}

content::WebContents *SdkTabInterface::GetContents() const {
	return contents_;
}

void SdkTabInterface::LoadIfNeeded() {}

std::u16string SdkTabInterface::GetTitle() const {
	return contents_ ? contents_->GetTitle() : std::u16string();
}

GURL SdkTabInterface::GetURL() const {
	return contents_ ? contents_->GetVisibleURL() : GURL();
}

base::Time SdkTabInterface::GetLastActiveTime() const {
	return last_active_time_;
}

Profile *SdkTabInterface::GetProfile() const {
	return contents_ ? Profile::FromBrowserContext(contents_->GetBrowserContext()) : nullptr;
}

void SdkTabInterface::Close() {
	if (owner_ && contents_)
		owner_->CloseContents(contents_);
}

base::CallbackListSubscription
SdkTabInterface::RegisterWillDiscardContents(WillDiscardContentsCallback callback) {
	return will_discard_callbacks_.Add(std::move(callback));
}

bool SdkTabInterface::IsActivated() const {
	return is_activated_;
}

base::CallbackListSubscription SdkTabInterface::RegisterDidActivate(DidActivateCallback callback) {
	return did_activate_callbacks_.Add(std::move(callback));
}

base::CallbackListSubscription
SdkTabInterface::RegisterWillDeactivate(WillDeactivateCallback callback) {
	return will_deactivate_callbacks_.Add(std::move(callback));
}

bool SdkTabInterface::IsVisible() const {
	return is_visible_ || is_activated_;
}

bool SdkTabInterface::IsSelected() const {
	return is_activated_;
}

base::CallbackListSubscription
SdkTabInterface::RegisterDidBecomeVisible(DidBecomeVisibleCallback callback) {
	return did_become_visible_callbacks_.Add(std::move(callback));
}

base::CallbackListSubscription
SdkTabInterface::RegisterWillBecomeHidden(WillBecomeHiddenCallback callback) {
	return will_become_hidden_callbacks_.Add(std::move(callback));
}

base::CallbackListSubscription SdkTabInterface::RegisterWillDetach(WillDetach callback) {
	return will_detach_callbacks_.Add(std::move(callback));
}

base::CallbackListSubscription SdkTabInterface::RegisterDidInsert(DidInsertCallback callback) {
	return did_insert_callbacks_.Add(std::move(callback));
}

base::CallbackListSubscription
SdkTabInterface::RegisterPinnedStateChanged(PinnedStateChangedCallback callback) {
	return pinned_state_callbacks_.Add(std::move(callback));
}

base::CallbackListSubscription
SdkTabInterface::RegisterGroupChanged(GroupChangedCallback callback) {
	return group_callbacks_.Add(std::move(callback));
}

base::CallbackListSubscription
SdkTabInterface::RegisterBlockedStateChanged(BlockedStateChangedCallback callback) {
	return blocked_state_callbacks_.Add(std::move(callback));
}

bool SdkTabInterface::CanShowModalUI() const {
	return !showing_modal_ui_;
}

std::unique_ptr<tabs::ScopedTabModalUI> SdkTabInterface::ShowModalUI() {
	showing_modal_ui_ = true;
	modal_ui_callbacks_.Notify(this);
	return std::make_unique<ScopedModalImpl>(weak_factory_.GetWeakPtr());
}

void SdkTabInterface::EndModalUI() {
	if (!showing_modal_ui_)
		return;
	showing_modal_ui_ = false;
	modal_ui_callbacks_.Notify(this);
}

base::CallbackListSubscription
SdkTabInterface::RegisterModalUIChanged(TabInterfaceCallback callback) {
	return modal_ui_callbacks_.Add(std::move(callback));
}

bool SdkTabInterface::IsInNormalWindow() const {
	return true;
}

BrowserWindowInterface *SdkTabInterface::GetBrowserWindowInterface() {
	return browser_host_;
}

const BrowserWindowInterface *SdkTabInterface::GetBrowserWindowInterface() const {
	return browser_host_;
}

tabs::TabFeatures *SdkTabInterface::GetTabFeatures() {
	return nullptr;
}

const tabs::TabFeatures *SdkTabInterface::GetTabFeatures() const {
	return nullptr;
}

bool SdkTabInterface::IsPinned() const {
	return false;
}

bool SdkTabInterface::IsBlocked() const {
	return false;
}

bool SdkTabInterface::IsSplit() const {
	return false;
}

std::optional<tab_groups::TabGroupId> SdkTabInterface::GetGroup() const {
	return std::nullopt;
}

std::optional<split_tabs::SplitTabId> SdkTabInterface::GetSplit() const {
	return std::nullopt;
}

tabs::TabCollection *
SdkTabInterface::GetParentCollection(base::PassKey<tabs::TabCollection>) const {
	return nullptr;
}

const tabs::TabCollection *SdkTabInterface::GetParentCollection() const {
	return nullptr;
}

void SdkTabInterface::OnReparented(tabs::TabCollection *, base::PassKey<tabs::TabCollection>) {}

void SdkTabInterface::OnAncestorChanged(base::PassKey<tabs::TabCollection>) {}

ui::UnownedUserDataHost &SdkTabInterface::GetUnownedUserDataHost() {
	return unowned_user_data_host_;
}

const ui::UnownedUserDataHost &SdkTabInterface::GetUnownedUserDataHost() const {
	return unowned_user_data_host_;
}

// -----------------------------------------------------------------------------
// SdkTabList
// -----------------------------------------------------------------------------

SdkTabList::SdkTabList(SdkBrowserHost *host, ui::UnownedUserDataHost &unowned_data_host)
	: host_(host), scoped_data_holder_(unowned_data_host, *this) {}

SdkTabList::~SdkTabList() {
	is_closing_ = true;
	for (auto &observer : observers_)
		observer.OnTabListDestroyed(*this);
	for (auto &tab : tabs_) {
		if (tab && tab->browser_host() == host_) {
			tab->SetActivated(false);
			tab->SetBrowserHost(nullptr);
		}
	}
	tabs_.clear();
	active_index_ = tab_list::kNoTabIndex;
}

void SdkTabList::AddTab(SdkTabInterface *tab, bool make_active) {
	AddTabAt(tab, /*index=*/-1, make_active);
}

void SdkTabList::AddTabAt(SdkTabInterface *tab, int index, bool make_active) {
	if (!tab)
		return;
	if (tab->browser_host() && tab->browser_host() != host_) {
		tab->browser_host()->tab_list()->RemoveTab(tab,
												   TabRemovedReason::kInsertedIntoOtherTabStrip);
	}
	auto it = std::ranges::find(tabs_, tab);
	if (it == tabs_.end()) {
		const int insert_index = (index < 0 || index >= static_cast<int>(tabs_.size()))
									 ? static_cast<int>(tabs_.size())
									 : index;
		tabs_.insert(tabs_.begin() + insert_index, tab);
		if (active_index_ != tab_list::kNoTabIndex && active_index_ >= insert_index)
			++active_index_;
		tab->SetBrowserHost(host_);
		tab->NotifyDidInsert();
		for (auto &observer : observers_)
			observer.OnTabAdded(*this, tab, insert_index);
		if (make_active || active_index_ == tab_list::kNoTabIndex)
			SetActiveIndexInternal(insert_index);
	} else {
		const int current_index = static_cast<int>(std::distance(tabs_.begin(), it));
		int final_index = current_index;
		if (index >= 0) {
			const int clamped = std::clamp(index, 0, static_cast<int>(tabs_.size()) - 1);
			if (clamped != current_index) {
				MoveTab(tab->GetHandle(), clamped);
				final_index = clamped;
			}
		}
		if (make_active) {
			SetActiveIndexInternal(final_index);
		}
	}
}

void SdkTabList::RemoveTab(SdkTabInterface *tab, TabRemovedReason reason) {
	if (!tab)
		return;
	auto it = std::ranges::find(tabs_, tab);
	if (it == tabs_.end())
		return;
	const int removed_index = static_cast<int>(std::distance(tabs_.begin(), it));
	const bool was_active = (removed_index == active_index_);
	const auto detach_reason = reason == TabRemovedReason::kInsertedIntoOtherTabStrip
								   ? tabs::TabInterface::DetachReason::kInsertIntoOtherWindow
								   : tabs::TabInterface::DetachReason::kDelete;
	if (was_active)
		tab->SetActivated(false);
	tab->NotifyWillDetach(detach_reason);
	tabs_.erase(it);
	openers_.erase(tab->GetHandle());
	if (tab->browser_host() == host_)
		tab->SetBrowserHost(nullptr);

	for (auto &observer : observers_)
		observer.OnTabRemoved(*this, tab, reason);

	if (tabs_.empty()) {
		active_index_ = tab_list::kNoTabIndex;
		if (was_active)
			host_->NotifyActiveTabChanged();
	} else if (was_active) {
		const int next_index = std::min(removed_index, static_cast<int>(tabs_.size()) - 1);
		active_index_ = tab_list::kNoTabIndex;
		SetActiveIndexInternal(next_index);
	} else if (removed_index < active_index_) {
		--active_index_;
	}
}

void SdkTabList::SyncTabs(const std::vector<SdkTabInterface *> &ordered_tabs,
						  SdkTabInterface *active_tab) {
	std::set<SdkTabInterface *> target_set(ordered_tabs.begin(), ordered_tabs.end());
	SdkBrowserHost *fallback_host = Engine::Get().EnsureDefaultBrowserHost(host_->profile_handle());

	// Remove tabs no longer in this window.
	std::vector<SdkTabInterface *> to_remove;
	for (const auto &existing : tabs_) {
		if (!target_set.contains(existing.get()))
			to_remove.push_back(existing.get());
	}
	for (SdkTabInterface *removed : to_remove) {
		RemoveTab(removed, TabRemovedReason::kInsertedIntoOtherTabStrip);
		if (fallback_host && fallback_host != host_)
			fallback_host->tab_list()->AddTab(removed, /*make_active=*/false);
	}

	// Ensure all target tabs belong to this host and match exact client order.
	for (size_t desired_index = 0; desired_index < ordered_tabs.size(); ++desired_index) {
		SdkTabInterface *tab = ordered_tabs[desired_index];
		if (tab->browser_host() && tab->browser_host() != host_) {
			tab->browser_host()->tab_list()->RemoveTab(
				tab, TabRemovedReason::kInsertedIntoOtherTabStrip);
		}
		auto it = std::ranges::find(tabs_, tab);
		if (it == tabs_.end()) {
			tabs_.insert(tabs_.begin() + static_cast<ptrdiff_t>(desired_index), tab);
			if (active_index_ >= static_cast<int>(desired_index))
				++active_index_;
			tab->SetBrowserHost(host_);
			tab->NotifyDidInsert();
			for (auto &observer : observers_)
				observer.OnTabAdded(*this, tab, static_cast<int>(desired_index));
		} else {
			const int current_index = static_cast<int>(std::distance(tabs_.begin(), it));
			if (current_index != static_cast<int>(desired_index)) {
				tabs_.erase(it);
				tabs_.insert(tabs_.begin() + static_cast<ptrdiff_t>(desired_index), tab);
				if (active_index_ == current_index) {
					active_index_ = static_cast<int>(desired_index);
				} else if (current_index < active_index_ &&
						   static_cast<int>(desired_index) >= active_index_) {
					--active_index_;
				} else if (current_index > active_index_ &&
						   static_cast<int>(desired_index) <= active_index_) {
					++active_index_;
				}
				for (auto &observer : observers_) {
					observer.OnTabMoved(*this, tab, current_index, static_cast<int>(desired_index));
				}
			}
		}
	}

	int next_active = tab_list::kNoTabIndex;
	if (active_tab) {
		auto it = std::ranges::find(tabs_, active_tab);
		if (it != tabs_.end())
			next_active = static_cast<int>(std::distance(tabs_.begin(), it));
	} else if (!tabs_.empty()) {
		next_active = 0;
	}
	SetActiveIndexInternal(next_active);
}

void SdkTabList::DetachAllTabs(SdkBrowserHost *fallback_host) {
	std::vector<SdkTabInterface *> snapshot;
	snapshot.reserve(tabs_.size());
	for (const auto &tab : tabs_)
		snapshot.push_back(tab.get());
	for (SdkTabInterface *tab : snapshot) {
		RemoveTab(tab, fallback_host ? TabRemovedReason::kInsertedIntoOtherTabStrip
									 : TabRemovedReason::kDeleted);
		if (fallback_host && fallback_host != host_)
			fallback_host->tab_list()->AddTab(tab, /*make_active=*/false);
	}
}

bool SdkTabList::ContainsTab(const SdkTabInterface *tab) const {
	return std::ranges::find(tabs_, tab) != tabs_.end();
}

void SdkTabList::AddTabListInterfaceObserver(TabListInterfaceObserver *observer) {
	observers_.AddObserver(observer);
}

void SdkTabList::RemoveTabListInterfaceObserver(TabListInterfaceObserver *observer) {
	observers_.RemoveObserver(observer);
}

int SdkTabList::GetTabCount() const {
	return static_cast<int>(tabs_.size());
}

int SdkTabList::GetActiveIndex() const {
	return active_index_;
}

tabs::TabInterface *SdkTabList::GetActiveTab() {
	if (active_index_ < 0 || active_index_ >= static_cast<int>(tabs_.size()))
		return nullptr;
	return tabs_[static_cast<size_t>(active_index_)].get();
}

void SdkTabList::ActivateTab(tabs::TabHandle tab) {
	const int index = GetIndexOfTab(tab);
	if (index != tab_list::kNoTabIndex)
		SetActiveIndexInternal(index);
}

tabs::TabInterface *SdkTabList::OpenTab(const GURL &url, int index, bool foreground) {
	auto &engine = Engine::Get();
	auto it = engine.profiles.find(host_->profile_handle());
	if (it == engine.profiles.end() || !it->second.profile)
		return nullptr;
	Tab *opener_tab = nullptr;
	if (auto *active = static_cast<SdkTabInterface *>(GetActiveTab()); active && active->owner()) {
		opener_tab = active->owner();
	}
	const ri_handle new_id = engine.Next();
	content::WebContents::CreateParams create_params(it->second.profile);
	create_params.initially_hidden = true;
	auto new_contents = content::WebContents::Create(create_params);
	auto child = std::make_unique<Tab>(new_id, host_->profile_handle(), std::move(new_contents));
	auto *child_tab = child.get();
	engine.tabs.emplace(new_id, std::move(child));
	AddTabAt(child_tab->tab_interface(), index, foreground);
	const WindowOpenDisposition disposition = foreground ? WindowOpenDisposition::kNewForegroundTab
														 : WindowOpenDisposition::kNewBackgroundTab;
	if (opener_tab && opener_tab != child_tab) {
		opener_tab->EmitPopupCreated(new_id, url, disposition);
	} else {
		PendingEvent event{
			RI_POPUP_CREATED, host_->profile_handle(), 0, new_id, 0, foreground ? 0 : 1, {},
			url.spec()};
		event.boolean_flag = foreground ? 0 : 1;
		engine.Emit(std::move(event));
	}
	if (url.is_valid()) {
		child_tab->contents()->GetController().LoadURL(url, content::Referrer(),
													   ui::PAGE_TRANSITION_LINK, {});
	}
	return child_tab->tab_interface();
}

void SdkTabList::SetOpenerForTab(tabs::TabHandle target, tabs::TabHandle opener) {
	openers_[target] = opener;
}

tabs::TabInterface *SdkTabList::GetOpenerForTab(tabs::TabHandle target) {
	auto it = openers_.find(target);
	if (it == openers_.end())
		return nullptr;
	return FindByHandle(it->second);
}

tabs::TabInterface *SdkTabList::InsertWebContentsAt(int index,
													std::unique_ptr<content::WebContents> contents,
													bool, std::optional<tab_groups::TabGroupId>) {
	if (!contents)
		return nullptr;
	auto &engine = Engine::Get();
	const ri_handle new_id = engine.Next();
	const GURL url = contents->GetVisibleURL();
	auto child = std::make_unique<Tab>(new_id, host_->profile_handle(), std::move(contents));
	auto *child_tab = child.get();
	engine.tabs.emplace(new_id, std::move(child));
	AddTabAt(child_tab->tab_interface(), index, /*make_active=*/false);
	PendingEvent event{RI_POPUP_CREATED, host_->profile_handle(), 0, new_id, 0, 1, {}, url.spec()};
	event.boolean_flag = 1;
	engine.Emit(std::move(event));
	return child_tab->tab_interface();
}

content::WebContents *SdkTabList::DiscardTab(tabs::TabHandle) {
	return nullptr;
}

tabs::TabInterface *SdkTabList::DuplicateTab(tabs::TabHandle tab) {
	SdkTabInterface *source = FindByHandle(tab);
	if (!source)
		return nullptr;
	return OpenTab(source->GetURL(), GetIndexOfTab(tab) + 1, /*foreground=*/true);
}

tabs::TabInterface *SdkTabList::GetTab(int index) {
	if (index < 0 || index >= static_cast<int>(tabs_.size()))
		return nullptr;
	return tabs_[static_cast<size_t>(index)].get();
}

int SdkTabList::GetIndexOfTab(tabs::TabHandle tab) {
	for (size_t i = 0; i < tabs_.size(); ++i) {
		if (tabs_[i]->GetHandle() == tab)
			return static_cast<int>(i);
	}
	return tab_list::kNoTabIndex;
}

void SdkTabList::HighlightTabs(tabs::TabHandle tab_to_activate, const std::set<tabs::TabHandle> &) {
	ActivateTab(tab_to_activate);
}

void SdkTabList::MoveTab(tabs::TabHandle tab, int index) {
	const int from_index = GetIndexOfTab(tab);
	if (from_index == tab_list::kNoTabIndex || tabs_.empty())
		return;
	const int clamped = std::clamp(index, 0, static_cast<int>(tabs_.size()) - 1);
	if (from_index == clamped)
		return;
	SdkTabInterface *moved = tabs_[static_cast<size_t>(from_index)].get();
	tabs_.erase(tabs_.begin() + from_index);
	tabs_.insert(tabs_.begin() + clamped, moved);
	if (active_index_ == from_index) {
		active_index_ = clamped;
	} else if (from_index < active_index_ && clamped >= active_index_) {
		--active_index_;
	} else if (from_index > active_index_ && clamped <= active_index_) {
		++active_index_;
	}
	for (auto &observer : observers_)
		observer.OnTabMoved(*this, moved, from_index, clamped);
}

void SdkTabList::CloseTab(tabs::TabHandle tab) {
	if (SdkTabInterface *target = FindByHandle(tab))
		target->Close();
}

std::unique_ptr<content::WebContents> SdkTabList::DetachWebContents(tabs::TabHandle) {
	return nullptr;
}

std::vector<tabs::TabInterface *> SdkTabList::GetAllTabs() {
	std::vector<tabs::TabInterface *> result;
	result.reserve(tabs_.size());
	for (const auto &tab : tabs_)
		result.push_back(tab.get());
	return result;
}

void SdkTabList::PinTab(tabs::TabHandle) {}
void SdkTabList::UnpinTab(tabs::TabHandle) {}
bool SdkTabList::ContainsTabGroup(tab_groups::TabGroupId) {
	return false;
}
std::vector<tab_groups::TabGroupId> SdkTabList::ListTabGroups() {
	return {};
}
std::set<split_tabs::SplitTabId> SdkTabList::ListSplits() {
	return {};
}
std::optional<tab_groups::TabGroupVisualData>
SdkTabList::GetTabGroupVisualData(tab_groups::TabGroupId) {
	return std::nullopt;
}
std::optional<split_tabs::SplitTabVisualData>
SdkTabList::GetSplitTabVisualData(split_tabs::SplitTabId) {
	return std::nullopt;
}
gfx::Range SdkTabList::GetTabGroupTabIndices(tab_groups::TabGroupId) {
	return gfx::Range(0, 0);
}
std::optional<tab_groups::TabGroupId>
SdkTabList::CreateTabGroup(const std::vector<tabs::TabHandle> &) {
	return std::nullopt;
}
std::optional<split_tabs::SplitTabId>
SdkTabList::CreateSplit(const std::vector<tabs::TabHandle> &,
						const split_tabs::SplitTabVisualData &) {
	return std::nullopt;
}
void SdkTabList::SetTabGroupVisualData(tab_groups::TabGroupId,
									   const tab_groups::TabGroupVisualData &) {}
std::optional<tab_groups::TabGroupId>
SdkTabList::AddTabsToGroup(std::optional<tab_groups::TabGroupId>,
						   const std::set<tabs::TabHandle> &) {
	return std::nullopt;
}
void SdkTabList::Ungroup(const std::set<tabs::TabHandle> &) {}
void SdkTabList::Unsplit(split_tabs::SplitTabId) {}
void SdkTabList::MoveGroupTo(tab_groups::TabGroupId, int) {}
void SdkTabList::MoveTabToWindow(tabs::TabHandle, SessionID, int) {}
bool SdkTabList::MoveTabGroupToWindow(tab_groups::TabGroupId, SessionID, int) {
	return false;
}
bool SdkTabList::IsThisTabListEditable() {
	return true;
}
bool SdkTabList::IsClosingAllTabs() {
	return is_closing_;
}

SdkTabInterface *SdkTabList::FindByHandle(tabs::TabHandle handle) const {
	for (const auto &tab : tabs_) {
		if (tab->GetHandle() == handle)
			return tab.get();
	}
	return nullptr;
}

void SdkTabList::SetActiveIndexInternal(int new_index) {
	if (new_index < 0 || new_index >= static_cast<int>(tabs_.size()))
		new_index = tab_list::kNoTabIndex;
	if (active_index_ == new_index)
		return;
	SdkTabInterface *previous =
		(active_index_ >= 0 && active_index_ < static_cast<int>(tabs_.size()))
			? tabs_[static_cast<size_t>(active_index_)].get()
			: nullptr;
	SdkTabInterface *next = (new_index >= 0 && new_index < static_cast<int>(tabs_.size()))
								? tabs_[static_cast<size_t>(new_index)].get()
								: nullptr;
	if (previous)
		previous->SetActivated(false);
	active_index_ = new_index;
	if (next) {
		next->SetActivated(true);
		for (auto &observer : observers_)
			observer.OnActiveTabChanged(*this, next);
	}
	host_->NotifyActiveTabChanged();
}

// -----------------------------------------------------------------------------
// SdkBrowserHost
// -----------------------------------------------------------------------------

SdkBrowserHost::SdkBrowserHost(ri_handle window_handle, ri_handle profile_handle, Profile *profile,
							   void *native_window, bool is_default_host)
	: window_handle_(window_handle), profile_handle_(profile_handle), profile_(profile),
	  is_default_host_(is_default_host), session_id_(SessionID::NewUnique()),
	  window_(std::make_unique<SdkHeadlessBrowserWindow>(native_window)),
	  features_(std::make_unique<BrowserWindowFeatures>()),
	  tab_strip_delegate_(std::make_unique<SdkEmptyTabStripModelDelegate>(this)),
	  empty_tab_strip_model_(
		  std::make_unique<TabStripModel>(tab_strip_delegate_.get(), profile_, nullptr)),
	  unload_controller_(std::make_unique<UnloadController>(this)),
	  tab_list_(std::make_unique<SdkTabList>(this, unowned_user_data_host_)) {
	CHECK(profile_);
	autofill_bubble_handler_ = CreateSdkAutofillBubbleHandler(unowned_user_data_host_);
	window_->set_autofill_bubble_handler(
		GetSdkAutofillBubbleHandlerPtr(autofill_bubble_handler_.get()));
	{
		BrowserWindowCreateParams create_params(BrowserWindowInterface::TYPE_NORMAL, *profile_,
												/*from_user_gesture=*/false);
		create_params.omit_from_session_restore = true;
		create_params.should_trigger_session_restore = false;
		init_state_ =
			std::make_unique<BrowserInitState>(std::move(create_params), unowned_user_data_host_);
	}
	LiveSdkBrowserHosts().insert(this);
#if BUILDFLAG(ENABLE_EXTENSIONS_CORE)
	extension_window_controller_ =
		std::make_unique<extensions::BrowserExtensionWindowController>(this);
	extension_window_helper_ =
		std::make_unique<extensions::ExtensionBrowserWindowHelper>(this, profile_);
	keybinding_registry_ = CreateSdkExtensionKeybindingRegistry(profile_, tab_list_.get());
#endif // BUILDFLAG(ENABLE_EXTENSIONS_CORE)
	if (auto *manager = BrowserManagerServiceFactory::GetForProfile(profile_)) {
		manager->AddExternalBrowser(this);
	}
}

SdkBrowserHost::~SdkBrowserHost() {
	ShutdownHost();
}

void SdkBrowserHost::ShutdownHost() {
	if (is_delete_scheduled_)
		return;
	is_delete_scheduled_ = true;
	CloseExtensionPopupsForHost(this);
	popup_active_holds_ = 0;
	client_active_ = false;
	if (is_active_) {
		is_active_ = false;
		window_->set_is_active(false);
		did_become_inactive_callbacks_.Notify(this);
	}
	browser_did_close_callbacks_.Notify(this);
	if (profile_) {
		if (auto *manager = BrowserManagerServiceFactory::GetForProfile(profile_)) {
			manager->RemoveExternalBrowser(this);
		}
	}
	LiveSdkBrowserHosts().erase(this);
#if BUILDFLAG(ENABLE_EXTENSIONS_CORE)
	keybinding_registry_.reset();
	extension_window_helper_.reset();
	extension_window_controller_.reset();
#endif // BUILDFLAG(ENABLE_EXTENSIONS_CORE)
	tab_list_.reset();
	unload_controller_.reset();
	empty_tab_strip_model_.reset();
	tab_strip_delegate_.reset();
	window_->set_autofill_bubble_handler(nullptr);
	autofill_bubble_handler_.reset();
	features_.reset();
	init_state_.reset();
	window_.reset();
	weak_factory_.InvalidateWeakPtrs();
}

bool SdkBrowserHost::IsInstance(const BrowserWindowInterface *browser) {
	return browser != nullptr && LiveSdkBrowserHosts().contains(browser);
}

void SdkBrowserHost::SetActive(bool active) {
	if (is_delete_scheduled_)
		return;
	client_active_ = active;
	UpdateEffectiveActiveState();
}

void SdkBrowserHost::IncrementPopupActiveHold() {
	if (is_delete_scheduled_)
		return;
	++popup_active_holds_;
	UpdateEffectiveActiveState();
}

void SdkBrowserHost::DecrementPopupActiveHold() {
	if (popup_active_holds_ > 0)
		--popup_active_holds_;
	if (!is_delete_scheduled_)
		UpdateEffectiveActiveState();
}

void SdkBrowserHost::UpdateEffectiveActiveState() {
	const bool effective = client_active_ || popup_active_holds_ > 0;
	if (is_active_ == effective || is_delete_scheduled_)
		return;
	is_active_ = effective;
	window_->set_is_active(effective);
	if (effective) {
		did_become_active_callbacks_.Notify(this);
	} else {
		did_become_inactive_callbacks_.Notify(this);
	}
#if BUILDFLAG(ENABLE_EXTENSIONS_CORE)
	if (extension_window_controller_)
		extension_window_controller_->NotifyWindowFocusChanged(effective);
#endif // BUILDFLAG(ENABLE_EXTENSIONS_CORE)
}

void SdkBrowserHost::NotifyActiveTabChanged() {
	active_tab_did_change_callbacks_.Notify(this);
}

ui::UnownedUserDataHost &SdkBrowserHost::GetUnownedUserDataHost() {
	return unowned_user_data_host_;
}

const ui::UnownedUserDataHost &SdkBrowserHost::GetUnownedUserDataHost() const {
	return unowned_user_data_host_;
}

ui::BaseWindow *SdkBrowserHost::GetWindow() {
	return window_.get();
}

const ui::BaseWindow *SdkBrowserHost::GetWindow() const {
	return window_.get();
}

Profile *SdkBrowserHost::GetProfile() {
	return profile_;
}

const Profile *SdkBrowserHost::GetProfile() const {
	return profile_;
}

const SessionID &SdkBrowserHost::GetSessionID() const {
	return session_id_;
}

bool SdkBrowserHost::IsDeleteScheduled() const {
	return is_delete_scheduled_;
}

base::CallbackListSubscription
SdkBrowserHost::RegisterBrowserDidClose(BrowserDidCloseCallback callback) {
	return browser_did_close_callbacks_.Add(std::move(callback));
}

BrowserWindowInterface::Type SdkBrowserHost::GetType() const {
	return BrowserWindowInterface::TYPE_NORMAL;
}

base::WeakPtr<BrowserWindowInterface> SdkBrowserHost::GetWeakPtr() {
	return weak_factory_.GetWeakPtr();
}

content::WebContents *
SdkBrowserHost::OpenURL(const content::OpenURLParams &params,
						base::OnceCallback<void(content::NavigationHandle &)> callback) {
	if (params.disposition == WindowOpenDisposition::kCurrentTab) {
		if (auto *active = static_cast<SdkTabInterface *>(tab_list_->GetActiveTab());
			active && active->owner()) {
			return active->owner()->OpenURLFromTab(active->GetContents(), params,
												   std::move(callback));
		}
	}
	const bool foreground = params.disposition != WindowOpenDisposition::kNewBackgroundTab;
	if (auto *tab = tab_list_->OpenTab(params.url, tab_list_->GetTabCount(), foreground)) {
		return tab->GetContents();
	}
	return nullptr;
}

void SdkBrowserHost::OpenGURL(const GURL &gurl, WindowOpenDisposition disposition) {
	OpenURL(content::OpenURLParams(gurl, content::Referrer(), disposition, ui::PAGE_TRANSITION_LINK,
								   false),
			{});
}

TabStripModel *SdkBrowserHost::GetTabStripModel() {
	return empty_tab_strip_model_.get();
}

const TabStripModel *SdkBrowserHost::GetTabStripModel() const {
	return empty_tab_strip_model_.get();
}

bool SdkBrowserHost::IsTabStripVisible() {
	return false;
}

base::CallbackListSubscription
SdkBrowserHost::RegisterBrowserCloseCancelled(BrowserCloseCancelledCallback callback) {
	return browser_close_cancelled_callbacks_.Add(std::move(callback));
}

base::CallbackListSubscription
SdkBrowserHost::RegisterActiveTabDidChange(ActiveTabChangeCallback callback) {
	return active_tab_did_change_callbacks_.Add(std::move(callback));
}

tabs::TabInterface *SdkBrowserHost::GetActiveTabInterface() {
	return tab_list_ ? tab_list_->GetActiveTab() : nullptr;
}

BrowserWindowFeatures &SdkBrowserHost::GetFeatures() {
	return *features_;
}

const BrowserWindowFeatures &SdkBrowserHost::GetFeatures() const {
	return *features_;
}

web_modal::WebContentsModalDialogHost *SdkBrowserHost::GetWebContentsModalDialogHostForWindow() {
	return nullptr;
}

web_modal::WebContentsModalDialogHost *
SdkBrowserHost::GetWebContentsModalDialogHostForTab(tabs::TabInterface *) {
	return nullptr;
}

bool SdkBrowserHost::IsActive() const {
	return is_active_;
}

base::CallbackListSubscription
SdkBrowserHost::RegisterDidBecomeActive(DidBecomeActiveCallback callback) {
	return did_become_active_callbacks_.Add(std::move(callback));
}

base::CallbackListSubscription
SdkBrowserHost::RegisterDidBecomeInactive(DidBecomeInactiveCallback callback) {
	return did_become_inactive_callbacks_.Add(std::move(callback));
}

std::vector<tabs::TabInterface *> SdkBrowserHost::GetAllTabInterfaces() {
	return tab_list_ ? tab_list_->GetAllTabs() : std::vector<tabs::TabInterface *>();
}

bool SdkBrowserHost::IsTabModalPopup() const {
	return is_tab_modal_popup_;
}

void SdkBrowserHost::SetIsTabModalPopup(bool is_tab_modal_popup,
										base::PassKey<internal::ScopedBrowserShower>) {
	is_tab_modal_popup_ = is_tab_modal_popup;
}

bool SdkBrowserHost::CreatedBySessionRestore() const {
	return false;
}

DesktopBrowserWindowCapabilities *SdkBrowserHost::capabilities() {
	return nullptr;
}

const DesktopBrowserWindowCapabilities *SdkBrowserHost::capabilities() const {
	return nullptr;
}

// -----------------------------------------------------------------------------
// Window host C API handlers
// -----------------------------------------------------------------------------

ri_status WindowRegister(ri_handle profile, void *native_window, ri_handle *out_window) {
	if (auto status = Engine::UI(); status != RI_OK)
		return status;
	if (!out_window)
		return RI_INVALID_ARGUMENT;
	auto &e = Engine::Get();
	auto it = e.profiles.find(profile);
	if (it == e.profiles.end())
		return RI_INVALID_HANDLE;
	if (!it->second.profile)
		return RI_NOT_READY;
	const ri_handle window_id = e.Next();
	auto host = std::make_unique<SdkBrowserHost>(window_id, profile, it->second.profile,
												 native_window, /*is_default_host=*/false);
	e.windows.emplace(window_id, std::move(host));
	*out_window = window_id;
	return RI_OK;
}

ri_status WindowUnregister(ri_handle window) {
	if (auto status = Engine::UI(); status != RI_OK)
		return status;
	auto &e = Engine::Get();
	auto it = e.windows.find(window);
	if (it == e.windows.end())
		return RI_INVALID_HANDLE;
	SdkBrowserHost *fallback = e.EnsureDefaultBrowserHost(it->second->profile_handle());
	it->second->tab_list()->DetachAllTabs(fallback);
	e.windows.erase(it);
	return RI_OK;
}

ri_status WindowSetActive(ri_handle window, int active) {
	if (auto status = Engine::UI(); status != RI_OK)
		return status;
	auto &e = Engine::Get();
	auto it = e.windows.find(window);
	if (it == e.windows.end())
		return RI_INVALID_HANDLE;
	it->second->SetActive(active != 0);
	return RI_OK;
}

ri_status WindowSyncTabs(ri_handle window, const ri_handle *tabs, size_t tab_count,
						 ri_handle active_tab) {
	if (auto status = Engine::UI(); status != RI_OK)
		return status;
	if (tab_count > 0 && !tabs)
		return RI_INVALID_ARGUMENT;
	auto &e = Engine::Get();
	auto win_it = e.windows.find(window);
	if (win_it == e.windows.end())
		return RI_INVALID_HANDLE;
	SdkBrowserHost *host = win_it->second.get();
	const ri_handle expected_profile = host->profile_handle();

	std::vector<SdkTabInterface *> ordered;
	ordered.reserve(tab_count);
	std::set<ri_handle> seen;
	SdkTabInterface *active_interface = nullptr;

	const base::span<const ri_handle> tab_handles =
		tab_count > 0 ? UNSAFE_BUFFERS(base::span(tabs, tab_count)) : base::span<const ri_handle>();

	for (const ri_handle tab_id : tab_handles) {
		if (!seen.insert(tab_id).second)
			return RI_INVALID_ARGUMENT;
		Tab *tab = e.FindTab(tab_id);
		if (!tab)
			return RI_INVALID_HANDLE;
		if (tab->profile() != expected_profile)
			return RI_INVALID_ARGUMENT;
		SdkTabInterface *iface = tab->tab_interface();
		ordered.push_back(iface);
		if (tab_id == active_tab)
			active_interface = iface;
	}
	if (active_tab != 0 && !active_interface)
		return RI_INVALID_ARGUMENT;

	host->tab_list()->SyncTabs(ordered, active_interface);
	return RI_OK;
}

} // namespace riarc::sdk
