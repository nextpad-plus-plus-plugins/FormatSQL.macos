// The Settings window: upstream's settings dialog (src/settings.rc and
// src/settings_dialog.cpp) rebuilt in AppKit. A list of pages on the left
// (Dialect, Structure, Casing, Columns, Alignment, Spacing, JOINs, FQDN,
// Profiles), the page on the right, Save and Cancel below. The window edits a
// copy of the settings; only Save hands it back.
#import <Cocoa/Cocoa.h>
#include <algorithm>
#include <fstream>
#include <sstream>
#include <vector>
#include "SettingsWindow.h"
#include "core/Profiles.h"
#include "engine/settings_io.h"

static NSString *const kTitle = @"Datamodder SQL Formatter";

static std::string readFile(const std::string& path) {
    std::ifstream f(path, std::ios::binary);
    if (!f) return "";
    std::ostringstream ss;
    ss << f.rdbuf();
    std::string s = ss.str();
    return s.size() > 512 * 1024 ? "" : s;   // upstream's size limit
}

static bool writeFile(const std::string& path, const std::string& content) {
    std::ofstream f(path, std::ios::binary | std::ios::trunc);
    if (!f) return false;
    f << content;
    return (bool)f;
}

static void showMessage(NSWindow *over, NSString *text, NSString *info) {
    NSAlert *alert = [NSAlert new];
    alert.messageText = text;
    if (info) alert.informativeText = info;
    (void)over;
    [alert runModal];
}

static NSString *const kDialectDescriptions[] = {
    @"Standard SQL \u2014 generic and cross-platform. Good starting point for any database.",
    @"Snowflake \u2014 uppercase convention, QUALIFY, FLATTEN, LATERAL, semi-structured (:field) syntax.",
    @"PostgreSQL \u2014 lowercase convention, ::cast, RETURNING, ON CONFLICT, $n parameters.",
    @"MS SQL (T-SQL) \u2014 uppercase convention, TOP, NOLOCK hints, [bracket] identifiers.",
    @"MySQL / MariaDB \u2014 uppercase convention, LIMIT, backtick identifiers, MySQL functions.",
    @"SQLite \u2014 lowercase convention, lightweight single-file database, no stored procedures.",
    @"Databricks (Spark SQL) \u2014 uppercase convention, Delta Lake, OPTIMIZE, VACUUM, MERGE INTO.",
};

// Upstream's "Apply dialect defaults".
static void applyDialectPreset(FormatSettings& s, Dialect d) {
    s.dialect = d;
    switch (d) {
    case Dialect::ANSI:       s.kw_case = KeywordCase::Upper; s.fn_case = KeywordCase::Upper;    s.id_case = IdentCase::Lower;    break;
    case Dialect::Snowflake:  s.kw_case = KeywordCase::Upper; s.fn_case = KeywordCase::Upper;    s.id_case = IdentCase::Preserve; break;
    case Dialect::PostgreSQL: s.kw_case = KeywordCase::Lower; s.fn_case = KeywordCase::Lower;    s.id_case = IdentCase::Lower;    break;
    case Dialect::MSSQL:      s.kw_case = KeywordCase::Upper; s.fn_case = KeywordCase::Preserve; s.id_case = IdentCase::Preserve; break;
    case Dialect::MySQL:      s.kw_case = KeywordCase::Upper; s.fn_case = KeywordCase::Upper;    s.id_case = IdentCase::Preserve; break;
    case Dialect::SQLite:     s.kw_case = KeywordCase::Lower; s.fn_case = KeywordCase::Lower;    s.id_case = IdentCase::Lower;    break;
    case Dialect::Databricks: s.kw_case = KeywordCase::Upper; s.fn_case = KeywordCase::Upper;    s.id_case = IdentCase::Preserve; break;
    }
}

enum { kPageDialect, kPageStructure, kPageCasing, kPageColumns, kPageAlignment,
       kPageSpacing, kPageJoins, kPageFqdn, kPageProfiles, kPageCount };
static NSString *const kPageNames[kPageCount] = {
    @"Dialect", @"Structure", @"Casing", @"Columns", @"Alignment", @"Spacing", @"JOINs", @"FQDN", @"Profiles" };

@interface FSQLSettingsController : NSObject <NSTableViewDataSource, NSTableViewDelegate, NSWindowDelegate>
@end

