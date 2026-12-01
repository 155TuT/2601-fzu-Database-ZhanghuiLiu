\set ON_ERROR_STOP on
-- 从 sql 目录执行 gsql -X -d postgres -p 26000 -f 04_verify.sql。
-- 单事务内创建演示记录、调用真实业务入口、核对结果，然后回滚测试数据。
BEGIN;
SET LOCAL search_path TO course_learning;

CREATE FUNCTION verify_course_workflow() RETURNS TEXT AS $$
DECLARE
    editor_key BIGINT;
    learner_key BIGINT;
    topic_key BIGINT;
    article_key BIGINT;
    movie_key BIGINT;
    question_key BIGINT;
    first_sheet BIGINT;
    review_sheet BIGINT;
    last_sheet BIGINT;
    version_token INTEGER;
    wrong_count_seen BIGINT;
    answers_seen BIGINT;
    refused BOOLEAN;
    report_start TIMESTAMP WITH TIME ZONE;
BEGIN
    INSERT INTO account(login_name, display_name, password_hash, role_code)
        VALUES ('sql_verify_editor', '验收编辑', 'fixture-only', 'editor')
        RETURNING account_id INTO editor_key;
    INSERT INTO account(login_name, display_name, password_hash, role_code)
        VALUES ('sql_verify_learner', '验收学员', 'fixture-only', 'learner')
        RETURNING account_id INTO learner_key;
    INSERT INTO topic(editor_id, title) VALUES (editor_key, '传统木构') RETURNING topic_id INTO topic_key;
    UPDATE topic SET status = 'published' WHERE topic_id = topic_key;

    INSERT INTO resource(topic_id, kind) VALUES (topic_key, 'article') RETURNING resource_id INTO article_key;
    INSERT INTO resource_version(resource_id, rev, title, body)
        VALUES (article_key, 1, '榫头与卯眼', '榫头是构件凸出的部分。');
    SELECT draft_rev INTO version_token FROM resource_version WHERE resource_id = article_key AND rev = 1;
    PERFORM publish_resource(editor_key, article_key, 1, version_token);
    PERFORM report_progress(learner_key, article_key, 1);
    PERFORM report_progress(learner_key, article_key, 1);

    INSERT INTO question(resource_id) VALUES (article_key) RETURNING question_id INTO question_key;
    INSERT INTO question_version(question_id, rev, resource_id, resource_rev, stem, explanation)
        VALUES (question_key, 1, article_key, 1, '哪个部分凸出？', '凸出的是榫头。');
    INSERT INTO question_option(question_id, question_rev, code, option_text, is_correct)
        VALUES (question_key, 1, 'A', '榫头', TRUE), (question_key, 1, 'B', '卯眼', FALSE),
               (question_key, 1, 'C', '木楔', FALSE);
    SELECT draft_rev INTO version_token FROM question_version WHERE question_id = question_key AND rev = 1;
    refused := FALSE;
    BEGIN
        PERFORM publish_question(editor_key, question_key, 1, version_token);
    EXCEPTION WHEN OTHERS THEN
        refused := TRUE;
    END;
    IF NOT refused THEN RAISE EXCEPTION 'T02: an incomplete question was published'; END IF;
    INSERT INTO question_option(question_id, question_rev, code, option_text, is_correct)
        VALUES (question_key, 1, 'D', '斗拱', FALSE);
    SELECT draft_rev INTO version_token FROM question_version WHERE question_id = question_key AND rev = 1;
    PERFORM publish_question(editor_key, question_key, 1, version_token);

    first_sheet := open_practice(learner_key, topic_key, 'first');
    IF open_practice(learner_key, topic_key, 'first') IS DISTINCT FROM first_sheet THEN
        RAISE EXCEPTION 'T04: retry created another attempt';
    END IF;
    SELECT draft_rev INTO version_token FROM practice WHERE attempt_id = first_sheet;
    refused := FALSE;
    BEGIN
        PERFORM submit_practice(learner_key, first_sheet, version_token);
    EXCEPTION WHEN OTHERS THEN
        refused := TRUE;
    END;
    IF NOT refused THEN RAISE EXCEPTION 'T05: empty answer was submitted'; END IF;
    version_token := save_answer(learner_key, first_sheet, version_token, question_key, 'B');
    refused := FALSE;
    BEGIN
        PERFORM save_answer(learner_key, first_sheet, version_token - 1, question_key, 'A');
    EXCEPTION WHEN OTHERS THEN
        refused := TRUE;
    END;
    IF NOT refused THEN RAISE EXCEPTION 'T04: stale draft overwrote the saved choice'; END IF;
    PERFORM submit_practice(learner_key, first_sheet, version_token);
    IF (SELECT count(*) FROM v_wrong_questions WHERE learner_id = learner_key AND question_id = question_key) <> 1 THEN
        RAISE EXCEPTION 'T07: the first wrong answer is missing';
    END IF;

    review_sheet := open_practice(learner_key, topic_key, 'review', question_key);
    SELECT draft_rev INTO version_token FROM practice WHERE attempt_id = review_sheet;
    version_token := save_answer(learner_key, review_sheet, version_token, question_key, 'A');
    PERFORM submit_practice(learner_key, review_sheet, version_token);
    PERFORM submit_practice(learner_key, review_sheet, version_token - 1);
    IF EXISTS (SELECT 1 FROM v_wrong_questions WHERE learner_id = learner_key AND question_id = question_key) THEN
        RAISE EXCEPTION 'T07: a corrected answer remains in the wrong-question list';
    END IF;

    INSERT INTO resource_version(resource_id, rev, title, body)
        VALUES (article_key, 2, '榫头与卯眼（修订）', '榫头凸出，卯眼凹入。');
    SELECT draft_rev INTO version_token FROM resource_version WHERE resource_id = article_key AND rev = 2;
    PERFORM publish_resource(editor_key, article_key, 2, version_token);
    PERFORM report_progress(learner_key, article_key, 2);
    INSERT INTO question_version(question_id, rev, resource_id, resource_rev, stem, explanation)
        VALUES (question_key, 2, article_key, 2, '相接处凸起的部分叫什么？', '榫头凸出并插入卯眼。');
    INSERT INTO question_option(question_id, question_rev, code, option_text, is_correct)
        SELECT question_key, 2, code, option_text, is_correct FROM question_option
         WHERE question_id = question_key AND question_rev = 1;
    SELECT draft_rev INTO version_token FROM question_version WHERE question_id = question_key AND rev = 2;
    PERFORM publish_question(editor_key, question_key, 2, version_token);
    refused := FALSE;
    BEGIN
        UPDATE question_option SET option_text = '改写历史选项'
         WHERE question_id = question_key AND question_rev = 1 AND code = 'A';
    EXCEPTION WHEN OTHERS THEN
        refused := TRUE;
    END;
    IF NOT refused THEN RAISE EXCEPTION 'T08: an archived option was edited'; END IF;
    last_sheet := open_practice(learner_key, topic_key, 'last');
    SELECT draft_rev INTO version_token FROM practice WHERE attempt_id = last_sheet;
    version_token := save_answer(learner_key, last_sheet, version_token, question_key, 'B');
    PERFORM submit_practice(learner_key, last_sheet, version_token);

    IF (SELECT count(*) FROM v_wrong_questions
          WHERE learner_id = learner_key AND question_id = question_key AND question_rev = 2) <> 1
       OR (SELECT count(*) FROM v_answer_history WHERE learner_id = learner_key AND question_rev = 1) <> 2 THEN
        RAISE EXCEPTION 'T08: history or the current question version is incorrect';
    END IF;
    IF (SELECT count(*) FROM resource_award WHERE learner_id = learner_key AND source_rev = 1) <> 1
       OR (SELECT count(*) FROM question_award WHERE learner_id = learner_key AND source_attempt_id = review_sheet) <> 1
       OR (SELECT total_points FROM v_learner_points WHERE learner_id = learner_key) IS DISTINCT FROM 3 THEN
        RAISE EXCEPTION 'T06/T07: point total or award source is incorrect';
    END IF;

    SELECT submitted_at INTO report_start FROM practice WHERE attempt_id = first_sheet;
    SELECT s.answer_count, s.wrong_count INTO answers_seen, wrong_count_seen
      FROM question_stats(editor_key, topic_key, report_start, clock_timestamp() + interval '1 second') s
     WHERE s.question_id = question_key;
    IF answers_seen IS DISTINCT FROM 2 OR wrong_count_seen IS DISTINCT FROM 2 THEN
        RAISE EXCEPTION 'T07: expected two wrong answers in two topic attempts';
    END IF;
    SELECT s.answer_count INTO answers_seen
      FROM question_stats(editor_key, topic_key, report_start - interval '1 day', report_start) s
     WHERE s.question_id = question_key;
    IF answers_seen IS DISTINCT FROM 0 THEN RAISE EXCEPTION 'T09: upper bound included'; END IF;

    INSERT INTO resource(topic_id, kind) VALUES (topic_key, 'video') RETURNING resource_id INTO movie_key;
    INSERT INTO resource_version(resource_id, rev, title, media_url, duration_seconds)
        VALUES (movie_key, 1, '木构演示', '/media/joinery-v1.mp4', 120);
    SELECT draft_rev INTO version_token FROM resource_version WHERE resource_id = movie_key AND rev = 1;
    PERFORM publish_resource(editor_key, movie_key, 1, version_token);
    IF report_progress(learner_key, movie_key, 1, 0, 45) IS DISTINCT FROM 45 THEN RAISE EXCEPTION 'T03: first interval'; END IF;
    IF report_progress(learner_key, movie_key, 1, 60, 90) IS DISTINCT FROM 45 THEN RAISE EXCEPTION 'T03: gap'; END IF;
    IF report_progress(learner_key, movie_key, 1, 45, 90) IS DISTINCT FROM 90 THEN RAISE EXCEPTION 'T03: continuation'; END IF;
    IF report_progress(learner_key, movie_key, 1, 20, 50) IS DISTINCT FROM 90 THEN RAISE EXCEPTION 'T03: overlap'; END IF;
    IF report_progress(learner_key, movie_key, 1, 90, 120) IS DISTINCT FROM 120 THEN RAISE EXCEPTION 'T03: completion'; END IF;
    PERFORM report_progress(learner_key, movie_key, 1, 90, 120);
    IF (SELECT total_points FROM v_learner_points WHERE learner_id = learner_key) IS DISTINCT FROM 5 THEN
        RAISE EXCEPTION 'T03: replay changed the total';
    END IF;
    RETURN 'PASS | history=3 | topic errors=2/2 | article+question=3 | including video=5';
END;
$$ LANGUAGE plpgsql;

SELECT verify_course_workflow();
ROLLBACK;
