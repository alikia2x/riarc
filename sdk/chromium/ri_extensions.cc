#include "riarc/sdk/chromium/ri_extensions.h"

#include "base/files/file_path.h"
#include "base/functional/bind.h"
#include "base/memory/raw_ptr.h"
#include "base/no_destructor.h"
#include "base/scoped_observation.h"
#include "base/strings/string_util.h"
#include "base/strings/utf_string_conversions.h"
#include "base/time/time.h"
#include "base/timer/timer.h"
#include "chrome/browser/extensions/commands/command_service.h"
#include "chrome/browser/extensions/extension_action_dispatcher.h"
#include "chrome/browser/extensions/extension_action_runner.h"
#include "chrome/browser/extensions/extension_install_prompt.h"
#include "chrome/browser/extensions/extension_keybinding_registry.h"
#include "chrome/browser/extensions/extension_management.h"
#include "chrome/browser/extensions/extension_ui_util.h"
#include "chrome/browser/extensions/extension_uninstall_dialog.h"
#include "chrome/browser/profiles/profile.h"
#include "chrome/browser/tab_list/tab_list_interface.h"
#include "chrome/browser/ui/toolbar/toolbar_actions_model.h"
#include "chrome/common/pref_names.h"
#include "components/prefs/pref_service.h"
#include "components/sessions/content/session_tab_helper.h"
#include "content/public/browser/web_contents.h"
#include "extensions/browser/crx_installer.h"
#include "extensions/browser/disable_reason.h"
#include "extensions/browser/extension_action.h"
#include "extensions/browser/extension_action_icon_factory.h"
#include "extensions/browser/extension_action_manager.h"
#include "extensions/browser/extension_icon_image.h"
#include "extensions/browser/extension_registrar.h"
#include "extensions/browser/extension_registry.h"
#include "extensions/browser/extension_registry_observer.h"
#include "extensions/browser/extension_system.h"
#include "extensions/browser/install/crx_install_error.h"
#include "extensions/browser/install_prompt_data.h"
#include "extensions/browser/management_policy.h"
#include "extensions/browser/permissions/site_permissions_helper.h"
#include "extensions/browser/permissions_manager.h"
#include "extensions/browser/ui_util.h"
#include "extensions/browser/uninstall_reason.h"
#include "extensions/browser/unpacked_installer.h"
#include "extensions/buildflags/buildflags.h"
#include "extensions/common/api/extension_action/action_info.h"
#include "extensions/common/command.h"
#include "extensions/common/constants.h"
#include "extensions/common/extension.h"
#include "extensions/common/manifest.h"
#include "extensions/common/manifest_handlers/description_info.h"
#include "extensions/common/manifest_handlers/icons_handler.h"
#include "extensions/common/manifest_handlers/manifest_url_handlers.h"
#include "extensions/common/manifest_handlers/options_page_info.h"
#include "riarc/sdk/chromium/ri_browser_host.h"
#include "riarc/sdk/chromium/ri_sdk_internal.h"
#include "ui/base/accelerators/accelerator.h"
#include "ui/base/accelerators/command.h"
#include "ui/events/event_constants.h"
#include "ui/events/keycodes/keyboard_codes.h"
#include "ui/gfx/codec/png_codec.h"
#include "ui/gfx/image/image.h"
#include "ui/gfx/image/image_skia.h"
#include "ui/gfx/image/image_skia_rep.h"
#include "url/gurl.h"
#include <algorithm>
#include <map>
#include <memory>
#include <set>
#include <string>
#include <utility>
#include <vector>

