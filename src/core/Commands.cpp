// The text commands of upstream src/dllmain.cpp (dm-utils/formatsql 5f67795),
// unchanged unless marked "macOS port".
#include "Commands.h"

#include <cctype>
#include <vector>

#include "engine/formatter.h"   // verbatim_run_len

namespace fsql {

static bool digit(char c) { return std::isdigit((unsigned char)c) != 0; }

// ─── Number format ────────────────────────────────────────────────────────────

// macOS port: upstream swapped every '.' and ',' in the whole document, which
// also rewrote "a, b" and "schema.table". Only a separator between two digits
// is swapped now, the same rule the FR/BE conversions below use.
static std::string swap_number_separators(const std::string& s) {
    std::string out = s;
    for (size_t i = 1; i + 1 < s.size(); ++i) {
        if (!digit(s[i - 1]) || !digit(s[i + 1])) continue;
        if (s[i] == '.') out[i] = ',';
        else if (s[i] == ',') out[i] = '.';
    }
    return out;
}

std::string nl_to_en(const std::string& s) { return swap_number_separators(s); }
std::string en_to_nl(const std::string& s) { return swap_number_separators(s); }

std::string fr_to_en(const std::string& sql) {
    std::string tmp;
    for (size_t i = 0; i < sql.size(); ++i) {
        if (sql[i] == ' ' && i > 0 && i+1 < sql.size() &&
            std::isdigit((unsigned char)sql[i-1]) &&
            std::isdigit((unsigned char)sql[i+1])) continue;
        tmp += sql[i];
    }
    std::string out;
    for (size_t i = 0; i < tmp.size(); ++i) {
        if (tmp[i] == ',' && i > 0 && i+1 < tmp.size() &&
            std::isdigit((unsigned char)tmp[i-1]) &&
            std::isdigit((unsigned char)tmp[i+1]))
            out += '.';
        else
            out += tmp[i];
    }
    return out;
}

std::string en_to_fr(const std::string& sql) {
    std::string tmp;
    for (size_t i = 0; i < sql.size(); ++i) {
        char c = sql[i];
        if (c == ',' && i > 0 && i+3 < sql.size() &&
            std::isdigit((unsigned char)sql[i-1]) &&
            std::isdigit((unsigned char)sql[i+1]) &&
            std::isdigit((unsigned char)sql[i+2]) &&
            std::isdigit((unsigned char)sql[i+3]) &&
            (i+4 >= sql.size() || !std::isdigit((unsigned char)sql[i+4])))
            tmp += ' ';
        else
            tmp += c;
    }
    std::string out;
    for (size_t i = 0; i < tmp.size(); ++i) {
        if (tmp[i] == '.' && i > 0 && i+1 < tmp.size() &&
            std::isdigit((unsigned char)tmp[i-1]) &&
            std::isdigit((unsigned char)tmp[i+1]))
            out += ',';
        else
            out += tmp[i];
    }
    return out;
}

std::string remove_thousands(const std::string& sql) {
    std::string out;
    for (size_t i = 0; i < sql.size(); ++i) {
        char c = sql[i];
        if ((c == ',' || c == '.') &&
            i > 0 && i+3 < sql.size() &&
            std::isdigit((unsigned char)sql[i-1]) &&
            std::isdigit((unsigned char)sql[i+1]) &&
            std::isdigit((unsigned char)sql[i+2]) &&
            std::isdigit((unsigned char)sql[i+3]) &&
            (i+4 >= sql.size() || !std::isdigit((unsigned char)sql[i+4])))
            continue;
        out += c;
    }
    return out;
}

// ─── Quotes ───────────────────────────────────────────────────────────────────

std::string replace_char(const std::string& s, char from, char to) {
    std::string out = s;
    for (char& c : out) if (c == from) c = to;
    return out;
}

// ─── Boolean ──────────────────────────────────────────────────────────────────

std::string bool_to_int(const std::string& sql) {
    std::string out;
    bool in_str = false; char str_d = 0;
    size_t i = 0;
    while (i < sql.size()) {
        char c = sql[i];
        if (in_str) {
            out += c;
            if (c == str_d && !(i+1 < sql.size() && sql[i+1] == str_d)) in_str = false;
            ++i; continue;
        }
        if (c == '\'' || c == '"') { in_str = true; str_d = c; out += c; ++i; continue; }
        bool wb = (i == 0 || (!std::isalnum((unsigned char)sql[i-1]) && sql[i-1] != '_'));
        if (wb && std::toupper((unsigned char)c) == 'T' && i+4 <= sql.size() &&
            std::toupper((unsigned char)sql[i+1]) == 'R' &&
            std::toupper((unsigned char)sql[i+2]) == 'U' &&
            std::toupper((unsigned char)sql[i+3]) == 'E' &&
            (i+4 >= sql.size() || (!std::isalnum((unsigned char)sql[i+4]) && sql[i+4] != '_'))) {
            out += '1'; i += 4; continue;
        }
        if (wb && std::toupper((unsigned char)c) == 'F' && i+5 <= sql.size() &&
            std::toupper((unsigned char)sql[i+1]) == 'A' &&
            std::toupper((unsigned char)sql[i+2]) == 'L' &&
            std::toupper((unsigned char)sql[i+3]) == 'S' &&
            std::toupper((unsigned char)sql[i+4]) == 'E' &&
            (i+5 >= sql.size() || (!std::isalnum((unsigned char)sql[i+5]) && sql[i+5] != '_'))) {
            out += '0'; i += 5; continue;
        }
        out += c; ++i;
    }
    return out;
}

std::string int_to_bool(const std::string& sql) {
    std::string out;
    bool in_str = false; char str_d = 0;
    size_t i = 0;
    while (i < sql.size()) {
        char c = sql[i];
        if (in_str) {
            out += c;
            if (c == str_d && !(i+1 < sql.size() && sql[i+1] == str_d)) in_str = false;
            ++i; continue;
        }
        if (c == '\'' || c == '"') { in_str = true; str_d = c; out += c; ++i; continue; }
        if ((c == '1' || c == '0') &&
            (i == 0 || (!std::isalnum((unsigned char)sql[i-1]) && sql[i-1] != '_')) &&
            (i+1 >= sql.size() || (!std::isalnum((unsigned char)sql[i+1]) && sql[i+1] != '_' && sql[i+1] != '.'))) {
            out += (c == '1') ? "TRUE" : "FALSE";
            ++i; continue;
        }
        out += c; ++i;
    }
    return out;
}

// ─── Change Casing (excl. string literals) ────────────────────────────────────

std::string lowercase_all(const std::string& buf) {
    std::string out;
    bool in_str = false; char str_d = 0;
    for (size_t i = 0; i < buf.size(); ++i) {
        char c = buf[i];
        if (in_str) { out += c; if (c == str_d && !(i+1 < buf.size() && buf[i+1] == str_d)) in_str = false; continue; }
        if (c == '\'' || c == '"') { in_str = true; str_d = c; out += c; continue; }
        out += (char)std::tolower((unsigned char)c);
    }
    return out;
}

std::string uppercase_all(const std::string& buf) {
    std::string out;
    bool in_str = false; char str_d = 0;
    for (size_t i = 0; i < buf.size(); ++i) {
        char c = buf[i];
        if (in_str) { out += c; if (c == str_d && !(i+1 < buf.size() && buf[i+1] == str_d)) in_str = false; continue; }
        if (c == '\'' || c == '"') { in_str = true; str_d = c; out += c; continue; }
        out += (char)std::toupper((unsigned char)c);
    }
    return out;
}

// ─── Comment style ────────────────────────────────────────────────────────────

std::string dash_to_block(const std::string& sql) {
    std::string out;
    bool in_str = false; char str_d = 0;
    size_t i = 0;
    while (i < sql.size()) {
        char c = sql[i];
        if (in_str) { out += c; if (c == str_d && !(i+1 < sql.size() && sql[i+1] == str_d)) in_str = false; ++i; continue; }
        if (c == '\'' || c == '"') { in_str = true; str_d = c; out += c; ++i; continue; }
        if (c == '-' && i+1 < sql.size() && sql[i+1] == '-') {
            size_t j = i + 2;
            while (j < sql.size() && sql[j] != '\n') ++j;
            std::string comment = sql.substr(i + 2, j - (i + 2));
            // macOS port: a CRLF line keeps its \r, after the closing */.
            const bool cr = !comment.empty() && comment.back() == '\r';
            while (!comment.empty() && (comment.back() == ' ' || comment.back() == '\r')) comment.pop_back();
            out += "/*"; out += comment; out += " */";
            if (cr) out += '\r';
            i = j; continue;
        }
        out += c; ++i;
    }
    return out;
}

std::string block_to_dash(const std::string& sql) {
    std::string out;
    bool in_str = false; char str_d = 0;
    size_t i = 0;
    while (i < sql.size()) {
        char c = sql[i];
        if (in_str) { out += c; if (c == str_d && !(i+1 < sql.size() && sql[i+1] == str_d)) in_str = false; ++i; continue; }
        if (c == '\'' || c == '"') { in_str = true; str_d = c; out += c; ++i; continue; }
        if (c == '/' && i+1 < sql.size() && sql[i+1] == '*') {
            size_t end = sql.find("*/", i + 2);
            if (end == std::string::npos) { out += c; ++i; continue; }
            std::string body = sql.substr(i + 2, end - (i + 2));
            bool multiline = (body.find('\n') != std::string::npos);
            if (!multiline) {
                size_t s = body.find_first_not_of(" \t\r");
                size_t e = body.find_last_not_of(" \t\r");
                out += "--";
                if (s != std::string::npos) { out += ' '; out += body.substr(s, e - s + 1); }
            } else {
                // macOS port: the comment's lines end like the document's
                // (CRLF stays CRLF).
                const char* eol = body.find("\r\n") != std::string::npos ? "\r\n" : "\n";
                size_t j = 0;
                while (j < body.size()) {
                    size_t ls = j;
                    while (j < body.size() && body[j] != '\n') ++j;
                    std::string line = body.substr(ls, j - ls);
                    while (!line.empty() && (line.back() == '\r' || line.back() == ' ' || line.back() == '\t')) line.pop_back();
                    size_t fs = line.find_first_not_of(" \t*");
                    if (fs != std::string::npos) { out += "-- "; out += line.substr(fs); out += eol; }
                    if (j < body.size()) ++j;
                }
                if (!out.empty() && out.back() == '\n') out.pop_back();
                if (!out.empty() && out.back() == '\r') out.pop_back();
            }
            i = end + 2; continue;
        }
        out += c; ++i;
    }
    return out;
}

// macOS port: a '#' followed by a letter, digit, '_', '#', '@' or '$' is a
// name, such as the T-SQL temporary tables #orders and ##orders, and is left
// alone; upstream turned it into "--", commenting out the rest of the line.
// MySQL comments are written "# text" or "#" alone on a line.
static bool hash_starts_comment(const std::string& sql, size_t i) {
    if (i + 1 >= sql.size()) return true;
    unsigned char n = (unsigned char)sql[i + 1];
    return !(std::isalnum(n) || n == '_' || n == '#' || n == '@' || n == '$' || n >= 0x80);
}

std::string hash_to_dash(const std::string& sql) {
    std::string out;
    bool in_str = false; char str_d = 0;
    for (size_t i = 0; i < sql.size(); ++i) {
        char c = sql[i];
        if (in_str) { out += c; if (c == str_d && !(i+1 < sql.size() && sql[i+1] == str_d)) in_str = false; continue; }
        if (c == '\'' || c == '"') { in_str = true; str_d = c; out += c; continue; }
        if (c == '#' && hash_starts_comment(sql, i)) { out += "--"; continue; }
        out += c;
    }
    return out;
}

std::string dash_to_hash(const std::string& sql) {
    std::string out;
    bool in_str = false; char str_d = 0;
    for (size_t i = 0; i < sql.size(); ++i) {
        char c = sql[i];
        if (in_str) { out += c; if (c == str_d && !(i+1 < sql.size() && sql[i+1] == str_d)) in_str = false; continue; }
        if (c == '\'' || c == '"') { in_str = true; str_d = c; out += c; continue; }
        if (c == '-' && i+1 < sql.size() && sql[i+1] == '-') { out += '#'; ++i; continue; }
        out += c;
    }
    return out;
}

// macOS port, rewritten: upstream removed only "--" comments (its help says
// all comments), dropped every \r (turning a CRLF document into LF) and
// worked on the whole document even with a selection. Now "--" and "/* */"
// comments are removed, outside quoted text; a line left empty by the removal
// goes, other lines keep their content and line ending; trailing blanks
// before a removed comment go. "#" is not treated as a comment, as T-SQL
// uses it in table names; convert with "# -> --" first.
std::string strip_comments(const std::string& sql) {
    // Pass 1: the text without comments, and which lines had one.
    std::string text;
    std::vector<bool> lineHadComment(1, false);
    size_t i = 0;
    while (i < sql.size()) {
        const char c = sql[i];
        const bool lineComment = c == '-' && i + 1 < sql.size() && sql[i + 1] == '-';
        const bool blockComment = c == '/' && i + 1 < sql.size() && sql[i + 1] == '*';
        const size_t n = verbatim_run_len(sql, i);
        if (n && (lineComment || blockComment)) {
            // Drop the blanks before the comment.
            while (!text.empty() && (text.back() == ' ' || text.back() == '\t')) text.pop_back();
            // A block comment's own line breaks go with it, so the text after
            // it joins this line.
            lineHadComment.back() = true;
            // Keep a \r that ends the line of a -- comment.
            if (lineComment && sql[i + n - 1] == '\r') text += '\r';
            if (blockComment) {
                // The text after the comment stays on the line it started on:
                // join it, keeping a space if both sides have text.
                size_t after = i + n;
                if (after < sql.size() && sql[after] != '\n' && sql[after] != '\r' && sql[after] != ' ' &&
                    !text.empty() && text.back() != '\n')
                    text += ' ';
            }
            i += n;
            continue;
        }
        if (n) { text.append(sql, i, n); for (size_t k = i; k < i + n; ++k) if (sql[k] == '\n') lineHadComment.push_back(false); i += n; continue; }
        text += c;
        if (c == '\n') lineHadComment.push_back(false);
        ++i;
    }
    // Pass 2: lines that had a comment and are now blank are removed.
    std::string out;
    size_t line = 0, start = 0;
    while (start <= text.size()) {
        size_t nl = text.find('\n', start);
        const size_t end = nl == std::string::npos ? text.size() : nl + 1;
        std::string piece = text.substr(start, end - start);
        bool blank = piece.find_first_not_of(" \t\r\n") == std::string::npos;
        const bool had = line < lineHadComment.size() && lineHadComment[line];
        if (!(had && blank)) out += piece;
        if (nl == std::string::npos) break;
        start = nl + 1;
        ++line;
    }
    return out;
}

// ─── Paste List ───────────────────────────────────────────────────────────────

// Splits on line breaks AND tabs so both Excel column pastes (newlines) and
// row pastes (tab-separated) are handled. Values that look numeric are
// pasted unquoted; everything else is quoted with embedded quotes doubled.
std::string paste_list(const std::string& text, const std::string& sep, bool newlines, const std::string& eol) {
    std::vector<std::string> items;
    std::string cur;
    bool in_q = false; char q_char = 0;

    for (size_t j = 0; j <= text.size(); ++j) {
        char c = (j < text.size()) ? text[j] : '\n';
        if (in_q) {
            if (c == q_char) { in_q = false; continue; }
            cur += c; continue;
        }
        // macOS port: a quote opens a quoted value only at the start of the
        // value. Upstream treated every quote as one, so O'Brien swallowed
        // all the values after it.
        if ((c == '\'' || c == '"') && cur.find_first_not_of(" \t") == std::string::npos) {
            in_q = true; q_char = c; continue;
        }
        // macOS port: \r separates too (Excel for Mac can end rows with \r
        // alone); the empty value between \r and \n is dropped.
        if (c == '\r' || c == '\n' || c == '\t' || c == ',' || c == ';') {
            size_t s = cur.find_first_not_of(" \t");
            size_t e = cur.find_last_not_of(" \t");
            if (s != std::string::npos) items.push_back(cur.substr(s, e - s + 1));
            cur.clear();
        } else {
            cur += c;
        }
    }
    if (items.empty()) return {};

    auto is_numeric = [](const std::string& s) -> bool {
        if (s.empty()) return false;
        size_t k = 0;
        if (s[k] == '-' || s[k] == '+') ++k;
        bool has_digit = false, has_dot = false;
        for (; k < s.size(); ++k) {
            if (s[k] >= '0' && s[k] <= '9') { has_digit = true; }
            else if (s[k] == '.' && !has_dot) { has_dot = true; }
            else return false;
        }
        return has_digit;
    };

    std::string result;
    for (size_t k = 0; k < items.size(); ++k) {
        if (k > 0) { result += sep; if (newlines) result += eol; }   // macOS port: document EOL
        if (is_numeric(items[k])) {
            result += items[k];
        } else {
            result += '\'';
            for (char c : items[k]) { if (c == '\'') result += '\''; result += c; }
            result += '\'';
        }
    }
    return result;
}

// ─── Format on Save ───────────────────────────────────────────────────────────

bool is_sql_file(int langType, const std::string& path) {
    if (langType == 17) return true;   // L_SQL
    size_t slash = path.find_last_of('/');
    size_t dot = path.find_last_of('.');
    if (dot == std::string::npos || (slash != std::string::npos && dot < slash)) return false;
    std::string ext = path.substr(dot);
    for (char& c : ext) c = (char)std::tolower((unsigned char)c);
    return ext == ".sql";
}

} // namespace fsql
