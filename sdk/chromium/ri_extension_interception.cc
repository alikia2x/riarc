#include "riarc/sdk/chromium/ri_extensions.h"

#include "base/functional/bind.h"
#include "base/memory/raw_ptr.h"
#include "base/memory/weak_ptr.h"
#include "base/no_destructor.h"
#include "base/strings/utf_string_conversions.h"
#include "chrome/browser/extensions/extension_install_prompt.h"
#include "chrome/browser/extensions/extension_install_prompt_show_params.h"
#include "chrome/browser/extensions/extension_uninstall_dialog.h"
#include "chrome/browser/profiles/profile.h"
#include "chrome/browser/ui/navigator/browser_navigator_params.h"
#include "chrome/browser/ui/navigator/browser_navigator_params_utils.h"
#include "chrome/grit/generated_resources.h"
#include "components/strings/grit/components_strings.h"
#include "content/public/browser/devtools_agent_host.h"
#include "content/public/browser/navigation_controller.h"
#include "content/public/browser/navigation_handle.h"
#include "content/public/browser/web_contents.h"
#include "extensions/browser/install/crx_install_error.h"
#include "extensions/browser/install_prompt_data.h"
#include "extensions/browser/ui_util.h"
#include "extensions/common/extension.h"
#include "riarc/sdk/chromium/ri_browser_host.h"
#include "riarc/sdk/chromium/ri_chrome_main_extra_parts.h"
#include "riarc/sdk/chromium/ri_sdk_internal.h"
#include "third_party/skia/include/core/SkBitmap.h"
#include "ui/base/l10n/l10n_util.h"
#include "ui/base/page_transition_types.h"
#include "ui/base/window_open_disposition.h"
#include "ui/gfx/codec/png_codec.h"
#include "ui/gfx/image/image.h"
#include "ui/gfx/image/image_skia.h"
#include "ui/gfx/image/image_skia_rep.h"
#include "url/gurl.h"
#include "url/url_constants.h"
#include <map>
#include <memory>
#include <string>
#include <utility>
#include <vector>

namespace riarc::sdk {
namespace {

std::vector<uint8_t> EncodeSkBitmapPNG(const SkBitmap *bitmap) {
	if (!bitmap || bitmap->drawsNothing() || bitmap->width() <= 0 || bitmap->height() <= 0)
		return {};
	auto png = gfx::PNGCodec::EncodeBGRASkBitmap(*bitmap, false);
	return png ? std::move(*png) : std::vector<uint8_t>();
}

std::vector<uint8_t> EncodeImageSkiaPNG(const gfx::ImageSkia &skia) {
	if (skia.isNull())
		return {};
	gfx::ImageSkiaRep rep = skia.GetRepresentation(2.0f);
	if (rep.is_null())
		rep = skia.GetRepresentation(1.0f);
	if (rep.is_null())
		return {};
	return EncodeSkBitmapPNG(&rep.GetBitmap());
}

std::vector<uint8_t> EncodeImagePNG(const gfx::Image &image) {
	if (image.IsEmpty())
		return {};
	if (const gfx::ImageSkia *skia = image.ToImageSkia())
		return EncodeImageSkiaPNG(*skia);
	return {};
}

class SdkExtensionUninstallDialog;

struct PendingExtensionPrompt {
	enum class Kind {
		kInstall,
		kUninstall,
		kBlocked,
		kFriction,
		kReloadPage,
	};

	Kind kind = Kind::kInstall;
	ri_handle profile_id = 0;
	ri_handle tab_id = 0;

	// kInstall
	extensions::ExtensionInstallPromptClient::DoneCallback install_callback;
	std::unique_ptr<extensions::InstallPromptData> install_prompt_data;

	// kUninstall
	base::WeakPtr<SdkExtensionUninstallDialog> uninstall_dialog;

	// kBlocked
	base::OnceClosure blocked_done_callback;

	// kFriction
	base::OnceCallback<void(bool)> friction_callback;

	// kReloadPage
	base::OnceClosure reload_accept_callback;
};

std::map<uint64_t, PendingExtensionPrompt> &PendingPrompts() {
	static base::NoDestructor<std::map<uint64_t, PendingExtensionPrompt>> prompts;
	return *prompts;
}

class SdkExtensionUninstallDialog final : public extensions::ExtensionUninstallDialog {
public:
	SdkExtensionUninstallDialog(Profile *profile, gfx::NativeWindow parent, Delegate *delegate)
		: extensions::ExtensionUninstallDialog(profile, parent, delegate), profile_(profile) {}

