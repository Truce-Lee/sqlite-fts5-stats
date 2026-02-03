# Environment Notes

## MSVC
- Path: C:\Program Files (x86)\Microsoft Visual Studio\18\BuildTools\VC\Tools\MSVC\14.50.35717\bin\Hostx64\x64\cl.exe
- NMake: C:\Program Files (x86)\Microsoft Visual Studio\18\BuildTools\VC\Tools\MSVC\14.50.35717\bin\Hostx64\x64\nmake.exe

## Command Line
- Use: x64 Native Tools Command Prompt for VS

## Common Build Commands
- nmake /f Makefile.msc
- nmake /f Makefile.msc clean
- nmake /f Makefile.msc DEBUG=3

## Project Path
- E:\workplace\sqlite-src-3510200

## How To Build From PowerShell
- Use VS developer env script, then run nmake:
```
cmd /c "\"C:\Program Files (x86)\Microsoft Visual Studio\18\BuildTools\Common7\Tools\VsDevCmd.bat\" && nmake /f Makefile.msc sqlite3.exe"
```
- Notes:
  - `nmake.exe` alone is not enough; `cl` is found only after `VsDevCmd.bat` sets PATH.
  - The above command worked in this repo and produced `sqlite3.exe`.

## Task Goals (FTS5 Stats Segment)
Background:
- Initial approach stored df as a fixed 4-byte field in front of each postings list.
- Limitation: df becomes wrong after merge/optimize because final docid set can change (deletes/tombstones/dedup).
- New goal: decouple df from postings and keep df consistent with final merged content.

Goal:
- Add a parallel "stats segment" storing term -> df (final distinct docid count).
- Keep stats segments aligned with postings segments across flush/merge/optimize.
- Use stats for planner/scoring without extra per-hit I/O.

Key requirements:
1) Physical layout: stats segment (separate page chain)
   - Parallel to postings (leaf/internal).
   - term encoding: same prefix-compress scheme as postings.
   - df encoding: varint.
   - stats participates in levels/merge/optimize/integrity-check just like postings.
2) Structure record: track both postings and stats ranges
   - postings: segid, pgnoFirst, pgnoLast
   - stats: segidStats, pgnoFirstStats, pgnoLastStats
   - flush/merge create paired segments; traversal checks both chains.
3) Flush: write postings + stats together
   - fts5FlushOneHash() already has zTerm/nTerm/nDf and doclist.
   - write postings as-is; write stats term + varint(nDf).
   - note: flush df is provisional; final df must come from merge output.
4) Merge: recompute stats during postings merge
   - stats cannot be concatenated.
   - while merging postings for a term, count final distinct docids.
   - at term end, write term + df to stats writer.
5) Query usage
   - planner: read df during plan build (few reads).
   - scoring: cache/bulk-read df to avoid random stats I/O per hit.

## Implementation Plan (High Level)
1) Extend structure metadata
- Update Fts5Structure (or add new record) to store both postings and stats ranges per segment.
- Update structure serialize/deserialize.

2) Stats segment writer/reader
- Implement stats writer using term prefix-compress + varint df.
- Implement stats reader (seek term -> df).

3) Flush path integration
- In fts5FlushOneHash():
  - keep postings writer unchanged
  - create stats writer
  - emit term + varint(nDf) into stats
- Record paired segment in structure.

4) Merge path integration (correctness-critical)
- During postings merge per term, count final distinct docids.
- Emit term + df into stats writer at term end.
- Record paired merged segment.

5) Optimize/integrity-check
- Traverse/validate both postings and stats segments.
- Keep levels aligned.

6) Query integration
- Planner reads df from stats at plan time.
- Scoring uses cached/bulk df to avoid extra I/O.

7) Backward compatibility
- If a segment lacks stats, define fallback (compute df from postings) or mark missing.
- Gate new behavior by structure version/feature flag as needed.

## Test Plan (Validation)
Goal: Verify stats segments stay consistent with final postings content and are usable for planner/scoring without extra I/O.

1) Build/structure checks
- Build with `nmake /f Makefile.msc` (or `DEBUG=3`).
- Confirm segments record both postings+stats ranges in structure metadata.
- Run any integrity/structure verifier available.

2) Basic correctness (df vs postings)
- Insert small dataset with repeated terms.
- Compute expected df via `COUNT(DISTINCT rowid)` per term.
- Read df from stats segment (via debug function/log) and compare.

3) Flush behavior
- Insert enough rows to force multiple flushes.
- Verify each flush emits paired postings+stats segments.
- df written at flush time can be provisional (final df must match merge output).

