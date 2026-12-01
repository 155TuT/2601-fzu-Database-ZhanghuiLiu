-- 内容版本、学习进度和答卷的业务写入。每次调用参加调用方的事务。
SET search_path TO course_learning;

CREATE FUNCTION course_learning.lock_actor(p_id bigint, p_role varchar) RETURNS void AS $$
BEGIN
    PERFORM 1 FROM course_learning.account
     WHERE account_id = p_id AND is_active AND role_code = p_role FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION '需要启用的 % 账号', p_role; END IF;
END;
$$ LANGUAGE plpgsql;

CREATE FUNCTION course_learning.guard_owner() RETURNS trigger AS $$
BEGIN
    IF TG_TABLE_NAME = 'topic' THEN
        IF TG_OP = 'UPDATE' THEN
            IF NEW.editor_id IS DISTINCT FROM OLD.editor_id OR NEW.topic_id <> OLD.topic_id THEN
                RAISE EXCEPTION '专题编号与归属已固定';
            END IF;
            NEW.draft_rev := OLD.draft_rev + 1;
        END IF;
        PERFORM course_learning.lock_actor(NEW.editor_id, 'editor');
    ELSIF TG_TABLE_NAME = 'resource' THEN
        IF NEW.kind <> OLD.kind OR NEW.topic_id <> OLD.topic_id OR NEW.resource_id <> OLD.resource_id THEN
            RAISE EXCEPTION '资源编号、类型与专题已固定';
        END IF;
    ELSIF TG_TABLE_NAME = 'question' THEN
        IF NEW.resource_id <> OLD.resource_id OR NEW.question_id <> OLD.question_id THEN
            RAISE EXCEPTION '题号与所属资源已固定';
        END IF;
    ELSE
        IF NEW.role_code <> OLD.role_code OR NEW.account_id <> OLD.account_id THEN
            RAISE EXCEPTION '账号编号与角色已固定';
        END IF;
    END IF;
    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

CREATE TRIGGER guard_topic BEFORE INSERT OR UPDATE ON course_learning.topic
FOR EACH ROW EXECUTE PROCEDURE course_learning.guard_owner();
CREATE TRIGGER guard_resource BEFORE UPDATE ON course_learning.resource
FOR EACH ROW EXECUTE PROCEDURE course_learning.guard_owner();
CREATE TRIGGER guard_question BEFORE UPDATE ON course_learning.question
FOR EACH ROW EXECUTE PROCEDURE course_learning.guard_owner();
CREATE TRIGGER guard_account BEFORE UPDATE ON course_learning.account
FOR EACH ROW EXECUTE PROCEDURE course_learning.guard_owner();

CREATE FUNCTION course_learning.guard_version() RETURNS trigger AS $$
DECLARE
    v_last integer;
    v_kind varchar;
    v_options integer;
    v_correct integer;