@implementation FSQLSettingsController {
@public
    FormatSettings _s;
    std::string _profilesDir;
    NSWindow *_window;
    NSTableView *_nav;
    NSView *_pageHost;
    NSView *_pages[kPageCount];
    std::vector<std::string> _profiles;
    NSTableView *_profileList;
    NSTextField *_profileName;
    NSMutableArray<NSArray<NSButton *> *> *_radioGroups;

    // Dialect
    NSArray<NSButton *> *_dialect;
    NSTextField *_dialectDesc;
    // Structure
    NSArray<NSButton *> *_caseStmt;     // Preserve, Expand, Expand joined, Inline
    NSButton *_alignCaseWhen, *_cteNl, *_cteIndent, *_subIndent, *_semiAdd;
    NSArray<NSButton *> *_semiPos;      // Preserve, Same line, Own line, Remove
    // Casing
    NSArray<NSButton *> *_kwCase, *_fnCase, *_idCase;   // Preserve, Lower, Upper
    // Columns
    NSButton *_splitCols, *_alignAliases;
    NSArray<NSButton *> *_commaPos;     // Before, After
    NSArray<NSButton *> *_aliasOp;      // Preserve, Add, Remove
    NSArray<NSButton *> *_aliasCase;    // lower, UPPER
    NSStackView *_aliasCaseRow;
    // Alignment
    NSButton *_alignKeywords, *_alignJoinOn;
    // Spacing
    NSArray<NSButton *> *_spcOps, *_spcFns;   // Preserve, Add, Remove
    NSButton *_blankBetween;
    NSArray<NSButton *> *_blankLines;   // Preserve, Merge, Remove
    NSTextField *_maxLength, *_inListWrap;
    // JOINs
    NSButton *_stripInnerOuter;
    // FQDN
    NSTextField *_fqdnDb, *_fqdnSchema;
}

// ── building blocks ─────────────────────────────────────────────────────────

- (NSButton *)check:(NSString *)title {
    return [NSButton checkboxWithTitle:title target:self action:@selector(controlChanged:)];
}

// A radio group. Groups are kept exclusive by controlChanged:, not by AppKit's
// same-superview grouping, so a group's buttons can sit in different rows.
- (NSArray<NSButton *> *)radioGroup:(NSArray<NSString *> *)titles {
    NSMutableArray *buttons = [NSMutableArray array];
    for (NSString *t in titles)
        [buttons addObject:[NSButton radioButtonWithTitle:t target:self action:@selector(controlChanged:)]];
    if (!_radioGroups) _radioGroups = [NSMutableArray array];
    [_radioGroups addObject:buttons];
    return buttons;
}

- (NSStackView *)radios:(NSArray<NSString *> *)titles vertical:(BOOL)vertical into:(NSArray<NSButton *> * __strong *)out {
    NSArray<NSButton *> *buttons = [self radioGroup:titles];
    *out = buttons;
    NSStackView *stack = [NSStackView stackViewWithViews:buttons];
    stack.orientation = vertical ? NSUserInterfaceLayoutOrientationVertical : NSUserInterfaceLayoutOrientationHorizontal;
    stack.alignment = vertical ? NSLayoutAttributeLeading : NSLayoutAttributeFirstBaseline;
    stack.spacing = vertical ? 6 : 18;
    return stack;
}

- (NSStackView *)column:(NSArray<NSView *> *)views {
    NSStackView *stack = [NSStackView stackViewWithViews:views];
    stack.orientation = NSUserInterfaceLayoutOrientationVertical;
    stack.alignment = NSLayoutAttributeLeading;
    stack.spacing = 8;
    return stack;
}

- (NSStackView *)row:(NSArray<NSView *> *)views {
    NSStackView *stack = [NSStackView stackViewWithViews:views];
    stack.orientation = NSUserInterfaceLayoutOrientationHorizontal;
    stack.alignment = NSLayoutAttributeFirstBaseline;
    stack.spacing = 8;
    return stack;
}

- (NSBox *)group:(NSString *)title views:(NSArray<NSView *> *)views {
    NSBox *box = [NSBox new];
    box.title = title;
    box.translatesAutoresizingMaskIntoConstraints = NO;
    NSStackView *inner = [self column:views];
    inner.translatesAutoresizingMaskIntoConstraints = NO;
    [box.contentView addSubview:inner];
    [NSLayoutConstraint activateConstraints:@[
        [inner.topAnchor constraintEqualToAnchor:box.contentView.topAnchor constant:8],
        [inner.leadingAnchor constraintEqualToAnchor:box.contentView.leadingAnchor constant:10],
        [inner.trailingAnchor constraintLessThanOrEqualToAnchor:box.contentView.trailingAnchor constant:-10],
        [inner.bottomAnchor constraintEqualToAnchor:box.contentView.bottomAnchor constant:-10],
    ]];
    [box.widthAnchor constraintEqualToConstant:460].active = YES;
    return box;
}

- (NSTextField *)note:(NSString *)text {
    NSTextField *label = [NSTextField wrappingLabelWithString:text];
    label.textColor = NSColor.secondaryLabelColor;
    label.font = [NSFont systemFontOfSize:NSFont.smallSystemFontSize];
    label.preferredMaxLayoutWidth = 440;
    return label;
}

