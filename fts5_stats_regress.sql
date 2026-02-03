-- Basic regress for stats df correctness
.timer on
.print INIT
DROP TABLE IF EXISTS t;
CREATE VIRTUAL TABLE t USING fts5(content);
-- insert: 1000 rows, every 3rd has alpha
WITH RECURSIVE cnt(x) AS (
  SELECT 1 UNION ALL SELECT x+1 FROM cnt WHERE x<1000
)
INSERT INTO t SELECT CASE WHEN x%3=0 THEN 'alpha beta' ELSE 'gamma' END FROM cnt;
.print AFTER INSERT
SELECT 'expected', (SELECT count(*) FROM t WHERE t MATCH 'alpha');
SELECT 'stats', fts5_stats_df('t','alpha');
-- delete some rows containing alpha
DELETE FROM t WHERE rowid IN (3,6,9,12,15);
.print AFTER DELETE
SELECT 'expected', (SELECT count(*) FROM t WHERE t MATCH 'alpha');
SELECT 'stats', fts5_stats_df('t','alpha');
-- force optimize/merge
INSERT INTO t(t, rank) VALUES('optimize', 1);
.print AFTER OPTIMIZE
SELECT 'expected', (SELECT count(*) FROM t WHERE t MATCH 'alpha');
SELECT 'stats', fts5_stats_df('t','alpha');
