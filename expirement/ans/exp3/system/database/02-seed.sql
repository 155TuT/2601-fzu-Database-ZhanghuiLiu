-- Teaching data only. Apply once after 01-schema.sql in a new database.
BEGIN;
SET search_path TO dessert;
SET TIME ZONE 'Asia/Shanghai';
INSERT INTO app_user(username,display_name,role,password_hash)
SELECT name,display_name,role,'ZGVzc2VydC1sYWItZGVtbw==:Jj3c+73uY4Rk9cVBgOiiLCDzEEm67x49YafmhxzcMM4='
FROM (VALUES (1,'admin','门店店长','ADMIN'),(2,'clerk','门店店员','CLERK'),(3,'buyer','采购员小林','CLERK'),
 (4,'logistics','物流员小周','CLERK'),(5,'inspector','验收员小吴','CLERK'),(6,'keeper','库管员小徐','CLERK'),(7,'maker','制作员小陈','CLERK')) v(ord,name,display_name,role) ORDER BY ord;
INSERT INTO ingredient_category(name) VALUES ('新鲜果蔬'),('乳品蛋类'),('烘焙原料');
INSERT INTO ingredient(code,name,category_id,base_unit,low_stock_threshold) VALUES
 ('FR-001','草莓',1,'g',600),('DA-001','淡奶油',2,'mL',500),('EG-001','鸡蛋',2,'piece',20),
 ('FL-001','低筋面粉',3,'g',500),('FR-002','蓝莓',1,'g',200),('DA-002','黄油',2,'g',100),
 ('SU-001','细砂糖',3,'g',300),('CC-001','可可粉',3,'g',100);
INSERT INTO supplier(code,name,contact_name,contact_phone,address,purchase_owner_id) VALUES
 ('SUP-01','榕城鲜果合作社','林师傅','0591-00000001','福州近郊（教学样例）',3),
 ('SUP-02','闽北乳品供应站','李师傅','0599-00000002','南平（教学样例）',3),
 ('SUP-03','东山烘焙原料行','张师傅','0596-00000003','漳州（教学样例）',3);
INSERT INTO origin_site(code,country,province,city,site_name,producer_name,source_note) VALUES
 ('ORG-01','中国','福建','福州','闽侯草莓园','闽侯种植组','教学批次随货单'),
 ('ORG-02','中国','福建','南平','建阳鲜奶基地','建阳生产组','教学批次标签'),
 ('ORG-03','中国','福建','漳州','长泰示范农场','长泰种植组','教学采购记录');
INSERT INTO ingredient_season(ingredient_id,origin_id,label,start_month,end_month,valid_from,valid_to,source_note,maintained_by) VALUES
 (1,1,'冬春供应',11,4,'2020-01-01','2099-12-31','合作社供应日历（教学样例）',3),
 (1,1,'夏秋供应',5,10,'2020-01-01','2099-12-31','合作社供应日历（教学样例）',3),
 (1,3,'长泰全年供应',1,12,'2020-01-01','2099-12-31','教学采购计划',3),
 (2,2,'全年供应',1,12,'2020-01-01','2099-12-31','教学供应协议',3);
INSERT INTO source_lot(lot_no,ingredient_id,supplier_id,origin_id,harvested_on,expires_on,purchase_owner_id,created_by,confirmed_by,confirmed_at,status)
VALUES ('STRAW-01',1,1,1,CURRENT_DATE-4,CURRENT_DATE+3,3,3,3,CURRENT_DATE-3,'CONFIRMED'),
 ('STRAW-CT',1,1,3,CURRENT_DATE-1,CURRENT_DATE+4,3,3,3,CURRENT_DATE-1,'CONFIRMED');
INSERT INTO source_lot(lot_no,ingredient_id,supplier_id,origin_id,produced_on,expires_on,purchase_owner_id,created_by,confirmed_by,confirmed_at,status)
VALUES ('CREAM-H',2,2,2,CURRENT_DATE-7,CURRENT_DATE-1,3,3,3,CURRENT_DATE-6,'CONFIRMED'),
 ('CREAM-D',2,2,2,CURRENT_DATE-7,CURRENT_DATE,3,3,3,CURRENT_DATE-6,'CONFIRMED'),
 ('CREAM-N',2,2,2,CURRENT_DATE-7,CURRENT_DATE+4,3,3,3,CURRENT_DATE-6,'CONFIRMED');
UPDATE source_lot s SET season_id=k.id, season_label=k.label,season_basis_date=COALESCE(s.harvested_on,s.produced_on),
 source_snapshot=CASE WHEN s.origin_id=1 THEN '{"supplier_name":"榕城鲜果合作社","site_name":"闽侯草莓园","contact_name":"林师傅","producer_name":"闽侯种植组","source_note":"教学批次随货单"}'
 WHEN s.origin_id=2 THEN '{"supplier_name":"闽北乳品供应站","site_name":"建阳鲜奶基地","contact_name":"李师傅","producer_name":"建阳生产组","source_note":"教学批次标签"}'
 ELSE '{"supplier_name":"榕城鲜果合作社","site_name":"长泰示范农场","contact_name":"林师傅","producer_name":"长泰种植组","source_note":"教学采购记录"}' END