	~SdkExtensionUninstallDialog() override { CancelIfPending(/*emit_cancelled=*/true); }

	void ResolveFromClient(ri_extension_prompt_decision decision) {
		request_id_ = 0;
		switch (decision) {
		case RI_EXTENSION_PROMPT_ACCEPT:
			OnDialogClosed(CLOSE_ACTION_UNINSTALL);
			break;
		case RI_EXTENSION_PROMPT_ACCEPT_WITH_OPTION:
			OnDialogClosed(ShouldShowCheckbox() ? CLOSE_ACTION_UNINSTALL_AND_CHECKBOX_CHECKED
												: CLOSE_ACTION_UNINSTALL);
			break;
		case RI_EXTENSION_PROMPT_CANCEL:
		default:
			OnDialogClosed(CLOSE_ACTION_CANCELED);
			break;
		}
	}

	base::WeakPtr<SdkExtensionUninstallDialog> GetSdkWeakPtr() { return sdk_weak_.GetWeakPtr(); }

private:
	void Show() override {
		auto &e = Engine::Get();
		const ri_handle profile_id = e.FindProfileHandle(profile_);
		if (!profile_id || !extension() || !e.callback) {
			OnDialogClosed(CLOSE_ACTION_CANCELED);
			return;
		}

		const uint64_t req_id = e.Next();
		request_id_ = req_id;
		profile_id_ = profile_id;

		PendingExtensionPrompt pending;
		pending.kind = PendingExtensionPrompt::Kind::kUninstall;
		pending.profile_id = profile_id;
		pending.uninstall_dialog = GetSdkWeakPtr();
		PendingPrompts().emplace(req_id, std::move(pending));

		OwnedExtensionPromptData data;
		data.kind = RI_EXTENSION_PROMPT_UNINSTALL;
		data.extension_id = extension()->id();
		data.extension_name = extension()->name();
		data.extension_version = extension()->VersionString();
		data.title = base::UTF16ToUTF8(l10n_util::GetStringFUTF16(
			IDS_EXTENSION_PROMPT_UNINSTALL_TITLE,
			extensions::ui_util::GetFixupExtensionNameForUIDisplay(extension()->name())));
		if (triggering_extension()) {
			data.message = base::UTF16ToUTF8(
				l10n_util::GetStringFUTF16(IDS_EXTENSION_PROMPT_UNINSTALL_TRIGGERED_BY_EXTENSION,
										   extensions::ui_util::GetFixupExtensionNameForUIDisplay(
											   triggering_extension()->name())));
		}
		data.accept_label =
			base::UTF16ToUTF8(l10n_util::GetStringUTF16(IDS_EXTENSION_PROMPT_UNINSTALL_BUTTON));
		data.cancel_label = base::UTF16ToUTF8(l10n_util::GetStringUTF16(IDS_CANCEL));
		data.icon_png = EncodeImageSkiaPNG(icon());
		data.show_checkbox = ShouldShowCheckbox();
		if (data.show_checkbox) {
			data.checkbox_label = base::UTF16ToUTF8(
				triggering_extension()
					? l10n_util::GetStringFUTF16(
						  IDS_EXTENSION_PROMPT_UNINSTALL_REPORT_ABUSE_FROM_EXTENSION,
						  extensions::ui_util::GetFixupExtensionNameForUIDisplay(
							  extension()->name()))
					: l10n_util::GetStringUTF16(IDS_EXTENSION_PROMPT_UNINSTALL_REPORT_ABUSE));
		}

		PendingEvent event{
			RI_EXTENSION_PROMPT_REQUESTED, profile_id, 0, 0, req_id, RI_OK, data.extension_id, {}};
		event.extension_prompt = std::move(data);
		e.Emit(std::move(event));
	}

	void Close() override { CancelIfPending(/*emit_cancelled=*/true); }

