// Datamodder SQL Formatter - Nextpad++ plugin (macOS port of the Notepad++
// plugin by Datamodder, https://github.com/dm-utils/formatsql).
// Formats, minifies and converts SQL.
//
// src/engine is the upstream formatter and dialect converter; src/core holds
// the upstream menu commands as plain C++. This file replaces the Windows
// shell (upstream src/dllmain.cpp): the same menu with the same submenus, the
// same FormatSQL.ini settings, Format on Save, Paste List and Format and Copy
// on the macOS pasteboard, and the About and Help commands.
#import <Cocoa/Cocoa.h>
#include <dlfcn.h>
#include <fstream>
#include <sstream>
#include <string>
#include <unistd.h>
#include "NppPluginInterfaceMac.h"
#include "Scintilla.h"
#include "engine/formatter.h"
#include "engine/dialects.h"
#include "engine/settings_io.h"
#include "core/Commands.h"
#include "SettingsWindow.h"

#ifndef FORMATSQL_PORT_VERSION
#define FORMATSQL_PORT_VERSION "1.0.0"
#endif
#define FORMATSQL_UPSTREAM_VERSION "1.3.2.18"

// The formatter engine reads its options from this global.
FormatSettings g_settings;

static const char PLUGIN_NAME[] = "Datamodder SQL Formatter";
static struct NppData g_npp;
static std::string g_configDir;          // plugins/Config
static fsql::SaveFormatter g_saveFormatter;

// ---------------------------------------------------------------- host
static intptr_t npp(uint32_t msg, uintptr_t w = 0, intptr_t l = 0) {
    return g_npp._sendMessage(g_npp._nppHandle, msg, w, l);
}

static NppHandle currentScintilla(void) {
    int which = -1;
    npp(NPPM_GETCURRENTSCINTILLA, 0, (intptr_t)&which);
    if (which < 0) return 0;
    return which == 0 ? g_npp._scintillaMainHandle : g_npp._scintillaSecondHandle;
}

static intptr_t sci(NppHandle h, uint32_t msg, uintptr_t w = 0, intptr_t l = 0) {
    return g_npp._sendMessage(h, msg, w, l);
}

static std::string textRange(NppHandle h, intptr_t start, intptr_t end) {
    if (end <= start) return std::string();
    std::string text((size_t)(end - start) + 1, '\0');
    Sci_TextRangeFull range{{start, end}, text.data()};
    sci(h, SCI_GETTEXTRANGEFULL, 0, (intptr_t)&range);
    text.resize((size_t)(end - start));
    return text;
}

static void replaceRange(NppHandle h, intptr_t start, intptr_t end, const std::string& text) {
    sci(h, SCI_SETTARGETRANGE, (uintptr_t)start, end);
    sci(h, SCI_REPLACETARGET, text.size(), (intptr_t)text.data());
}

static std::string documentEol(NppHandle h) {
    switch (sci(h, SCI_GETEOLMODE)) {
        case SC_EOL_CRLF: return "\r\n";
        case SC_EOL_CR:   return "\r";
        default:          return "\n";
    }
}

// Runs `fn` on the selection, or on the whole document when nothing is
// selected, as upstream does. Nothing changes (and the document is not
// marked modified) when the result is the same text. A replaced selection
// stays selected; after a whole-document change the caret and the scroll
// position stay where they were.
template <typename Fn>
static bool applyTransform(Fn fn, bool wholeDocument = false) {
    NppHandle h = currentScintilla();
    if (!h) return false;
    const intptr_t ss = sci(h, SCI_GETSELECTIONSTART);
    const intptr_t se = sci(h, SCI_GETSELECTIONEND);
    if (ss != se && !wholeDocument) {
        const std::string before = textRange(h, ss, se);
        const std::string after = fn(before);
        if (after == before) return false;
        sci(h, SCI_BEGINUNDOACTION);
        replaceRange(h, ss, se, after);
        sci(h, SCI_ENDUNDOACTION);
        sci(h, SCI_SETSEL, (uintptr_t)ss, ss + (intptr_t)after.size());
        return true;
    }
    const intptr_t length = sci(h, SCI_GETLENGTH);
    if (length <= 0) return false;
    const std::string before = textRange(h, 0, length);
    const std::string after = fn(before);
    if (after == before) return false;
    const intptr_t caret = sci(h, SCI_GETCURRENTPOS);
    const intptr_t firstLine = sci(h, SCI_GETFIRSTVISIBLELINE);
    sci(h, SCI_BEGINUNDOACTION);
    replaceRange(h, 0, length, after);
    sci(h, SCI_ENDUNDOACTION);
    const intptr_t pos = std::min<intptr_t>(caret, (intptr_t)after.size());
    sci(h, SCI_GOTOPOS, (uintptr_t)pos);
    sci(h, SCI_SETFIRSTVISIBLELINE, (uintptr_t)firstLine);
    return true;
}

