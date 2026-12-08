# 基于 openGauss 的甜品店食材批次管理系统

浏览器用于登记供应来源、运输、验收、制作领用和损耗，Spring Boot 通过 JDBC 将单据、库存余额和流水写入 openGauss。本说明中的相对路径均从解压后含本文件的目录开始。

| 目录 | 用途 |
| --- | --- |
| `dist/dessert-inventory-1.0.0.jar` | 源码压缩包附带的可运行程序，含前端页面、Java 后端与 JDBC 驱动 |
| `database/` | 建表、装入演示数据、只读核对三个 SQL 脚本 |
| `frontend/` | React + TypeScript 页面、Vite 配置和 npm 锁文件 |
| `backend/` | Java 17、Spring Boot 3.5.7、JdbcTemplate 服务和 Maven 工程 |
| `tests/` | 使用 Python 标准库调用 HTTP 接口的业务与并发验收脚本 |

## 1　接入已有实验库

**已经初始化且含演示数据的库可直接启动 JAR。** 向建库同学取得数据库主机、实际端口、库名、普通数据库账号和口令，按第 3 节配置。若需先核对数据，可在目标库执行 `database/03-verify.sql`。新建、空白的数据库才需要第 2 节中的建表和种子数据脚本。

Java 进程需要能访问数据库端口。若数据库仅监听华为云 ECS 的本机地址，可在 ECS 上运行应用；也可利用已有的 ECS 登录权限，在开发机单独打开终端做端口转发。以下示例把本机 15432 转到 ECS 上的 26000，SSH 用户、地址和数据库端口按实际情况替换。保持该终端打开，应用的数据库地址填 `127.0.0.1:15432`。

```text
ssh -N -L 127.0.0.1:15432:127.0.0.1:26000 ECS用户@ECS地址
```

## 2　初始化新的 openGauss 库

在 ECS 上使用已加载 openGauss 环境的数据库管理员 OS 账号，在项目根目录操作。下例使用数据库本机端口 26000。示例数据库名称为 `dessert_inventory_lab3`，业务模式为 `dessert`。若同名库已经存在，使用已有库或换用新的库名。创建数据库的语句需在事务外执行。

```bash
gsql -X -p 26000 -d postgres
```

在 gsql 中执行以下建库语句，为服务创建普通账号。将密码位置替换为符合当前实例密码策略的专用口令；已有普通账号可沿用，后续授权和启动配置同步替换账号名。

```sql
CREATE USER dessert_app IDENTIFIED BY '在此填写新数据库口令';
CREATE DATABASE dessert_inventory_lab3
    WITH ENCODING 'UTF8' TEMPLATE template0 DBCOMPATIBILITY 'PG';
GRANT CONNECT ON DATABASE dessert_inventory_lab3 TO dessert_app;
```

