// JSON serialization of upstream src/settings_dialog.cpp (dm-utils/formatsql
// 5f67795), unchanged unless marked "macOS port".
#include "Profiles.h"

#include <cctype>
#include <cstdio>
#include <cstdlib>
#include <vector>

namespace fsql {

// macOS port: string values are escaped ("\"" and "\\") and read back with
// the escapes undone; upstream wrote them raw, so a '"' in the database or
// schema name broke the file.
static std::string escape(const std::string& s) {
    std::string o;
    for (char c : s) {
        if (c == '"' || c == '\\') o += '\\';
        o += c;
    }
    return o;
}

static std::string jstr(const char* key, const std::string& val) {
    return std::string("  \"") + key + "\": \"" + escape(val) + "\"";
}
static std::string jbool(const char* key, bool val) {
    return std::string("  \"") + key + "\": " + (val ? "true" : "false");
}
static std::string jint(const char* key, int val) {
    char buf[24] = {};
    std::snprintf(buf, sizeof buf, "%d", val);
    return std::string("  \"") + key + "\": " + buf;
}

static std::string json_get_str(const std::string& j, const char* key) {
    std::string pat = std::string("\"") + key + "\": \"";
    auto p = j.find(pat);
    if (p == std::string::npos) return "";
    p += pat.size();
    std::string out;
    for (; p < j.size() && j[p] != '"'; ++p) {
        if (j[p] == '\\' && p + 1 < j.size()) ++p;
        out += j[p];
    }
    return p < j.size() ? out : "";
}
static bool json_get_bool(const std::string& j, const char* key, bool def) {
    std::string pat = std::string("\"") + key + "\": ";
    auto p = j.find(pat);
    if (p == std::string::npos) return def;
    p += pat.size();
    if (p + 4 <= j.size() && j.compare(p, 4, "true")  == 0) return true;
    if (p + 5 <= j.size() && j.compare(p, 5, "false") == 0) return false;
    return def;
}
static int json_get_int(const std::string& j, const char* key, int def) {
    std::string pat = std::string("\"") + key + "\": ";
    auto p = j.find(pat);
    if (p == std::string::npos) return def;
    p += pat.size();
    if (p < j.size() && (std::isdigit((unsigned char)j[p]) || j[p] == '-'))
        return std::atoi(j.c_str() + p);
    return def;
}

static const char* dialect_to_json(Dialect d) {
    switch (d) {
    case Dialect::Snowflake:  return "snowflake";
    case Dialect::PostgreSQL: return "postgresql";
    case Dialect::MSSQL:      return "mssql";
    case Dialect::MySQL:      return "mysql";
    case Dialect::SQLite:     return "sqlite";
    case Dialect::Databricks: return "databricks";
    default:                  return "ansi";
    }
}
static Dialect dialect_from_json(const std::string& s) {
    if (s == "snowflake")  return Dialect::Snowflake;
    if (s == "postgresql") return Dialect::PostgreSQL;
    if (s == "mssql")      return Dialect::MSSQL;
    if (s == "mysql")      return Dialect::MySQL;
    if (s == "sqlite")     return Dialect::SQLite;
    if (s == "databricks") return Dialect::Databricks;
    return Dialect::ANSI;
}

std::string settings_to_json(const FormatSettings& s) {
    std::string j = "{\n";
    std::vector<std::string> lines;
    lines.push_back(jstr("dialect",         dialect_to_json(s.dialect)));
    lines.push_back(jstr("kw_case",         s.kw_case == KeywordCase::Upper    ? "upper"    : s.kw_case == KeywordCase::Preserve ? "preserve" : "lower"));
    lines.push_back(jstr("fn_case",         s.fn_case == KeywordCase::Upper    ? "upper"    : s.fn_case == KeywordCase::Preserve ? "preserve" : "lower"));
    lines.push_back(jstr("id_case",         s.id_case == IdentCase::Upper      ? "upper"    : s.id_case == IdentCase::Preserve   ? "preserve" : "lower"));
    lines.push_back(jbool("split_cols",     s.split_cols));
    lines.push_back(jstr("comma_pos",       s.comma_pos == CommaPos::After ? "after" : "before"));
    lines.push_back(jstr("alias_op",        s.alias_op == AliasOp::Remove ? "remove" : s.alias_op == AliasOp::LeaveAsIs ? "leave" : "add"));
    lines.push_back(jstr("alias_case",      s.alias_case == AliasCase::Upper ? "upper" : "lower"));
    lines.push_back(jbool("align_keywords", s.align_keywords));
    lines.push_back(jbool("align_join_on",  s.align_join_on));
    lines.push_back(jstr("case_stmt",       s.case_stmt == CaseStmt::ExpandJoined ? "expand_joined" : s.case_stmt == CaseStmt::Inline ? "inline" : s.case_stmt == CaseStmt::LeaveAsIs ? "leave" : "expand"));
    lines.push_back(jbool("cte_nl",         s.cte_nl));
    lines.push_back(jbool("cte_indent",     s.cte_indent));
    lines.push_back(jbool("sub_indent",     s.sub_indent));
    lines.push_back(jbool("semi_add",       s.semi_add));
    lines.push_back(jstr("semi_pos",        s.semi_pos == SemicolonPos::Preserve ? "preserve" : s.semi_pos == SemicolonPos::OwnLine ? "own" : s.semi_pos == SemicolonPos::Remove ? "remove" : "same"));
    lines.push_back(jstr("spc_operators",   s.spc_operators == SpacesOpt::Add ? "add" : s.spc_operators == SpacesOpt::Remove ? "remove" : "leave"));
    lines.push_back(jstr("spc_functions",   s.spc_functions == SpacesOpt::Add ? "add" : s.spc_functions == SpacesOpt::Remove ? "remove" : "leave"));
    lines.push_back(jbool("blank_between",  s.blank_between));
    lines.push_back(jstr("blank_lines",     s.blank_lines == BlankLines::Preserve ? "preserve" : s.blank_lines == BlankLines::Remove ? "remove" : "merge"));
    lines.push_back(jint("max_length",      s.max_length));
    lines.push_back(jbool("strip_inner_outer", s.strip_inner_outer));
    lines.push_back(jstr("fqdn_db",         s.fqdn_db));
    lines.push_back(jstr("fqdn_schema",     s.fqdn_schema));
    lines.push_back(jbool("align_aliases",   s.align_aliases));
    lines.push_back(jbool("align_case_when", s.align_case_when));
    lines.push_back(jint("in_list_wrap",     s.in_list_wrap));
    for (size_t i = 0; i < lines.size(); ++i)
        j += lines[i] + (i + 1 < lines.size() ? ",\n" : "\n");
    j += "}\n";
    return j;
}

FormatSettings settings_from_json(const std::string& j) {
    FormatSettings s;
    auto gs  = [&](const char* k)              { return json_get_str(j, k); };
    auto gb  = [&](const char* k, bool d)      { return json_get_bool(j, k, d); };
    auto gi  = [&](const char* k, int d)       { return json_get_int(j, k, d); };

    s.dialect = dialect_from_json(gs("dialect"));

    auto kw = gs("kw_case");
    s.kw_case = kw == "upper" ? KeywordCase::Upper : kw == "preserve" ? KeywordCase::Preserve : KeywordCase::Lower;
    auto fn = gs("fn_case");
    s.fn_case = fn == "upper" ? KeywordCase::Upper : fn == "preserve" ? KeywordCase::Preserve : KeywordCase::Lower;
    auto id = gs("id_case");
    s.id_case = id == "upper" ? IdentCase::Upper : id == "preserve" ? IdentCase::Preserve : IdentCase::Lower;

    s.split_cols = gb("split_cols", true);
    s.comma_pos  = gs("comma_pos") == "after" ? CommaPos::After : CommaPos::Before;
    auto ao = gs("alias_op");
    s.alias_op   = ao == "remove" ? AliasOp::Remove : ao == "leave" ? AliasOp::LeaveAsIs : AliasOp::Add;
    s.alias_case = gs("alias_case") == "upper" ? AliasCase::Upper : AliasCase::Lower;

    s.align_keywords = gb("align_keywords", true);
    s.align_join_on  = gb("align_join_on", true);

    auto cs = gs("case_stmt");
    s.case_stmt  = cs == "expand_joined" ? CaseStmt::ExpandJoined :
                   cs == "inline"        ? CaseStmt::Inline        :
                   cs == "leave"         ? CaseStmt::LeaveAsIs     : CaseStmt::Expand;
    s.cte_nl     = gb("cte_nl", true);
    s.cte_indent = gb("cte_indent", true);
    s.sub_indent = gb("sub_indent", true);
    s.semi_add   = gb("semi_add", false);
    auto sp = gs("semi_pos");
    s.semi_pos   = sp == "preserve" ? SemicolonPos::Preserve : sp == "own" ? SemicolonPos::OwnLine : sp == "remove" ? SemicolonPos::Remove : SemicolonPos::SameLine;

    auto sop = gs("spc_operators");
    s.spc_operators = sop == "add" ? SpacesOpt::Add : sop == "remove" ? SpacesOpt::Remove : SpacesOpt::LeaveAsIs;
    auto sfn = gs("spc_functions");
    s.spc_functions = sfn == "add" ? SpacesOpt::Add : sfn == "remove" ? SpacesOpt::Remove : SpacesOpt::LeaveAsIs;
    s.blank_between = gb("blank_between", false);
    auto bl = gs("blank_lines");
    s.blank_lines   = bl == "preserve" ? BlankLines::Preserve : bl == "remove" ? BlankLines::Remove : BlankLines::Merge;
    s.max_length    = gi("max_length", 0);
    s.strip_inner_outer = gb("strip_inner_outer", true);

    s.fqdn_db      = gs("fqdn_db");
    s.fqdn_schema  = gs("fqdn_schema");

    s.align_aliases   = gb("align_aliases",   false);
    s.align_case_when = gb("align_case_when", false);
    s.in_list_wrap    = gi("in_list_wrap",    0);

    return s;
}

bool valid_profile_name(const std::string& name) {
    if (name.empty() || name.size() > 200 || name[0] == '.') return false;
    if (name.find_first_not_of(" \t") == std::string::npos) return false;
    for (char c : name)
        if (c == '/' || c == ':' || (unsigned char)c < 0x20) return false;
    return true;
}

} // namespace fsql
