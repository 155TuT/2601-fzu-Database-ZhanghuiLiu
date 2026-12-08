-- Execute in a new, UTF-8 dessert_inventory_lab3 database.
BEGIN;
CREATE SCHEMA dessert;
SET search_path TO dessert;
CREATE TABLE app_user (
 id BIGSERIAL PRIMARY KEY, username VARCHAR(40) UNIQUE NOT NULL, password_hash VARCHAR(240) NOT NULL,
 display_name VARCHAR(100) NOT NULL, role VARCHAR(10) NOT NULL CHECK(role IN ('ADMIN','CLERK')),
 is_active BOOLEAN NOT NULL DEFAULT true, created_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
 updated_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP
);
CREATE TABLE ingredient_category (
 id BIGSERIAL PRIMARY KEY, name VARCHAR(100) NOT NULL UNIQUE, description VARCHAR(500),
 is_active BOOLEAN NOT NULL DEFAULT true, created_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
 updated_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP
);
CREATE TABLE ingredient (
 id BIGSERIAL PRIMARY KEY, code VARCHAR(40) UNIQUE NOT NULL, name VARCHAR(100) NOT NULL,
 category_id BIGINT NOT NULL REFERENCES ingredient_category, base_unit VARCHAR(8) NOT NULL CHECK(base_unit IN ('g','mL','piece')),
 warning_days INTEGER NOT NULL DEFAULT 3 CHECK(warning_days BETWEEN 0 AND 30),
 low_stock_threshold NUMERIC(14,3) NOT NULL DEFAULT 0 CHECK(low_stock_threshold>=0),
 is_active BOOLEAN NOT NULL DEFAULT true, created_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
 updated_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP
);
CREATE TABLE supplier (
 id BIGSERIAL PRIMARY KEY, code VARCHAR(40) UNIQUE NOT NULL, name VARCHAR(100) NOT NULL,
 contact_name VARCHAR(100), contact_phone VARCHAR(60), address VARCHAR(500), purchase_owner_id BIGINT NOT NULL REFERENCES app_user,
 is_active BOOLEAN NOT NULL DEFAULT true, created_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
 updated_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP
);
CREATE TABLE origin_site (
 id BIGSERIAL PRIMARY KEY, code VARCHAR(40) UNIQUE NOT NULL, country VARCHAR(60), province VARCHAR(60),
 city VARCHAR(60), site_name VARCHAR(100) NOT NULL, producer_name VARCHAR(100), source_note VARCHAR(500),
 is_active BOOLEAN NOT NULL DEFAULT true, created_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
 updated_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP
);
CREATE TABLE ingredient_season (
 id BIGSERIAL PRIMARY KEY, ingredient_id BIGINT NOT NULL REFERENCES ingredient, origin_id BIGINT NOT NULL REFERENCES origin_site,
 label VARCHAR(100) NOT NULL, start_month INTEGER NOT NULL CHECK(start_month BETWEEN 1 AND 12),
 end_month INTEGER NOT NULL CHECK(end_month BETWEEN 1 AND 12), valid_from DATE NOT NULL, valid_to DATE NOT NULL,
 source_note VARCHAR(500), maintained_by BIGINT NOT NULL REFERENCES app_user, is_active BOOLEAN NOT NULL DEFAULT true,
 created_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP, updated_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
 CHECK(valid_from<=valid_to)
);
CREATE TABLE source_lot (
 id BIGSERIAL PRIMARY KEY, lot_no VARCHAR(40) NOT NULL, ingredient_id BIGINT NOT NULL REFERENCES ingredient,
 supplier_id BIGINT NOT NULL REFERENCES supplier, origin_id BIGINT NOT NULL REFERENCES origin_site,
 harvested_on DATE, produced_on DATE, expires_on DATE NOT NULL, season_id BIGINT REFERENCES ingredient_season,
 season_basis_date DATE, season_label VARCHAR(100), source_snapshot TEXT, purchase_owner_id BIGINT NOT NULL REFERENCES app_user,
 created_by BIGINT NOT NULL REFERENCES app_user, confirmed_by BIGINT REFERENCES app_user, confirmed_at TIMESTAMP,
 status VARCHAR(16) NOT NULL DEFAULT 'DRAFT' CHECK(status IN ('DRAFT','CONFIRMED')), created_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
 UNIQUE(supplier_id,ingredient_id,lot_no), CHECK(harvested_on IS NOT NULL OR produced_on IS NOT NULL),
 CHECK(harvested_on<=expires_on AND produced_on<=expires_on)
);
CREATE TABLE shipment (
 id BIGSERIAL PRIMARY KEY, shipment_no VARCHAR(40) UNIQUE NOT NULL, supplier_id BIGINT NOT NULL REFERENCES supplier,
 carrier_name VARCHAR(100) NOT NULL, tracking_no VARCHAR(100) NOT NULL, carrier_contact VARCHAR(100),
 shipped_at TIMESTAMP, expected_arrival_at TIMESTAMP, arrived_at TIMESTAMP, logistics_owner_id BIGINT NOT NULL REFERENCES app_user,
 created_by BIGINT NOT NULL REFERENCES app_user, status VARCHAR(16) NOT NULL DEFAULT 'DRAFT'
 CHECK(status IN ('DRAFT','IN_TRANSIT','ARRIVED','CLOSED')), created_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP
);
CREATE TABLE shipment_line (
 id BIGSERIAL PRIMARY KEY, shipment_id BIGINT NOT NULL REFERENCES shipment, source_lot_id BIGINT NOT NULL REFERENCES source_lot,
 shipped_quantity NUMERIC(14,3) NOT NULL CHECK(shipped_quantity>0), shortage_quantity NUMERIC(14,3) NOT NULL DEFAULT 0
 CHECK(shortage_quantity>=0 AND shortage_quantity<=shipped_quantity), shortage_reason VARCHAR(500), UNIQUE(shipment_id,source_lot_id)
);
CREATE TABLE shipment_event (
 id BIGSERIAL PRIMARY KEY, shipment_id BIGINT NOT NULL REFERENCES shipment, event_type VARCHAR(40) NOT NULL,
 location VARCHAR(100) NOT NULL, occurred_at TIMESTAMP NOT NULL, recorded_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
 recorded_by BIGINT NOT NULL REFERENCES app_user, responsible_user_id BIGINT NOT NULL REFERENCES app_user,
 external_handler VARCHAR(100), temperature NUMERIC(5,2), note VARCHAR(500), supersedes_id BIGINT REFERENCES shipment_event
);
CREATE TABLE receipt (
 id BIGSERIAL PRIMARY KEY, receipt_no VARCHAR(40) UNIQUE NOT NULL, shipment_id BIGINT NOT NULL REFERENCES shipment,
 received_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP, received_by BIGINT NOT NULL REFERENCES app_user,
 inspected_by BIGINT REFERENCES app_user, inspected_at TIMESTAMP, warehouse_owner_id BIGINT NOT NULL REFERENCES app_user,
 created_by BIGINT NOT NULL REFERENCES app_user, posted_by BIGINT REFERENCES app_user, posted_at TIMESTAMP,
 status VARCHAR(16) NOT NULL DEFAULT 'DRAFT' CONSTRAINT receipt_status_check CHECK(status IN ('DRAFT','INSPECTED','POSTED','CANCELLED')),
 created_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP
);
CREATE TABLE receipt_line (
 id BIGSERIAL PRIMARY KEY, receipt_id BIGINT NOT NULL REFERENCES receipt, shipment_line_id BIGINT NOT NULL REFERENCES shipment_line,
 delivered_quantity NUMERIC(14,3) NOT NULL CHECK(delivered_quantity>0), accepted_quantity NUMERIC(14,3) NOT NULL CHECK(accepted_quantity>=0),
 rejected_quantity NUMERIC(14,3) NOT NULL CHECK(rejected_quantity>=0), inspection_note VARCHAR(500), reject_reason VARCHAR(500),
 batch_code VARCHAR(40), storage_location VARCHAR(100), UNIQUE(receipt_id,shipment_line_id)
);
CREATE TABLE ingredient_batch (
 id BIGSERIAL PRIMARY KEY, batch_code VARCHAR(40) NOT NULL UNIQUE, receipt_line_id BIGINT NOT NULL UNIQUE REFERENCES receipt_line,
 quantity_on_hand NUMERIC(14,3) NOT NULL DEFAULT 0 CHECK(quantity_on_hand>=0), storage_location VARCHAR(100) NOT NULL,
 warehouse_owner_id BIGINT NOT NULL REFERENCES app_user, created_by BIGINT NOT NULL REFERENCES app_user,
 created_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP
);
CREATE TABLE production_run (
 id BIGSERIAL PRIMARY KEY, production_no VARCHAR(40) NOT NULL UNIQUE, product_name VARCHAR(100) NOT NULL,
 maker_id BIGINT NOT NULL REFERENCES app_user, planned_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP, completed_at TIMESTAMP,
 output_quantity INTEGER CHECK(output_quantity>0), status VARCHAR(16) NOT NULL DEFAULT 'PLANNED'
 CHECK(status IN ('PLANNED','IN_PROGRESS','COMPLETED')), created_by BIGINT NOT NULL REFERENCES app_user,
 created_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP
);
CREATE TABLE stock_document (
 id BIGSERIAL PRIMARY KEY, document_no VARCHAR(40) NOT NULL UNIQUE, type VARCHAR(10) NOT NULL CHECK(type IN ('RECEIVE','ISSUE','WASTE')),
 status VARCHAR(16) NOT NULL DEFAULT 'DRAFT' CHECK(status IN ('DRAFT','POSTED')), receipt_id BIGINT UNIQUE REFERENCES receipt,
 production_run_id BIGINT REFERENCES production_run, handled_by BIGINT NOT NULL REFERENCES app_user, created_by BIGINT NOT NULL REFERENCES app_user,
 posted_by BIGINT REFERENCES app_user, posted_at TIMESTAMP, purpose VARCHAR(500), waste_reason VARCHAR(500), disposal_note VARCHAR(500),
 created_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
 CHECK((type='RECEIVE' AND receipt_id IS NOT NULL AND production_run_id IS NULL) OR
       (type='ISSUE' AND production_run_id IS NOT NULL AND receipt_id IS NULL) OR
       (type='WASTE' AND production_run_id IS NULL AND receipt_id IS NULL AND waste_reason IS NOT NULL AND disposal_note IS NOT NULL))
);
CREATE TABLE stock_document_line (
 id BIGSERIAL PRIMARY KEY, document_id BIGINT NOT NULL REFERENCES stock_document, batch_id BIGINT NOT NULL REFERENCES ingredient_batch,
 quantity NUMERIC(14,3) NOT NULL CHECK(quantity>0), UNIQUE(document_id,batch_id)
);
CREATE TABLE stock_movement (
 id BIGSERIAL PRIMARY KEY, line_id BIGINT NOT NULL UNIQUE REFERENCES stock_document_line, quantity_delta NUMERIC(14,3) NOT NULL
 CHECK(quantity_delta<>0), occurred_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP
);
CREATE TABLE trace_event (
 id BIGSERIAL PRIMARY KEY, event_type VARCHAR(50) NOT NULL, source_lot_id BIGINT REFERENCES source_lot,
 shipment_id BIGINT REFERENCES shipment, receipt_id BIGINT REFERENCES receipt, batch_id BIGINT REFERENCES ingredient_batch,
 document_id BIGINT REFERENCES stock_document, production_run_id BIGINT REFERENCES production_run,
 actor_user_id BIGINT NOT NULL REFERENCES app_user, responsible_user_id BIGINT NOT NULL REFERENCES app_user,
 occurred_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP, recorded_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
 actor_name_snapshot VARCHAR(100) NOT NULL, responsible_name_snapshot VARCHAR(100) NOT NULL,
 detail VARCHAR(500) NOT NULL, supersedes_id BIGINT REFERENCES trace_event,
 CHECK((CASE WHEN source_lot_id IS NULL THEN 0 ELSE 1 END)+(CASE WHEN shipment_id IS NULL THEN 0 ELSE 1 END)+
 (CASE WHEN receipt_id IS NULL THEN 0 ELSE 1 END)+(CASE WHEN batch_id IS NULL THEN 0 ELSE 1 END)+
 (CASE WHEN document_id IS NULL THEN 0 ELSE 1 END)+(CASE WHEN production_run_id IS NULL THEN 0 ELSE 1 END)=1)
);
CREATE INDEX source_lot_dimensions ON source_lot(ingredient_id,supplier_id,origin_id,expires_on);
CREATE INDEX shipment_source ON shipment_line(source_lot_id);
CREATE INDEX receipt_transport ON receipt(shipment_id,status);
CREATE INDEX receipt_line_transport ON receipt_line(shipment_line_id);
CREATE INDEX document_batch ON stock_document_line(batch_id);
CREATE INDEX document_posted ON stock_document(type,status,posted_at);
CREATE INDEX document_run ON stock_document(production_run_id);
CREATE INDEX trace_source ON trace_event(source_lot_id,occurred_at);
CREATE INDEX trace_ship ON trace_event(shipment_id,occurred_at);
CREATE INDEX trace_receipt ON trace_event(receipt_id,occurred_at);
CREATE INDEX trace_batch ON trace_event(batch_id,occurred_at);
CREATE INDEX trace_document ON trace_event(document_id,occurred_at);
CREATE INDEX trace_run ON trace_event(production_run_id,occurred_at);
CREATE INDEX trace_owner ON trace_event(responsible_user_id,occurred_at);

