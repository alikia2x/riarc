#ifndef RIARC_SDK_CHROMIUM_RI_PLATFORM_H_
#define RIARC_SDK_CHROMIUM_RI_PLATFORM_H_

#include <cstddef>
#include <cstdint>
#include <memory>
#include <string>
#include <vector>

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

struct NativeWindowMetrics {
	int x = 0;
	int y = 0;
	int width = 1280;
	int height = 800;
	bool is_visible = false;
	bool is_active = false;
	bool is_minimized = false;
	bool is_maximized = false;
	bool is_fullscreen = false;
};

class WeakNativeWindow {
public:
	explicit WeakNativeWindow(void *native_window);
	~WeakNativeWindow();
	WeakNativeWindow(const WeakNativeWindow &) = delete;
	WeakNativeWindow &operator=(const WeakNativeWindow &) = delete;

	bool QueryMetrics(NativeWindowMetrics *out) const;

private:
	struct Impl;
	std::unique_ptr<Impl> impl_;
};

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
void WriteClipboardImage(const std::vector<uint8_t> &png_bytes);
bool CanLookUpSelection(content::RenderFrameHost *rfh);
void LookUpSelection(content::RenderFrameHost *rfh);
bool HandleUnhandledKeyboardEvent(content::WebContents *contents,
								  const input::NativeWebKeyboardEvent &event);
void ShowCertificateViewer(content::WebContents *contents, net::X509Certificate *cert);
void ShowDevToolsContextMenu(content::WebContents *contents,
							 const content::ContextMenuParams &params);
std::vector<uint8_t> DecodeImageBytesToPNG(const uint8_t *bytes, size_t size, int max_dimension);
int RunEngineMain(int argc, const char *const *argv);

} // namespace riarc::platform

#endif // RIARC_SDK_CHROMIUM_RI_PLATFORM_H_
