#ifndef RIARC_SDK_CHROMIUM_RI_PLATFORM_H_
#define RIARC_SDK_CHROMIUM_RI_PLATFORM_H_

#include <string>

namespace content {
struct ContextMenuParams;
class RenderFrameHost;
class WebContents;
} // namespace content

namespace input {
struct NativeWebKeyboardEvent;
} // namespace input

namespace net {
class X509Certificate;
} // namespace net

namespace riarc::platform {

bool IsMainUIThread();
void AttachWebContentsView(content::WebContents *contents, void *parent_view);
void AttachWebContentsViewBelow(content::WebContents *contents,
								content::WebContents *above_contents);
void DetachWebContentsView(content::WebContents *contents);
void SetWebContentsViewVisible(content::WebContents *contents, bool visible);
bool IsWebContentsViewAttached(content::WebContents *contents);
void *GetWebContentsParentView(content::WebContents *contents);
bool IsWebContentsViewVisible(content::WebContents *contents);
void ResignFocusWebContentsView(content::WebContents *contents);
void WriteClipboardText(const std::string &text);
bool CanLookUpSelection(content::RenderFrameHost *rfh);
void LookUpSelection(content::RenderFrameHost *rfh);
bool HandleUnhandledKeyboardEvent(content::WebContents *contents,
								  const input::NativeWebKeyboardEvent &event);
void ShowCertificateViewer(content::WebContents *contents, net::X509Certificate *cert);
void ShowDevToolsContextMenu(content::WebContents *contents,
							 const content::ContextMenuParams &params);
int RunEngineMain(int argc, const char *const *argv);

} // namespace riarc::platform

#endif // RIARC_SDK_CHROMIUM_RI_PLATFORM_H_
