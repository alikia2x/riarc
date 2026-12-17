#ifndef RIARC_CHROME_MAIN_EXTRA_PARTS_H_
#define RIARC_CHROME_MAIN_EXTRA_PARTS_H_
#include "base/memory/scoped_refptr.h"
#include "base/memory/weak_ptr.h"
#include <memory>
#include <vector>
namespace content {
class DevToolsAgentHost;
class NavigationHandle;
class NavigationThrottleRegistry;
class WebContents;
} // namespace content
class BrowserWindowInterface;
class ChromeBrowserMainExtraParts;
class GURL;
class Profile;
struct NavigateParams;
struct ri_engine_config;
namespace riarc {
std::unique_ptr<ChromeBrowserMainExtraParts> CreateBrowserMainExtraParts();
bool IsSDKMode();
bool IsSDKWebContents(content::WebContents *contents);
bool IsSDKBrowserWindow(const BrowserWindowInterface *browser);
void MaybeAddSDKNavigationThrottles(content::NavigationThrottleRegistry &registry);
base::WeakPtr<content::NavigationHandle> HandleSdkNavigate(NavigateParams *params);
BrowserWindowInterface *HandleSdkCreateWindow(Profile *profile, const std::vector<GURL> &urls,
											  bool is_popup);
void HandleSdkOpenDevToolsForWebContents(content::WebContents *inspected_web_contents,
										 Profile *profile);
void HandleSdkOpenDevToolsForAgentHost(Profile *profile,
									   scoped_refptr<content::DevToolsAgentHost> agent_host);
void ShutdownSDK();
void ReleaseAppKeepAlive();

/* Set before the browser starts; consumed once at PostBrowserStart. */
void SetForwardEngineConfig(const ri_engine_config *config);
const ri_engine_config *ForwardEngineConfig();
} // namespace riarc
#endif
