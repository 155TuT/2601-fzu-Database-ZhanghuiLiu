import { useEffect, useRef, useState, type ReactNode } from "react";
import {
  AlertCircle,
  ArrowRight,
  Check,
  ChevronDown,
  ClipboardList,
  Plus,
  Search,
  Trash2,
  X,
} from "lucide-react";
import {
  type Change,
  type Field,
  type Payload,
  type Row,
  type Scalar,
  type Store,
  type User,
  active,
  beijingNow,
  find,
  lineSchema,
  lineTables,
  name,
  number,
  rows,
  schema,
  status,
  tables,
  title,
  unit,
  val,
} from "./model";

export function Badge({ value }: { value: Scalar | undefined }) {
  return (
    <span className={"badge b-" + val(value).toLowerCase()}>
      <i />
      {status(value)}
    </span>
  );
}
export function SearchBox({
  value,
  onChange,
  hint = "搜索名称或编号",
}: {
  value: string;
  onChange: (value: string) => void;
  hint?: string;
}) {
  return (
    <label className="search">
      <Search size={15} />
      <input
        aria-label={hint}
        placeholder={hint}
        value={value}
        onChange={(e) => onChange(e.target.value)}
      />
      {value && (
        <button
          type="button"
          onClick={() => onChange("")}
          aria-label="清空搜索"
        >
          <X size={13} />
        </button>
      )}
    </label>
  );
}
export type Col = {
  label: string;
  render: (r: Row) => ReactNode;
  numeric?: boolean;
};
export function Grid({
  data,
  columns,
  empty = "暂无记录",
}: {
  data: Row[];
  columns: Col[];
  empty?: string;
}) {
  return (
    <div className="table-scroll">
      <table>
        <thead>
          <tr>
            {columns.map((c) => (
              <th key={c.label} className={c.numeric ? "num" : ""}>
                {c.label}
              </th>
            ))}
          </tr>
        </thead>
        <tbody>
          {data.map((r, i) => (
            <tr key={val(r.id) || i}>
              {columns.map((c) => (
                <td key={c.label} className={c.numeric ? "num" : ""}>
                  {c.render(r)}
                </td>
              ))}
            </tr>
          ))}
        </tbody>
      </table>
      {!data.length && (
        <div className="empty">
          <ClipboardList size={27} />
          <span>{empty}</span>
        </div>
      )}
    </div>
  );
}
export const primary = (line: ReactNode, sub?: ReactNode) => (
  <span className="cell-primary">
    <strong>{line}</strong>
    {sub && <small>{sub}</small>}
  </span>
);
export function ErrorLine({ text }: { text: string }) {
  return text ? (
    <div className="err" role="alert">
      <AlertCircle size={16} />
      {text}
    </div>
  ) : null;
}
export function Modal({
  title,
  children,
  onClose,
}: {
  title: string;
  children: ReactNode;
  onClose: () => void;
}) {
  const ref = useRef<HTMLDialogElement>(null);
  useEffect(() => {
    const el = ref.current;
    el?.showModal();
    return () => el?.close();
  }, []);
  return (
    <dialog
      className="dialog"
      ref={ref}
      onCancel={(e) => {
        e.preventDefault();
        onClose();
      }}
    >
      <header>
        <h2>{title}</h2>
        <button type="button" className="icon" title="关闭" onClick={onClose}>
          <X size={19} />
        </button>
      </header>
      {children}
    </dialog>
  );
}
function choices(
  field: Field,
  db: Store,
  head: Row,
  kind: string,
  selected: Scalar | undefined,
): [string, string][] {
  if (!field.ref) return field.options || [];
  let list = rows(db, field.ref).filter(
    (r) => active(r) || val(r.id) === val(selected),
  );
  if (field.ref === "source_lot")
    list = list.filter(
      (r) =>
        r.status === "CONFIRMED" &&
        val(r.supplier_id) === val(head.supplier_id),
    );
  if (field.ref === "shipment")
    list = list.filter(
      (r) => r.status === "ARRIVED" || val(r.id) === val(selected),
    );
  if (field.ref === "shipment_line")
    list = list.filter((r) => val(r.shipment_id) === val(head.shipment_id));
  if (field.ref === "production_run")
    list = list.filter(
      (r) => r.status !== "COMPLETED" || val(r.id) === val(selected),
    );
  if (field.ref === "inventory")
    list = list
      .filter(
        (r) =>
          (Number(r.quantity_on_hand) > 0 &&
            (kind !== "ISSUE" || r.expiry_status !== "EXPIRED")) ||
          val(r.id) === val(selected),
      )
      .sort(
        (a, b) =>
          val(a.expires_on).localeCompare(val(b.expires_on)) ||
          Number(a.id) - Number(b.id),
      );
  return list.map((r) => {
    let label = title(r);
    if (field.ref === "source_lot")
      label += " · " + name(db, "ingredient", r.ingredient_id);
    if (field.ref === "production_run") label += " · " + val(r.product_name);
    if (field.ref === "shipment_line") {
      const lot = find(db, "source_lot", r.source_lot_id);
      label =
        title(lot) +
        " · " +
        name(db, "ingredient", lot?.ingredient_id) +
        " · 发货 " +
        number(r.shipped_quantity) +
        " " +
        unit(find(db, "ingredient", lot?.ingredient_id)?.base_unit);
    }
    if (field.ref === "inventory")
      label +=
        " · " +
        val(r.ingredient_name) +
        " · " +
        number(r.quantity_on_hand) +
        " " +
        unit(r.base_unit) +
        " · " +
        val(r.expires_on) +
        " 到期";
    return [val(r.id), label];
  });
}
export function Control({
  field,
  value,
  set,
  options,
}: {
  field: Field;
  value: string;
  set: (s: string) => void;
  options?: [string, string][];
}) {
  if (field.kind === "check")
    return (
      <label className="check">
        <input
          type="checkbox"
          checked={value === "true"}
          onChange={(e) => set(String(e.target.checked))}
        />
        {field.label}
      </label>
    );
  return (
    <label className="field">
      <span>
        {field.label}
        {field.optional && <small>选填</small>}
      </span>
      {field.kind === "select" ? (
        <div className="select">
          <select
            required={!field.optional}
            value={value}
            onChange={(e) => set(e.target.value)}
          >
            <option value="">请选择</option>
            {(options || field.options || []).map(([v, l]) => (
              <option key={v} value={v}>
                {l}
              </option>
            ))}
          </select>
          <ChevronDown size={14} />
        </div>
      ) : (
        <input
          type={field.kind || "text"}
          step={field.step}
          maxLength={field.maxLength}
          value={value}
          required={!field.optional}
          autoComplete={field.kind === "password" ? "new-password" : "off"}
          onChange={(e) => set(e.target.value)}
        />
      )}
    </label>
  );
}
function initial(fields: Field[], row: Row, user: User): Row {
  const result: Row = {};
  for (const f of fields) {
    let s = val(row[f.key]);
    if (f.kind === "datetime-local")
      s = s ? s.replace(" ", "T").slice(0, 16) : beijingNow();
    if (!s && f.ref === "app_user") s = String(user.id);
    result[f.key] = s || f.initial || "";
  }
  return result;
}
function values(fields: Field[], row: Row): Payload {
  const output: Payload = {};
  for (const f of fields) {
    let s = val(row[f.key]).trim();
    if (!s && f.kind === "password") continue;
    if (f.kind === "datetime-local" && s.length === 16) s += ":00";
    output[f.key] = f.kind === "check" ? s === "true" : s || null;
  }
  return output;
}
export type FormArgs = {
  table?: string;
  row?: Row;
  action?: string;
  fixed?: Payload;
  fields?: Field[];
  heading?: string;
  button?: string;
};
export function Editor({
  args,
  db,
  user,
  change,
  onClose,
}: {
  args: FormArgs;
  db: Store;
  user: User;
  change: Change;
  onClose: () => void;
}) {
  const { table = "", row = {}, action = "save", fixed = {} } = args;
  const fields = (args.fields || schema[table] || []).map((f) =>
    row.id && f.kind === "password" ? { ...f, optional: true } : f,
  );
  const detailFields = lineSchema[table] || [];
  const [head, setHead] = useState<Row>(() => initial(fields, row, user));
  const [lines, setLines] = useState<Row[]>(() => {
    if (!detailFields.length) return [];
    const [child, key] = lineTables[table];
    const old = rows(db, child).filter(
      (r) => row.id && val(r[key]) === val(row.id),
    );
    return (old.length ? old : [{}]).map((r) => initial(detailFields, r, user));
  });
  const [error, setError] = useState(""),
    [busy, setBusy] = useState(false);
  const submit = async (e: React.FormEvent) => {
    e.preventDefault();
    if (busy) return;
    setError("");
    if (table === "source_lot" && !head.harvested_on && !head.produced_on) {
      setError("请填写采收日期或生产日期。");
      return;
    }
    if (detailFields.length && !lines.length) {
      setError("请至少添加一条明细。");
      return;
    }
    const docType = table === "WASTE" || table === "ISSUE";
    const data: Payload = {
      ...(table ? { table: docType ? "stock_document" : table } : {}),
      ...(docType ? { type: table } : {}),
      ...(row.id ? { id: row.id } : {}),
      ...fixed,
      ...values(fields, head),
    };
    if (detailFields.length)
      data.lines = lines.map((l) => values(detailFields, l));
    setBusy(true);
    try {
      await change(action, data);
      onClose();
    } catch (ex) {
      setError((ex as Error).message);
    } finally {
      setBusy(false);
    }
  };
  const changeHead = (key: string, s: string) => {
    if (
      (table === "shipment" && key === "supplier_id") ||
      (table === "receipt" && key === "shipment_id")
    )
      setLines(
        lines.map((l) => ({
          ...l,
          [table === "shipment" ? "source_lot_id" : "shipment_line_id"]: "",
        })),
      );
    setHead({ ...head, [key]: s });
  };
  return (
    <Modal
      title={
        args.heading ||
        (row.id ? "编辑" : "新增") + (tables[table] || status(table) + "单")
      }
      onClose={() => {
        if (!busy) onClose();
      }}
    >
      <form onSubmit={submit}>
        <section className="form-body">
          <div className="form-grid">
            {fields.map((f) => (
              <Control
                key={f.key}
                field={f}
                value={val(head[f.key])}
                options={choices(f, db, head, table, head[f.key])}
                set={(s) => changeHead(f.key, s)}
              />
            ))}
          </div>
          {detailFields.length > 0 && (
            <section className="line-group">
              <h3>单据明细</h3>
              {table === "ISSUE" && (
                <p className="hint">
                  可领用批次按到期日排列，优先使用先到期的食材。
                </p>
              )}
              {lines.map((l, i) => (
                <div key={i} className="line">
                  <div className="line-head">
                    <b>明细 {i + 1}</b>
                    <button
                      type="button"
                      className="icon"
                      aria-label={"删除明细 " + (i + 1)}
                      onClick={() => setLines(lines.filter((_, j) => j !== i))}
                    >
                      <Trash2 size={15} />
                    </button>
                  </div>
                  <div className="form-grid">
                    {detailFields.map((f) => (
                      <Control
                        key={f.key}
                        field={f}
                        value={val(l[f.key])}
                        options={choices(f, db, head, table, l[f.key])}
                        set={(s) =>
                          setLines(
                            lines.map((prev, j) =>
                              i === j ? { ...prev, [f.key]: s } : prev,
                            ),
                          )
                        }
                      />
                    ))}
                  </div>
                </div>
              ))}
              <button
                type="button"
                className="secondary"
                onClick={() =>
                  setLines([...lines, initial(detailFields, {}, user)])
                }
              >
                <Plus size={15} />
                添加明细
              </button>
            </section>
          )}
          <ErrorLine text={error} />
        </section>
        <footer>
          <button
            type="button"
            disabled={busy}
            className="secondary"
            onClick={onClose}
          >
            取消
          </button>
          <button disabled={busy} className="primary">
            <Check size={16} />
            {busy ? "处理中…" : args.button || "保存"}
          </button>
        </footer>
      </form>
    </Modal>
  );
}
export function ToolButton({
  children,
  onClick,
}: {
  children: ReactNode;
  onClick: () => void;
}) {
  return (
    <button type="button" className="row-action" onClick={onClick}>
      {children}
    </button>
  );
}
export function Go({
  children,
  onClick,
}: {
  children: ReactNode;
  onClick: () => void;
}) {
  return (
    <button type="button" className="textlink" onClick={onClick}>
      {children}
      <ArrowRight size={14} />
    </button>
  );
}
