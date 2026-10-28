#ifndef RIARC_CHROME_MAIN_EXTRA_PARTS_H_
#define RIARC_CHROME_MAIN_EXTRA_PARTS_H_
#include <memory>
class ChromeBrowserMainExtraParts;
namespace riarc {
std::unique_ptr<ChromeBrowserMainExtraParts> CreateBrowserMainExtraParts();
void ShutdownSDK();
void ReleaseAppKeepAlive();
}  // namespace riarc
#endif
