\set ON_ERROR_STOP on
-- 由安装管理员在 gsql 中运行。角色、关联、验收函数及数据随回滚释放。
-- 只为本事务生成通过本机认证切换所需的临时口令，四个测试角色均为 NOLOGIN。
\set hw4_test_pw `python3 -c "import os; print(chr(39)+'Hw4!'+os.urandom(12).hex()+chr(39))"`
BEGIN;
SET LOCAL search_path TO course_learning;
CREATE ROLE hw4_qa_learner_a NOLOGIN INHERIT PASSWORD :hw4_test_pw;
CREATE ROLE hw4_qa_learner_b NOLOGIN INHERIT PASSWORD :hw4_test_pw;
CREATE ROLE hw4_qa_editor_a NOLOGIN INHERIT PASSWORD :hw4_test_pw;
CREATE ROLE hw4_qa_editor_b NOLOGIN INHERIT PASSWORD :hw4_test_pw;
GRANT course_hw4_learner TO hw4_qa_learner_a, hw4_qa_learner_b;
GRANT course_hw4_editor TO hw4_qa_editor_a, hw4_qa_editor_b;

INSERT INTO course_learning.account(account_id,login_name,display_name,password_hash,role_code) VALUES
(-7401,'hw4_qa_l1','学员甲','test','learner'),(-7402,'hw4_qa_l2','学员乙','test','learner'),
(-7403,'hw4_qa_e1','编辑甲','test','editor'),(-7404,'hw4_qa_e2','编辑乙','test','editor');
INSERT INTO course_learning.login_binding(login_role,account_id) VALUES
('hw4_qa_learner_a',-7401),('hw4_qa_learner_b',-7402),('hw4_qa_editor_a',-7403),('hw4_qa_editor_b',-7404);
INSERT INTO course_learning.topic(topic_id,editor_id,title,status)
VALUES (-7411,-7403,'甲专题','published'),(-7412,-7404,'乙专题','published');
INSERT INTO course_learning.resource(resource_id,topic_id,kind) VALUES (-7421,-7411,'article');
INSERT INTO course_learning.resource_version(resource_id,rev,title,body) VALUES (-7421,1,'旧题的出处','第一版正文');
SELECT course_learning.publish_resource(-7403,-7421,1,1);
INSERT INTO course_learning.question(question_id,resource_id) VALUES (-7431,-7421);
INSERT INTO course_learning.question_version(question_id,rev,resource_id,resource_rev,stem,explanation)
VALUES (-7431,1,-7421,1,'选择字母 A','第一个选项是 A。');
INSERT INTO course_learning.question_option VALUES
(-7431,1,'A','A',true),(-7431,1,'B','B',false),(-7431,1,'C','C',false),(-7431,1,'D','D',false);
SELECT course_learning.publish_question(-7403,-7431,1,
    (SELECT draft_rev FROM course_learning.question_version WHERE question_id=-7431 AND rev=1));
INSERT INTO course_learning.practice(attempt_id,learner_id,topic_id,create_key,mode)
VALUES (-7441,-7401,-7411,'access-a','topic'),(-7442,-7402,-7411,'access-b','topic');
INSERT INTO course_learning.answer_item(attempt_id,question_id,question_rev,position)
VALUES (-7441,-7431,1,1),(-7442,-7431,1,1);

CREATE FUNCTION course_learning.qa_student_access() RETURNS text LANGUAGE plpgsql SECURITY INVOKER AS $$
DECLARE
    v_token integer;
    v_review bigint;
BEGIN
    IF SESSION_USER <> 'hw4_qa_learner_a' OR CURRENT_USER <> SESSION_USER THEN
        RAISE EXCEPTION 'this check requires the ordinary learner identity';
    END IF;
    IF (SELECT count(*) FROM course_learning.my_resource_catalog(-7411)
         WHERE resource_id=-7421 AND resource_rev=1 AND body='第一版正文')<>1 OR
       NOT EXISTS (SELECT 1 FROM course_learning.my_resource_catalog() WHERE resource_id=-7421) THEN
        RAISE EXCEPTION 'published article or topic catalog missing';
    END IF;
    IF (SELECT count(*) FROM course_learning.my_draft_options(-7441)) <> 4 OR
       EXISTS (SELECT 1 FROM course_learning.my_draft_options(-7442)) OR
       EXISTS (SELECT 1 FROM course_learning.my_answer_history(-7441)) THEN
        RAISE EXCEPTION 'draft ownership or answer visibility incorrect';
    END IF;
    BEGIN
        PERFORM password_hash FROM course_learning.account WHERE account_id=-7401;
        RAISE EXCEPTION 'password hash unexpectedly readable';
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;
    BEGIN
        INSERT INTO course_learning.question_award(learner_id,question_id,source_attempt_id) VALUES(-7401,-7431,-7441);
        RAISE EXCEPTION 'award directly writable';
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;
    BEGIN
        PERFORM course_learning.open_practice(-7402,-7411,'other-person');
        RAISE EXCEPTION 'raw identity-parameter function unexpectedly executable';
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;
    PERFORM course_learning.my_report_progress(-7421,1);
    v_token := course_learning.my_save_answer(-7441,1,-7431,'B');
    PERFORM course_learning.my_submit_practice(-7441,v_token);
    IF (SELECT count(*) FROM course_learning.my_wrong_questions() WHERE attempt_id=-7441)<>1 OR
       (SELECT count(*) FROM course_learning.my_answer_history(-7441) WHERE correct_code='A')<>1 THEN
        RAISE EXCEPTION 'owned wrong answer missing';
    END IF;
    v_review := course_learning.my_open_practice(-7411,'fix-wrong',-7431);
    v_token := course_learning.my_save_answer(v_review,1,-7431,'A');
    PERFORM course_learning.my_submit_practice(v_review,v_token);
    IF EXISTS (SELECT 1 FROM course_learning.my_wrong_questions()) OR
       (SELECT total_points FROM course_learning.my_points()) IS DISTINCT FROM 3 OR
       (SELECT count(*) FROM course_learning.my_practice_history())<>2 THEN
        RAISE EXCEPTION 'personal history, ranking or points mismatch';
    END IF;
    RETURN 'PASS learner identity, private draft and history, wrong list, protected tables, atomic writes';