BEGIN
    IF TG_OP = 'DELETE' THEN
        IF OLD.status <> 'draft' THEN RAISE EXCEPTION '已发布的历史版本须保留'; END IF;
        RETURN OLD;
    END IF;
    IF TG_OP = 'INSERT' THEN
        IF NEW.status <> 'draft' THEN RAISE EXCEPTION '请先建立草稿，再发布版本'; END IF;
        IF TG_TABLE_NAME = 'resource_version' THEN
            PERFORM 1 FROM course_learning.resource WHERE resource_id = NEW.resource_id FOR UPDATE;
            SELECT max(rev) INTO v_last FROM course_learning.resource_version WHERE resource_id = NEW.resource_id;
        ELSE
            PERFORM 1 FROM course_learning.question WHERE question_id = NEW.question_id FOR UPDATE;
            SELECT max(rev) INTO v_last FROM course_learning.question_version WHERE question_id = NEW.question_id;
        END IF;
        IF NEW.rev <= coalesce(v_last, 0) THEN RAISE EXCEPTION '新版本号应大于 %', v_last; END IF;
        NEW.draft_rev := 1;
        NEW.published_at := NULL;
        RETURN NEW;
    END IF;

    IF NEW.rev <> OLD.rev OR NEW.resource_id <> OLD.resource_id THEN RAISE EXCEPTION '版本标识已固定'; END IF;
    IF TG_TABLE_NAME = 'question_version' THEN
        IF NEW.question_id <> OLD.question_id THEN RAISE EXCEPTION '稳定题号已固定'; END IF;
    END IF;
    IF OLD.status <> 'draft' THEN
        IF OLD.status <> 'published' OR NEW.status <> 'archived' THEN
            RAISE EXCEPTION '已发布版本只接受归档';
        END IF;
        NEW.status := OLD.status;
        IF NEW IS DISTINCT FROM OLD THEN RAISE EXCEPTION '归档须保留原版本的完整内容'; END IF;
        NEW.status := 'archived';
        RETURN NEW;
    END IF;

    NEW.draft_rev := OLD.draft_rev + 1;
    NEW.published_at := NULL;
    IF NEW.status = 'draft' THEN RETURN NEW; END IF;
    IF NEW.status <> 'published' THEN RAISE EXCEPTION '草稿须先发布'; END IF;
    SELECT max(r.kind) INTO v_kind FROM course_learning.resource r
     JOIN course_learning.topic t ON t.topic_id = r.topic_id
     WHERE r.resource_id = NEW.resource_id AND t.status = 'published';
    IF v_kind IS NULL THEN RAISE EXCEPTION '请先发布所属专题'; END IF;

    IF TG_TABLE_NAME = 'resource_version' THEN
        IF nullif(btrim(NEW.title), '') IS NULL THEN RAISE EXCEPTION '请填写资源标题'; END IF;
        IF v_kind = 'article' AND (nullif(btrim(NEW.body), '') IS NULL OR NEW.media_url IS NOT NULL OR NEW.duration_seconds IS NOT NULL) THEN
            RAISE EXCEPTION '图文需要正文，媒体地址和时长应留空';
        ELSIF v_kind = 'video' AND (nullif(btrim(NEW.media_url), '') IS NULL OR coalesce(NEW.duration_seconds, 0) <= 0 OR NEW.body IS NOT NULL) THEN
            RAISE EXCEPTION '视频需要媒体地址和正时长，正文应留空';
        END IF;
    ELSE
        PERFORM 1 FROM course_learning.resource_version
         WHERE resource_id = NEW.resource_id AND rev = NEW.resource_rev AND status = 'published' FOR SHARE;
        IF NOT FOUND THEN RAISE EXCEPTION '请引用当前已发布的资源版本'; END IF;
        IF nullif(btrim(NEW.stem), '') IS NULL OR nullif(btrim(NEW.explanation), '') IS NULL THEN
            RAISE EXCEPTION '请填写题干和解析';
        END IF;
        SELECT count(*), count(CASE WHEN is_correct THEN 1 END) INTO v_options, v_correct
          FROM course_learning.question_option
         WHERE question_id = NEW.question_id AND question_rev = NEW.rev;
        IF v_options <> 4 OR v_correct <> 1 THEN
            RAISE EXCEPTION '需要 A 至 D 四个选项、一个正确项，当前有 % 个选项、% 个正确项', v_options, v_correct;
        END IF;
    END IF;
    NEW.published_at := clock_timestamp();
    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

CREATE TRIGGER guard_resource_version BEFORE INSERT OR UPDATE OR DELETE ON course_learning.resource_version
FOR EACH ROW EXECUTE PROCEDURE course_learning.guard_version();
CREATE TRIGGER guard_question_version BEFORE INSERT OR UPDATE OR DELETE ON course_learning.question_version
FOR EACH ROW EXECUTE PROCEDURE course_learning.guard_version();

CREATE FUNCTION course_learning.guard_option() RETURNS trigger AS $$
DECLARE
    v_q bigint;
    v_rev integer;
