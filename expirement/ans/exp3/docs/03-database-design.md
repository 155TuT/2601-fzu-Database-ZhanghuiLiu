# 甜品店食材批次管理数据库设计

数据库拟使用 dessert_inventory_lab3，业务模式为 dessert。三人方案在原库存模型上加入来源、产地季节、物流、验收、制作与责任事件，形成 18 张业务表。表结构与约束在建库阶段据此细化为 DDL。

来源批号标识供应商提供的一批原料；内部库存批次标识一次合格验收入库。同一来源批号可分次运输和验收，分别生成内部批次。制作记录通过领用单关联实际使用的原料批次。

## 1 核心实体关系

```mermaid
erDiagram
    INGREDIENT_CATEGORY ||--o{ INGREDIENT : classifies
    INGREDIENT ||--o{ INGREDIENT_SEASON : has
    ORIGIN_SITE ||--o{ INGREDIENT_SEASON : defines
    INGREDIENT ||--o{ SOURCE_LOT : describes
    SUPPLIER ||--o{ SOURCE_LOT : supplies
    ORIGIN_SITE ||--o{ SOURCE_LOT : originates
    INGREDIENT_SEASON o|--o{ SOURCE_LOT : classified_by
    SUPPLIER ||--o{ SHIPMENT : ships
    SHIPMENT ||--o{ SHIPMENT_LINE : contains
    SOURCE_LOT ||--o{ SHIPMENT_LINE : transported_in
    SHIPMENT ||--o{ SHIPMENT_EVENT : records
    SHIPMENT ||--o{ RECEIPT : received_in
    RECEIPT ||--o{ RECEIPT_LINE : contains
    SHIPMENT_LINE ||--o{ RECEIPT_LINE : checked_against
    RECEIPT_LINE ||--o| INGREDIENT_BATCH : creates
    INGREDIENT_BATCH ||--o{ STOCK_DOCUMENT_LINE : referenced_by
    STOCK_DOCUMENT ||--o{ STOCK_DOCUMENT_LINE : contains
    STOCK_DOCUMENT_LINE ||--o| STOCK_MOVEMENT : produces
    RECEIPT o|--o| STOCK_DOCUMENT : generates
    PRODUCTION_RUN o|--o{ STOCK_DOCUMENT : consumes
    APP_USER ||--o{ TRACE_EVENT : performs
```

各业务表的负责人、登记人和确认人分别通过外键关联 app_user。图中简化了用户外键和追溯事件的对象外键，具体列见下表。

## 2 字段约定

主键 id 使用 BIGINT 序列；外键使用 BIGINT。数量采用 NUMERIC(14,3)，时间采用 TIMESTAMP，日期采用 DATE；应用与数据库会话统一为 Asia/Shanghai。基本单位为 g、mL、piece，界面将 piece 显示为“个”。

编号使用 VARCHAR(40)，名称使用 VARCHAR(100)，说明使用 VARCHAR(500)，枚举使用 VARCHAR 配合 CHECK，启用状态使用 BOOLEAN。下列“可空”字段在对应阶段允许为空，其余业务字段按保存阶段设置必填校验。所有主表保存 created_at；可编辑资料保存 updated_at。正式记录保存确认人及确认时间。

### 基础资料

| 表 | 主要字段 | 关系与约束 |
| --- | --- | --- |
| app_user | id、username、password_hash、display_name、role、is_active | username 唯一；role 为 ADMIN/CLERK；密码哈希保存；停用账号保留历史外键 |
| ingredient_category | id、name、description（可空）、is_active | name 唯一 |
| ingredient | id、code、name、category_id、base_unit、warning_days、low_stock_threshold、is_active | code 唯一；分类外键；单位为 g/mL/piece；预警天数 0—30，默认 3；阈值≥0 |
| supplier | id、code、name、contact_name、contact_phone、address、purchase_owner_id、is_active | code 唯一；采购负责人关联用户；联系信息用于采购核对 |
| origin_site | id、code、country、province、city、site_name、producer_name、source_note、is_active | code 唯一；记录具体产地、生产者及信息依据；地域字段按实际粒度填写 |
| ingredient_season | id、ingredient_id、origin_id、label、start_month、end_month、valid_from、valid_to、source_note、maintained_by、is_active | 关联食材与产地；月份 1—12，起月大于止月表示跨年；全年为 1—12；有效日期有序 |

季节规则用于同一食材在不同产地的供应期管理。一个产地可登记多个供应期；相同食材、产地、适用日期下的月份区间保持互斥。保存时校验重叠，并在来源确认时再次检查匹配结果。基础资料修改作用于后续登记。

### 来源与物流

