#ifndef RIARC_SDK_CHROMIUM_RI_BROWSER_HOST_H_
#define RIARC_SDK_CHROMIUM_RI_BROWSER_HOST_H_

#include "base/callback_list.h"
#include "base/memory/raw_ptr.h"
#include "base/memory/weak_ptr.h"
#include "base/observer_list.h"
#include "base/time/time.h"
#include "chrome/browser/tab_list/tab_list_interface.h"
#include "chrome/browser/tab_list/tab_removed_reason.h"
#include "chrome/browser/ui/browser_window/public/browser_window_interface.h"
#include "components/sessions/core/session_id.h"
#include "components/tabs/public/tab_interface.h"
#include "extensions/buildflags/buildflags.h"
#include "riarc/sdk/chromium/ri_platform.h"
#include "riarc/sdk/include/riarc.h"
#include "ui/base/unowned_user_data/scoped_unowned_user_data.h"
#include "ui/base/unowned_user_data/unowned_user_data_host.h"
#include <map>
#include <memory>
#include <optional>
#include <set>
#include <vector>

class BrowserInitState;
class BrowserWindowFeatures;
class Profile;
class TabListInterfaceObserver;
class TabStripModel;
class TabStripModelDelegate;
class UnloadController;

namespace content {
class WebContents;
} // namespace content

#if BUILDFLAG(ENABLE_EXTENSIONS_CORE)
namespace extensions {
class BrowserExtensionWindowController;
class ExtensionBrowserWindowHelper;
} // namespace extensions
#endif // BUILDFLAG(ENABLE_EXTENSIONS_CORE)

namespace riarc::sdk {

class SdkAutofillBubbleHandler;
struct SdkAutofillBubbleHandlerDeleter {
	void operator()(SdkAutofillBubbleHandler *ptr) const;
};
class SdkBrowserHost;
class SdkExtensionKeybindingRegistry;
struct SdkExtensionKeybindingRegistryDeleter {
	void operator()(SdkExtensionKeybindingRegistry *ptr) const;
};
class SdkHeadlessBrowserWindow;
class SdkTabList;
class Tab;

class SdkTabInterface final : public tabs::TabInterface {
public:
	SdkTabInterface(Tab *owner, content::WebContents *contents);
	SdkTabInterface(const SdkTabInterface &) = delete;
	SdkTabInterface &operator=(const SdkTabInterface &) = delete;
	~SdkTabInterface() override;

	Tab *owner() const { return owner_; }
	SdkBrowserHost *browser_host() const { return browser_host_; }

	void SetBrowserHost(SdkBrowserHost *host);
	void SetActivated(bool activated);
	void SetVisible(bool visible);
	void NotifyWillDetach(DetachReason reason);
	void NotifyDidInsert();

	// tabs::TabInterface:
	void DeleteSelf() override;
	base::WeakPtr<TabInterface> GetWeakPtr() override;
	content::WebContents *GetContents() const override;
	void LoadIfNeeded() override;
	std::u16string GetTitle() const override;
	GURL GetURL() const override;
	base::Time GetLastActiveTime() const override;
	Profile *GetProfile() const override;
	void Close() override;
	base::CallbackListSubscription
	RegisterWillDiscardContents(WillDiscardContentsCallback callback) override;
	bool IsActivated() const override;
	base::CallbackListSubscription RegisterDidActivate(DidActivateCallback callback) override;
	base::CallbackListSubscription RegisterWillDeactivate(WillDeactivateCallback callback) override;
	bool IsVisible() const override;
	bool IsSelected() const override;
	base::CallbackListSubscription
	RegisterDidBecomeVisible(DidBecomeVisibleCallback callback) override;
	base::CallbackListSubscription
	RegisterWillBecomeHidden(WillBecomeHiddenCallback callback) override;
	base::CallbackListSubscription RegisterWillDetach(WillDetach callback) override;
	base::CallbackListSubscription RegisterDidInsert(DidInsertCallback callback) override;
	base::CallbackListSubscription
	RegisterPinnedStateChanged(PinnedStateChangedCallback callback) override;
	base::CallbackListSubscription RegisterGroupChanged(GroupChangedCallback callback) override;
	base::CallbackListSubscription
	RegisterBlockedStateChanged(BlockedStateChangedCallback callback) override;
	bool CanShowModalUI() const override;
	std::unique_ptr<tabs::ScopedTabModalUI> ShowModalUI() override;
	base::CallbackListSubscription RegisterModalUIChanged(TabInterfaceCallback callback) override;
	bool IsInNormalWindow() const override;
	BrowserWindowInterface *GetBrowserWindowInterface() override;
	const BrowserWindowInterface *GetBrowserWindowInterface() const override;
	tabs::TabFeatures *GetTabFeatures() override;
	const tabs::TabFeatures *GetTabFeatures() const override;
	bool IsPinned() const override;
	bool IsBlocked() const override;
	bool IsSplit() const override;
	std::optional<tab_groups::TabGroupId> GetGroup() const override;
	std::optional<split_tabs::SplitTabId> GetSplit() const override;
	tabs::TabCollection *GetParentCollection(base::PassKey<tabs::TabCollection>) const override;
	const tabs::TabCollection *GetParentCollection() const override;
	void OnReparented(tabs::TabCollection *parent, base::PassKey<tabs::TabCollection>) override;
	void OnAncestorChanged(base::PassKey<tabs::TabCollection>) override;
	ui::UnownedUserDataHost &GetUnownedUserDataHost() override;
	const ui::UnownedUserDataHost &GetUnownedUserDataHost() const override;

private:
	class ScopedModalImpl;
	void EndModalUI();