BEGIN
    IF TG_OP = 'DELETE' THEN v_q := OLD.question_id; v_rev := OLD.question_rev;
    ELSE v_q := NEW.question_id; v_rev := NEW.question_rev;
    END IF;
    IF TG_OP = 'UPDATE' THEN
        IF NEW.question_id <> OLD.question_id OR NEW.question_rev <> OLD.question_rev OR NEW.code <> OLD.code THEN
            RAISE EXCEPTION '请在原版本、原选项上修改文字或正确标记';
        END IF;
    END IF;
    -- 父行的更新同时锁定草稿并推进修订号，发布与并发修改选项据此互斥。
    UPDATE course_learning.question_version SET draft_rev = draft_rev + 1
     WHERE question_id = v_q AND rev = v_rev AND status = 'draft';
    IF NOT FOUND THEN RAISE EXCEPTION '仅草稿题版可编辑选项'; END IF;
    IF TG_OP = 'DELETE' THEN RETURN OLD; END IF;
    RETURN NEW;
END;
$$ LANGUAGE plpgsql;
CREATE TRIGGER guard_option BEFORE INSERT OR UPDATE OR DELETE ON course_learning.question_option
FOR EACH ROW EXECUTE PROCEDURE course_learning.guard_option();

CREATE FUNCTION course_learning.lock_editable_resource(p_editor bigint, p_resource bigint) RETURNS void AS $$
BEGIN
    PERFORM course_learning.lock_actor(p_editor, 'editor');
    PERFORM 1 FROM course_learning.topic t
     WHERE t.topic_id = (SELECT r.topic_id FROM course_learning.resource r WHERE r.resource_id = p_resource)
       AND t.editor_id = p_editor AND t.status = 'published' FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION '请选择本人负责且已发布的专题'; END IF;
    PERFORM 1 FROM course_learning.resource WHERE resource_id = p_resource FOR UPDATE;
END;
$$ LANGUAGE plpgsql;

CREATE FUNCTION course_learning.publish_resource(p_editor bigint, p_resource bigint, p_rev integer, p_expected integer)
RETURNS void AS $$
BEGIN
    PERFORM course_learning.lock_editable_resource(p_editor, p_resource);
    PERFORM 1 FROM course_learning.resource_version WHERE resource_id = p_resource AND rev = p_rev
       AND status = 'draft' AND draft_rev = p_expected FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION '请刷新资源草稿和修订号'; END IF;
    UPDATE course_learning.resource_version SET status = 'archived' WHERE resource_id = p_resource AND status = 'published';
    UPDATE course_learning.resource_version SET status = 'published' WHERE resource_id = p_resource AND rev = p_rev;
END;
$$ LANGUAGE plpgsql;

CREATE FUNCTION course_learning.publish_question(p_editor bigint, p_question bigint, p_rev integer, p_expected integer)
RETURNS void AS $$
DECLARE
    v_resource bigint;
BEGIN
    v_resource := (SELECT resource_id FROM course_learning.question WHERE question_id = p_question);
    PERFORM course_learning.lock_editable_resource(p_editor, v_resource);
    PERFORM 1 FROM course_learning.question WHERE question_id = p_question FOR UPDATE;
    PERFORM 1 FROM course_learning.question_version WHERE question_id = p_question AND rev = p_rev
       AND status = 'draft' AND draft_rev = p_expected FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION '请刷新题目草稿和修订号'; END IF;
    UPDATE course_learning.question_version SET status = 'archived' WHERE question_id = p_question AND status = 'published';
    UPDATE course_learning.question_version SET status = 'published' WHERE question_id = p_question AND rev = p_rev;
END;
$$ LANGUAGE plpgsql;

-- 先锁学员账号，再合并同一资源版本的进度。两台设备共用同一条连续播放前沿。
CREATE FUNCTION course_learning.guard_progress() RETURNS trigger AS $$
DECLARE
    v_kind varchar;
    v_duration integer;