// ---------------------------------------------------------------- settings
static std::string iniPath(void) { return g_configDir.empty() ? "" : g_configDir + "/FormatSQL.ini"; }
static std::string profilesDir(void) { return g_configDir.empty() ? "" : g_configDir + "/FormatSQL_profiles"; }

static void loadSettings(void) {
    char dir[1024] = {0};   // the host copies up to 1024 bytes
    npp(NPPM_GETPLUGINSCONFIGDIR, sizeof(dir), (intptr_t)dir);
    g_configDir = dir;
    std::ifstream f(iniPath(), std::ios::binary);
    if (!f) return;   // no file yet: the defaults
    std::ostringstream ss;
    ss << f.rdbuf();
    g_settings = settings_from_ini(ss.str());
}

// The keys of upstream's FormatSQL.ini (settings_io writes the same names).
// Written to a temporary file and renamed, so a crash never leaves half a file.
static bool saveSettings(void) {
    const std::string path = iniPath();
    if (path.empty()) return false;
    [[NSFileManager defaultManager] createDirectoryAtPath:@(g_configDir.c_str())
                              withIntermediateDirectories:YES attributes:nil error:nil];
    const std::string tmp = path + ".tmp";
    {
        std::ofstream f(tmp, std::ios::binary | std::ios::trunc);
        if (!f) return false;
        f << settings_to_ini(g_settings);
        if (!f) return false;
    }
    if (rename(tmp.c_str(), path.c_str()) != 0) { unlink(tmp.c_str()); return false; }
    return true;
}

// ---------------------------------------------------------------- commands
static void cmdFormat(void)       { applyTransform([](const std::string& s) { return format_sql(s); }); }
static void cmdMinify(void)       { applyTransform([](const std::string& s) { return minify_sql(s); }); }

static void cmdFormatAndCopy(void) {
    NppHandle h = currentScintilla();
    if (!h) return;
    intptr_t ss = sci(h, SCI_GETSELECTIONSTART), se = sci(h, SCI_GETSELECTIONEND);
    if (ss == se) { ss = 0; se = sci(h, SCI_GETLENGTH); }
    const std::string src = textRange(h, ss, se);
    if (src.empty()) return;
    NSString *result = [NSString stringWithUTF8String:format_sql(src).c_str()];
    if (!result) return;   // not valid UTF-8
    NSPasteboard *pb = [NSPasteboard generalPasteboard];
    [pb clearContents];
    [pb setString:result forType:NSPasteboardTypeString];
}

// Paste List: the pasteboard's text as a quoted, separated SQL list,
// replacing the selection.
static void pasteList(const char* sep, bool newlines) {
    NppHandle h = currentScintilla();
    if (!h) return;
    NSString *clip = [[NSPasteboard generalPasteboard] stringForType:NSPasteboardTypeString];
    if (!clip.length) return;
    const std::string list = fsql::paste_list(clip.UTF8String, sep, newlines, documentEol(h));
    if (list.empty()) return;
    sci(h, SCI_BEGINUNDOACTION);
    sci(h, SCI_REPLACESEL, 0, (intptr_t)list.c_str());
    sci(h, SCI_ENDUNDOACTION);
}
static void cmdPasteLines(void)        { pasteList(",", true); }
static void cmdPasteComma(void)        { pasteList(",", false); }
static void cmdPasteCommaSpace(void)   { pasteList(", ", false); }
static void cmdPasteSpace(void)        { pasteList(" ", false); }

static void cmdNlToEn(void)            { applyTransform(fsql::nl_to_en); }
static void cmdEnToNl(void)            { applyTransform(fsql::en_to_nl); }
static void cmdFrToEn(void)            { applyTransform(fsql::fr_to_en); }
static void cmdEnToFr(void)            { applyTransform(fsql::en_to_fr); }
static void cmdRemoveThousands(void)   { applyTransform(fsql::remove_thousands); }

