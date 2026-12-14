// The port's tests: the menu commands (src/core/Commands), profiles
// (src/core/Profiles), Format on Save's decisions, the INI settings and the
// engine fixes. Upstream's own suite runs as separate ctest entries.
// Usage: fsql-tests <tests dir>
#include <cstdio>
#include <dirent.h>
#include <fstream>
#include <sstream>
#include <string>
#include <vector>

#include "core/Commands.h"
#include "core/Profiles.h"
#include "engine/formatter.h"
#include "engine/dialects.h"
#include "engine/settings_io.h"

FormatSettings g_settings;

static int g_checks = 0, g_failures = 0;
static const char* g_test = "";

static std::string show(const std::string& s) {
    std::string o = "\"";
    for (char c : s) {
        if (c == '\n') o += "\\n";
        else if (c == '\r') o += "\\r";
        else if (c == '\t') o += "\\t";
        else o += c;
    }
    return o + "\"";
}

#define CHECK(cond) do { ++g_checks; if (!(cond)) { ++g_failures; \
    std::printf("FAIL %s:%d [%s] %s\n", __FILE__, __LINE__, g_test, #cond); } } while (0)
#define CHECK_EQ(a, b) do { ++g_checks; const std::string _a = (a), _b = (b); if (_a != _b) { ++g_failures; \
    std::printf("FAIL %s:%d [%s]\n  got:  %s\n  want: %s\n", __FILE__, __LINE__, g_test, show(_a).c_str(), show(_b).c_str()); } } while (0)
#define TEST(name) static void name(); struct name##_reg { name##_reg() { tests().push_back({#name, name}); } } name##_inst; static void name()

struct Test { const char* name; void (*fn)(); };
static std::vector<Test>& tests() { static std::vector<Test> t; return t; }

static bool contains(const std::string& s, const std::string& part) { return s.find(part) != std::string::npos; }

static std::string fmt(const std::string& sql, FormatSettings s = FormatSettings()) {
    g_settings = s;
    std::string out = format_sql(sql);
    g_settings = FormatSettings();
    return out;
}

// ─── engine fixes: semicolons and comments ───────────────────────────────────

TEST(semicolon_after_trailing_comment_goes_before_the_comment) {
    std::string out = fmt("select a from t -- note\n;\nselect b from u\n");
    CHECK(contains(out, "from t; -- note"));
    CHECK(!contains(out, "-- note;"));
}

TEST(semicolon_after_comment_only_line_stays_on_its_own_line) {
    std::string out = fmt("select a from t\n-- note\n;\nselect b from u\n");
    CHECK(!contains(out, "-- note;"));
    CHECK(!contains(out, ";-- note"));
}

TEST(semicolon_same_line_still_joins_plain_lines) {
    std::string out = fmt("select a from t\n;\n");
    CHECK(contains(out, "from t;"));
}

TEST(semicolon_inside_string_kept_by_remove_and_own_line) {
    FormatSettings s;
    s.semi_pos = SemicolonPos::Remove;
    std::string out = fmt("select 'a;b' as x from t; -- c;d\n", s);
    CHECK(contains(out, "'a;b'"));
    CHECK(contains(out, "-- c;d"));
    s.semi_pos = SemicolonPos::OwnLine;
    out = fmt("select 'a;b' as x from t; -- c;d\n", s);
    CHECK(contains(out, "'a;b'"));
    CHECK(contains(out, "-- c;d"));
}

TEST(add_missing_semicolon_goes_before_trailing_comment) {
    FormatSettings s;
    s.semi_add = true;
    std::string out = fmt("select a from t -- note\n", s);
    CHECK(contains(out, "from t; -- note"));
    // Already terminated before the comment: no second ';'.
    out = fmt("select a from t; -- note\n", s);
    CHECK(contains(out, "from t; -- note"));
    CHECK(!contains(out, ";;"));
    CHECK(!contains(out, "note;"));
}

TEST(format_keeps_crlf) {
    std::string out = fmt("select a, b from t where x = 1\r\n");
    CHECK(contains(out, "\r\n"));
    for (size_t i = 0; i < out.size(); ++i)
        if (out[i] == '\n') CHECK(i > 0 && out[i - 1] == '\r');
}

