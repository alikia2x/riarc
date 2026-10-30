#include "riarc/sdk/chromium/ri_chrome_main_extra_parts.h"
#include "base/check_op.h"
#include "base/command_line.h"
#include "base/files/file_path.h"
#include "base/logging.h"
#include "base/memory/raw_ptr.h"
#include "chrome/browser/chrome_browser_main_extra_parts.h"
#include "components/keep_alive_registry/keep_alive_types.h"
#include "components/keep_alive_registry/scoped_keep_alive.h"
#include "riarc/sdk/chromium/ri_application_events.h"
#include "riarc/sdk/include/riarc.h"
#import <AppKit/AppKit.h>
#include <dlfcn.h>
#include <memory>

namespace riarc {
namespace {
class MainParts;
MainParts *g_main_parts = nullptr;
const ri_engine_config *g_forward_config = nullptr;
class MainParts final : public ChromeBrowserMainExtraParts {
public:
	MainParts() { g_main_parts = this; }
	~MainParts() override {
		if (termination_observer_)
			[[NSNotificationCenter defaultCenter] removeObserver:termination_observer_];
		g_main_parts = nullptr;
	}
	void ReleaseKeepAlive() { keep_alive_.reset(); }
	void PreEarlyInitialization() override {
		auto *command = base::CommandLine::ForCurrentProcess();
		active_ = command->HasSwitch("riarc-client") || g_forward_config != nullptr;
		SetApplicationEventsActive(active_);
		if (!active_)
			return;
		command->AppendSwitch("no-startup-window");
		command->AppendSwitch("no-first-run");
		command->AppendSwitch("no-default-browser-check");
	}
	void PreBrowserStart() override {
		if (active_) {
			StartApplicationWindowDiagnostics();
			keep_alive_ = std::make_unique<ScopedKeepAlive>(KeepAliveOrigin::APP_CONTROLLER,
															KeepAliveRestartOption::DISABLED);
			termination_observer_ = [[NSNotificationCenter defaultCenter]
				addObserverForName:NSApplicationWillTerminateNotification
							object:nil
							 queue:nil
						usingBlock:^(NSNotification *) {
							ReleaseAppKeepAlive();
						}];
		}
	}
	void PostBrowserStart() override {
		if (!active_)
			return;
		auto *api = static_cast<const ri_api_v2 *>(ri_get_api_versioned(RI_API_VERSION_2));
		CHECK(api);
		// A --riarc-client switch selects the host-injected client used by the
		// SDK contract harness; otherwise the embedding executable drives the UI.
		const bool inject = base::CommandLine::ForCurrentProcess()->HasSwitch("riarc-client");
		if (g_forward_config && !inject) {
			forward_ = true;
			g_forward_config->on_engine_ready(g_forward_config->context, api);
			return;
		}
		const auto path =
			base::CommandLine::ForCurrentProcess()->GetSwitchValuePath("riarc-client");
		client_ = dlopen(path.value().c_str(), RTLD_NOW | RTLD_LOCAL);
		CHECK(client_) << "Cannot load Riarc native client: " << dlerror();
		auto start =
			reinterpret_cast<ri_client_start_v2_fn>(dlsym(client_, "riarc_client_start_v2"));
		stop_ = reinterpret_cast<ri_client_stop_fn>(dlsym(client_, "riarc_client_stop"));
		CHECK(start && stop_)
			<< "Riarc client must export riarc_client_start_v2 and riarc_client_stop";
		CHECK_EQ(start(api), 0);
	}
	void PostMainMessageLoopRun() override {
		if (!active_)
			return;
		if (forward_) {
			if (g_forward_config->on_engine_shutdown)
				g_forward_config->on_engine_shutdown(g_forward_config->context);
		} else if (stop_) {
			stop_();
		}
		ShutdownSDK();
		StopApplicationWindowDiagnostics();
		SetApplicationEventsActive(false);
		// Do not dlclose: Objective-C registers classes for process lifetime.
		keep_alive_.reset();
	}

private:
	bool active_ = false;
	bool forward_ = false;
	raw_ptr<void> client_ = nullptr;
	ri_client_stop_fn stop_ = nullptr;
	std::unique_ptr<ScopedKeepAlive> keep_alive_;
	id termination_observer_ = nil;
};
} // namespace
void SetForwardEngineConfig(const ri_engine_config *config) {
	g_forward_config = config;
}
const ri_engine_config *ForwardEngineConfig() {
	return g_forward_config;
}
void ReleaseAppKeepAlive() {
	if (g_main_parts)
		g_main_parts->ReleaseKeepAlive();
}
std::unique_ptr<ChromeBrowserMainExtraParts> CreateBrowserMainExtraParts() {
	return std::make_unique<MainParts>();
}
} // namespace riarc