namespace riarc::sdk {
namespace {

constexpr base::TimeDelta kExtensionChangeDebounce = base::Milliseconds(16);

std::vector<uint8_t> EncodeImageToCrispPNG(const gfx::Image &image) {
	if (image.IsEmpty())
		return {};
	const gfx::ImageSkia *skia = image.ToImageSkia();
	if (!skia || skia->isNull())
		return {};
	gfx::ImageSkiaRep rep = skia->GetRepresentation(2.0f);
	if (rep.is_null())
		rep = skia->GetRepresentation(1.0f);
	if (rep.is_null())
		return {};
	auto png = gfx::PNGCodec::EncodeBGRASkBitmap(rep.GetBitmap(), false);
	return png ? std::move(*png) : std::vector<uint8_t>();
}

uint32_t ExtractCommandModifiers(const ui::Accelerator &accel) {
	uint32_t mods = 0;
	if (accel.IsShiftDown())
		mods |= RI_KEY_MOD_SHIFT;
	if (accel.IsCtrlDown())
		mods |= RI_KEY_MOD_CONTROL;
	if (accel.IsAltDown())
		mods |= RI_KEY_MOD_ALT;
	if (accel.IsCmdDown())
		mods |= RI_KEY_MOD_COMMAND;
	return mods;
}

ui::Accelerator BuildAccelerator(int32_t key_code, uint32_t modifiers) {
	int flags = ui::EF_NONE;
	if (modifiers & RI_KEY_MOD_SHIFT)
		flags |= ui::EF_SHIFT_DOWN;
	if (modifiers & RI_KEY_MOD_CONTROL)
		flags |= ui::EF_CONTROL_DOWN;
	if (modifiers & RI_KEY_MOD_ALT)
		flags |= ui::EF_ALT_DOWN;
	if (modifiers & RI_KEY_MOD_COMMAND)
		flags |= ui::EF_COMMAND_DOWN;
	return ui::Accelerator(static_cast<ui::KeyboardCode>(key_code), flags);
}

bool ShouldExposeExtension(const extensions::Extension &extension) {
	if (extension.is_theme())
		return false;
	if (extensions::Manifest::IsComponentLocation(extension.location()))
		return false;
	return extensions::ui_util::ShouldDisplayInExtensionSettings(extension);
}

ri_extension_site_access ComputeSiteAccess(Profile *profile, const extensions::Extension &extension,
										   content::WebContents *web_contents) {
	if (!profile || !web_contents)
		return RI_EXTENSION_SITE_ACCESS_NONE;
	auto *permissions_manager = extensions::PermissionsManager::Get(profile);
	if (!permissions_manager)
		return RI_EXTENSION_SITE_ACCESS_NONE;
	const GURL &url = web_contents->GetLastCommittedURL();
	if (!url.is_valid())
		return RI_EXTENSION_SITE_ACCESS_NONE;
	extensions::SitePermissionsHelper helper(profile);
	const auto interaction = helper.GetSiteInteraction(extension, web_contents);
	if (interaction == extensions::SitePermissionsHelper::SiteInteraction::kNone)
		return RI_EXTENSION_SITE_ACCESS_NONE;
	if (!permissions_manager->CanAffectExtension(extension)) {
		return interaction == extensions::SitePermissionsHelper::SiteInteraction::kGranted
				   ? RI_EXTENSION_SITE_ACCESS_ON_ALL_SITES
				   : RI_EXTENSION_SITE_ACCESS_ON_CLICK;
	}
	switch (permissions_manager->GetUserSiteAccess(extension, url)) {
	case extensions::PermissionsManager::UserSiteAccess::kOnClick:
		return RI_EXTENSION_SITE_ACCESS_ON_CLICK;
	case extensions::PermissionsManager::UserSiteAccess::kOnSite:
		return RI_EXTENSION_SITE_ACCESS_ON_SITE;
	case extensions::PermissionsManager::UserSiteAccess::kOnAllSites:
		return RI_EXTENSION_SITE_ACCESS_ON_ALL_SITES;
	}
	return RI_EXTENSION_SITE_ACCESS_NONE;
}

class SelfOwningUninstallDelegate final : public extensions::ExtensionUninstallDialog::Delegate {
public:
	static void Start(Profile *profile, const extensions::Extension *extension) {
		auto *self = new SelfOwningUninstallDelegate();
		self->dialog_ =
			extensions::ExtensionUninstallDialog::Create(profile, gfx::NativeWindow(), self);
		self->dialog_->ConfirmUninstall(extension, extensions::UNINSTALL_REASON_USER_INITIATED,
										extensions::UNINSTALL_SOURCE_TOOLBAR_CONTEXT_MENU);
	}

	void OnExtensionUninstallDialogClosed(bool, const std::u16string &) override { delete this; }

private:
	SelfOwningUninstallDelegate() = default;
	~SelfOwningUninstallDelegate() override = default;

