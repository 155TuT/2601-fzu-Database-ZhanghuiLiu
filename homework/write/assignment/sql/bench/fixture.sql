-- Only for a new, disposable benchmark database.
-- Run from sql/bench with gsql -X -v ON_ERROR_STOP=1 -f fixture.sql.
-- The fixture loads the history before installing business triggers. Normal
-- transactions during the measured workload execute all the triggers.
\set ON_ERROR_STOP on
BEGIN;
\i ../01_schema.sql
INSERT INTO account(account_id,login_name,display_name,password_hash,role_code)
VALUES (1,'perf_editor','fixture editor','fixture-only','editor');
INSERT INTO account(account_id,login_name,display_name,password_hash,role_code)
SELECT n+1, 'perf_' || n, 'fixture learner ' || n, 'fixture-only','learner'
FROM generate_series(1,1000) n;
INSERT INTO topic(topic_id,editor_id,title,status)
SELECT n,1,'fixture topic ' || n,'published' FROM generate_series(1,40) n;
INSERT INTO resource(resource_id,topic_id,kind)
SELECT n,floor((n-1)/10.0)::int+1,'article' FROM generate_series(1,400) n;
INSERT INTO resource_version(resource_id,rev,title,body,status,published_at)
SELECT resource_id,1,'article ' || resource_id,repeat('content ',24),'published','2026-08-01'::timestamptz FROM resource;
INSERT INTO question(question_id,resource_id) SELECT resource_id,resource_id FROM resource;
INSERT INTO question_version(question_id,rev,resource_id,resource_rev,stem,explanation,status,published_at)
SELECT question_id,1,resource_id,1,'question ' || question_id,'fixture explanation','published','2026-08-01'::timestamptz FROM question;
INSERT INTO question_option(question_id,question_rev,code,option_text,is_correct)
SELECT q.question_id,1,c.code,c.code || ' answer',c.code='A'
FROM question q CROSS JOIN (VALUES ('A'),('B'),('C'),('D')) c(code);
INSERT INTO practice(attempt_id,learner_id,topic_id,create_key,mode,created_at,submitted_at)
SELECT n, 2+(n-1)%1000, 1+(floor((n-1)/1000.0)::int*7+(n-1)%1000)%40, 'history-' || n,'topic',
       TIMESTAMPTZ '2026-09-01 00:00+08' + floor((n-1)/1000.0)::int*interval '4 days',
       TIMESTAMPTZ '2026-09-01 00:05+08' + floor((n-1)/1000.0)::int*interval '4 days'
FROM generate_series(1,20000) n;
INSERT INTO answer_item(attempt_id,question_id,question_rev,position,selected_code,is_correct)
SELECT p.attempt_id, (p.topic_id-1)*10 + (floor((p.attempt_id-1)/1000.0)::int+s)%10+1, 1,s,
       CASE WHEN (p.attempt_id+s)%3=0 THEN 'B' ELSE 'A' END, (p.attempt_id+s)%3<>0
FROM practice p CROSS JOIN generate_series(1,5) s;
INSERT INTO question_award(learner_id,question_id,source_attempt_id,awarded_at)
SELECT p.learner_id,a.question_id,min(p.attempt_id),min(p.submitted_at)
FROM answer_item a JOIN practice p ON p.attempt_id=a.attempt_id
WHERE a.is_correct GROUP BY p.learner_id,a.question_id;
INSERT INTO learning_progress(learner_id,resource_id,resource_rev,confirmed_seconds,updated_at,completed_at)
SELECT u+1,1+(u*17+n*3)%400,1,0,
       TIMESTAMPTZ '2026-09-01 00:00+08' + ((u+n)%90)*interval '1 day',
       TIMESTAMPTZ '2026-09-01 00:00+08' + ((u+n)%90)*interval '1 day'
FROM generate_series(1,1000) u CROSS JOIN generate_series(1,100) n;
INSERT INTO resource_award(learner_id,resource_id,source_rev,awarded_at)
SELECT learner_id,resource_id,resource_rev,completed_at FROM learning_progress;
SELECT setval(pg_get_serial_sequence('account','account_id'),1001);
SELECT setval(pg_get_serial_sequence('topic','topic_id'),40);
SELECT setval(pg_get_serial_sequence('resource','resource_id'),400);
SELECT setval(pg_get_serial_sequence('question','question_id'),400);
SELECT setval(pg_get_serial_sequence('practice','attempt_id'),20000);
\i ../02_triggers.sql
\i ../03_views.sql
COMMIT;
ANALYZE;
