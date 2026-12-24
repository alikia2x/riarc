#include "riarc/sdk/chromium/ri_sdk_internal.h"

#include "base/files/file_path.h"
#include "base/functional/bind.h"
#include "base/json/values_util.h"
#include "base/no_destructor.h"
#include "base/scoped_observation.h"
#include "base/task/single_thread_task_runner.h"
#include "base/task/thread_pool.h"
#include "base/version_info/version_info.h"
#include "chrome/browser/browser_process.h"
#include "chrome/browser/download/download_core_service.h"
#include "chrome/browser/download/download_core_service_factory.h"
#include "chrome/browser/lifetime/application_lifetime.h"
#include "chrome/browser/profiles/keep_alive/profile_keep_alive_types.h"
#include "chrome/browser/profiles/nuke_profile_directory_utils.h"
#include "chrome/browser/profiles/profile.h"
#include "chrome/browser/profiles/profile_attributes_storage.h"
#include "chrome/browser/profiles/profile_manager.h"
#include "chrome/browser/profiles/profile_observer.h"
#include "chrome/browser/profiles/profiles_state.h"
#include "chrome/common/pref_names.h"
#include "components/prefs/pref_service.h"
#include "components/prefs/scoped_user_pref_update.h"
#include "content/public/browser/browser_thread.h"
#include "net/base/registry_controlled_domains/registry_controlled_domain.h"
#include "riarc/sdk/chromium/ri_application_events.h"
#include "riarc/sdk/chromium/ri_browser_host.h"
#include "riarc/sdk/chromium/ri_chrome_main_extra_parts.h"
#include "riarc/sdk/chromium/ri_platform.h"
#include "url/gurl.h"
#include <string>
#include <string_view>
#include <utility>
#include <vector>

namespace riarc::sdk {
namespace {

bool IsValidProfileKey(std::string_view name) {
	return !name.empty() && name.size() <= 64 &&
		   name.find_first_not_of(
			   "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789_-") ==
			   std::string_view::npos;
}

void PostProfileDirectoryNuke(std::string key, base::FilePath profile_dir) {
	base::ThreadPool::PostTask(
		FROM_HERE,
		{base::MayBlock(), base::TaskPriority::BEST_EFFORT,
		 base::TaskShutdownBehavior::BLOCK_SHUTDOWN},
		base::BindOnce(
			&NukeProfileFromDisk, std::move(profile_dir),
			base::BindOnce(
				[](std::string deleted_key) { Engine::Get().deleting_profiles.erase(deleted_key); },
				std::move(key))));
}

} // namespace

class ProfileDeletionObserver final : public ProfileObserver {
public:
	ProfileDeletionObserver(Profile *profile, std::string key, base::FilePath profile_dir)
		: key_(std::move(key)), profile_dir_(std::move(profile_dir)) {
		observation_.Observe(profile);
	}

	~ProfileDeletionObserver() override = default;