BEGIN
    IF TG_OP = 'DELETE' THEN RAISE EXCEPTION '学习记录须保留'; END IF;
    PERFORM course_learning.lock_actor(NEW.learner_id, 'learner');
    SELECT max(r.kind), max(rv.duration_seconds) INTO v_kind, v_duration
      FROM course_learning.resource_version rv
      JOIN course_learning.resource r ON r.resource_id = rv.resource_id
      JOIN course_learning.topic t ON t.topic_id = r.topic_id
     WHERE rv.resource_id = NEW.resource_id AND rv.rev = NEW.resource_rev AND rv.status <> 'draft'
       AND ((t.status = 'published' AND rv.status = 'published') OR TG_OP = 'UPDATE'
            OR EXISTS (SELECT 1 FROM course_learning.practice p
                         JOIN course_learning.answer_item a ON a.attempt_id = p.attempt_id
                         JOIN course_learning.question_version qv ON qv.question_id = a.question_id AND qv.rev = a.question_rev
                        WHERE p.learner_id = NEW.learner_id AND p.submitted_at IS NOT NULL
                          AND qv.resource_id = rv.resource_id AND qv.resource_rev = rv.rev));
    IF v_kind IS NULL THEN RAISE EXCEPTION '请选择已发布资源或本人历史答卷中的资源版本'; END IF;
    IF TG_OP = 'UPDATE' THEN
        IF NEW.learner_id <> OLD.learner_id OR NEW.resource_id <> OLD.resource_id OR NEW.resource_rev <> OLD.resource_rev
            OR NEW.confirmed_seconds < OLD.confirmed_seconds THEN RAISE EXCEPTION '进度应在同一版本上连续前进'; END IF;
    END IF;
    NEW.updated_at := clock_timestamp();
    IF v_kind = 'video' THEN
        IF NEW.confirmed_seconds > v_duration THEN RAISE EXCEPTION '播放终点超出视频时长'; END IF;
        IF NEW.confirmed_seconds = v_duration THEN NEW.completed_at := NEW.updated_at;
        ELSE NEW.completed_at := NULL; END IF;
    ELSE
        IF NEW.confirmed_seconds <> 0 THEN RAISE EXCEPTION '图文进度仅记录完成时间'; END IF;
        IF NEW.completed_at IS NOT NULL THEN NEW.completed_at := NEW.updated_at; END IF;
    END IF;
    IF TG_OP = 'UPDATE' THEN
        IF OLD.completed_at IS NOT NULL THEN NEW.completed_at := OLD.completed_at; END IF;
    END IF;
    RETURN NEW;
END;
$$ LANGUAGE plpgsql;
CREATE TRIGGER guard_progress BEFORE INSERT OR UPDATE OR DELETE ON course_learning.learning_progress
FOR EACH ROW EXECUTE PROCEDURE course_learning.guard_progress();

CREATE FUNCTION course_learning.credit_progress() RETURNS trigger AS $$
BEGIN
    IF NEW.completed_at IS NOT NULL THEN
        INSERT INTO course_learning.resource_award (learner_id, resource_id, source_rev, awarded_at)
        SELECT NEW.learner_id, NEW.resource_id, NEW.resource_rev, NEW.completed_at
         WHERE NOT EXISTS (SELECT 1 FROM course_learning.resource_award
                            WHERE learner_id = NEW.learner_id AND resource_id = NEW.resource_id);
    END IF;
    RETURN NEW;
END;
$$ LANGUAGE plpgsql;
CREATE TRIGGER credit_progress AFTER INSERT OR UPDATE ON course_learning.learning_progress
FOR EACH ROW EXECUTE PROCEDURE course_learning.credit_progress();

CREATE FUNCTION course_learning.report_progress(p_learner bigint, p_resource bigint, p_rev integer,
    p_start integer DEFAULT NULL, p_end integer DEFAULT NULL) RETURNS integer AS $$
DECLARE
    v_old integer;
    v_new integer;
    v_exists boolean;
    v_kind varchar;
    v_completed timestamptz;