	std::unique_ptr<extensions::ExtensionUninstallDialog> dialog_;
};

} // namespace

// -----------------------------------------------------------------------------
// ProfileExtensionObserver
// -----------------------------------------------------------------------------

class ProfileExtensionObserver final : public extensions::ExtensionRegistryObserver,
									   public ToolbarActionsModel::Observer,
									   public extensions::ExtensionActionDispatcher::Observer,
									   public extensions::PermissionsManager::Observer,
									   public extensions::CommandService::Observer {
public:
	ProfileExtensionObserver(ri_handle profile_handle, Profile *profile)
		: profile_handle_(profile_handle), profile_(profile) {
		if (!profile_)
			return;
		if (auto *registry = extensions::ExtensionRegistry::Get(profile_))
			registry_observation_.Observe(registry);
		if (auto *toolbar_model = ToolbarActionsModel::Get(profile_))
			toolbar_observation_.Observe(toolbar_model);
		if (auto *dispatcher = extensions::ExtensionActionDispatcher::Get(profile_))
			action_dispatcher_observation_.Observe(dispatcher);
		if (auto *permissions = extensions::PermissionsManager::Get(profile_))
			permissions_observation_.Observe(permissions);
		if (auto *commands = extensions::CommandService::Get(profile_))
			command_service_observation_.Observe(commands);
		RebuildIconEntries();
	}

	~ProfileExtensionObserver() override {
		debounce_timer_.Stop();
		icon_entries_.clear();
		command_service_observation_.Reset();
		permissions_observation_.Reset();
		action_dispatcher_observation_.Reset();
		toolbar_observation_.Reset();
		registry_observation_.Reset();
	}

	std::vector<uint8_t> GetIconPNG(const extensions::Extension &extension,
									extensions::ExtensionAction *action, int tab_id) {
		auto &entry = EnsureIconEntry(extension, action);
		if (entry.action_factory) {
			gfx::Image img = entry.action_factory->GetIcon(tab_id);
			auto png = EncodeImageToCrispPNG(img);
			if (!png.empty())
				return png;
		}
		if (entry.icon_image) {
			gfx::Image img(entry.icon_image->image_skia());
			auto png = EncodeImageToCrispPNG(img);
			if (!png.empty())
				return png;
		}
		return EncodeImageToCrispPNG(extensions::ExtensionAction::FallbackIcon());
	}

	void ScheduleChangeNotification(ri_handle tab_handle = 0, std::string extension_id = {}) {
		if (!has_pending_change_) {
			has_pending_change_ = true;
			pending_tab_ = tab_handle;
			pending_extension_id_ = std::move(extension_id);
		} else {
			if (pending_tab_ != tab_handle)
				pending_tab_ = 0;
			if (pending_extension_id_ != extension_id)
				pending_extension_id_.clear();
		}
		if (!debounce_timer_.IsRunning()) {
			debounce_timer_.Start(FROM_HERE, kExtensionChangeDebounce,
								  base::BindOnce(&ProfileExtensionObserver::FlushChangeNotification,
												 base::Unretained(this)));
		}
	}

	// ExtensionRegistryObserver:
	void OnExtensionLoaded(content::BrowserContext *,
						   const extensions::Extension *extension) override {
		if (extension)
			icon_entries_.erase(extension->id());
		ScheduleChangeNotification(0, extension ? extension->id() : std::string());
	}

	void OnExtensionUnloaded(content::BrowserContext *, const extensions::Extension *extension,
							 extensions::UnloadedExtensionReason) override {
		if (extension)
			icon_entries_.erase(extension->id());
		ScheduleChangeNotification(0, extension ? extension->id() : std::string());
	}

	void OnExtensionInstalled(content::BrowserContext *, const extensions::Extension *extension,
							  bool) override {
		if (extension)
			icon_entries_.erase(extension->id());
		ScheduleChangeNotification(0, extension ? extension->id() : std::string());
	}

	void OnExtensionUninstalled(content::BrowserContext *, const extensions::Extension *extension,
								extensions::UninstallReason) override {
		if (extension)
			icon_entries_.erase(extension->id());
		ScheduleChangeNotification(0, extension ? extension->id() : std::string());
	}

	// ToolbarActionsModel::Observer:
	void OnToolbarActionAdded(const ToolbarActionsModel::ActionId &id) override {
		ScheduleChangeNotification(0, id);
	}
	void OnToolbarActionRemoved(const ToolbarActionsModel::ActionId &id) override {
		icon_entries_.erase(id);
		ScheduleChangeNotification(0, id);
	}
	void OnToolbarActionUpdated(const ToolbarActionsModel::ActionId &id) override {
		ScheduleChangeNotification(0, id);
	}
	void OnToolbarModelInitialized() override { ScheduleChangeNotification(); }
	void OnToolbarPinnedActionsChanged() override { ScheduleChangeNotification(); }
	void OnToolbarActionsModelShutdown() override { toolbar_observation_.Reset(); }

	// ExtensionActionDispatcher::Observer:
	void OnExtensionActionUpdated(extensions::ExtensionAction *extension_action,
								  content::WebContents *web_contents,
								  content::BrowserContext *) override {
		ri_handle tab_handle = 0;
		if (web_contents) {
			if (Tab *tab = Engine::Get().FindTabByContents(web_contents))
				tab_handle = tab->id();
		}
		ScheduleChangeNotification(tab_handle,
								   extension_action ? extension_action->extension_id() : "");
	}

	void OnShuttingDown() override { action_dispatcher_observation_.Reset(); }

	// PermissionsManager::Observer:
	void OnUserPermissionsSettingsChanged(
		const extensions::PermissionsManager::UserPermissionsSettings &) override {
		ScheduleChangeNotification();
	}
	void OnExtensionPermissionsUpdated(const extensions::Extension &extension,
									   const extensions::PermissionSet &,
									   extensions::PermissionsManager::UpdateReason) override {
		ScheduleChangeNotification(0, extension.id());
	}
	void OnActiveTabPermissionGranted(const extensions::Extension &extension) override {
		ScheduleChangeNotification(0, extension.id());
	}
	void OnPermissionsManagerShutdown() override { permissions_observation_.Reset(); }

	// CommandService::Observer:
	void OnExtensionCommandAdded(const extensions::ExtensionId &extension_id,
								 const std::string &) override {
		ScheduleChangeNotification(0, extension_id);
	}
	void OnExtensionCommandRemoved(const extensions::ExtensionId &extension_id,
								   const std::string &) override {
		ScheduleChangeNotification(0, extension_id);
	}
	void OnCommandServiceDestroying() override { command_service_observation_.Reset(); }

private:
	struct IconEntry : public extensions::ExtensionActionIconFactory::Observer,
					   public extensions::IconImage::Observer {
		IconEntry(ProfileExtensionObserver *owner, std::string extension_id)
			: owner_(owner), extension_id_(std::move(extension_id)) {}
		~IconEntry() override = default;

		void OnIconUpdated() override { owner_->ScheduleChangeNotification(0, extension_id_); }
		void OnExtensionIconImageChanged(extensions::IconImage *) override {
			owner_->ScheduleChangeNotification(0, extension_id_);
		}

		raw_ptr<ProfileExtensionObserver> owner_ = nullptr;
		std::string extension_id_;
		raw_ptr<const extensions::ExtensionAction, DanglingUntriaged> action_ptr = nullptr;
		std::unique_ptr<extensions::ExtensionActionIconFactory> action_factory;
		std::unique_ptr<extensions::IconImage> icon_image;
	};

	IconEntry &EnsureIconEntry(const extensions::Extension &extension,
							   extensions::ExtensionAction *action) {
		auto it = icon_entries_.find(extension.id());
		if (it != icon_entries_.end() && it->second->action_ptr == action) {
			return *it->second;
		}
		auto entry = std::make_unique<IconEntry>(this, extension.id());
		entry->action_ptr = action;
		if (action) {
			entry->action_factory = std::make_unique<extensions::ExtensionActionIconFactory>(
				&extension, action, entry.get());
		} else {
			entry->icon_image = std::make_unique<extensions::IconImage>(
				profile_, &extension, extensions::IconsInfo::GetIcons(&extension),
				extensions::ExtensionAction::ActionIconSize(),
				extensions::ExtensionAction::FallbackIcon().AsImageSkia(), entry.get());
		}
		auto *raw = entry.get();
		icon_entries_[extension.id()] = std::move(entry);
		return *raw;
	}

	void RebuildIconEntries() { icon_entries_.clear(); }

	void FlushChangeNotification() {
		if (!has_pending_change_)
			return;
		has_pending_change_ = false;
		const ri_handle tab_id = pending_tab_;
		std::string ext_id = std::move(pending_extension_id_);
		pending_tab_ = 0;
		pending_extension_id_.clear();
		Engine::Get().Emit(
			{RI_EXTENSIONS_CHANGED, profile_handle_, tab_id, 0, 0, RI_OK, std::move(ext_id), {}});
	}

	ri_handle profile_handle_ = 0;
	raw_ptr<Profile> profile_ = nullptr;
	bool has_pending_change_ = false;
	ri_handle pending_tab_ = 0;
	std::string pending_extension_id_;
	base::OneShotTimer debounce_timer_;
	std::map<std::string, std::unique_ptr<IconEntry>> icon_entries_;
	base::ScopedObservation<extensions::ExtensionRegistry, extensions::ExtensionRegistryObserver>
		registry_observation_{this};
	base::ScopedObservation<ToolbarActionsModel, ToolbarActionsModel::Observer>
		toolbar_observation_{this};
	base::ScopedObservation<extensions::ExtensionActionDispatcher,
							extensions::ExtensionActionDispatcher::Observer>
		action_dispatcher_observation_{this};
	base::ScopedObservation<extensions::PermissionsManager,
							extensions::PermissionsManager::Observer>
		permissions_observation_{this};
	base::ScopedObservation<extensions::CommandService, extensions::CommandService::Observer>
		command_service_observation_{this};
};

void ProfileExtensionObserverDeleter::operator()(ProfileExtensionObserver *ptr) const {
	delete ptr;
}

std::unique_ptr<ProfileExtensionObserver, ProfileExtensionObserverDeleter>
CreateProfileExtensionObserver(ri_handle profile_handle, Profile *profile) {
	return std::unique_ptr<ProfileExtensionObserver, ProfileExtensionObserverDeleter>(
		new ProfileExtensionObserver(profile_handle, profile));
}

// -----------------------------------------------------------------------------
// SdkExtensionKeybindingRegistry
// -----------------------------------------------------------------------------

class SdkExtensionKeybindingRegistry final : public extensions::ExtensionKeybindingRegistry {
public:
	SdkExtensionKeybindingRegistry(Profile *profile, TabListInterface *tab_list)
		: extensions::ExtensionKeybindingRegistry(profile, tab_list, ALL_EXTENSIONS),
		  profile_(profile), tab_list_(tab_list) {
		Init();
	}

