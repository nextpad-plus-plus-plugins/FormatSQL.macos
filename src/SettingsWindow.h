#pragma once
#include <string>
#include "engine/settings_core.h"

// The Settings window (upstream's IDD_SETTINGS dialog and its nine pages),
// modal. Edits `settings` in place and returns true when the user pressed
// Save; on Cancel `settings` is left as it was. Profiles live in
// `profilesDir` as <name>.json.
bool fsql_show_settings_window(FormatSettings& settings, const std::string& profilesDir);