TEST(format_keeps_utf8_and_quoted_identifiers) {
    std::string out = fmt("SELECT na\xc3\xafve, \"MixedCase\" FROM \"Sch\".\"Tbl\" WHERE c = 'Z\xc3\xbcrich'");
    CHECK(contains(out, "na\xc3\xafve"));
    CHECK(contains(out, "\"MixedCase\""));
    CHECK(contains(out, "\"Sch\".\"Tbl\""));
    CHECK(contains(out, "'Z\xc3\xbcrich'"));
}

TEST(help_examples_format_and_minify) {
    CHECK_EQ(fmt("SELECT COUNT(order_id), SUM(amount), customer_name, order_date\n"
                 "FROM orders WHERE status = 'active' AND amount > 100"),
             "select count(order_id)\n"
             "     , sum(amount)\n"
             "     , customer_name\n"
             "     , order_date\n"
             "  from orders\n"
             " where status = 'active'\n"
             "   and amount > 100");
    // Upstream's help shows "order_id, customer_id"; the engine keeps the
    // space of the comma-first input.
    CHECK_EQ(minify_sql("select order_id\n     , customer_id\n  from orders\n where status = 'active'"),
             "select order_id , customer_id from orders where status = 'active'");
    CHECK_EQ(minify_sql("select a,\n  b\nfrom t\nwhere x = 1"), "select a, b from t where x = 1");
}

TEST(dialect_conversion_targets) {
    CHECK_EQ(convert_dialect("select coalesce(a, b) from t", Dialect::ANSI, Dialect::MSSQL),
             "select ISNULL(a, b) from t");
    CHECK_EQ(convert_dialect("select nvl(a, b) from t", Dialect::Snowflake, Dialect::ANSI),
             "select COALESCE(a, b) from t");
    CHECK_EQ(convert_dialect("select 'coalesce(a)' from t", Dialect::ANSI, Dialect::MSSQL),
             "select 'coalesce(a)' from t");
}

// ─── Number Format ───────────────────────────────────────────────────────────

TEST(number_nl_en_swaps_only_between_digits) {
    CHECK_EQ(fsql::nl_to_en("select a, b from s.t where x = 1.234,56"),
             "select a, b from s.t where x = 1,234.56");
    CHECK_EQ(fsql::en_to_nl("select a, b from s.t where x = 1,234.56"),
             "select a, b from s.t where x = 1.234,56");
}

TEST(number_fr_and_thousands_like_upstream) {
    CHECK_EQ(fsql::fr_to_en("1 234,56"), "1234.56");     // upstream drops the space, then ',' -> '.'
    CHECK_EQ(fsql::en_to_fr("1,234.56"), "1 234,56");
    CHECK_EQ(fsql::remove_thousands("1,234 and 1.234"), "1234 and 1234");
    CHECK_EQ(fsql::remove_thousands("1.5 and 12,34"), "1.5 and 12,34");
}

// ─── Quotes, Boolean, Casing ─────────────────────────────────────────────────

TEST(quotes_boolean_casing) {
    CHECK_EQ(fsql::replace_char("\"active\"", '"', '\''), "'active'");
    CHECK_EQ(fsql::replace_char("'active'", '\'', '`'), "`active`");
    CHECK_EQ(fsql::bool_to_int("where active = TRUE and x = 'TRUE' or y = false"),
             "where active = 1 and x = 'TRUE' or y = 0");
    CHECK_EQ(fsql::int_to_bool("where active = 1 and v = 1.5 and s = '1'"),
             "where active = TRUE and v = 1.5 and s = '1'");
    CHECK_EQ(fsql::uppercase_all("select name from customers where city = 'Amsterdam'"),
             "SELECT NAME FROM CUSTOMERS WHERE CITY = 'Amsterdam'");
    CHECK_EQ(fsql::lowercase_all("SELECT NAME FROM T WHERE C = 'Amsterdam'"),
             "select name from t where c = 'Amsterdam'");
}

// ─── Comment Style ───────────────────────────────────────────────────────────

TEST(comment_dash_block) {
    CHECK_EQ(fsql::dash_to_block("x -- total per customer\ny"), "x /* total per customer */\ny");
    CHECK_EQ(fsql::dash_to_block("x -- c\r\ny"), "x /* c */\r\ny");
    CHECK_EQ(fsql::dash_to_block("x = '--not' -- c"), "x = '--not' /* c */");
    CHECK_EQ(fsql::block_to_dash("x /* total per customer */\ny"), "x -- total per customer\ny");
    CHECK_EQ(fsql::block_to_dash("/* one\n * two\n */\nselect 1"), "-- one\n-- two\nselect 1");
    CHECK_EQ(fsql::block_to_dash("/* one\r\n * two\r\n */\r\nselect 1"), "-- one\r\n-- two\r\nselect 1");
}

