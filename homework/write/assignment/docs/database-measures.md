# 专题学习平台的权限控制、数据完整性与查询性能

学员交卷时，数据库要确认是谁在交卷、按哪一版题判分、这道题的积分是否已经发过。编辑查看月报时，还要区分本专题的正式练习和学员个人的错题复习。第 4 项沿用第 3 项的答卷、版本和积分记录，在它们之上增加了会话身份绑定、编辑草稿入口和资源月报索引。[系统设计与验收用例](./database-design.md)

## 1 权限控制

**业务入口从当前数据库会话取账号。** 管理员把已开通的数据库登录角色与 `account.account_id` 登记在 `login_binding`。角色名是主键，角色 OID 和业务账号各有唯一约束，业务账号引用 `account`。触发器 `bind_login_oid` 从系统目录填写 OID。每次受限请求由 `session_actor` 核对 `SESSION_USER`、角色 OID、`account.role_code` 和 `account.is_active`。因此，连接代表哪名学员，取决于登录映射。业务账号停用后，原会话的下一次请求即受限制。[身份绑定和授权脚本](../sql/05_access.sql)

| 谁在做什么 | 业务入口 | 对应对象与边界 |
| --- | --- | --- |
| 学员建单、暂存、交卷 | `my_open_practice`、`my_save_answer`、`my_submit_practice` | 从会话取学员编号，再以 `practice.attempt_id` 和 `learner_id` 核对归属。业务角色调用这些函数，判分和积分写入由事务入口完成。 |
| 学员看个人答卷、错题和积分 | `my_draft_options`、`my_answer_options`、`my_answer_history`、`my_attempt_result`、`my_practice_history`、`my_wrong_questions`、`my_points`、`my_point_ledger` | 各入口按学员过滤。草稿经 `v_draft_options` 返回题面、选项和当前选择。交卷后，`v_answer_history` 返回本版正确项和解析。积分来自 `resource_award`、`question_award`。 |
| 学员查看进度、上报学习记录 | `my_resource_catalog`、`my_learning_progress`、`my_report_progress` | 目录从 `v_resource_catalog` 返回已发布的文章正文或视频地址。进度查询按本人和专题过滤 `v_learning_progress`，上报只推进本人在 `learning_progress` 中的资源版本记录。 |
| 编辑建专题、改稿、发布 | `editor_create_topic`、`editor_save_topic`、`editor_create_resource`、`editor_resource_draft`、`editor_create_question`、`editor_question_draft`、`editor_replace_options`、`my_publish_resource`、`my_publish_question` | 新专题以当前编辑为负责人。后续编辑从资源或题目追溯到专题，用 `topic.editor_id` 核对归属。保存已有草稿须提交读到的 `draft_rev`。编辑可通过 `editor_topics`、`editor_resources`、`editor_questions` 读回本人所管内容。 |
| 编辑看专题月报 | `my_resource_stats`、`my_question_stats` | 当前编辑编号和专题编号共同限定 `topic`。前者统计期间内首次完成资源的学员数，后者只统计 `practice.mode = 'topic'` 的已交卷作答。两个时段都含起点、止于终点之前。 |

`course_hw4_learner` 和 `course_hw4_editor` 是两组业务权限，分别授予相应入口的执行权。`course_hw4_executor` 持有受控函数和这组入口共用的对象权限。三个组角色均设为 `NOLOGIN`，受控函数将搜索路径固定为 `pg_catalog, course_learning, pg_temp`。普通业务角色通过 `SECURITY DEFINER` 入口完成读写。含口令摘要的 `account`、全量个人视图、积分凭证和接受任意账号编号的内部函数只向相应管理或执行身份开放。[学员和报表入口](../sql/05_access.sql) · [编辑入口](../sql/06_editor.sql)

开通业务账号时，管理员在同一事务中授予角色并登记映射。下例中的 `learner_lin` 是已创建的数据库登录角色，`101` 是已登记且启用的学员编号。应用应使用与该学员绑定的数据库身份建立连接。编辑账号采用相同流程，授予 `course_hw4_editor`。同名登录角色重建后会取得新的 OID，管理员须重新登记绑定。

