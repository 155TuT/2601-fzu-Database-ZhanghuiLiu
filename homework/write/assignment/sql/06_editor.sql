-- 编辑端的会话入口。保存已有草稿须提供读出的 draft_rev；expected = 0 表示另开下一版。
SET search_path TO course_learning;

GRANT SELECT, INSERT, UPDATE ON course_learning.topic, course_learning.resource_version,
    course_learning.question_version TO course_hw4_executor;
GRANT SELECT, INSERT ON course_learning.resource, course_learning.question TO course_hw4_executor;
GRANT UPDATE (resource_id) ON course_learning.resource TO course_hw4_executor;
GRANT UPDATE (question_id) ON course_learning.question TO course_hw4_executor;
GRANT SELECT, INSERT, DELETE ON course_learning.question_option TO course_hw4_executor;
GRANT USAGE ON SEQUENCE course_learning.topic_topic_id_seq, course_learning.resource_resource_id_seq,
    course_learning.question_question_id_seq TO course_hw4_executor;

-- 依次锁定编辑账号、专题、资源和题目，保持与发布入口相同的加锁顺序。
CREATE FUNCTION course_learning.lock_editor_topic(p_topic bigint)
RETURNS void LANGUAGE plpgsql SECURITY INVOKER AS $$
DECLARE
    v_editor bigint;
BEGIN
    v_editor := course_learning.session_actor('editor');
    PERFORM course_learning.lock_actor(v_editor, 'editor');
    PERFORM 1 FROM course_learning.topic
     WHERE topic_id = p_topic AND editor_id = v_editor AND status IN ('draft','published') FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION '请选择本人可编辑的专题' USING ERRCODE = '42501'; END IF;
END;
$$;

CREATE FUNCTION course_learning.lock_editor_resource(p_resource bigint)
RETURNS void LANGUAGE plpgsql SECURITY INVOKER AS $$
BEGIN
    PERFORM course_learning.lock_editor_topic(
        (SELECT topic_id FROM course_learning.resource WHERE resource_id = p_resource));
    PERFORM 1 FROM course_learning.resource WHERE resource_id = p_resource FOR UPDATE;
END;
$$;

CREATE FUNCTION course_learning.lock_editor_question(p_question bigint)
RETURNS bigint LANGUAGE plpgsql SECURITY INVOKER AS $$
DECLARE
    v_resource bigint;
BEGIN
    v_resource := (SELECT resource_id FROM course_learning.question WHERE question_id = p_question);
    PERFORM course_learning.lock_editor_resource(v_resource);
    PERFORM 1 FROM course_learning.question WHERE question_id = p_question FOR UPDATE;
    RETURN v_resource;
END;
$$;

CREATE FUNCTION course_learning.editor_create_topic(p_title text, p_summary text)
RETURNS bigint LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, course_learning, pg_temp AS $$
DECLARE
    v_topic bigint;
    v_editor bigint;
BEGIN
    v_editor := course_learning.session_actor('editor');
    INSERT INTO course_learning.topic(editor_id, title, summary)
    VALUES (v_editor, p_title, p_summary) RETURNING topic_id INTO v_topic;
    RETURN v_topic;
END;
$$;

CREATE FUNCTION course_learning.editor_save_topic(p_topic bigint, p_expected integer,
    p_title text, p_summary text, p_status varchar)
RETURNS integer LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, course_learning, pg_temp AS $$
BEGIN
    PERFORM course_learning.lock_editor_topic(p_topic);
    UPDATE course_learning.topic
       SET title = p_title, summary = p_summary, status = p_status
     WHERE topic_id = p_topic AND draft_rev = p_expected
       AND ((status = 'draft' AND p_status IN ('draft','published'))
         OR (status = 'published' AND p_status IN ('published','archived')));
    IF NOT FOUND THEN RAISE EXCEPTION '请核对专题修订号和发布状态'; END IF;
    RETURN p_expected + 1;
END;
$$;

CREATE FUNCTION course_learning.editor_create_resource(p_topic bigint, p_kind varchar,
    p_title text, p_body text, p_media_url text, p_duration integer)
