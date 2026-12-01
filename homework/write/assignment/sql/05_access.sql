-- 第 4 项。由迁移管理员在外层事务内执行。三个角色跨数据库共享，均不用于登录。
SET search_path TO course_learning;

CREATE FUNCTION course_learning.prepare_access_role(p_name text) RETURNS void AS $$
DECLARE
    v_id oid;
    v_marker text := 'course_learning/hw4/role-v1';
BEGIN
    IF p_name NOT IN ('course_hw4_learner','course_hw4_editor','course_hw4_executor') THEN
        RAISE EXCEPTION 'unexpected role name';
    END IF;
    v_id := (SELECT oid FROM pg_catalog.pg_roles WHERE rolname = p_name);
    IF v_id IS NULL THEN
        EXECUTE 'CREATE ROLE ' || quote_ident(p_name) || ' NOLOGIN PASSWORD DISABLE';
        EXECUTE 'COMMENT ON ROLE ' || quote_ident(p_name) || ' IS ' || quote_literal(v_marker);
        RETURN;
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_catalog.pg_shdescription
                    WHERE objoid=v_id AND classoid='pg_catalog.pg_authid'::regclass
                      AND description=v_marker)
       OR EXISTS (SELECT 1 FROM pg_catalog.pg_roles WHERE oid=v_id AND
                    (rolcanlogin OR rolsuper OR rolcreatedb OR rolcreaterole OR rolreplication
                     OR rolsystemadmin OR rolauditadmin OR rolmonitoradmin OR roloperatoradmin OR rolpolicyadmin))
       OR EXISTS (SELECT 1 FROM pg_catalog.pg_auth_members WHERE member=v_id OR roleid=v_id)
       OR EXISTS (SELECT 1 FROM pg_catalog.gs_db_privilege WHERE roleid=v_id) THEN
        RAISE EXCEPTION '同名角色 % 已有其他属性、成员或来源，请管理员独立核对', p_name;
    END IF;
END;
$$ LANGUAGE plpgsql SECURITY INVOKER;
SELECT course_learning.prepare_access_role('course_hw4_executor');
SELECT course_learning.prepare_access_role('course_hw4_learner');
SELECT course_learning.prepare_access_role('course_hw4_editor');
DROP FUNCTION course_learning.prepare_access_role(text);

CREATE TABLE course_learning.login_binding (
    login_role name PRIMARY KEY,
    login_oid oid NOT NULL UNIQUE,
    account_id bigint NOT NULL UNIQUE REFERENCES course_learning.account(account_id)
);
CREATE FUNCTION course_learning.bind_login_oid() RETURNS trigger AS $$
BEGIN
    NEW.login_oid := (SELECT r.oid FROM pg_catalog.pg_roles r WHERE r.rolname=NEW.login_role);
    IF NEW.login_oid IS NULL THEN RAISE EXCEPTION '请绑定已配置的数据库角色'; END IF;
    RETURN NEW;
END;
$$ LANGUAGE plpgsql SECURITY INVOKER;
CREATE TRIGGER bind_login_oid BEFORE INSERT OR UPDATE ON course_learning.login_binding
FOR EACH ROW EXECUTE PROCEDURE course_learning.bind_login_oid();

-- 账号管理员登记映射。SESSION_USER 由数据库认证；SET ROLE 不改变这个值。
-- 同名角色重建后 OID 随之变化，须经管理员重新绑定。
CREATE FUNCTION course_learning.session_actor(p_role varchar) RETURNS bigint AS $$
DECLARE
    v_actor bigint;
    v_login name;
BEGIN
    -- openGauss 会缓存 PL/pgSQL 静态语句的身份常量，每次调用重新解析 SESSION_USER。
    EXECUTE 'SELECT SESSION_USER' INTO v_login;
    v_actor := (SELECT a.account_id FROM course_learning.login_binding b
                  JOIN course_learning.account a ON a.account_id=b.account_id
                 WHERE b.login_role=v_login
                   AND pg_catalog.pg_has_role(v_login,b.login_oid,'MEMBER')
                   AND pg_catalog.pg_has_role(b.login_oid,v_login,'MEMBER')
                   AND a.is_active AND a.role_code=p_role);
    IF v_actor IS NULL THEN
        RAISE EXCEPTION '当前登录与启用的业务账号不匹配' USING ERRCODE = '42501';
    END IF;
    RETURN v_actor;