```sql
BEGIN;
GRANT course_hw4_learner TO learner_lin;
INSERT INTO course_learning.login_binding (login_role, account_id)
VALUES ('learner_lin', 101);
COMMIT;
```

## 2 数据完整性

| 业务规则 | 表、约束或触发器 | 生效时机 |
| --- | --- | --- |
| 每条新资源、新题目都有首版草稿 | `resource` 与 `resource_version(resource_id, rev)`，`question` 与 `question_version(question_id, rev)` | `editor_create_resource`、`editor_create_question` 在一次调用中写稳定编号和第 1 版。版本的时长检查或来源外键失败，两次写入一同回滚。 |
| 多名编辑或多个页面同时改稿时能识别旧稿 | `topic.draft_rev`、`resource_version.draft_rev`、`question_version.draft_rev`，以及 `guard_topic`、`guard_version`、`guard_option` | 保存时核对归属、状态和读到的草稿修订号。另开一版时传 `expected = 0` 和下一版本号。`editor_replace_options` 一次替换本版选项并返回最新修订号，选项触发器可推进多次，发布时使用入口返回的值。 |
| 发布题目时四个选项齐全，且恰有一个正确项 | `question_option` 的三列主键、选项 A 至 D 的检查约束，`guard_question_version`、`guard_option`，部分唯一索引 `uq_resource_current`、`uq_question_current` | 定稿时核对选项数、正确项数及材料版本。每条稳定资源或题目各自最多有一个当前发布版，历史版本保留。 |
| 建单时确定题序和判分版本 | `practice` 的 `UNIQUE (learner_id, create_key)`，`answer_item` 的主键 `(attempt_id, question_id)`、唯一约束 `(attempt_id, position)` 和题版外键 | 同一建单请求重试得到原练习。选项由 `(question_id, question_rev, selected_code)` 确定，题版通过 `(resource_id, resource_rev)` 找回原材料。编辑换版后，旧草稿仍按建单时的题版判分。 |
| 学习进度分版保存，资源积分按稳定编号发放 | `learning_progress` 三列主键，`guard_progress`、`credit_progress`，`resource_award` 主键 `(learner_id, resource_id)` | 上报视频区间时合并与已确认位置衔接的进度。首次完成登记 2 分，凭证指向实际完成的版本。学员随后完成新版，同一资源仍只有一张凭证。 |
| 交卷、判分、发分一起提交 | `guard_practice`、`guard_answer`、`grade_practice`、`guard_question_award`，`question_award` 主键 `(learner_id, question_id)` | 提交先锁学员和练习，再按题版判分。首次答对登记 1 分，凭证外键核对作答明细和学员。重发已完成的提交返回原单，入账失败则恢复交卷前的草稿。 |

[建表与约束](../sql/01_schema.sql) · [状态检查、判分与积分触发器](../sql/02_triggers.sql) · [事务验收](../sql/verify_integrity.sql)

## 3 查询性能

| 查询 | 对应索引或入口 | 查询怎样取数 |
| --- | --- | --- |
| 专题目录和个人续播 | `uq_resource_current`、`learning_progress(learner_id, resource_id, resource_rev)` 主键 | 从已发布资源版取目录，用学员、资源和版本查本人进度。第一次打开也能显示零秒的资源。 |
| 个人错题前 20 条 | `ix_practice_history`、`answer_item(attempt_id, question_id)` 主键、`wrong_questions_for` | 在窗口查询内先取本人已交卷练习，按每道稳定题号的交卷时间、练习号倒序取最近一次，再筛错题。按时间、练习号和题序取前 20 条后才回查题面和解析。这样，最近一次已答对的题会从错题本移出。 |
| 专题逐题月报 | `ix_practice_report` 对应 `practice(topic_id, mode, submitted_at)`，`answer_item` 主键首列为 `attempt_id` | 先按专题、正式练习和月份取卷，再按题汇总。通过题目关联仍保留零作答的题，答题数为 0，错误率为 `NULL`。 |
| 资源首次完成月报 | 新增 `ix_resource_award_by_time`，列为 `resource_award(resource_id, awarded_at)` | 按专题取资源，按资源号和月份查首次完成凭证。原主键 `(learner_id, resource_id)` 继续保证每人对每项资源只得一次分。 |