RETURNS bigint LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, course_learning, pg_temp AS $$
DECLARE
    v_resource bigint;
BEGIN
    PERFORM course_learning.lock_editor_topic(p_topic);
    INSERT INTO course_learning.resource(topic_id, kind) VALUES (p_topic, p_kind)
        RETURNING resource_id INTO v_resource;
    INSERT INTO course_learning.resource_version(resource_id, rev, title, body, media_url, duration_seconds)
    VALUES (v_resource, 1, p_title, p_body, p_media_url, p_duration);
    RETURN v_resource;
END;
$$;

CREATE FUNCTION course_learning.editor_resource_draft(p_resource bigint, p_rev integer,
    p_expected integer, p_title text, p_body text, p_media_url text, p_duration integer)
RETURNS integer LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, course_learning, pg_temp AS $$
DECLARE
    v_next integer;
BEGIN
    PERFORM course_learning.lock_editor_resource(p_resource);
    IF p_expected = 0 THEN
        SELECT coalesce(max(rev), 0) + 1 INTO v_next
          FROM course_learning.resource_version WHERE resource_id = p_resource;
        IF p_rev IS DISTINCT FROM v_next THEN RAISE EXCEPTION '下一资源版本号为 %', v_next; END IF;
        INSERT INTO course_learning.resource_version(resource_id, rev, title, body, media_url, duration_seconds)
        VALUES (p_resource, p_rev, p_title, p_body, p_media_url, p_duration);
        RETURN 1;
    END IF;
    UPDATE course_learning.resource_version
       SET title = p_title, body = p_body, media_url = p_media_url, duration_seconds = p_duration
     WHERE resource_id = p_resource AND rev = p_rev AND status = 'draft' AND draft_rev = p_expected;
    IF NOT FOUND THEN RAISE EXCEPTION '请刷新资源草稿和修订号'; END IF;
    RETURN p_expected + 1;
END;
$$;

CREATE FUNCTION course_learning.editor_create_question(p_resource bigint, p_source_rev integer,
    p_stem text, p_explanation text)
RETURNS bigint LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, course_learning, pg_temp AS $$
DECLARE
    v_question bigint;
BEGIN
    PERFORM course_learning.lock_editor_resource(p_resource);
    INSERT INTO course_learning.question(resource_id) VALUES (p_resource)
        RETURNING question_id INTO v_question;
    INSERT INTO course_learning.question_version(question_id, rev, resource_id, resource_rev, stem, explanation)
    VALUES (v_question, 1, p_resource, p_source_rev, p_stem, p_explanation);
    RETURN v_question;
END;
$$;

CREATE FUNCTION course_learning.editor_question_draft(p_question bigint, p_rev integer,
    p_expected integer, p_source_rev integer, p_stem text, p_explanation text)
RETURNS integer LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, course_learning, pg_temp AS $$
DECLARE
    v_resource bigint;
    v_next integer;
BEGIN
    v_resource := course_learning.lock_editor_question(p_question);
    IF p_expected = 0 THEN
        SELECT coalesce(max(rev), 0) + 1 INTO v_next
          FROM course_learning.question_version WHERE question_id = p_question;
        IF p_rev IS DISTINCT FROM v_next THEN RAISE EXCEPTION '下一题目版本号为 %', v_next; END IF;
        INSERT INTO course_learning.question_version(question_id, rev, resource_id, resource_rev, stem, explanation)
        VALUES (p_question, p_rev, v_resource, p_source_rev, p_stem, p_explanation);
        RETURN 1;
    END IF;
    UPDATE course_learning.question_version
       SET stem = p_stem, explanation = p_explanation, resource_rev = p_source_rev
     WHERE question_id = p_question AND rev = p_rev AND status = 'draft' AND draft_rev = p_expected;
    IF NOT FOUND THEN RAISE EXCEPTION '请刷新题目草稿和修订号'; END IF;
    RETURN p_expected + 1;
END;
$$;

