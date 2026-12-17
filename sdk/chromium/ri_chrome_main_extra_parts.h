#ifndef RIARC_CHROME_MAIN_EXTRA_PARTS_H_
#define RIARC_CHROME_MAIN_EXTRA_PARTS_H_
#include <memory>
namespace content {
class NavigationThrottleRegistry;
class WebContents;
} // namespace content
class BrowserWindowInterface;
class ChromeBrowserMainExtraParts;
struct ri_engine_config;
namespace riarc {
std::unique_ptr<ChromeBrowserMainExtraParts> CreateBrowserMainExtraParts();
bool IsSDKMode();
bool IsSDKWebContents(content::WebContents *contents);
bool IsSDKBrowserWindow(const BrowserWindowInterface *browser);
void MaybeAddSDKNavigationThrottles(content::NavigationThrottleRegistry &registry);
void ShutdownSDK();
void ReleaseAppKeepAlive();

/* Set before the browser starts; consumed once at PostBrowserStart. */
void SetForwardEngineConfig(const ri_engine_config *config);
const ri_engine_config *ForwardEngineConfig();
} // namespace riarc
#endif
