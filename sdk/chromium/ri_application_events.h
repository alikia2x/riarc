#ifndef RIARC_APPLICATION_EVENTS_H_
#define RIARC_APPLICATION_EVENTS_H_

#include "chrome/browser/ui/startup/startup_tab.h"
#include "riarc/sdk/include/riarc.h"
#include <string>

#ifdef __OBJC__
@class NSMenu;
#endif

namespace base {
class CommandLine;
class FilePath;
} // namespace base

namespace riarc {
// Internal browser/UI-thread seams. False leaves stock Chrome unchanged.
bool IsSDKMode();
void SetApplicationEventsActive(bool active);
void SetApplicationDockMenuCallback(ri_dock_menu_callback callback, void *context);
#ifdef __OBJC__
NSMenu *BuildApplicationDockMenu();
#endif
bool HandleApplicationCommand(int command_id);
bool HandleApplicationReopen();
bool HandleApplicationOpenTabs(const StartupTabs &tabs);
bool HandleApplicationSingletonCommand(const base::CommandLine &command_line,
									   const base::FilePath &current_directory);
// Initial launch intents wait for the first client callback. Once a callback
// has been removed, requests arriving without a callback are discarded.
void ApplicationEventCallbackChanged(bool ready);
void EmitApplicationEvent(ri_event_type type, std::string url);
void StartApplicationWindowDiagnostics();
void StopApplicationWindowDiagnostics();
} // namespace riarc
#endif