FROM ingredient_season k WHERE k.ingredient_id=s.ingredient_id AND k.origin_id=s.origin_id AND
 ((k.start_month<=k.end_month AND EXTRACT(MONTH FROM COALESCE(s.harvested_on,s.produced_on)) BETWEEN k.start_month AND k.end_month)
 OR (k.start_month>k.end_month AND (EXTRACT(MONTH FROM COALESCE(s.harvested_on,s.produced_on))>=k.start_month OR EXTRACT(MONTH FROM COALESCE(s.harvested_on,s.produced_on))<=k.end_month)));
UPDATE source_lot s SET source_snapshot=substr(s.source_snapshot,1,length(s.source_snapshot)-1)
 ||',"season_label":"'||k.label||'","season_rule":{"start_month":'||k.start_month
 ||',"end_month":'||k.end_month||',"source_note":"'||k.source_note||'"}}'
FROM ingredient_season k WHERE s.season_id=k.id;
INSERT INTO shipment(shipment_no,supplier_id,carrier_name,tracking_no,carrier_contact,shipped_at,expected_arrival_at,arrived_at,logistics_owner_id,created_by,status)
VALUES ('SHIP-01',1,'榕城冷链','RC-1001','林师傅',CURRENT_DATE-3,CURRENT_DATE-2,CURRENT_DATE-2,4,4,'CLOSED'),
 ('SHIP-02',2,'闽北配送','MB-1002','李师傅',CURRENT_DATE-6,CURRENT_DATE-5,CURRENT_DATE-5,4,4,'CLOSED');
INSERT INTO shipment_line(shipment_id,source_lot_id,shipped_quantity,shortage_quantity,shortage_reason) VALUES
 (1,1,5000,200,'装箱短装，经承运方确认'),(2,3,100,0,NULL),(2,4,150,0,NULL),(2,5,1200,0,NULL);
INSERT INTO shipment_event(shipment_id,event_type,location,occurred_at,recorded_at,recorded_by,responsible_user_id,temperature,note) VALUES
 (1,'DISPATCH','闽侯草莓园',CURRENT_DATE-3,CURRENT_DATE-3,4,4,4,'产地发车'),
 (1,'TRANSIT','福州冷链中转站',CURRENT_DATE-3+INTERVAL '6 hours',CURRENT_DATE-3+INTERVAL '6 hours',4,4,5,'转运温度正常'),
 (1,'ARRIVAL','门店收货区',CURRENT_DATE-2,CURRENT_DATE-2,4,4,4,'到店验收'),
 (2,'ARRIVAL','门店收货区',CURRENT_DATE-5,CURRENT_DATE-5,4,4,3,'乳品送达');
INSERT INTO receipt(receipt_no,shipment_id,received_at,received_by,inspected_by,inspected_at,warehouse_owner_id,created_by,posted_by,posted_at,status) VALUES
 ('RCV-01',1,CURRENT_DATE-2,5,5,CURRENT_DATE-2,6,5,6,CURRENT_DATE-2,'POSTED'),
 ('RCV-02',1,CURRENT_DATE-1,5,5,CURRENT_DATE-1,6,5,6,CURRENT_DATE-1,'POSTED'),
 ('RCV-03',2,CURRENT_DATE-5,5,5,CURRENT_DATE-5,6,5,6,CURRENT_DATE-5,'POSTED');
INSERT INTO receipt_line(receipt_id,shipment_line_id,delivered_quantity,accepted_quantity,rejected_quantity,inspection_note,reject_reason,batch_code,storage_location) VALUES
 (1,1,3000,2800,200,'果面检查','挤压破损','STRAW-A','冷藏 A1'),(2,1,1800,1800,0,'包装完好',NULL,'STRAW-B','冷藏 A2'),
 (3,2,100,100,0,'温度合格',NULL,'CREAM-H','冷藏 B1'),(3,3,150,150,0,'温度合格',NULL,'CREAM-D','冷藏 B1'),
 (3,4,1200,1200,0,'温度合格',NULL,'CREAM-N','冷藏 B2');
