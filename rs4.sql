.print START 
CREATE VIRTUAL TABLE t USING fts5(content); 
INSERT INTO t VALUES('alpha beta'),('alpha'); 
SELECT 'DF', fts5_stats_df('t','alpha'); 
.print END 