4) Merge correctness (core)
- Create multiple segments and force merge.
- For each term, compare stats df to final merged postings (distinct docid count).

5) Deletes/updates (tombstones)
- Insert rows, then delete/update to remove term occurrences.
- Force merge/optimize.
- Verify stats df decreases and matches final postings.

6) Optimize
- Run optimize to force full merge.
- Verify stats df matches final postings for all terms.

7) Backward compatibility
- Test with segments that lack stats (old format).
- Ensure query still works; df uses fallback path.

## Test Script
- `fts5_stats_validation.sql` validates df correctness before/after deletes and optimize; fails fast on any mismatch.
- Requires a debug function `fts5_stats_df(table_name, term)` that reads df from stats segment.
  - Current implementation (ext/fts5/fts5_main.c) computes df via `COUNT(DISTINCT rowid)`; replace with real stats-segment read when implemented.

## Change Log Reminder
- After any code changes, record what was changed and why (briefly).
- Any format is OK (append a dated note here, or keep a separate CHANGELOG.md).
- Goal: make future review and follow-up modifications easy.

### Recent Changes (2026-01-29)
- Added debug function `fts5_stats_df(table, term)` in `ext/fts5/fts5_main.c` (registered by FTS5 init). Currently computes df via `COUNT(DISTINCT rowid)`; swap to stats-segment read when implemented.
- Added validation script `fts5_stats_validation.sql` to check df correctness pre/post optimize/deletes.
- Extended Fts5 structure format (V3) to carry stats segment ranges: new fields on each segment (segid/pgnoFirst/pgnoLast for stats). Serializer writes V3 if any segment has stats; decoder remains backward compatible.

### Recent Changes (2026-01-30)
- Stats writer now restores `%_idx` binding after each stats page flush (added `iSegidPost` in `Fts5StatsWriter`) to keep postings idx intact.
- `sqlite3Fts5StatsDf` currently returns stage codes (101/102/103/104) while debugging why stats df lookup fails; `fts5_stats_df()` temporarily returns a debug string `rc/df/idxrc/rcBefore` instead of an integer. Revert after fix.
- Temporary debug artifacts: `tmp.sql`, `result.txt` in repo root (safe to delete).
- Build remains: `cmd /c "\"C:\\Program Files (x86)\\Microsoft Visual Studio\\18\\BuildTools\\Common7\\Tools\\VsDevCmd.bat\" && nmake /f Makefile.msc sqlite3.exe"`.
- Quick probe (2026-01-30): running a tiny case `fts5_stats_df('t','alpha')` crashed (0xC0000005). Later experiments:
  - Renamed to `fts5_stats_df2` with stub returned 123: stable.
  - Enabling real `sqlite3Fts5StatsDf` call still crashes even with user_data swapped.
  - So far, `fts5_stats_df2` stub with no call is stable; real call (even with NULL index) crashes. Suspect amalgamation / call boundary.
  - Current state: registered `fts5_stats_df2` (UTF8, user_data = table pointer) calls real `sqlite3Fts5StatsDf` and crashes with exit 0xC0000005; left in place for repro.
  - `sqlite3Fts5StatsDf` itself (ext source) runs fine in staged unit steps but crashes when invoked via SQL in amalgamated shell; likely a call/stack issue in the amalgamation path.