[报表及原视图](../sql/03_views.sql) · [个人错题查询](../sql/05_access.sql) · [资源月报索引](../sql/07_indexes.sql)

### T10 并发实测

在本地 openGauss-lite 7.0.0 的两个独立测试库中，各预置 1,000 名学员、40 个专题、20,000 份五题答卷、100,000 条已交卷作答和 100,000 张资源积分凭证。每组由 20 个持久连接代表 20 名学员，预热后持续 5 分钟，每个连接每 2 秒发起一轮建单、逐题暂存、交卷、查错题和查两项月报。两组使用相同的样本和请求节奏。测试端直接调用底层业务函数，以数据库往返时间计时。业务身份和受控入口另由权限用例验证。

环境为 WSL2、AMD Ryzen AI 7 H 350、16 个逻辑处理器、15 GiB 内存，数据库采用 A 兼容模式，`shared_buffers` 为 128 MiB，`work_mem` 为 64 MiB，`fsync` 和 `synchronous_commit` 均已开启。

| 操作 | 每组请求数 | 原实现 P95（毫秒） | 改进后 P95（毫秒） | 每组失败数 |
| --- | ---: | ---: | ---: | ---: |
| 建五题练习 | 3,000 | 18.263 | 28.310 | 0 |
| 暂存一道题 | 15,000 | 9.122 | 9.852 | 0 |
| 交卷、判分、发分 | 3,000 | 10.568 | 9.608 | 0 |
| 个人错题前 20 条 | 3,000 | 1,282.897 | 478.257 | 0 |
| 按资源统计月度首次完成 | 3,000 | 22.771 | 26.032 | 0 |
| 按题统计月度作答和错误率 | 3,000 | 6.227 | 41.614 | 0 |

