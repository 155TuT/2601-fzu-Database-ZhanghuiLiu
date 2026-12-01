# 专题学习平台需求分析与数据库设计

课程以“学习强国”类应用为题。我们把阅读、看视频、练习和积分放进同一个专题。学员做错一道题后，可以从解析打开出题时用过的文章或视频，复习后再答一次。编辑修改题面后，学员仍能查到上次选了什么、当时为什么这样判分。为此，系统分别保存**学习内容的版本、每一次作答、每一笔发分凭证**。错题本、个人总分和专题报表都从这些记录计算。主库采用单节点 openGauss 7.0.0 LTS 轻量版，选型依据见[数据库技术调研](./research.md)。

[用户与需求](#req) · [用例规约](#usecases) · [组件与行为模型](#behavior) · [概念与逻辑模型](#data) · [查询口径](#queries) · [验收与追踪](#acceptance)

<a id="req"></a>

## 1 用户、范围与需求

学习以专题为单位。一项资源是一篇图文或一段视频，一道单选题有一份可回看的材料依据。平台服务学员和专题编辑两类用户。课程演示使用预置账号，每个账号承担一类角色。编辑负责自己的专题，学员管理自己的学习记录。媒体文件服务负责存取视频文件，业务库保存版本地址、时长与学习事实。

本文用“题目”指一道稳定的学习任务，用“题目版本”指学员当次看到的题干、选项、答案与解析。改写措辞、补充解析可以沿用题号。考查目标或正确结论发生实质变化时，编辑创建新题号。积分按稳定题号计算，判分按实际题版执行。

| 需求 | 使用者与操作 | 可观察的结果 | 验收案例 |
| --- | --- | --- | --- |
| F01 登录与权限 | 学员或编辑用预置账号进入工作区 | 会话确定本人身份。学员读取本人答卷和积分，编辑维护并汇总本人负责的专题 | T01 |
| F02 发布与修订 | 编辑创建专题，为资源编写图文或指定视频，为其编写单选题 | 草稿可修改。发布时检查内容及依赖，一次切换当前版本。历史练习仍可打开原版 | T02、T08 |
| F03 学习与续播 | 学员进入已发布专题，在图文点“读完本文”，或继续观看视频 | 平台记下该版本的进度与首次完成时间。视频续播定位到服务端已确认的最远位置 | T03、T08 |
| F04 组卷与暂存 | 学员开始专题练习，选择或改选答案，离开后重新进入 | 每单固定一至五道题的版本和顺序。恢复时呈现上次成功保存的选择，较旧草稿得到刷新提示 | T04、T10 |
| F05 交卷与判分 | 学员交齐本单答案 | 一次提交生成逐题正误、成绩、解析和本单新得积分。响应中断后可用原练习号取回同一结果 | T05、T06、T07、T10 |
| F06 错题、复习与历史 | 学员查看错题、回看出题依据，再做一次单题复习 | 错题本按本人对每个稳定题号的最近一次交卷更新。个人历史保留每一单及其原题版 | T07、T08、T10 |
| F07 积分核对 | 学员查看总分并打开一笔明细 | 首次学完一项资源得 2 分，首次答对一道题得 1 分。每笔都能回到首次产生积分的进度或作答 | T03、T06、T07、T08 |
| F08 专题统计 | 编辑指定负责的专题和时间区间 | 按资源查看首次完成人数，按题查看专题练习的作答数、答错数和错误率，零次作答独立显示 | T01、T07、T09、T10 |

### 用例图

学员和专题编辑继承“平台用户”的登录用例。交卷包含判分和积分核算两个步骤，核算结果可以是零分。学员还可以查看历史解析、打开出题所用的材料，或从错题本发起单题复习。

![图 1　用例图](./figures/use-cases.svg)

<details>
<summary>图 1 的可编辑 PlantUML 源码</summary>

```plantuml
@startuml use-cases
skinparam defaultFontName Microsoft YaHei
skinparam defaultFontSize 15
skinparam shadowing false
skinparam backgroundColor white
skinparam arrowColor #405564
skinparam DefaultTextAlignment center
skinparam roundcorner 6
left to right direction
actor "平台用户" as User
actor "学员" as L
actor "专题编辑" as E
L -up-|> User
E -up-|> User
rectangle "专题学习平台" {
  usecase "UC01 登录工作区" as Login
  usecase "UC02 发布专题与版本" as Publish
  usecase "UC03 学习资源与续播" as Learn
  usecase "UC04 组卷与暂存" as Draft
  usecase "UC05 交卷并查看成绩" as Submit
  usecase "UC06 查阅错题与历史" as Review
  usecase "UC07 核对个人积分" as Points
  usecase "UC08 查看专题统计" as Stats
  usecase "按固定题版判分" as Grade
  usecase "核算本次积分" as Credit
}
User -- Login
L -- Learn
L -- Draft
L -- Submit
L -- Review
L -- Points
E -- Publish
E -- Stats
Submit ..> Grade : <<include>>
Submit ..> Credit : <<include>>
@enduml
```

</details>

<a id="usecases"></a>

## 2 核心用例规约

| 用例 | 触发与前置条件 | 主成功场景 | 分支与后置条件 |
| --- | --- | --- | --- |
| UC01 登录工作区 | 学员或编辑已取得启用的课程账号 | 提交登录名和口令，身份校验通过后建立会话，按角色打开学习首页或专题管理页 | 登录信息有误或账号已停用时，页面提示重新核对账号。后续请求从会话取得账号身份 |
| UC02 发布专题与版本 | 编辑进入本人负责的专题，提交专题、资源或题目的草稿 | 专题填写名称后发布。图文查正文，视频查地址和时长。发题时核对来源版本、题干、解析、A 至 D 四个选项及唯一正确项，再锁定对象，归档旧版、发布新版 | 缺选项或答案冲突时返回具体字段，保留草稿。其他编辑动作已切换来源版本时，要求重新选择来源 |
| UC03 视频续学 | 学员打开有权访问的视频版本 | 服务返回时长和已确认秒数。播放器上报连续播放区间，服务合并覆盖到当前位置的区间。到达总时长后记录首次完成并核算资源积分 | 较早或重复区间返回现有位置。区间起点晚于已确认位置时返回缺口起点，播放器可补报。图文通过“读完本文”完成 |
| UC04 组卷与暂存 | 学员在已发布专题开始练习，客户端为这次建单生成请求标识 | 从当前可用题版中，按本人对稳定题号的已交卷专题作答次数升序取题，同次数按题号升序。建单并生成明细，随后按草稿修订号保存选择 | 有一至四道题时全部选入，零道时显示“暂无练习题”。相同建单标识和参数返回原单。两个终端同时改选时，后到的旧修订号得到现有草稿 |
| UC05 交卷并查看结果 | 学员打开本人的练习单，已为每题保存一个属于该题版的选项 | 提交练习号和草稿修订号，服务读取已保存答案，按固定题版判分，在同一事务写入本单结果、交卷时间和新增积分凭证 | 漏答时返回题序。首次提交成功后，原请求重发直接返回该单结果。事务回滚时可继续使用原草稿 |
| UC06 错题复习 | 学员从错题本打开一道最近答错的题 | 系统展示当次所选项、正确项和解析，提供原资源版本入口。学员发起复习时按原题版建一张单题练习 | 发起前另一设备已答对该题时，刷新错题状态。已经创建的复习单仍按其中固定的题版完成。新一次交卷决定今后的待复习状态 |
| UC07 核对个人积分 | 学员打开个人积分页，按时间查看入账明细 | 平台分别汇总学习与答题凭证。点开学习凭证显示最先完成的资源版本，点开答题凭证显示首次答对的练习和题目 | 尚无凭证时总分为零。重复学完或再次答对后，可以在历史中查看本次记录 |
| UC08 查看专题统计 | 编辑选择本人负责的专题和一个起止时段 | 按资源列出首次完成人数，按题列出专题作答数、答错数和错误率 | 只有复习作答的题显示“暂无作答”。时段取左闭右开，相邻两期按次数相加可核对总量 |

### 发布活动与内容版本

专题、资源版本和题目版本各有自己的发布状态。一个已发布的专题可以先展示文章，再陆续配题。编辑创建资源或题目时一并建立第一版草稿。每个稳定对象最多有一个已发布版本，版本号在同一对象内递增。专题发布后，目录才展示它的已发布资源。已发布版本的正文、视频地址、题面及选项固定，修订写入新草稿。

![图 2　活动图](./figures/publish-activity.svg)

<details>
<summary>图 2 的可编辑 PlantUML 源码</summary>

```plantuml
@startuml publish-activity
skinparam defaultFontName Microsoft YaHei
skinparam defaultFontSize 15
skinparam shadowing false
skinparam backgroundColor white
skinparam arrowColor #405564
skinparam DefaultTextAlignment center
skinparam roundcorner 6
|专题编辑|
start
:选择负责的专题，\n提交草稿及修订号;
|内容服务|
if (归属和修订号有效？) then (是)
else (需处理)
  :返回权限或版本提示;
  stop
endif
if (发布对象？) then (资源)
  :核对正文或视频\n地址与时长;
else (题目)
  :核对来源、四个选项、\n唯一正确项及解析;
endif
if (草稿齐备？) then (是)
else (需补全)
  :列出需补全的字段;
  stop
endif
:开始事务，依次锁定专题、\n资源及涉及的题目;
if (来源与修订号仍有效？) then (是)
  :旧版归档，新版发布，\n提交事务;
else (已有变化)
  :回滚，返回当前版本;
  stop
endif
|专题编辑|
:查看实际发布版本;
stop
@enduml
```

</details>

资源换版后，绑定旧资源版本的题会退出新专题练习的候选范围。编辑核对新版材料后，可以给同一稳定题号发布新题版。组卷时，一条候选查询在同一快照内读取当前题版与历史作答次数。建单保留当时选中的题版和来源，随后发生的发布也能与待交卷的旧单并存。专题归档时从普通目录移出，已有学习记录仍能按权限查看。

<a id="behavior"></a>

## 3 组件、职责与业务行为

### 组件图

学员端和编辑端共用一个应用服务。入口从会话获取账号，再按对象归属检查访问权限。发布模块管理内容版本，进度和练习模块分别承担学习完成、交卷两种写入，积分模块在调用者的同一数据库事务中登记凭证。查询模块直接读取已提交的业务记录。媒体文件服务提供按版本保存的文件地址，更换视频时生成新地址。

![图 3　组件图](./figures/components.svg)

<details>
<summary>图 3 的可编辑 PlantUML 源码</summary>

```plantuml
@startuml components
skinparam defaultFontName Microsoft YaHei
skinparam defaultFontSize 15
skinparam shadowing false
skinparam backgroundColor white
skinparam arrowColor #405564
skinparam DefaultTextAlignment center
skinparam roundcorner 6
top to bottom direction
skinparam componentStyle uml2
component "学员端" as Learner
component "编辑端" as Editor
package "应用服务（一个部署单元）" {
  component "请求入口\n身份与权限" as Gate
  component "内容发布" as Content
  component "学习进度" as Progress
  component "专题练习" as Practice
  component "记录与统计查询" as Query
  component "积分凭证" as Award
}
database "openGauss\n单节点事务库" as DB
component "媒体文件服务" as Media
Learner --> Gate
Editor --> Gate
Gate --> Content
Gate --> Progress
Gate --> Practice
Gate --> Query
Progress --> Award
Practice --> Award
Content --> DB
Progress --> DB
Practice --> DB
Award --> DB
Query --> DB
Learner ..> Media : 按版本地址播放
Editor ..> Media : 上传视频
@enduml
```

</details>

### 交卷领域类图

练习单负责维护题序、草稿修订号和提交状态。作答明细属于该单，并持有实际题版的引用。题目版本提供判分依据，积分凭证记录哪一条作答首次满足得分条件。组合菱形所在的一端拥有组成对象。题目选项在草稿阶段为零至四项，发布时恰好四项。

![图 4　领域类图](./figures/domain-classes.svg)

<details>
<summary>图 4 的可编辑 PlantUML 源码</summary>

```plantuml
@startuml domain-classes
skinparam defaultFontName Microsoft YaHei
skinparam defaultFontSize 15
skinparam shadowing false
skinparam backgroundColor white
skinparam arrowColor #405564
skinparam DefaultTextAlignment center
skinparam roundcorner 6
hide circle
skinparam classAttributeIconSize 0
left to right direction
class "学员账号" as User {
  学员编号
}
class "练习单" as Attempt {
  练习编号
  草稿修订号
  保存选择()
  交卷()
}
class "作答明细" as Item {
  题序
  所选项
  判定结果
  按题版判定()
}
class "题目版本" as QV {
  稳定题号
  版本号
  解析
  取得正确项()
}
class "题目选项" as Opt {
  选项号
  选项文字
  正确标记
}
class "答题积分凭证" as AW {
  学员编号
  稳定题号
  入账时间
}
User "1" -- "0..*" Attempt : 发起
Attempt "1" *-- "1..5" Item : 拥有
Item "0..*" --> "1" QV : 固定题版
QV "1" *-- "0..4" Opt : 组成题面
Item "1" <-- "0..1" AW : 指向得分作答
User "1" -- "0..*" AW : 获得
@enduml
```

</details>

### 交卷时序与并发

![图 5　交卷时序图](./figures/submit-sequence.svg)

<details>
<summary>图 5 的可编辑 PlantUML 源码</summary>

```plantuml
@startuml submit-sequence
skinparam defaultFontName Microsoft YaHei
skinparam defaultFontSize 15
skinparam shadowing false
skinparam backgroundColor white
skinparam arrowColor #405564
skinparam DefaultTextAlignment center
skinparam roundcorner 6
hide footbox
actor "学员" as User
boundary "学员端" as UI
control "练习服务" as S
database "openGauss" as D
User -> UI : 确认交卷
UI -> S : 练习编号、草稿修订号
S -> D : 开始事务，锁本人账号、本人练习单
D --> S : 单据状态与已保存的选择
alt 此单已经交卷
  S -> D : 读取原成绩，结束事务
  S --> UI : 返回原成绩
else 草稿修订号已变化或仍有空题
  S -> D : 结束事务，保留原草稿
  S --> UI : 返回当前修订号或待答题序
else 修订号一致且已答齐
  S -> D : 按固定题版判分，写入逐题结果
  loop 对本单每个正确项
    S -> D : 按学员和稳定题号登记 1 分凭证
    D --> S : 新增凭证或沿用已有凭证
  end
  alt 本次写入全部成功
    S -> D : 标记已交卷、写交卷时间，提交事务
    D --> S : 提交成功
    S --> UI : 成绩、解析和本单新得积分
  else 写入失败
    S -> D : 回滚本次事务
    S --> UI : 草稿保留，可用原练习号重试
  end
end
@enduml
```

</details>

服务先从会话取得学员身份，再按“学员账号、练习单”的顺序加锁并核对归属。交卷时间使用取得学员锁之后的服务端时间，若两个时间相同，查询再按练习号排序。先判断是否已经交卷，再检查客户端的草稿修订号，这样响应丢失后的重试仍能取得原成绩。不同学员锁各自的账号行，同一学员同时提交两份练习时依次结算。同一题可以在两张单上都判为正确，“学员＋稳定题号”凭证只会成功新增一次。

| 写入 | 一起生效的数据 | 重试或冲突的处理 |
| --- | --- | --- |
| 切换内容版本 | 旧版本归档、新版本发布，题版固定到实际资源版 | 发布与归档按专题、资源、相关题目的顺序锁定稳定对象，并复核草稿修订号和当前来源。草稿已变化时返回现行版本 |
| 保存进度、首次学完 | 更新同一版本的最远位置和首次完成时间，首次学完整项资源时登记 2 分 | 锁本人账号，再定位该版本进度。两台设备上报取已连续覆盖的较大终点。已存在学习凭证时仍保存该版本进度 |
| 建单、保存选择 | 建单一次生成练习单和全部题版明细。每次暂存选择单独提交，同时推进草稿修订号 | 建单标识在学员内唯一，相同参数的重试返回原单，参数冲突时提示使用新的请求标识。保存与交卷都锁同一练习行并复核版本 |
| 正式交卷或复习交卷 | 写入本单所有判定、交卷时间和本次新获得的 1 分凭证 | 学员与题号构成答题凭证主键，已记分时保留本次作答成绩。写入失败则整单回滚，初次成功提交之后的重试返回原结果 |

### 练习单状态机

![图 6　练习状态机图](./figures/attempt-state.svg)

<details>
<summary>图 6 的可编辑 PlantUML 源码</summary>

```plantuml
@startuml attempt-state
skinparam defaultFontName Microsoft YaHei
skinparam defaultFontSize 15
skinparam shadowing false
skinparam backgroundColor white
skinparam arrowColor #405564
skinparam DefaultTextAlignment center
skinparam roundcorner 6
hide empty description
state "答题中" as Editing {
  state "待补答" as Partial
  state "可交卷" as Ready
  [*] --> Partial
  Partial --> Ready : 保存选择 [已答齐]
  Ready --> Partial : 清除一项选择
  Partial : 保存选择 [仍有空题] / 更新草稿
  Ready : 改选 [仍已答齐] / 更新草稿
}
state "已交卷" as Submitted
[*] --> Editing : 建单并固定题版与题序
Ready --> Submitted : 交卷 [修订号一致且事务提交成功]
Submitted : 再次交卷 / 返回已存成绩
Submitted : 查看历史 / 读取固定版本
@enduml
```

</details>

建单后的“待补答”和“可交卷”都是草稿子状态，由明细中是否还存在空选项推导。持久化层只需记录草稿修订号和交卷时间。交卷时间有值即为“已交卷”，保存和再次交卷据此返回历史结果。建单时固定的题版、题序与学员随后可以改选的答案分开保存。

<a id="data"></a>

## 4 概念数据模型

我们用两个视图展示同一模型。乌鸦脚表示多条，圆圈表示可选，竖线表示一个。图中学员和编辑都指向同一账号实体，通过角色与具体联系区分职责。E-R 图表达数据之间的基数，上一节的 UML 类图侧重对象各自承担的行为。

### 内容、版本与学习进度

![图 7　内容与学习进度 E-R 图](./figures/er-content.svg)

<details>
<summary>图 7 的可编辑 PlantUML 源码</summary>

```plantuml
@startuml er-content
skinparam defaultFontName Microsoft YaHei
skinparam defaultFontSize 15
skinparam shadowing false
skinparam backgroundColor white
skinparam arrowColor #405564
skinparam DefaultTextAlignment center
skinparam roundcorner 6
hide circle
hide empty members
skinparam linetype polyline
entity "账号\naccount" as A
entity "专题\ntopic" as T
entity "学习资源\nresource" as R
entity "资源版本\nresource_version" as RV
entity "题目\nquestion" as Q
entity "题目版本\nquestion_version" as QV
entity "题目选项\nquestion_option" as O
entity "学习进度\nlearning_progress" as P
entity "学习积分凭证\nresource_award" as WA
A ||--o{ T : 编辑负责
T ||--o{ R : 收录
R ||--|{ RV : 保留版本
R ||--o{ Q : 配题
Q ||--|{ QV : 保留版本
RV ||--o{ QV : 出题依据
QV ||--o{ O : 提供选项
A ||--o{ P : 学员学习
RV ||--o{ P : 分版本续学
P ||--o| WA : 首次学完
@enduml
```

</details>

一个专题由一名编辑负责，可包含多项资源。一道题隶属一个稳定资源，每个题版又精确引用该资源的某一版。学员与资源版本通过学习进度形成多对多关系。首次学完该资源的进度可产生一条学习积分凭证。学完同一资源的下一版仍有独立进度，累计学习积分按稳定资源只记一次。

### 练习、作答与答题积分

![图 8　练习与答题积分 E-R 图](./figures/er-assessment.svg)

<details>
<summary>图 8 的可编辑 PlantUML 源码</summary>

```plantuml
@startuml er-assessment
skinparam defaultFontName Microsoft YaHei
skinparam defaultFontSize 15
skinparam shadowing false
skinparam backgroundColor white
skinparam arrowColor #405564
skinparam DefaultTextAlignment center
skinparam roundcorner 6
hide circle
hide empty members
skinparam linetype polyline
entity "学员账号\naccount" as A
entity "专题\ntopic" as T
entity "练习单\npractice" as S
entity "题目\nquestion" as Q
entity "题目版本\nquestion_version" as V
entity "题目选项\nquestion_option" as O
entity "作答明细\nanswer_item" as I
entity "答题积分凭证\nquestion_award" as AW
A ||--o{ S : 发起
T ||--o{ S : 限定专题
S ||--|{ I : 包含
Q ||--|{ V : 保留版本
V ||--o{ O : 提供选项
V ||--o{ I : 固定判分版本
O |o--o{ I : 学员所选
I ||--o| AW : 首次答对
@enduml
```

</details>

每张练习单属于一名学员和一个专题，一道稳定题在单内出现一次。专题练习有一至五条明细，错题复习有一条。每条明细固定一个题版，保存选择后连到该题版的一个选项。首次答对凭证引用产生它的作答明细，因而可以还原这笔积分对应的练习单和当时的正确项。

## 5 逻辑模型与数据字典

下表给出 12 个持久化关系。PK 为主键，FK 为外键，UQ 为唯一约束。一行中的组合键必须整体匹配。稳定编号采用整数，版本号和题序为正整数，时长与位置以秒计。业务时间点统一保存为带时区的时刻，界面按上海时区展示。资料标题与显示名可重名，各业务引用使用编号。

| 关系 | 标识与引用 | 主要属性与写入约定 |
| --- | --- | --- |
| `account` 账号 | PK `account_id`，UQ `login_name` | 显示名、口令摘要、角色和启用状态。角色为学员或编辑，停用后保留原有历史归属 |
| `topic` 专题 | PK `topic_id`，FK `editor_id → account` | 名称、简介、修订号和草稿／已发布／归档状态。负责人须为编辑 |
| `resource` 稳定资源 | PK `resource_id`，FK `topic_id → topic` | 固定资源类型（图文或视频）和创建时间。标题及内容随版本保存 |
| `resource_version` 资源版本 | PK `(resource_id, rev)`，FK `resource_id → resource` | 标题、状态、草稿修订号、发布时间。图文保存正文，视频保存固定版本地址和大于零的总时长 |
| `question` 稳定题目 | PK `question_id`，FK `resource_id → resource`，UQ `(question_id, resource_id)` | 标识同一项学习任务和它所属的稳定资源。更换考查目标时新建题号 |
| `question_version` 题目版本 | PK `(question_id, rev)`，FK `(question_id, resource_id) → question`，FK `(resource_id, resource_rev) → resource_version` | 题干、解析、状态、草稿修订号、发布时间。两组外键合起来保证来源版本属于该题的稳定资源 |
| `question_option` 选项 | PK `(question_id, question_rev, code)`，前两项 FK 指向题目版本 | 选项文字、正确标记，选项号为 A 至 D。发布时四项齐全且恰有一个正确项 |
| `learning_progress` 学习进度 | PK `(learner_id, resource_id, resource_rev)`，FK 分别指向账号和资源版本 | 最近学习时间、首次完成时间、视频已确认秒数。图文记录完成时间，视频秒数在零和该版时长之间 |
| `practice` 练习单 | PK `attempt_id`，FK 指向学员和专题，UQ `(learner_id, create_key)` 及 `(attempt_id, learner_id)` | 建单请求标识 `create_key`、练习方式（专题或复习）、建单时间、草稿修订号、交卷时间 `submitted_at`。后一组唯一键供积分凭证核对作答归属 |
| `answer_item` 作答明细 | PK `(attempt_id, question_id)`，UQ `(attempt_id, position)`，FK 指向练习单、固定题版和该版所选项 | 题序 `position`、题目版本号 `question_rev`、所选项号 `selected_code`、判定结果。建单时选择可空，交卷时每题都有选择和判定 |
| `resource_award` 学习积分凭证 | PK `(learner_id, resource_id)`，FK `(learner_id, resource_id, source_rev) → learning_progress` | 记录首个完成版本与入账时间。每条凭证计 2 分 |
| `question_award` 答题积分凭证 | PK `(learner_id, question_id)`，FK `(source_attempt_id, question_id) → answer_item`，FK `(source_attempt_id, learner_id) → practice` | 记录首次答对的练习编号与入账时间。来源明细已判为正确，每条凭证计 1 分 |

**为什么把选项也放进键里？** A、B、C、D 在每道题上都会重复。明细以 `(question_id, question_rev, selected_code)` 查找选项，因而旧版的 B 和新版的 B 可以有不同文字。作答明细还独立引用 `(question_id, question_rev)`，这样建单后、选项尚空时就已经能确定题面。

**为什么分别保存两种凭证？** 学习凭证对应进度，答题凭证对应作答，两者各有一条可完整校验的来源。把两类凭证按学员合并，就得到个人积分明细，按入账时间排列即可。账号页展示计算出的总分，错题本按已交卷明细生成，两者都能从原始记录重建。

**哪些规则要跨行核对？** 组合主键负责单内题号唯一和首次发分唯一。发布事务负责检查同一稳定对象仅一个当前发布版、四个不同选项及唯一正确项。组卷事务负责检查练习和题目来源属于同一专题。交卷事务负责按已冻结的正确项判定、验证答案齐全，随后写入提交时间。

### 函数依赖与规范化取舍

练习号决定学员、专题和交卷时间。`(attempt_id, question_id)` 决定本题在单内的题序、实际题版和学员所选项。题干与解析由 `(question_id, rev)` 决定，选项文字由 `(question_id, question_rev, code)` 决定。把这些属性分别放入练习单、作答明细、题目版本和选项关系，一份题面就能供多次作答引用，修改草稿也只需更新对应版本。

题目版本额外携带 `resource_id`。题号本可推出资源号，保留这一列是为了用两组复合外键，核对“题目所属的资源”和“本版引用的资源”确为同一项。答题凭证同样要记录 `learner_id`，既用它限定同一学员的发分次数，也用它核对来源练习的归属。错误率和个人总分则适合查询时计算，编辑和学员都可以沿原始记录复核。

<a id="queries"></a>

## 6 查询口径与实例推演

| 页面或指标 | 读取路径与口径 |
| --- | --- |
| 专题目录与继续学习 | 先按专题及发布状态取当前资源版本，再按“本人＋资源＋版本”联到进度。首开从零开始，旧版的完成时间仍保存在旧版记录中 |
| 查看一张历史答卷 | 练习单按题序读取作答明细，再连到固定题版、该版选项和所引用的资源版本。交卷成功后向学员返回正确项与解析 |
| 错题本 | 合并本人两种练习的已交卷明细，按稳定题号分组，以交卷时间降序、练习号降序取第一条，再筛判错。先取最近再筛错，才能把已经答对的旧错题移出 |
| 个人积分与来源 | 每条学习凭证计 2 分，每条答题凭证计 1 分，两者相加。点击某一笔时沿学习进度或作答明细回查，显示当时版本 |
| 资源首次完成人数 | 每名学员对一个稳定资源只发一张学习凭证，按该资源在区间内的凭证条数计数。看全期累计时取全部凭证。换版重学保留版本进度 |
| 专题逐题错误率 | 取该专题、该时间段内已交卷的**专题练习**，按稳定题号分组。答错数除以作答数为错误率。复习单用于个人历史。零次作答显示“暂无作答”，区间按起点包含、终点排除处理 |

首版优先验证三条访问路径。个人历史按“学员、交卷时间、练习号”排序，逐题汇总按“题号、练习号”查明细，月报按“专题、练习方式、交卷时间”筛选。版本、选项、进度和凭证可按主键或唯一键直接定位。其他索引结合实际执行计划选择。[数据库技术选型与验证方法](./research.md)

### 一名学员的三次作答

“传统木构”专题有文章《榫头与卯眼》，稳定资源号记作 R10，第一版对应题 Q7 的第一版。题目问榫卯连接中凸出的部分叫什么，A 为“榫头”，B 为“卯眼”，C 为“木楔”，D 为“斗拱”。以下是一名初始积分为零的学员应看到的结果。

| 操作 | 作答和版本记录 | 错题本 | 新增凭证与总积分 |
| --- | --- | --- | --- |
| 读完 R10 第一版并再次打开 | 同一份进度保留首次完成时间 | 空 | 学习凭证 1 条，总分 2 |
| 专题练习 101 对 Q7 选 B | Q7 第一版判错，可回看 R10 第一版 | 列入 Q7 | 总分 2 |
| 单题复习 102 选 A，随后重发交卷 | 102 按同一版判对，两次提交返回相同成绩 | 移出 Q7 | 答题凭证 1 条，来源为 102，总分 3 |
| 编辑更新文章和解析，再做专题练习 103 选 B | 103 使用 Q7 第二版并判错。101、102 仍展示第一版 | 再次列入 Q7，可回看新版材料 | 总分 3 |

查看全期统计时，编辑看到 Q7 的专题作答为 2 次、答错为 2 次，错误率 100%。学员历史中有 3 次作答。若学员随后学完 R10 第二版，资源有两份完成进度，首次完成人数仍为 1，个人总分仍为 3。

<a id="acceptance"></a>

## 7 验收与需求追踪

以下是实现阶段可以执行的案例与预期结果。性能数字是本设计的验收目标，实施时记录实例配置、数据量、实际测量结果和执行计划。

| 案例 | 对应需求 | 准备与操作 | 预期结果 |
| --- | --- | --- | --- |
| T01 身份与归属 | F01、F08 | 准备两名学员和两名各有专题的编辑。学员甲分别打开自己和乙的练习，在草稿和交卷后各查一次题面。编辑甲尝试修改编辑乙的专题 | 学员可读本人记录，草稿只显示题面与选择，交卷后可见答案与解析。越权读写返回权限提示。编辑报表仅含负责的专题 |
| T02 发布条件 | F02 | 草稿先给三项，再给四项但标两项正确，最后留下四项且仅 A 正确。另用已归档材料尝试发题 | 前两次保留草稿并指出选项问题，第三次发布成功。归档来源需改选当前资源版本才能发布新题 |
| T03 进度、间断与重放 | F03、F07 | 在 120 秒视频依次上报区间 0–45、60–90、45–90、20–50、90–120，再重放最后一次请求 | 已确认位置依次为 45、45、90、90、120、120。首次完成时间只写一次，学习凭证 1 条，总分增加 2 |
| T04 选题与草稿并发 | F04 | 编号 1 至 6 的题已交卷次数依次为 2、0、1、0、0、0。以同一请求标识建单两次，两个终端基于相同修订号改选，再试零题专题 | 唯一练习的题序为 2、4、5、6、3。先保存的修订生效，另一端取得当前草稿。零题专题提示“暂无练习题” |
| T05 原子交卷与重试 | F05 | 先提交漏答草稿，再补齐。在判分后、发分前中止事务，随后正常提交，再模拟服务已提交但响应丢失 | 依次得到待答题序、可重试的原草稿、已提交成绩、同一份原成绩。失败尝试留下零条新增凭证 |
| T06 首次答对的并发竞争 | F05、F07 | 同一学员在两张单上同时首次答对同一稳定题，另一个学员也答对该题 | 三张单都判对。每名学员各得 1 分，第一名学员的唯一凭证能回到实际先结算的那张单 |
| T07 错题和报表 | F05、F06、F07、F08 | 重现练习 101、102、103 的过程，同时查看个人历史和编辑报表 | 待复习状态依次为列入、移出、列入。个人总分为 3，三条作答可查，专题错误率为 2/2 |
| T08 版本与追溯 | F02、F03、F06、F07 | 学员在旧版建单，编辑发布新版后再交旧单。分别完成同一资源的两个版本，打开新旧两份练习 | 旧单按旧答案判分并指回旧材料，新单固定新版。两份进度可分别恢复，一项稳定资源仍只产生一份学习积分 |
| T09 空集与区间边界 | F08 | 一道题在本月仅有复习作答，另一题有两份专题作答，提交时刻分别等于月报起点和终点 | 前一题显示“暂无作答”。后一题仅第一份计入本月，第二份归入下月。相邻时段的报表可以相加核对总次数 |
| T10 课程演示负载 | F04、F05、F06、F08 | 预置 1,000 名学员、40 个专题、10 万条已交卷作答。20 名学员并发建单、交五题练习，同时查个人前 20 道错题及一个专题的月报 | 预热后持续 5 分钟，记录各操作样本数和失败数。目标为交卷及错题查询的第 95 百分位响应时间各在 2 秒内，月报在 3 秒内。按凭证主键核对重复条数为零 |

图中的参与者、用例、组合关系、活动分支、时序片段与状态机采用 UML 2.5.1 的语义。两个 E-R 视图采用乌鸦脚基数记号。各图下方均附可编辑图源。[OMG UML 2.5.1 规范](https://www.omg.org/spec/UML/2.5.1)
