#ifndef RIARC_APPLICATION_EVENTS_H_
#define RIARC_APPLICATION_EVENTS_H_

#include <string>
#include "chrome/browser/ui/startup/startup_tab.h"
#include "riarc/sdk/include/riarc.h"

namespace base {
class CommandLine;
class FilePath;
}  // namespace base

namespace riarc {
// Internal browser/UI-thread seams. False leaves stock Chrome unchanged.
void SetApplicationEventsActive(bool active);
bool HandleApplicationCommand(int command_id);
bool HandleApplicationReopen();
bool HandleApplicationOpenTabs(const StartupTabs& tabs);
bool HandleApplicationSingletonCommand(const base::CommandLine& command_line,
                                       const base::FilePath& current_directory);
// Initial launch intents wait for the first client callback. Once a callback
// has been removed, requests arriving without a callback are discarded.
void ApplicationEventCallbackChanged(bool ready);
void EmitApplicationEvent(ri_event_type type, std::string url);
void StartApplicationWindowDiagnostics();
void StopApplicationWindowDiagnostics();
}  // namespace riarc
#endif