	void OnProfileWillBeDestroyed(Profile *profile) override {
		observation_.Reset();
		std::string key = std::move(key_);
		base::FilePath dir = std::move(profile_dir_);
		// Wait until after ~ProfileImpl finishes closing all files on the UI
		// thread before scheduling recursive deletion on the thread pool.
		base::SingleThreadTaskRunner::GetCurrentDefault()->PostTask(
			FROM_HERE, base::BindOnce(&PostProfileDirectoryNuke, key, std::move(dir)));
		Engine::Get().pending_profile_deletions.erase(key);
	}

private:
	std::string key_;
	base::FilePath profile_dir_;
	base::ScopedObservation<Profile, ProfileObserver> observation_{this};
};

void ProfileDeletionObserverDeleter::operator()(ProfileDeletionObserver *ptr) const {
	delete ptr;
}

Engine::Engine() = default;
Engine::~Engine() = default;

Engine &Engine::Get() {
	static base::NoDestructor<Engine> instance;
	return *instance;
}

ri_status Engine::UI() {
	return content::BrowserThread::CurrentlyOn(content::BrowserThread::UI) &&
				   platform::IsMainUIThread()
			   ? RI_OK
			   : RI_WRONG_THREAD;
}

Tab *Engine::FindTab(ri_handle id) {
	auto it = tabs.find(id);
	return it == tabs.end() ? nullptr : it->second.get();
}

Tab *Engine::FindTabByContents(content::WebContents *contents) {
	if (!contents)
		return nullptr;
	auto it = contents_to_tab.find(contents);
	return it == contents_to_tab.end() ? nullptr : it->second;
}

ri_handle Engine::FindProfileHandle(const Profile *profile) const {
	if (!profile)
		return 0;
	const Profile *original = profile->GetOriginalProfile();
	for (const auto &[id, lease] : profiles) {
		if (lease.profile && (lease.profile == profile || lease.profile == original))
			return id;
	}
	return 0;
}

SdkBrowserHost *Engine::FindActiveOrDefaultBrowserHost(ri_handle profile_id) {
	SdkBrowserHost *fallback_window = nullptr;
	for (auto &[_, host] : windows) {
		if (host->profile_handle() != profile_id)
			continue;
		if (host->IsActive())
			return host.get();
		if (!fallback_window)
			fallback_window = host.get();
	}
	if (fallback_window)
		return fallback_window;
	return EnsureDefaultBrowserHost(profile_id);
}

SdkBrowserHost *Engine::EnsureDefaultBrowserHost(ri_handle profile_id) {
	auto it = profiles.find(profile_id);
	if (it == profiles.end() || !it->second.profile)
		return nullptr;
	if (!it->second.default_browser_host) {
		it->second.default_browser_host = std::make_unique<SdkBrowserHost>(
			/*window_handle=*/0, profile_id, it->second.profile, /*native_window=*/nullptr,
			/*is_default_host=*/true);
	}
	return it->second.default_browser_host.get();
}

void Engine::CancelAllThrottlesForTab(ri_handle tab_id) {
	std::vector<base::WeakPtr<RiNavigationPolicyThrottle>> to_cancel;
	for (auto it = pending_navigation_policies.begin(); it != pending_navigation_policies.end();) {
		if (!it->second) {
			it = pending_navigation_policies.erase(it);
		} else if (tab_id == 0 || it->second->tab_id() == tab_id) {
			it->second->ClearPendingRequestId();
			to_cancel.push_back(it->second);
			it = pending_navigation_policies.erase(it);
		} else {
			++it;
		}
	}
	for (const auto &throttle : to_cancel) {
		if (throttle)
			throttle->CancelDeferred();
	}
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
				const bool allow_after_profile_close =
					value.type == RI_EXTENSION_PROMPT_CANCELLED ||
					value.type == RI_EXTENSION_POPUP_CLOSED || value.type == RI_AUTH_CANCELLED ||
					value.type == RI_JS_DIALOG_CANCELLED ||
					value.type == RI_COLOR_CHOOSER_CANCELLED ||
					value.type == RI_PASSWORD_PROMPT_CANCELLED ||
					value.type == RI_AUTOFILL_PROMPT_CANCELLED;
				if (!e.callback || epoch != e.callback_epoch ||
					(!allow_after_profile_close && value.profile &&
					 !e.profiles.contains(value.profile))) {
					// A popup not yet handed to a client has no external owner.
					// Retire it when its queued handoff is cancelled, so
					// profile_close cannot leak.
					if (popup)
						e.tabs.erase(value.related);
					return;
				}
				if (!popup && value.tab && !e.tabs.contains(value.tab)) {
					if (value.type == RI_DOWNLOAD_UPDATED ||
						value.type == RI_EXTENSION_POPUP_CLOSED ||
						value.type == RI_EXTENSION_PROMPT_CANCELLED ||
						value.type == RI_AUTH_CANCELLED || value.type == RI_JS_DIALOG_CANCELLED ||
						value.type == RI_COLOR_CHOOSER_CANCELLED ||
						value.type == RI_PASSWORD_PROMPT_CANCELLED ||
						value.type == RI_AUTOFILL_PROMPT_CANCELLED)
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
				if (value.type == RI_EXTENSION_PROMPT_REQUESTED &&
					!HasPendingExtensionPrompt(value.request))
					return;
				if (value.type == RI_AUTH_REQUESTED && !e.HasPendingAuth(value.request))
					return;
				if (value.type == RI_JS_DIALOG_REQUESTED && !e.HasPendingJsDialog(value.request))
					return;
				if (value.type == RI_PASSWORD_PROMPT_REQUESTED &&
					!HasPendingPasswordPrompt(value.request))
					return;
				if (value.type == RI_AUTOFILL_PROMPT_REQUESTED &&
					!HasPendingAutofillPrompt(value.request))
					return;
				if ((value.type == RI_FAVICON_CHANGED || value.type == RI_THEME_COLOR_CHANGED) &&
					e.tabs.at(value.tab)->document_epoch() != value.document_epoch)
					return;
				ri_event public_event{sizeof(ri_event), value.type,			value.profile,
									  value.tab,		value.related,		value.request,
									  value.code,		value.text.c_str(), value.url.c_str()};
				public_event.progress = value.progress;
				public_event.boolean_flag = value.boolean_flag;
				public_event.favicon_png = value.favicon_png.data();
				public_event.favicon_png_size = value.favicon_png.size();
				ri_devtools_state devtools_copy{};
				if (value.devtools_state.has_value()) {
					devtools_copy = *value.devtools_state;
					public_event.devtools = &devtools_copy;
				}
				ri_theme_color theme_color_copy{};
				if (value.theme_color.has_value()) {
					theme_color_copy = *value.theme_color;
					public_event.theme_color = &theme_color_copy;
				}
				ri_navigation_data navigation_copy{};
				if (value.navigation.has_value()) {
					navigation_copy = *value.navigation;
					public_event.navigation = &navigation_copy;
				}
				public_event.page_url = value.page_url.c_str();
				ri_extension_popup_data ext_popup_copy{};
				if (value.extension_popup.has_value()) {
					ext_popup_copy.struct_size = sizeof(ext_popup_copy);
					ext_popup_copy.popup = value.extension_popup->popup;
					ext_popup_copy.extension_id = value.extension_popup->extension_id.c_str();
					ext_popup_copy.width = value.extension_popup->width;
					ext_popup_copy.height = value.extension_popup->height;
					public_event.extension_popup = &ext_popup_copy;
				}
				ri_extension_prompt_data ext_prompt_copy{};
				std::vector<const char *> ext_prompt_warnings;
				if (value.extension_prompt.has_value()) {
					const auto &src = *value.extension_prompt;
					ext_prompt_copy.struct_size = sizeof(ext_prompt_copy);
					ext_prompt_copy.kind = src.kind;
					ext_prompt_copy.extension_id = src.extension_id.c_str();
					ext_prompt_copy.extension_name = src.extension_name.c_str();
					ext_prompt_copy.extension_version = src.extension_version.c_str();
					ext_prompt_copy.title = src.title.c_str();
					ext_prompt_copy.message = src.message.c_str();
					ext_prompt_copy.accept_label = src.accept_label.c_str();
					ext_prompt_copy.cancel_label = src.cancel_label.c_str();
					ext_prompt_copy.permissions_heading = src.permissions_heading.c_str();
					ext_prompt_warnings.reserve(src.permission_warnings.size());
					for (const auto &w : src.permission_warnings)
						ext_prompt_warnings.push_back(w.c_str());
					ext_prompt_copy.permission_warnings =
						ext_prompt_warnings.empty() ? nullptr : ext_prompt_warnings.data();
					ext_prompt_copy.permission_warning_count = ext_prompt_warnings.size();
					ext_prompt_copy.icon_png = src.icon_png.empty() ? nullptr : src.icon_png.data();
					ext_prompt_copy.icon_png_size = src.icon_png.size();
					ext_prompt_copy.show_checkbox = src.show_checkbox ? 1 : 0;
					ext_prompt_copy.checkbox_label = src.checkbox_label.c_str();
					public_event.extension_prompt = &ext_prompt_copy;
				}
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
				std::vector<const char *> dictionary_suggestions;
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
					menu_data.struct_size = sizeof(ri_context_menu_data);
					menu_data.page_url = value.context_menu_page_url.c_str();
					menu_data.frame_url = value.context_menu_frame_url.c_str();
					menu_data.misspelled_word = value.context_menu_misspelled_word.c_str();
					dictionary_suggestions.reserve(
						value.context_menu_dictionary_suggestions.size());
					for (const auto &word : value.context_menu_dictionary_suggestions)
						dictionary_suggestions.push_back(word.c_str());
					menu_data.dictionary_suggestions =
						dictionary_suggestions.empty() ? nullptr : dictionary_suggestions.data();
					menu_data.dictionary_suggestion_count = dictionary_suggestions.size();
					public_event.context_menu = &menu_data;
				}
				ri_auth_challenge_data auth_copy{};
				if (value.auth_challenge.has_value()) {
					const auto &src = *value.auth_challenge;
					auth_copy.struct_size = sizeof(auth_copy);
					auth_copy.origin = src.origin.c_str();
					auth_copy.host = src.host.c_str();
					auth_copy.port = src.port;
					auth_copy.realm = src.realm.c_str();
					auth_copy.scheme = src.scheme.c_str();
					auth_copy.is_proxy = src.is_proxy ? 1 : 0;
					public_event.auth_challenge = &auth_copy;
				}
				ri_js_dialog_data js_dialog_copy{};
				if (value.js_dialog.has_value()) {
					const auto &src = *value.js_dialog;
					js_dialog_copy.struct_size = sizeof(js_dialog_copy);
					js_dialog_copy.type = src.type;
					js_dialog_copy.message = src.message.c_str();
					js_dialog_copy.default_prompt_text = src.default_prompt_text.c_str();
					js_dialog_copy.is_reload = src.is_reload ? 1 : 0;
					public_event.js_dialog = &js_dialog_copy;
				}
				ri_color_chooser_data color_chooser_copy{};
				if (value.color_chooser.has_value()) {
					color_chooser_copy = *value.color_chooser;
					public_event.color_chooser = &color_chooser_copy;
				}
				ri_password_prompt_data password_prompt_copy{};
				if (value.password_prompt.has_value()) {
					const auto &src = *value.password_prompt;
					password_prompt_copy.struct_size = sizeof(password_prompt_copy);
					password_prompt_copy.kind = src.kind;
					password_prompt_copy.origin = src.origin.c_str();
					password_prompt_copy.username = src.username.c_str();
					password_prompt_copy.password = "";
					password_prompt_copy.can_never_save = src.can_never_save ? 1 : 0;
					password_prompt_copy.password_length = src.password_length;
					public_event.password_prompt = &password_prompt_copy;
				}
				ri_autofill_prompt_data autofill_prompt_copy{};
				if (value.autofill_prompt.has_value()) {
					const auto &src = *value.autofill_prompt;
					autofill_prompt_copy.struct_size = sizeof(autofill_prompt_copy);
					autofill_prompt_copy.kind = src.kind;
					autofill_prompt_copy.title = src.title.c_str();
					autofill_prompt_copy.summary = src.summary.c_str();
					autofill_prompt_copy.detail = src.detail.c_str();
					autofill_prompt_copy.accept_label = src.accept_label.c_str();
					autofill_prompt_copy.decline_label = src.decline_label.c_str();
					autofill_prompt_copy.full_name = src.full_name.c_str();
					autofill_prompt_copy.street_address = src.street_address.c_str();
					autofill_prompt_copy.city = src.city.c_str();
					autofill_prompt_copy.state = src.state.c_str();
					autofill_prompt_copy.postal_code = src.postal_code.c_str();
					autofill_prompt_copy.country_code = src.country_code.c_str();
					autofill_prompt_copy.phone_number = src.phone_number.c_str();
					autofill_prompt_copy.email_address = src.email_address.c_str();
					autofill_prompt_copy.card_holder_name = src.card_holder_name.c_str();
					autofill_prompt_copy.card_last_four = src.card_last_four.c_str();
					autofill_prompt_copy.card_network = src.card_network.c_str();
					autofill_prompt_copy.card_exp_month = src.card_exp_month;
					autofill_prompt_copy.card_exp_year = src.card_exp_year;
					autofill_prompt_copy.is_upload_save = src.is_upload_save ? 1 : 0;
					public_event.autofill_prompt = &autofill_prompt_copy;
				}
				e.callback(e.context, &public_event);
			},
			std::move(event), epoch));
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
				 RI_CAP_ZOOM | RI_CAP_NAVIGATION_POLICY | RI_CAP_SITE_DATA | RI_CAP_HISTORY |
				 RI_CAP_HANG_MONITOR | RI_CAP_PUBLIC_SUFFIX | RI_CAP_DEVTOOLS_PANELS |
				 RI_CAP_PAGE_CAPTURE | RI_CAP_SECURITY_INFO | RI_CAP_NAVIGATION_STACK |
				 RI_CAP_DEVTOOLS_HOSTING | RI_CAP_PERMISSION_DISMISS | RI_CAP_THEME_COLOR |
				 RI_CAP_OMNIBAR_METADATA | RI_CAP_CAPTURE_RESIZE | RI_CAP_DOCK_MENU |
				 RI_CAP_WINDOW_HOST | RI_CAP_NAVIGATION_LIFECYCLE | RI_CAP_EDITABLE_STATE |
				 RI_CAP_EXTENSIONS | RI_CAP_EXTENSION_COMMANDS | RI_CAP_EXTENSION_OMNIBOX |
				 RI_CAP_UNLIMITED_HISTORY | RI_CAP_BROWSER_IMPORT | RI_CAP_HTTP_AUTH |
				 RI_CAP_JS_DIALOGS | RI_CAP_PICTURE_IN_PICTURE | RI_CAP_SAVE_PAGE |
				 RI_CAP_DOWNLOAD_PREFS | RI_CAP_PASSWORD_PROMPTS | RI_CAP_AUTOFILL_PROMPTS,
			 "chromium",
			 version_info::GetVersionNumber().data(),
			 version_info::GetLastChange().data()};
	return RI_OK;
}