- (NSTextField *)numberField {
    NSTextField *field = [NSTextField textFieldWithString:@"0"];
    NSNumberFormatter *f = [NSNumberFormatter new];
    f.allowsFloats = NO;
    f.minimum = @0;
    f.maximum = @9999;
    field.formatter = f;
    field.alignment = NSTextAlignmentCenter;
    [field.widthAnchor constraintEqualToConstant:60].active = YES;
    return field;
}

- (NSTextField *)textField {
    NSTextField *field = [NSTextField textFieldWithString:@""];
    [field.widthAnchor constraintEqualToConstant:220].active = YES;
    return field;
}

- (NSButton *)button:(NSString *)title action:(SEL)action {
    return [NSButton buttonWithTitle:title target:self action:action];
}

- (NSView *)page:(NSArray<NSView *> *)views {
    NSView *page = [NSView new];
    page.translatesAutoresizingMaskIntoConstraints = NO;
    NSStackView *stack = [self column:views];
    stack.spacing = 14;
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    [page addSubview:stack];
    [NSLayoutConstraint activateConstraints:@[
        [stack.topAnchor constraintEqualToAnchor:page.topAnchor],
        [stack.leadingAnchor constraintEqualToAnchor:page.leadingAnchor],
        [stack.trailingAnchor constraintLessThanOrEqualToAnchor:page.trailingAnchor],
        [stack.bottomAnchor constraintLessThanOrEqualToAnchor:page.bottomAnchor],
    ]];
    return page;
}

static void selectRadio(NSArray<NSButton *> *group, NSUInteger index) {
    for (NSUInteger i = 0; i < group.count; ++i)
        group[i].state = i == index ? NSControlStateValueOn : NSControlStateValueOff;
}
static NSUInteger selectedRadio(NSArray<NSButton *> *group) {
    for (NSUInteger i = 0; i < group.count; ++i)
        if (group[i].state == NSControlStateValueOn) return i;
    return 0;
}
static void setCheck(NSButton *b, bool on) { b.state = on ? NSControlStateValueOn : NSControlStateValueOff; }
static bool checked(NSButton *b) { return b.state == NSControlStateValueOn; }

// ── pages ───────────────────────────────────────────────────────────────────

