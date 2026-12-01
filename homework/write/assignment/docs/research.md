# 专题学习平台的数据库技术调研与选型

学员在手机上交卷，网络中断后又按了一次提交。第一次交卷生效了吗？系统按哪一版答案判分？这道题的 1 分记在哪张练习单上？我们选择 **openGauss 7.0.0 LTS 轻量版**，在一个实例内保存已发布的内容版本、作答和积分凭证。系统的实体、事务边界和验收案例见[需求分析与数据库设计](./database-design.md)。

资料核对日期为 **2026 年 11 月 29 日**。调研覆盖 24 个数据库项目。每项从数据组织、访问方式和平台中的具体用法展开，并附上产品手册、版本说明或原始论文。

## 1 先看平台需要处理的四种访问

| 场景 | 实际要读写什么 | 影响选型的条件 |
| --- | --- | --- |
| 发布一套题，过几天修正解析 | 编辑发布题面、四个选项和对应的材料版本。旧练习仍要读到交卷当天的内容 | 能表达稳定题号、不可变版本与跨记录引用 |
| 两台设备续播同一段视频 | 两次上报落在同一名学员、同一资源版本上，只把可连续覆盖的播放终点计入进度 | 按组合键定位一条进度，合并并发写入 |
| 交卷、复习与发放积分 | 一次交卷写入整单判定和本次新增的积分。两张练习单可能同时答对同一题 | 多记录原子提交、唯一业务键、提交后按原单重查 |
| 查个人错题和编辑报表 | 个人页取每题最近一次交卷。编辑按专题汇总，每题分别计算答错次数和作答次数 | 能按人、题和时间筛选、关联、分组。需要扩大统计范围时能重算 |