TEST(comment_hash_keeps_temp_tables) {
    CHECK_EQ(fsql::hash_to_dash("# note\nselect * into #tmp from ##glob\n#\n"),
             "-- note\nselect * into #tmp from ##glob\n--\n");
    CHECK_EQ(fsql::hash_to_dash("select '#x' # trailing"), "select '#x' -- trailing");
    CHECK_EQ(fsql::dash_to_hash("select 1 -- c\n"), "select 1 # c\n");
}

TEST(strip_comments_all_kinds_and_keeps_eols) {
    CHECK_EQ(fsql::strip_comments("-- header\nselect a -- why\nfrom t\n"), "select a\nfrom t\n");
    CHECK_EQ(fsql::strip_comments("-- header\r\nselect a -- why\r\nfrom t\r\n"), "select a\r\nfrom t\r\n");
    CHECK_EQ(fsql::strip_comments("select a /* x */ from t"), "select a from t");
    CHECK_EQ(fsql::strip_comments("select a/*x*/b"), "select a b");
    CHECK_EQ(fsql::strip_comments("select a\n/* big\n   comment */\nfrom t\n"), "select a\nfrom t\n");
    CHECK_EQ(fsql::strip_comments("select '--not', \"/*no*/\" from t"), "select '--not', \"/*no*/\" from t");
    CHECK_EQ(fsql::strip_comments("select 1\n-- end"), "select 1\n");
    CHECK_EQ(fsql::strip_comments("select 1\n\nselect 2\n"), "select 1\n\nselect 2\n");   // blank lines stay
    CHECK_EQ(fsql::strip_comments("select * from #tmp"), "select * from #tmp");
}

// ─── Paste List ──────────────────────────────────────────────────────────────

TEST(paste_list_help_examples) {
    CHECK_EQ(fsql::paste_list("1024\n1025\n1030\n", ",", true, "\n"), "1024,\n1025,\n1030");
    CHECK_EQ(fsql::paste_list("amsterdam\tutrecht\trotterdam", ", ", false, "\n"),
             "'amsterdam', 'utrecht', 'rotterdam'");
    CHECK_EQ(fsql::paste_list("a\r\nb\r\n", ",", false, "\n"), "'a','b'");
    CHECK_EQ(fsql::paste_list("a\rb\rc", " ", false, "\n"), "'a' 'b' 'c'");         // Excel for Mac rows
    CHECK_EQ(fsql::paste_list("1\n2", ",", true, "\r\n"), "1,\r\n2");                // document EOL
    CHECK_EQ(fsql::paste_list("", ",", false, "\n"), "");
    CHECK_EQ(fsql::paste_list("\n\t\n", ",", false, "\n"), "");
}

TEST(paste_list_quotes) {
    CHECK_EQ(fsql::paste_list("O'Brien\nSmith", ", ", false, "\n"), "'O''Brien', 'Smith'");
    CHECK_EQ(fsql::paste_list("\"a,b\"\tc", ", ", false, "\n"), "'a,b', 'c'");
    CHECK_EQ(fsql::paste_list("-1.5\n+2\n1.2.3\nZ\xc3\xbcrich", ",", false, "\n"), "-1.5,+2,'1.2.3','Z\xc3\xbcrich'");
}

// ─── Format on Save ──────────────────────────────────────────────────────────

TEST(is_sql_file_rules) {
    CHECK(fsql::is_sql_file(17, "/a/b.txt"));
    CHECK(fsql::is_sql_file(0, "/a/b.SQL"));
    CHECK(fsql::is_sql_file(0, "/a/query.sql"));
    CHECK(!fsql::is_sql_file(0, "/a/b.sql.bak"));
    CHECK(!fsql::is_sql_file(0, "/a.sql/b"));
    CHECK(!fsql::is_sql_file(87, "/a/b.txt"));   // L_MSSQL: as upstream, only L_SQL
    CHECK(!fsql::is_sql_file(0, ""));
}

using Action = fsql::SaveFormatter::Action;

TEST(save_formatter_host_with_before_save) {
    fsql::SaveFormatter f;
    CHECK(f.onBeforeSave(1, true) == Action::None);       // off
    f.setEnabled(true);
    CHECK(f.onBeforeSave(1, true) == Action::FormatNow);
    CHECK(f.onSaved(1, true) == Action::None);            // already formatted before the write
    CHECK(f.onBeforeSave(1, false) == Action::None);      // not SQL / not current
    CHECK(f.onSaved(2, true) == Action::None);            // never the fallback once the host sends it
}