static void quotes(char from, char to) {
    applyTransform([=](const std::string& s) { return fsql::replace_char(s, from, to); });
}
static void cmdDqToSq(void) { quotes('"', '\''); }
static void cmdSqToDq(void) { quotes('\'', '"'); }
static void cmdBtToSq(void) { quotes('`', '\''); }
static void cmdSqToBt(void) { quotes('\'', '`'); }
static void cmdDqToBt(void) { quotes('"', '`'); }
static void cmdBtToDq(void) { quotes('`', '"'); }

static void cmdBoolToInt(void)         { applyTransform(fsql::bool_to_int); }
static void cmdIntToBool(void)         { applyTransform(fsql::int_to_bool); }
static void cmdLowercase(void)         { applyTransform(fsql::lowercase_all); }
static void cmdUppercase(void)         { applyTransform(fsql::uppercase_all); }
static void cmdDashToBlock(void)       { applyTransform(fsql::dash_to_block); }
static void cmdBlockToDash(void)       { applyTransform(fsql::block_to_dash); }
static void cmdStripComments(void)     { applyTransform(fsql::strip_comments); }
static void cmdHashToDash(void)        { applyTransform(fsql::hash_to_dash); }
static void cmdDashToHash(void)        { applyTransform(fsql::dash_to_hash); }

// Each command fixes the source dialect; the target is Settings > Dialect.
static void convertFrom(Dialect from) {
    applyTransform([=](const std::string& s) { return convert_dialect(s, from, g_settings.dialect); });
}
static void cmdFromAnsi(void)       { convertFrom(Dialect::ANSI); }
static void cmdFromSnowflake(void)  { convertFrom(Dialect::Snowflake); }
static void cmdFromPostgres(void)   { convertFrom(Dialect::PostgreSQL); }
static void cmdFromMssql(void)      { convertFrom(Dialect::MSSQL); }
static void cmdFromMysql(void)      { convertFrom(Dialect::MySQL); }
static void cmdFromSqlite(void)     { convertFrom(Dialect::SQLite); }
static void cmdFromDatabricks(void) { convertFrom(Dialect::Databricks); }

static void cmdFormatOnSaveOn(void);
static void cmdFormatOnSaveOff(void);
static void cmdSettings(void);
static void cmdAbout(void);
static void cmdHelp(void);

// The upstream slot layout (dllmain.cpp). The host shows them as one flat
// menu; NPPN_READY rebuilds it into upstream's submenus (installSubmenus).
// The names are the flat menu's, so they read on their own; the submenus
// use upstream's shorter labels.
enum {
    kFormat, kMinify, kFormatCopy, kFosOn, kFosOff, kSep1,
    kPasteLines, kPasteComma, kPasteCommaSpace, kPasteSpace, kSep2,
    kNlEn, kEnNl, kFrEn, kEnFr, kRemoveThousands,
    kDqSq, kSqDq, kBtSq, kSqBt, kDqBt, kBtDq,
    kBoolInt, kIntBool, kLower, kUpper,
    kDashBlock, kBlockDash, kStrip, kHashDash, kDashHash,
    kFromAnsi, kFromSnowflake, kFromPostgres, kFromMssql, kFromMysql, kFromSqlite, kFromDatabricks,
    kSep3, kSettings, kAbout, kHelp, kItemCount
};

// Control+Option+Shift+F, upstream's Ctrl+Alt+Shift+F.
static struct ShortcutKey g_formatKey = { true, true, true, false, 'F' };