BEGIN
    PERFORM course_learning.lock_actor(p_learner, 'learner');
    v_kind := (SELECT kind FROM course_learning.resource WHERE resource_id = p_resource);
    IF v_kind IS NULL THEN RAISE EXCEPTION '资源不存在'; END IF;
    -- 第一次上报还没有进度行，标量子查询在 A 兼容模式下同样返回 NULL。
    v_old := (SELECT confirmed_seconds FROM course_learning.learning_progress
               WHERE learner_id = p_learner AND resource_id = p_resource AND resource_rev = p_rev FOR UPDATE);
    v_exists := v_old IS NOT NULL;
    v_new := coalesce(v_old, 0);
    IF v_kind = 'article' THEN
        IF p_start IS NOT NULL OR p_end IS NOT NULL THEN RAISE EXCEPTION '读完图文时无需传播放区间'; END IF;
        v_completed := clock_timestamp();
    ELSE
        IF p_start IS NULL OR p_end IS NULL OR p_start < 0 OR p_end < p_start THEN RAISE EXCEPTION '请提供有效的播放起点与终点'; END IF;
        IF p_start <= v_new THEN v_new := greatest(v_new, p_end); END IF;
    END IF;
    IF v_exists THEN
        UPDATE course_learning.learning_progress SET confirmed_seconds = v_new, completed_at = coalesce(completed_at, v_completed)
         WHERE learner_id = p_learner AND resource_id = p_resource AND resource_rev = p_rev;
    ELSE
        INSERT INTO course_learning.learning_progress (learner_id, resource_id, resource_rev, confirmed_seconds, completed_at)
        VALUES (p_learner, p_resource, p_rev, v_new, v_completed);
    END IF;
    RETURN v_new;
END;
$$ LANGUAGE plpgsql;

-- 建单一次固定候选版本；草稿只改所选项。提交后的判定和凭证在同一事务写入。
CREATE FUNCTION course_learning.guard_practice() RETURNS trigger AS $$
DECLARE
    v_count integer;
    v_missing text;
BEGIN
    IF TG_OP = 'DELETE' THEN RAISE EXCEPTION '练习单及其历史须保留'; END IF;
    IF TG_OP = 'INSERT' THEN
        PERFORM course_learning.lock_actor(NEW.learner_id, 'learner');
        IF NEW.submitted_at IS NOT NULL THEN RAISE EXCEPTION '新建练习从草稿开始'; END IF;
        NEW.draft_rev := 1;
        RETURN NEW;
    END IF;
    IF OLD.submitted_at IS NOT NULL THEN RAISE EXCEPTION '已交卷的记录已固定'; END IF;
    IF NEW.attempt_id <> OLD.attempt_id OR NEW.learner_id <> OLD.learner_id OR NEW.topic_id <> OLD.topic_id
       OR NEW.create_key <> OLD.create_key OR NEW.mode <> OLD.mode OR NEW.created_at <> OLD.created_at THEN
        RAISE EXCEPTION '练习的学员、专题、方式与建单标识已固定';
    END IF;
    IF NEW.submitted_at IS NULL THEN
        IF NEW.draft_rev <> OLD.draft_rev + 1 THEN RAISE EXCEPTION '每次暂存推进一个修订号'; END IF;
        RETURN NEW;
    END IF;
    PERFORM course_learning.lock_actor(OLD.learner_id, 'learner');
    SELECT count(*), string_agg(CASE WHEN selected_code IS NULL THEN position::text END, ',' ORDER BY position)
      INTO v_count, v_missing FROM course_learning.answer_item WHERE attempt_id = OLD.attempt_id;
    IF v_count < 1 OR v_count > 5 OR (OLD.mode = 'review' AND v_count <> 1) THEN RAISE EXCEPTION '请检查本单题数'; END IF;
    IF v_missing IS NOT NULL THEN RAISE EXCEPTION '请先完成题序 %', v_missing; END IF;
    NEW.draft_rev := OLD.draft_rev;
    NEW.submitted_at := clock_timestamp();
    RETURN NEW;
END;
$$ LANGUAGE plpgsql;
CREATE TRIGGER guard_practice BEFORE INSERT OR UPDATE OR DELETE ON course_learning.practice
FOR EACH ROW EXECUTE PROCEDURE course_learning.guard_practice();

CREATE FUNCTION course_learning.guard_answer() RETURNS trigger AS $$
DECLARE
    v_practice course_learning.practice%ROWTYPE;
    v_correct boolean;