END;
$$;

CREATE FUNCTION course_learning.qa_second_learner() RETURNS text LANGUAGE plpgsql SECURITY INVOKER AS $$
BEGIN
    IF (SELECT count(*) FROM course_learning.my_draft_options(-7442))<>4 OR
       EXISTS (SELECT 1 FROM course_learning.my_answer_history(-7441)) OR
       (SELECT total_points FROM course_learning.my_points()) IS DISTINCT FROM 0 THEN
        RAISE EXCEPTION 'learners see each other''s records';
    END IF;
    RETURN 'PASS second learner, isolated draft, history and points';
END;
$$;

CREATE FUNCTION course_learning.qa_editor_access() RETURNS text LANGUAGE plpgsql SECURITY INVOKER AS $$
BEGIN
    IF (SELECT count(*) FROM course_learning.my_question_stats(-7411,'2000-01-01','2100-01-01')
         WHERE question_id=-7431 AND answer_count=1 AND wrong_count=1)<>1 OR
       EXISTS (SELECT 1 FROM course_learning.my_resource_stats(-7412,'2000-01-01','2100-01-01')) THEN
        RAISE EXCEPTION 'editor report scope incorrect';
    END IF;
    BEGIN
        PERFORM course_learning.editor_save_topic(-7412,1,'越界测试',NULL,'published');
        RAISE EXCEPTION 'foreign topic was writable';
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;
    RETURN 'PASS editor scope and attempted foreign write';
END;
$$;
CREATE FUNCTION course_learning.qa_other_editor() RETURNS text LANGUAGE plpgsql SECURITY INVOKER AS $$
BEGIN
    IF EXISTS (SELECT 1 FROM course_learning.my_question_stats(-7411,'2000-01-01','2100-01-01')) OR
       EXISTS (SELECT 1 FROM course_learning.my_resource_stats(-7411,'2000-01-01','2100-01-01')) THEN
        RAISE EXCEPTION 'foreign reports returned owned test rows';
    END IF;
    RETURN 'PASS second editor, foreign topic excluded';
END;
$$;
CREATE FUNCTION course_learning.qa_disabled_editor() RETURNS text LANGUAGE plpgsql SECURITY INVOKER AS $$
BEGIN
    BEGIN
        PERFORM 1 FROM course_learning.my_resource_stats(-7411,'2000-01-01','2100-01-01');
        RAISE EXCEPTION 'disabled editor could request reports';
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;
    BEGIN
        PERFORM 1 FROM course_learning.editor_topics();
        RAISE EXCEPTION 'disabled editor could list topics';
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;
    BEGIN
        PERFORM 1 FROM course_learning.editor_resources(-1);
        RAISE EXCEPTION 'disabled editor could list resources';
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;
    BEGIN
        PERFORM 1 FROM course_learning.editor_questions(-1);
        RAISE EXCEPTION 'disabled editor could list questions';
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;
    RETURN 'PASS account suspension on next report request';
END;
$$;

SET SESSION AUTHORIZATION hw4_qa_learner_a PASSWORD :hw4_test_pw;
SET LOCAL search_path TO public;
SELECT course_learning.qa_student_access();
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION hw4_qa_learner_b PASSWORD :hw4_test_pw;
SELECT course_learning.qa_second_learner();
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION hw4_qa_editor_a PASSWORD :hw4_test_pw;
SELECT course_learning.qa_editor_access();
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION hw4_qa_editor_b PASSWORD :hw4_test_pw;
SELECT course_learning.qa_other_editor();
RESET SESSION AUTHORIZATION;
UPDATE course_learning.account SET is_active=FALSE WHERE account_id=-7403;
SET SESSION AUTHORIZATION hw4_qa_editor_a PASSWORD :hw4_test_pw;
SELECT course_learning.qa_disabled_editor();
RESET SESSION AUTHORIZATION;
ROLLBACK;
\unset hw4_test_pw
