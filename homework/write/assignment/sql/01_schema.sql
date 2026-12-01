-- 在新 schema 中安装。若同名 schema 已存在，主入口会回滚本次安装。
CREATE SCHEMA course_learning;
SET search_path TO course_learning;

-- 账号负责专题或参与学习。业务外键保留账号停用前的记录。
CREATE TABLE account (
    account_id    BIGSERIAL PRIMARY KEY,
    login_name    VARCHAR(100) NOT NULL UNIQUE,
    display_name  VARCHAR(120) NOT NULL,
    password_hash TEXT NOT NULL,
    role_code     VARCHAR(10) NOT NULL CHECK (role_code IN ('learner', 'editor')),
    is_active     BOOLEAN NOT NULL DEFAULT TRUE,
    CHECK (COALESCE(length(trim(login_name)), 0) > 0),
    CHECK (COALESCE(length(trim(display_name)), 0) > 0),
    CHECK (COALESCE(length(trim(password_hash)), 0) > 0)
);

CREATE TABLE topic (
    topic_id   BIGSERIAL PRIMARY KEY,
    editor_id  BIGINT NOT NULL REFERENCES account (account_id),
    title      TEXT,
    summary    TEXT,
    status     VARCHAR(12) NOT NULL DEFAULT 'draft'
               CHECK (status IN ('draft', 'published', 'archived')),
    draft_rev  INTEGER NOT NULL DEFAULT 1 CHECK (draft_rev > 0),
    CHECK (status = 'draft' OR COALESCE(length(trim(title)), 0) > 0)
);

-- 稳定编号用于汇总；正文、时长、题面与答案均随版本保存。
CREATE TABLE resource (
    resource_id BIGSERIAL PRIMARY KEY,
    topic_id    BIGINT NOT NULL REFERENCES topic (topic_id),
    kind        VARCHAR(10) NOT NULL CHECK (kind IN ('article', 'video')),
    created_at  TIMESTAMP WITH TIME ZONE NOT NULL DEFAULT clock_timestamp()
);

CREATE TABLE resource_version (
    resource_id      BIGINT NOT NULL REFERENCES resource (resource_id),
    rev              INTEGER NOT NULL CHECK (rev > 0),
    title            TEXT,
    body             TEXT,
    media_url        TEXT,
    duration_seconds INTEGER CHECK (duration_seconds > 0),
    status           VARCHAR(12) NOT NULL DEFAULT 'draft'
                     CHECK (status IN ('draft', 'published', 'archived')),
    draft_rev        INTEGER NOT NULL DEFAULT 1 CHECK (draft_rev > 0),
    published_at     TIMESTAMP WITH TIME ZONE,
    PRIMARY KEY (resource_id, rev),
    CHECK ((status = 'draft') = (published_at IS NULL)),
    CHECK (status = 'draft' OR COALESCE(length(trim(title)), 0) > 0)
);

CREATE UNIQUE INDEX uq_resource_current ON resource_version (resource_id)
    WHERE status = 'published';

CREATE TABLE question (
    question_id BIGSERIAL PRIMARY KEY,
    resource_id BIGINT NOT NULL REFERENCES resource (resource_id),
    UNIQUE (question_id, resource_id)
);

CREATE TABLE question_version (
    question_id  BIGINT NOT NULL,
    rev          INTEGER NOT NULL CHECK (rev > 0),
    resource_id  BIGINT NOT NULL,
    resource_rev INTEGER NOT NULL,
    stem         TEXT,
    explanation  TEXT,
    status       VARCHAR(12) NOT NULL DEFAULT 'draft'
                 CHECK (status IN ('draft', 'published', 'archived')),
    draft_rev    INTEGER NOT NULL DEFAULT 1 CHECK (draft_rev > 0),
    published_at TIMESTAMP WITH TIME ZONE,
    PRIMARY KEY (question_id, rev),
    FOREIGN KEY (question_id, resource_id) REFERENCES question (question_id, resource_id),
    FOREIGN KEY (resource_id, resource_rev) REFERENCES resource_version (resource_id, rev),
    CHECK ((status = 'draft') = (published_at IS NULL)),
    CHECK (status = 'draft' OR (COALESCE(length(trim(stem)), 0) > 0
                            AND COALESCE(length(trim(explanation)), 0) > 0))
);

CREATE UNIQUE INDEX uq_question_current ON question_version (question_id)
    WHERE status = 'published';

