#!/usr/bin/env bash
# 以 ECS 的 omm 账户执行，需要 gsql、gs_dump、gs_restore 已加入 PATH。
# 将本文件、exp2.sql、compare.sql 放在同一目录；数据库名称必须尚未存在。
# 任何已有数据库均不会自动删除。步骤 10、11 故意触发异常以验证保护逻辑。
set -euo pipefail
cd -- "$(dirname -- "$0")"
umask 077
LAB2=$(mktemp -d "$HOME/exp2-lab.XXXXXX")
cp exp2.sql compare.sql "$LAB2/"
cd "$LAB2"

# [01] 从实验一准备独立实验库
gs_dump -p 26000 -F c -f lab1_seed.dump campus_equipment_lab1
gsql -X -d postgres -p 26000 -v ON_ERROR_STOP=1 \
  -c 'CREATE DATABASE campus_equipment_lab2;'
gs_restore -p 26000 -d campus_equipment_lab2 -e lab1_seed.dump

# [02-11] SQL 实验
awk '/^-- \[[0-9][0-9]\]/{n=substr($0,5,2);next} n{print > (n ".sql")}' exp2.sql
for n in $(seq -w 2 11); do
  gsql -X -d campus_equipment_lab2 -p 26000 -e -v ON_ERROR_STOP=1 \
    -P pager=off -f "$n.sql" > "$n.out" 2>&1
  cat "$n.out"
done

# [12] 备份实验二数据库
gs_dump -p 26000 -F c -f campus_equipment_lab2.dump campus_equipment_lab2
sha256sum campus_equipment_lab2.dump

# [13] 恢复至新的空数据库
gsql -X -d postgres -p 26000 -v ON_ERROR_STOP=1 \
  -c 'CREATE DATABASE campus_equipment_lab2_restore;'
gs_restore -p 26000 -d campus_equipment_lab2_restore -e campus_equipment_lab2.dump

# [14] 比较五张表、一个视图以及过程、函数和触发器定义
gsql -X -d campus_equipment_lab2 -p 26000 -v ON_ERROR_STOP=1 \
  -f compare.sql | sed '/^total time:/d' > source.rows
gsql -X -d campus_equipment_lab2_restore -p 26000 -v ON_ERROR_STOP=1 \
  -f compare.sql | sed '/^total time:/d' > restored.rows
diff -u source.rows restored.rows
sha256sum source.rows restored.rows

# [15] 在恢复库中验证过程和触发器，最后回滚测试数据
gsql -X -d campus_equipment_lab2_restore -p 26000 -e -v ON_ERROR_STOP=1 \
  -P pager=off -f 15.sql
printf '实验目录：%s\n' "$LAB2"
