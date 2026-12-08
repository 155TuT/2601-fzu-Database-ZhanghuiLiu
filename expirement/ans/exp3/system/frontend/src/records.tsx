import { useState } from "react";
import { Plus } from "lucide-react";
import {
  type Change,
  type Row,
  type Scalar,
  type Store,
  type User,
  active,
  field,
  find,
  lineSchema,
  name,
  number,
  rows,
  schema,
  status,
  tables,
  time,
  title,
  unit,
  val,
} from "./model";
import {
  Badge,
  type Col,
  ErrorLine,
  Grid,
  type FormArgs,
  Modal,
  SearchBox,
  ToolButton,
  primary,
} from "./ui";

export type PageProps = {
  db: Store;
  user: User;
  change: Change;
  edit: (args: FormArgs) => void;
  trace: (kind: string, id: Scalar) => void;
  warn: (msg: string) => void;
};
const labelMap: Record<string, string> = {
  id: "内部编号",
  created_by: "登记人",
  created_at: "登记时间",
  updated_at: "更新时间",
  confirmed_by: "确认人",
  confirmed_at: "确认时间",
  maintained_by: "维护人",
  inspected_by: "验收人",
  inspected_at: "验收时间",
  posted_by: "入账人",
  posted_at: "入账时间",
  status: "状态",
  source_snapshot: "确认时来源快照",
  season_basis_date: "季节判定日期",
  season_label: "供应季节",
  season_id: "季节规则",
  shipped_at: "发货时间",
  arrived_at: "到货时间",
  completed_at: "完成时间",
  output_quantity: "产出（个）",
  shortage_reason: "短缺原因",
  shortage_quantity: "短缺数量",
  occurred_at: "发生时间",
  recorded_at: "录入时间",
  recorded_by: "录入人",
  responsible_user_id: "负责人",
  event_type: "节点类型",
  supersedes_id: "被更正记录",
  actor_name_snapshot: "操作人",
  responsible_name_snapshot: "负责人",
  detail: "处理记录",
  location: "地点",
  temperature: "温度（℃）",
  external_handler: "承运经办人",
  note: "说明",
  type: "单据类型",
  production_run_id: "关联制作",
  receipt_id: "关联验收",
  source_lot_id: "来源批号",
  shipment_id: "运输单",
  batch_id: "库存批次",
  document_id: "库存单据",
  production_no: "制作编号",
  quantity_on_hand: "当前库存",
  supplier_name: "供应商名称",
  origin_name: "产地名称",
  ingredient_name: "食材名称",
  producer_name: "生产者",
  site_name: "产地名称",
  season_source: "季节依据",
  source_note: "资料依据",
  season_source_note: "季节依据",
  ingredient: "食材",
  supplier: "供应商",
  origin: "产地",
  season: "季节",
  contact: "联系人",
  producer: "生产者",
  country: "国家",
  province: "省份",
  city: "城市",
  basis_date: "判定日期",
  season_rule: "季节规则",
  receipt_line_id: "验收明细",
  expiry_status: "效期状态",
  batch_code: "内部批号",
  storage_location: "存放位置",
  actor_user_id: "实际经办人",
};
for (const f of Object.values({ ...schema, ...lineSchema }).flat())
  labelMap[f.key] ??= f.label;
for (const f of Object.values(schema).flat()) labelMap[f.key] ??= f.label;
const refs: Record<string, string> = {
  category_id: "ingredient_category",
  ingredient_id: "ingredient",
  supplier_id: "supplier",
  origin_id: "origin_site",
  season_id: "ingredient_season",
  source_lot_id: "source_lot",
  shipment_id: "shipment",
  receipt_id: "receipt",
  batch_id: "ingredient_batch",
  document_id: "stock_document",
  production_run_id: "production_run",
};
for (const key of [
  "created_by",
  "updated_by",
  "confirmed_by",
  "maintained_by",
  "received_by",
  "inspected_by",
  "posted_by",
  "handled_by",
  "recorded_by",
  "maker_id",
  "purchase_owner_id",
  "logistics_owner_id",
  "warehouse_owner_id",
  "responsible_user_id",
  "actor_user_id",
])
  refs[key] = "app_user";