BEGIN
    IF TG_OP = 'DELETE' THEN RAISE EXCEPTION '练习题序已固定'; END IF;
    PERFORM 1 FROM course_learning.practice WHERE attempt_id = NEW.attempt_id FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION '练习单不存在'; END IF;
    SELECT * INTO v_practice FROM course_learning.practice WHERE attempt_id = NEW.attempt_id;
    IF TG_OP = 'INSERT' THEN
        IF v_practice.submitted_at IS NOT NULL OR NEW.is_correct IS NOT NULL OR NEW.selected_code IS NOT NULL THEN
            RAISE EXCEPTION '建单时保存空白的待答题目';
        END IF;
        IF v_practice.mode = 'review' AND NEW.position <> 1 THEN RAISE EXCEPTION '错题复习单只收录一题'; END IF;
        PERFORM 1 FROM course_learning.question_version qv
          JOIN course_learning.resource_version rv ON rv.resource_id = qv.resource_id AND rv.rev = qv.resource_rev
          JOIN course_learning.resource r ON r.resource_id = qv.resource_id
         WHERE qv.question_id = NEW.question_id AND qv.rev = NEW.question_rev AND r.topic_id = v_practice.topic_id
           AND (qv.status = 'published' OR (v_practice.mode = 'review' AND qv.status = 'archived'))
           AND (rv.status = 'published' OR (v_practice.mode = 'review' AND rv.status = 'archived'));
        IF NOT FOUND THEN RAISE EXCEPTION '题目须来自本专题的可用版本'; END IF;
        RETURN NEW;
    END IF;
    IF NEW.attempt_id <> OLD.attempt_id OR NEW.question_id <> OLD.question_id
        OR NEW.question_rev <> OLD.question_rev OR NEW.position <> OLD.position THEN RAISE EXCEPTION '建单时确定的题目、版本与题序已固定'; END IF;
    IF v_practice.submitted_at IS NULL THEN
        IF NEW.is_correct IS NOT NULL THEN RAISE EXCEPTION '交卷时统一判分'; END IF;
        UPDATE course_learning.practice SET draft_rev = draft_rev + 1 WHERE attempt_id = NEW.attempt_id;
    ELSE
        IF OLD.is_correct IS NOT NULL OR NEW.selected_code IS DISTINCT FROM OLD.selected_code THEN
            RAISE EXCEPTION '已交卷的答案和判定已固定';
        END IF;
        v_correct := (SELECT is_correct FROM course_learning.question_option
                       WHERE question_id = NEW.question_id AND question_rev = NEW.question_rev AND code = OLD.selected_code);
        IF v_correct IS NULL OR NEW.is_correct IS DISTINCT FROM v_correct THEN RAISE EXCEPTION '判定应与当时的选项相符'; END IF;
    END IF;
    RETURN NEW;
END;
$$ LANGUAGE plpgsql;
CREATE TRIGGER guard_answer BEFORE INSERT OR UPDATE OR DELETE ON course_learning.answer_item
FOR EACH ROW EXECUTE PROCEDURE course_learning.guard_answer();

CREATE FUNCTION course_learning.grade_practice() RETURNS trigger AS $$
BEGIN
    IF OLD.submitted_at IS NULL AND NEW.submitted_at IS NOT NULL THEN
        UPDATE course_learning.answer_item a SET is_correct = o.is_correct
          FROM course_learning.question_option o
         WHERE a.attempt_id = NEW.attempt_id AND o.question_id = a.question_id
           AND o.question_rev = a.question_rev AND o.code = a.selected_code;
        INSERT INTO course_learning.question_award (learner_id, question_id, source_attempt_id, awarded_at)
        SELECT NEW.learner_id, a.question_id, a.attempt_id, NEW.submitted_at
          FROM course_learning.answer_item a
         WHERE a.attempt_id = NEW.attempt_id AND a.is_correct
           AND NOT EXISTS (SELECT 1 FROM course_learning.question_award w
                            WHERE w.learner_id = NEW.learner_id AND w.question_id = a.question_id);
    END IF;
    RETURN NEW;
END;
$$ LANGUAGE plpgsql;
CREATE TRIGGER grade_practice AFTER UPDATE ON course_learning.practice
FOR EACH ROW EXECUTE PROCEDURE course_learning.grade_practice();