END;
$$ LANGUAGE plpgsql STABLE SECURITY INVOKER;

REVOKE ALL ON SCHEMA course_learning FROM PUBLIC;
GRANT USAGE ON SCHEMA course_learning TO course_hw4_learner, course_hw4_editor, course_hw4_executor;
-- 06 结束时收回本项 CREATE；它仅用于转移函数所有者。
GRANT CREATE ON SCHEMA course_learning TO course_hw4_executor;
GRANT SELECT ON course_learning.login_binding TO course_hw4_executor;
GRANT SELECT (account_id,role_code,is_active), UPDATE (is_active)
    ON course_learning.account TO course_hw4_executor;
GRANT SELECT ON course_learning.topic, course_learning.resource, course_learning.resource_version,
    course_learning.question, course_learning.question_version, course_learning.question_option,
    course_learning.practice, course_learning.answer_item, course_learning.learning_progress,
    course_learning.resource_award, course_learning.question_award TO course_hw4_executor;
GRANT SELECT ON course_learning.v_resource_catalog, course_learning.v_learning_progress,
    course_learning.v_answer_history, course_learning.v_answer_options, course_learning.v_attempt_result,
    course_learning.v_draft_options, course_learning.v_point_ledger, course_learning.v_learner_points
    TO course_hw4_executor;
GRANT INSERT, UPDATE ON course_learning.practice, course_learning.answer_item,
    course_learning.learning_progress TO course_hw4_executor;
GRANT INSERT ON course_learning.resource_award, course_learning.question_award TO course_hw4_executor;
GRANT UPDATE(status) ON course_learning.resource_version, course_learning.question_version TO course_hw4_executor;
GRANT UPDATE(topic_id) ON course_learning.topic TO course_hw4_executor;
GRANT UPDATE(resource_id) ON course_learning.resource TO course_hw4_executor;
GRANT UPDATE(question_id) ON course_learning.question TO course_hw4_executor;
GRANT USAGE, SELECT ON SEQUENCE course_learning.practice_attempt_id_seq TO course_hw4_executor;

-- 历史积分、正确项和原材料只通过下面的个人查询返回。
-- 限定旧事务函数及触发器辅助函数的调用者，公众角色只保留显式授权的接口。
REVOKE ALL ON FUNCTION
    course_learning.lock_actor(bigint,varchar),
    course_learning.guard_owner(),
    course_learning.guard_version(),
    course_learning.guard_option(),
    course_learning.lock_editable_resource(bigint,bigint),
    course_learning.publish_resource(bigint,bigint,integer,integer),
    course_learning.publish_question(bigint,bigint,integer,integer),
    course_learning.guard_progress(),
    course_learning.credit_progress(),
    course_learning.report_progress(bigint,bigint,integer,integer,integer),
    course_learning.guard_practice(),
    course_learning.guard_answer(),
    course_learning.grade_practice(),
    course_learning.open_practice(bigint,bigint,varchar,bigint),
    course_learning.save_answer(bigint,bigint,integer,bigint,varchar),
    course_learning.submit_practice(bigint,bigint,integer),
    course_learning.guard_award(),
    course_learning.resource_stats(bigint,bigint,timestamptz,timestamptz),
    course_learning.question_stats(bigint,bigint,timestamptz,timestamptz),
    course_learning.session_actor(varchar),
    course_learning.bind_login_oid()
    FROM PUBLIC;
GRANT EXECUTE ON FUNCTION
    course_learning.lock_actor(bigint,varchar),
    course_learning.guard_owner(),
    course_learning.guard_version(),
    course_learning.guard_option(),
    course_learning.lock_editable_resource(bigint,bigint),
    course_learning.publish_resource(bigint,bigint,integer,integer),
    course_learning.publish_question(bigint,bigint,integer,integer),
    course_learning.guard_progress(),
    course_learning.credit_progress(),
    course_learning.report_progress(bigint,bigint,integer,integer,integer),
    course_learning.guard_practice(),
    course_learning.guard_answer(),
    course_learning.grade_practice(),
    course_learning.open_practice(bigint,bigint,varchar,bigint),
    course_learning.save_answer(bigint,bigint,integer,bigint,varchar),
    course_learning.submit_practice(bigint,bigint,integer),
    course_learning.guard_award(),
    course_learning.resource_stats(bigint,bigint,timestamptz,timestamptz),
    course_learning.question_stats(bigint,bigint,timestamptz,timestamptz),
    course_learning.session_actor(varchar)
    TO course_hw4_executor;

