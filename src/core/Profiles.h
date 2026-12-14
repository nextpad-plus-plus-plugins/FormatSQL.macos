#pragma once
// Saved settings profiles: the JSON format of upstream src/settings_dialog.cpp,
// so profiles exported on Windows import here and the other way round.
#include <string>
#include "engine/settings_core.h"

namespace fsql {

std::string settings_to_json(const FormatSettings& s);
FormatSettings settings_from_json(const std::string& json);

// A profile is saved as "<name>.json". A name is usable when it is not empty,
// has no '/' or ':' (not allowed in macOS file names), does not start with
// '.', and is at most 200 bytes.
bool valid_profile_name(const std::string& name);

} // namespace fsql