TEST(save_formatter_fallback_without_before_save) {
    fsql::SaveFormatter f;
    CHECK(f.onSaved(1, true) == Action::None);            // off
    f.setEnabled(true);
    CHECK(f.onSaved(1, true) == Action::FormatAndResave);
    CHECK(f.onSaved(1, false) == Action::None);
    f.beginResave();
    CHECK(f.onSaved(1, true) == Action::None);            // the fallback's own save
    CHECK(f.onBeforeSave(1, true) == Action::None);
    f.endResave();
    CHECK(f.hostSendsBeforeSave());                       // ...which a before-save proves
    CHECK(f.onSaved(1, true) == Action::None);
}

// ─── settings: INI and profiles ──────────────────────────────────────────────

static FormatSettings nonDefaults() {
    FormatSettings s;
    s.kw_case = KeywordCase::Upper; s.fn_case = KeywordCase::Preserve; s.id_case = IdentCase::Upper;
    s.split_cols = false; s.comma_pos = CommaPos::After; s.alias_op = AliasOp::Remove; s.alias_case = AliasCase::Upper;
    s.align_keywords = false; s.align_join_on = false;
    s.case_stmt = CaseStmt::ExpandJoined; s.cte_nl = false; s.cte_indent = false; s.sub_indent = false;
    s.semi_add = true; s.semi_pos = SemicolonPos::OwnLine;
    s.spc_operators = SpacesOpt::Remove; s.spc_functions = SpacesOpt::Add; s.blank_between = true;
    s.blank_lines = BlankLines::Remove; s.max_length = 120; s.strip_inner_outer = false;
    s.dialect = Dialect::Databricks; s.fqdn_db = "db"; s.fqdn_schema = "sch\xc3\xa9ma";
    s.align_aliases = true; s.align_case_when = true; s.in_list_wrap = 60;
    return s;
}

static bool same(const FormatSettings& a, const FormatSettings& b) {
    return a.kw_case == b.kw_case && a.fn_case == b.fn_case && a.id_case == b.id_case &&
        a.split_cols == b.split_cols && a.comma_pos == b.comma_pos && a.alias_op == b.alias_op &&
        a.alias_case == b.alias_case && a.align_keywords == b.align_keywords && a.align_join_on == b.align_join_on &&
        a.case_stmt == b.case_stmt && a.cte_nl == b.cte_nl && a.cte_indent == b.cte_indent &&
        a.sub_indent == b.sub_indent && a.semi_add == b.semi_add && a.semi_pos == b.semi_pos &&
        a.spc_operators == b.spc_operators && a.spc_functions == b.spc_functions &&
        a.blank_between == b.blank_between && a.blank_lines == b.blank_lines && a.max_length == b.max_length &&
        a.strip_inner_outer == b.strip_inner_outer && a.dialect == b.dialect && a.fqdn_db == b.fqdn_db &&
        a.fqdn_schema == b.fqdn_schema && a.align_aliases == b.align_aliases &&
        a.align_case_when == b.align_case_when && a.in_list_wrap == b.in_list_wrap;
}

TEST(ini_round_trip_and_defaults) {
    CHECK(same(settings_from_ini(settings_to_ini(nonDefaults())), nonDefaults()));
    CHECK(same(settings_from_ini(""), FormatSettings()));
    CHECK(same(settings_from_ini(settings_to_ini(FormatSettings())), FormatSettings()));
}

// The file upstream's WritePrivateProfileString produces on Windows (CRLF,
// with the FormatOnSave key versions before 1.3.2.17 wrote).
TEST(ini_reads_a_windows_file) {
    FormatSettings s = settings_from_ini(
        "[General]\r\nDialect=mssql\r\nFormatOnSave=1\r\n[Casing]\r\nKeywords=upper\r\nFunctions=preserve\r\n"
        "Identifiers=preserve\r\n[Spacing]\r\nMaxLength=100\r\nInListWrap=40\r\n[FQDN]\r\nDatabase=\r\nSchema=dbo\r\n");
    CHECK(s.dialect == Dialect::MSSQL);
    CHECK(s.kw_case == KeywordCase::Upper);
    CHECK(s.fn_case == KeywordCase::Preserve);
    CHECK(s.id_case == IdentCase::Preserve);
    CHECK(s.max_length == 100);
    CHECK(s.in_list_wrap == 40);
    CHECK_EQ(s.fqdn_db, "");
    CHECK_EQ(s.fqdn_schema, "dbo");
    CHECK(s.split_cols);                 // missing keys keep the defaults
}