CREATE FUNCTION course_learning.wrong_questions_for(p_learner bigint)
RETURNS TABLE (
    learner_id bigint, topic_id bigint, attempt_id bigint, mode varchar, submitted_at timestamptz,
    "position" integer, question_id bigint, question_rev integer, stem text, selected_code varchar,
    selected_text text, is_correct boolean, correct_code varchar, correct_text text, explanation text,
    resource_id bigint, resource_rev integer, resource_title text, body text, media_url text, duration_seconds integer
) LANGUAGE SQL STABLE SECURITY INVOKER AS $$
WITH ranked AS (
    SELECT p.attempt_id, p.submitted_at, a.question_id, a.position, a.is_correct,
           row_number() OVER (PARTITION BY a.question_id ORDER BY p.submitted_at DESC, p.attempt_id DESC) AS rn
    FROM course_learning.practice p
    JOIN course_learning.answer_item a ON a.attempt_id=p.attempt_id
    WHERE p.learner_id=$1 AND p.submitted_at IS NOT NULL
), recent AS (
    SELECT attempt_id,question_id,position,submitted_at
    FROM ranked WHERE rn=1 AND is_correct=FALSE
    ORDER BY submitted_at DESC,attempt_id DESC,position LIMIT 20
)
SELECT h.* FROM recent r
JOIN course_learning.v_answer_history h ON h.attempt_id=r.attempt_id AND h.question_id=r.question_id
ORDER BY r.submitted_at DESC,r.attempt_id DESC,r.position
$$;
ALTER FUNCTION course_learning.wrong_questions_for(bigint) OWNER TO course_hw4_executor;
REVOKE ALL ON FUNCTION course_learning.wrong_questions_for(bigint) FROM PUBLIC;

CREATE FUNCTION course_learning.my_open_practice(p_topic bigint,p_key varchar,p_review bigint DEFAULT NULL)
RETURNS bigint LANGUAGE SQL VOLATILE SECURITY DEFINER SET search_path = pg_catalog, course_learning, pg_temp AS $$
SELECT course_learning.open_practice(course_learning.session_actor('learner'),$1,$2,$3)
$$;
ALTER FUNCTION course_learning.my_open_practice(bigint,varchar,bigint) OWNER TO course_hw4_executor;
REVOKE ALL ON FUNCTION course_learning.my_open_practice(bigint,varchar,bigint) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION course_learning.my_open_practice(bigint,varchar,bigint) TO course_hw4_learner;

CREATE FUNCTION course_learning.my_save_answer(p_attempt bigint,p_expected integer,p_question bigint,p_code varchar)
RETURNS integer LANGUAGE SQL VOLATILE SECURITY DEFINER SET search_path = pg_catalog, course_learning, pg_temp AS $$
SELECT course_learning.save_answer(course_learning.session_actor('learner'),$1,$2,$3,$4)
$$;
ALTER FUNCTION course_learning.my_save_answer(bigint,integer,bigint,varchar) OWNER TO course_hw4_executor;
REVOKE ALL ON FUNCTION course_learning.my_save_answer(bigint,integer,bigint,varchar) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION course_learning.my_save_answer(bigint,integer,bigint,varchar) TO course_hw4_learner;

CREATE FUNCTION course_learning.my_submit_practice(p_attempt bigint,p_expected integer)
RETURNS bigint LANGUAGE SQL VOLATILE SECURITY DEFINER SET search_path = pg_catalog, course_learning, pg_temp AS $$
SELECT course_learning.submit_practice(course_learning.session_actor('learner'),$1,$2)
$$;
ALTER FUNCTION course_learning.my_submit_practice(bigint,integer) OWNER TO course_hw4_executor;
REVOKE ALL ON FUNCTION course_learning.my_submit_practice(bigint,integer) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION course_learning.my_submit_practice(bigint,integer) TO course_hw4_learner;

