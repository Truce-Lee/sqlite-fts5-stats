CREATE VIRTUAL TABLE t USING fts5(content);
INSERT INTO t VALUES('alpha beta'),('alpha');
.headers on
.mode column
SELECT * FROM t_idx;

