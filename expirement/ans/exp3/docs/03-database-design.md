# 甜品店食材批次管理数据库设计

项目数据库拟使用 `dessert_inventory_lab3`，业务表统一放在 `dessert` 模式。初始模型包含 8 张表：用户、食材分类、食材、供应商、批次、库存单据、单据明细和库存流水。

食材描述“是什么”，批次描述“来自哪里、何时到期”，单据与流水描述“数量如何变化”。一张单据可以包含多个批次，每条已入账明细对应一条库存流水。

## 1 实体关系

```mermaid
erDiagram
    APP_USER ||--o{ STOCK_DOCUMENT : creates
    APP_USER o|--o{ STOCK_DOCUMENT : posts
    APP_USER ||--o{ INGREDIENT_BATCH : registers
    INGREDIENT_CATEGORY ||--o{ INGREDIENT : classifies
    INGREDIENT ||--o{ INGREDIENT_BATCH : has
    SUPPLIER ||--o{ INGREDIENT_BATCH : supplies
    STOCK_DOCUMENT ||--o{ STOCK_DOCUMENT_LINE : contains
    INGREDIENT_BATCH ||--o{ STOCK_DOCUMENT_LINE : referenced_by
    STOCK_DOCUMENT_LINE ||--o| STOCK_MOVEMENT : produces

    APP_USER {
        bigint id PK
        varchar username UK
        varchar role
    }
    INGREDIENT_CATEGORY {
        bigint id PK
        varchar name UK
    }
    INGREDIENT {
        bigint id PK
        bigint category_id FK
        varchar code UK
        varchar base_unit
    }
    SUPPLIER {
        bigint id PK
        varchar code UK
        varchar name
    }
    INGREDIENT_BATCH {
        bigint id PK
        bigint ingredient_id FK
        bigint supplier_id FK
        varchar batch_code UK
        date expires_on
        numeric quantity_on_hand
    }
    STOCK_DOCUMENT {
        bigint id PK
        bigint created_by FK
        bigint posted_by FK
        varchar document_no UK
        varchar type
        varchar status
    }
    STOCK_DOCUMENT_LINE {
        bigint id PK
        bigint document_id FK
        bigint batch_id FK
        numeric quantity
    }
    STOCK_MOVEMENT {
        bigint id PK
        bigint line_id FK,UK
        numeric quantity_delta
    }
```

草稿可以暂时没有明细；确认入账时至少有一条明细。确认人 `posted_by` 在草稿阶段为空，入账后填写当前用户。流水经由明细关联批次和单据，从而取得食材、供应商、业务类型和经办人。

## 2 字段约定

主键采用 `BIGINT`，由序列生成。必填字段使用 `NOT NULL`；下表标明“可空”的字段允许空值。数量采用 `NUMERIC(14,3)`，时间采用 `TIMESTAMP`，业务日期采用 `DATE`；应用和数据库会话统一使用 `Asia/Shanghai`。

基本单位固定为 `g`、`mL`、`piece`，界面将 `piece` 显示为“个”。数量精确到 0.001，“个”使用整数。枚举字段采用 `VARCHAR` 配合 `CHECK`。日期和临期状态根据后端取得的业务日期计算。

### app_user 用户

| 字段 | 类型 | 说明与约束 |
| --- | --- | --- |
| id | BIGINT | 主键 |
| username | VARCHAR(40) | 唯一登录名 |
| password_hash | VARCHAR(255) | 密码哈希 |
| display_name | VARCHAR(40) | 显示名称 |
| role | VARCHAR(16) | ADMIN 或 CLERK |
| is_active | BOOLEAN | 是否启用，默认 true |
| created_at | TIMESTAMP | 创建时间 |

### ingredient_category 食材分类

| 字段 | 类型 | 说明与约束 |
| --- | --- | --- |
| id | BIGINT | 主键 |
| name | VARCHAR(40) | 唯一分类名，如乳制品、水果、粉糖类 |
| description | VARCHAR(200) | 可空，分类说明 |
| is_active | BOOLEAN | 是否用于新增食材，默认 true |

### ingredient 食材

| 字段 | 类型 | 说明与约束 |
| --- | --- | --- |
| id | BIGINT | 主键 |
| code | VARCHAR(30) | 唯一食材编号 |
| name | VARCHAR(80) | 食材名称，可包含品牌和规格以区分同类原料 |
| category_id | BIGINT | 外键关联分类 |
| base_unit | VARCHAR(8) | g、mL 或 piece |
| warning_days | INTEGER | 临期预警天数，默认 3，范围 0—30 |
| low_stock_threshold | NUMERIC(14,3) | 低库存阈值，默认 0，值 ≥ 0 |
| is_active | BOOLEAN | 是否用于新批次登记及入库，默认 true |
| created_at | TIMESTAMP | 创建时间 |