**数据模型、部署方式和负载是三个不同的比较维度。** 层次模型沿父子路径找记录，网状模型沿命名的集合联系找记录，关系模型按键和条件组合记录。对象数据库保存对象身份与引用，类型数据库把实体类型、关系角色和继承写入模式。文档、键值、宽列和属性图各有自己的访问单位。集中式、分布式描述数据部署在哪里，事务、分析、时序和相似度检索描述系统擅长回答的问题。一个产品可以同时具有其中几种特征。Codd 在 1970 年提出关系模型时讨论的数据独立性，正好解释了为什么同一批作答能从学员和专题两个方向查询。[Codd 的关系模型原文](https://research.ibm.com/publications/a-relational-model-of-data-for-large-shared-data-banks)

## 2 类型、层次与网状数据库

### TypeDB

TypeDB 把实体、关系和属性作为一等建模对象。关系中的参与者各自扮演角色，子类型可以继承上层类型的约定。3.0 版重写了内核，并推出新版 TypeQL。若要描述“某题考查一个概念，该概念又以另一概念为先修条件”，可以在模式里直接规定什么类型能扮演哪种角色。本平台当前回看材料只需从题目版本定位一个资源版本。TypeDB 的优势更适合后续围绕概念和先修关系开展的推理。[TypeQL 数据和查询模型](https://typedb.com/docs/typeql-reference/data-model/) · [TypeDB 3.0 发布说明](https://typedb.com/blog/typedb-3-0-is-now-live/)

### IBM IMS Database Manager

IMS DB 的层次结构以根段和子段组织记录，应用可用 DL/I 沿既定路径访问。把专题作为根、材料作为子段，顺序读取整个专题很自然。换成“查某学员在各专题的错题”，查询起点从专题变成学员，设计时就要考虑另一条访问路径。IMS 的目录还可承载给 SQL/JDBC 使用的元数据，体现了成熟层次系统与现代访问接口的衔接。[IBM 对 IMS 数据库管理器的说明](https://www.ibm.com/docs/en/zos-basic-skills?topic=product-ims-database-manager) · [IBM Redbooks 对段层次与目录的说明](https://www.redbooks.ibm.com/redbooks/pdfs/sg248446.pdf)

### Broadcom IDMS

IDMS 的网状模式由记录类型和集合组成，一个集合用属主和成员表示一条已命名的联系。同一条作答作为成员，可以分别接入“某学员的作答”和“某题的作答”两组联系，程序据此导航。Broadcom 的文档还区分原生网状模式、SQL 模式以及把网状记录暴露为 SQL 表的模式。对固定路径，这种建模很直接。课程平台还要按日期、专题、练习方式临时组合统计条件，因此我们把这些维度交给关系查询。[IDMS 的三种模式](https://knowledge.broadcom.com/external/article?articleId=210835) · [属主与成员的维护](https://knowledge.broadcom.com/external/article/209155)

## 3 集中式关系数据库与对象关系数据库

### openGauss

openGauss 的表、事务和约束可以把练习单、作答明细与积分凭证关联起来。2026 年 9 月发布的 7.0.0 LTS 轻量版保留 gsql、备份恢复工具和事务能力，并支持按唯一键冲突处理写入。这样，答对同一道题的两张单都能保存，只有第一次成功写入“学员＋稳定题号”凭证的事务产生积分。课程的 5.0 手册和实验脚本提供了连接、建表、聚合与备份的操作基础，交付时以 7.0.0 轻量版的语法和行为为准。[7.0.0 轻量版发行说明](https://docs.opengauss.org/zh/docs/7.0.0-lite/release_notes/release_notes.html) · [课程实验一脚本](../../../../expirement/ans/exp1/exp1.sql)

### 达梦 DM8

DM8 以物理记录和回滚记录实现行级多版本，当前数据页保存最新值，读事务可按隔离级别找到可见版本。编辑汇总错题时，学员仍可以提交新答卷。达梦还提供 DMMPP，让不同节点并行处理分布在各节点上的分析数据。DM8 作为国产集中式候选能够表达本项目的事务与报表，实际采用时需要另外准备达梦实例、连接工具和相应的约束验证。[DM8 事务管理](https://eco.dameng.com/document/dm/zh-cn/pm/management-affairs.html) · [DMMPP 架构](https://eco.dameng.com/document/dm/zh-cn/pm/dm8-mpp-overview.html)

### PostgreSQL

PostgreSQL 是对象关系数据库，可以在关系表、外键和事务之上扩展数据类型、函数与索引方法。本平台可用组合唯一键保存发分资格，用窗口排序取每名学员每道题的最新作答。2026 年 11 月发布的 PostgreSQL 19 增加了允许并发读写的表重整，并改进了异步 I/O 工作进程的管理。对于持续增长的作答表，这使后台维护与正常交卷可以并行。它是本项目最接近的备选。[项目对对象关系模型的说明](https://www.postgresql.org/docs/current/intro-whatis.html) · [PostgreSQL 19 发布说明](https://www.postgresql.org/about/news/postgresql-19-released-3449/)

### MySQL

InnoDB 使用行级锁和多版本一致性读。按学员划分写入后，学员交卷与编辑读取已提交的结果可以同时进行。MySQL 9.7.0 又扩展了社区版 JSON 对偶视图的写入能力，应用可以按文档组织输入，底层仍保存关系数据。若选择 MySQL，核心设计仍是将答卷和积分放在一个事务中，另外验证其唯一键冲突处理和并发读写语义。题面的 JSON 接口可按应用需要采用。[InnoDB 事务模型](https://dev.mysql.com/doc/refman/9.7/en/innodb-transaction-model.html) · [MySQL 9.7.0 改动](https://dev.mysql.com/doc/relnotes/mysql/9.7/en/news-9-7-0.html)

### Oracle AI Database

Oracle 在关系库中提供对象类型、对象表、对象标识和 REF 引用。26ai 的 JSON 关系对偶视图还可以把多张关系表中的同一组数据呈现为 JSON 文档。编辑端因此可以一次处理题面和选项，统计端继续按题号汇总。这里的“对象关系”指对象能力与关系表共存。课程平台的题目、选项和历史版本结构明确，用普通关系表也能完整表达，采用 Oracle 的依据应是已有部署或明确的对象接口需求。[Oracle 对象关系模型](https://docs.oracle.com/en/database/oracle/oracle-database/26/adobj/key-features-object-relational-model.html) · [26ai JSON 关系对偶视图](https://docs.oracle.com/en/database/oracle/oracle-database/26/sqlrf/create-json-relational-duality-view.html)

### Microsoft SQL Server

SQL Server 的关系约束和事务适合把整份答卷作为一次提交。2025 版（17.x）的优化锁定可降低锁内存占用与阻塞，实际收益与数据库配置及工作负载有关。它解决的是很多请求同时写入时的执行成本。“同一学员首次答对一题记一分”仍应由唯一键表达。如果教学环境已有 SQL Server，这套模型可以保留，事务冲突和查询计划则需在该实例上单独验证。[SQL Server 2025 新特性](https://learn.microsoft.com/en-us/sql/sql-server/what-s-new-in-sql-server-2025?view=sql-server-ver17) · [优化锁定的条件与行为](https://learn.microsoft.com/en-us/sql/relational-databases/performance/optimized-locking?view=sql-server-ver17)

### SQLite

SQLite 把数据库嵌入应用进程。WAL 模式允许读者与写者并行，同一数据库文件在同一时刻由一个写者写入。自 3.37.0 起，STRICT 表提供了更严格的列类型检查。它适合手机离线保存尚待上传的草稿，也适合演示一名学员的学习过程。多个学员同时向中心服务交卷时，共享数据库文件的写入需要排队，因此服务端选择带并发事务管理的独立实例。[SQLite WAL 工作方式](https://www.sqlite.org/wal.html) · [STRICT 表](https://www.sqlite.org/stricttables.html)

## 4 分布式关系数据库

### OceanBase

OceanBase 把 SQL 与分布式存储、复制和事务协调结合。4.x 将一组分区组织到日志流，同一日志流可以在本地组织提交，跨日志流的事务需要协调参与者。如果学校按校区划分数据，学员的练习单与积分怎样分布就直接影响一次交卷的协调范围。这个问题在单实例课程设计中可以用一个本地事务解决。扩展到多校区时，OceanBase 提供了按数据位置重新评估事务代价的方案。[OceanBase 项目说明](https://github.com/oceanbase/oceanbase) · [日志流与事务提交的架构演进](https://en.oceanbase.com/blog/27656861696)

### TiDB

TiDB 将 SQL 计算与存储分开，TiKV 承接行式事务数据，TiFlash 以列式副本支持分析，PD 负责集群调度等工作。8.5.0 是长期支持版。从平台看，交卷会写入少量明细，而学期报表会扫描许多学员的题号和判定结果，行列两套读写路径正好对应这两类工作。课程版先从同一实例按专题聚合。若长期出现全站扫描与在线交卷争用资源，再用相同数据比较 TiDB 的调度和副本成本。[TiDB 整体架构](https://docs.pingcap.com/zh/tidb/stable/tidb-architecture/) · [8.5 LTS 发行说明](https://docs.pingcap.com/tidb/stable/release-8.5.0/)

### Google Cloud Spanner

2012 年的 Spanner 论文讨论了跨地域同步复制与事务。当前产品在默认的可串行化隔离下结合 TrueTime 与多版本控制，提供外部一致性。一次记分已经向学员返回成功，随后开始的强一致性读就能看到这次提交。跨地区共用一套积分账本时，这种保证有意义。在单个教学实例里，引入跨区部署还要承担副本放置、写入延迟和云服务成本。[Spanner 原始论文](https://research.google/pubs/spanner-googles-globally-distributed-database/) · [TrueTime 与外部一致性](https://docs.cloud.google.com/spanner/docs/true-time-external-consistency)

## 5 对象数据库

### ObjectDB

ObjectDB 直接持久化 Java 实体及其对象关系，支持 JPA、JDO 和对象查询。2.9.2 加入 Jakarta Persistence 包名的支持。把一份练习建成对象，沿引用访问五条作答，再读取各自的题面，符合 Java 应用的对象结构。跨学员统计也可以写 JPQL 聚合，但团队要围绕该对象持久化接口开发和调试。课程要求继续编写表、视图等 SQL，关系库更容易把本阶段模型接到后续作业。[ObjectDB 的持久化与查询接口](https://www.objectdb.com/database/faq) · [ObjectDB 2.9.2 版本记录](https://www.objectdb.com/download/2.9.2)

### ZODB

ZODB 保存 Python 对象组成的图，应用从根对象沿引用读取持久对象。每个连接在事务中看到一个一致的视图。两个连接同时修改同一个普通持久对象时，提交可能出现冲突，应用要按事务重试。若把全班积分都放在一个共享对象里，不同学员也会争用同一对象。将积分拆为每位学员的凭证可缩小冲突范围，而按专题检索错题还需另行组织索引。它说明了对象粒度如何直接影响并发行为。[ZODB 项目文档](https://zodb.org/en/latest/) · [事务、并发与冲突](https://zodb.org/en/latest/guide/transactions-and-threading.html)

## 6 文档、键值与宽列数据库

### MongoDB

MongoDB 可以把题干、四个选项及解析嵌入同一份 BSON 文档。一次读取便能得到完整题面，单文档更新具有原子性。发布新版时保留旧文档，练习引用实际版本即可还原历史。交卷涉及练习单和跨练习共享的发分资格，数据分开存放后就要使用副本集或分片集群提供的多文档事务，并建立业务唯一索引。对本项目，内容适合嵌套，计分仍要专门设计事务边界。[嵌入式文档建模](https://www.mongodb.com/docs/manual/data-modeling/embedding/) · [多文档事务](https://www.mongodb.com/docs/manual/core/transactions/)

### Redis

Redis 以键定位内存中的数据结构。有序集合把成员与分数关联起来，能高效取得名次和区间。RDB 快照与 AOF 日志提供不同的持久化和恢复方式。若平台增设积分榜，可从已入账的积分凭证生成排名，在缓存失效后重新构建。学员问“这 3 分从哪来”时，仍应顺着主库的两笔凭证查到那篇文章和那张答卷。当前个人积分页面直接汇总主库即可。[Redis 有序集合](https://redis.io/docs/latest/develop/data-types/sorted-sets/) · [持久化方式](https://redis.io/docs/latest/operate/oss_and_stack/management/persistence/)

### Apache Cassandra

Cassandra 先按查询设计分区键和聚簇列。例如，把学员和月份作为分区条件，再按交卷时间排列，可顺序读取某人当月的练习记录。编辑反过来按某题查看全体学员，通常需要为这条路径另建数据组织。5.0 的存储附着索引（SAI）扩大了对非主键列的检索能力。按访问方式组织数据适合大规模事件记录，本平台的同一批事实还要参与多种关联和汇总，关系表更便于复用。[Cassandra 的查询驱动建模](https://cassandra.apache.org/doc/latest/cassandra/developing/data-modeling/intro.html) · [5.0 与 SAI](https://cassandra.apache.org/_/blog/Apache-Cassandra-5.0-Announcement.html)

### Google Cloud Bigtable

2006 年的 Bigtable 论文把数据模型描述为按行键排序的稀疏映射，列族和时间戳给同一行内的数据再分层。当前服务的模式设计仍从行键和扫描范围入手，事务以单行为边界。若把“学员、资源、日期”编进行键，就容易读取连续一段时间的学习事件。换成“某题在全站的错误率”，则要准备另一条访问路径。原始论文和当代手册共同说明了宽列模型为什么适合固定范围扫描。[Bigtable 原始论文](https://research.google/pubs/bigtable-a-distributed-storage-system-for-structured-data/) · [Bigtable 行键与模式设计](https://docs.cloud.google.com/bigtable/docs/schema-design)

## 7 图、时序、分析与向量数据库

### Neo4j

Neo4j 用节点和有方向、有类型的关系保存属性图，Cypher 可以用路径模式描述多跳查询。若一道题涉及“榫卯”，还要沿先修知识点找回多篇材料，遍历的层数随问题变化，图模型能直接表达这个过程。目前每道题关联一个明确的材料版本，只需一次外键定位。等到课程确实维护知识点之间的边，再评估图数据库对多跳查询的收益。[Neo4j 属性图模型](https://neo4j.com/docs/getting-started/appendix/graphdb-concepts/) · [Cypher 可变长度路径](https://neo4j.com/docs/cypher-manual/current/patterns/reference/variable-length-paths/)

### NebulaGraph

NebulaGraph 在一个图空间内用 VID 标识顶点，边记录起点与终点。3.8 文档给出了按 VID 分片、管理入边与出边的存储设计。从已知题号起步，沿“考查”“先修”“对应材料”等边可以找到间接关联的学习资源。图规模扩大后，分片位置和遍历深度都会影响读写开销。若采用这一方案，适合把稳定的题号、资源号投影到知识图，学习成绩继续按原练习单核对。[VID 与图空间](https://docs.nebula-graph.com.cn/3.8.0/1.introduction/3.vid/) · [NebulaGraph 3.8 存储服务](https://docs.nebula-graph.com.cn/3.8.0/1.introduction/3.nebula-graph-architecture/4.storage-service/)

### Apache IoTDB

IoTDB 围绕按时间写入、按时间范围读取的序列组织数据。2.0.3 正式发布树形和表两种模型。表模型区分时间、标签、属性与测量字段。若研究视频卡顿，可以按设备或会话连续记录播放事件，再按时段汇总。课程平台的续播只需要某个资源版本已确认的最远秒数和首次完成时间。逐秒事件和可恢复进度的保存粒度不同，应由实际的分析需求决定是否另建时序库。[IoTDB 表模型](https://iotdb.apache.org/UserGuide/latest-Table/Background-knowledge/Data-Model-and-Terminology_apache.html) · [树表双模型发布记录](https://iotdb.apache.org/UserGuide/latest-Table/IoTDB-Introduction/Release-history_apache.html)

### ClickHouse

ClickHouse 的 MergeTree 系列按排序键组织数据片段，列式读取适合对大量作答只扫描题号、判定和时间等少数列。增量物化视图可以在数据块写入时把聚合结果送入目标表。如果编辑需要跨学期比较几万道题的错误率，可把已提交明细同步过去，并为重放、更正和重算约定同一口径。当前按一个专题查报表，直接读取主库更容易逐条核对分子、分母。[MergeTree 表引擎](https://clickhouse.com/docs/reference/engines/table-engines/mergetree-family/mergetree) · [增量物化视图](https://clickhouse.com/docs/concepts/features/materialized-views/incremental-materialized-view)

### Milvus

Milvus 用向量相似度查找邻近内容。2.5 的全文检索支持 BM25，并可与稠密向量检索组合。学员用自己的话描述一个不懂的概念时，语义检索可以召回措辞不同的材料，关键词检索可以保住专有名词的匹配。错题页的“回看出处”已有明确的资源版本，应直接跳到出题依据。将来增设“更多相关材料”时，再用一道题的人工相关材料清单检验召回质量。[Milvus 全文与混合检索](https://milvus.io/docs/v2.5.x/full-text-search.md)

## 8 这些进展怎样影响选型

国内项目覆盖了不同的工程路线。openGauss 与达梦可围绕一套事务库组织业务，TiDB 把行存与列式副本分别用于交易和分析，OceanBase 把跨分区提交的代价落到日志流与副本协调上，NebulaGraph 则围绕图遍历组织分片。国外关系系统也在吸收其他模型的能力，例如 PostgreSQL 扩展类型、Oracle 和 MySQL 提供 JSON 文档接口。另一方面，ObjectDB、ZODB、Neo4j 和 Milvus 分别保留了对象身份、图遍历与相似度检索的专长。对本平台，决定主库的是**交卷时哪些事实必须一起生效**，决定是否引入第二套存储的是**哪种查询已经出现独立的性能或建模需求**。

| 候选 | 交卷与唯一发分 | 历史题面与报表 | 课程版需要承担的工作 | 判断 |
| --- | --- | --- | --- | --- |
| openGauss 7.0.0 LTS 轻量版 | 一个本地事务、两类凭证的组合主键 | 复合外键指向题版，按明细分组 | 沿用课程工具，在 7.0.0 复核约束和并发行为 | **首选** |
| PostgreSQL / MySQL / DM8 | 都能用本地事务和唯一约束表达 | 关系连接、聚合可覆盖主要查询 | 增配实例，分别验证锁、冲突处理、驱动和备份流程 | 环境变化时的关系库备选 |
| OceanBase / TiDB / Spanner | 能跨节点协调事务 | 可按分区、多副本或行列副本分担负载 | 选择数据位置与副本布局，验证跨节点提交及运维成本 | 多校区或大规模统计时复评 |
| MongoDB / 对象数据库 | 单个题面或练习对象容易整体保存 | 跨练习发分和跨学员统计需另行设计数据边界和索引 | 另建查询、约束及课程 SQL 实验环境 | 可用于独立的内容系统 |
| Redis / ClickHouse / 图库 / 向量库 / 时序库 | 分别擅长排名、汇总、遍历、召回或事件序列 | 可从主库事实或外部事件建立专用数据集 | 每多一份数据，都要处理同步、重放和重建 | 按具体需求增设 |

一段视频在数据库里有两种不同意义。资源版本表保存可稳定访问的文件地址、时长和发布信息，媒体文件服务保存视频字节。这里的文件或对象存储按地址取文件。ObjectDB 和 ZODB 所说的对象数据库保存的是具有身份、引用和事务语义的程序对象。应用只需保存地址，就能把清晰的视频文件边界和可追溯的学习记录结合起来。

## 9 怎样验证这项决定

1. **验证原子性。** 准备只有一道题的练习，在判定写入后、积分写入前让事务回滚。再查练习和答题凭证，预期分别是“答题中”和零条新增凭证。重提后再一起生效。
2. **验证唯一性。** 同一学员从两张练习单同时答对同一题，两张单各自保留成绩。按学员与稳定题号查询应只有一条 1 分凭证，能反查其中一张单。
3. **验证可复现性。** 发布新版材料、修改解析，再打开旧练习。应能还原原题干、选项、答案、解析和当时引用的学习材料。同一批数据分别从原始明细和编辑报表计算错误率，两者应一致。
4. **验证性能是否值得拆库。** 用相同样本分别运行交卷、个人错题和专题报表，再让它们并发运行，记录实例配置、数据规模、各操作的第 95 百分位响应时间与执行计划。先定位实际争用，再决定是否需要独立分析副本。工作负载与验收目标见[设计文档](./database-design.md)。

课程现有的权限与备份实验可用于核对所选版本的账号权限与恢复流程。[课程实验二脚本](../../../../expirement/ans/exp2/exp2.sql) · [课程备份与恢复脚本](../../../../expirement/ans/exp2/backup_restore.sh)
