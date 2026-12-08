-- After workflow_acceptance.py, use the QA-xxxxxxxx tag printed by that run.
-- gsql -X -v ON_ERROR_STOP=1 -v qa_tag=QA-xxxxxxxx -d <test_db> -f tests/business-day-boundary.sql
-- Only the two receipt fixtures created by that run change. Keep dates aligned
-- with their generated inbound documents and stock movements.
BEGIN;
SET LOCAL search_path TO dessert;
SET LOCAL TIME ZONE 'Asia/Shanghai';
CREATE TEMP TABLE boundary_fixture AS
SELECT r.id,r.receipt_no,
 CASE WHEN r.receipt_no=:'qa_tag'||'-A' THEN CURRENT_DATE-INTERVAL '1 minute'
 ELSE CAST(CURRENT_DATE AS TIMESTAMP) END AS posted_at
FROM receipt r JOIN shipment sh ON sh.id=r.shipment_id
WHERE sh.shipment_no=:'qa_tag'||'-2' AND r.receipt_no IN (:'qa_tag'||'-A',:'qa_tag'||'-B')
 AND r.status='POSTED' AND :'qa_tag' ~ '^QA-[0-9a-f]{8}$';
-- Require both test records before changing a row.
SELECT 1/(CASE WHEN COUNT(*)=2 THEN 1 ELSE 0 END) AS fixture_ready FROM boundary_fixture;
UPDATE receipt r SET posted_at=f.posted_at FROM boundary_fixture f WHERE r.id=f.id;
UPDATE stock_document d SET posted_at=f.posted_at FROM boundary_fixture f WHERE d.receipt_id=f.id AND d.type='RECEIVE';
UPDATE stock_movement m SET occurred_at=f.posted_at FROM stock_document_line l
 JOIN stock_document d ON d.id=l.document_id JOIN boundary_fixture f ON f.id=d.receipt_id WHERE m.line_id=l.id;
SELECT receipt_no,posted_at FROM boundary_fixture ORDER BY receipt_no;
COMMIT;