	void CancelIfPending(bool emit_cancelled) {
		if (request_id_ == 0)
			return;
		const uint64_t req_id = request_id_;
		const ri_handle prof_id = profile_id_;
		request_id_ = 0;
		const bool erased = PendingPrompts().erase(req_id) > 0;
		if (erased && emit_cancelled && prof_id != 0) {
			Engine::Get().Emit(
				{RI_EXTENSION_PROMPT_CANCELLED, prof_id, 0, 0, req_id, RI_CANCELLED, {}, {}});
		}
	}

	raw_ptr<Profile> profile_ = nullptr;
	ri_handle profile_id_ = 0;
	uint64_t request_id_ = 0;
	base::WeakPtrFactory<SdkExtensionUninstallDialog> sdk_weak_{this};
};

void ResolvePendingPrompt(PendingExtensionPrompt pending, ri_extension_prompt_decision decision) {
	switch (pending.kind) {
	case PendingExtensionPrompt::Kind::kInstall: {
		using Result = extensions::ExtensionInstallPromptClient::Result;
		Result result = Result::USER_CANCELED;
		if (decision == RI_EXTENSION_PROMPT_ACCEPT) {
			const bool withhold =
				pending.install_prompt_data &&
				pending.install_prompt_data->ShouldWithheldPermissionsOnDialogAccept();
			result = withhold ? Result::ACCEPTED_WITH_WITHHELD_PERMISSIONS : Result::ACCEPTED;
			if (pending.install_prompt_data)
				pending.install_prompt_data->OnDialogAccepted();
		} else if (decision == RI_EXTENSION_PROMPT_ACCEPT_WITH_OPTION) {
			result = Result::ACCEPTED;
			if (pending.install_prompt_data)
				pending.install_prompt_data->OnDialogAccepted();
		} else {
			if (pending.install_prompt_data)
				pending.install_prompt_data->OnDialogCanceled();
		}
		// Release InstallPromptData before running the callback, which may tear
		// down the installer and extension state.
		pending.install_prompt_data.reset();
		if (pending.install_callback) {
			std::move(pending.install_callback)
				.Run(extensions::ExtensionInstallPromptClient::DoneCallbackPayload(result));
		}
		break;
	}
	case PendingExtensionPrompt::Kind::kUninstall: {
		if (pending.uninstall_dialog)
			pending.uninstall_dialog->ResolveFromClient(decision);
		break;
	}
	case PendingExtensionPrompt::Kind::kBlocked: {
		if (pending.blocked_done_callback)
			std::move(pending.blocked_done_callback).Run();
		break;
	}
	case PendingExtensionPrompt::Kind::kFriction: {
		if (pending.friction_callback)
			std::move(pending.friction_callback).Run(decision != RI_EXTENSION_PROMPT_CANCEL);
		break;
	}
	case PendingExtensionPrompt::Kind::kReloadPage: {
		if ((decision == RI_EXTENSION_PROMPT_ACCEPT ||
			 decision == RI_EXTENSION_PROMPT_ACCEPT_WITH_OPTION) &&
			pending.reload_accept_callback) {
			std::move(pending.reload_accept_callback).Run();
		}
		break;
	}
	}
}

SdkBrowserHost *ResolveBrowserHostForNavigate(NavigateParams *params, ri_handle profile_id) {
	auto &e = Engine::Get();
	if (params && params->browser && SdkBrowserHost::IsInstance(params->browser)) {
		return static_cast<SdkBrowserHost *>(params->browser.get());
	}
	return e.FindActiveOrDefaultBrowserHost(profile_id);
}

content::NavigationController::LoadURLParams BuildLoadURLParams(const NavigateParams &params) {
	content::NavigationController::LoadURLParams load(params.url);
	load.source_site_instance = params.source_site_instance;
	load.initiator_origin = params.initiator_origin;
	load.referrer = params.referrer;
	load.transition_type = params.transition;
	load.extra_headers = params.extra_headers;
	load.post_data = params.post_data;
	load.has_user_gesture = params.user_gesture;
	load.is_renderer_initiated = params.is_renderer_initiated;
	return load;
}

} // namespace

bool HasPendingExtensionPrompt(uint64_t request_id) {
	return PendingPrompts().contains(request_id);
}

void CancelAllPendingExtensionPrompts() {
	std::map<uint64_t, PendingExtensionPrompt> stale;
	stale.swap(PendingPrompts());
	for (auto &[_, pending] : stale) {
		ResolvePendingPrompt(std::move(pending), RI_EXTENSION_PROMPT_CANCEL);
	}
}

void CancelPendingExtensionPromptsMatching(
	const std::function<bool(const PendingExtensionPrompt &)> &predicate) {
	auto &prompts = PendingPrompts();
	std::vector<std::pair<uint64_t, PendingExtensionPrompt>> to_cancel;
	for (auto it = prompts.begin(); it != prompts.end();) {
		if (predicate(it->second)) {
			to_cancel.emplace_back(it->first, std::move(it->second));
			it = prompts.erase(it);
		} else {
			++it;
		}
	}
	auto &e = Engine::Get();
	for (auto &[req_id, pending] : to_cancel) {
		if (pending.profile_id != 0) {
			e.Emit({RI_EXTENSION_PROMPT_CANCELLED,
					pending.profile_id,
					pending.tab_id,
					0,
					req_id,
					RI_CANCELLED,
					{},
					{}});
		}
		ResolvePendingPrompt(std::move(pending), RI_EXTENSION_PROMPT_CANCEL);
	}
}

void CancelPendingExtensionPromptsForProfile(ri_handle profile_id) {
	if (profile_id == 0)
		return;
	CancelPendingExtensionPromptsMatching(
		[profile_id](const PendingExtensionPrompt &p) { return p.profile_id == profile_id; });
}

void CancelPendingExtensionPromptsForTab(ri_handle tab_id) {
	if (tab_id == 0)
		return;
	CancelPendingExtensionPromptsMatching(
		[tab_id](const PendingExtensionPrompt &p) { return p.tab_id == tab_id; });
}

void CancelReloadPagePromptsForTab(ri_handle tab_id) {
	if (tab_id == 0)
		return;
	CancelPendingExtensionPromptsMatching([tab_id](const PendingExtensionPrompt &p) {
		return p.kind == PendingExtensionPrompt::Kind::kReloadPage && p.tab_id == tab_id;
	});
}

ri_status ExtensionRespondPrompt(uint64_t request_id, ri_extension_prompt_decision decision) {
	if (auto status = Engine::UI(); status != RI_OK)
		return status;
	switch (decision) {
	case RI_EXTENSION_PROMPT_CANCEL:
	case RI_EXTENSION_PROMPT_ACCEPT:
	case RI_EXTENSION_PROMPT_ACCEPT_WITH_OPTION:
		break;
	default:
		return RI_INVALID_ARGUMENT;
	}
	auto &prompts = PendingPrompts();
	auto it = prompts.find(request_id);
	if (it == prompts.end())
		return RI_CANCELLED;
	PendingExtensionPrompt pending = std::move(it->second);
	prompts.erase(it);
	ResolvePendingPrompt(std::move(pending), decision);
	return RI_OK;
}

} // namespace riarc::sdk

