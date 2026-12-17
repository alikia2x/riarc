#include "riarc/sdk/chromium/ri_application_events.h"
#include "riarc/sdk/chromium/ri_chrome_main_extra_parts.h"
#include "riarc/sdk/chromium/ri_platform.h"

#import <AppKit/AppKit.h>

#include "base/command_line.h"
#include "base/files/file_path.h"
#include "base/functional/bind.h"
#include "base/logging.h"
#include "base/no_destructor.h"
#include "base/scoped_observation.h"
#include "base/task/thread_pool.h"
#include "chrome/app/chrome_command_ids.h"
#include "chrome/browser/ui/browser_window/public/browser_collection_observer.h"
#include "chrome/browser/ui/browser_window/public/global_browser_collection.h"
#include "chrome/browser/ui/startup/google_chrome_scheme_util.h"
#include "chrome/browser/ui/startup/url_util.h"
#include "components/url_formatter/url_fixer.h"
#include <deque>
#include <utility>
#include <vector>

namespace riarc {
namespace {
struct ApplicationIntent {
	ri_event_type type;
	std::string url;
};
class ApplicationEvents final : public BrowserCollectionObserver {
public:
	void Queue(ri_event_type type, std::string url = {}) {
		if (callback_ready) {
			EmitApplicationEvent(type, std::move(url));
		} else if (buffer_initial_launch) {
			// OS launch requests can arrive before the client is loaded.
			pending.push_back({type, std::move(url)});
		}
	}
	size_t CountStockChromeWindows() const {
		size_t count = 0;
		GlobalBrowserCollection::GetInstance()->ForEach([&count](BrowserWindowInterface *browser) {
			if (!IsSDKBrowserWindow(browser))
				++count;
			return true;
		});
		return count;
	}
	void LogWindows(const char *phase) {
		const size_t current = CountStockChromeWindows();
		if (current > peak_windows)
			peak_windows = current;
		LOG(INFO) << "RIARC_HOST_BROWSER_COUNT phase=" << phase << " count=" << current
				  << " peak=" << peak_windows << " created=" << created_windows;
	}
	void OnBrowserCreated(BrowserWindowInterface *browser) override {
		if (IsSDKBrowserWindow(browser))
			return;
		++created_windows;
		LogWindows("added");
	}
	void OnBrowserClosed(BrowserWindowInterface *browser) override {
		if (IsSDKBrowserWindow(browser))
			return;
		LogWindows("closed");
	}
	bool active = false;
	bool callback_ready = false;
	bool buffer_initial_launch = false;
	uint64_t intent_generation = 0;
	std::deque<ApplicationIntent> pending;
	ri_dock_menu_callback dock_menu_callback = nullptr;
	raw_ptr<void> dock_menu_context = nullptr;
	size_t peak_windows = 0;
	size_t created_windows = 0;
	base::ScopedObservation<GlobalBrowserCollection, BrowserCollectionObserver> observation{this};
};
ApplicationEvents &Events() {
	static base::NoDestructor<ApplicationEvents> events;
	return *events;
}
std::vector<std::string> ParseSingletonURLs(base::CommandLine::StringVector arguments,
											const base::FilePath &current_directory) {
	std::vector<std::string> urls;
	for (const auto &argument : arguments) {
		base::FilePath::StringViewType value(argument);
		if (value.starts_with("? "))
			continue;
		const bool stripped = startup::StripGoogleChromeScheme(value);
		if (value.empty())
			continue;
		const base::FilePath path(value);
		GURL url(path.MaybeAsASCII());
		if (!url.is_valid() || url.SchemeIsFile())
			url = url_formatter::FixupRelativeFile(current_directory, path);
		if (stripped ? startup::ValidateLaunchUrlWebSafe(url)
					 : startup::ValidateLaunchUrlWebUnsafe(url))
			urls.push_back(url.spec());
	}
	return urls;
}
} // namespace

bool IsSDKMode() {
	return Events().active;
}
void SetApplicationEventsActive(bool active) {
	auto &events = Events();
	events.active = active;
	++events.intent_generation;
	events.callback_ready = false;
	events.buffer_initial_launch = active;
	events.pending.clear();
	if (!active) {
		events.dock_menu_callback = nullptr;
		events.dock_menu_context = nullptr;
	}
}
void SetApplicationDockMenuCallback(ri_dock_menu_callback callback, void *context) {
	auto &events = Events();
	events.dock_menu_callback = callback;
	events.dock_menu_context = callback ? context : nullptr;
}
NSMenu *BuildApplicationDockMenu() {
	auto &events = Events();
	if (!events.active || !events.dock_menu_callback)
		return nil;
	void *raw_menu = events.dock_menu_callback(events.dock_menu_context.get());
	if (!raw_menu)
		return nil;
	return (__bridge_transfer NSMenu *)raw_menu;
}
bool HandleApplicationCommand(int command_id) {
	auto &events = Events();
	if (!events.active || command_id == IDC_EXIT)
		return false;
	if (command_id == IDC_NEW_TAB)
		events.Queue(RI_NEW_TAB_REQUESTED);
	else if (command_id == IDC_NEW_WINDOW)
		events.Queue(RI_NEW_WINDOW_REQUESTED);
	// Other Chrome product commands must not create windows or select a Chrome
	// profile behind the independent client's back. Its own AppKit menu targets
	// client objects; this seam only consumes AppController's Chrome commands.
	return true;
}
bool HandleApplicationReopen() {
	if (!Events().active)
		return false;
	Events().Queue(RI_APP_REOPEN_REQUESTED);
	return true;
}
bool HandleApplicationOpenTabs(const StartupTabs &tabs) {
	if (!Events().active)
		return false;
	for (const auto &tab : tabs) {
		if (tab.url.is_valid())
			Events().Queue(RI_OPEN_URL_REQUESTED, tab.url.spec());
	}
	return true;
}
bool HandleApplicationSingletonCommand(const base::CommandLine &command_line,
									   const base::FilePath &current_directory) {
	if (!Events().active)
		return false;
	bool delivered = false;
	if (command_line.HasSwitch("new-window")) {
		Events().Queue(RI_NEW_WINDOW_REQUESTED);
		delivered = true;
	}
	// URL/file fixup may touch the filesystem. Normalize on a worker instead of
	// adding a privileged ScopedAllowBlocking exception to the AppKit UI thread.
	// Search terms prefixed with "? " need Chrome's Profile/search provider and
	// are intentionally not interpreted by this URL-only seam.
	if (command_line.GetArgs().empty()) {
		if (!delivered)
			Events().Queue(RI_APP_REOPEN_REQUESTED);
	} else {
		base::ThreadPool::PostTaskAndReplyWithResult(
			FROM_HERE, {base::MayBlock(), base::TaskPriority::USER_VISIBLE},
			base::BindOnce(ParseSingletonURLs, command_line.GetArgs(), current_directory),
			base::BindOnce(
				[](uint64_t generation, bool delivered, std::vector<std::string> urls) {
					auto &events = Events();
					if (!events.active || generation != events.intent_generation)
						return;
					for (auto &url : urls)
						events.Queue(RI_OPEN_URL_REQUESTED, std::move(url));
					if (!delivered && urls.empty())
						events.Queue(RI_APP_REOPEN_REQUESTED);
				},
				Events().intent_generation, delivered));
	}
	return true;
}
void ApplicationEventCallbackChanged(bool ready) {
	auto &events = Events();
	events.callback_ready = ready && events.active;
	if (!events.callback_ready) {
		++events.intent_generation;
		events.buffer_initial_launch = false;
		events.pending.clear();
		return;
	}
	events.buffer_initial_launch = false;
	auto pending = std::move(events.pending);
	events.pending.clear();
	for (auto &intent : pending)
		EmitApplicationEvent(intent.type, std::move(intent.url));
}
void StartApplicationWindowDiagnostics() {
	auto &events = Events();
	if (!events.active || events.observation.IsObserving())
		return;
	events.observation.Observe(GlobalBrowserCollection::GetInstance());
	events.LogWindows("start");
}
void StopApplicationWindowDiagnostics() {
	auto &events = Events();
	if (!events.observation.IsObserving())
		return;
	events.LogWindows("stop");
	events.observation.Reset();
}
} // namespace riarc