-- A 至 D 的文字可逐项填写；NULL 表示草稿中暂缺该项。一次调用替换整组，并返回最终修订号。
CREATE FUNCTION course_learning.editor_replace_options(p_question bigint, p_rev integer, p_expected integer,
    p_a text, p_b text, p_c text, p_d text, p_correct varchar)
RETURNS integer LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, course_learning, pg_temp AS $$
DECLARE
    v_result integer;
BEGIN
    PERFORM course_learning.lock_editor_question(p_question);
    PERFORM 1 FROM course_learning.question_version
     WHERE question_id = p_question AND rev = p_rev AND status = 'draft' AND draft_rev = p_expected FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION '请刷新题目草稿和修订号'; END IF;
    IF p_correct IS NOT NULL AND
       (p_correct NOT IN ('A','B','C','D') OR
        (CASE p_correct WHEN 'A' THEN p_a WHEN 'B' THEN p_b WHEN 'C' THEN p_c WHEN 'D' THEN p_d END) IS NULL)
    THEN RAISE EXCEPTION '正确项须指向本次草稿中已填写的选项'; END IF;

    DELETE FROM course_learning.question_option WHERE question_id = p_question AND question_rev = p_rev;
    INSERT INTO course_learning.question_option(question_id, question_rev, code, option_text, is_correct)
         SELECT p_question, p_rev, x.code, x.label, coalesce(x.code = p_correct, false)
           FROM (VALUES ('A',p_a), ('B',p_b), ('C',p_c), ('D',p_d)) AS x(code,label)
          WHERE x.label IS NOT NULL;
    SELECT draft_rev INTO v_result FROM course_learning.question_version WHERE question_id = p_question AND rev = p_rev;
    RETURN v_result;
END;
$$;

CREATE FUNCTION course_learning.editor_topics()
RETURNS SETOF course_learning.topic LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path = pg_catalog, course_learning, pg_temp AS $$
DECLARE
    v_editor bigint;
BEGIN
    v_editor := course_learning.session_actor('editor');
    RETURN QUERY SELECT t.* FROM course_learning.topic t WHERE t.editor_id = v_editor;
END;
$$;

CREATE FUNCTION course_learning.editor_resources(p_topic bigint)
RETURNS TABLE(resource_id bigint, kind varchar, rev integer, draft_rev integer, status varchar,
    title text, body text, media_url text, duration_seconds integer)
LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path = pg_catalog, course_learning, pg_temp AS $$
DECLARE
    v_editor bigint;
BEGIN
    v_editor := course_learning.session_actor('editor');
    RETURN QUERY SELECT r.resource_id, r.kind, rv.rev, rv.draft_rev, rv.status,
                        rv.title, rv.body, rv.media_url, rv.duration_seconds
      FROM course_learning.topic t JOIN course_learning.resource r ON r.topic_id = t.topic_id
      JOIN course_learning.resource_version rv ON rv.resource_id = r.resource_id
     WHERE t.topic_id = p_topic AND t.editor_id = v_editor;
END;
$$;

CREATE FUNCTION course_learning.editor_questions(p_resource bigint)
RETURNS TABLE(question_id bigint, resource_rev integer, rev integer, draft_rev integer, status varchar,
    stem text, explanation text, code varchar, option_text text, is_correct boolean)
LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path = pg_catalog, course_learning, pg_temp AS $$
DECLARE
    v_editor bigint;
BEGIN
    v_editor := course_learning.session_actor('editor');
    RETURN QUERY SELECT qv.question_id, qv.resource_rev, qv.rev, qv.draft_rev, qv.status,
                        qv.stem, qv.explanation, o.code, o.option_text, o.is_correct
      FROM course_learning.topic t JOIN course_learning.resource r ON r.topic_id = t.topic_id
      JOIN course_learning.question_version qv ON qv.resource_id = r.resource_id
      LEFT JOIN course_learning.question_option o ON o.question_id = qv.question_id AND o.question_rev = qv.rev
     WHERE r.resource_id = p_resource AND t.editor_id = v_editor;
END;
$$;

