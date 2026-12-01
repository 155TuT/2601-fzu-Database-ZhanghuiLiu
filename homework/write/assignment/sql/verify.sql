\set ON_ERROR_STOP on
-- 在 sql 目录中，以课程迁移管理员在已安装或已升级的数据库内执行。
-- 三个验收脚本各自创建样本、核对结果并回滚。
\i 04_verify.sql
\i verify_integrity.sql
\i verify_access.sql
