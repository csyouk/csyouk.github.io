-- Run in a new SQLite database: sqlite3 :memory: < transfer.sql
-- Fictional, simplified model. Dates are ISO dates in a single business timezone.
.bail on
.headers on
.mode column
PRAGMA foreign_keys = ON;
CREATE TABLE employee (id TEXT PRIMARY KEY NOT NULL);
CREATE TABLE org (id TEXT PRIMARY KEY NOT NULL, capacity INTEGER NOT NULL CHECK(capacity>=0));
CREATE TABLE assignment (
 id TEXT PRIMARY KEY NOT NULL,
 emp TEXT NOT NULL REFERENCES employee(id),
 org TEXT NOT NULL REFERENCES org(id),
 start_date TEXT NOT NULL, end_date TEXT,
 CHECK(end_date IS NULL OR start_date < end_date)
);
CREATE TABLE transfer (
 id TEXT PRIMARY KEY NOT NULL, old_id TEXT NOT NULL REFERENCES assignment(id),
 target_org TEXT NOT NULL REFERENCES org(id), effective TEXT NOT NULL,
 status TEXT NOT NULL, version INTEGER NOT NULL
);
CREATE TABLE outbox (request_key TEXT PRIMARY KEY NOT NULL, status TEXT NOT NULL);
CREATE TRIGGER prevent_overlap BEFORE INSERT ON assignment
WHEN EXISTS (
 SELECT 1 FROM assignment a WHERE a.emp=NEW.emp
 AND (NEW.end_date IS NULL OR a.start_date<NEW.end_date)
 AND (a.end_date IS NULL OR NEW.start_date<a.end_date)
)
BEGIN SELECT RAISE(ABORT,'Overlapping primary assignment'); END;

INSERT INTO org VALUES ('O10',10),('O20',10);
INSERT INTO employee VALUES ('E017');
INSERT INTO assignment VALUES ('A31','E017','O10','2026-05-01',NULL);
WITH RECURSIVE seq(n) AS (VALUES (1) UNION ALL SELECT n+1 FROM seq WHERE n<9)
INSERT INTO employee SELECT 'U'||n FROM seq;
INSERT INTO assignment SELECT 'A'||id,id,'O20','2026-02-01',NULL FROM employee WHERE id LIKE 'U%';
INSERT INTO transfer VALUES ('T42','A31','O20','2027-04-01','APPROVED',7);

-- The caller has already been authorized. Check status, version and available seats.
BEGIN IMMEDIATE;
CREATE TEMP TABLE guard (ok INTEGER NOT NULL CHECK(ok=1));
INSERT INTO guard SELECT EXISTS (
 SELECT 1 FROM transfer t JOIN org o ON t.target_org=o.id
 JOIN assignment prev ON prev.id=t.old_id
 WHERE t.id='T42' AND t.version=7 AND t.status='APPROVED'
 AND prev.end_date IS NULL AND prev.start_date<t.effective
 AND o.capacity > (SELECT count(*) FROM assignment a WHERE a.org=o.id
 AND a.start_date<=t.effective AND (a.end_date IS NULL OR t.effective<a.end_date))
);
UPDATE assignment SET end_date=(SELECT effective FROM transfer WHERE id='T42')
 WHERE id=(SELECT old_id FROM transfer WHERE id='T42');
INSERT INTO assignment SELECT 'A32',a.emp,t.target_org,t.effective,NULL
 FROM transfer t JOIN assignment a ON a.id=t.old_id WHERE t.id='T42';
UPDATE transfer SET status='CONFIRMED',version=version+1 WHERE id='T42';
INSERT INTO outbox VALUES ('T42:v8:access','PENDING_REVIEW'),('T42:v8:seat','PENDING_REVIEW');
COMMIT;

WITH days(day) AS (VALUES ('2027-03-31'),('2027-04-01'))
SELECT day,emp,org,id FROM assignment,days
WHERE emp='E017' AND start_date<=day AND (end_date IS NULL OR day<end_date);
SELECT * FROM outbox;
-- Try: INSERT INTO assignment VALUES ('A33','E017','O10','2027-04-02',NULL);
-- Production code must validate updates too and cover changes after the effective date.