ri_status SetCallback(ri_event_callback callback, void *context) {
	if (auto status = Engine::UI(); status != RI_OK)
		return status;
	auto &e = Engine::Get();
	for (auto &[_, tab] : e.tabs)
		tab->CancelActiveContextMenu();
	e.CancelAllPendingPermissions();
	e.CancelAllPendingAuth();
	CancelAllPendingJsDialogs();
	CancelAllPendingPasswordPrompts();
	CancelAllPendingAutofillPrompts();
	CancelAllPendingExtensionPrompts();
	e.CancelAllThrottlesForTab(0);
	++e.callback_epoch;
	e.callback = callback;
	e.context = context;
	ApplicationEventCallbackChanged(callback != nullptr);
	return RI_OK;
}

ri_status SetDockMenuCallback(ri_dock_menu_callback callback, void *context) {
	if (auto status = Engine::UI(); status != RI_OK)
		return status;
	SetApplicationDockMenuCallback(callback, context);
	return RI_OK;
}

ri_status OpenProfile(const char *key, ri_handle *out) {
	if (auto status = Engine::UI(); status != RI_OK)
		return status;
	if (!key || !out)
		return RI_INVALID_ARGUMENT;
	std::string name(key);
	if (!IsValidProfileKey(name))
		return RI_INVALID_ARGUMENT;
	auto &e = Engine::Get();
	for (const auto &[id, lease] : e.profiles)
		if (lease.key == name)
			return RI_BUSY;
	if (e.opening_profiles.contains(name) || e.deleting_profiles.contains(name))
		return RI_BUSY;
	auto *manager = g_browser_process->profile_manager();
	if (!manager)
		return RI_NOT_READY;
	const base::FilePath profile_dir = manager->user_data_dir().AppendASCII("Riarc-" + name);
	if (IsProfileDirectoryMarkedForDeletion(profile_dir))
		return RI_BUSY;
	const ri_handle id = e.Next();
	e.profiles.emplace(id, ProfileLease{name, nullptr, nullptr, nullptr,
										std::make_unique<base::CancelableTaskTracker>(), nullptr,
										nullptr, nullptr, nullptr});
	e.opening_profiles.insert(name);
	*out = id;
	manager->CreateProfileAsync(
		profile_dir,
		base::BindOnce(
			[](ri_handle id, std::string key, Profile *profile) {
				auto &e = Engine::Get();
				e.opening_profiles.erase(key);
				auto it = e.profiles.find(id);
				if (it == e.profiles.end()) {
					if (profile) {
						if (auto *pm = g_browser_process->profile_manager())
							pm->ClearFirstBrowserWindowKeepAlive(profile);
					}
					return;
				}
				it->second.profile = profile;
				if (profile) {
					it->second.keep_alive = std::make_unique<ScopedProfileKeepAlive>(
						profile, ProfileKeepAliveOrigin::kAppWindow);
					if (auto *pm = g_browser_process->profile_manager())
						pm->ClearFirstBrowserWindowKeepAlive(profile);
					if (auto *dm = profile->GetDownloadManager()) {
						it->second.download_observer =
							std::make_unique<ProfileDownloadObserver>(id, dm);
					}
					it->second.extension_observer = CreateProfileExtensionObserver(id, profile);
				}
				e.Emit({RI_PROFILE_READY, id, 0, 0, 0, profile ? RI_OK : RI_NOT_READY, {}, {}});
			},
			id, name));
	return RI_OK;
}

