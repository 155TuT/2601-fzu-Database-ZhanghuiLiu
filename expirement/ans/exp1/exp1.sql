\set ON_ERROR_STOP on
\pset pager off

-- [01] 创建与连接实验数据库
CREATE DATABASE campus_equipment_lab1;
\connect campus_equipment_lab1

-- [02] 创建器材类别表与借用人表
CREATE TABLE equipment_kind (
    kind_id   INTEGER PRIMARY KEY,
    kind_name VARCHAR(30) NOT NULL UNIQUE
);

CREATE TABLE borrower (
    borrower_id   INTEGER PRIMARY KEY,
    campus_code   VARCHAR(12) NOT NULL UNIQUE,
    borrower_name VARCHAR(30) NOT NULL
);

-- [03] 创建器材表与借用记录表
CREATE TABLE equipment (
    equipment_id   INTEGER PRIMARY KEY,
    asset_code     VARCHAR(12) NOT NULL UNIQUE,
    equipment_name VARCHAR(40) NOT NULL,
    kind_id        INTEGER NOT NULL REFERENCES equipment_kind(kind_id),
    replace_cost   NUMERIC(8,2) NOT NULL CHECK (replace_cost > 0)
);

CREATE TABLE loan (
    loan_id      INTEGER PRIMARY KEY,
    borrower_id  INTEGER NOT NULL REFERENCES borrower(borrower_id),
    equipment_id INTEGER NOT NULL REFERENCES equipment(equipment_id),
    borrowed_on  DATE NOT NULL DEFAULT CURRENT_DATE,
    due_on       DATE NOT NULL,
    returned_on  DATE,
    CONSTRAINT ck_loan_dates CHECK (
        due_on >= borrowed_on
        AND (returned_on IS NULL OR returned_on >= borrowed_on)
    )
);

-- [04] 修改表结构并检查新增列
ALTER TABLE equipment
    ADD COLUMN storage_room VARCHAR(40) NOT NULL DEFAULT '综合实验室';

SELECT column_name, data_type, is_nullable, column_default
FROM information_schema.columns
WHERE table_schema = 'public' AND table_name = 'equipment'
  AND column_name = 'storage_room';

-- [05] 创建与删除索引
CREATE INDEX idx_loan_due ON loan(due_on);

SELECT indexname FROM pg_indexes
WHERE schemaname = 'public' AND indexname = 'idx_loan_due';

DROP INDEX idx_loan_due;

SELECT indexname FROM pg_indexes
WHERE schemaname = 'public' AND indexname = 'idx_loan_due';

-- [06] 录入类别与借用人
INSERT INTO equipment_kind VALUES
    (1, '摄影摄像'), (2, '测量仪器'), (3, '计算设备'), (4, '音频设备');

INSERT INTO borrower VALUES
    (1, 'S001', '林一'), (2, 'S002', '周二'),
    (3, 'S003', '陈三'), (4, 'S004', '许四');

-- [07] 录入器材
INSERT INTO equipment
    (equipment_id, asset_code, equipment_name, kind_id, replace_cost)
VALUES
    (101, 'CAM-01', '相机 A',     1, 3200.00),
    (102, 'CAM-02', '相机 B',     1, 2600.00),
    (103, 'MTR-01', '数字万用表', 2,  180.00),
    (104, 'MTR-02', '示波器',     2, 2300.00),
    (105, 'CMP-01', '平板电脑',   3, 2100.00),
    (106, 'AUD-01', '录音笔',     4,  450.00);

-- [08] 录入借用记录
INSERT INTO loan
    (loan_id, borrower_id, equipment_id, borrowed_on, due_on, returned_on)
VALUES
    (1001, 1, 101, '2026-11-02', '2026-11-06', '2026-11-05'),
    (1002, 2, 103, '2026-11-03', '2026-11-06', '2026-11-06'),
    (1003, 3, 105, '2026-11-04', '2026-11-10', NULL),
    (1004, 1, 102, '2026-11-05', '2026-11-12', NULL),
    (1005, 4, 104, '2026-11-06', '2026-11-10', NULL),
    (1006, 2, 101, '2026-11-07', '2026-11-13', NULL),
    (1099, 4, 106, '2026-11-08', '2026-11-09', NULL);

-- [09] 登记归还并删除误录的测试记录
UPDATE loan SET returned_on = DATE '2026-11-09'
WHERE loan_id = 1005
RETURNING loan_id, returned_on;

DELETE FROM loan WHERE loan_id = 1099
RETURNING loan_id, equipment_id;

-- [10] 单表查询
SELECT asset_code, equipment_name, replace_cost, storage_room
FROM equipment
WHERE kind_id = 2
ORDER BY asset_code;

-- [11] 多表连接与排序
SELECT l.loan_id, b.borrower_name, e.equipment_name,
       k.kind_name, l.due_on
FROM loan AS l
JOIN borrower AS b ON b.borrower_id = l.borrower_id
JOIN equipment AS e ON e.equipment_id = l.equipment_id
JOIN equipment_kind AS k ON k.kind_id = e.kind_id
ORDER BY l.due_on, l.loan_id;

-- [12] 聚集查询
SELECT COUNT(*) AS equipment_count, MIN(replace_cost) AS min_cost,
       MAX(replace_cost) AS max_cost, ROUND(AVG(replace_cost), 2) AS avg_cost
FROM equipment;

-- [13] 分组查询
SELECT k.kind_name, COUNT(l.loan_id) AS loan_count,
       COUNT(CASE WHEN l.returned_on IS NULL THEN l.loan_id END) AS open_count
FROM equipment_kind AS k
LEFT JOIN equipment AS e ON e.kind_id = k.kind_id
LEFT JOIN loan AS l ON l.equipment_id = e.equipment_id
GROUP BY k.kind_id, k.kind_name
ORDER BY k.kind_id;

-- [14] 嵌套查询
SELECT asset_code, equipment_name, replace_cost
FROM equipment
WHERE replace_cost > (SELECT AVG(replace_cost) FROM equipment)
ORDER BY replace_cost DESC, asset_code;

-- [15] 创建和查询未归还器材视图
CREATE VIEW v_open_loans AS
SELECT l.loan_id, b.borrower_name, e.equipment_name, l.due_on
FROM loan AS l
JOIN borrower AS b ON b.borrower_id = l.borrower_id
JOIN equipment AS e ON e.equipment_id = l.equipment_id
WHERE l.returned_on IS NULL;

SELECT loan_id, borrower_name, equipment_name, due_on
FROM v_open_loans
ORDER BY due_on, loan_id;