-- 对外只开放绑定编辑身份的入口。锁函数留在执行角色内部。
ALTER FUNCTION course_learning.lock_editor_topic(bigint) OWNER TO course_hw4_executor;
REVOKE ALL ON FUNCTION course_learning.lock_editor_topic(bigint) FROM PUBLIC;
ALTER FUNCTION course_learning.lock_editor_resource(bigint) OWNER TO course_hw4_executor;
REVOKE ALL ON FUNCTION course_learning.lock_editor_resource(bigint) FROM PUBLIC;
ALTER FUNCTION course_learning.lock_editor_question(bigint) OWNER TO course_hw4_executor;
REVOKE ALL ON FUNCTION course_learning.lock_editor_question(bigint) FROM PUBLIC;
ALTER FUNCTION course_learning.editor_create_topic(text,text) OWNER TO course_hw4_executor;
REVOKE ALL ON FUNCTION course_learning.editor_create_topic(text,text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION course_learning.editor_create_topic(text,text) TO course_hw4_editor;
ALTER FUNCTION course_learning.editor_save_topic(bigint,integer,text,text,varchar) OWNER TO course_hw4_executor;
REVOKE ALL ON FUNCTION course_learning.editor_save_topic(bigint,integer,text,text,varchar) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION course_learning.editor_save_topic(bigint,integer,text,text,varchar) TO course_hw4_editor;
ALTER FUNCTION course_learning.editor_create_resource(bigint,varchar,text,text,text,integer) OWNER TO course_hw4_executor;
REVOKE ALL ON FUNCTION course_learning.editor_create_resource(bigint,varchar,text,text,text,integer) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION course_learning.editor_create_resource(bigint,varchar,text,text,text,integer) TO course_hw4_editor;
ALTER FUNCTION course_learning.editor_resource_draft(bigint,integer,integer,text,text,text,integer) OWNER TO course_hw4_executor;
REVOKE ALL ON FUNCTION course_learning.editor_resource_draft(bigint,integer,integer,text,text,text,integer) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION course_learning.editor_resource_draft(bigint,integer,integer,text,text,text,integer) TO course_hw4_editor;
ALTER FUNCTION course_learning.editor_create_question(bigint,integer,text,text) OWNER TO course_hw4_executor;
REVOKE ALL ON FUNCTION course_learning.editor_create_question(bigint,integer,text,text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION course_learning.editor_create_question(bigint,integer,text,text) TO course_hw4_editor;
ALTER FUNCTION course_learning.editor_question_draft(bigint,integer,integer,integer,text,text) OWNER TO course_hw4_executor;
REVOKE ALL ON FUNCTION course_learning.editor_question_draft(bigint,integer,integer,integer,text,text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION course_learning.editor_question_draft(bigint,integer,integer,integer,text,text) TO course_hw4_editor;
ALTER FUNCTION course_learning.editor_replace_options(bigint,integer,integer,text,text,text,text,varchar) OWNER TO course_hw4_executor;
REVOKE ALL ON FUNCTION course_learning.editor_replace_options(bigint,integer,integer,text,text,text,text,varchar) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION course_learning.editor_replace_options(bigint,integer,integer,text,text,text,text,varchar) TO course_hw4_editor;
ALTER FUNCTION course_learning.editor_topics() OWNER TO course_hw4_executor;
REVOKE ALL ON FUNCTION course_learning.editor_topics() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION course_learning.editor_topics() TO course_hw4_editor;
ALTER FUNCTION course_learning.editor_resources(bigint) OWNER TO course_hw4_executor;
REVOKE ALL ON FUNCTION course_learning.editor_resources(bigint) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION course_learning.editor_resources(bigint) TO course_hw4_editor;
ALTER FUNCTION course_learning.editor_questions(bigint) OWNER TO course_hw4_executor;
REVOKE ALL ON FUNCTION course_learning.editor_questions(bigint) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION course_learning.editor_questions(bigint) TO course_hw4_editor;
REVOKE CREATE ON SCHEMA course_learning FROM course_hw4_executor;
