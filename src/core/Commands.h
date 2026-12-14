#pragma once
// The text commands of the Datamodder SQL Formatter menu, moved out of the
// upstream Windows shell (src/dllmain.cpp) so they are plain C++ that the
// tests can call. Each takes the selection (or the whole document) and
// returns the replacement. Changes from upstream are marked "macOS port".
#include <cstdint>
#include <string>

namespace fsql {

// Number Format
std::string nl_to_en(const std::string& s);           // 1.234,56 -> 1,234.56
std::string en_to_nl(const std::string& s);           // 1,234.56 -> 1.234,56
std::string fr_to_en(const std::string& s);           // 1 234,56 -> 1,234.56
std::string en_to_fr(const std::string& s);           // 1,234.56 -> 1 234,56
std::string remove_thousands(const std::string& s);   // 1,234 / 1.234 -> 1234

// Quotes: every `from` character becomes `to`.
std::string replace_char(const std::string& s, char from, char to);

// Boolean
std::string bool_to_int(const std::string& s);        // TRUE/FALSE -> 1/0
std::string int_to_bool(const std::string& s);        // 1/0 -> TRUE/FALSE

// Change Casing (string literals untouched)
std::string lowercase_all(const std::string& s);
std::string uppercase_all(const std::string& s);

// Comment Style
std::string dash_to_block(const std::string& s);      // -- x   -> /* x */
std::string block_to_dash(const std::string& s);      // /* x */ -> -- x
std::string hash_to_dash(const std::string& s);       // # x    -> -- x
std::string dash_to_hash(const std::string& s);       // -- x   -> # x
std::string strip_comments(const std::string& s);

// Paste List: clipboard values (an Excel column or row) as a SQL list.
// `eol` is the document's line ending, used when `newlines` is set.
std::string paste_list(const std::string& clipboard, const std::string& sep,
                       bool newlines, const std::string& eol);

// Format on Save. The host sends NPPN_FILEBEFORESAVE before writing a file
// (the Windows contract; nppmac-xqf.4 on Nextpad++) and NPPN_FILESAVED after.
// The document is formatted on the first, so the file is written formatted.
// A host that only sends NPPN_FILESAVED gets a fallback: format after the
// save, then save once more. The first NPPN_FILEBEFORESAVE seen turns the
// fallback off for the rest of the session.
class SaveFormatter {
public:
    enum class Action { None, FormatNow, FormatAndResave };

    void setEnabled(bool on) { enabled_ = on; }
    bool enabled() const { return enabled_; }

    // `formattable`: the buffer is the current one and is SQL.
    Action onBeforeSave(intptr_t, bool formattable) {
        hostSendsBeforeSave_ = true;
        if (resaving_ || !enabled_ || !formattable) return Action::None;
        return Action::FormatNow;
    }
    Action onSaved(intptr_t, bool formattable) const {
        if (hostSendsBeforeSave_ || resaving_ || !enabled_ || !formattable) return Action::None;
        return Action::FormatAndResave;
    }
    // Brackets the fallback's own save, so its NPPN_FILESAVED is ignored.
    void beginResave() { resaving_ = true; }
    void endResave() { resaving_ = false; }
    bool hostSendsBeforeSave() const { return hostSendsBeforeSave_; }

private:
    bool enabled_ = false;
    bool resaving_ = false;
    bool hostSendsBeforeSave_ = false;
};

// True for a file the Format on Save option may touch: language SQL, or a
// name ending in .sql (any case).
bool is_sql_file(int langType, const std::string& path);

} // namespace fsql