CREATE FUNCTION course_learning.open_practice(p_learner bigint, p_topic bigint, p_key varchar,
    p_review_question bigint DEFAULT NULL) RETURNS bigint AS $$
DECLARE
    v_mode varchar;
    v_existing course_learning.practice%ROWTYPE;
    v_attempt bigint;
    v_question_rev integer;
BEGIN
    PERFORM course_learning.lock_actor(p_learner, 'learner');
    v_mode := CASE WHEN p_review_question IS NULL THEN 'topic' ELSE 'review' END;
    v_attempt := (SELECT attempt_id FROM course_learning.practice WHERE learner_id = p_learner AND create_key = p_key);
    IF v_attempt IS NOT NULL THEN
        SELECT * INTO v_existing FROM course_learning.practice WHERE attempt_id = v_attempt;
        IF v_existing.topic_id IS DISTINCT FROM p_topic OR v_existing.mode <> v_mode THEN
            RAISE EXCEPTION '建单标识已用于其他参数';
        END IF;
        IF v_mode = 'review' THEN
            PERFORM 1 FROM course_learning.answer_item WHERE attempt_id = v_existing.attempt_id AND question_id = p_review_question;
            IF NOT FOUND THEN RAISE EXCEPTION '建单标识已用于另一道复习题'; END IF;
        END IF;
        RETURN v_existing.attempt_id;
    END IF;
    PERFORM 1 FROM course_learning.topic WHERE topic_id = p_topic
       AND (status = 'published' OR v_mode = 'review') FOR SHARE;
    IF NOT FOUND THEN RAISE EXCEPTION '请选择已发布的专题'; END IF;
    INSERT INTO course_learning.practice (learner_id, topic_id, create_key, mode) VALUES (p_learner, p_topic, p_key, v_mode)
        RETURNING attempt_id INTO v_attempt;
    IF v_mode = 'topic' THEN
        INSERT INTO course_learning.answer_item (attempt_id, question_id, question_rev, position)
        SELECT v_attempt, candidates.question_id, candidates.rev,
               row_number() OVER (ORDER BY candidates.submissions, candidates.question_id)::integer
          FROM (SELECT qv.question_id, qv.rev, coalesce(h.submissions, 0) AS submissions
                  FROM course_learning.resource r
                  JOIN course_learning.resource_version rv ON rv.resource_id = r.resource_id AND rv.status = 'published'
                  JOIN course_learning.question_version qv ON qv.resource_id = rv.resource_id AND qv.resource_rev = rv.rev AND qv.status = 'published'
                  LEFT JOIN (SELECT a.question_id, count(*) AS submissions
                               FROM course_learning.practice p JOIN course_learning.answer_item a ON a.attempt_id = p.attempt_id
                              WHERE p.learner_id = p_learner AND p.topic_id = p_topic AND p.mode = 'topic' AND p.submitted_at IS NOT NULL
                              GROUP BY a.question_id) h ON h.question_id = qv.question_id
                 WHERE r.topic_id = p_topic ORDER BY coalesce(h.submissions, 0), qv.question_id LIMIT 5) candidates;
        IF NOT FOUND THEN RAISE EXCEPTION '暂无练习题'; END IF;
    ELSE
        v_question_rev := (SELECT CASE WHEN a.is_correct = false THEN a.question_rev END
                             FROM course_learning.practice p JOIN course_learning.answer_item a ON a.attempt_id = p.attempt_id
                            WHERE p.learner_id = p_learner AND p.topic_id = p_topic AND a.question_id = p_review_question
                              AND p.submitted_at IS NOT NULL
                            ORDER BY p.submitted_at DESC, p.attempt_id DESC LIMIT 1);
        IF v_question_rev IS NULL THEN RAISE EXCEPTION '请刷新错题本，选择仍待复习的题目'; END IF;
        INSERT INTO course_learning.answer_item (attempt_id, question_id, question_rev, position)
        VALUES (v_attempt, p_review_question, v_question_rev, 1);
    END IF;
    RETURN v_attempt;
END;
$$ LANGUAGE plpgsql;

