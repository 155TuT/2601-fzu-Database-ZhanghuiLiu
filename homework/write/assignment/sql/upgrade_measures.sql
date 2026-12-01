\set ON_ERROR_STOP on
-- 在已有第 3 项对象的数据库中执行一次。已有业务表、版本号和积分凭证继续沿用。
-- 当前目录为 sql；以课程数据库的迁移管理员执行。
BEGIN;
\i 05_access.sql
\i 06_editor.sql
\i 07_indexes.sql
COMMIT;