名称、预警天数和阈值可修改；已有批次的基本单位保持稳定。分类停用后保留已有食材的归属关系。

### supplier 供应商

| 字段 | 类型 | 说明与约束 |
| --- | --- | --- |
| id | BIGINT | 主键 |
| code | VARCHAR(30) | 唯一供应商编号 |
| name | VARCHAR(100) | 供应商名称 |
| contact_name | VARCHAR(40) | 可空，联系人 |
| contact_phone | VARCHAR(30) | 可空，联系方式 |
| is_active | BOOLEAN | 是否用于新批次登记及入库，默认 true |
| created_at | TIMESTAMP | 创建时间 |

### ingredient_batch 食材批次

| 字段 | 类型 | 说明与约束 |
| --- | --- | --- |
| id | BIGINT | 主键 |
| batch_code | VARCHAR(40) | 唯一内部批次号 |
| ingredient_id | BIGINT | 外键关联食材 |
| supplier_id | BIGINT | 外键关联供应商 |
| supplier_lot_no | VARCHAR(80) | 可空，供应商或包装批号，供追溯查询 |
| produced_on | DATE | 生产日期 |
| expires_on | DATE | 录入的到期日期，值 ≥ 生产日期 |
| quantity_on_hand | NUMERIC(14,3) | 当前库存，初始为 0，CHECK 值 ≥ 0 |
| created_by | BIGINT | 外键关联登记用户 |
| created_at | TIMESTAMP | 登记时间 |

批次登记先建立数量为 0 的资料，入库确认后增加余额。同一内部批次可被多张库存单据引用；每次新增到货可登记独立内部批次，以区分到货记录。首次入账后的食材、供应商、批号和日期按原值保存。

批次状态由数量和日期推导，展示优先级为“已用完 → 已过期 → 临期 → 正常”。预警列表只包含余额大于 0 的批次。登记人 `created_by` 同样外键关联 `app_user`。

### stock_document 库存单据

| 字段 | 类型 | 说明与约束 |
| --- | --- | --- |
| id | BIGINT | 主键 |
| document_no | VARCHAR(40) | 唯一单据号，由服务端生成 |
| type | VARCHAR(16) | RECEIVE 入库、ISSUE 领用、WASTE 损耗 |
| status | VARCHAR(16) | DRAFT 草稿、POSTED 已入账，初始 DRAFT |
| purpose | VARCHAR(200) | 可空，领用时必填用途 |
| waste_reason | VARCHAR(24) | 可空，损耗时必填：EXPIRED、DAMAGED、PROCESS_LOSS、OTHER |
| remark | VARCHAR(300) | 可空，补充说明；损耗原因为 OTHER 时必填 |
| created_by | BIGINT | 外键关联创建用户 |
| posted_by | BIGINT | 可空，外键关联确认用户 |
| created_at | TIMESTAMP | 创建时间 |
| posted_at | TIMESTAMP | 可空，入账时间，也是业务统计时间 |

同一张损耗单使用一个原因，需要区分原因时分别建单。DRAFT 的确认人和入账时间为空；POSTED 的两者必填。已入账单据采用详情展示，后续纠错可扩展为带引用关系的调整单。

### stock_document_line 单据明细

| 字段 | 类型 | 说明与约束 |
| --- | --- | --- |
| id | BIGINT | 主键 |
| document_id | BIGINT | 外键关联单据 |
| batch_id | BIGINT | 外键关联批次 |
| quantity | NUMERIC(14,3) | 本行数量，CHECK 值 > 0 |

`UNIQUE(document_id, batch_id)` 保证一张单据对同一批次保留一行。用户再次选择同一批次时，界面引导修改已有行的数量。领用多个批次时分别记录明细。

### stock_movement 库存流水

| 字段 | 类型 | 说明与约束 |
| --- | --- | --- |
| id | BIGINT | 主键 |
| line_id | BIGINT | 外键关联明细并设 UNIQUE |
| quantity_delta | NUMERIC(14,3) | 入库为正，领用及损耗为负，CHECK 值 <> 0 |
| created_at | TIMESTAMP | 流水生成时间，与该单据入账时间一致 |

一条已入账明细生成一条流水，变化量等于该行数量乘以业务方向。明细经单据确定方向，借助唯一约束与确认事务保证每次入账只产生一条对应流水。

## 3 完整性与索引

### 约束落实位置

| 规则 | 数据库约束 | 后端处理 |
| --- | --- | --- |
| 编号和引用有效 | 主键、唯一约束、外键 | 提供具体字段提示 |
| 数量有效 | 明细数量 > 0；批次余额 ≥ 0；流水变化量 <> 0 | 校验三位小数、piece 整数、领用和损耗可用余额 |
| 日期有效 | 批次到期日期 ≥ 生产日期 | 登记时生产日期 ≤ D；入库及领用确认时校验到期日期 |
| 单据状态一致 | 类型和状态 CHECK；状态与确认字段的配对 CHECK | 校验角色、草稿状态、至少一条明细及必填原因 |
| 库存与流水一致 | 明细与流水一对一约束 | 在同一事务中锁定单据与批次，更新库存并写流水 |
| 历史引用稳定 | 外键默认 RESTRICT | 删除无引用资料和草稿；已入账记录保留；有引用资料通过停用管理 |

