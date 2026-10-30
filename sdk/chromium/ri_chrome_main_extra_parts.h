#ifndef RIARC_CHROME_MAIN_EXTRA_PARTS_H_
#define RIARC_CHROME_MAIN_EXTRA_PARTS_H_
#include <memory>
namespace content {
class WebContents;
}
class ChromeBrowserMainExtraParts;
namespace riarc {
std::unique_ptr<ChromeBrowserMainExtraParts> CreateBrowserMainExtraParts();
bool IsSDKWebContents(content::WebContents *contents);
void ShutdownSDK();
void ReleaseAppKeepAlive();
} // namespace riarc
#endif
