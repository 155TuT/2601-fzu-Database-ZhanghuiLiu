import { useEffect, useState } from "react";
import {
  Archive,
  ArrowDownLeft,
  ArrowUpRight,
  CalendarClock,
  CheckCircle2,
  CircleAlert,
  Layers3,
  MapPin,
  PackageOpen,
  Search,
  SlidersHorizontal,
  Sprout,
  Truck,
} from "lucide-react";
import {
  type Row,
  type Scalar,
  type Store,
  api,
  find,
  name,
  number,
  rows,
  status,
  time,
  title,
  unit,
  val,
} from "./model";
import {
  Badge,
  type Col,
  ErrorLine,
  Go,
  Grid,
  Modal,
  SearchBox,
  ToolButton,
  primary,
} from "./ui";
import { Details, type PageProps } from "./records";

export function Inventory({ db, trace }: PageProps) {
  const [mode, setMode] = useState("batches"),
    [q, setQ] = useState(""),
    [state, setState] = useState("");
  const batches = rows(db, "inventory")
    .slice()
    .sort(
      (a, b) =>
        val(a.expires_on).localeCompare(val(b.expires_on)) ||
        Number(a.id) - Number(b.id),
    );
  const threshold = (r: Row) => Number(r.low_stock_threshold || 0);
  const sums: Row[] = rows(db, "ingredient").map((r) => {
    const all = batches.filter((b) => val(b.ingredient_id) === val(r.id));
    const sum = (list: Row[]) =>
      list.reduce(
        (s, b) => s + Math.round(1000 * Number(b.quantity_on_hand)),
        0,
      ) / 1000;
    const usable = sum(all.filter((b) => b.expiry_status !== "EXPIRED"));
    return {
      ...r,
      stock: sum(all),
      usable,
      expired: sum(all.filter((b) => b.expiry_status === "EXPIRED")),
      batch_count: all.length,
      low: usable < threshold(r),
    };
  });
  const low = sums.filter((r) => r.low && r.is_active !== false);
  const inStock = batches.filter((b) => Number(b.quantity_on_hand) > 0);
  const near = inStock.filter((b) => b.expiry_status === "NEAR"),
    expired = inStock.filter((b) => b.expiry_status === "EXPIRED");
  const metrics = [
    {
      label: "在库批次",
      value: inStock.length,
      unit: "批",
      icon: Layers3,
      click: () => {
        setMode("batches");
        setState("inStock");
      },
    },
    {
      label: "临期批次",
      value: near.length,
      unit: "批",
      icon: CalendarClock,
      click: () => {
        setMode("batches");
        setState("NEAR");
      },
    },
    {
      label: "已过期批次",
      value: expired.length,
      unit: "批",
      icon: CircleAlert,
      click: () => {
        setMode("batches");
        setState("EXPIRED");
      },
    },
    {
      label: "低库存食材",
      value: low.length,
      unit: "种",
      icon: PackageOpen,
      click: () => {
        setMode("ingredients");
        setState("low");
      },
    },
  ];
  const matching = (r: Row) =>
    [
      r.batch_code,
      r.ingredient_name,
      r.name,
      r.lot_no,
      r.site_name,
      r.code,
    ].some((v) => val(v).toLowerCase().includes(q.trim().toLowerCase()));
  const visible =
    mode === "batches"
      ? batches.filter(
          (r) =>
            matching(r) &&
            (!state ||
              (state === "inStock"
                ? Number(r.quantity_on_hand) > 0
                : r.expiry_status === state && Number(r.quantity_on_hand) > 0)),
        )
      : sums.filter(
          (r) => matching(r) && (!state || (r.low && r.is_active !== false)),
        );
  const quantity = (r: Row, k: string) => (
    <>
      {number(r[k])} <small>{unit(r.base_unit)}</small>
    </>
  );
  const batchCols: Col[] = [
    {
      label: "食材 / 内部批号",
      render: (r) => primary(r.ingredient_name, r.batch_code),
    },
    {
      label: "供应商 / 来源批号",
      render: (r) => primary(r.supplier_name, r.lot_no),
    },
    { label: "存放位置", render: (r) => val(r.storage_location) || "—" },
    {
      label: "当前库存",
      render: (r) => quantity(r, "quantity_on_hand"),
      numeric: true,
    },
    { label: "到期日期", render: (r) => val(r.expires_on) },
    { label: "效期状态", render: (r) => <Badge value={r.expiry_status} /> },
    {
      label: "操作",
      render: (r) => (
        <Go onClick={() => trace("ingredient_batch", r.id)}>追溯</Go>
      ),
    },
  ];
  const ingCols: Col[] = [
    { label: "食材 / 编码", render: (r) => primary(r.name, r.code) },
    { label: "批次", render: (r) => r.batch_count, numeric: true },
    { label: "实物库存", render: (r) => quantity(r, "stock"), numeric: true },
    { label: "可领用量", render: (r) => quantity(r, "usable"), numeric: true },
    { label: "过期量", render: (r) => quantity(r, "expired"), numeric: true },
    {
      label: "库存下限",
      render: (r) => quantity(r, "low_stock_threshold"),
      numeric: true,
    },
    {
      label: "库存状态",
      render: (r) => (
        <span className={"badge " + (r.low ? "b-near" : "b-normal")}>
          <i />
          {r.low ? "低库存" : "充足"}
        </span>
      ),
    },
  ];
  return (
    <>
      <div className="metric-grid">
        {metrics.map((m, i) => (
          <button
            className={"metric metric-" + i}
            onClick={() => {
              setQ("");
              m.click();
            }}
            key={m.label}
          >
            <div>
              <span>{m.label}</span>
              <m.icon size={20} strokeWidth={1.6} />
            </div>
            <strong>
              {m.value}
              <small>{m.unit}</small>
            </strong>
          </button>
        ))}
      </div>
      <section className="panel">
        <div className="panel-head">
          <h2>库存台账</h2>
          <span className="caption">按基本单位核算</span>
        </div>
        <div className="tabs inset">
          {[
            ["batches", "批次明细"],
            ["ingredients", "食材汇总"],
          ].map(([k, l]) => (
            <button
              key={k}
              className={mode === k ? "selected" : ""}
              onClick={() => {
                setMode(k);
                setState("");
                setQ("");
              }}
            >
              {l}
            </button>
          ))}
        </div>
        <div className="filters">
          <SearchBox
            value={q}
            onChange={setQ}
            hint={
              mode === "batches"
                ? "搜索食材、内部批号或来源"
                : "搜索食材名称或编码"
            }
          />
          <select
            aria-label="库存筛选"
            value={state}
            onChange={(e) => setState(e.target.value)}
          >
            <option value="">全部状态</option>
            {(mode === "batches"
              ? [
                  ["inStock", "仅在库批次"],
                  ["NORMAL", "有效"],
                  ["NEAR", "临期"],
                  ["EXPIRED", "过期"],
                ]
              : [["low", "低库存"]]
            ).map(([k, l]) => (
              <option key={k} value={k}>
                {l}
              </option>
            ))}
          </select>
          <small>{visible.length} 条记录</small>
        </div>
        <Grid
          data={visible}
          columns={mode === "batches" ? batchCols : ingCols}
          empty="没有符合条件的库存记录"
        />
      </section>
    </>
  );
}
export type TraceChoice = { kind: string; id: string };
type TraceData = Record<string, Row[]>;
export function Trace({
  db,
  user,
  edit,
  initial,
}: {
  db: Store;
  user: PageProps["user"];
  edit: PageProps["edit"];
  initial: TraceChoice;
}) {
  const [kind, setKind] = useState(initial.kind),
    [id, setId] = useState(initial.id),
    [selected, setSelected] = useState(initial);
  const [result, setResult] = useState<TraceData | null>(null),
    [error, setError] = useState(""),
    [busy, setBusy] = useState(false),
    [owner, setOwner] = useState(""),
    [item, setItem] = useState<Row | null>(null);
  useEffect(() => {
    if (!selected.id) return;
    let current = true;
    setError("");
    setResult(null);
    setBusy(true);
    setOwner("");
    api<TraceData>("trace?" + new URLSearchParams(selected))
      .then((x) => {
        if (current) setResult(x);
      })
      .catch((e) => {
        if (current) setError(e.message);
      })
      .finally(() => {
        if (current) setBusy(false);
      });
    return () => {
      current = false;
    };
  }, [selected, db]);
  const modes = [
    ["source_lot", "来源批号"],
    ["ingredient_batch", "库存批次"],
    ["production_run", "制作编号"],
  ];
  const selectedRows = rows(db, kind);
  const canonical = selected.id
    ? find(db, selected.kind, selected.id)
    : undefined;
  const summary = result && [
    { label: "来源批号", value: result.sources?.length, icon: Sprout },
    { label: "运输单", value: result.shipments?.length, icon: Truck },
    { label: "验收单", value: result.receipts?.length, icon: Archive },
    { label: "库存批次", value: result.batches?.length, icon: Layers3 },
  ];
  const events = (result?.events || [])
    .filter(
      (e) =>
        !owner ||
        [e.actor_user_id, e.responsible_user_id].map(val).includes(owner),
    )
    .slice()
    .sort(
      (a, b) =>
        val(a.occurred_at).localeCompare(val(b.occurred_at)) ||
        Number(a.id) - Number(b.id),
    );
  const openRef = (r: Row) => (
    <ToolButton onClick={() => setItem(r)}>原始记录</ToolButton>
  );
  const grouped = [
    ["sources", "来源批号"],
    ["shipments", "运输单"],
    ["nodes", "运输节点"],
    ["receipts", "验收单"],
    ["batches", "库存批次"],
    ["documents", "库存单据"],
    ["runs", "制作记录"],
  ];
  return (
    <>
      <section className="panel trace-query">
        <h2>查询追溯链</h2>
        <form
          className="query-row"
          onSubmit={(e) => {
            e.preventDefault();
            setSelected({ kind, id });
          }}
        >
          <label className="field">
            <span>查询方向</span>
            <select
              value={kind}
              onChange={(e) => {
                setKind(e.target.value);
                setId("");
              }}
            >
              {modes.map(([k, l]) => (
                <option key={k} value={k}>
                  {l}
                </option>
              ))}
            </select>
          </label>
          <label className="field">
            <span>单据或批号</span>
            <select required value={id} onChange={(e) => setId(e.target.value)}>
              <option value="">请选择编号</option>
              {selectedRows.map((r) => (
                <option key={val(r.id)} value={val(r.id)}>
                  {title(r)}
                  {r.product_name ? " · " + r.product_name : ""}
                </option>
              ))}
            </select>
          </label>
          <button className="primary">
            <Search size={15} />
            查询
          </button>
        </form>
        <ErrorLine text={error} />
      </section>
      {busy && <p className="hint">正在读取追溯记录…</p>}
      {result && (
        <>
          <section className="panel trace-result">
            <div className="panel-head">
              <h2>
                {title(canonical)} <span className="caption">关联单据</span>
              </h2>
            </div>
            <div className="trail">
              {summary?.map((s) => (
                <div key={s.label}>
                  <s.icon size={18} />
                  <strong>{s.value || 0}</strong>
                  <span>{s.label}</span>
                </div>
              ))}
            </div>
            <div className="ledger-groups">
              {grouped.map(([k, l]) => (
                <details key={k}>
                  <summary>
                    {l}
                    <b>{(result[k] || []).length}</b>
                  </summary>
                  <div className="chips">
                    {(result[k] || []).map((r) => (
                      <button key={val(r.id)} onClick={() => setItem(r)}>
                        {k === "nodes"
                          ? status(r.event_type) + " · " + val(r.location)
                          : title(r)}{" "}
                        <ArrowUpRight size={13} />
                      </button>
                    ))}
                  </div>
                </details>
              ))}
            </div>
          </section>
          <section className="panel">
            <div className="panel-head">
              <h2>用料与库存去向</h2>
            </div>
            <Grid
              data={result.usage || []}
              columns={[
                { label: "库存批次", render: (r) => r.batch_code },
                { label: "库存单号", render: (r) => r.document_no },
                { label: "类型", render: (r) => <Badge value={r.type} /> },
                {
                  label: "数量",
                  numeric: true,
                  render: (r) => {
                    const b = (result.batches || []).find(
                      (b) => b.batch_code === r.batch_code,
                    );
                    return number(r.quantity) + " " + unit(b?.base_unit);
                  },
                },
                { label: "制作编号", render: (r) => r.production_no || "—" },
                {
                  label: "经办人",
                  render: (r) => name(db, "app_user", r.handled_by),
                },
                { label: "入账时间", render: (r) => time(r.posted_at) },
              ]}
            />
          </section>
          <section className="panel">
            <div className="panel-head">
              <h2>责任时间线</h2>
              <select
                value={owner}
                onChange={(e) => setOwner(e.target.value)}
                aria-label="按责任人筛选"
              >
                <option value="">全部人员</option>
                {rows(db, "app_user").map((u) => (
                  <option key={val(u.id)} value={val(u.id)}>
                    {title(u)}
                  </option>
                ))}
              </select>
            </div>
            <div className="timeline padded">
              {events.length === 0 && (
                <p className="hint">暂无对应的责任记录</p>
              )}
              {events.map((e) => (
                <article key={val(e.id)}>
                  <small>{time(e.occurred_at)}</small>
                  <b>{status(e.event_type)}</b>
                  <p>{val(e.detail)}</p>
                  <div className="event-meta">
                    操作{" "}
                    <button onClick={() => setOwner(val(e.actor_user_id))}>
                      {e.actor_name_snapshot ||
                        name(db, "app_user", e.actor_user_id)}
                    </button>
                    　负责{" "}
                    <button
                      onClick={() => setOwner(val(e.responsible_user_id))}
                    >
                      {e.responsible_name_snapshot ||
                        name(db, "app_user", e.responsible_user_id)}
                    </button>
                    　录入 {time(e.recorded_at)}　{openRef(e)}{" "}
                    {(user.role === "ADMIN" ||
                      val(user.id) === val(e.actor_user_id)) && (
                      <ToolButton
                        onClick={() =>
                          edit({
                            action: "correct_event",
                            heading: "追加责任记录更正",
                            fixed: { id: e.id },
                            fields: [{ key: "note", label: "更正原因和内容" }],
                            button: "提交更正",
                          })
                        }
                      >
                        更正
                      </ToolButton>
                    )}
                  </div>
                </article>
              ))}
            </div>
          </section>
        </>
      )}
      {item && (
        <Modal
          title={"记录详情 · " + title(item)}
          onClose={() => setItem(null)}
        >
          <div className="form-body">
            <Details db={db} r={item} />
          </div>
        </Modal>
      )}
    </>
  );
}
const dims = [
  ["ingredient_id", "食材", "ingredient"],
  ["supplier_id", "供应商", "supplier"],
  ["origin_id", "产地", "origin_site"],
  ["season_label", "供应季节", "season"],
];
export function Stats({ db }: { db: Store }) {
  const [filter, setFilter] = useState<Record<string, string>>({}),
    [criteria, setCriteria] = useState<Record<string, string>>({}),
    [data, setData] = useState<Row[]>([]),
    [busy, setBusy] = useState(false),
    [error, setError] = useState("");
  useEffect(() => {
    let here = true;
    setBusy(true);
    setError("");
    api<{ rows: Row[] }>(
      "stats?" +
        new URLSearchParams(Object.entries(criteria).filter(([, v]) => v)),
    )
      .then((x) => {
        if (here) setData(x.rows);
      })
      .catch((e) => {
        if (here) {
          setError(e.message);
          setData([]);
        }
      })
      .finally(() => {
        if (here) setBusy(false);
      });
    return () => {
      here = false;
    };
  }, [criteria, db]);
  const season = Array.from(
    new Set(
      rows(db, "source_lot")
        .map((r) => val(r.season_label))
        .filter(Boolean),
    ),
  );
  const measure = (k: string, l: string): Col => ({
    label: l,
    numeric: true,
    render: (r) => number(r[k]),
  });
  return (
    <>
      <section className="panel">
        <div className="panel-head">
          <h2>筛选条件</h2>
          <SlidersHorizontal size={17} />
        </div>
        <form
          className="stats-form"
          onSubmit={(e) => {
            e.preventDefault();
            setCriteria({ ...filter });
          }}
        >
          {dims.map(([k, l, t]) => (
            <label className="field" key={k}>
              <span>{l}</span>
              <select
                value={filter[k] || ""}
                onChange={(e) => setFilter({ ...filter, [k]: e.target.value })}
              >
                <option value="">全部{l}</option>
                {(t === "season"
                  ? season.map((s) => [s, s])
                  : rows(db, t).map((r) => [val(r.id), title(r)])
                ).map(([id, name]) => (
                  <option key={id} value={id}>
                    {name}
                  </option>
                ))}
              </select>
            </label>
          ))}
          {[
            ["start", "开始日期"],
            ["end", "结束日期"],
          ].map(([k, l]) => (
            <label key={k} className="field">
              <span>{l}</span>
              <input
                type="date"
                max={k === "start" ? filter.end : undefined}
                min={k === "end" ? filter.start : undefined}
                value={filter[k] || ""}
                onChange={(e) => setFilter({ ...filter, [k]: e.target.value })}
              />
            </label>
          ))}
          <div className="actions">
            <button className="primary">
              <Search size={15} />
              查询
            </button>
            <button
              type="button"
              className="secondary"
              onClick={() => {
                setFilter({});
                setCriteria({});
              }}
            >
              重置
            </button>
          </div>
        </form>
        <ErrorLine text={error} />
      </section>
      <section className="panel">
        <div className="panel-head">
          <h2>库存与消耗</h2>
          <span className="caption">
            {busy ? "正在查询…" : "按食材和单位汇总"}
          </span>
        </div>
        <Grid
          data={data}
          columns={[
            {
              label: "食材",
              render: (r) => primary(r.ingredient_name, unit(r.base_unit)),
            },
            measure("stock", "当前库存"),
            measure("available", "可领用"),
            measure("expired", "已过期"),
            measure("issued", "制作领用"),
            measure("wasted", "库存损耗"),
          ]}
        />
        <p className="panel-note">
          <ArrowDownLeft size={14} />
          库存取当前余额，领用与损耗取筛选期间内的入账量。
        </p>
      </section>
      <section className="panel">
        <div className="panel-head">
          <h2>到货与验收</h2>
          <CheckCircle2 size={17} />
        </div>
        <Grid
          data={data}
          columns={[
            {
              label: "食材",
              render: (r) => primary(r.ingredient_name, unit(r.base_unit)),
            },
            measure("received", "实收"),
            measure("accepted", "合格入库"),
            measure("rejected", "验收拒收"),
            measure("shortage", "运输短缺"),
            {
              label: "合格率",
              numeric: true,
              render: (r) => {
                const pct =
                  Number(r.received) > 0
                    ? (100 * Number(r.accepted)) / Number(r.received)
                    : null;
                return pct === null ? (
                  "—"
                ) : (
                  <div className="ratio">
                    <i>
                      <span style={{ width: pct + "%" }} />
                    </i>
                    {pct.toFixed(1)}%
                  </div>
                );
              },
            },
          ]}
        />
        <p className="panel-note">
          <MapPin size={14} />
          短缺按运输单关闭时的差额记录，拒收按验收单记录。
        </p>
      </section>
    </>
  );
}