function showSnapshot(value: unknown): string {
  if (typeof value === "string" && /^[{[]/.test(value.trim())) {
    try {
      return showSnapshot(JSON.parse(value));
    } catch {
      return value;
    }
  }
  if (typeof value === "object" && value !== null)
    return Object.entries(value)
      .filter(([, v]) => v != null)
      .map(([k, v]) => (labelMap[k] || k) + "：" + showSnapshot(v))
      .join("　");
  return String(value ?? "—");
}
export function display(db: Store, k: string, v: Scalar | undefined): string {
  if (v == null || v === "") return "—";
  if (k === "is_active") return active({ is_active: v }) ? "启用" : "停用";
  if (k === "base_unit") return unit(v);
  if (k === "source_snapshot") return showSnapshot(v);
  if (refs[k]) return name(db, refs[k], v);
  if (k === "shipment_line_id") {
    const line = find(db, "shipment_line", v);
    return line ? name(db, "source_lot", line.source_lot_id) : "—";
  }
  if (
    k === "status" ||
    k === "expiry_status" ||
    k === "type" ||
    k === "role" ||
    k === "event_type"
  )
    return status(v);
  if (k.endsWith("_at")) return time(v);
  if (k.includes("quantity") || k === "low_stock_threshold") return number(v);
  return val(v);
}
export const label = (k: string) => labelMap[k] || k;
export function Details({ db, r }: { db: Store; r: Row }) {
  return (
    <dl className="facts">
      {Object.entries(r)
        .filter(
          ([k, v]) =>
            v != null && v !== "" && k !== "password_hash" && k !== "id",
        )
        .map(([k, v]) => (
          <div key={k} className={k === "source_snapshot" ? "wide" : ""}>
            <dt>{label(k)}</dt>
            <dd>{display(db, k, v)}</dd>
          </div>
        ))}
    </dl>
  );
}
const masterTables = [
  "ingredient",
  "ingredient_category",
  "supplier",
  "origin_site",
  "ingredient_season",
  "app_user",
];
const layouts: Record<string, string[]> = {
  ingredient: [
    "name",
    "category_id",
    "base_unit",
    "warning_days",
    "low_stock_threshold",
  ],
  ingredient_category: ["name", "description"],
  supplier: ["name", "contact_name", "contact_phone", "purchase_owner_id"],
  origin_site: ["site_name", "province", "city", "producer_name"],
  ingredient_season: [
    "label",
    "ingredient_id",
    "origin_id",
    "start_month",
    "end_month",
  ],
  app_user: ["display_name", "username", "role"],
  source_lot: [
    "lot_no",
    "ingredient_id",
    "supplier_id",
    "expires_on",
    "season_label",
  ],
  shipment: [
    "shipment_no",
    "supplier_id",
    "carrier_name",
    "expected_arrival_at",
    "logistics_owner_id",
  ],
  receipt: [
    "receipt_no",
    "shipment_id",
    "received_at",
    "received_by",
    "warehouse_owner_id",
  ],
  production_run: ["production_no", "product_name", "maker_id", "planned_at"],
  ISSUE: ["document_no", "production_run_id", "handled_by", "posted_at"],
  WASTE: [
    "document_no",
    "waste_reason",
    "disposal_note",
    "handled_by",
    "posted_at",
  ],
};
const tableKey = (type: string) =>
  ["ISSUE", "WASTE"].includes(type) ? "stock_document" : type;
const recordTitle = (type: string) => tables[type] || status(type) + "单";
export function Records({ group, ...props }: PageProps & { group: string }) {
  const { db, user, edit, change, trace } = props;
  const [section, setSection] = useState(
    group === "masters"
      ? "ingredient"
      : group === "production"
        ? "production_run"
        : group,
  );
  const [q, setQ] = useState(""),
    [filter, setFilter] = useState(""),
    [detail, setDetail] = useState<Scalar | null>(null);
  const [actionError, setActionError] = useState("");
  const groupTables =
    group === "masters"
      ? masterTables
      : group === "production"
        ? ["production_run", "ISSUE"]
        : [group];
  const key = tableKey(section),
    isMaster = masterTables.includes(section);
  const source = rows(db, key)
    .filter((r) => key !== "stock_document" || r.type === section)
    .slice()
    .sort((a, b) => Number(b.id) - Number(a.id));
  const detailRow = detail == null ? undefined : find(db, key, detail);
  const cancellation =
    section === "receipt" && detailRow?.status === "CANCELLED"
      ? rows(db, "trace_event").find(
          (event) =>
            event.event_type === "验收撤销" &&
            val(event.receipt_id) === val(detail),
        )
      : undefined;
  const choices = Array.from(new Set(source.map((r) => val(r.status))));
  const columns: Col[] = layouts[section].map((k, i) => ({
    label: label(k),
    render: (r) =>
      i === 0
        ? primary(display(db, k, r[k]), r.code ? val(r.code) : undefined)
        : display(db, k, r[k]),
  }));
  columns.push({
    label: "状态",
    render: (r) =>
      isMaster ? (
        <span className={"badge " + (active(r) ? "b-normal" : "b-draft")}>
          <i />
          {active(r) ? "启用" : "停用"}
        </span>
      ) : (
        <Badge value={r.status} />
      ),
  });
  columns.push({
    label: "操作",
    render: (r) => (
      <ToolButton
        onClick={() => {
          setActionError("");
          setDetail(r.id);
        }}
      >
        查看
      </ToolButton>
    ),
  });
  const data = source.filter(
    (r) =>
      (!filter ||
        (isMaster ? (active(r) ? "active" : "inactive") : r.status) ===
          filter) &&
      (!q ||
        [
          title(r),
          ...layouts[section].map((k) => display(db, k, r[k])),
          r.code,
        ].some((v) => val(v).toLowerCase().includes(q.toLowerCase().trim()))),
  );
  const canAdd = !isMaster || user.role === "ADMIN";
  const quick = async (
    action: string,
    body: Record<string, unknown>,
    message?: string,
  ) => {
    if (message && !window.confirm(message)) return;
    setActionError("");
    try {
      await change(action, body);
      if (action === "delete") setDetail(null);
    } catch (e) {
      setActionError((e as Error).message);
    }
  };
  const rowTools = (r: Row) => {
    const owner = val(user.id),
      admin = user.role === "ADMIN";
    const assigned = (key: string) => admin || val(r[key]) === owner;
    const draft = r.status === "DRAFT" && assigned("created_by"),
      planned = r.status === "PLANNED" && assigned("created_by");
    const editable = isMaster ? admin : draft || planned;
    const action = (name: string, title: string) => (
      <button
        className="primary"
        onClick={() =>
          quick(
            name,
            { id: r.id },
            "确定" +
              title +
              "「" +
              (r.lot_no ||
                r.shipment_no ||
                r.receipt_no ||
                r.document_no ||
                r.production_no) +
              "」？",
          )
        }
      >
        {title}
      </button>
    );
    return (
      <div className="actions">
        {editable && (
          <button
            className="secondary"
            onClick={() => {
              setDetail(null);
              edit({ table: section, row: r });
            }}
          >
            编辑{isMaster ? "资料" : ""}
          </button>
        )}
        {(isMaster ? admin : draft || planned) && (
          <button
            className="danger"
            onClick={() =>
              quick(
                "delete",
                { table: key, id: r.id },
                "确认删除「" + title(r) + "」？",
              )
            }
          >
            删除
          </button>
        )}
        {section === "source_lot" &&
          r.status === "DRAFT" &&
          assigned("purchase_owner_id") &&
          action("confirm_source", "确认来源")}
        {section === "source_lot" && r.status === "CONFIRMED" && (
          <button
            className="secondary"
            onClick={() => trace("source_lot", r.id)}
          >
            追溯批号
          </button>
        )}
        {section === "shipment" &&
          r.status === "DRAFT" &&
          assigned("logistics_owner_id") &&
          action("dispatch", "确认发货")}
        {section === "shipment" &&
          r.status === "IN_TRANSIT" &&
          assigned("logistics_owner_id") &&
          action("arrive", "登记到货")}
        {section === "shipment" &&
          r.status === "ARRIVED" &&
          assigned("logistics_owner_id") && (
            <button
              className="primary"
              onClick={() => {
                setDetail(null);
                edit({
                  action: "close_shipment",
                  heading: "核对差额并关闭运输单",
                  fixed: { id: r.id },
                  fields: [
                    field.t(
                      "shortage_reason",
                      "短缺原因（无差额可留空）",
                      true,
                    ),
                  ],
                  button: "确认关闭",
                });
              }}
            >
              关闭运输单
            </button>
          )}
        {section === "receipt" &&
          r.status === "DRAFT" &&
          assigned("received_by") &&
          action("inspect", "确认验收")}
        {section === "receipt" &&
          r.status === "INSPECTED" &&
          assigned("warehouse_owner_id") &&
          action("post_receipt", "批次入库")}
        {section === "receipt" &&
          (r.status === "DRAFT" || r.status === "INSPECTED") &&
          assigned("warehouse_owner_id") && (
            <button
              className="danger"
              onClick={() => {
                setDetail(null);
                edit({
                  action: "cancel_receipt",
                  heading: "撤销验收单 · " + val(r.receipt_no),
                  fixed: { id: r.id },
                  fields: [
                    {
                      key: "note",
                      label: "撤销原因（最多 500 字）",
                      maxLength: 500,
                    },
                  ],
                  button: "确认撤销",
                });
              }}
            >
              撤销验收单
            </button>
          )}
        {(section === "ISSUE" || section === "WASTE") &&
          r.status === "DRAFT" &&
          (section === "WASTE" ? admin : assigned("handled_by")) &&
          action("post_stock", section === "WASTE" ? "确认损耗" : "领用入账")}
        {section === "production_run" &&
          r.status !== "COMPLETED" &&
          assigned("maker_id") && (
            <button
              className="primary"
              onClick={() => {
                setDetail(null);
                edit({
                  action: "complete_run",
                  heading: "确认制作完成",
                  fields: [field.n("output_quantity", "实际产出（个）")],
                  fixed: { id: r.id },
                  button: "完成制作",
                });
              }}
            >
              完成制作
            </button>
          )}
        {section === "production_run" && (
          <button
            className="secondary"
            onClick={() => trace("production_run", r.id)}
          >
            追溯原料
          </button>
        )}
        {!isMaster && admin && r.status !== "CANCELLED" && (
          <button
            className="secondary"
            onClick={() => {
              setDetail(null);
              edit({
                action: "handover",
                heading: "交接负责人",
                fixed: { table: key, id: r.id },
                fields: [
                  field.f("responsible_user_id", "接任负责人", "app_user"),
                  field.t("note", "交接原因"),
                ],
                button: "确认交接",
              });
            }}
          >
            责任交接
          </button>
        )}
      </div>
    );
  };
  function addNode(r: Row, prior?: Row) {
    const list = prior
      ? [["CORRECTION", "更正"]]
      : [
          ["DISPATCH", "发货"],
          ["TRANSIT", "运输"],
          ["ARRIVAL", "到达"],
          ["EXCEPTION", "异常"],
          ["HANDLING", "处理"],
        ];
    setDetail(null);
    edit({
      action: "append_node",
      heading: prior ? "更正运输节点" : "追加运输节点",
      fixed: {
        shipment_id: r.id,
        ...(prior ? { supersedes_id: prior.id, event_type: "CORRECTION" } : {}),
      },
      fields: [
        ...(!prior
          ? [
              field.options(
                "event_type",
                "节点类型",
                list as [string, string][],
              ),
            ]
          : []),
        field.t("location", "节点地点"),
        field.dt("occurred_at", "实际发生时间"),
        field.f("responsible_user_id", "负责人", "app_user"),
        field.t("external_handler", "外部经办人", true),
        {
          ...field.n("temperature", "温度（℃）", undefined, "0.1"),
          optional: true,
        },
        field.t("note", prior ? "更正理由" : "节点说明", !prior),
      ],
      button: "记录节点",
    });
  }
  const subs: Record<string, [string, string, string[]]> = {
    shipment: [
      "shipment_line",
      "shipment_id",
      [
        "source_lot_id",
        "shipped_quantity",
        "shortage_quantity",
        "shortage_reason",
      ],
    ],
    receipt: [
      "receipt_line",
      "receipt_id",
      [
        "shipment_line_id",
        "delivered_quantity",
        "accepted_quantity",
        "rejected_quantity",
        "inspection_note",
        "reject_reason",
      ],
    ],
    ISSUE: ["stock_document_line", "document_id", ["batch_id", "quantity"]],
    WASTE: ["stock_document_line", "document_id", ["batch_id", "quantity"]],
  };
  return (
    <>
      {groupTables.length > 1 && (
        <div className="tabs">
          {groupTables.map((k) => (
            <button
              key={k}
              className={k === section ? "selected" : ""}
              onClick={() => {
                setSection(k);
                setQ("");
                setFilter("");
                setDetail(null);
              }}
            >
              {recordTitle(k)}
            </button>
          ))}
        </div>
      )}
      <section className="panel">
        <div className="panel-head">
          <h2>
            {recordTitle(section)}台账 <small>{source.length}</small>
          </h2>
          {canAdd && (
            <button
              className="primary"
              onClick={() => edit({ table: section })}
            >
              <Plus size={16} />
              新增{recordTitle(section)}
            </button>
          )}
        </div>
        <div className="filters">
          <SearchBox value={q} onChange={setQ} />
          <select
            aria-label="按状态筛选"
            value={filter}
            onChange={(e) => setFilter(e.target.value)}
          >
            <option value="">全部状态</option>
            {isMaster ? (
              <>
                <option value="active">启用</option>
                <option value="inactive">停用</option>
              </>
            ) : (
              choices.map((s) => (
                <option key={s} value={s}>
                  {status(s)}
                </option>
              ))
            )}
          </select>
        </div>
        <Grid
          data={data}
          columns={columns}
          empty={
            source.length
              ? "没有符合条件的记录"
              : "尚未登记" + recordTitle(section)
          }
        />
      </section>
      {detailRow && (
        <Modal
          title={recordTitle(section) + " · " + title(detailRow)}
          onClose={() => setDetail(null)}
        >
          <section className="form-body">
            {rowTools(detailRow)}
            <ErrorLine text={actionError} />
            {cancellation && (
              <>
                <h3>撤销记录</h3>
                <dl className="facts">
                  <div>
                    <dt>撤销人</dt>
                    <dd>{cancellation.actor_name_snapshot}</dd>
                  </div>
                  <div>
                    <dt>撤销时间</dt>
                    <dd>{time(cancellation.occurred_at)}</dd>
                  </div>
                  <div className="wide">
                    <dt>撤销原因</dt>
                    <dd>{cancellation.detail}</dd>
                  </div>
                </dl>
              </>
            )}
            <Details r={detailRow} db={db} />
            {subs[section] && (
              <>
                <h3>单据明细</h3>
                <Grid
                  data={rows(db, subs[section][0]).filter(
                    (l) => val(l[subs[section][1]]) === val(detailRow.id),
                  )}
                  columns={subs[section][2].map((k) => ({
                    label: label(k),
                    render: (l) => display(db, k, l[k]),
                  }))}
                />
              </>
            )}
            {section === "shipment" && (
              <>
                <div className="section-title">
                  <h3>运输节点</h3>
                  {detailRow.status !== "DRAFT" &&
                    (user.role === "ADMIN" ||
                      val(user.id) === val(detailRow.logistics_owner_id)) && (
                      <ToolButton onClick={() => addNode(detailRow)}>
                        追加节点
                      </ToolButton>
                    )}
                </div>
                <div className="timeline">
                  {rows(db, "shipment_event")
                    .filter((e) => val(e.shipment_id) === val(detailRow.id))
                    .sort((a, b) =>
                      val(a.occurred_at).localeCompare(val(b.occurred_at)),
                    )
                    .map((e) => (
                      <article key={val(e.id)}>
                        <b>
                          {status(e.event_type)} · {val(e.location)}
                        </b>
                        <p>
                          {val(e.note)} {val(e.external_handler)}
                        </p>
                        <small>
                          发生 {time(e.occurred_at)}　录入 {time(e.recorded_at)}{" "}
                          · {name(db, "app_user", e.recorded_by)}
                        </small>
                        {(user.role === "ADMIN" ||
                          val(user.id) ===
                            val(detailRow.logistics_owner_id)) && (
                          <ToolButton onClick={() => addNode(detailRow, e)}>
                            更正节点
                          </ToolButton>
                        )}
                      </article>
                    ))}
                </div>
              </>
            )}
          </section>
        </Modal>
      )}
    </>
  );
}