- (void)buildPages {
    NSStackView *dialects = [self radios:@[@"ANSI  (generic)", @"Snowflake", @"PostgreSQL", @"MS SQL  (T-SQL)",
                                            @"MySQL  /  MariaDB", @"SQLite", @"Databricks  (Spark SQL)"]
                                vertical:YES into:&_dialect];
    _dialectDesc = [NSTextField wrappingLabelWithString:@""];
    _dialectDesc.preferredMaxLayoutWidth = 430;
    [_dialectDesc.widthAnchor constraintEqualToConstant:430].active = YES;
    _pages[kPageDialect] = [self page:@[
        [self group:@"SQL Dialect" views:@[
            dialects, _dialectDesc,
            [self button:@"Apply Dialect Defaults" action:@selector(applyDialectDefaults:)],
            [self note:@"Adjusts keyword casing and other defaults for the selected dialect. "
                       @"The dialect is also the target of Plugins > Datamodder SQL Formatter > Dialects."]]]]];

    NSStackView *caseRadios = [self radios:@[@"Preserve", @"Expand  (each keyword on own line)",
                                              @"Expand joined  (WHEN \u2026 THEN on one line)", @"Inline  (all on one line)"]
                                  vertical:YES into:&_caseStmt];
    _alignCaseWhen = [self check:@"Align THEN columns  (Expand joined only)"];
    NSStackView *alignRow = [self row:@[_alignCaseWhen]];
    alignRow.edgeInsets = NSEdgeInsetsMake(0, 18, 0, 0);
    _cteNl = [self check:@"Each CTE on a new line"];
    _cteIndent = [self check:@"Indent CTE body"];
    _subIndent = [self check:@"Indent subqueries relative to parent"];
    _semiAdd = [self check:@"Add if missing"];
    NSStackView *semi = [self radios:@[@"Preserve", @"Same line as last clause", @"Own line", @"Remove semicolons"]
                            vertical:YES into:&_semiPos];
    _pages[kPageStructure] = [self page:@[
        [self group:@"CASE statements" views:@[caseRadios, alignRow]],
        [self group:@"CTEs  (WITH clauses)" views:@[_cteNl, _cteIndent]],
        [self group:@"Subqueries" views:@[_subIndent]],
        [self group:@"Semicolons  (for execution)" views:@[_semiAdd, semi]]]];

    NSArray *pul = @[@"Preserve", @"Lowercase", @"Uppercase"];
    _pages[kPageCasing] = [self page:@[
        [self group:@"Keywords" views:@[[self radios:pul vertical:NO into:&_kwCase]]],
        [self group:@"Functions" views:@[[self radios:pul vertical:NO into:&_fnCase]]],
        [self group:@"Identifiers  (table and column names)" views:@[[self radios:pul vertical:NO into:&_idCase]]]]];

    _splitCols = [self check:@"Split columns onto separate lines"];
    NSStackView *comma = [self radios:@[@"Before column  (, col)", @"After column  (col ,)"] vertical:NO into:&_commaPos];
    _alignAliases = [self check:@"Align AS keywords in SELECT lists  (comma before only)"];
    // The AS keyword's casing sits on the "Add AS keyword" line, as upstream.
    _aliasOp = [self radioGroup:@[@"Preserve", @"Add AS keyword", @"Remove AS keyword"]];
    _aliasCaseRow = [self radios:@[@"lowercase", @"UPPERCASE"] vertical:NO into:&_aliasCase];
    NSStackView *addRow = [self row:@[_aliasOp[1], _aliasCaseRow]];
    addRow.spacing = 24;
    NSStackView *aliasOps = [self column:@[_aliasOp[0], addRow, _aliasOp[2]]];
    aliasOps.spacing = 6;
    _pages[kPageColumns] = [self page:@[
        [self group:@"Columns" views:@[_splitCols,
            [self row:@[[NSTextField labelWithString:@"Comma position:"], comma]], _alignAliases]],
        [self group:@"Column aliases" views:@[aliasOps]]]];

    _alignKeywords = [self check:@"Right-align keywords to SELECT width"];
    _alignJoinOn = [self check:@"Align ON / AND / OR to end of JOIN"];
    _pages[kPageAlignment] = [self page:@[[self group:@"Alignment" views:@[_alignKeywords, _alignJoinOn]]]];

    NSArray *par = @[@"Preserve", @"Add", @"Remove"];
    _blankBetween = [self check:@"Blank line between clauses"];
    _maxLength = [self numberField];
    _inListWrap = [self numberField];
    _pages[kPageSpacing] = [self page:@[
        [self group:@"Spaces around operators  (a = b)" views:@[[self radios:par vertical:NO into:&_spcOps]]],
        [self group:@"Spaces inside function calls  (count( * ))" views:@[[self radios:par vertical:NO into:&_spcFns]]],
        [self group:@"Blank lines" views:@[_blankBetween,
            [NSTextField labelWithString:@"Blank lines between statements:"],
            [self radios:@[@"Preserve", @"Merge to 1", @"Remove all"] vertical:NO into:&_blankLines]]],
        [self group:@"Line length" views:@[
            [self row:@[[NSTextField labelWithString:@"Max line length  (0 = no limit):"], _maxLength]],
            [self row:@[[NSTextField labelWithString:@"Wrap IN (\u2026) lists when line > N chars  (0 = off):"], _inListWrap]]]]]];

    _stripInnerOuter = [self check:@"Remove INNER / OUTER  (LEFT OUTER JOIN \u2192 LEFT JOIN)"];
    _pages[kPageJoins] = [self page:@[[self group:@"JOINs" views:@[_stripInnerOuter]]]];

    _fqdnDb = [self textField];
    _fqdnSchema = [self textField];
    NSGridView *grid = [NSGridView gridViewWithViews:@[
        @[[NSTextField labelWithString:@"Database (optional):"], _fqdnDb],
        @[[NSTextField labelWithString:@"Schema:"], _fqdnSchema]]];
    grid.rowSpacing = 8;
    [grid columnAtIndex:0].xPlacement = NSGridCellPlacementTrailing;
    grid.rowAlignment = NSGridRowAlignmentFirstBaseline;
    _pages[kPageFqdn] = [self page:@[[self group:@"Fully Qualified Object Names" views:@[grid,
        [self note:@"Fill in at least a schema. Unqualified tables in FROM / JOIN are automatically prefixed."]]]]];

    _profileList = [NSTableView new];
    NSTableColumn *col = [[NSTableColumn alloc] initWithIdentifier:@"name"];
    col.width = 260;
    [_profileList addTableColumn:col];
    _profileList.headerView = nil;
    _profileList.dataSource = self;
    _profileList.delegate = self;
    _profileList.target = self;
    _profileList.doubleAction = @selector(loadProfile:);
    NSScrollView *scroll = [NSScrollView new];
    scroll.documentView = _profileList;
    scroll.hasVerticalScroller = YES;
    scroll.borderType = NSBezelBorder;
    [scroll.widthAnchor constraintEqualToConstant:280].active = YES;
    [scroll.heightAnchor constraintEqualToConstant:130].active = YES;
    NSStackView *listButtons = [self column:@[[self button:@"Load" action:@selector(loadProfile:)],
                                              [self button:@"Delete" action:@selector(deleteProfile:)]]];
    NSStackView *listRow = [NSStackView stackViewWithViews:@[scroll, listButtons]];
    listRow.alignment = NSLayoutAttributeTop;
    _profileName = [self textField];
    _pages[kPageProfiles] = [self page:@[
        [self group:@"Saved profiles" views:@[listRow]],
        [self group:@"Save current settings as profile" views:@[
            [self row:@[[NSTextField labelWithString:@"Name:"], _profileName,
                        [self button:@"Save" action:@selector(saveProfile:)]]]]],
        [self row:@[[self button:@"Export to JSON\u2026" action:@selector(exportJson:)],
                    [self button:@"Import from JSON\u2026" action:@selector(importJson:)]]],
        [self group:@"Export / import settings as .ini  (for CLI & web playground)" views:@[
            [self row:@[[self button:@"Export as INI\u2026" action:@selector(exportIni:)],
                        [self button:@"Import from INI\u2026" action:@selector(importIni:)]]]]]]];
}