| 表 | 主要字段 | 关系与约束 |
| --- | --- | --- |
| source_lot | id、lot_no、ingredient_id、supplier_id、origin_id、harvested_on（可空）、produced_on（可空）、expires_on、season_id（可空）、season_basis_date、season_label、source_snapshot、purchase_owner_id、created_by、confirmed_by（可空）、confirmed_at（可空）、status | 联合唯一 supplier_id+ingredient_id+lot_no；状态 DRAFT/CONFIRMED；至少有采收或生产日期，且均≤到期日期；确认后保存来源及季节快照 |
| shipment | id、shipment_no、supplier_id、carrier_name、tracking_no、carrier_contact、shipped_at（可空）、expected_arrival_at、arrived_at（可空）、logistics_owner_id、created_by、status | shipment_no 唯一；状态 DRAFT/IN_TRANSIT/ARRIVED/CLOSED；一个运输单对应一个供应商；承运联系人与内部负责人分别保存 |
| shipment_line | id、shipment_id、source_lot_id、shipped_quantity、shortage_quantity、shortage_reason（可空） | shipment_id+source_lot_id 联合唯一；发货量>0，短缺量≥0；来源批号供应商与运输单一致 |
| shipment_event | id、shipment_id、event_type、location、occurred_at、recorded_at、recorded_by、responsible_user_id、external_handler（可空）、temperature（可空）、note、supersedes_id（可空） | 节点包括发货、运输、到达、异常、处理；发生时间和录入时间分开；更正追加节点并指向原节点 |

source_snapshot 使用 TEXT 保存结构化 JSON，包含确认时的供应商名称、联系人、产地名称、生产者、季节规则及信息依据。关系查询沿外键完成，历史展示使用快照。季节优先依据采收日期，其次为生产日期；已有规则匹配时保存规则 ID 和标签，缺少规则时记录“待补充”及说明。

发货确认后，运输明细和来源关系固定。运输可分次验收；关闭时按各明细核对“发货量=累计已入账实收量+短缺量”，并保存差额原因。温度作为人工记录的运输观察值，异常结论由验收人员结合记录填写。

### 验收与库存

| 表 | 主要字段 | 关系与约束 |
| --- | --- | --- |
| receipt | id、receipt_no、shipment_id、received_at、received_by、inspected_by（可空）、inspected_at（可空）、warehouse_owner_id、created_by、posted_by（可空）、posted_at（可空）、status | receipt_no 唯一；状态 DRAFT/INSPECTED/POSTED；验收确认记录当前验收账号，入账记录当前入账账号 |
| receipt_line | id、receipt_id、shipment_line_id、delivered_quantity、accepted_quantity、rejected_quantity、inspection_note、reject_reason（可空） | receipt_id+shipment_line_id 联合唯一；实收量>0，合格量和拒收量≥0；验收确认时实收=合格+拒收 |
| ingredient_batch | id、batch_code、receipt_line_id、quantity_on_hand、storage_location、warehouse_owner_id、created_by、created_at | batch_code 和 receipt_line_id 分别唯一；余额≥0；合格量>0 的验收明细创建一个库存批次 |
| stock_document | id、document_no、type、status、receipt_id（可空）、production_run_id（可空）、handled_by、created_by、posted_by（可空）、posted_at（可空）、purpose、waste_reason（可空）、disposal_note（可空） | document_no 唯一；type 为 RECEIVE/ISSUE/WASTE；status 为 DRAFT/POSTED；入库关联唯一 receipt_id，领用关联制作记录，损耗记录原因和处理方式 |
| stock_document_line | id、document_id、batch_id、quantity | document_id+batch_id 联合唯一；quantity>0；同一单据的重复批次在草稿中合并 |
| stock_movement | id、line_id、quantity_delta、occurred_at | line_id 唯一；入库为正数，领用和损耗为负数；与明细数量、单据类型保持一致 |

库存批次通过 receipt_line → shipment_line → source_lot 获得食材、供应商、产地和日期，避免维护多份来源关系。库存查询以视图展开这些字段，常用外键建立索引。

验收单先确认检查结果，再由库管入账。入账时为合格明细生成库存批次和一张已入账 RECEIVE 单；拒收数量保留在验收记录中。全部拒收时只完成验收入账状态和追溯事件，保留零新增库存的结果。领用与损耗继续采用库存单据草稿确认流程。

### 制作与责任追溯