	raw_ptr<Tab> owner_ = nullptr;
	raw_ptr<content::WebContents> contents_ = nullptr;
	raw_ptr<SdkBrowserHost> browser_host_ = nullptr;
	bool is_activated_ = false;
	bool is_visible_ = false;
	bool showing_modal_ui_ = false;
	base::Time last_active_time_;
	ui::UnownedUserDataHost unowned_user_data_host_;
	base::RepeatingCallbackList<void(TabInterface *, content::WebContents *,
									 content::WebContents *)>
		will_discard_callbacks_;
	base::RepeatingCallbackList<void(TabInterface *)> did_activate_callbacks_;
	base::RepeatingCallbackList<void(TabInterface *)> will_deactivate_callbacks_;
	base::RepeatingCallbackList<void(TabInterface *)> did_become_visible_callbacks_;
	base::RepeatingCallbackList<void(TabInterface *)> will_become_hidden_callbacks_;
	base::RepeatingCallbackList<void(TabInterface *, DetachReason)> will_detach_callbacks_;
	base::RepeatingCallbackList<void(TabInterface *)> did_insert_callbacks_;
	base::RepeatingCallbackList<void(TabInterface *, bool)> pinned_state_callbacks_;
	base::RepeatingCallbackList<void(TabInterface *, std::optional<tab_groups::TabGroupId>)>
		group_callbacks_;
	base::RepeatingCallbackList<void(TabInterface *, bool)> blocked_state_callbacks_;
	base::RepeatingCallbackList<void(TabInterface *)> modal_ui_callbacks_;
	base::WeakPtrFactory<SdkTabInterface> weak_factory_{this};
};

class SdkTabList final : public TabListInterface {
public:
	SdkTabList(SdkBrowserHost *host, ui::UnownedUserDataHost &unowned_data_host);
	SdkTabList(const SdkTabList &) = delete;
	SdkTabList &operator=(const SdkTabList &) = delete;
	~SdkTabList() override;

	void AddTab(SdkTabInterface *tab, bool make_active);
	void AddTabAt(SdkTabInterface *tab, int index, bool make_active);
	void RemoveTab(SdkTabInterface *tab, TabRemovedReason reason);
	void SyncTabs(const std::vector<SdkTabInterface *> &ordered_tabs, SdkTabInterface *active_tab);
	void DetachAllTabs(SdkBrowserHost *fallback_host);
	bool ContainsTab(const SdkTabInterface *tab) const;