ri_status CloseProfile(ri_handle id) {
	if (auto status = Engine::UI(); status != RI_OK)
		return status;
	auto &e = Engine::Get();
	if (!e.profiles.contains(id))
		return RI_INVALID_HANDLE;
	for (auto &[tab_id, tab] : e.tabs)
		if (tab->profile() == id)
			return RI_BUSY;
	for (auto &[window_id, window] : e.windows)
		if (window->profile_handle() == id)
			return RI_BUSY;
	std::erase_if(e.omnibars, [id](const auto &entry) { return entry.second->profile == id; });
	std::erase_if(e.favicons,
				  [id](const auto &entry) { return entry.second->profile_handle() == id; });
	std::erase_if(e.histories,
				  [id](const auto &entry) { return entry.second->profile_handle() == id; });
	auto cancelled_imports = ShutdownImportsForProfile(id);
	CancelPendingPasswordPromptsForProfile(id);
	CancelPendingAutofillPromptsForProfile(id);
	ShutdownExtensionsForProfile(id);
	e.profiles.erase(id);
	DeliverCancelledImports(std::move(cancelled_imports));
	return RI_OK;
}

ri_status ProfileDeleteData(const char *profile_key) {
	if (auto status = Engine::UI(); status != RI_OK)
		return status;
	if (!profile_key)
		return RI_INVALID_ARGUMENT;
	std::string name(profile_key);
	if (!IsValidProfileKey(name))
		return RI_INVALID_ARGUMENT;
	auto &e = Engine::Get();
	for (const auto &[_, lease] : e.profiles)
		if (lease.key == name)
			return RI_BUSY;
	if (e.opening_profiles.contains(name))
		return RI_BUSY;
	auto *manager = g_browser_process->profile_manager();
	if (!manager)
		return RI_NOT_READY;
	const base::FilePath profile_dir = manager->user_data_dir().AppendASCII("Riarc-" + name);
	if (e.deleting_profiles.contains(name) || IsProfileDirectoryMarkedForDeletion(profile_dir))
		return RI_OK;
	ProfileAttributesStorage &storage = manager->GetProfileAttributesStorage();
	if (Profile *loaded = manager->GetProfileByPath(profile_dir)) {
		if (auto *downloads = DownloadCoreServiceFactory::GetForBrowserContext(loaded)) {
			downloads->CancelDownloads(
				DownloadCoreService::CancelDownloadsTrigger::kProfileDeletion);
		}
		const bool has_attrs = storage.GetProfileAttributesWithPath(profile_dir) != nullptr;
		if (has_attrs) {
			MarkProfileDirectoryForDeletion(profile_dir);
		} else {
			e.deleting_profiles.insert(name);
			if (PrefService *local_state = g_browser_process->local_state()) {
				ScopedListPrefUpdate deleted_profiles(local_state, prefs::kProfilesDeleted);
				deleted_profiles->Append(base::FilePathToValue(profile_dir.BaseName()));
			}
			e.pending_profile_deletions.emplace(
				name, std::unique_ptr<ProfileDeletionObserver, ProfileDeletionObserverDeleter>(
						  new ProfileDeletionObserver(loaded, name, profile_dir)));
		}
		manager->NotifyOnProfileMarkedForPermanentDeletion(loaded);
		profiles::RemoveBrowsingDataForProfile(profile_dir);
		if (PrefService *prefs = loaded->GetPrefs())
			prefs->OnStoreDeletionFromDisk();
		if (has_attrs)
			storage.RemoveProfile(profile_dir);
		manager->ClearFirstBrowserWindowKeepAlive(loaded);
	} else {
		if (!manager->GetKeepAlivesByPath(profile_dir).empty())
			return RI_BUSY;
		if (storage.GetProfileAttributesWithPath(profile_dir) != nullptr)
			storage.RemoveProfile(profile_dir);
		e.deleting_profiles.insert(name);
		PostProfileDirectoryNuke(name, profile_dir);
	}
	return RI_OK;
}