namespace riarc {

void ShowExtensionInstallDialog(
	std::unique_ptr<ExtensionInstallPromptShowParams> show_params,
	extensions::ExtensionInstallPromptClient::DoneCallback done_callback,
	std::unique_ptr<extensions::InstallPromptData> prompt) {
	auto &e = sdk::Engine::Get();
	Profile *profile = show_params ? show_params->profile() : nullptr;
	const ri_handle profile_id = e.FindProfileHandle(profile);
	if (!profile_id || !prompt || !e.callback) {
		if (prompt)
			prompt->OnDialogCanceled();
		if (done_callback) {
			std::move(done_callback)
				.Run(extensions::ExtensionInstallPromptClient::DoneCallbackPayload(
					extensions::ExtensionInstallPromptClient::Result::USER_CANCELED));
		}
		return;
	}

	content::WebContents *parent_wc = show_params ? show_params->GetParentWebContents() : nullptr;
	sdk::Tab *parent_tab = parent_wc ? e.FindTabByContents(parent_wc) : nullptr;
	const ri_handle tab_id = parent_tab ? parent_tab->id() : 0;

	sdk::OwnedExtensionPromptData data;
	switch (prompt->type()) {
	case extensions::InstallPromptData::RE_ENABLE_PROMPT:
		data.kind = RI_EXTENSION_PROMPT_REENABLE;
		break;
	case extensions::InstallPromptData::PERMISSIONS_PROMPT:
		data.kind = RI_EXTENSION_PROMPT_PERMISSIONS;
		break;
	default:
		data.kind = RI_EXTENSION_PROMPT_INSTALL;
		break;
	}
	if (const extensions::Extension *ext = prompt->extension()) {
		data.extension_id = ext->id();
		data.extension_name = ext->name();
		data.extension_version = ext->VersionString();
	}
	data.title = base::UTF16ToUTF8(prompt->GetDialogTitle());
	data.accept_label = base::UTF16ToUTF8(prompt->GetAcceptButtonLabel());
	data.cancel_label = base::UTF16ToUTF8(prompt->GetAbortButtonLabel());
	data.permissions_heading = base::UTF16ToUTF8(prompt->GetPermissionsHeading());
	const size_t perm_count = prompt->GetPermissionCount();
	data.permission_warnings.reserve(perm_count);
	for (size_t i = 0; i < perm_count; ++i) {
		data.permission_warnings.push_back(base::UTF16ToUTF8(prompt->GetPermission(i)));
	}
	data.icon_png = sdk::EncodeImagePNG(prompt->icon());

	const uint64_t req_id = e.Next();
	sdk::PendingExtensionPrompt pending;
	pending.kind = sdk::PendingExtensionPrompt::Kind::kInstall;
	pending.profile_id = profile_id;
	pending.tab_id = tab_id;
	pending.install_callback = std::move(done_callback);
	pending.install_prompt_data = std::move(prompt);
	sdk::PendingPrompts().emplace(req_id, std::move(pending));

	sdk::PendingEvent event{
		RI_EXTENSION_PROMPT_REQUESTED, profile_id, tab_id, 0, req_id, RI_OK, data.extension_id, {}};
	event.extension_prompt = std::move(data);
	e.Emit(std::move(event));
}

std::unique_ptr<extensions::ExtensionUninstallDialog>
CreateSdkExtensionUninstallDialog(Profile *profile, gfx::NativeWindow parent,
								  extensions::ExtensionUninstallDialog::Delegate *delegate) {
	return std::make_unique<sdk::SdkExtensionUninstallDialog>(profile, parent, delegate);
}

void ShowExtensionInstallBlockedDialog(const std::string &extension_id,
									   const std::string &extension_name,
									   const std::u16string &custom_error_message,
									   const gfx::ImageSkia &icon,
									   content::WebContents *web_contents,
									   base::OnceClosure done_callback) {
	auto &e = sdk::Engine::Get();
	Profile *profile =
		web_contents ? Profile::FromBrowserContext(web_contents->GetBrowserContext()) : nullptr;
	const ri_handle profile_id = e.FindProfileHandle(profile);
	sdk::Tab *tab = web_contents ? e.FindTabByContents(web_contents) : nullptr;
	if (!profile_id || !e.callback) {
		if (done_callback)
			std::move(done_callback).Run();
		return;
	}

	const uint64_t req_id = e.Next();
	sdk::PendingExtensionPrompt pending;
	pending.kind = sdk::PendingExtensionPrompt::Kind::kBlocked;
	pending.profile_id = profile_id;
	pending.tab_id = tab ? tab->id() : 0;
	pending.blocked_done_callback = std::move(done_callback);
	sdk::PendingPrompts().emplace(req_id, std::move(pending));

	sdk::OwnedExtensionPromptData data;
	data.kind = RI_EXTENSION_PROMPT_BLOCKED;
	data.extension_id = extension_id;
	data.extension_name = extension_name;
	data.title = base::UTF16ToUTF8(l10n_util::GetStringFUTF16(
		IDS_EXTENSION_BLOCKED_BY_POLICY_PROMPT_TITLE,
		extensions::ui_util::GetFixupExtensionNameForUIDisplay(extension_name),
		base::UTF8ToUTF16(extension_id)));
	data.message = base::UTF16ToUTF8(custom_error_message);
	data.cancel_label = base::UTF16ToUTF8(l10n_util::GetStringUTF16(IDS_CLOSE));
	data.icon_png = sdk::EncodeImageSkiaPNG(icon);

	sdk::PendingEvent event{RI_EXTENSION_PROMPT_REQUESTED,
							profile_id,
							tab ? tab->id() : 0,
							0,
							req_id,
							RI_OK,
							extension_id,
							{}};
	event.extension_prompt = std::move(data);
	e.Emit(std::move(event));
}

void ShowExtensionInstallFrictionDialog(content::WebContents *web_contents,
										base::OnceCallback<void(bool)> callback) {
	auto &e = sdk::Engine::Get();
	Profile *profile =
		web_contents ? Profile::FromBrowserContext(web_contents->GetBrowserContext()) : nullptr;
	const ri_handle profile_id = e.FindProfileHandle(profile);
	sdk::Tab *tab = web_contents ? e.FindTabByContents(web_contents) : nullptr;
	if (!profile_id || !e.callback) {
		if (callback)
			std::move(callback).Run(false);
		return;
	}

	const uint64_t req_id = e.Next();
	sdk::PendingExtensionPrompt pending;
	pending.kind = sdk::PendingExtensionPrompt::Kind::kFriction;
	pending.profile_id = profile_id;
	pending.tab_id = tab ? tab->id() : 0;
	pending.friction_callback = std::move(callback);
	sdk::PendingPrompts().emplace(req_id, std::move(pending));

	sdk::OwnedExtensionPromptData data;
	data.kind = RI_EXTENSION_PROMPT_FRICTION;
	data.title =
		base::UTF16ToUTF8(l10n_util::GetStringUTF16(IDS_EXTENSION_PROMPT_INSTALL_FRICTION_TITLE));
	data.message = base::UTF16ToUTF8(
		l10n_util::GetStringFUTF16(IDS_EXTENSION_PROMPT_INSTALL_FRICTION_WARNING_TEXT,
								   l10n_util::GetStringUTF16(IDS_LEARN_MORE)));
	data.accept_label = base::UTF16ToUTF8(
		l10n_util::GetStringUTF16(IDS_EXTENSION_PROMPT_INSTALL_FRICTION_CONTINUE_BUTTON));
	data.cancel_label = base::UTF16ToUTF8(l10n_util::GetStringUTF16(IDS_CLOSE));

	sdk::PendingEvent event{
		RI_EXTENSION_PROMPT_REQUESTED, profile_id, tab ? tab->id() : 0, 0, req_id, RI_OK, {}, {}};
	event.extension_prompt = std::move(data);
	e.Emit(std::move(event));
}

void ShowExtensionReloadPageDialog(content::WebContents *web_contents,
								   const std::string &extension_id,
								   const std::string &extension_name, const std::u16string &title,
								   const std::u16string &accept_label, const gfx::Image &icon,
								   base::OnceClosure on_accept) {
	auto &e = sdk::Engine::Get();
	Profile *profile =
		web_contents ? Profile::FromBrowserContext(web_contents->GetBrowserContext()) : nullptr;
	const ri_handle profile_id = e.FindProfileHandle(profile);
	sdk::Tab *tab = web_contents ? e.FindTabByContents(web_contents) : nullptr;
	if (!profile_id || !tab || !e.callback) {
		return;
	}

	// Cancel any superseded reload prompt on this tab so duplicate prompts never stack.
	sdk::CancelReloadPagePromptsForTab(tab->id());

	const uint64_t req_id = e.Next();
	sdk::PendingExtensionPrompt pending;
	pending.kind = sdk::PendingExtensionPrompt::Kind::kReloadPage;
	pending.profile_id = profile_id;
	pending.tab_id = tab->id();
	pending.reload_accept_callback = std::move(on_accept);
	sdk::PendingPrompts().emplace(req_id, std::move(pending));

	sdk::OwnedExtensionPromptData data;
	data.kind = RI_EXTENSION_PROMPT_RELOAD_PAGE;
	data.extension_id = extension_id;
	data.extension_name = extension_name;
	data.title = base::UTF16ToUTF8(title);
	data.accept_label = base::UTF16ToUTF8(accept_label);
	data.cancel_label = base::UTF16ToUTF8(l10n_util::GetStringUTF16(IDS_CANCEL));
	data.icon_png = sdk::EncodeImagePNG(icon);

	sdk::PendingEvent event{
		RI_EXTENSION_PROMPT_REQUESTED,		 profile_id, tab->id(), 0, req_id, RI_OK, extension_id,
		web_contents->GetVisibleURL().spec()};
	event.extension_prompt = std::move(data);
	e.Emit(std::move(event));
}

void CancelExtensionReloadPageDialog(content::WebContents *web_contents) {
	if (!web_contents)
		return;
	if (sdk::Tab *tab = sdk::Engine::Get().FindTabByContents(web_contents)) {
		sdk::CancelReloadPagePromptsForTab(tab->id());
	}
}

void OnExtensionInstallSuccess(Profile *profile,
							   scoped_refptr<const extensions::Extension> extension,
							   const SkBitmap *icon) {
	auto &e = sdk::Engine::Get();
	const ri_handle profile_id = e.FindProfileHandle(profile);
	if (!profile_id || !extension)
		return;
	sdk::PendingEvent event{RI_EXTENSION_INSTALL_COMPLETED,
							profile_id,
							0,
							0,
							0,
							RI_OK,
							extension->id(),
							extension->name()};
	event.favicon_png = sdk::EncodeSkBitmapPNG(icon);
	e.Emit(std::move(event));
}

void OnExtensionInstallFailure(Profile *profile, const extensions::CrxInstallError &error) {
	auto &e = sdk::Engine::Get();
	const ri_handle profile_id = e.FindProfileHandle(profile);
	if (!profile_id)
		return;
	e.Emit({RI_EXTENSION_INSTALL_FAILED,
			profile_id,
			0,
			0,
			0,
			RI_FAILED,
			base::UTF16ToUTF8(error.message()),
			{}});
}

base::WeakPtr<content::NavigationHandle> HandleSdkNavigate(NavigateParams *params) {
	if (!params)
		return nullptr;
	Profile *profile =
		params->browser ? params->browser->GetProfile() : params->initiating_profile.get();
	auto &e = sdk::Engine::Get();
	const ri_handle profile_id = e.FindProfileHandle(profile);
	if (!profile_id)
		return nullptr;

	sdk::SdkBrowserHost *target_host = sdk::ResolveBrowserHostForNavigate(params, profile_id);
	if (!target_host)
		return nullptr;

	if (params->disposition == WindowOpenDisposition::SINGLETON_TAB ||
		params->disposition == WindowOpenDisposition::SWITCH_TO_TAB) {
		sdk::SdkBrowserHost *matched_host = nullptr;
		tabs::TabInterface *matched_tab = nullptr;
		if (params->switch_to_singleton_tab) {
			if (sdk::Tab *existing = e.FindTabByContents(params->switch_to_singleton_tab);
				existing && existing->profile() == profile_id && existing->tab_interface()) {
				matched_tab = existing->tab_interface();
				matched_host = existing->tab_interface()->browser_host();
				if (!matched_host)
					matched_host = target_host;
			}
		}
		if (!matched_tab) {
			int singleton_index = GetIndexOfExistingTabMatchingURL(target_host, *params);
			if (singleton_index >= 0) {
				matched_host = target_host;
				matched_tab = target_host->tab_list()->GetTab(singleton_index);
			} else {
				auto [existing_browser, idx] = GetIndexAndBrowserOfMatchingTab(profile, *params);
				if (existing_browser && idx >= 0 &&
					sdk::SdkBrowserHost::IsInstance(existing_browser)) {
					matched_host = static_cast<sdk::SdkBrowserHost *>(existing_browser);
					matched_tab = matched_host->tab_list()->GetTab(idx);
				}
			}
		}
		if (matched_host && matched_tab && matched_tab->GetContents()) {
			content::WebContents *existing_wc = matched_tab->GetContents();
			matched_host->tab_list()->ActivateTab(matched_tab->GetHandle());
			params->browser = matched_host;
			params->navigated_or_inserted_contents = existing_wc;
			if (existing_wc->IsCrashed()) {
				existing_wc->GetController().Reload(content::ReloadType::NORMAL, true);
				return nullptr;
			}
			if (params->path_behavior == NavigateParams::IGNORE_AND_NAVIGATE &&
				params->url.is_valid() && existing_wc->GetURL() != params->url) {
				return existing_wc->GetController().LoadURLWithParams(
					sdk::BuildLoadURLParams(*params));
			}
			return nullptr;
		}
	}

	if (params->disposition == WindowOpenDisposition::CURRENT_TAB) {
		content::WebContents *target_wc = params->source_contents;
		if (!target_wc) {
			if (tabs::TabInterface *active = target_host->GetActiveTabInterface())
				target_wc = active->GetContents();
		}
		if (target_wc) {
			params->browser = target_host;
			params->navigated_or_inserted_contents = target_wc;
			if (params->url.is_valid()) {
				return target_wc->GetController().LoadURLWithParams(
					sdk::BuildLoadURLParams(*params));
			}
			return nullptr;
		}
	}

	sdk::Tab *opener =
		params->source_contents ? e.FindTabByContents(params->source_contents) : nullptr;
	const bool had_existing_contents = params->contents_to_insert != nullptr;
	const GURL target_url = params->url.is_valid() ? params->url : GURL("about:blank");
	sdk::Tab *new_tab =
		sdk::AdoptExternalTab(profile_id, std::move(params->contents_to_insert), target_url,
							  params->disposition, opener ? opener->id() : 0, target_host);
	if (!new_tab || !new_tab->contents())
		return nullptr;

	params->browser = target_host;
	params->navigated_or_inserted_contents = new_tab->contents();
	if (!had_existing_contents && params->url.is_valid()) {
		return new_tab->contents()->GetController().LoadURLWithParams(
			sdk::BuildLoadURLParams(*params));
	}
	return nullptr;
}

BrowserWindowInterface *HandleSdkCreateWindow(Profile *profile, const std::vector<GURL> &urls,
											  bool is_popup) {
	auto &e = sdk::Engine::Get();
	const ri_handle profile_id = e.FindProfileHandle(profile);
	if (!profile_id)
		return nullptr;
	sdk::SdkBrowserHost *target_host = e.FindActiveOrDefaultBrowserHost(profile_id);
	if (!target_host)
		return nullptr;

	const WindowOpenDisposition disposition =
		is_popup ? WindowOpenDisposition::NEW_POPUP : WindowOpenDisposition::NEW_WINDOW;
	const std::vector<GURL> effective_urls =
		urls.empty() ? std::vector<GURL>{GURL(url::kAboutBlankURL)} : urls;
	sdk::Tab *first_tab = nullptr;
	for (const GURL &url : effective_urls) {
		const GURL target_url = url.is_valid() ? url : GURL(url::kAboutBlankURL);
		sdk::Tab *tab = sdk::AdoptExternalTab(profile_id, nullptr, target_url, disposition,
											  /*opener_tab=*/0, target_host);
		if (!first_tab)
			first_tab = tab;
		if (tab && tab->contents() && target_url.is_valid()) {
			tab->contents()->GetController().LoadURL(target_url, content::Referrer(),
													 ui::PAGE_TRANSITION_LINK, {});
		}
	}
	if (first_tab && first_tab->tab_interface()) {
		target_host->tab_list()->ActivateTab(first_tab->tab_interface()->GetHandle());
	}
	return target_host;
}

void HandleSdkOpenDevToolsForWebContents(content::WebContents *inspected_web_contents,
										 Profile *profile) {
	if (!inspected_web_contents)
		return;
	if (sdk::Tab *tab = sdk::Engine::Get().FindTabByContents(inspected_web_contents)) {
		tab->ShowDevTools(/*detached=*/false);
		return;
	}
	Profile *resolved_profile =
		profile ? profile
				: Profile::FromBrowserContext(inspected_web_contents->GetBrowserContext());
	if (!resolved_profile)
		return;
	auto agent = content::DevToolsAgentHost::GetOrCreateForTab(inspected_web_contents);
	if (!agent)
		return;
	sdk::OpenDevToolsTabForAgentHost(resolved_profile, std::move(agent), /*is_worker=*/false);
}

void HandleSdkOpenDevToolsForAgentHost(Profile *profile,
									   scoped_refptr<content::DevToolsAgentHost> agent_host) {
	if (!agent_host)
		return;
	Profile *resolved_profile =
		profile ? profile : Profile::FromBrowserContext(agent_host->GetBrowserContext());
	if (!resolved_profile)
		return;
	const std::string type = agent_host->GetType();
	const bool is_worker = type == content::DevToolsAgentHost::kTypeServiceWorker ||
						   type == content::DevToolsAgentHost::kTypeSharedWorker;
	sdk::OpenDevToolsTabForAgentHost(resolved_profile, std::move(agent_host), is_worker);
}

} // namespace riarc
