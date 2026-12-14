# tests/upstream/

Upstream's regression suite from
[dm-utils/formatsql](https://github.com/dm-utils/formatsql) at `5f67795`
(v1.3.2.18):
- the sample SQL files
- the golden outputs for the `default` and `alt` settings profiles
- the two harnesses (`test_harness.cpp`, `test_dialects.cpp`)

`ctest` builds and runs them.

These are unmodified except for one line of `golden_alt.txt`. Upstream
recorded a bug there: a semicolon placed inside a trailing comment. The
port fixes that bug (see the main README), so the line now reads:

```
-   AND amount > 100 -- minimum filter;
+   AND amount > 100; -- minimum filter
```