ri_status Quit() {
	if (auto status = Engine::UI(); status != RI_OK)
		return status;
	ReleaseAppKeepAlive();
	chrome::AttemptExit();
	return RI_OK;
}

ri_status UrlSameRegistrableDomain(const char *url_a, const char *url_b, int *same_site) {
	if (auto status = Engine::UI(); status != RI_OK)
		return status;
	if (!url_a || !url_b || !same_site)
		return RI_INVALID_ARGUMENT;
	const GURL parsed_a(url_a);
	const GURL parsed_b(url_b);
	if (!parsed_a.is_valid() || !parsed_b.is_valid() || !parsed_a.has_host() ||
		!parsed_b.has_host()) {
		*same_site = 0;
		return RI_INVALID_ARGUMENT;
	}
	*same_site =
		net::registry_controlled_domains::SameDomainOrHost(
			parsed_a, parsed_b, net::registry_controlled_domains::INCLUDE_PRIVATE_REGISTRIES)
			? 1
			: 0;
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
	api.tab_wait_for_renderer = TabWaitForRenderer;
	api.tab_is_devtools_open = TabIsDevToolsOpen;
	api.profile_get_site_permission = ProfileGetSitePermission;
	api.profile_set_site_permission = ProfileSetSitePermission;
	api.profile_clear_site_data = ProfileClearSiteData;
	api.profile_delete_history_url = ProfileDeleteHistoryURL;
	api.profile_clear_history = ProfileClearHistory;
	api.url_same_registrable_domain = UrlSameRegistrableDomain;
	api.history_open = HistoryOpen;
	api.history_close = HistoryClose;
	api.history_query = HistoryQuery;
	api.history_cancel = HistoryCancel;
	api.profile_clear_site_cache = ProfileClearSiteCache;
	api.profile_clear_site_cookies = ProfileClearSiteCookies;
	api.tab_devtools_action = TabDevToolsAction;
	api.tab_capture_page = TabCapturePage;
	api.tab_get_security_info = TabGetSecurityInfo;
	api.tab_get_navigation_stack = TabGetNavigationStack;
	api.tab_go_to_navigation_index = TabGoToNavigationIndex;
	api.tab_get_devtools_state = TabGetDevToolsState;
	api.tab_attach_devtools = TabAttachDevTools;
	api.tab_set_devtools_visible = TabSetDevToolsVisible;
	api.tab_focus_devtools = TabFocusDevTools;
	api.tab_devtools_set_dock_side = TabDevToolsSetDockSide;
	api.tab_devtools_execute_edit_command = TabDevToolsExecuteEditCommand;
	api.tab_cancel_capture = TabCancelCapture;
	api.profile_delete_data = ProfileDeleteData;
	api.tab_exit_fullscreen = TabExitFullscreen;
	api.tab_get_theme_color = TabGetThemeColor;
	api.set_dock_menu_callback = SetDockMenuCallback;
	api.window_register = WindowRegister;
	api.window_unregister = WindowUnregister;
	api.window_set_active = WindowSetActive;
	api.window_sync_tabs = WindowSyncTabs;
	api.tab_is_focused_element_editable = TabIsFocusedElementEditable;
	api.profile_list_extensions = ProfileListExtensions;
	api.profile_set_extension_pinned = ProfileSetExtensionPinned;
	api.profile_move_pinned_extension = ProfileMovePinnedExtension;
	api.profile_set_extension_enabled = ProfileSetExtensionEnabled;
	api.profile_uninstall_extension = ProfileUninstallExtension;
	api.profile_install_unpacked_extension = ProfileInstallUnpackedExtension;
	api.profile_install_crx_extension = ProfileInstallCrxExtension;
	api.tab_invoke_extension_action = TabInvokeExtensionAction;
	api.extension_popup_attach = ExtensionPopupAttach;
	api.extension_popup_detach = ExtensionPopupDetach;
	api.extension_popup_focus = ExtensionPopupFocus;
	api.extension_popup_close = ExtensionPopupClose;
	api.extension_popup_inspect = ExtensionPopupInspect;
	api.tab_query_extension_action_menu = TabQueryExtensionActionMenu;
	api.extension_action_menu_execute = ExtensionActionMenuExecute;
	api.extension_action_menu_dismiss = ExtensionActionMenuDismiss;
	api.extension_respond_prompt = ExtensionRespondPrompt;
	api.profile_list_extension_commands = ProfileListExtensionCommands;
	api.profile_dispatch_extension_command = ProfileDispatchExtensionCommand;
	api.profile_dispatch_extension_accelerator = ProfileDispatchExtensionAccelerator;
	api.profile_import_history = ProfileImportHistory;
	api.profile_import_favicons = ProfileImportFavicons;
	api.profile_import_extensions = ProfileImportExtensions;
	api.profile_import_passwords = ProfileImportPasswords;
	api.profile_import_cookies = ProfileImportCookies;
	api.profile_import_search_engines = ProfileImportSearchEngines;
	api.profile_import_autofill = ProfileImportAutofill;
	api.tab_respond_auth = TabRespondAuth;
	api.tab_respond_js_dialog = TabRespondJsDialog;
	api.tab_need_beforeunload = TabNeedBeforeUnload;
	api.tab_dispatch_beforeunload = TabDispatchBeforeUnload;
	api.tab_respond_color_chooser = TabRespondColorChooser;
	api.tab_is_picture_in_picture = TabIsPictureInPicture;
	api.tab_exit_picture_in_picture = TabExitPictureInPicture;
	api.tab_save_page = TabSavePage;
	api.profile_get_download_prefs = ProfileGetDownloadPrefs;
	api.profile_set_download_prefs = ProfileSetDownloadPrefs;
	api.tab_respond_password_prompt = TabRespondPasswordPrompt;
	api.tab_respond_autofill_prompt = TabRespondAutofillPrompt;
	return api;
}();

} // namespace riarc::sdk