CREATE TABLE question_option (
    question_id  BIGINT NOT NULL,
    question_rev INTEGER NOT NULL,
    code         VARCHAR(1) NOT NULL CHECK (code IN ('A', 'B', 'C', 'D')),
    option_text  TEXT NOT NULL CHECK (COALESCE(length(trim(option_text)), 0) > 0),
    is_correct   BOOLEAN NOT NULL DEFAULT FALSE,
    PRIMARY KEY (question_id, question_rev, code),
    FOREIGN KEY (question_id, question_rev) REFERENCES question_version (question_id, rev)
);

-- 进度以资源版本为单位，学习积分以稳定资源为单位。
CREATE TABLE learning_progress (
    learner_id        BIGINT NOT NULL REFERENCES account (account_id),
    resource_id       BIGINT NOT NULL,
    resource_rev      INTEGER NOT NULL,
    confirmed_seconds INTEGER NOT NULL DEFAULT 0 CHECK (confirmed_seconds >= 0),
    updated_at        TIMESTAMP WITH TIME ZONE NOT NULL DEFAULT clock_timestamp(),
    completed_at      TIMESTAMP WITH TIME ZONE,
    PRIMARY KEY (learner_id, resource_id, resource_rev),
    FOREIGN KEY (resource_id, resource_rev) REFERENCES resource_version (resource_id, rev),
    CHECK (completed_at IS NULL OR completed_at <= updated_at)
);

CREATE TABLE practice (
    attempt_id   BIGSERIAL PRIMARY KEY,
    learner_id   BIGINT NOT NULL REFERENCES account (account_id),
    topic_id     BIGINT NOT NULL REFERENCES topic (topic_id),
    create_key   VARCHAR(128) NOT NULL CHECK (COALESCE(length(trim(create_key)), 0) > 0),
    mode         VARCHAR(10) NOT NULL CHECK (mode IN ('topic', 'review')),
    created_at   TIMESTAMP WITH TIME ZONE NOT NULL DEFAULT clock_timestamp(),
    draft_rev    INTEGER NOT NULL DEFAULT 1 CHECK (draft_rev > 0),
    submitted_at TIMESTAMP WITH TIME ZONE,
    UNIQUE (learner_id, create_key),
    UNIQUE (attempt_id, learner_id),
    CHECK (submitted_at IS NULL OR submitted_at >= created_at)
);

CREATE TABLE answer_item (
    attempt_id    BIGINT NOT NULL REFERENCES practice (attempt_id),
    question_id   BIGINT NOT NULL,
    question_rev  INTEGER NOT NULL,
    position      INTEGER NOT NULL CHECK (position BETWEEN 1 AND 5),
    selected_code VARCHAR(1),
    is_correct    BOOLEAN,
    PRIMARY KEY (attempt_id, question_id),
    UNIQUE (attempt_id, position),
    FOREIGN KEY (question_id, question_rev) REFERENCES question_version (question_id, rev),
    FOREIGN KEY (question_id, question_rev, selected_code)
        REFERENCES question_option (question_id, question_rev, code),
    CHECK (is_correct IS NULL OR selected_code IS NOT NULL)
);

CREATE TABLE resource_award (
    learner_id  BIGINT NOT NULL,
    resource_id BIGINT NOT NULL,
    source_rev  INTEGER NOT NULL,
    awarded_at  TIMESTAMP WITH TIME ZONE NOT NULL DEFAULT clock_timestamp(),
    PRIMARY KEY (learner_id, resource_id),
    FOREIGN KEY (learner_id, resource_id, source_rev)
        REFERENCES learning_progress (learner_id, resource_id, resource_rev)
);

CREATE TABLE question_award (
    learner_id        BIGINT NOT NULL,
    question_id       BIGINT NOT NULL,
    source_attempt_id BIGINT NOT NULL,
    awarded_at        TIMESTAMP WITH TIME ZONE NOT NULL DEFAULT clock_timestamp(),
    PRIMARY KEY (learner_id, question_id),
    FOREIGN KEY (source_attempt_id, question_id) REFERENCES answer_item (attempt_id, question_id),
    FOREIGN KEY (source_attempt_id, learner_id) REFERENCES practice (attempt_id, learner_id)
);

-- 三条索引分别服务于个人历史、按题查作答和分时段专题报表。
CREATE INDEX ix_practice_history ON practice (learner_id, submitted_at DESC, attempt_id DESC)
    WHERE submitted_at IS NOT NULL;
CREATE INDEX ix_answer_by_question ON answer_item (question_id, attempt_id);
CREATE INDEX ix_practice_report ON practice (topic_id, mode, submitted_at)
    WHERE submitted_at IS NOT NULL;
