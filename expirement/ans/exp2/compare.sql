\pset tuples_only on
\pset format unaligned
SELECT 'equipment_kind';
SELECT * FROM public.equipment_kind ORDER BY kind_id;
SELECT 'borrower';
SELECT * FROM public.borrower ORDER BY borrower_id;
SELECT 'equipment';
SELECT * FROM public.equipment ORDER BY equipment_id;
SELECT 'loan';
SELECT * FROM public.loan ORDER BY loan_id;
SELECT 'loan_return_log';
SELECT * FROM public.loan_return_log ORDER BY loan_id;
SELECT 'v_open_loans';
SELECT * FROM public.v_open_loans ORDER BY loan_id;
SELECT 'routines';
-- gs_dump/gs_restore 会规范化过程体边缘空白；仅修剪首尾空白进行定义比较。
SELECT proname, btrim(prosrc) FROM pg_proc
WHERE pronamespace = (SELECT oid FROM pg_namespace WHERE nspname = 'public')
  AND proname IN ('fn_log_return', 'return_equipment') ORDER BY proname;
SELECT 'triggers';
SELECT tgname, pg_get_triggerdef(oid) FROM pg_trigger
WHERE tgname = 'trg_loan_return';