namespace riarc {

bool IsSDKWebContents(content::WebContents *contents) {
	return sdk::Engine::Get().FindTabByContents(contents) != nullptr;
}

bool IsSDKBrowserWindow(const BrowserWindowInterface *browser) {
	return sdk::SdkBrowserHost::IsInstance(browser);
}

void EmitApplicationEvent(ri_event_type type, std::string url) {
	sdk::Engine::Get().Emit({type, 0, 0, 0, 0, RI_OK, {}, std::move(url)});
}

void ShutdownSDK() {
	auto &e = sdk::Engine::Get();
	e.callback = nullptr;
	e.context = nullptr;
	++e.callback_epoch;
	ApplicationEventCallbackChanged(false);
	SetApplicationDockMenuCallback(nullptr, nullptr);
	for (auto &[_, tab] : e.tabs)
		tab->CancelActiveContextMenu();
	e.CancelAllPendingPermissions();
	e.CancelAllThrottlesForTab(0);
	e.CancelAllPendingAuth();
	sdk::CancelAllPendingPasswordPrompts();
	sdk::CancelAllPendingAutofillPrompts();
	e.js_dialog_manager_.reset();
	auto cancelled_imports = sdk::ShutdownAllImports();
	sdk::ShutdownAllExtensions();
	e.favicons.clear();
	e.histories.clear();
	e.omnibars.clear();
	e.tabs.clear();
	e.contents_to_tab.clear();
	e.windows.clear();
	e.pending_permissions.clear();
	e.pending_profile_deletions.clear();
	for (auto &[_, lease] : e.profiles) {
		if (lease.profile) {
			if (PrefService *prefs = lease.profile->GetPrefs())
				prefs->CommitPendingWrite();
		}
	}
	if (g_browser_process) {
		if (PrefService *local_state = g_browser_process->local_state())
			local_state->CommitPendingWrite();
	}
	e.profiles.clear();
	e.opening_profiles.clear();
	e.deleting_profiles.clear();
	e.downloads.clear();
	sdk::DeliverCancelledImports(std::move(cancelled_imports));
}

} // namespace riarc

extern "C" const void *ri_get_api_versioned(uint32_t version) {
	return version == RI_API_VERSION_2 ? &riarc::sdk::kAPIv2 : nullptr;
}

extern "C" __attribute__((visibility("default"))) ri_status
ri_engine_run(const ri_engine_config *config) {
	if (!config || config->struct_size < sizeof(ri_engine_config) || !config->on_engine_ready ||
		config->argc <= 0 || !config->argv)
		return RI_INVALID_ARGUMENT;
	riarc::SetForwardEngineConfig(config);
	return riarc::platform::RunEngineMain(config->argc, config->argv) == 0 ? RI_OK : RI_FAILED;
}
