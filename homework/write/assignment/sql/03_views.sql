-- 步骤 3。个人页面查询使用已认证学员的 learner_id，编辑报表传入会话中的编辑编号。
SET search_path TO course_learning;

-- 目录只展示已发布专题中的当前资源版本。个人目录把首次访问的续播秒数补为 0。
CREATE VIEW v_resource_catalog AS
SELECT t.topic_id, t.title AS topic_title, r.resource_id, r.kind,
       rv.rev AS resource_rev, rv.title AS resource_title,
       rv.body, rv.media_url, rv.duration_seconds, rv.published_at
FROM topic t
JOIN resource r ON r.topic_id = t.topic_id
JOIN resource_version rv ON rv.resource_id = r.resource_id
WHERE t.status = 'published' AND rv.status = 'published';

CREATE VIEW v_learning_progress AS
SELECT a.account_id AS learner_id, c.topic_id, c.topic_title, c.resource_id,
       c.resource_rev, c.resource_title, c.kind, c.duration_seconds,
       COALESCE(lp.confirmed_seconds, 0) AS confirmed_seconds,
       lp.updated_at, lp.completed_at
FROM account a
CROSS JOIN v_resource_catalog c
LEFT JOIN learning_progress lp
  ON lp.learner_id = a.account_id AND lp.resource_id = c.resource_id
 AND lp.resource_rev = c.resource_rev
WHERE a.role_code = 'learner' AND a.is_active;

-- 作答页面逐题显示题面、四个选项与暂存选择。解析、正确项在交卷后进入历史视图。
CREATE VIEW v_draft_options AS
SELECT p.learner_id, p.topic_id, p.attempt_id, p.draft_rev, i.position,
       i.question_id, i.question_rev, v.stem, o.code, o.option_text, i.selected_code
FROM practice p
JOIN answer_item i ON i.attempt_id = p.attempt_id
JOIN question_version v ON v.question_id = i.question_id AND v.rev = i.question_rev
JOIN question_option o ON o.question_id = v.question_id AND o.question_rev = v.rev
WHERE p.submitted_at IS NULL;

-- 一行对应一次已交卷作答。题面、正确项、解析和原材料都按建单时固定的版本读取。
CREATE VIEW v_answer_history AS
SELECT p.learner_id, p.topic_id, p.attempt_id, p.mode, p.submitted_at,
       i.position, i.question_id, i.question_rev, qv.stem, i.selected_code,
       chosen.option_text AS selected_text, i.is_correct,
       correct_opt.code AS correct_code, correct_opt.option_text AS correct_text,
       qv.explanation, qv.resource_id, qv.resource_rev, rv.title AS resource_title,
       rv.body, rv.media_url, rv.duration_seconds
FROM practice p
JOIN answer_item i ON i.attempt_id = p.attempt_id
JOIN question_version qv ON qv.question_id = i.question_id AND qv.rev = i.question_rev
JOIN question_option chosen ON chosen.question_id = i.question_id
 AND chosen.question_rev = i.question_rev AND chosen.code = i.selected_code
JOIN question_option correct_opt ON correct_opt.question_id = i.question_id
 AND correct_opt.question_rev = i.question_rev AND correct_opt.is_correct
JOIN resource_version rv ON rv.resource_id = qv.resource_id AND rv.rev = qv.resource_rev
WHERE p.submitted_at IS NOT NULL;

CREATE VIEW v_answer_options AS
SELECT p.learner_id, p.attempt_id, i.position, i.question_id, i.question_rev,
       o.code, o.option_text, o.is_correct, (o.code = i.selected_code) AS is_selected
FROM practice p
JOIN answer_item i ON i.attempt_id = p.attempt_id
JOIN question_option o ON o.question_id = i.question_id AND o.question_rev = i.question_rev
WHERE p.submitted_at IS NOT NULL;

-- 本单得分按正确题数计。本单新得积分只数来源为本单的凭证。
CREATE VIEW v_attempt_result AS
SELECT p.learner_id, p.topic_id, p.attempt_id, p.mode, p.submitted_at,
       COUNT(*) AS question_count,
       COUNT(CASE WHEN i.is_correct THEN 1 END) AS correct_count,
       COUNT(qa.question_id) AS new_points
FROM practice p
JOIN answer_item i ON i.attempt_id = p.attempt_id
LEFT JOIN question_award qa
  ON qa.source_attempt_id = i.attempt_id AND qa.question_id = i.question_id
 AND qa.learner_id = p.learner_id
WHERE p.submitted_at IS NOT NULL
GROUP BY p.learner_id, p.topic_id, p.attempt_id, p.mode, p.submitted_at;

-- 专题练习和错题复习共用一条时间线。先选出最近作答，再判断它是否答错。
CREATE VIEW v_wrong_questions AS
WITH ranked AS (
    SELECT p.learner_id, p.attempt_id, i.question_id, i.is_correct,
           ROW_NUMBER() OVER (
               PARTITION BY p.learner_id, i.question_id
               ORDER BY p.submitted_at DESC, p.attempt_id DESC
           ) AS answer_rank
    FROM practice p
    JOIN answer_item i ON i.attempt_id = p.attempt_id
    WHERE p.submitted_at IS NOT NULL
)
SELECT h.*
FROM ranked x
JOIN v_answer_history h ON h.attempt_id = x.attempt_id AND h.question_id = x.question_id
WHERE x.answer_rank = 1 AND x.is_correct = FALSE;