static struct FuncItem g_funcs[kItemCount] = {
    { "Format SQL",                       cmdFormat,          0, false, &g_formatKey },
    { "Minify SQL",                       cmdMinify,          0, false, nullptr },
    { "Format and Copy",                  cmdFormatAndCopy,   0, false, nullptr },
    { "Format on Save: On",               cmdFormatOnSaveOn,  0, false, nullptr },
    { "Format on Save: Off",              cmdFormatOnSaveOff, 0, true,  nullptr },
    { "",                                 nullptr,            0, false, nullptr },
    { "Paste List: Each Value on Its Own Line", cmdPasteLines, 0, false, nullptr },
    { "Paste List: Comma",                cmdPasteComma,      0, false, nullptr },
    { "Paste List: Comma + Space",        cmdPasteCommaSpace, 0, false, nullptr },
    { "Paste List: Space",                cmdPasteSpace,      0, false, nullptr },
    { "",                                 nullptr,            0, false, nullptr },
    { "Number Format: NL → EN",      cmdNlToEn,          0, false, nullptr },
    { "Number Format: EN → NL",      cmdEnToNl,          0, false, nullptr },
    { "Number Format: FR/BE → EN",   cmdFrToEn,          0, false, nullptr },
    { "Number Format: EN → FR/BE",   cmdEnToFr,          0, false, nullptr },
    { "Number Format: Remove Thousands",  cmdRemoveThousands, 0, false, nullptr },
    { "Quotes: Double → Single",     cmdDqToSq,          0, false, nullptr },
    { "Quotes: Single → Double",     cmdSqToDq,          0, false, nullptr },
    { "Quotes: Backtick → Single",   cmdBtToSq,          0, false, nullptr },
    { "Quotes: Single → Backtick",   cmdSqToBt,          0, false, nullptr },
    { "Quotes: Double → Backtick",   cmdDqToBt,          0, false, nullptr },
    { "Quotes: Backtick → Double",   cmdBtToDq,          0, false, nullptr },
    { "Boolean: TRUE/FALSE → 1/0",   cmdBoolToInt,       0, false, nullptr },
    { "Boolean: 1/0 → TRUE/FALSE",   cmdIntToBool,       0, false, nullptr },
    { "Change Casing: lowercase",         cmdLowercase,       0, false, nullptr },
    { "Change Casing: UPPERCASE",         cmdUppercase,       0, false, nullptr },
    { "Comment Style: -- → /* */",   cmdDashToBlock,     0, false, nullptr },
    { "Comment Style: /* */ → --",   cmdBlockToDash,     0, false, nullptr },
    { "Comment Style: Strip Comments",    cmdStripComments,   0, false, nullptr },
    { "Comment Style: # → --",       cmdHashToDash,      0, false, nullptr },
    { "Comment Style: -- → #",       cmdDashToHash,      0, false, nullptr },
    { "Dialect: from ANSI",               cmdFromAnsi,        0, false, nullptr },
    { "Dialect: from Snowflake",          cmdFromSnowflake,   0, false, nullptr },
    { "Dialect: from PostgreSQL",         cmdFromPostgres,    0, false, nullptr },
    { "Dialect: from MS SQL",             cmdFromMssql,       0, false, nullptr },
    { "Dialect: from MySQL",              cmdFromMysql,       0, false, nullptr },
    { "Dialect: from SQLite",             cmdFromSqlite,      0, false, nullptr },
    { "Dialect: from Databricks",         cmdFromDatabricks,  0, false, nullptr },
    { "",                                 nullptr,            0, false, nullptr },
    { "Settings…",                   cmdSettings,        0, false, nullptr },
    { "About",                            cmdAbout,           0, false, nullptr },
    { "Help",                             cmdHelp,            0, false, nullptr },
};

// ---------------------------------------------------------------- format on save
static void setChecked(int item, bool checked) {
    g_funcs[item]._init2Check = checked;
    npp(NPPM_SETMENUITEMCHECK, (uintptr_t)g_funcs[item]._cmdID, checked ? 1 : 0);
}

static void showFormatOnSaveChecks(void) {
    setChecked(kFosOn, g_saveFormatter.enabled());
    setChecked(kFosOff, !g_saveFormatter.enabled());
}

// Session only, as upstream: never saved, so it is off after every restart.
static void cmdFormatOnSaveOn(void) {
    if (!g_saveFormatter.enabled()) {
        NSAlert *alert = [NSAlert new];
        alert.alertStyle = NSAlertStyleWarning;
        alert.messageText = @"Turn Format on Save on?";
        alert.informativeText =
            @"Format on Save reformats a file every time you save it.\n\n"
            @"Only files with the extension .sql, or with the language set to SQL, "
            @"are formatted. All other files are left untouched.\n\n"
            @"This option switches itself off again when Nextpad++ restarts.";
        [alert addButtonWithTitle:@"Turn On"];
        NSButton *cancel = [alert addButtonWithTitle:@"Cancel"];
        cancel.keyEquivalent = @"\033";
        // Cancel is the default, as upstream's MB_DEFBUTTON2.
        alert.buttons.firstObject.keyEquivalent = @"";
        cancel.keyEquivalent = @"\r";
        if ([alert runModal] != NSAlertFirstButtonReturn) {
            showFormatOnSaveChecks();
            return;
        }
    }
    g_saveFormatter.setEnabled(true);
    showFormatOnSaveChecks();
}