	~SdkExtensionKeybindingRegistry() override = default;

	bool DispatchAccelerator(int32_t key_code, uint32_t modifiers) {
		const ui::Accelerator accelerator = BuildAccelerator(key_code, modifiers);
		if (accelerator.key_code() == ui::VKEY_UNKNOWN)
			return false;
		if (NotifyEventTargets(accelerator))
			return true;

		// Also check action commands (_execute_action / _execute_browser_action /
		// _execute_page_action).
		auto *registry = extensions::ExtensionRegistry::Get(profile_);
		auto *command_service = extensions::CommandService::Get(profile_);
		if (!registry || !command_service)
			return false;
		for (const auto &ext : registry->enabled_extensions()) {
			extensions::Command action_cmd;
			bool active = false;
			if (command_service->GetExtensionActionCommand(
					ext->id(), extensions::ActionInfo::Type::kAction,
					extensions::CommandService::ACTIVE, &action_cmd, &active) &&
				active && action_cmd.accelerator() == accelerator) {
				return TriggerActionCommand(ext->id());
			}
			if (command_service->GetExtensionActionCommand(
					ext->id(), extensions::ActionInfo::Type::kBrowser,
					extensions::CommandService::ACTIVE, &action_cmd, &active) &&
				active && action_cmd.accelerator() == accelerator) {
				return TriggerActionCommand(ext->id());
			}
			if (command_service->GetExtensionActionCommand(
					ext->id(), extensions::ActionInfo::Type::kPage,
					extensions::CommandService::ACTIVE, &action_cmd, &active) &&
				active && action_cmd.accelerator() == accelerator) {
				return TriggerActionCommand(ext->id());
			}
		}
		return false;
	}

	bool DispatchNamedOrActionCommand(const std::string &extension_id,
									  const std::string &command_name) {
		auto *registry = extensions::ExtensionRegistry::Get(profile_);
		if (!registry || !registry->enabled_extensions().GetByID(extension_id))
			return false;
		if (extensions::Command::IsActionRelatedCommand(command_name)) {
			return TriggerActionCommand(extension_id);
		}
		CommandExecuted(extension_id, command_name);
		return true;
	}

protected:
	bool PopulateCommands(const extensions::Extension *extension,
						  ui::CommandMap *commands) override {
		auto *command_service = extensions::CommandService::Get(browser_context());
		if (!command_service)
			return false;
		return command_service->GetNamedCommands(extension->id(),
												 extensions::CommandService::ACTIVE,
												 extensions::CommandService::REGULAR, commands);
	}

	bool RegisterAccelerator(const ui::Accelerator &, const extensions::ExtensionId &,
							 const std::string &) override {
		return true;
	}

private:
	bool TriggerActionCommand(const std::string &extension_id) {
		if (!tab_list_)
			return false;
		tabs::TabInterface *active = tab_list_->GetActiveTab();
		if (!active || !active->GetContents())
			return false;
		Tab *tab = Engine::Get().FindTabByContents(active->GetContents());
		if (!tab)
			return false;
		ri_handle popup = 0;
		return TabInvokeExtensionAction(tab->id(), extension_id.c_str(), &popup) == RI_OK;
	}