- (void)buildWindow {
    _window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 660, 560)
                                          styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable
                                            backing:NSBackingStoreBuffered defer:NO];
    _window.title = [kTitle stringByAppendingString:@" \u2014 Settings"];
    _window.releasedWhenClosed = NO;
    _window.delegate = self;
    NSView *content = _window.contentView;

    _nav = [NSTableView new];
    NSTableColumn *col = [[NSTableColumn alloc] initWithIdentifier:@"page"];
    [_nav addTableColumn:col];
    _nav.headerView = nil;
    _nav.style = NSTableViewStyleSourceList;
    _nav.dataSource = self;
    _nav.delegate = self;
    NSScrollView *navScroll = [NSScrollView new];
    navScroll.documentView = _nav;
    navScroll.borderType = NSBezelBorder;
    navScroll.translatesAutoresizingMaskIntoConstraints = NO;
    [content addSubview:navScroll];

    _pageHost = [NSView new];
    _pageHost.translatesAutoresizingMaskIntoConstraints = NO;
    [content addSubview:_pageHost];

    NSButton *save = [self button:@"Save" action:@selector(save:)];
    save.keyEquivalent = @"\r";
    NSButton *cancel = [self button:@"Cancel" action:@selector(cancel:)];
    cancel.keyEquivalent = @"\033";
    NSStackView *buttons = [self row:@[cancel, save]];
    buttons.translatesAutoresizingMaskIntoConstraints = NO;
    [content addSubview:buttons];

    [NSLayoutConstraint activateConstraints:@[
        [navScroll.topAnchor constraintEqualToAnchor:content.topAnchor constant:16],
        [navScroll.leadingAnchor constraintEqualToAnchor:content.leadingAnchor constant:16],
        [navScroll.widthAnchor constraintEqualToConstant:130],
        [navScroll.bottomAnchor constraintEqualToAnchor:buttons.topAnchor constant:-16],
        [_pageHost.topAnchor constraintEqualToAnchor:content.topAnchor constant:16],
        [_pageHost.leadingAnchor constraintEqualToAnchor:navScroll.trailingAnchor constant:18],
        [_pageHost.trailingAnchor constraintEqualToAnchor:content.trailingAnchor constant:-16],
        [_pageHost.bottomAnchor constraintEqualToAnchor:buttons.topAnchor constant:-16],
        [buttons.trailingAnchor constraintEqualToAnchor:content.trailingAnchor constant:-16],
        [buttons.bottomAnchor constraintEqualToAnchor:content.bottomAnchor constant:-16],
    ]];

    [self buildPages];
    for (int i = 0; i < kPageCount; ++i) {
        NSView *p = _pages[i];
        [_pageHost addSubview:p];
        [NSLayoutConstraint activateConstraints:@[
            [p.topAnchor constraintEqualToAnchor:_pageHost.topAnchor],
            [p.leadingAnchor constraintEqualToAnchor:_pageHost.leadingAnchor],
            [p.trailingAnchor constraintEqualToAnchor:_pageHost.trailingAnchor],
            [p.bottomAnchor constraintLessThanOrEqualToAnchor:_pageHost.bottomAnchor],
        ]];
    }
    [_nav reloadData];
    [_nav selectRowIndexes:[NSIndexSet indexSetWithIndex:0] byExtendingSelection:NO];
    [self showPage:0];
    [self refreshProfiles];
}

- (void)showPage:(NSInteger)index {
    for (int i = 0; i < kPageCount; ++i) _pages[i].hidden = i != index;
}