static void cmdFormatOnSaveOff(void) {
    g_saveFormatter.setEnabled(false);
    showFormatOnSaveChecks();
}

// Only the buffer being saved, and only when it is the current one and SQL:
// Save All and saving a .json/.py/... file never run the formatter.
static bool isFormattableBuffer(intptr_t buffer) {
    if (!buffer || buffer != npp(NPPM_GETCURRENTBUFFERID)) return false;
    const int lang = (int)npp(NPPM_GETBUFFERLANGTYPE, (uintptr_t)buffer);
    char path[1024] = {0};   // the host copies up to 1024 bytes
    npp(NPPM_GETFULLPATHFROMBUFFERID, (uintptr_t)buffer, (intptr_t)path);
    return fsql::is_sql_file(lang, path);
}

// The whole document, even with a selection (upstream formatted only the
// selection then).
static bool formatDocument(void) {
    return applyTransform([](const std::string& s) { return format_sql(s); }, true);
}

static void onBeforeSave(intptr_t buffer) {
    if (g_saveFormatter.onBeforeSave(buffer, isFormattableBuffer(buffer)) == fsql::SaveFormatter::Action::FormatNow)
        formatDocument();
}

// Fallback for a host without NPPN_FILEBEFORESAVE: once the save has
// finished, format and save again. Deferred, so the host's save (and a tab
// close that started it) completes first; the buffer is checked again then.
static void onSaved(intptr_t buffer) {
    if (g_saveFormatter.onSaved(buffer, isFormattableBuffer(buffer)) != fsql::SaveFormatter::Action::FormatAndResave)
        return;
    dispatch_async(dispatch_get_main_queue(), ^{
        if (!g_saveFormatter.enabled() || !isFormattableBuffer(buffer)) return;
        if (!formatDocument()) return;
        g_saveFormatter.beginResave();
        npp(NPPM_SAVECURRENTFILE);
        g_saveFormatter.endResave();
    });
}

// ---------------------------------------------------------------- settings, about, help
static void cmdSettings(void) {
    FormatSettings edited = g_settings;
    if (!fsql_show_settings_window(edited, profilesDir())) return;
    g_settings = edited;
    if (!saveSettings()) {
        NSAlert *alert = [NSAlert new];
        alert.messageText = @"The settings could not be saved.";
        alert.informativeText = [NSString stringWithFormat:@"They apply until Nextpad++ quits. File: %s", iniPath().c_str()];
        [alert runModal];
    }
}

static void cmdAbout(void) {
    NSAlert *alert = [NSAlert new];
    alert.messageText = @(PLUGIN_NAME);
    alert.informativeText = [NSString stringWithFormat:
        @"Version %s for Nextpad++ (macOS), based on Datamodder SQL Formatter %s for Notepad++.\n\n"
        @"A SQL formatter and converter: format and minify SQL in seven dialects "
        @"(ANSI, Snowflake, PostgreSQL, MS SQL, MySQL, SQLite, Databricks), convert between "
        @"them, paste lists, and convert quotes, comments, booleans and number formats.\n\n"
        @"By Datamodder. Distributed under the MIT license.",
        FORMATSQL_PORT_VERSION, FORMATSQL_UPSTREAM_VERSION];

    // Clickable links, one per line, sized to their text.
    NSTextView *links = [[NSTextView alloc] initWithFrame:NSMakeRect(0, 0, 220, 10)];
    links.editable = NO;
    links.drawsBackground = NO;
    links.textContainerInset = NSZeroSize;
    NSMutableAttributedString *text = [NSMutableAttributedString new];
    NSMutableParagraphStyle *centered = [NSMutableParagraphStyle new];
    centered.alignment = NSTextAlignmentCenter;
    centered.paragraphSpacing = 3;
    NSDictionary *plain = @{ NSFontAttributeName: [NSFont systemFontOfSize:NSFont.smallSystemFontSize],
                             NSParagraphStyleAttributeName: centered };
    auto addLink = [&](NSString *label, NSString *url) {
        if (text.length)
            [text appendAttributedString:[[NSAttributedString alloc] initWithString:@"\n" attributes:plain]];
        NSMutableDictionary *attrs = [plain mutableCopy];
        attrs[NSLinkAttributeName] = [NSURL URLWithString:url];
        attrs[NSToolTipAttributeName] = url;
        [text appendAttributedString:[[NSAttributedString alloc] initWithString:label attributes:attrs]];
    };
    addLink(@"Plugin page and online playground", @"https://datamodder.com/utils/sql-formatter");
    addLink(@"Source code (Notepad++ plugin)", @"https://github.com/dm-utils/formatsql");
    addLink(@"Source code (macOS port)", @"https://github.com/nextpad-plus-plus-plugins/FormatSQL.macos");
    [links.textStorage setAttributedString:text];
    [links.layoutManager ensureLayoutForTextContainer:links.textContainer];
    NSRect used = [links.layoutManager usedRectForTextContainer:links.textContainer];
    [links setFrameSize:NSMakeSize(220, ceil(used.size.height) + 2)];
    alert.accessoryView = links;
    [alert runModal];
}

