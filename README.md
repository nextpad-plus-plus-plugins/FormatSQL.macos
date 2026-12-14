# Datamodder SQL Formatter – Nextpad++ plugin (macOS)

Formats, minifies and converts SQL. Supports seven dialects: ANSI,
Snowflake, PostgreSQL, MS SQL, MySQL, SQLite and Databricks.

This is the macOS port of the
[Datamodder SQL Formatter](https://datamodder.com/utils/sql-formatter)
Notepad++ plugin by Datamodder ([source](https://github.com/dm-utils/formatsql)).
The formatter and the dialect converter in `src/engine` are the upstream
code. Only the plugin shell and the Settings window are rewritten for the
Nextpad++ macOS plugin interface.

Before (Plugins → Datamodder SQL Formatter → Format SQL):
```sql
SELECT COUNT(order_id), SUM(amount), customer_name FROM orders WHERE status = 'active' AND amount > 100
```
After (default settings):
```sql
select count(order_id)
     , sum(amount)
     , customer_name
  from orders
 where status = 'active'
   and amount > 100
```

## Menu commands
Every command works on the selection, or on the whole document when nothing
is selected. Each one is a single Undo step (Cmd+Z).

| Command | What it does |
|---|---|
| Format SQL (⌃⌥⇧F) | Formats the SQL using the casing, alignment, structure and spacing rules from Settings. |
| Minify SQL | Removes all unnecessary whitespace and puts the SQL on as few lines as possible. |
| Format and Copy | Copies the formatted SQL to the clipboard and leaves the document as it is. |
| Format on Save → On / Off | Formats `.sql` files, and files whose language is SQL, every time you save them. Turning it on asks first, and it turns itself off again when Nextpad++ restarts. |
| Paste List | Pastes the clipboard (an Excel column or row) as a SQL list. Numbers are pasted as they are; other values are quoted, with any quotes inside them doubled: `'O''Brien', 'Smith'`. |
| Number Format | Converts number formats: NL ↔ EN (`1.234,56` ↔ `1,234.56`), FR/BE ↔ EN (`1 234,56` ↔ `1,234.56`), and Remove thousands (`1,234` → `1234`). |
| Quotes | Converts between single quotes, double quotes and backticks. |
| Boolean | Converts between `TRUE`/`FALSE` and `1`/`0`. Only whole words are converted; text inside quotes is left alone. |
| Change Casing | Converts to lowercase or UPPERCASE. Text inside quotes is left alone. |
| Comment Style | Converts between `--` and `/* */`, or between `#` and `--`. Strip comments removes comments. |
| Dialects | Converts function names from the dialect you choose to the one set in Settings, for example `coalesce` → `ISNULL` for MS SQL. |
| Settings… | Opens the formatting rules and saved profiles (see below). |
| About, Help | Help opens the full manual as a document. |

Two more features:
* Code between `-- @formatter:off` and `-- @formatter:on` is left exactly as it is.
* dbt/Jinja: `{{ … }}` and `{# … #}` are kept intact, and `{% … %}` lines are not touched.

### Settings
The Settings window has nine pages:
* **Dialect**: the target dialect. *Apply Dialect Defaults* sets that dialect's usual casing.
* **Structure**: how `CASE`, CTEs, subqueries and semicolons are laid out.
* **Casing**: keywords, functions and identifiers.
* **Columns**: one column per line, comma before or after, adding or removing `AS`.
* **Alignment**.
* **Spacing**: around operators, inside function calls, blank lines, maximum line length, and wrapping long `IN (…)` lists.
* **JOINs**: `LEFT OUTER JOIN` → `LEFT JOIN`.
* **FQDN**: adds a schema (and optionally a database) to table names that have none.
* **Profiles**: save and load named profiles. Profiles can be exported and imported as JSON, and the settings as INI.

Settings are stored in
`~/Library/Application Support/Nextpad++/plugins/Config/FormatSQL.ini`, with
the same keys as the Windows plugin. Profiles are stored in
`FormatSQL_profiles/` in the same folder. Files exported from the Windows
plugin import here, and the other way round. A deleted profile goes to the
Trash.

## Differences from the Windows plugin
* **Semicolons never end up inside a comment.** With the default settings,
  the Windows plugin moved a `;` that sits on the line after a trailing
  `-- comment` into the comment (`from t -- note;`). That merged the
  statement with the next one. This port writes `from t; -- note`. The same
  applies to *Add if missing*. *Own line* and *Remove semicolons* no longer
  change `;` characters inside quoted text or comments.
* **Number Format NL ↔ EN changes only numbers.** The Windows plugin swapped
  every `.` and `,` in the document, so `a, b` and `schema.table` were
  changed too. Now only a separator between two digits changes, the same
  rule FR/BE uses.
* **`# → --` keeps T-SQL temporary tables.** A `#` directly followed by a
  name (`#orders`, `##orders`) is no longer turned into a comment.
* **Strip comments removes `/* */` comments too**, as the help always said.
  It also keeps the document's line endings; the Windows plugin turned CRLF
  into LF.
* **Every command uses the selection when there is one.** Before, Number
  Format, Quotes and Strip comments always changed the whole document.
* **Paste List:** an apostrophe inside a value (`O'Brien`) no longer
  swallows the rest of the list. Rows from Excel for Mac work, and line
  breaks match the document's.
* **Format on Save** always formats the whole document. The Windows plugin
  formatted only the selection when there was one.
* **Settings window:** *Cancel* now also undoes a profile you loaded or
  imported, and *Apply Dialect Defaults*. A `"` in the database or schema
  name no longer breaks a saved profile.
* A command that changes nothing doesn't mark the document as modified.
  After a whole-document change, the caret and the scroll position stay
  where they were.

### Shortcuts
*Format SQL* has the default shortcut ⌃⌥⇧F (Ctrl+Alt+Shift+F on Windows).
You can change it, and assign shortcuts to *Minify SQL*, *Format and Copy*,
*Settings…*, *About* and *Help*, in **Edit → Shortcut Mapper… → Plugin
commands**. The Shortcut Mapper doesn't list commands inside the submenus
yet.

### Format on Save on older Nextpad++ versions
The plugin formats the document when Nextpad++ is about to save it
(`NPPN_FILEBEFORESAVE`, as on Windows), so the file is written formatted.
Nextpad++ 1.1.4 and earlier don't send that notification yet. With those
versions the plugin formats right after the save and saves once more. The
result is the same.

## Install

**From Plugins Admin.** Datamodder SQL Formatter is in the Nextpad++ plugin
store: **Plugins → Plugins Admin**.

**By hand.** Unzip the release archive, move the `FormatSQL` folder into
`~/Library/Application Support/Nextpad++/plugins/`, and restart Nextpad++.

## Build from source

Needs the Xcode command line tools and CMake 3.20 or later. The build uses no
network.

```sh
cmake -S . -B build
cmake --build build
```

That produces `build/FormatSQL.dylib`. It's universal (Apple Silicon and
Intel), runs on macOS 11 or later, and records its version in the file.

```sh
ctest --test-dir build    # the port's tests and upstream's regression suite
cmake --install build     # copy the plugin and help.txt into Nextpad++; quit Nextpad++ first
```
