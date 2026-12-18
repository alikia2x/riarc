#ifndef RIARC_SDK_CHROMIUM_RI_EXTENSIONS_H_
#define RIARC_SDK_CHROMIUM_RI_EXTENSIONS_H_

#include "base/functional/callback.h"
#include "base/memory/scoped_refptr.h"
#include "chrome/browser/extensions/extension_uninstall_dialog.h"
#include "extensions/browser/extension_install_prompt_client.h"
#include "ui/gfx/native_ui_types.h"
#include <memory>
#include <string>

class BrowserWindowInterface;
class Profile;
class SkBitmap;
class ExtensionInstallPromptShowParams;

namespace content {
class WebContents;
} // namespace content

namespace gfx {
class Image;
class ImageSkia;
} // namespace gfx

namespace extensions {
class CrxInstallError;
class Extension;
class ExtensionHost;
class InstallPromptData;
} // namespace extensions

namespace riarc {

// Interception hooks called from minimal Chromium extension patches when IsSDKMode() is true.
void ShowExtensionInstallDialog(
	std::unique_ptr<ExtensionInstallPromptShowParams> show_params,
	extensions::ExtensionInstallPromptClient::DoneCallback done_callback,
	std::unique_ptr<extensions::InstallPromptData> prompt);

std::unique_ptr<extensions::ExtensionUninstallDialog>
CreateSdkExtensionUninstallDialog(Profile *profile, gfx::NativeWindow parent,
								  extensions::ExtensionUninstallDialog::Delegate *delegate);

void ShowExtensionInstallBlockedDialog(const std::string &extension_id,
									   const std::string &extension_name,
									   const std::u16string &custom_error_message,
									   const gfx::ImageSkia &icon,
									   content::WebContents *web_contents,
									   base::OnceClosure done_callback);

void ShowExtensionInstallFrictionDialog(content::WebContents *web_contents,
										base::OnceCallback<void(bool)> callback);

void ShowExtensionReloadPageDialog(content::WebContents *web_contents,
								   const std::string &extension_id,
								   const std::string &extension_name, const std::u16string &title,
								   const std::u16string &accept_label, const gfx::Image &icon,
								   base::OnceClosure on_accept);

void CancelExtensionReloadPageDialog(content::WebContents *web_contents);

void OnExtensionInstallSuccess(Profile *profile,
							   scoped_refptr<const extensions::Extension> extension,
							   const SkBitmap *icon);

void OnExtensionInstallFailure(Profile *profile, const extensions::CrxInstallError &error);

bool OpenExtensionPopupForAPI(BrowserWindowInterface &browser,
							  const extensions::Extension &extension, std::string *error,
							  base::OnceCallback<void(extensions::ExtensionHost *)> callback);

} // namespace riarc

#endif // RIARC_SDK_CHROMIUM_RI_EXTENSIONS_H_