- (void)selectPage:(NSInteger)index {
    [_nav selectRowIndexes:[NSIndexSet indexSetWithIndex:(NSUInteger)index] byExtendingSelection:NO];
    [self showPage:index];
}

// ── settings <-> controls ───────────────────────────────────────────────────

- (void)settingsToUi {
    selectRadio(_dialect, (NSUInteger)_s.dialect);
    [self updateDialectDescription];

    selectRadio(_kwCase, (NSUInteger)_s.kw_case);
    selectRadio(_fnCase, (NSUInteger)_s.fn_case);
    selectRadio(_idCase, (NSUInteger)_s.id_case);

    setCheck(_splitCols, _s.split_cols);
    setCheck(_alignAliases, _s.align_aliases);
    selectRadio(_commaPos, _s.comma_pos == CommaPos::Before ? 0 : 1);
    selectRadio(_aliasOp, _s.alias_op == AliasOp::LeaveAsIs ? 0 : _s.alias_op == AliasOp::Add ? 1 : 2);
    selectRadio(_aliasCase, _s.alias_case == AliasCase::Lower ? 0 : 1);
    [self updateAliasCase];

    setCheck(_alignKeywords, _s.align_keywords);
    setCheck(_alignJoinOn, _s.align_join_on);

    selectRadio(_caseStmt, _s.case_stmt == CaseStmt::LeaveAsIs ? 0 : _s.case_stmt == CaseStmt::Expand ? 1 :
                           _s.case_stmt == CaseStmt::ExpandJoined ? 2 : 3);
    setCheck(_alignCaseWhen, _s.case_stmt == CaseStmt::ExpandJoined && _s.align_case_when);
    [self updateAlignCaseWhen];
    setCheck(_cteNl, _s.cte_nl);
    setCheck(_cteIndent, _s.cte_indent);
    setCheck(_subIndent, _s.sub_indent);
    setCheck(_semiAdd, _s.semi_add);
    selectRadio(_semiPos, (NSUInteger)_s.semi_pos);

    auto spc = [](SpacesOpt o) -> NSUInteger { return o == SpacesOpt::LeaveAsIs ? 0 : o == SpacesOpt::Add ? 1 : 2; };
    selectRadio(_spcOps, spc(_s.spc_operators));
    selectRadio(_spcFns, spc(_s.spc_functions));
    setCheck(_blankBetween, _s.blank_between);
    selectRadio(_blankLines, (NSUInteger)_s.blank_lines);
    _maxLength.integerValue = _s.max_length;
    _inListWrap.integerValue = _s.in_list_wrap;

    setCheck(_stripInnerOuter, _s.strip_inner_outer);

    _fqdnDb.stringValue = @(_s.fqdn_db.c_str()) ?: @"";
    _fqdnSchema.stringValue = @(_s.fqdn_schema.c_str()) ?: @"";
}

- (void)uiToSettings {
    _s.dialect = (Dialect)selectedRadio(_dialect);

    _s.kw_case = (KeywordCase)selectedRadio(_kwCase);
    _s.fn_case = (KeywordCase)selectedRadio(_fnCase);
    _s.id_case = (IdentCase)selectedRadio(_idCase);

    _s.split_cols = checked(_splitCols);
    _s.align_aliases = checked(_alignAliases);
    _s.comma_pos = selectedRadio(_commaPos) == 0 ? CommaPos::Before : CommaPos::After;
    NSUInteger ao = selectedRadio(_aliasOp);
    _s.alias_op = ao == 0 ? AliasOp::LeaveAsIs : ao == 1 ? AliasOp::Add : AliasOp::Remove;
    _s.alias_case = selectedRadio(_aliasCase) == 0 ? AliasCase::Lower : AliasCase::Upper;

    _s.align_keywords = checked(_alignKeywords);
    _s.align_join_on = checked(_alignJoinOn);

    NSUInteger cs = selectedRadio(_caseStmt);
    _s.case_stmt = cs == 0 ? CaseStmt::LeaveAsIs : cs == 1 ? CaseStmt::Expand : cs == 2 ? CaseStmt::ExpandJoined : CaseStmt::Inline;
    _s.align_case_when = _s.case_stmt == CaseStmt::ExpandJoined && checked(_alignCaseWhen);
    _s.cte_nl = checked(_cteNl);
    _s.cte_indent = checked(_cteIndent);
    _s.sub_indent = checked(_subIndent);
    _s.semi_add = checked(_semiAdd);
    _s.semi_pos = (SemicolonPos)selectedRadio(_semiPos);

    auto spc = [](NSUInteger i) { return i == 0 ? SpacesOpt::LeaveAsIs : i == 1 ? SpacesOpt::Add : SpacesOpt::Remove; };
    _s.spc_operators = spc(selectedRadio(_spcOps));
    _s.spc_functions = spc(selectedRadio(_spcFns));
    _s.blank_between = checked(_blankBetween);
    _s.blank_lines = (BlankLines)selectedRadio(_blankLines);
    _s.max_length = (int)std::max<NSInteger>(0, _maxLength.integerValue);
    _s.in_list_wrap = (int)std::max<NSInteger>(0, _inListWrap.integerValue);

    _s.strip_inner_outer = checked(_stripInnerOuter);

    _s.fqdn_db = _fqdnDb.stringValue.UTF8String ?: "";
    _s.fqdn_schema = _fqdnSchema.stringValue.UTF8String ?: "";
}