CREATE VIEW inventory AS
SELECT b.*, i.id AS ingredient_id, i.name AS ingredient_name, i.base_unit,i.warning_days,
 s.id AS source_lot_id,s.lot_no,s.supplier_id,s.origin_id,s.expires_on,s.season_label,s.season_basis_date,
 COALESCE(CAST(s.source_snapshot AS JSON)->>'supplier_name',p.name) AS supplier_name,
 COALESCE(CAST(s.source_snapshot AS JSON)->>'site_name',o.site_name) AS site_name,rl.receipt_id,sl.shipment_id,
 CASE WHEN s.expires_on<CURRENT_DATE THEN 'EXPIRED' WHEN s.expires_on<=CURRENT_DATE+i.warning_days THEN 'NEAR' ELSE 'NORMAL' END AS expiry_status
FROM ingredient_batch b JOIN receipt_line rl ON rl.id=b.receipt_line_id JOIN shipment_line sl ON sl.id=rl.shipment_line_id
JOIN source_lot s ON s.id=sl.source_lot_id JOIN ingredient i ON i.id=s.ingredient_id
JOIN supplier p ON p.id=s.supplier_id JOIN origin_site o ON o.id=s.origin_id;

CREATE VIEW balance_check AS
SELECT b.id,b.batch_code,b.quantity_on_hand,COALESCE(SUM(m.quantity_delta),0) AS movement_total,
 b.quantity_on_hand-COALESCE(SUM(m.quantity_delta),0) AS difference
FROM ingredient_batch b LEFT JOIN stock_document_line l ON l.batch_id=b.id
LEFT JOIN stock_movement m ON m.line_id=l.id GROUP BY b.id,b.batch_code,b.quantity_on_hand;
COMMIT;

