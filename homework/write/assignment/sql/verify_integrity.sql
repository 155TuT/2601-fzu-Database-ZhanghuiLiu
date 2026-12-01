\set ON_ERROR_STOP on
-- 由安装账号在验收库执行。故障触发器、登录绑定和所有样本均随末尾事务回滚。
BEGIN;
SET LOCAL search_path TO course_learning;

CREATE TABLE course_learning.verify_award_fault (attempt_id bigint PRIMARY KEY);
GRANT SELECT ON course_learning.verify_award_fault TO course_hw4_executor;

CREATE FUNCTION course_learning.verify_interrupt_credit() RETURNS trigger
LANGUAGE plpgsql SECURITY INVOKER AS $$
BEGIN
    IF EXISTS (SELECT 1 FROM course_learning.verify_award_fault WHERE attempt_id = NEW.source_attempt_id) THEN
        IF NOT EXISTS (
            SELECT 1 FROM course_learning.answer_item i JOIN course_learning.practice p ON p.attempt_id = i.attempt_id
             WHERE i.attempt_id = NEW.source_attempt_id AND i.question_id = NEW.question_id
               AND i.is_correct AND p.submitted_at IS NOT NULL
        ) THEN RAISE EXCEPTION '故障注入位置应在判分后、发分前'; END IF;
        RAISE EXCEPTION 'verify: deliberate failure before award insertion' USING ERRCODE = 'P0410';
    END IF;
    RETURN NEW;
END;
$$;
CREATE TRIGGER verify_interrupt_credit BEFORE INSERT ON course_learning.question_award
FOR EACH ROW EXECUTE PROCEDURE course_learning.verify_interrupt_credit();

CREATE FUNCTION course_learning.verify_editor_integrity() RETURNS text
LANGUAGE plpgsql SECURITY INVOKER AS $$
DECLARE
    v_editor bigint;
    v_learner bigint;
    v_topic bigint;
    v_resource bigint;
    v_question bigint;
    v_old bigint;
    v_new bigint;
    v_token integer;
    v_rejected boolean;
