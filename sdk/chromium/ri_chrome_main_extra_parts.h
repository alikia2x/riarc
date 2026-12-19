#ifndef RIARC_CHROME_MAIN_EXTRA_PARTS_H_
#define RIARC_CHROME_MAIN_EXTRA_PARTS_H_
#include "base/functional/callback_forward.h"
#include "base/memory/scoped_refptr.h"
#include "base/memory/weak_ptr.h"
#include <memory>
#include <optional>
#include <vector>
namespace content {
class BrowserContext;
class DevToolsAgentHost;
class LoginDelegate;
class NavigationHandle;
class NavigationThrottleRegistry;
class WebContents;
} // namespace content
namespace net {
class AuthChallengeInfo;
class AuthCredentials;
} // namespace net
class BrowserWindowInterface;
class ChromeBrowserMainExtraParts;
class GURL;
class PasswordsModelDelegate;
class Profile;
struct NavigateParams;
struct ri_engine_config;
namespace riarc {
std::unique_ptr<ChromeBrowserMainExtraParts> CreateBrowserMainExtraParts();
bool IsSDKMode();
bool IsSDKWebContents(content::WebContents *contents);
bool IsSDKBrowserWindow(const BrowserWindowInterface *browser);
void MaybeAddSDKNavigationThrottles(content::NavigationThrottleRegistry &registry);
std::unique_ptr<content::LoginDelegate> CreateSDKLoginDelegate(
	const net::AuthChallengeInfo &auth_info, content::WebContents *web_contents,
	content::BrowserContext *browser_context, const GURL &url,
	base::OnceCallback<void(const std::optional<net::AuthCredentials> &)> auth_required_callback);
bool ShowSDKPasswordPrompt(content::WebContents *web_contents,
						   base::WeakPtr<PasswordsModelDelegate> delegate, bool user_action);
void HideSDKPasswordPrompt(content::WebContents *web_contents);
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