- (void)updateDialectDescription {
    _dialectDesc.stringValue = kDialectDescriptions[selectedRadio(_dialect)];
}

// "Align THEN columns" applies to Expand joined only.
- (void)updateAlignCaseWhen {
    const bool joined = selectedRadio(_caseStmt) == 2;
    _alignCaseWhen.enabled = joined;
    if (!joined) setCheck(_alignCaseWhen, false);
}

// The AS keyword's casing applies when AS is added.
- (void)updateAliasCase {
    _aliasCaseRow.hidden = selectedRadio(_aliasOp) != 1;
}

- (void)controlChanged:(id)sender {
    for (NSArray<NSButton *> *group in _radioGroups)
        if ([group containsObject:sender]) selectRadio(group, [group indexOfObject:sender]);
    if ([_dialect containsObject:sender]) [self updateDialectDescription];
    if ([_caseStmt containsObject:sender]) [self updateAlignCaseWhen];
    if ([_aliasOp containsObject:sender]) [self updateAliasCase];
}

- (void)applyDialectDefaults:(id)sender {
    [self uiToSettings];
    applyDialectPreset(_s, _s.dialect);
    [self settingsToUi];
}

// ── profiles ────────────────────────────────────────────────────────────────

- (std::string)profilePath:(const std::string &)name {
    return _profilesDir + "/" + name + ".json";
}

- (void)refreshProfiles {
    _profiles.clear();
    NSArray *files = [[NSFileManager defaultManager] contentsOfDirectoryAtPath:@(_profilesDir.c_str()) error:nil];
    for (NSString *f in files)
        if ([f.pathExtension isEqualToString:@"json"] && f.length > 5)
            _profiles.push_back(f.stringByDeletingPathExtension.UTF8String);
    std::sort(_profiles.begin(), _profiles.end());
    [_profileList reloadData];
}

- (NSString *)selectedProfile {
    NSInteger row = _profileList.selectedRow;
    if (row < 0 || (size_t)row >= _profiles.size()) return nil;
    return @(_profiles[(size_t)row].c_str());
}

- (void)loadProfile:(id)sender {
    NSString *name = [self selectedProfile];
    if (!name) return;
    std::string json = readFile([self profilePath:name.UTF8String]);
    if (json.empty()) return;
    _s = fsql::settings_from_json(json);
    [self settingsToUi];
    showMessage(_window, [NSString stringWithFormat:@"Profile \u201C%@\u201D loaded.", name],
                @"Press Save to keep these settings.");
}

- (void)saveProfile:(id)sender {
    std::string name = _profileName.stringValue.UTF8String ?: "";
    if (name.empty()) return;
    if (!fsql::valid_profile_name(name)) {
        showMessage(_window, @"That name can't be used for a profile.",
                    @"Use a name without \u201C/\u201D or \u201C:\u201D that doesn't start with a period.");
        return;
    }
    [[NSFileManager defaultManager] createDirectoryAtPath:@(_profilesDir.c_str())
                              withIntermediateDirectories:YES attributes:nil error:nil];
    [self uiToSettings];
    if (!writeFile([self profilePath:name], fsql::settings_to_json(_s)))
        showMessage(_window, @"The profile could not be saved.", nil);
    [self refreshProfiles];
}

// Moved to the Trash, so a profile deleted by mistake can be put back.
- (void)deleteProfile:(id)sender {
    NSString *name = [self selectedProfile];
    if (!name) return;
    NSAlert *alert = [NSAlert new];
    alert.messageText = [NSString stringWithFormat:@"Delete profile \u201C%@\u201D?", name];
    alert.informativeText = @"The profile file is moved to the Trash.";
    [alert addButtonWithTitle:@"Delete"];
    [alert addButtonWithTitle:@"Cancel"];
    if ([alert runModal] != NSAlertFirstButtonReturn) return;
    NSURL *url = [NSURL fileURLWithPath:@([self profilePath:name.UTF8String].c_str())];
    [[NSFileManager defaultManager] trashItemAtURL:url resultingItemURL:nil error:nil];
    [self refreshProfiles];
}

