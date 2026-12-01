\set ON_ERROR_STOP on
-- 在 sql 目录中执行 gsql -X -d postgres -p 26000 -f install.sql。
-- 安装作为单个事务提交；同名 schema 已存在时保留原有对象。
BEGIN;
\i 01_schema.sql
\i 02_triggers.sql
\i 03_views.sql
\i 05_access.sql
\i 06_editor.sql
\i 07_indexes.sql
COMMIT;