-- 积分账本保留两个来源。答题凭证还可沿题版回看相应的学习材料。
CREATE VIEW v_point_ledger AS
SELECT ra.learner_id, CAST('resource' AS varchar(12)) AS award_type,
       2 AS points, ra.awarded_at, r.topic_id, ra.resource_id,
       ra.source_rev AS resource_rev, CAST(NULL AS bigint) AS question_id,
       CAST(NULL AS integer) AS question_rev, CAST(NULL AS bigint) AS source_attempt_id
FROM resource_award ra
JOIN resource r ON r.resource_id = ra.resource_id
UNION ALL
SELECT qa.learner_id, CAST('question' AS varchar(12)) AS award_type,
       1 AS points, qa.awarded_at, p.topic_id, qv.resource_id, qv.resource_rev,
       qa.question_id, i.question_rev, qa.source_attempt_id
FROM question_award qa
JOIN practice p ON p.attempt_id = qa.source_attempt_id
JOIN answer_item i ON i.attempt_id = qa.source_attempt_id AND i.question_id = qa.question_id
JOIN question_version qv ON qv.question_id = i.question_id AND qv.rev = i.question_rev;

CREATE VIEW v_learner_points AS
SELECT a.account_id AS learner_id, COALESCE(SUM(l.points), 0) AS total_points
FROM account a
LEFT JOIN v_point_ledger l ON l.learner_id = a.account_id
WHERE a.role_code = 'learner'
GROUP BY a.account_id;

-- 两张编辑报表均按专题归属取数，区间为 [p_from, p_to)。全期报表可传入
-- '-infinity'、'infinity'。先确定专题下的全部资源或题目，零样本也占一行。
CREATE FUNCTION resource_stats(
    p_editor_id bigint, p_topic_id bigint, p_from timestamptz, p_to timestamptz
) RETURNS TABLE (resource_id bigint, learner_count bigint)
LANGUAGE SQL STABLE SECURITY INVOKER
AS $$
    SELECT r.resource_id, COUNT(ra.learner_id)
    FROM course_learning.topic t
    JOIN course_learning.resource r ON r.topic_id = t.topic_id
    LEFT JOIN course_learning.resource_award ra ON ra.resource_id = r.resource_id
         AND ra.awarded_at >= $3 AND ra.awarded_at < $4
    WHERE t.editor_id = $1 AND t.topic_id = $2 AND $3 < $4
    GROUP BY r.resource_id
$$;

-- 错误率以 0 至 1 的小数返回。answer_count = 0 时 error_rate 为 NULL，
-- 页面显示“暂无作答”。跨期汇总先加作答数和答错数，再算错误率。
CREATE FUNCTION question_stats(
    p_editor_id bigint, p_topic_id bigint, p_from timestamptz, p_to timestamptz
) RETURNS TABLE (question_id bigint, answer_count bigint, wrong_count bigint, error_rate numeric)
LANGUAGE SQL STABLE SECURITY INVOKER
AS $$
    WITH submitted AS (
        SELECT i.question_id, COUNT(*) AS answers,
               COUNT(CASE WHEN i.is_correct = FALSE THEN 1 END) AS wrong
        FROM course_learning.practice p
        JOIN course_learning.answer_item i ON i.attempt_id = p.attempt_id
        WHERE p.topic_id = $2 AND p.mode = 'topic'
          AND p.submitted_at >= $3 AND p.submitted_at < $4
        GROUP BY i.question_id
    )
    SELECT q.question_id, COALESCE(s.answers, 0::bigint),
           COALESCE(s.wrong, 0::bigint), s.wrong::numeric / NULLIF(s.answers, 0)
    FROM course_learning.topic t
    JOIN course_learning.resource r ON r.topic_id = t.topic_id
    JOIN course_learning.question q ON q.resource_id = r.resource_id
    LEFT JOIN submitted s ON s.question_id = q.question_id
    WHERE t.editor_id = $1 AND t.topic_id = $2 AND $3 < $4
$$;

-- 查询示例。应用从登录会话取得账号编号，以下 11、21、31、101 为演示值。
-- SELECT * FROM v_learning_progress WHERE learner_id = 11 AND topic_id = 31 ORDER BY resource_id;
-- SELECT * FROM v_draft_options WHERE learner_id = 11 AND attempt_id = 101 ORDER BY position, code;
-- SELECT * FROM v_answer_history WHERE learner_id = 11 AND attempt_id = 101 ORDER BY position;
-- SELECT * FROM v_answer_options WHERE learner_id = 11 AND attempt_id = 101 ORDER BY position, code;
-- SELECT * FROM v_attempt_result WHERE learner_id = 11 AND attempt_id = 101;
-- SELECT * FROM v_wrong_questions WHERE learner_id = 11 ORDER BY submitted_at DESC, attempt_id DESC, position LIMIT 20;
-- SELECT * FROM v_point_ledger WHERE learner_id = 11 ORDER BY awarded_at, award_type, resource_id, question_id;
-- SELECT * FROM v_learner_points WHERE learner_id = 11;
-- SELECT * FROM resource_stats(21, 31, '2026-11-01 00:00+08', '2026-12-01 00:00+08') ORDER BY resource_id;
-- SELECT * FROM question_stats(21, 31, '2026-11-01 00:00+08', '2026-12-01 00:00+08') ORDER BY question_id;