TEST(profile_json_round_trip) {
    CHECK(same(fsql::settings_from_json(fsql::settings_to_json(nonDefaults())), nonDefaults()));
    FormatSettings q = nonDefaults();
    q.fqdn_db = "a\"b\\c";
    std::string j = fsql::settings_to_json(q);
    CHECK(contains(j, "\"fqdn_db\": \"a\\\"b\\\\c\""));
    CHECK_EQ(fsql::settings_from_json(j).fqdn_db, "a\"b\\c");
}

// A profile exported by the Windows plugin (raw strings, CRLF).
TEST(profile_json_from_windows) {
    FormatSettings s = fsql::settings_from_json(
        "{\r\n  \"dialect\": \"postgresql\",\r\n  \"kw_case\": \"upper\",\r\n  \"comma_pos\": \"after\",\r\n"
        "  \"max_length\": 80,\r\n  \"fqdn_schema\": \"public\",\r\n  \"align_case_when\": true\r\n}\r\n");
    CHECK(s.dialect == Dialect::PostgreSQL);
    CHECK(s.kw_case == KeywordCase::Upper);
    CHECK(s.comma_pos == CommaPos::After);
    CHECK(s.max_length == 80);
    CHECK_EQ(s.fqdn_schema, "public");
    CHECK(s.align_case_when);
}

TEST(profile_names) {
    CHECK(fsql::valid_profile_name("Team style"));
    CHECK(fsql::valid_profile_name("caf\xc3\xa9"));
    CHECK(!fsql::valid_profile_name(""));
    CHECK(!fsql::valid_profile_name("   "));
    CHECK(!fsql::valid_profile_name("a/b"));
    CHECK(!fsql::valid_profile_name("a:b"));
    CHECK(!fsql::valid_profile_name(".hidden"));
    CHECK(!fsql::valid_profile_name(std::string(201, 'x')));
}

// ─── every sample file, both profiles: no crash, no comment swallowing ───────

static std::string readFile(const std::string& path) {
    std::ifstream f(path, std::ios::binary);
    std::ostringstream ss;
    ss << f.rdbuf();
    return ss.str();
}

static std::string g_testsDir;

TEST(samples_format_without_swallowing_semicolons) {
    DIR* d = opendir((g_testsDir + "/upstream").c_str());
    CHECK(d != nullptr);
    if (!d) return;
    int files = 0;
    while (dirent* e = readdir(d)) {
        std::string name = e->d_name;
        if (name.size() < 5 || name.substr(name.size() - 4) != ".sql") continue;
        ++files;
        std::string sql = readFile(g_testsDir + "/upstream/" + name);
        FormatSettings alt;
        alt.semi_add = true;
        alt.comma_pos = CommaPos::After;
        alt.case_stmt = CaseStmt::ExpandJoined;
        for (const FormatSettings& s : {FormatSettings(), alt}) {
            std::string out = fmt(sql, s);
            CHECK(!out.empty());
            // No "-- ...;" line that wasn't in the input.
            std::istringstream lines(out);
            std::string line;
            while (std::getline(lines, line)) {
                while (!line.empty() && (line.back() == '\r' || line.back() == ' ')) line.pop_back();
                size_t c = line.find("--");
                if (c != std::string::npos && !line.empty() && line.back() == ';') {
                    std::string comment = line.substr(c);
                    if (!contains(sql, comment)) {
                        std::printf("  %s: %s\n", name.c_str(), line.c_str());
                        CHECK(contains(sql, comment));
                    }
                }
            }
            minify_sql(sql);
            for (int to = 0; to < 7; ++to) convert_dialect(sql, Dialect::ANSI, (Dialect)to);
        }
    }
    closedir(d);
    CHECK(files == 13);
}

int main(int argc, char** argv) {
    g_testsDir = argc > 1 ? argv[1] : "tests";
    for (const Test& t : tests()) {
        g_test = t.name;
        t.fn();
    }
    std::printf("%zu tests, %d checks, %d failures\n", tests().size(), g_checks, g_failures);
    return g_failures ? 1 : 0;
}