	raw_ptr<Profile> profile_ = nullptr;
	raw_ptr<TabListInterface> tab_list_ = nullptr;
};

void SdkExtensionKeybindingRegistryDeleter::operator()(SdkExtensionKeybindingRegistry *ptr) const {
	delete ptr;
}

std::unique_ptr<SdkExtensionKeybindingRegistry, SdkExtensionKeybindingRegistryDeleter>
CreateSdkExtensionKeybindingRegistry(Profile *profile, TabListInterface *tab_list) {
	return std::unique_ptr<SdkExtensionKeybindingRegistry, SdkExtensionKeybindingRegistryDeleter>(
		new SdkExtensionKeybindingRegistry(profile, tab_list));
}

bool DispatchSdkExtensionAccelerator(SdkExtensionKeybindingRegistry *registry, int32_t key_code,
									 uint32_t modifiers) {
	return registry && registry->DispatchAccelerator(key_code, modifiers);
}

bool DispatchSdkExtensionNamedCommand(SdkExtensionKeybindingRegistry *registry,
									  const std::string &extension_id,
									  const std::string &command_name) {
	return registry && registry->DispatchNamedOrActionCommand(extension_id, command_name);
}

// -----------------------------------------------------------------------------
// Extension Snapshot, Management & Commands C ABI Handlers
// -----------------------------------------------------------------------------

ri_status ProfileListExtensions(ri_handle profile, ri_handle tab_handle,
								ri_extension_list_callback callback, void *context) {
	if (auto status = Engine::UI(); status != RI_OK)
		return status;
	if (!callback)
		return RI_INVALID_ARGUMENT;
	auto &e = Engine::Get();
	auto prof_it = e.profiles.find(profile);
	if (prof_it == e.profiles.end())
		return RI_INVALID_HANDLE;
	Profile *native_profile = prof_it->second.profile;
	if (!native_profile)
		return RI_NOT_READY;

	Tab *tab = nullptr;
	content::WebContents *web_contents = nullptr;
	int chrome_tab_id = extensions::ExtensionAction::kDefaultTabId;
	if (tab_handle != 0) {
		tab = e.FindTab(tab_handle);
		if (!tab || tab->profile() != profile)
			return RI_INVALID_HANDLE;
		web_contents = tab->contents();
		if (web_contents)
			chrome_tab_id = sessions::SessionTabHelper::IdForTab(web_contents).id();
	}

	auto *registry = extensions::ExtensionRegistry::Get(native_profile);
	auto *action_manager = extensions::ExtensionActionManager::Get(native_profile);
	auto *toolbar_model = ToolbarActionsModel::Get(native_profile);
	auto *management_policy = extensions::ExtensionSystem::Get(native_profile)->management_policy();
	auto *action_runner =
		web_contents ? extensions::ExtensionActionRunner::GetForWebContents(web_contents) : nullptr;
	auto *observer = prof_it->second.extension_observer.get();

	std::map<std::string, int32_t> pinned_order;
	if (toolbar_model) {
		const auto &pinned = toolbar_model->pinned_action_ids();
		for (size_t i = 0; i < pinned.size(); ++i)
			pinned_order[pinned[i]] = static_cast<int32_t>(i);
	}

	struct OwnedItem {
		std::string id;
		std::string name;
		std::string short_name;
		std::string version;
		std::string description;
		std::string homepage_url;
		std::string action_title;
		std::string badge_text;
		uint32_t badge_text_color = 0;
		uint32_t badge_background_color = 0;
		uint32_t flags = 0;
		int32_t pinned_index = -1;
		ri_extension_site_access site_access = RI_EXTENSION_SITE_ACCESS_NONE;
		std::vector<uint8_t> icon_png;
	};

	std::vector<OwnedItem> owned;
	auto collect = [&](const extensions::ExtensionSet &set, bool is_enabled) {
		for (const auto &ext : set) {
			if (!ShouldExposeExtension(*ext))
				continue;
			OwnedItem item;
			item.id = ext->id();
			item.name = ext->name();
			item.short_name = ext->short_name();
			item.version = ext->VersionString();
			item.description = extensions::DescriptionInfo::GetDescription(*ext);
			const GURL homepage = extensions::ManifestURL::GetHomepageURL(ext.get());
			item.homepage_url = homepage.is_valid() ? homepage.spec() : "";

			uint32_t flags = 0;
			if (is_enabled)
				flags |= RI_EXTENSION_FLAG_ENABLED;
			if (ext->from_webstore())
				flags |= RI_EXTENSION_FLAG_FROM_WEBSTORE;
			if (extensions::Manifest::IsUnpackedLocation(ext->location()))
				flags |= RI_EXTENSION_FLAG_UNPACKED;
			if (extensions::OptionsPageInfo::HasOptionsPage(ext.get()))
				flags |= RI_EXTENSION_FLAG_HAS_OPTIONS_PAGE;
			if (management_policy && management_policy->UserMayModifySettings(ext.get(), nullptr) &&
				!management_policy->MustRemainInstalled(ext.get(), nullptr)) {
				flags |= RI_EXTENSION_FLAG_CAN_UNINSTALL;
			}

			extensions::ExtensionAction *action =
				(is_enabled && action_manager) ? action_manager->GetExtensionAction(*ext) : nullptr;
			if (toolbar_model) {
				const bool has_toolbar_action = toolbar_model->HasAction(ext->id());
				const bool force_pinned = toolbar_model->IsActionForcePinned(ext->id());
				const bool is_pinned = toolbar_model->IsActionPinned(ext->id());
				if (is_pinned)
					flags |= RI_EXTENSION_FLAG_PINNED;
				if (force_pinned)
					flags |= RI_EXTENSION_FLAG_FORCE_PINNED;
				if (has_toolbar_action && !native_profile->IsOffTheRecord() && !force_pinned)
					flags |= RI_EXTENSION_FLAG_CAN_PIN;
				if (auto pit = pinned_order.find(ext->id()); pit != pinned_order.end())
					item.pinned_index = pit->second;
			}

			if (action) {
				item.action_title = action->GetTitle(chrome_tab_id);
				if (item.action_title.empty())
					item.action_title = ext->name();
				item.badge_text = action->GetDisplayBadgeText(chrome_tab_id);
				item.badge_text_color = action->GetBadgeTextColor(chrome_tab_id);
				item.badge_background_color = action->GetBadgeBackgroundColor(chrome_tab_id);
				if (action->HasPopup(chrome_tab_id))
					flags |= RI_EXTENSION_FLAG_HAS_POPUP;
				if (action->GetIsVisible(chrome_tab_id))
					flags |= RI_EXTENSION_FLAG_ACTION_ENABLED;
			} else {
				item.action_title = ext->name();
			}

			if (is_enabled && web_contents) {
				item.site_access = ComputeSiteAccess(native_profile, *ext, web_contents);
				if (action_runner && action_runner->WantsToRun(ext.get()))
					flags |= RI_EXTENSION_FLAG_WANTS_TO_RUN;
			}

			if (observer) {
				item.icon_png = observer->GetIconPNG(*ext, action, chrome_tab_id);
			} else {
				item.icon_png = EncodeImageToCrispPNG(extensions::ExtensionAction::FallbackIcon());
			}
			item.flags = flags;
			owned.push_back(std::move(item));
		}
	};

	if (registry) {
		collect(registry->enabled_extensions(), /*is_enabled=*/true);
		collect(registry->disabled_extensions(), /*is_enabled=*/false);
	}

	// Sort deterministically: pinned items in toolbar order first, then remaining by name/id.
	std::stable_sort(owned.begin(), owned.end(), [](const OwnedItem &a, const OwnedItem &b) {
		const bool a_pin = a.pinned_index >= 0;
		const bool b_pin = b.pinned_index >= 0;
		if (a_pin != b_pin)
			return a_pin;
		if (a_pin && b_pin)
			return a.pinned_index < b.pinned_index;
		if (a.name != b.name)
			return a.name < b.name;
		return a.id < b.id;
	});

	std::vector<ri_extension_info> items;
	items.reserve(owned.size());
	for (const auto &o : owned) {
		ri_extension_info info{};
		info.struct_size = sizeof(info);
		info.extension_id = o.id.c_str();
		info.name = o.name.c_str();
		info.short_name = o.short_name.c_str();
		info.version = o.version.c_str();
		info.description = o.description.c_str();
		info.homepage_url = o.homepage_url.c_str();
		info.action_title = o.action_title.c_str();
		info.badge_text = o.badge_text.c_str();
		info.badge_text_color = o.badge_text_color;
		info.badge_background_color = o.badge_background_color;
		info.flags = o.flags;
		info.pinned_index = o.pinned_index;
		info.site_access = o.site_access;
		info.icon_png = o.icon_png.empty() ? nullptr : o.icon_png.data();
		info.icon_png_size = o.icon_png.size();
		items.push_back(info);
	}

	ri_extension_list list{};
	list.struct_size = sizeof(list);
	list.item_struct_size = sizeof(ri_extension_info);
	list.items = items.empty() ? nullptr : items.data();
	list.count = items.size();
	callback(context, &list);
	return RI_OK;
}

ri_status ProfileSetExtensionPinned(ri_handle profile, const char *extension_id, int pinned) {
	if (auto status = Engine::UI(); status != RI_OK)
		return status;
	if (!extension_id || !*extension_id)
		return RI_INVALID_ARGUMENT;
	auto &e = Engine::Get();
	auto prof_it = e.profiles.find(profile);
	if (prof_it == e.profiles.end())
		return RI_INVALID_HANDLE;
	Profile *native_profile = prof_it->second.profile;
	if (!native_profile)
		return RI_NOT_READY;
	auto *toolbar_model = ToolbarActionsModel::Get(native_profile);
	if (!toolbar_model)
		return RI_NOT_READY;
	const std::string ext_id(extension_id);
	if (!toolbar_model->HasAction(ext_id))
		return RI_INVALID_ARGUMENT;
	if (toolbar_model->IsActionForcePinned(ext_id))
		return RI_UNSUPPORTED;
	const bool want_pinned = pinned != 0;
	if (toolbar_model->IsActionPinned(ext_id) == want_pinned)
		return RI_OK;
	toolbar_model->SetActionVisibility(ext_id, want_pinned);
	return RI_OK;
}

ri_status ProfileMovePinnedExtension(ri_handle profile, const char *extension_id,
									 size_t target_index) {
	if (auto status = Engine::UI(); status != RI_OK)
		return status;
	if (!extension_id || !*extension_id)
		return RI_INVALID_ARGUMENT;
	auto &e = Engine::Get();
	auto prof_it = e.profiles.find(profile);
	if (prof_it == e.profiles.end())
		return RI_INVALID_HANDLE;
	Profile *native_profile = prof_it->second.profile;
	if (!native_profile)
		return RI_NOT_READY;
	auto *toolbar_model = ToolbarActionsModel::Get(native_profile);
	if (!toolbar_model)
		return RI_NOT_READY;
	const std::string ext_id(extension_id);
	if (!toolbar_model->IsActionPinned(ext_id))
		return RI_INVALID_ARGUMENT;
	const auto &pinned_ids = toolbar_model->pinned_action_ids();
	if (pinned_ids.empty() || target_index >= pinned_ids.size())
		return RI_INVALID_ARGUMENT;
	toolbar_model->MovePinnedAction(ext_id, target_index);
	return RI_OK;
}

ri_status ProfileSetExtensionEnabled(ri_handle profile, const char *extension_id, int enabled) {
	if (auto status = Engine::UI(); status != RI_OK)
		return status;
	if (!extension_id || !*extension_id)
		return RI_INVALID_ARGUMENT;
	auto &e = Engine::Get();
	auto prof_it = e.profiles.find(profile);
	if (prof_it == e.profiles.end())
		return RI_INVALID_HANDLE;
	Profile *native_profile = prof_it->second.profile;
	if (!native_profile)
		return RI_NOT_READY;
	auto *registry = extensions::ExtensionRegistry::Get(native_profile);
	auto *registrar = extensions::ExtensionRegistrar::Get(native_profile);
	if (!registry || !registrar)
		return RI_NOT_READY;
	const std::string ext_id(extension_id);
	const extensions::Extension *ext = registry->GetInstalledExtension(ext_id);
	if (!ext)
		return RI_INVALID_ARGUMENT;
	if (enabled) {
		registrar->EnableExtension(ext_id);
	} else {
		registrar->DisableExtension(ext_id, {extensions::disable_reason::DISABLE_USER_ACTION});
	}
	return RI_OK;
}

ri_status ProfileUninstallExtension(ri_handle profile, const char *extension_id, int show_prompt) {
	if (auto status = Engine::UI(); status != RI_OK)
		return status;
	if (!extension_id || !*extension_id)
		return RI_INVALID_ARGUMENT;
	auto &e = Engine::Get();
	auto prof_it = e.profiles.find(profile);
	if (prof_it == e.profiles.end())
		return RI_INVALID_HANDLE;
	Profile *native_profile = prof_it->second.profile;
	if (!native_profile)
		return RI_NOT_READY;
	auto *registry = extensions::ExtensionRegistry::Get(native_profile);
	auto *registrar = extensions::ExtensionRegistrar::Get(native_profile);
	if (!registry || !registrar)
		return RI_NOT_READY;
	const std::string ext_id(extension_id);
	const extensions::Extension *ext = registry->GetInstalledExtension(ext_id);
	if (!ext)
		return RI_INVALID_ARGUMENT;
	if (show_prompt) {
		SelfOwningUninstallDelegate::Start(native_profile, ext);
		return RI_OK;
	}
	std::u16string error;
	const bool started =
		registrar->UninstallExtension(ext_id, extensions::UNINSTALL_REASON_USER_INITIATED, &error);
	return started ? RI_OK : RI_FAILED;
}

ri_status ProfileInstallUnpackedExtension(ri_handle profile, const char *directory_path) {
	if (auto status = Engine::UI(); status != RI_OK)
		return status;
	if (!directory_path || !*directory_path || !base::IsStringUTF8(directory_path))
		return RI_INVALID_ARGUMENT;
	auto &e = Engine::Get();
	auto prof_it = e.profiles.find(profile);
	if (prof_it == e.profiles.end())
		return RI_INVALID_HANDLE;
	Profile *native_profile = prof_it->second.profile;
	if (!native_profile)
		return RI_NOT_READY;
	if (PrefService *prefs = native_profile->GetPrefs()) {
		if (!prefs->GetBoolean(prefs::kExtensionsUIDeveloperMode)) {
			prefs->SetBoolean(prefs::kExtensionsUIDeveloperMode, true);
		}
	}
	auto installer = extensions::UnpackedInstaller::Create(native_profile);
	installer->set_be_noisy_on_failure(false);
	installer->set_completion_callback(base::BindOnce(
		[](ri_handle profile_id, const extensions::Extension *extension, const base::FilePath &,
		   const std::u16string &error) {
			auto &eng = Engine::Get();
			if (!eng.profiles.contains(profile_id))
				return;
			if (extension && error.empty()) {
				eng.Emit({RI_EXTENSION_INSTALL_COMPLETED, profile_id, 0, 0, 0, RI_OK,
						  extension->id(), extension->name()});
			} else {
				eng.Emit({RI_EXTENSION_INSTALL_FAILED,
						  profile_id,
						  0,
						  0,
						  0,
						  RI_FAILED,
						  base::UTF16ToUTF8(error),
						  {}});
			}
		},
		profile));
	installer->Load(base::FilePath(directory_path));
	return RI_OK;
}

ri_status ProfileInstallCrxExtension(ri_handle profile, const char *crx_path) {
	if (auto status = Engine::UI(); status != RI_OK)
		return status;
	if (!crx_path || !*crx_path || !base::IsStringUTF8(crx_path))
		return RI_INVALID_ARGUMENT;
	auto &e = Engine::Get();
	auto prof_it = e.profiles.find(profile);
	if (prof_it == e.profiles.end())
		return RI_INVALID_HANDLE;
	Profile *native_profile = prof_it->second.profile;
	if (!native_profile)
		return RI_NOT_READY;
	auto prompt_data = std::make_unique<extensions::InstallPromptData>(
		extensions::InstallPromptData::UNSET_PROMPT_TYPE);
	auto client = std::make_unique<ExtensionInstallPrompt>(native_profile, gfx::NativeWindow(),
														   std::move(prompt_data));
	auto installer = extensions::CrxInstaller::Create(native_profile, std::move(client));
	installer->set_off_store_install_allow_reason(
		extensions::CrxInstaller::OffStoreInstallAllowedFromSettingsPage);
	installer->AddInstallerCallback(base::BindOnce(
		[](ri_handle profile_id, const std::optional<extensions::CrxInstallError> &error) {
			auto &eng = Engine::Get();
			if (!eng.profiles.contains(profile_id))
				return;
			if (error.has_value()) {
				eng.Emit({RI_EXTENSION_INSTALL_FAILED,
						  profile_id,
						  0,
						  0,
						  0,
						  RI_FAILED,
						  base::UTF16ToUTF8(error->message()),
						  {}});
			}
		},
		profile));
	installer->InstallCrx(base::FilePath(crx_path));
	return RI_OK;
}

ri_status ProfileListExtensionCommands(ri_handle profile,
									   ri_extension_command_list_callback callback, void *context) {
	if (auto status = Engine::UI(); status != RI_OK)
		return status;
	if (!callback)
		return RI_INVALID_ARGUMENT;
	auto &e = Engine::Get();
	auto prof_it = e.profiles.find(profile);
	if (prof_it == e.profiles.end())
		return RI_INVALID_HANDLE;
	Profile *native_profile = prof_it->second.profile;
	if (!native_profile)
		return RI_NOT_READY;
	auto *registry = extensions::ExtensionRegistry::Get(native_profile);
	auto *command_service = extensions::CommandService::Get(native_profile);
	if (!registry || !command_service)
		return RI_NOT_READY;

	struct OwnedCmd {
		std::string extension_id;
		std::string command_name;
		std::string description;
		std::string shortcut;
		bool is_active = false;
		bool is_global = false;
		bool is_action_command = false;
		int32_t key_code = 0;
		uint32_t modifiers = 0;
	};
	std::vector<OwnedCmd> owned;

	auto add_cmd = [&](const std::string &ext_id, const ui::Command &cmd, bool is_active,
					   bool is_action) {
		OwnedCmd item;
		item.extension_id = ext_id;
		item.command_name = cmd.command_name();
		item.description = base::UTF16ToUTF8(cmd.description());
		item.shortcut = ui::Command::AcceleratorToString(cmd.accelerator());
		item.is_active = is_active && cmd.accelerator().key_code() != ui::VKEY_UNKNOWN;
		item.is_global = cmd.global();
		item.is_action_command = is_action;
		item.key_code = static_cast<int32_t>(cmd.accelerator().key_code());
		item.modifiers = ExtractCommandModifiers(cmd.accelerator());
		owned.push_back(std::move(item));
	};

	for (const auto &ext : registry->enabled_extensions()) {
		if (!ShouldExposeExtension(*ext))
			continue;
		for (auto type :
			 {extensions::ActionInfo::Type::kAction, extensions::ActionInfo::Type::kBrowser,
			  extensions::ActionInfo::Type::kPage}) {
			extensions::Command action_cmd;
			bool active = false;
			if (command_service->GetExtensionActionCommand(
					ext->id(), type, extensions::CommandService::ALL, &action_cmd, &active)) {
				add_cmd(ext->id(), action_cmd, active, /*is_action=*/true);
			}
		}
		ui::CommandMap all_named;
		command_service->GetNamedCommands(ext->id(), extensions::CommandService::ALL,
										  extensions::CommandService::ANY_SCOPE, &all_named);
		ui::CommandMap active_named;
		command_service->GetNamedCommands(ext->id(), extensions::CommandService::ACTIVE,
										  extensions::CommandService::ANY_SCOPE, &active_named);
		for (const auto &[name, cmd] : all_named) {
			add_cmd(ext->id(), cmd, active_named.contains(name), /*is_action=*/false);
		}
	}

	std::vector<ri_extension_command> items;
	items.reserve(owned.size());
	for (const auto &o : owned) {
		ri_extension_command c{};
		c.struct_size = sizeof(c);
		c.extension_id = o.extension_id.c_str();
		c.command_name = o.command_name.c_str();
		c.description = o.description.c_str();
		c.shortcut = o.shortcut.c_str();
		c.is_active = o.is_active ? 1 : 0;
		c.is_global = o.is_global ? 1 : 0;
		c.is_action_command = o.is_action_command ? 1 : 0;
		c.key_code = o.key_code;
		c.modifiers = o.modifiers;
		items.push_back(c);
	}

	ri_extension_command_list list{};
	list.struct_size = sizeof(list);
	list.item_struct_size = sizeof(ri_extension_command);
	list.items = items.empty() ? nullptr : items.data();
	list.count = items.size();
	callback(context, &list);
	return RI_OK;
}

ri_status ProfileDispatchExtensionCommand(ri_handle profile, ri_handle window,
										  const char *extension_id, const char *command_name) {
	if (auto status = Engine::UI(); status != RI_OK)
		return status;
	if (!extension_id || !*extension_id || !command_name || !*command_name)
		return RI_INVALID_ARGUMENT;
	auto &e = Engine::Get();
	auto prof_it = e.profiles.find(profile);
	if (prof_it == e.profiles.end())
		return RI_INVALID_HANDLE;
	if (!prof_it->second.profile)
		return RI_NOT_READY;

	SdkBrowserHost *host = nullptr;
	if (window != 0) {
		auto win_it = e.windows.find(window);
		if (win_it == e.windows.end() || win_it->second->profile_handle() != profile)
			return RI_INVALID_HANDLE;
		host = win_it->second.get();
	} else {
		host = e.FindActiveOrDefaultBrowserHost(profile);
	}
	if (!host || !host->keybinding_registry())
		return RI_NOT_READY;
	return DispatchSdkExtensionNamedCommand(host->keybinding_registry(), extension_id, command_name)
			   ? RI_OK
			   : RI_INVALID_ARGUMENT;
}

ri_status ProfileDispatchExtensionAccelerator(ri_handle profile, ri_handle window, int32_t key_code,
											  uint32_t modifiers, int *out_handled) {
	if (auto status = Engine::UI(); status != RI_OK)
		return status;
	if (!out_handled)
		return RI_INVALID_ARGUMENT;
	*out_handled = 0;
	auto &e = Engine::Get();
	auto prof_it = e.profiles.find(profile);
	if (prof_it == e.profiles.end())
		return RI_INVALID_HANDLE;
	if (!prof_it->second.profile)
		return RI_NOT_READY;

	SdkBrowserHost *host = nullptr;
	if (window != 0) {
		auto win_it = e.windows.find(window);
		if (win_it == e.windows.end() || win_it->second->profile_handle() != profile)
			return RI_INVALID_HANDLE;
		host = win_it->second.get();
	} else {
		host = e.FindActiveOrDefaultBrowserHost(profile);
	}
	if (!host || !host->keybinding_registry())
		return RI_NOT_READY;
	*out_handled =
		DispatchSdkExtensionAccelerator(host->keybinding_registry(), key_code, modifiers) ? 1 : 0;
	return RI_OK;
}

} // namespace riarc::sdk
