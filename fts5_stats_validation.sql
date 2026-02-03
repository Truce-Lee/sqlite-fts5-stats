-- FTS5 stats segment validation script (strict mode)
-- Requires: a debug function fts5_stats_df(table_name, term) that reads df from stats segment.

.echo on
.bail on

DROP TABLE IF EXISTS t;
DROP TABLE IF EXISTS vocab;
DROP TABLE IF EXISTS expected;
DROP TABLE IF EXISTS actual;

CREATE VIRTUAL TABLE t USING fts5(content);

-- Seed data (repeated terms)
INSERT INTO t(content) VALUES
  ('alpha beta'),
  ('alpha alpha'),
  ('beta gamma'),
  ('gamma'),
  ('alpha gamma delta'),
  ('delta');

-- Build vocab for term list
CREATE VIRTUAL TABLE vocab USING fts5vocab(t, 'row');

-- Expected df from actual postings (distinct rowid per term)
CREATE TEMP TABLE expected(term TEXT PRIMARY KEY, df INTEGER);
INSERT INTO expected(term, df)
SELECT v.term,
       (SELECT COUNT(DISTINCT rowid) FROM t WHERE t MATCH v.term)
FROM vocab v;

-- Actual df from stats segment (debug function)
CREATE TEMP TABLE actual(term TEXT PRIMARY KEY, df INTEGER);
INSERT INTO actual(term, df)
SELECT v.term, fts5_stats_df('t', v.term)
FROM vocab v;

-- Check mismatches (should return zero rows)
DROP TABLE IF EXISTS mismatch;
CREATE TEMP TABLE mismatch AS
SELECT e.term, e.df AS expected, a.df AS actual
FROM expected e JOIN actual a USING(term)
WHERE e.df != a.df;
SELECT 'MISMATCH' AS type, term, expected, actual FROM mismatch;
-- Fail fast if any mismatch
SELECT 1/0 FROM mismatch LIMIT 1;

-- Force flush/merge by adding more rows
INSERT INTO t(content) VALUES
  ('alpha beta gamma'),
  ('alpha epsilon'),
  ('beta epsilon'),
  ('zeta eta theta'),
  ('iota kappa lambda'),
  ('mu nu xi'),
  ('omicron pi rho'),
  ('sigma tau upsilon'),
  ('phi chi psi omega');

-- Delete some rows to exercise tombstones
DELETE FROM t WHERE rowid IN (1, 2, 3);

-- Force full merge/optimize
INSERT INTO t(t) VALUES('optimize');

-- Recompute expected/actual after optimize
DELETE FROM expected;
DELETE FROM actual;

INSERT INTO expected(term, df)
SELECT v.term,
       (SELECT COUNT(DISTINCT rowid) FROM t WHERE t MATCH v.term)
FROM vocab v;

INSERT INTO actual(term, df)
SELECT v.term, fts5_stats_df('t', v.term)
FROM vocab v;

DROP TABLE IF EXISTS mismatch_after;
CREATE TEMP TABLE mismatch_after AS
SELECT e.term, e.df AS expected, a.df AS actual
FROM expected e JOIN actual a USING(term)
WHERE e.df != a.df;
SELECT 'MISMATCH_AFTER_OPT' AS type, term, expected, actual FROM mismatch_after;
SELECT 1/0 FROM mismatch_after LIMIT 1;

-- Optional integrity check (fails if corruption)
INSERT INTO t(t) VALUES('integrity-check');

-- Extra coverage: long prefix and singleton term
INSERT INTO t(content) VALUES
  ('prefixprefixprefixcommon tail1'),
  ('prefixprefixprefixcommon tail2'),
  ('singleton_unique_term_xyz');

INSERT INTO t(t) VALUES('optimize');

DELETE FROM expected;
DELETE FROM actual;
INSERT INTO expected(term, df)
SELECT v.term,
       (SELECT COUNT(DISTINCT rowid) FROM t WHERE t MATCH v.term)
FROM vocab v;
INSERT INTO actual(term, df)
SELECT v.term, fts5_stats_df('t', v.term)
FROM vocab v;

DROP TABLE IF EXISTS mismatch_final;
CREATE TEMP TABLE mismatch_final AS
SELECT e.term, e.df AS expected, a.df AS actual
FROM expected e JOIN actual a USING(term)
WHERE e.df != a.df;
SELECT 'MISMATCH_FINAL' AS type, term, expected, actual FROM mismatch_final;
SELECT 1/0 FROM mismatch_final LIMIT 1;

SELECT 'ALL_DF_MATCH' AS status, COUNT(*) AS terms_checked FROM expected;