INSERT INTO ingredient_batch(batch_code,receipt_line_id,quantity_on_hand,storage_location,warehouse_owner_id,created_by,created_at)
SELECT l.batch_code,l.id,l.accepted_quantity,l.storage_location,6,6,r.posted_at FROM receipt_line l JOIN receipt r ON r.id=l.receipt_id ORDER BY l.id;
INSERT INTO production_run(production_no,product_name,maker_id,planned_at,completed_at,output_quantity,status,created_by)
VALUES ('CAKE-01','草莓鲜奶油蛋糕',7,CURRENT_DATE,CURRENT_DATE,12,'COMPLETED',7);
INSERT INTO stock_document(document_no,type,status,receipt_id,handled_by,created_by,posted_by,posted_at,purpose)
SELECT 'IN-'||receipt_no,'RECEIVE','POSTED',id,6,6,6,posted_at,'合格验收入库' FROM receipt ORDER BY id;
INSERT INTO stock_document(document_no,type,status,production_run_id,handled_by,created_by,posted_by,posted_at,purpose)
VALUES ('ISSUE-01','ISSUE','POSTED',1,7,7,7,CURRENT_DATE,'制作草莓蛋糕');
INSERT INTO stock_document(document_no,type,status,handled_by,created_by,posted_by,posted_at,waste_reason,disposal_note)
VALUES ('WASTE-01','WASTE','POSTED',7,7,1,CURRENT_DATE,'制作修整','称重后分类处置');
INSERT INTO stock_document_line(document_id,batch_id,quantity)
SELECT d.id,b.id,l.accepted_quantity FROM ingredient_batch b JOIN receipt_line l ON l.id=b.receipt_line_id JOIN stock_document d ON d.receipt_id=l.receipt_id;
INSERT INTO stock_document_line(document_id,batch_id,quantity) VALUES (4,1,1000),(4,2,500),(5,1,100);
INSERT INTO stock_movement(line_id,quantity_delta,occurred_at)
SELECT l.id,CASE WHEN d.type='RECEIVE' THEN l.quantity ELSE -l.quantity END,d.posted_at
FROM stock_document_line l JOIN stock_document d ON d.id=l.document_id;
UPDATE ingredient_batch b SET quantity_on_hand=(SELECT SUM(m.quantity_delta) FROM stock_document_line l
 JOIN stock_movement m ON m.line_id=l.id WHERE l.batch_id=b.id);
INSERT INTO trace_event(event_type,source_lot_id,actor_user_id,responsible_user_id,actor_name_snapshot,responsible_name_snapshot,detail,occurred_at,recorded_at)
SELECT '来源确认',id,3,3,'采购员小林','采购员小林',lot_no,confirmed_at,confirmed_at FROM source_lot;
INSERT INTO trace_event(event_type,shipment_id,actor_user_id,responsible_user_id,actor_name_snapshot,responsible_name_snapshot,detail,occurred_at,recorded_at)
SELECT '运输节点',shipment_id,4,4,'物流员小周','物流员小周',location||' · '||note,occurred_at,recorded_at FROM shipment_event;
INSERT INTO trace_event(event_type,receipt_id,actor_user_id,responsible_user_id,actor_name_snapshot,responsible_name_snapshot,detail,occurred_at,recorded_at)
SELECT '到货验收',id,5,5,'验收员小吴','验收员小吴',receipt_no,inspected_at,inspected_at FROM receipt;
INSERT INTO trace_event(event_type,receipt_id,actor_user_id,responsible_user_id,actor_name_snapshot,responsible_name_snapshot,detail,occurred_at,recorded_at)
SELECT '验收入账',id,6,6,'库管员小徐','库管员小徐',receipt_no,posted_at,posted_at FROM receipt;
INSERT INTO trace_event(event_type,document_id,actor_user_id,responsible_user_id,actor_name_snapshot,responsible_name_snapshot,detail,occurred_at,recorded_at)
SELECT CASE d.type WHEN 'ISSUE' THEN '制作领用' WHEN 'WASTE' THEN '损耗确认' ELSE '批次入库' END,d.id,a.id,h.id,a.display_name,h.display_name,d.document_no,d.posted_at,d.posted_at
FROM stock_document d JOIN app_user a ON a.id=d.posted_by JOIN app_user h ON h.id=d.handled_by;
INSERT INTO trace_event(event_type,production_run_id,actor_user_id,responsible_user_id,actor_name_snapshot,responsible_name_snapshot,detail,occurred_at,recorded_at)
SELECT '制作完成',id,7,7,'制作员小陈','制作员小陈','草莓鲜奶油蛋糕 12 个',completed_at,completed_at FROM production_run;
INSERT INTO trace_event(event_type,shipment_id,actor_user_id,responsible_user_id,actor_name_snapshot,responsible_name_snapshot,detail,occurred_at,recorded_at)
SELECT '运输结单',id,4,4,'物流员小周','物流员小周',CASE WHEN id=1 THEN '短装 200 g' ELSE '全量到货' END,
 CASE WHEN id=1 THEN CURRENT_DATE-1 ELSE CURRENT_DATE-5 END,CASE WHEN id=1 THEN CURRENT_DATE-1 ELSE CURRENT_DATE-5 END FROM shipment;
COMMIT;