- To-do for next session:
  - Verify `sqlite3Fts5StatsDf` correctness in isolation: add early return NOTFOUND inside and re-test to confirm crash site; if stable, progressively re-enable internals.
  - Check amalgamation consistency: ensure changes in ext/fts5/*.c are reflected in tsrc/fts5.c/sqlite3.c (mkfts5c.tcl).
  - If SQL name causes conflict, keep using `fts5_stats_df2` for testing; once stable, re-register as `fts5_stats_df`.

### Recent Changes (2026-02-02)
- Fixed crash when calling `fts5_stats_df2()` from SQL: issue was user-data pointing to `Fts5Global` while the function cast to `Fts5Table*`. Added a connection-wide table list (`Fts5Global.pTabList`, `Fts5Table.pNextGlobal`) and helpers `fts5GlobalFindTable/LinkTable/UnlinkTable`. `fts5StatsDfFunc` now resolves the table by name via this list and passes the correct `Fts5Index` to `sqlite3Fts5StatsDf`.
- Linked/unlinked tables on connect/disconnect; implemented in `fts5InitVtab()` and `fts5FreeVtab()`. Changes mirrored in `ext/fts5/fts5_main.c`, `tsrc/fts5.c`, and regenerated `sqlite3.c`.
- Rebuilt successfully with `nmake /f Makefile.msc sqlite3.exe` (via VS Dev Cmd). No more 0xC0000005 crash; `fts5_stats_df2('t','alpha')` now returns NULL (stats not yet decoded) and the shell exits cleanly.
- Next focus: ensure stats are actually persisted/read (function currently returning NULL likely due to missing stats segment or read logic). Investigate why df is NULL and address remaining SQLITE_BUSY on shell close if it recurs.
- Added main-prefix handling in `sqlite3Fts5StatsDf`: the lookup now prepends `FTS5_MAIN_PREFIX` to the user term so it matches on-disk stats keys. Rebuilt; `fts5_stats_df2('t','alpha')` now returns a value (currently 3 for sample data), confirming stats segments are written/read. DF is still off (alpha should be 2); likely over-count during flush (`fts5CountDistinctRowids`). Pending: fix DF accuracy and re-run validation.
- Quick large-scale probe (2026-02-02): inserted 1000 rows with pattern (every 3rd row contains “alpha beta”). Expected df=333 (COUNT(*) where MATCH 'alpha'), `fts5_stats_df2('t','alpha')` returned 500 → still overcounting (+167). Shell emitted “sqlite3_close() returns 5” after query, likely because the idx select stmt stays finalized late but connection closes; revisit after df fix.
- Switched stats df counting to use the standard doclist iterator (fts5DoclistIter*) instead of ad-hoc parsing; also skipped prefix-index entries when writing stats. Now df matches expectations: small test (2 rows) df=2, 1000-row test df=333. The sqlite3_close() warning still appears after scripts but df correctness is confirmed.
- Registered canonical SQL helper as `fts5_stats_df` (kept alias `fts5_stats_df2`). stats query now prepares/finalizes its own stmt and frees the SQL string.
- Shell close now finalizes any remaining statements before closing to avoid SQLITE_BUSY.
- Added regression script `fts5_stats_regress.sql` (root): covers bulk insert, deletes, optimize. Current results show a bug after deletes/optimize: expected df 328, stats df reports 5 (after delete) and NULL after optimize. This indicates stats are not recomputed correctly when tombstones are present/after merge. Needs fix.
- Implemented stats output during merge (full merges only): in `fts5IndexMergeLevel` now allocates a stats segid for new merge outputs, counts distinct rowids per term (main-prefix only), and writes stats alongside postings; updates `pgnoLastStats` on finish. Incremental merge path still skips stats for now.
- `fts5DataRemoveSegment` now also deletes stats segments and their idx entries.
- Added separate `%_idx` writer for stats (`pIdxWriterStats`) to avoid interfering with postings idx.
- Regression results after these changes: optimize still triggers corruption error (`fts5: corruption on page 1, segment 5`) when running `fts5_stats_regress.sql`. After optimize, stats df can be correct (328), but a MATCH query fails due to corruption. Need to isolate root cause (likely merge output or idx corruption).
- Isolation results (2026-02-03): disabling merge stats writer AND not writing stats fields in merge output structure removes corruption. If merge output keeps stats fields non-zero, optimize hits "corrupt structure record". Conclusion: corruption is tied to structure V3 stats fields during merge output, not segment deletion. Further work: fix structure encoding/decoding of stats fields in merge path (or only enable stats fields when all segments in output level support stats).

### Current Status (2026-02-03)
- Merge stats writer is temporarily disabled (`bStats=0`) and merge output structure sets stats fields to 0 to avoid corruption.
- With stats fields disabled, corruption on optimize disappears; `fts5_stats_regress.sql` completes without structure corruption, but stats after optimize are NULL (no stats segments recorded).
- `fts5_stats_regress.sql` currently shows:
  - After insert: expected=333, stats=333
  - After delete: expected=328, stats=5 (still wrong without merge stats; fallback path can correct but is still present)
  - After optimize: expected=328, stats=NULL (since merge stats fields are disabled)

### Next Steps (Planned)
1) Re-enable merge stats output **conditionally**: only write stats fields when all input segments in the merge have valid stats. Otherwise keep stats fields zero.
2) Fix structure V3 encoding/decoding for stats fields (check serializer/decoder for merge path) so non-zero stats fields don't corrupt structure.
3) Once merge stats stable, remove the SQL fallback `COUNT(DISTINCT rowid)` from `sqlite3Fts5StatsDf`.