	// TabListInterface:
	void AddTabListInterfaceObserver(TabListInterfaceObserver *observer) override;
	void RemoveTabListInterfaceObserver(TabListInterfaceObserver *observer) override;
	int GetTabCount() const override;
	int GetActiveIndex() const override;
	tabs::TabInterface *GetActiveTab() override;
	void ActivateTab(tabs::TabHandle tab) override;
	tabs::TabInterface *OpenTab(const GURL &url, int index, bool foreground) override;
	void SetOpenerForTab(tabs::TabHandle target, tabs::TabHandle opener) override;
	tabs::TabInterface *GetOpenerForTab(tabs::TabHandle target) override;
	tabs::TabInterface *InsertWebContentsAt(int index,
											std::unique_ptr<content::WebContents> web_contents,
											bool should_pin,
											std::optional<tab_groups::TabGroupId> group) override;
	content::WebContents *DiscardTab(tabs::TabHandle tab) override;
	tabs::TabInterface *DuplicateTab(tabs::TabHandle tab) override;
	tabs::TabInterface *GetTab(int index) override;
	int GetIndexOfTab(tabs::TabHandle tab) override;
	void HighlightTabs(tabs::TabHandle tab_to_activate,
					   const std::set<tabs::TabHandle> &tabs) override;
	void MoveTab(tabs::TabHandle tab, int index) override;
	void CloseTab(tabs::TabHandle tab) override;
	std::unique_ptr<content::WebContents> DetachWebContents(tabs::TabHandle tab) override;
	std::vector<tabs::TabInterface *> GetAllTabs() override;
	void PinTab(tabs::TabHandle tab) override;
	void UnpinTab(tabs::TabHandle tab) override;
	bool ContainsTabGroup(tab_groups::TabGroupId group_id) override;
	std::vector<tab_groups::TabGroupId> ListTabGroups() override;
	std::set<split_tabs::SplitTabId> ListSplits() override;
	std::optional<tab_groups::TabGroupVisualData>
	GetTabGroupVisualData(tab_groups::TabGroupId group_id) override;
	std::optional<split_tabs::SplitTabVisualData>
	GetSplitTabVisualData(split_tabs::SplitTabId split_id) override;
	gfx::Range GetTabGroupTabIndices(tab_groups::TabGroupId group_id) override;
	std::optional<tab_groups::TabGroupId>
	CreateTabGroup(const std::vector<tabs::TabHandle> &tabs) override;
	std::optional<split_tabs::SplitTabId>
	CreateSplit(const std::vector<tabs::TabHandle> &tabs,
				const split_tabs::SplitTabVisualData &visual_data) override;
	void SetTabGroupVisualData(tab_groups::TabGroupId group_id,
							   const tab_groups::TabGroupVisualData &visual_data) override;
	std::optional<tab_groups::TabGroupId>
	AddTabsToGroup(std::optional<tab_groups::TabGroupId> group_id,
				   const std::set<tabs::TabHandle> &tabs) override;
	void Ungroup(const std::set<tabs::TabHandle> &tabs) override;
	void Unsplit(split_tabs::SplitTabId split_id) override;
	void MoveGroupTo(tab_groups::TabGroupId group_id, int index) override;
	void MoveTabToWindow(tabs::TabHandle tab, SessionID destination_window_id,
						 int destination_index) override;
	bool MoveTabGroupToWindow(tab_groups::TabGroupId group_id, SessionID destination_window_id,
							  int destination_index) override;
	bool IsThisTabListEditable() override;
	bool IsClosingAllTabs() override;

private:
	SdkTabInterface *FindByHandle(tabs::TabHandle handle) const;
	void SetActiveIndexInternal(int new_index);

	raw_ptr<SdkBrowserHost> host_ = nullptr;
	std::vector<raw_ptr<SdkTabInterface>> tabs_;
	int active_index_ = -1;
	bool is_closing_ = false;
	std::map<tabs::TabHandle, tabs::TabHandle> openers_;
	base::ObserverList<TabListInterfaceObserver> observers_;
	ui::ScopedUnownedUserData<TabListInterface> scoped_data_holder_;
};

class SdkBrowserHost final : public BrowserWindowInterface {
public:
	SdkBrowserHost(ri_handle window_handle, ri_handle profile_handle, Profile *profile,
				   void *native_window, bool is_default_host);
	SdkBrowserHost(const SdkBrowserHost &) = delete;
	SdkBrowserHost &operator=(const SdkBrowserHost &) = delete;
	~SdkBrowserHost() override;

	static bool IsInstance(const BrowserWindowInterface *browser);

	ri_handle window_handle() const { return window_handle_; }
	ri_handle profile_handle() const { return profile_handle_; }
	bool is_default_host() const { return is_default_host_; }
	SdkTabList *tab_list() { return tab_list_.get(); }
	SdkExtensionKeybindingRegistry *keybinding_registry() { return keybinding_registry_.get(); }

	void SetActive(bool active);
	void IncrementPopupActiveHold();
	void DecrementPopupActiveHold();
	void NotifyActiveTabChanged();

