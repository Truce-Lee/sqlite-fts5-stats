.output stdout
.mode quote
.headers on
.bail on
DROP TABLE IF EXISTS t;
CREATE VIRTUAL TABLE t USING fts5(content);
INSERT INTO t VALUES('alpha beta'),('alpha');
SELECT 'DF', fts5_stats_df('t','alpha');