CREATE FUNCTION course_learning.my_report_progress(p_resource bigint,p_rev integer,p_start integer DEFAULT NULL,p_end integer DEFAULT NULL)
RETURNS integer LANGUAGE SQL VOLATILE SECURITY DEFINER SET search_path = pg_catalog, course_learning, pg_temp AS $$
SELECT course_learning.report_progress(course_learning.session_actor('learner'),$1,$2,$3,$4)
$$;
ALTER FUNCTION course_learning.my_report_progress(bigint,integer,integer,integer) OWNER TO course_hw4_executor;
REVOKE ALL ON FUNCTION course_learning.my_report_progress(bigint,integer,integer,integer) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION course_learning.my_report_progress(bigint,integer,integer,integer) TO course_hw4_learner;

CREATE FUNCTION course_learning.my_publish_resource(p_resource bigint,p_rev integer,p_expected integer)
RETURNS void LANGUAGE SQL VOLATILE SECURITY DEFINER SET search_path = pg_catalog, course_learning, pg_temp AS $$
SELECT course_learning.publish_resource(course_learning.session_actor('editor'),$1,$2,$3)
$$;
ALTER FUNCTION course_learning.my_publish_resource(bigint,integer,integer) OWNER TO course_hw4_executor;
REVOKE ALL ON FUNCTION course_learning.my_publish_resource(bigint,integer,integer) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION course_learning.my_publish_resource(bigint,integer,integer) TO course_hw4_editor;

CREATE FUNCTION course_learning.my_publish_question(p_question bigint,p_rev integer,p_expected integer)
RETURNS void LANGUAGE SQL VOLATILE SECURITY DEFINER SET search_path = pg_catalog, course_learning, pg_temp AS $$
SELECT course_learning.publish_question(course_learning.session_actor('editor'),$1,$2,$3)
$$;
ALTER FUNCTION course_learning.my_publish_question(bigint,integer,integer) OWNER TO course_hw4_executor;
REVOKE ALL ON FUNCTION course_learning.my_publish_question(bigint,integer,integer) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION course_learning.my_publish_question(bigint,integer,integer) TO course_hw4_editor;

-- 浏览已发布内容时可按专题筛选。目录返回材料正文或视频地址及发布版本。
CREATE FUNCTION course_learning.my_resource_catalog(p_topic bigint DEFAULT NULL)
RETURNS TABLE (
    topic_id bigint, topic_title text, resource_id bigint, kind varchar, resource_rev integer,
    resource_title text, body text, media_url text, duration_seconds integer, published_at timestamptz
) LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = pg_catalog, course_learning, pg_temp AS $$
BEGIN
    PERFORM course_learning.session_actor('learner');
    RETURN QUERY SELECT c.* FROM course_learning.v_resource_catalog c
     WHERE p_topic IS NULL OR c.topic_id=p_topic ORDER BY c.topic_id,c.resource_id;
END;
$$;
ALTER FUNCTION course_learning.my_resource_catalog(bigint) OWNER TO course_hw4_executor;
REVOKE ALL ON FUNCTION course_learning.my_resource_catalog(bigint) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION course_learning.my_resource_catalog(bigint) TO course_hw4_learner;

CREATE FUNCTION course_learning.my_learning_progress(p_topic bigint)
RETURNS TABLE (
    learner_id bigint, topic_id bigint, topic_title text, resource_id bigint, resource_rev integer,
    resource_title text, kind varchar, duration_seconds integer, confirmed_seconds integer,
    updated_at timestamptz, completed_at timestamptz
) LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = pg_catalog, course_learning, pg_temp AS $$
DECLARE
    v_actor bigint;
BEGIN
    v_actor := course_learning.session_actor('learner');
    RETURN QUERY SELECT h.* FROM course_learning.v_learning_progress h
     WHERE h.learner_id=v_actor AND h.topic_id=p_topic ORDER BY h.resource_id;
END;
$$;
ALTER FUNCTION course_learning.my_learning_progress(bigint) OWNER TO course_hw4_executor;
REVOKE ALL ON FUNCTION course_learning.my_learning_progress(bigint) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION course_learning.my_learning_progress(bigint) TO course_hw4_learner;

CREATE FUNCTION course_learning.my_draft_options(p_attempt bigint)
RETURNS TABLE (
    learner_id bigint, topic_id bigint, attempt_id bigint, draft_rev integer, "position" integer,
    question_id bigint, question_rev integer, stem text, code varchar, option_text text, selected_code varchar
) LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = pg_catalog, course_learning, pg_temp AS $$
DECLARE
    v_actor bigint;
BEGIN
    v_actor := course_learning.session_actor('learner');
    RETURN QUERY SELECT h.* FROM course_learning.v_draft_options h
     WHERE h.learner_id=v_actor AND h.attempt_id=p_attempt ORDER BY h.position,h.code;