// Opens help.txt, installed next to the plugin, as a document.
static void cmdHelp(void) {
    Dl_info info{};
    if (!dladdr((const void *)&cmdHelp, &info) || !info.dli_fname) return;
    std::string path = info.dli_fname;
    path = path.substr(0, path.find_last_of('/') + 1) + "help.txt";
    npp(NPPM_DOOPEN, 0, (intptr_t)path.c_str());
}

// ---------------------------------------------------------------- menu
static NSMenu *findPluginMenu(NSMenu *root) {
    for (NSMenuItem *item in root.itemArray) {
        if ([item.title isEqualToString:@(PLUGIN_NAME)] && item.submenu) return item.submenu;
        if (item.submenu)
            if (NSMenu *found = findPluginMenu(item.submenu)) return found;
    }
    return nil;
}

// Rebuilds the flat menu the host made from g_funcs into upstream's layout:
// Format on Save, Paste List, Number Format, Quotes, Boolean, Change Casing,
// Comment Style and Dialects become submenus. The host's items are moved,
// not copied, so their command ids, checkmarks and shortcuts stay.
static void installSubmenus(void) {
    NSMenu *menu = NSApp.mainMenu ? findPluginMenu(NSApp.mainMenu) : nil;
    if (!menu) return;
    NSMenuItem *items[kItemCount] = {};
    for (NSMenuItem *item in menu.itemArray)
        for (int i = 0; i < kItemCount; ++i)
            if (g_funcs[i]._pFunc && g_funcs[i]._cmdID && item.tag == g_funcs[i]._cmdID) items[i] = item;
    for (int i = 0; i < kItemCount; ++i)
        if (g_funcs[i]._pFunc && !items[i]) return;   // not the menu we expect: leave it flat

    [menu removeAllItems];
    auto add = [&](NSMenu *to, int i, NSString *title) {
        if (title) items[i].title = title;
        [to addItem:items[i]];
    };
    auto submenu = [&](NSString *title) {
        NSMenuItem *parent = [[NSMenuItem alloc] initWithTitle:title action:nil keyEquivalent:@""];
        parent.submenu = [[NSMenu alloc] initWithTitle:title];
        [menu addItem:parent];
        return parent.submenu;
    };
    NSString *arrow = @"→";

    add(menu, kFormat, nil);
    add(menu, kMinify, nil);
    add(menu, kFormatCopy, nil);
    NSMenu *fos = submenu(@"Format on Save");
    add(fos, kFosOn, @"On");
    add(fos, kFosOff, @"Off");
    [menu addItem:NSMenuItem.separatorItem];

    NSMenu *paste = submenu(@"Paste List");
    add(paste, kPasteLines, @"Each value on its own line  (a, ↵ b, ↵ c)");
    [paste addItem:NSMenuItem.separatorItem];
    add(paste, kPasteComma, @"Comma  (a,b,c)");
    add(paste, kPasteCommaSpace, @"Comma + space  (a, b, c)");
    add(paste, kPasteSpace, @"Space  (a b c)");
    [menu addItem:NSMenuItem.separatorItem];

    NSMenu *num = submenu(@"Number Format");
    add(num, kNlEn, [NSString stringWithFormat:@"NL %@ EN  (1.234,56 %@ 1,234.56)", arrow, arrow]);
    add(num, kEnNl, [NSString stringWithFormat:@"EN %@ NL  (1,234.56 %@ 1.234,56)", arrow, arrow]);
    [num addItem:NSMenuItem.separatorItem];
    add(num, kFrEn, [NSString stringWithFormat:@"FR/BE %@ EN  (1 234,56 %@ 1,234.56)", arrow, arrow]);
    add(num, kEnFr, [NSString stringWithFormat:@"EN %@ FR/BE  (1,234.56 %@ 1 234,56)", arrow, arrow]);
    [num addItem:NSMenuItem.separatorItem];
    add(num, kRemoveThousands, [NSString stringWithFormat:@"Remove thousands  (1.234 / 1,234 %@ 1234)", arrow]);

    NSMenu *q = submenu(@"Quotes");
    add(q, kDqSq, [NSString stringWithFormat:@"Double %@ single  (\" %@ ')", arrow, arrow]);
    add(q, kSqDq, [NSString stringWithFormat:@"Single %@ double  (' %@ \")", arrow, arrow]);
    [q addItem:NSMenuItem.separatorItem];
    add(q, kBtSq, [NSString stringWithFormat:@"Backtick %@ single  (` %@ ')", arrow, arrow]);
    add(q, kSqBt, [NSString stringWithFormat:@"Single %@ backtick  (' %@ `)", arrow, arrow]);
    [q addItem:NSMenuItem.separatorItem];
    add(q, kDqBt, [NSString stringWithFormat:@"Double %@ backtick  (\" %@ `)", arrow, arrow]);
    add(q, kBtDq, [NSString stringWithFormat:@"Backtick %@ double  (` %@ \")", arrow, arrow]);

    NSMenu *b = submenu(@"Boolean");
    add(b, kBoolInt, [NSString stringWithFormat:@"TRUE/FALSE %@ 1/0", arrow]);
    add(b, kIntBool, [NSString stringWithFormat:@"1/0 %@ TRUE/FALSE", arrow]);

    NSMenu *k = submenu(@"Change Casing (excl. string literals)");
    add(k, kLower, @"lowercase");
    add(k, kUpper, @"UPPERCASE");

    NSMenu *c = submenu(@"Comment Style");
    add(c, kDashBlock, [NSString stringWithFormat:@"-- %@ /* */", arrow]);
    add(c, kBlockDash, [NSString stringWithFormat:@"/* */ %@ --", arrow]);
    [c addItem:NSMenuItem.separatorItem];
    add(c, kHashDash, [NSString stringWithFormat:@"# %@ --  (MySQL %@ standard)", arrow, arrow]);
    add(c, kDashHash, [NSString stringWithFormat:@"-- %@ #  (standard %@ MySQL)", arrow, arrow]);
    [c addItem:NSMenuItem.separatorItem];
    add(c, kStrip, @"Strip comments");

    NSMenu *d = submenu(@"Dialects");
    NSMenuItem *header = [[NSMenuItem alloc] initWithTitle:@"Convert to the dialect set in Settings, from:"
                                                    action:nil keyEquivalent:@""];
    header.enabled = NO;
    [d addItem:header];
    [d addItem:NSMenuItem.separatorItem];
    add(d, kFromAnsi, @"ANSI  (generic)");
    add(d, kFromSnowflake, @"Snowflake");
    add(d, kFromPostgres, @"PostgreSQL");
    add(d, kFromMssql, @"MS SQL  (T-SQL)");
    add(d, kFromMysql, @"MySQL / MariaDB");
    add(d, kFromSqlite, @"SQLite");
    add(d, kFromDatabricks, @"Databricks  (Spark SQL)");

    [menu addItem:NSMenuItem.separatorItem];
    add(menu, kSettings, nil);
    add(menu, kAbout, nil);
    add(menu, kHelp, nil);
}

// ---------------------------------------------------------------- exports
extern "C" {

NPP_EXPORT void setInfo(struct NppData data) {
    g_npp = data;
    loadSettings();
}

NPP_EXPORT const char *getName(void) { return PLUGIN_NAME; }

NPP_EXPORT struct FuncItem *getFuncsArray(int *nbF) {
    *nbF = kItemCount;
    return g_funcs;
}

NPP_EXPORT void beNotified(struct SCNotification *n) {
    switch (n->nmhdr.code) {
        case NPPN_READY:
            installSubmenus();
            break;
        case NPPN_FILEBEFORESAVE:
            onBeforeSave((intptr_t)n->nmhdr.idFrom);
            break;
        case NPPN_FILESAVED:
            onSaved((intptr_t)n->nmhdr.idFrom);
            break;
    }
}

NPP_EXPORT intptr_t messageProc(uint32_t, uintptr_t, intptr_t) { return 0; }

}
