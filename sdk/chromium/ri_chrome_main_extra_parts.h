#ifndef RIARC_CHROME_MAIN_EXTRA_PARTS_H_
#define RIARC_CHROME_MAIN_EXTRA_PARTS_H_
#include <memory>
namespace content {
class WebContents;
}
class ChromeBrowserMainExtraParts;
struct ri_engine_config;
namespace riarc {
std::unique_ptr<ChromeBrowserMainExtraParts> CreateBrowserMainExtraParts();
bool IsSDKWebContents(content::WebContents *contents);
void ShutdownSDK();
void ReleaseAppKeepAlive();

/* Set before the browser starts; consumed once at PostBrowserStart. */
void SetForwardEngineConfig(const ri_engine_config *config);
const ri_engine_config *ForwardEngineConfig();
} // namespace riarc
#endif