| 表 | 主要字段 | 关系与约束 |
| --- | --- | --- |
| production_run | id、production_no、product_name、maker_id、planned_at、completed_at（可空）、output_quantity（可空）、status、created_by | production_no 唯一；状态 PLANNED/IN_PROGRESS/COMPLETED；产出单位为个，完成数量为正整数；完成前核对已入账领用单 |
| trace_event | id、event_type、source_lot_id（可空）、shipment_id（可空）、receipt_id（可空）、batch_id（可空）、document_id（可空）、production_run_id（可空）、actor_user_id、responsible_user_id、occurred_at、recorded_at、actor_name_snapshot、responsible_name_snapshot、detail、supersedes_id（可空） | 六个业务对象外键中恰有一个非空；操作人和负责人关联用户；detail 保存处理结果及前后值；更正记录关联原事件 |

trace_event 记录来源确认、运输状态变化、验收确认、入库、领用、损耗、负责人交接及更正。节点之间的业务关系由主表外键建立，时间线汇总对应事件。业务状态修改和事件追加在同一事务中完成。

制作记录代表一批甜品的制作活动，领用单将实际食材用量连接到制作记录。一条制作记录可关联多张领用单；完成后保留产品名称、负责人、时间、产出和全部原料来源。按使用的原料批次计算消耗，按制作编号展示去向。

## 3 关键约束与索引

1. 主键、业务编号唯一约束、外键和数量 CHECK 由数据库实施；日期、角色、跨表数量及状态转换由服务层在事务内检查。
2. 正式单据、来源与验收关系固定。基础资料和账号已有引用时通过停用管理；草稿删除按父子顺序执行。
3. 来源批号按供应商、食材和外部批号联合去重；库存批次按验收明细去重，重复入账取得原结果。
4. 为 source_lot 的食材、供应商、产地、到期日期建索引；为运输、验收、单据明细的关联外键建索引；流水按 line_id 唯一索引。
5. 单据按 type、status、posted_at 查询；追溯事件按各对象 ID 和 occurred_at 查询；负责人待办按对应负责人 ID 和状态查询。
6. source_lot 的已确认来源快照、批次余额以及正式流水通过指定业务服务维护，字段校验在后端统一执行。

## 4 库存与并发事务

### 验收入库

在事务中依次锁定运输单、验收单，确认验收状态与当前库管权限。按运输明细重算已入账实收量，校验本次实收量及合格日期。为每条合格明细建立初始余额为零的库存批次，生成入库单、明细及流水，再更新余额，最后记录验收状态、入账账号与追溯事件。任一步骤失败整单回滚。

运输单锁用于串行处理同一运输单的分次验收，避免并发累计实收超过发货量。验收唯一编号、批次的 receipt_line_id 唯一约束和库存单的 receipt_id 唯一约束共同支持重复请求返回原结果。

### 领用与损耗

领用先锁制作记录，再锁库存单；损耗锁库存单。随后按批次 ID 升序锁定涉及的库存批次，校验日期、单位和余额，统一写入流水、扣减余额、更新单据状态并追加追溯事件。相同批次的并发请求依据最新余额判断。

草稿编辑和确认共用单据锁；领用草稿变更制作归属时先取得对应制作记录锁，再重读单据，关联已变化则重试。完成制作只锁制作记录并检查已入账领用，从而与新增领用串行处理。库存服务统一采用相同锁顺序。

### 数据核对

每个批次满足“当前余额=关联全部流水的变化量之和”。入库原始数量追溯到合格验收量；领用和损耗各有对应正式单据。一次测试运行固定业务日期 D，时间区间采用开始日零点至结束日次日零点的左闭右开范围。

## 5 追溯与统计查询

| 查询入口 | 关联路径 | 输出 |
| --- | --- | --- |
| 来源批号 | source_lot → shipment_line → receipt_line → ingredient_batch | 分次运输与到货、剩余库存、全部去向 |
| 制作编号 | production_run → ISSUE 单 → 单据明细 → ingredient_batch → 来源链 | 各食材批次、使用数量、供应商产地、物流验收和责任人员 |
| 内部批次号 | ingredient_batch → 来源链；ingredient_batch → 单据明细 → 正式单据 | 上游来源、库存变化、制作及损耗记录 |
| 负责人 | 各业务表负责人字段与 trace_event | 负责对象、处理时间、交接及实际操作记录 |

统计以库存批次或已入账单据明细为基础，关联每条明细唯一的来源记录。物流节点和追溯事件采用单独明细查询，保证统计的一条明细只计一次。按食材、供应商、产地、季节快照和日期筛选，数量按食材和单位分组。

库存显示实物总量、可领用量和过期量；领用与损耗按入账时间统计。拒收量与运输短缺单独展示。供应商验收合格率使用合格量/实收量，按食材与单位计算；实收量为零时显示“暂无验收数据”。
