-- Read-only cross-check after workflow_acceptance.py, concurrent_posting.py and full_flow.py.
-- Pass their printed tags via gsql -v qa_tag=QA-... -v race_tag=RACE-... -v flow_tag=FLOW-...
SET search_path TO dessert;
SELECT current_database() AS verification_db, version() AS engine;

-- A12: concurrent confirmation must have one batch, one inbound document and one movement.
SELECT r.receipt_no,COUNT(DISTINCT b.id) AS batches,COUNT(DISTINCT d.id) AS inbound_docs,COUNT(m.id) AS movements
FROM receipt r JOIN receipt_line rl ON rl.receipt_id=r.id JOIN ingredient_batch b ON b.receipt_line_id=rl.id
JOIN stock_document d ON d.receipt_id=r.id JOIN stock_document_line l ON l.document_id=d.id
JOIN stock_movement m ON m.line_id=l.id WHERE r.receipt_no=:'race_tag'||'-A' GROUP BY r.receipt_no;

-- A13: the two receipts compete for the same remaining shipped quantity.
SELECT r.receipt_no,r.status,l.delivered_quantity,b.quantity_on_hand FROM receipt r
JOIN receipt_line l ON l.receipt_id=r.id LEFT JOIN ingredient_batch b ON b.receipt_line_id=l.id
WHERE r.receipt_no IN (:'race_tag'||'-B',:'race_tag'||'-C') ORDER BY r.receipt_no;
SELECT sh.shipment_no,sh.status,sl.shortage_quantity,r.receipt_no AS cancelled_receipt,
       e.detail AS reason,e.actor_name_snapshot AS cancelled_by,e.responsible_name_snapshot AS responsible
FROM shipment sh JOIN shipment_line sl ON sl.shipment_id=sh.id
JOIN receipt r ON r.shipment_id=sh.id AND r.status='CANCELLED'
JOIN trace_event e ON e.receipt_id=r.id AND e.event_type='验收撤销'
WHERE sh.shipment_no=:'race_tag'||'-SHIP2';

-- A18, A19, A20, A30: failed drafts have no movement; each posted line has one signed movement.
SELECT d.document_no,d.status,COUNT(m.id) AS movements,COALESCE(SUM(m.quantity_delta),0) AS delta
FROM stock_document d JOIN stock_document_line l ON l.document_id=d.id LEFT JOIN stock_movement m ON m.line_id=l.id
WHERE d.document_no IN (:'qa_tag'||'-差额',:'race_tag'||'-I1',:'race_tag'||'-I2',:'race_tag'||'-REP',:'race_tag'||'-LAST')
GROUP BY d.document_no,d.status ORDER BY d.document_no;
SELECT p.production_no,p.status,p.output_quantity FROM production_run p WHERE p.production_no IN (:'race_tag'||'-R1',:'race_tag'||'-R2') ORDER BY p.production_no;
SELECT b.batch_code,b.quantity_on_hand,b.movement_total,b.difference FROM balance_check b
WHERE b.batch_code IN (:'flow_tag'||'-A',:'flow_tag'||'-B',:'race_tag'||'-A') ORDER BY b.batch_code;

-- A28: include every batch present in the independently mutated test database.
SELECT count(*) AS all_batches,SUM(CASE WHEN difference<>0 THEN 1 ELSE 0 END) AS inconsistent_batches FROM balance_check;