BEGIN
    INSERT INTO course_learning.account(login_name, display_name, password_hash, role_code)
    VALUES ('verify_integrity_editor', '事务验收编辑', 'test-only', 'editor') RETURNING account_id INTO v_editor;
    INSERT INTO course_learning.account(login_name, display_name, password_hash, role_code)
    VALUES ('verify_integrity_learner', '事务验收学员', 'test-only', 'learner') RETURNING account_id INTO v_learner;
    INSERT INTO course_learning.login_binding(login_role,account_id) VALUES (session_user, v_editor);

    v_topic := course_learning.editor_create_topic('版本与入账验收', NULL);
    v_token := course_learning.editor_save_topic(v_topic, 1, '版本与入账验收', NULL, 'published');
    IF v_token IS DISTINCT FROM 2 THEN RAISE EXCEPTION '专题修订号应从 1 递增至 2'; END IF;

    -- 资源父行先写入，版本行因时长检查失败。两次写入在同一个函数调用内回滚。
    v_rejected := false;
    BEGIN
        PERFORM course_learning.editor_create_resource(v_topic,'video','版本验收',NULL,'/test/video',0);
    EXCEPTION WHEN check_violation THEN v_rejected := true;
    END;
    IF NOT v_rejected OR EXISTS (SELECT 1 FROM course_learning.resource WHERE topic_id = v_topic) THEN
        RAISE EXCEPTION '首版失败后应保留零条稳定资源';
    END IF;
    v_resource := course_learning.editor_create_resource(v_topic, 'article','旧材料','正文',NULL,NULL);
    IF (SELECT count(*) FROM course_learning.resource_version WHERE resource_id = v_resource AND rev = 1) <> 1 THEN
        RAISE EXCEPTION '成功创建资源时应同时存在第一版草稿';
    END IF;
    v_token := course_learning.editor_resource_draft(v_resource,1,1,'旧材料','第一版正文',NULL,NULL);
    PERFORM course_learning.my_publish_resource(v_resource,1,v_token);

    v_rejected := false;
    BEGIN
        PERFORM course_learning.editor_create_question(v_resource,999,'题干','解析');
    EXCEPTION WHEN foreign_key_violation THEN v_rejected := true;
    END;
    IF NOT v_rejected OR EXISTS (SELECT 1 FROM course_learning.question WHERE resource_id = v_resource) THEN
        RAISE EXCEPTION '来源版无效时应保留零条稳定题目';
    END IF;
    v_question := course_learning.editor_create_question(v_resource,1,'凸起的部分叫什么？','榫头凸出。');
    v_token := course_learning.editor_replace_options(v_question,1,1,'榫头','卯眼','木楔','斗拱','A');
    PERFORM course_learning.my_publish_question(v_question,1,v_token);

    -- 先固定旧单，再发布题版 2；本次把正确文字从 A 移至 B。
    v_old := course_learning.open_practice(v_learner,v_topic,'before-revision');
    v_token := course_learning.save_answer(v_learner,v_old,1,v_question,'A');
    PERFORM course_learning.editor_resource_draft(v_resource,2,0,'新材料','第二版正文',NULL,NULL);
    PERFORM course_learning.my_publish_resource(v_resource,2,1);
    PERFORM course_learning.editor_question_draft(v_question,2,0,2,'凸起的部分叫什么？','新版选项中榫头是 B。');
    v_token := course_learning.editor_replace_options(v_question,2,1,'卯眼','榫头','木楔','斗拱','B');
    PERFORM course_learning.my_publish_question(v_question,2,v_token);
    SELECT draft_rev INTO v_token FROM course_learning.practice WHERE attempt_id = v_old;

    -- 先记录真实故障点，再检验提交时间、逐题结果、已选项和凭证四类后置条件。
    INSERT INTO course_learning.verify_award_fault(attempt_id) VALUES (v_old);
    v_rejected := false;
    BEGIN
        PERFORM course_learning.submit_practice(v_learner,v_old,v_token);
    EXCEPTION WHEN SQLSTATE 'P0410' THEN v_rejected := true;
    END;
    IF NOT v_rejected
       OR (SELECT submitted_at FROM course_learning.practice WHERE attempt_id = v_old) IS NOT NULL
       OR (SELECT is_correct FROM course_learning.answer_item WHERE attempt_id = v_old AND question_id = v_question) IS NOT NULL
       OR (SELECT selected_code FROM course_learning.answer_item WHERE attempt_id = v_old AND question_id = v_question) IS DISTINCT FROM 'A'
       OR (SELECT draft_rev FROM course_learning.practice WHERE attempt_id = v_old) IS DISTINCT FROM v_token
       OR EXISTS (SELECT 1 FROM course_learning.question_award WHERE learner_id = v_learner)
    THEN RAISE EXCEPTION 'T05: 失败交卷应恢复原草稿、修订号和积分'; END IF;

    DELETE FROM course_learning.verify_award_fault WHERE attempt_id = v_old;
    PERFORM course_learning.submit_practice(v_learner,v_old,v_token);
    PERFORM course_learning.submit_practice(v_learner,v_old,v_token);
    IF (SELECT count(*) FROM course_learning.question_award
         WHERE learner_id = v_learner AND question_id = v_question AND source_attempt_id = v_old) <> 1 THEN
        RAISE EXCEPTION 'T05: 成功重试及重发应共用一张首次答对凭证';
    END IF;

    v_new := course_learning.open_practice(v_learner,v_topic,'after-revision');
    v_token := course_learning.save_answer(v_learner,v_new,1,v_question,'A');
    PERFORM course_learning.submit_practice(v_learner,v_new,v_token);
    IF NOT EXISTS (SELECT 1 FROM course_learning.v_answer_history WHERE attempt_id = v_old
                    AND question_rev = 1 AND resource_rev = 1 AND correct_code = 'A' AND is_correct)
       OR NOT EXISTS (SELECT 1 FROM course_learning.v_answer_history WHERE attempt_id = v_new
                    AND question_rev = 2 AND resource_rev = 2 AND correct_code = 'B' AND is_correct = false)
    THEN RAISE EXCEPTION 'T08: 同选 A 的两张练习应按各自固定的版本判分'; END IF;
    RETURN 'PASS | resource+question creation atomic | injected failure reclaimed | retries=1 award | old A=true, new A=false';
END;
$$;
SELECT course_learning.verify_editor_integrity();
ROLLBACK;