	// BrowserWindowInterface:
	ui::UnownedUserDataHost &GetUnownedUserDataHost() override;
	const ui::UnownedUserDataHost &GetUnownedUserDataHost() const override;
	ui::BaseWindow *GetWindow() override;
	const ui::BaseWindow *GetWindow() const override;
	Profile *GetProfile() override;
	const Profile *GetProfile() const override;
	const SessionID &GetSessionID() const override;
	bool IsDeleteScheduled() const override;
	base::CallbackListSubscription
	RegisterBrowserDidClose(BrowserDidCloseCallback callback) override;
	Type GetType() const override;
	base::WeakPtr<BrowserWindowInterface> GetWeakPtr() override;
	content::WebContents *OpenURL(
		const content::OpenURLParams &params,
		base::OnceCallback<void(content::NavigationHandle &)> navigation_handle_callback) override;
	void OpenGURL(const GURL &gurl, WindowOpenDisposition disposition) override;
	TabStripModel *GetTabStripModel() override;
	const TabStripModel *GetTabStripModel() const override;
	bool IsTabStripVisible() override;
	base::CallbackListSubscription
	RegisterBrowserCloseCancelled(BrowserCloseCancelledCallback callback) override;
	base::CallbackListSubscription
	RegisterActiveTabDidChange(ActiveTabChangeCallback callback) override;
	tabs::TabInterface *GetActiveTabInterface() override;
	BrowserWindowFeatures &GetFeatures() override;
	const BrowserWindowFeatures &GetFeatures() const override;
	web_modal::WebContentsModalDialogHost *GetWebContentsModalDialogHostForWindow() override;
	web_modal::WebContentsModalDialogHost *
	GetWebContentsModalDialogHostForTab(tabs::TabInterface *tab_interface) override;
	bool IsActive() const override;
	base::CallbackListSubscription
	RegisterDidBecomeActive(DidBecomeActiveCallback callback) override;
	base::CallbackListSubscription
	RegisterDidBecomeInactive(DidBecomeInactiveCallback callback) override;
	std::vector<tabs::TabInterface *> GetAllTabInterfaces() override;
	bool IsTabModalPopup() const override;
	void SetIsTabModalPopup(bool is_tab_modal_popup,
							base::PassKey<internal::ScopedBrowserShower>) override;
	bool CreatedBySessionRestore() const override;
	DesktopBrowserWindowCapabilities *capabilities() override;
	const DesktopBrowserWindowCapabilities *capabilities() const override;

private:
	void UpdateEffectiveActiveState();
	void ShutdownHost();

	ri_handle window_handle_ = 0;
	ri_handle profile_handle_ = 0;
	raw_ptr<Profile> profile_ = nullptr;
	bool is_default_host_ = false;
	bool client_active_ = false;
	int popup_active_holds_ = 0;
	bool is_active_ = false;
	bool is_delete_scheduled_ = false;
	bool is_tab_modal_popup_ = false;
	SessionID session_id_;
	ui::UnownedUserDataHost unowned_user_data_host_;
	std::unique_ptr<SdkHeadlessBrowserWindow> window_;
	std::unique_ptr<SdkAutofillBubbleHandler, SdkAutofillBubbleHandlerDeleter>
		autofill_bubble_handler_;
	std::unique_ptr<BrowserInitState> init_state_;
	std::unique_ptr<BrowserWindowFeatures> features_;
	std::unique_ptr<TabStripModelDelegate> tab_strip_delegate_;
	std::unique_ptr<TabStripModel> empty_tab_strip_model_;
	std::unique_ptr<UnloadController> unload_controller_;
	std::unique_ptr<SdkTabList> tab_list_;
#if BUILDFLAG(ENABLE_EXTENSIONS_CORE)
	std::unique_ptr<extensions::BrowserExtensionWindowController> extension_window_controller_;
	std::unique_ptr<extensions::ExtensionBrowserWindowHelper> extension_window_helper_;
	std::unique_ptr<SdkExtensionKeybindingRegistry, SdkExtensionKeybindingRegistryDeleter>
		keybinding_registry_;
#endif // BUILDFLAG(ENABLE_EXTENSIONS_CORE)
	base::RepeatingCallbackList<void(BrowserWindowInterface *)> browser_did_close_callbacks_;
	base::RepeatingCallbackList<void(BrowserWindowInterface *, ClosingStatus)>
		browser_close_cancelled_callbacks_;
	base::RepeatingCallbackList<void(BrowserWindowInterface *)> active_tab_did_change_callbacks_;
	base::RepeatingCallbackList<void(BrowserWindowInterface *)> did_become_active_callbacks_;
	base::RepeatingCallbackList<void(BrowserWindowInterface *)> did_become_inactive_callbacks_;
	base::WeakPtrFactory<SdkBrowserHost> weak_factory_{this};
};

// Window host C API handlers
ri_status WindowRegister(ri_handle profile, void *native_window, ri_handle *out_window);
ri_status WindowUnregister(ri_handle window);
ri_status WindowSetActive(ri_handle window, int active);
ri_status WindowSyncTabs(ri_handle window, const ri_handle *tabs, size_t tab_count,
						 ri_handle active_tab);

} // namespace riarc::sdk

#endif // RIARC_SDK_CHROMIUM_RI_BROWSER_HOST_H_