CREATE FUNCTION course_learning.save_answer(p_learner bigint, p_attempt bigint, p_expected integer,
    p_question bigint, p_code varchar) RETURNS integer AS $$
DECLARE
    v_row course_learning.practice%ROWTYPE;
BEGIN
    PERFORM course_learning.lock_actor(p_learner, 'learner');
    PERFORM 1 FROM course_learning.practice WHERE attempt_id = p_attempt AND learner_id = p_learner FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION '请选择本人的练习'; END IF;
    SELECT * INTO v_row FROM course_learning.practice WHERE attempt_id = p_attempt;
    IF v_row.submitted_at IS NOT NULL THEN RAISE EXCEPTION '练习已交卷，请查看历史成绩'; END IF;
    IF v_row.draft_rev IS DISTINCT FROM p_expected THEN RAISE EXCEPTION '草稿已更新，当前修订号 %', v_row.draft_rev; END IF;
    IF p_code IS NOT NULL AND p_code NOT IN ('A','B','C','D') THEN RAISE EXCEPTION '请选择 A 至 D 或清除选择'; END IF;
    UPDATE course_learning.answer_item SET selected_code = p_code WHERE attempt_id = p_attempt AND question_id = p_question;
    IF NOT FOUND THEN RAISE EXCEPTION '请选择本单中的题目'; END IF;
    RETURN v_row.draft_rev + 1;
END;
$$ LANGUAGE plpgsql;

CREATE FUNCTION course_learning.submit_practice(p_learner bigint, p_attempt bigint, p_expected integer)
RETURNS bigint AS $$
DECLARE
    v_row course_learning.practice%ROWTYPE;
BEGIN
    PERFORM course_learning.lock_actor(p_learner, 'learner');
    PERFORM 1 FROM course_learning.practice WHERE attempt_id = p_attempt AND learner_id = p_learner FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION '请选择本人的练习'; END IF;
    SELECT * INTO v_row FROM course_learning.practice WHERE attempt_id = p_attempt;
    IF v_row.submitted_at IS NOT NULL THEN RETURN p_attempt; END IF;
    IF v_row.draft_rev IS DISTINCT FROM p_expected THEN RAISE EXCEPTION '草稿已更新，当前修订号 %', v_row.draft_rev; END IF;
    UPDATE course_learning.practice SET submitted_at = clock_timestamp() WHERE attempt_id = p_attempt;
    RETURN p_attempt;
END;
$$ LANGUAGE plpgsql;

-- 发分凭证在首次完成或首次判对时入账，后续只读。外键另核对学员、稳定对象和来源版本。
CREATE FUNCTION course_learning.guard_award() RETURNS trigger AS $$
DECLARE
    v_time timestamptz;
BEGIN
    IF TG_OP <> 'INSERT' THEN RAISE EXCEPTION '已入账的积分凭证须原样保留'; END IF;
    IF TG_TABLE_NAME = 'resource_award' THEN
        SELECT max(completed_at) INTO v_time FROM course_learning.learning_progress
         WHERE learner_id = NEW.learner_id AND resource_id = NEW.resource_id AND resource_rev = NEW.source_rev;
    ELSE
        SELECT max(p.submitted_at) INTO v_time FROM course_learning.answer_item a
          JOIN course_learning.practice p ON p.attempt_id = a.attempt_id
         WHERE a.attempt_id = NEW.source_attempt_id AND a.question_id = NEW.question_id AND a.is_correct
           AND p.learner_id = NEW.learner_id;
    END IF;
    IF v_time IS NULL THEN RAISE EXCEPTION '积分凭证须引用已完成的进度或已提交的正确作答'; END IF;
    NEW.awarded_at := v_time;
    RETURN NEW;
END;
$$ LANGUAGE plpgsql;
CREATE TRIGGER guard_resource_award BEFORE INSERT OR UPDATE OR DELETE ON course_learning.resource_award
FOR EACH ROW EXECUTE PROCEDURE course_learning.guard_award();
CREATE TRIGGER guard_question_award BEFORE INSERT OR UPDATE OR DELETE ON course_learning.question_award
FOR EACH ROW EXECUTE PROCEDURE course_learning.guard_award();