END;
$$;
ALTER FUNCTION course_learning.my_draft_options(bigint) OWNER TO course_hw4_executor;
REVOKE ALL ON FUNCTION course_learning.my_draft_options(bigint) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION course_learning.my_draft_options(bigint) TO course_hw4_learner;

CREATE FUNCTION course_learning.my_answer_history(p_attempt bigint)
RETURNS TABLE (
    learner_id bigint, topic_id bigint, attempt_id bigint, mode varchar, submitted_at timestamptz,
    "position" integer, question_id bigint, question_rev integer, stem text, selected_code varchar,
    selected_text text, is_correct boolean, correct_code varchar, correct_text text, explanation text,
    resource_id bigint, resource_rev integer, resource_title text, body text, media_url text, duration_seconds integer
) LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = pg_catalog, course_learning, pg_temp AS $$
DECLARE
    v_actor bigint;
BEGIN
    v_actor := course_learning.session_actor('learner');
    RETURN QUERY SELECT h.* FROM course_learning.v_answer_history h
     WHERE h.learner_id=v_actor AND h.attempt_id=p_attempt ORDER BY h.position;
END;
$$;
ALTER FUNCTION course_learning.my_answer_history(bigint) OWNER TO course_hw4_executor;
REVOKE ALL ON FUNCTION course_learning.my_answer_history(bigint) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION course_learning.my_answer_history(bigint) TO course_hw4_learner;

CREATE FUNCTION course_learning.my_practice_history()
RETURNS TABLE (
    learner_id bigint, topic_id bigint, attempt_id bigint, mode varchar, submitted_at timestamptz,
    question_count bigint, correct_count bigint, new_points bigint
) LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = pg_catalog, course_learning, pg_temp AS $$
DECLARE
    v_actor bigint;
BEGIN
    v_actor := course_learning.session_actor('learner');
    RETURN QUERY SELECT h.* FROM course_learning.v_attempt_result h
     WHERE h.learner_id=v_actor ORDER BY h.submitted_at DESC,h.attempt_id DESC;
END;
$$;
ALTER FUNCTION course_learning.my_practice_history() OWNER TO course_hw4_executor;
REVOKE ALL ON FUNCTION course_learning.my_practice_history() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION course_learning.my_practice_history() TO course_hw4_learner;

CREATE FUNCTION course_learning.my_answer_options(p_attempt bigint)
RETURNS TABLE (
    learner_id bigint, attempt_id bigint, "position" integer, question_id bigint, question_rev integer,
    code varchar, option_text text, is_correct boolean, is_selected boolean
) LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = pg_catalog, course_learning, pg_temp AS $$
DECLARE
    v_actor bigint;
BEGIN
    v_actor := course_learning.session_actor('learner');
    RETURN QUERY SELECT h.* FROM course_learning.v_answer_options h
     WHERE h.learner_id=v_actor AND h.attempt_id=p_attempt ORDER BY h.position,h.code;
END;
$$;
ALTER FUNCTION course_learning.my_answer_options(bigint) OWNER TO course_hw4_executor;
REVOKE ALL ON FUNCTION course_learning.my_answer_options(bigint) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION course_learning.my_answer_options(bigint) TO course_hw4_learner;

CREATE FUNCTION course_learning.my_attempt_result(p_attempt bigint)
RETURNS TABLE (
    learner_id bigint, topic_id bigint, attempt_id bigint, mode varchar, submitted_at timestamptz,
    question_count bigint, correct_count bigint, new_points bigint
) LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = pg_catalog, course_learning, pg_temp AS $$
DECLARE
    v_actor bigint;
BEGIN
    v_actor := course_learning.session_actor('learner');
    RETURN QUERY SELECT h.* FROM course_learning.v_attempt_result h
     WHERE h.learner_id=v_actor AND h.attempt_id=p_attempt ORDER BY h.attempt_id;
END;
$$;
ALTER FUNCTION course_learning.my_attempt_result(bigint) OWNER TO course_hw4_executor;
REVOKE ALL ON FUNCTION course_learning.my_attempt_result(bigint) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION course_learning.my_attempt_result(bigint) TO course_hw4_learner;

