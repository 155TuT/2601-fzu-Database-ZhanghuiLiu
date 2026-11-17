\set ON_ERROR_STOP on
\pset pager off
-- 在 campus_equipment_lab2 中按顺序执行；先运行 backup_restore.sh 中的准备步骤。

-- [02] 创建实验账户并检查初始权限
CREATE USER exp2_reader NOLOGIN PASSWORD DISABLE;
SELECT rolname, rolcanlogin, rolsuper FROM pg_roles
WHERE rolname = 'exp2_reader';
SELECT has_table_privilege('exp2_reader', 'public.loan', 'SELECT') AS can_select;

-- [03] 授予权限并检查生效情况
GRANT USAGE ON SCHEMA public TO exp2_reader;
GRANT SELECT ON public.loan TO exp2_reader;
SELECT has_schema_privilege('exp2_reader', 'public', 'USAGE') AS can_use,
       has_table_privilege('exp2_reader', 'public.loan', 'SELECT') AS can_select,
       has_table_privilege('exp2_reader', 'public.loan', 'UPDATE') AS can_update;

-- [04] 收回权限并删除实验账户
REVOKE SELECT ON public.loan FROM exp2_reader;
SELECT has_table_privilege('exp2_reader', 'public.loan', 'SELECT') AS can_select;
REVOKE USAGE ON SCHEMA public FROM exp2_reader;
DROP SCHEMA exp2_reader;
DROP USER exp2_reader;
SELECT rolname FROM pg_roles WHERE rolname = 'exp2_reader';

-- [05] 创建归还日志表
CREATE TABLE public.loan_return_log (
    loan_id INTEGER PRIMARY KEY REFERENCES public.loan(loan_id),
    returned_on DATE NOT NULL,
    operator_name VARCHAR(64) NOT NULL DEFAULT CURRENT_USER,
    recorded_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP
);

-- [06] 创建归还日志触发函数
CREATE FUNCTION public.fn_log_return() RETURNS TRIGGER AS $$
BEGIN
    IF OLD.returned_on IS NOT NULL
       AND NEW.returned_on IS DISTINCT FROM OLD.returned_on THEN
        RAISE EXCEPTION 'returned loan cannot be changed';
    END IF;
    IF OLD.returned_on IS NULL AND NEW.returned_on IS NOT NULL THEN
        INSERT INTO public.loan_return_log (loan_id, returned_on)
        VALUES (NEW.loan_id, NEW.returned_on);
    END IF;
    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

-- [07] 创建行级触发器
CREATE TRIGGER trg_loan_return
AFTER UPDATE ON public.loan
FOR EACH ROW EXECUTE PROCEDURE public.fn_log_return();
SELECT tgname, tgenabled FROM pg_trigger
WHERE tgname = 'trg_loan_return';

-- [08] 创建归还存储过程
CREATE PROCEDURE public.return_equipment(IN p_loan_id INTEGER, IN p_day DATE)
AS
BEGIN
    IF p_day IS NULL THEN
        RAISE EXCEPTION 'return date is required';
    END IF;
    UPDATE public.loan SET returned_on = p_day
    WHERE loan_id = p_loan_id AND returned_on IS NULL;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'loan missing or already returned';
    END IF;
END;
/

-- [09] 执行存储过程并验证触发结果
SELECT loan_id, returned_on FROM public.loan WHERE loan_id = 1003;
CALL public.return_equipment(1003, DATE '2026-11-17');
SELECT loan_id, returned_on FROM public.loan WHERE loan_id = 1003;
SELECT loan_id, returned_on, operator_name FROM public.loan_return_log;
SELECT loan_id FROM public.v_open_loans ORDER BY loan_id;

-- [10] 验证触发器拒绝篡改已归还记录
\set ON_ERROR_STOP off
UPDATE public.loan SET returned_on = NULL WHERE loan_id = 1003;
\set ON_ERROR_STOP on
SELECT loan_id, returned_on FROM public.loan WHERE loan_id = 1003;
SELECT COUNT(*) AS log_count FROM public.loan_return_log;

-- [11] 验证存储过程拒绝重复归还
\set ON_ERROR_STOP off
CALL public.return_equipment(1003, DATE '2026-11-18');
\set ON_ERROR_STOP on
SELECT COUNT(*) AS log_count FROM public.loan_return_log;

-- [15] 恢复后功能验证 仅在 campus_equipment_lab2_restore 中执行
\connect campus_equipment_lab2_restore
BEGIN;
CALL public.return_equipment(1004, DATE '2026-11-17');
SELECT loan_id, returned_on FROM public.loan WHERE loan_id = 1004;
SELECT loan_id, returned_on FROM public.loan_return_log ORDER BY loan_id;
ROLLBACK;
SELECT loan_id, returned_on FROM public.loan WHERE loan_id = 1004;
SELECT COUNT(*) AS log_count FROM public.loan_return_log;