交卷和个人错题均达到 2 秒目标，两项月报均达到 3 秒目标。每组结束后，分别按 `(learner_id, resource_id)` 和 `(learner_id, question_id)` 分组核对，两类重复凭证均为 0。交卷耗时从五题已保存后开始计算。[T10 设计口径](./database-design.md#acceptance) · [样本生成](../sql/bench/fixture.sql) · [并发负载与复现命令](../sql/bench/workload.py)

**个人错题的收益来自提前限定学员。** 对同一快照中的 20 名学员逐列核对，旧查询和新查询返回的内容及顺序一致。其中一名学员有 171 份五题练习，新查询送入窗口的行数由全库 115,100 条降为本人 855 条。该次计划用 `practice_learner_id_create_key_key` 的学员前缀找卷，再用 `answer_item_attempt_id_position_key` 的练习号前缀取题。单次查询主体耗时由 629.731 毫秒降至 1.911 毫秒。混合负载下，错题 P95 降低约 62.7%。[查询与执行计划对照](../sql/bench/compare.py)

**保留资源月报索引。** 单独查询专题 31 的 11 月报表时，10 项资源合计对应 833 笔首次完成。原计划顺序扫描全部 10 万张凭证，再按月份筛到 32,190 行。新计划按资源及月份使用 `ix_resource_award_by_time` 做位图索引扫描。本地单次查询从 8.649 毫秒降至 0.725 毫秒，缓冲区命中数从 746 增至 876。浏览器 CloudShell 连接的 openGauss 5.0.1 在独立事务中对同一批样本复测，得到相同的 833 笔，执行时间从 15.985 毫秒降至 1.530 毫秒。云端这组测量使用事务内刚写入的样本，未单独收集统计信息。

索引占用 3,186,688 字节，约 3.04 MiB。每个测试库另按真实学习入口新增 2,000 笔首次完成，每批提交 50 条，批耗时 P95 从 36.700 毫秒升至 37.580 毫秒。保留这个索引的依据是资源和月份有明确的查找路径，且集中查一个专题时耗时下降。混合负载中两项月报 P95 均有上升，上表记录了这项取舍。[索引定义](../sql/07_indexes.sql) · [写入成本测量](../sql/bench/compare.py)

## 4 迁移与验收记录

**CloudShell 在原课程实例上验证了 7 组用例。** 通过浏览器连接 `course_design_hw3` 的 openGauss 5.0.1，在同一事务内装入本项脚本，再用保存点隔离三套验收数据。事务内查到 13 张业务表、9 个视图、15 个业务触发器和 28 个受控业务入口。

| 验收内容 | 实际结果 |
| --- | --- |
| 原业务流程 | 3 条历史作答中含 1 次错题复习。专题报表只计 2 次正式作答，两次均错。读文章、首次答对、看完视频后积分依次为 2、3、5。 |
| 首版草稿、故障回滚、跨版交卷 | 资源时长检查失败或题版来源外键失败后，稳定对象与版本均回滚。首次答对的交卷在人为中断入账后恢复原选项、修订号和待交状态，恢复入账并连续重提只产生 1 张凭证。旧卷与新卷都选 A，旧卷按第 1 版 A 判对，新卷按第 2 版 B 判错。 |
| 学员甲、学员乙 | 以两个普通学员身份先后调用入口，各自只能读本人草稿、答卷和积分。甲成功读取文章正文，错答后进入错题本，复习答对后移出。直接读口令摘要、写积分或调用传入他人编号的内部入口均被拒绝。 |
| 编辑甲、编辑乙 | 两位编辑的报表只包含本人专题。编辑甲修改乙的专题被拒绝，乙查询甲的资源月报和逐题月报均返回空集。 |
| 停用编辑后再次访问 | 停用编辑甲的业务账号后，沿用原数据库身份请求报表及草稿列表，均返回权限错误 `42501`。 |

云端验收最终回滚。复核时，课程库的业务账号数、临时测试角色数、压测样本模式数均为 0。本次云端日志保存在服务器临时目录 `/tmp/course-measures.xn6ZER`，其中 `release/trial.log` 记录七组检查，`planrun/plan_tx.log` 记录两份执行计划。数据库已恢复为测试前的手动停止状态，26000 端口已释放。本地 openGauss-lite 7.0.0 另行完成了两次提交验证，覆盖从空库安装和从第 3 项数据库升级两条路径。升级前后各有 2 个账号、3 份练习、2 张资源凭证和 1 张答题凭证，合计 5 分，两种安装路径均通过全部 7 组用例。[原业务验收](../sql/04_verify.sql) · [完整性验收](../sql/verify_integrity.sql) · [权限验收](../sql/verify_access.sql)

**运行方式。** 在 `sql` 目录用迁移管理员执行。空库使用 `install.sql`，已装第 3 项的数据库一次性执行 `upgrade_measures.sql`，两条路径都在一个事务中安装。随后执行 `verify.sql`。以下命令使用环境变量 `PGDATABASE`、`PGPORT` 选择数据库和端口。权限验收使用服务器上的 Python 3 为四个测试身份生成临时口令，样本数据、绑定和测试角色随验收事务回滚。三个业务组角色在实例内跨库共享。脚本仅复用带有本项目标记、没有成员关系及额外管理或 ANY 权限的同名组。遇到其他已有配置时整笔迁移回滚，供管理员核对。

```bash
# 空库安装
gsql -X -d "$PGDATABASE" -p "$PGPORT" -f install.sql
# 已有第 3 项的数据库升级
gsql -X -d "$PGDATABASE" -p "$PGPORT" -f upgrade_measures.sql
# 两种安装路径共用的验收
gsql -X -d "$PGDATABASE" -p "$PGPORT" -f verify.sql
```

[完整安装](../sql/install.sql) · [第 3 项升级](../sql/upgrade_measures.sql) · [验收入口](../sql/verify.sql)