- (NSString *)savePath:(NSString *)name extension:(NSString *)ext {
    NSSavePanel *panel = [NSSavePanel savePanel];
    panel.nameFieldStringValue = [name stringByAppendingPathExtension:ext];
    panel.allowedFileTypes = @[ext];
    return [panel runModal] == NSModalResponseOK ? panel.URL.path : nil;
}

- (NSString *)openPath:(NSString *)ext {
    NSOpenPanel *panel = [NSOpenPanel openPanel];
    panel.allowedFileTypes = @[ext];
    panel.allowsOtherFileTypes = YES;
    return [panel runModal] == NSModalResponseOK ? panel.URL.path : nil;
}

- (void)exportJson:(id)sender {
    NSString *path = [self savePath:@"settings" extension:@"json"];
    if (!path) return;
    [self uiToSettings];
    if (!writeFile(path.UTF8String, fsql::settings_to_json(_s)))
        showMessage(_window, @"The file could not be written.", path);
}

- (void)importJson:(id)sender {
    NSString *path = [self openPath:@"json"];
    if (!path) return;
    std::string json = readFile(path.UTF8String);
    if (json.empty()) return;
    _s = fsql::settings_from_json(json);
    [self settingsToUi];
}

- (void)exportIni:(id)sender {
    NSString *path = [self savePath:@"formatsql-settings" extension:@"ini"];
    if (!path) return;
    [self uiToSettings];
    if (!writeFile(path.UTF8String, settings_to_ini(_s)))
        showMessage(_window, @"The file could not be written.", path);
}

- (void)importIni:(id)sender {
    NSString *path = [self openPath:@"ini"];
    if (!path) return;
    std::string ini = readFile(path.UTF8String);
    if (ini.empty()) return;
    _s = settings_from_ini(ini);
    [self settingsToUi];
}

// ── tables ──────────────────────────────────────────────────────────────────

- (NSInteger)numberOfRowsInTableView:(NSTableView *)tableView {
    return tableView == _nav ? kPageCount : (NSInteger)_profiles.size();
}

- (NSView *)tableView:(NSTableView *)tableView viewForTableColumn:(NSTableColumn *)column row:(NSInteger)row {
    NSTableCellView *cell = [tableView makeViewWithIdentifier:@"cell" owner:self];
    if (!cell) {
        cell = [NSTableCellView new];
        cell.identifier = @"cell";
        NSTextField *label = [NSTextField labelWithString:@""];
        label.translatesAutoresizingMaskIntoConstraints = NO;
        label.lineBreakMode = NSLineBreakByTruncatingTail;
        [cell addSubview:label];
        cell.textField = label;
        [NSLayoutConstraint activateConstraints:@[
            [label.leadingAnchor constraintEqualToAnchor:cell.leadingAnchor constant:4],
            [label.trailingAnchor constraintEqualToAnchor:cell.trailingAnchor constant:-4],
            [label.centerYAnchor constraintEqualToAnchor:cell.centerYAnchor],
        ]];
    }
    if (tableView == _nav) cell.textField.stringValue = kPageNames[row];
    else cell.textField.stringValue = @(_profiles[(size_t)row].c_str()) ?: @"";
    return cell;
}

- (void)tableViewSelectionDidChange:(NSNotification *)notification {
    if (notification.object == _nav && _nav.selectedRow >= 0) [self showPage:_nav.selectedRow];
}

// ── Save / Cancel ───────────────────────────────────────────────────────────

- (void)save:(id)sender {
    [self uiToSettings];
    // A database name without a schema is almost certainly a mistake.
    if (!_s.fqdn_db.empty() && _s.fqdn_schema.empty()) {
        showMessage(_window, @"If a database name is filled in, a schema name must also be provided.",
                    @"Use only the Schema field if you want to prefix without a database name.");
        [self selectPage:kPageFqdn];
        return;
    }
    [NSApp stopModalWithCode:NSModalResponseOK];
}

- (void)cancel:(id)sender {
    [NSApp stopModalWithCode:NSModalResponseCancel];
}

- (void)windowWillClose:(NSNotification *)notification {
    if (NSApp.modalWindow == _window) [NSApp stopModalWithCode:NSModalResponseCancel];
}

@end

bool fsql_show_settings_window(FormatSettings& settings, const std::string& profilesDir) {
    FSQLSettingsController *c = [FSQLSettingsController new];
    c->_s = settings;
    c->_profilesDir = profilesDir;
    [c buildWindow];
    [c settingsToUi];
    [c->_window center];
    NSModalResponse r = [NSApp runModalForWindow:c->_window];
    c->_window.delegate = nil;
    [c->_window orderOut:nil];
    if (r != NSModalResponseOK) return false;
    settings = c->_s;
    return true;
}