CREATE FUNCTION course_learning.my_point_ledger()
RETURNS TABLE (
    learner_id bigint, award_type varchar, points integer, awarded_at timestamptz, topic_id bigint,
    resource_id bigint, resource_rev integer, question_id bigint, question_rev integer, source_attempt_id bigint
) LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = pg_catalog, course_learning, pg_temp AS $$
DECLARE
    v_actor bigint;
BEGIN
    v_actor := course_learning.session_actor('learner');
    RETURN QUERY SELECT h.* FROM course_learning.v_point_ledger h
     WHERE h.learner_id=v_actor ORDER BY h.awarded_at,h.award_type,h.resource_id,h.question_id;
END;
$$;
ALTER FUNCTION course_learning.my_point_ledger() OWNER TO course_hw4_executor;
REVOKE ALL ON FUNCTION course_learning.my_point_ledger() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION course_learning.my_point_ledger() TO course_hw4_learner;

CREATE FUNCTION course_learning.my_points()
RETURNS TABLE (
    learner_id bigint, total_points bigint
) LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = pg_catalog, course_learning, pg_temp AS $$
DECLARE
    v_actor bigint;
BEGIN
    v_actor := course_learning.session_actor('learner');
    RETURN QUERY SELECT h.* FROM course_learning.v_learner_points h
     WHERE h.learner_id=v_actor ORDER BY h.learner_id;
END;
$$;
ALTER FUNCTION course_learning.my_points() OWNER TO course_hw4_executor;
REVOKE ALL ON FUNCTION course_learning.my_points() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION course_learning.my_points() TO course_hw4_learner;

CREATE FUNCTION course_learning.my_wrong_questions()
RETURNS TABLE (
    learner_id bigint, topic_id bigint, attempt_id bigint, mode varchar, submitted_at timestamptz,
    "position" integer, question_id bigint, question_rev integer, stem text, selected_code varchar,
    selected_text text, is_correct boolean, correct_code varchar, correct_text text, explanation text,
    resource_id bigint, resource_rev integer, resource_title text, body text, media_url text, duration_seconds integer
) LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = pg_catalog, course_learning, pg_temp AS $$
DECLARE
    v_actor bigint;
BEGIN
    v_actor := course_learning.session_actor('learner');
    RETURN QUERY SELECT h.* FROM course_learning.wrong_questions_for(v_actor) h
     ORDER BY h.submitted_at DESC,h.attempt_id DESC,h.position;
END;
$$;
ALTER FUNCTION course_learning.my_wrong_questions() OWNER TO course_hw4_executor;
REVOKE ALL ON FUNCTION course_learning.my_wrong_questions() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION course_learning.my_wrong_questions() TO course_hw4_learner;

CREATE FUNCTION course_learning.my_resource_stats(p_topic bigint,p_from timestamptz,p_to timestamptz)
RETURNS TABLE (resource_id bigint,learner_count bigint) LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = pg_catalog, course_learning, pg_temp AS $$
DECLARE
    v_actor bigint;
BEGIN
    v_actor := course_learning.session_actor('editor');
    RETURN QUERY SELECT s.* FROM course_learning.resource_stats(v_actor,p_topic,p_from,p_to) s;
END;
$$;
ALTER FUNCTION course_learning.my_resource_stats(bigint,timestamptz,timestamptz) OWNER TO course_hw4_executor;
REVOKE ALL ON FUNCTION course_learning.my_resource_stats(bigint,timestamptz,timestamptz) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION course_learning.my_resource_stats(bigint,timestamptz,timestamptz) TO course_hw4_editor;

CREATE FUNCTION course_learning.my_question_stats(p_topic bigint,p_from timestamptz,p_to timestamptz)
RETURNS TABLE (question_id bigint,answer_count bigint,wrong_count bigint,error_rate numeric) LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = pg_catalog, course_learning, pg_temp AS $$
DECLARE
    v_actor bigint;
BEGIN
    v_actor := course_learning.session_actor('editor');
    RETURN QUERY SELECT s.* FROM course_learning.question_stats(v_actor,p_topic,p_from,p_to) s;
END;
$$;
ALTER FUNCTION course_learning.my_question_stats(bigint,timestamptz,timestamptz) OWNER TO course_hw4_executor;
REVOKE ALL ON FUNCTION course_learning.my_question_stats(bigint,timestamptz,timestamptz) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION course_learning.my_question_stats(bigint,timestamptz,timestamptz) TO course_hw4_editor;