本项目在 openGauss 的 PostgreSQL 兼容模式下工作。普通数据库账号负责业务读写，初始化表、约束、索引和视图由建库管理员完成。[openGauss 数据库与模式设计](https://docs.opengauss.org/en/docs/5.0.0/docs/DeveloperGuide/database-and-schema-design.html)

输入 `\q` 退出 gsql，随后在 shell 中依次执行三个脚本。每条命令成功退出后再执行下一条。日期以装入样例当天的北京时间为基准。

```bash
gsql -X -p 26000 -d dessert_inventory_lab3 -v ON_ERROR_STOP=1 -f database/01-schema.sql
gsql -X -p 26000 -d dessert_inventory_lab3 -v ON_ERROR_STOP=1 -f database/02-seed.sql
gsql -X -p 26000 -d dessert_inventory_lab3 -v ON_ERROR_STOP=1 -f database/03-verify.sql
```

核对输出中的 `business_tables = 18`、`inconsistent_batches = 0`，以及第 4 节所列的草莓数量。重新连接目标库，授权应用访问已经创建的业务对象。序列权限用于新增记录时生成主键。

```bash
gsql -X -p 26000 -d dessert_inventory_lab3
```

```sql
GRANT USAGE ON SCHEMA dessert TO dessert_app;
GRANT SELECT, INSERT, UPDATE, DELETE ON ALL TABLES IN SCHEMA dessert TO dessert_app;
GRANT USAGE, SELECT ON ALL SEQUENCES IN SCHEMA dessert TO dessert_app;
```

## 3　运行打包好的应用

安装 Java 17，运行 `java -version` 确认命令行使用该版本。JAR 自带浏览器页面与服务器依赖。以下给出两种终端的启动命令，选择一组即可。把连接字符串中示例的 `127.0.0.1:26000` 改为从运行 Java 的机器可访问的数据库地址。打开 SSH 转发时，此处使用本机转发端口。

**Windows PowerShell**

```powershell
$env:DB_URL = 'jdbc:postgresql://127.0.0.1:26000/dessert_inventory_lab3'
$env:DB_USER = 'dessert_app'
$credential = Get-Credential -UserName $env:DB_USER -Message '输入数据库账号口令'
$env:DB_PASSWORD = $credential.GetNetworkCredential().Password
java -jar .\dist\dessert-inventory-1.0.0.jar
```

**Linux / Bash**

```bash
export DB_URL='jdbc:postgresql://127.0.0.1:26000/dessert_inventory_lab3'
export DB_USER='dessert_app'
read -rsp '请输入数据库口令: ' DB_PASSWORD
echo
export DB_PASSWORD
java -jar ./dist/dessert-inventory-1.0.0.jar
```

启动后在同机浏览器打开 [门店工作台](http://127.0.0.1:8080/)。页面和 `/api` 由同一 Java 进程提供。默认绑定地址为 `127.0.0.1`，端口为 `8080`；需要其他端口时，在启动前设置环境变量 `PORT`。在终端按 Ctrl+C 停止应用。

本包只有 openGauss 官方 Maven 驱动 `org.opengauss:opengauss-jdbc:5.0.0`。这个具体版本的驱动类为 `org.postgresql.Driver`，识别的 URL 前缀为 `jdbc:postgresql://`，配置文件已按该驱动填写。连接后可用第 2 节的核对脚本查看服务器实际版本。连接报错时，依次核对端口转发、数据库口令、云端客户端认证规则和上述授权；命令行以数据库普通账号连接同一地址，可区分网络、认证与应用问题。

## 4　登录与业务演示

种子数据中的门店账号共用教学密码 `Dessert123!`。浏览器登录使用下表中的用户名。第 3 节的 `DB_USER` 和 `DB_PASSWORD` 是 Java 进程访问数据库的独立凭据。

| 用户名 | 角色或演示岗位 |
| --- | --- |
| `admin` | 店长，可维护资料、交接责任和确认损耗 |
| `clerk` | 店员，可登记本人业务草稿 |
| `buyer`、`logistics`、`inspector`、`keeper`、`maker` | 分别为采购、物流、验收、库管、制作岗位，账号角色均为店员 |

**查看已完成的一批草莓。** 用 `admin` 登录，在「来源批号」查看 `STRAW-01` 的供应商、产地和季节快照，在「物流跟踪」打开 `SHIP-01` 查看运输节点。发货 5000 g，运输短缺 200 g。两次到货共实收 4800 g，验收合格 4600 g、拒收 200 g。

进入「验收入库」核对 `RCV-01`、`RCV-02`，再到「制作与领用 → 领用单」查看 `ISSUE-01`。制作编号 `CAKE-01` 从 `STRAW-A` 领用 1000 g，从 `STRAW-B` 领用 500 g。`WASTE-01` 从 A 批确认损耗 100 g。打开「库存工作台」可见 A 批 1700 g、B 批 1300 g。在「双向追溯」分别选择制作编号和来源批号，可查看关联单据及责任时间线。「统计分析」按草莓筛选，应得库存 3000 g、制作领用 1500 g、库存损耗 100 g。

**录入自己的批次。** 在「基础资料」选用启用的食材、供应商与产地，新增来源批号并确认。创建同一供应商的运输单，添加已确认的来源明细，依次确认发货与登记到货。新建验收单，实收量须等于合格量加拒收量；确认验收后批次入库。再新建制作记录及领用单，选择仍可使用的库存批次并入账。损耗另建草稿，由店长确认。每一步的详情页都显示当前状态可执行的操作；店员的确认权限同时取决于该单的负责人。

**处理重复验收。** 如果两张验收单登记了同一批到货，先在运输明细中核对已入账实收量。找到重复的草稿或已验收但尚未入库的单据，由店长或该单库管负责人打开详情，选择「撤销验收单」，填写原因并点击「确认撤销」。状态变为「已撤销」，原明细、撤销原因、经办人和时间均可回查。待该运输单的其余验收处理完毕，物流负责人即可核对实际短缺量并结单。

## 5　从源码构建

本节用于改代码或重新生成 JAR。准备 **Node.js 22.12 及以上、npm、JDK 17 和 Maven 3.6.3 及以上**，用 `mvn -v` 确认 Maven 正在使用 JDK 17。首次构建需能获取 npm 和 Maven 依赖，前端版本由 `frontend/package-lock.json` 锁定。

```bash
cd frontend
npm ci
npm run build
cd ../backend
mvn clean package
cd ..
```

前端构建输出到 `frontend/dist/`。Maven 会将这些文件复制到 Spring Boot 包中的 `static/`。新生成的文件是 `backend/target/dessert-inventory-1.0.0.jar`，可用第 3 节同一组环境变量执行 `java -jar backend/target/dessert-inventory-1.0.0.jar`。开发页面时，也可在后端运行于 8080 的情况下进入 `frontend/` 执行 `npm run dev`，按 Vite 终端显示的地址访问，开发服务器会把 `/api` 代理到本机 8080。

## 6　执行验收

`03-verify.sql` 只读，可在演示库重复执行。三个 Python 接口脚本会新增或修改业务单据，并保留可追溯的验收记录。请在独立验收库复现写入和并发，演示库可继续保留第 4 节的原始数量。

1. 依照第 2 节准备另一个空库（例如 `dessert_inventory_qa`），在脚本命令和授权语句中替换目标库名，装入一份新的演示数据。跨日复测时，库存效期会随业务日变化；并发用例要求样例 `STRAW-01` 仍在有效期内。
2. 另开终端，按第 3 节设置 `DB_URL` 指向验收库，设置 `PORT=8081`（PowerShell 为 `$env:PORT='8081'`，Bash 为 `export PORT=8081`），启动 JAR。
3. 在项目根目录运行以下命令。脚本使用 Python 3 标准库。Windows 安装了 Python Launcher 时可将 `python` 换为 `py -3`。

```bash
python tests/workflow_acceptance.py http://127.0.0.1:8081
python tests/concurrent_posting.py http://127.0.0.1:8081
python tests/full_flow.py http://127.0.0.1:8081
```

第一个脚本覆盖资料维护、来源季节、物流、验收、权限和整单回滚，输出 `QA-` 批号；日期边界用例应在装入演示数据当天运行。第二个脚本用两个独立登录会话检查重复入库、超量验收、并发领用和制作完结，输出 `RACE-` 批号。第三个脚本由七个账号从头录入 5000 g 草莓案例，核对双向追溯、责任事件、统计和流水，输出 `FLOW-` 批号。

在下面命令中替换验收库名、端口和三个批号。第一条 SQL 只读核对本轮入账及流水。第二条 SQL 把本轮 QA 两笔测试验收及其入库流水定位在前日 23:59 和当日 00:00；随后用 HTTP 接口分别查询两日总量。

```bash
gsql -X -p 26000 -d dessert_inventory_qa -v ON_ERROR_STOP=1 -v qa_tag=QA-xxxxxxxx -v race_tag=RACE-xxxxxxxx -v flow_tag=FLOW-xxxxxxxx -f tests/check-posting.sql
gsql -X -p 26000 -d dessert_inventory_qa -v ON_ERROR_STOP=1 -v qa_tag=QA-xxxxxxxx -f tests/business-day-boundary.sql
python tests/workflow_acceptance.py http://127.0.0.1:8081 --check-boundary QA-xxxxxxxx
```