跨表规则放在同一个库存入账服务中处理。基础资料删除先检查引用，再执行 DELETE；草稿删除先锁定单据并检查状态，再删除明细和单据。首次入账前的批次资料修改与入账使用相同的批次行锁，确保日期与归属校验一致。

### 索引安排

| 表 | 索引字段 | 对应查询 |
| --- | --- | --- |
| ingredient | category_id | 按分类查询食材 |
| ingredient_batch | ingredient_id, expires_on, id | 查询某食材并优先展示临期批次 |
| ingredient_batch | supplier_id, supplier_lot_no | 按供应商及包装批号追溯 |
| stock_document | status, type, posted_at | 查询已入账业务及时间统计 |
| stock_document_line | batch_id, document_id | 查询指定批次的单据与流水 |

主键、单据号、食材编号和流水 `line_id` 等唯一约束已提供对应索引。开发时用实际查询和执行计划检查索引使用情况。

## 4 库存确认事务

确认入账使用一个服务端事务，采用 READ COMMITTED 隔离级别。openGauss 的 `SELECT ... FOR UPDATE` 可锁定查询出的行，锁保持到事务结束；本项目使用它协调同一批次的并发扣减。[openGauss SELECT 锁定子句](https://docs.opengauss.org/zh/docs/5.0.0/docs/SQLReference/SELECT.html)

1. 检查当前用户角色及单据归属，按单据 ID 加行锁。
2. 若已为 POSTED，返回该单据原入账结果；若为 DRAFT，读取并检查完整明细。
3. 获取本次业务日期 D、入账时间和确认人，按批次 ID 升序逐行加锁，减少多批次事务的锁等待冲突。
4. 按食材 ID、供应商 ID 升序读取对应基础资料并加 `FOR SHARE` 锁，保持本次校验使用的单位和启用状态稳定；结合已锁定批次的最新余额、日期检查业务条件。
5. RECEIVE 增加余额；ISSUE 和 WASTE 扣减余额。扣减 SQL 加入 `quantity_on_hand >= :quantity` 条件，并检查影响行数。
6. 为每条明细插入一条流水，填入对应的正负变化量。
7. 将单据设为 POSTED，填写确认人和入账时间，然后提交。
8. 任一明细校验或数据库写入失败，回滚整单并返回对应行的原因；页面保留草稿以便修改后重试。

同一单据的草稿编辑、删除和确认先锁单据。涉及多个对象时，入账按“单据 → 升序批次 → 升序食材 → 升序供应商”的顺序加锁。首次入账前的批次资料修改也先取得批次锁。并发验证重点检查两个操作员同时领用同一批次，以及同一单据的重复确认。

缓存余额与流水满足：

```text
批次当前库存 = 该批次全部库存流水 quantity_delta 之和
入库变化量 = 明细数量
领用变化量 = -明细数量
损耗变化量 = -明细数量
```

初始库存也通过入库单建立。`quantity_on_hand` 作为查询余额保留，`stock_movement` 保存变化记录；测试阶段逐批次核对两者。当前库存的直接编辑功能由单据操作承担，盘点差额可在后续通过调整单处理。

## 5 查询与统计口径

| 查询 | 数据来源与条件 |
| --- | --- |
| 实物库存 | 按食材汇总所有批次余额，包含待处理的过期余量 |
| 可领用库存 | 汇总生产日期 ≤ D ≤ 到期日期且余额 > 0 的批次数量 |
| 临期库存 | 余额 > 0，且 D ≤ 到期日期 ≤ D+warning_days |
| 过期库存 | 余额 > 0，且到期日期 < D |
| 低库存食材 | 可领用库存 < low_stock_threshold，包含可领用库存为 0 的食材 |
| 领用统计 | 单据为 POSTED、类型为 ISSUE，按食材和入账时间汇总明细数量 |
| 损耗统计 | 单据为 POSTED、类型为 WASTE，按食材、原因和入账时间汇总 |
| 每日业务数量 | 按业务日期和单据类型统计已入账单据数 |
| 批次追溯 | 批次关联供应商；再关联明细、单据、流水与操作用户 |

时间范围统一使用“起始日 00:00 含，结束日次日 00:00 不含”。食材统计保留基本单位，跨食材损耗原因图按单据数统计；数量图在选定食材后展示。

用 `v_batch_balance` 汇总批次余额和流水累计量，用 `v_posted_stock_detail` 提供已入账单据的统一明细。临期与低库存查询由服务端传入业务日期 D，使页面、统计和测试采用相同口径。
