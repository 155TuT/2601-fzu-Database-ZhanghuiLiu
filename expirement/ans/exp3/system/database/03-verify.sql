-- Run after 01-schema.sql and 02-seed.sql in dessert_inventory_lab3.
-- All queries are read-only. Shipment, receipt and stock facts use separate
-- aggregation levels so split deliveries cannot multiply the shipped quantity.
SET search_path TO dessert;
SELECT current_database() AS db, version() AS engine;
SELECT count(*) AS business_tables FROM information_schema.tables
WHERE table_schema='dessert' AND table_type='BASE TABLE';

SELECT s.lot_no, sl.shipped_quantity AS shipped, sl.shortage_quantity AS short,
       sum(rl.delivered_quantity) AS delivered, sum(rl.accepted_quantity) AS accepted,
       sum(rl.rejected_quantity) AS rejected
FROM source_lot s JOIN shipment_line sl ON sl.source_lot_id=s.id
JOIN receipt_line rl ON rl.shipment_line_id=sl.id JOIN receipt r ON r.id=rl.receipt_id
WHERE s.lot_no='STRAW-01' AND r.status='POSTED'
GROUP BY s.lot_no,sl.id,sl.shipped_quantity,sl.shortage_quantity;

SELECT i.batch_code, i.quantity_on_hand, c.movement_total, c.difference
FROM inventory i JOIN balance_check c ON c.id=i.id
WHERE i.lot_no='STRAW-01' ORDER BY i.batch_code;

SELECT d.type, SUM(l.quantity) AS quantity_g
FROM stock_document d JOIN stock_document_line l ON l.document_id=d.id
JOIN inventory i ON i.id=l.batch_id
WHERE d.status='POSTED' AND i.lot_no='STRAW-01' GROUP BY d.type ORDER BY d.type;

SELECT p.production_no,i.lot_no,i.batch_code,l.quantity AS used_g,r.receipt_no
FROM production_run p JOIN stock_document d ON d.production_run_id=p.id
JOIN stock_document_line l ON l.document_id=d.id JOIN inventory i ON i.id=l.batch_id
JOIN receipt r ON r.id=i.receipt_id
WHERE p.production_no='CAKE-01' AND d.type='ISSUE' AND d.status='POSTED'
ORDER BY i.batch_code;
SELECT count(*) AS inconsistent_batches FROM balance_check WHERE difference<>0;
