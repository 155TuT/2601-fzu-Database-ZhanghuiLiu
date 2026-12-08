export type Scalar = string | number | boolean | null;
export type Row = Record<string, Scalar>;
export type User = {
  id: number;
  username: string;
  display_name: string;
  role: string;
};
export type Store = { business_date: string } & Record<string, Row[] | string>;
export type Payload = Record<string, unknown>;
export type Change = (action: string, body: Payload) => Promise<void>;
export type Tab =
  | "inventory"
  | "masters"
  | "sources"
  | "shipments"
  | "receipts"
  | "production"
  | "waste"
  | "trace"
  | "stats";
export type Field = {
  key: string;
  label: string;
  kind?:
    | "date"
    | "datetime-local"
    | "number"
    | "text"
    | "select"
    | "password"
    | "check";
  ref?: string;
  options?: [string, string][];
  optional?: boolean;
  initial?: string;
  step?: string;
  maxLength?: number;
};
export function rows(db: Store, table: string): Row[] {
  const data = db[table];
  return Array.isArray(data) ? data : [];
}
export function val(input: Scalar | undefined) {
  return input == null ? "" : String(input);
}
export function active(row: Row) {
  return row.is_active !== false && row.is_active !== "false";
}
export function find(db: Store, table: string, id: Scalar | undefined) {
  return rows(db, table).find((item) => val(item.id) === val(id));
}
export function title(row?: Row): string {
  if (!row) return "—";
  return val(
    row.display_name ||
      row.batch_code ||
      row.name ||
      row.site_name ||
      row.label ||
      row.lot_no ||
      row.shipment_no ||
      row.receipt_no ||
      row.production_no ||
      row.document_no ||
      row.id,
  );
}
export function name(db: Store, table: string, id: Scalar | undefined) {
  return title(find(db, table, id));
}
export function unit(value: Scalar | undefined) {
  return value === "piece" ? "个" : val(value);
}
export function number(value: Scalar | undefined) {
  if (value == null || value === "") return "—";
  return Number(value).toLocaleString("zh-CN", { maximumFractionDigits: 3 });
}
export function time(value: Scalar | undefined) {
  return val(value).replace("T", " ").slice(0, 19) || "—";
}
export function beijingNow() {
  const now = new Date();
  return new Date(now.getTime() + 8 * 3600000).toISOString().slice(0, 16);
}
export const statuses: Record<string, string> = {
  DRAFT: "草稿",
  CONFIRMED: "已确认",
  IN_TRANSIT: "运输中",
  ARRIVED: "已到货",
  CLOSED: "已关闭",
  INSPECTED: "已验收",
  CANCELLED: "已撤销",
  POSTED: "已入账",
  PLANNED: "已计划",
  IN_PROGRESS: "制作中",
  COMPLETED: "已完成",
  RECEIVE: "入库",
  ISSUE: "领用",
  WASTE: "损耗",
  NORMAL: "有效",
  NEAR: "临期",
  EXPIRED: "过期",
  ADMIN: "店长",
  CLERK: "店员",
  DISPATCH: "发货",
  DEPART: "发货",
  TRANSIT: "运输",
  ARRIVE: "到达",
  ARRIVAL: "到达",
  EXCEPTION: "异常",
  HANDLING: "处理",
  HANDOVER: "交接",
  CORRECTION: "更正",
  SOURCE_CONFIRMED: "确认来源",
  SHIPMENT_DISPATCHED: "确认发货",
  SHIPMENT_ARRIVED: "登记到货",
  SHIPMENT_CLOSED: "关闭运输",
  RECEIPT_INSPECTED: "验收确认",
  RECEIPT_POSTED: "验收入账",
  STOCK_POSTED: "库存入账",
  RUN_COMPLETED: "制作完成",
};
export const status = (s: Scalar | undefined) =>
  statuses[val(s)] || val(s) || "—";
export async function api<T>(url: string, payload?: Payload): Promise<T> {
  const res = await fetch("/api/" + url, {
    method: payload === undefined ? "GET" : "POST",
    credentials: "same-origin",
    cache: "no-store",
    ...(payload === undefined
      ? {}
      : {
          headers: { "Content-Type": "application/json" },
          body: JSON.stringify(payload),
        }),
  });
  const str = await res.text();
  let data;
  try {
    data = str ? JSON.parse(str) : {};
  } catch {
    throw Error("服务未返回有效数据（HTTP " + res.status + "）");
  }
  if (!res.ok) {
    if (res.status === 401 && url !== "login" && url !== "me")
      window.dispatchEvent(new Event("session-ended"));
    throw Error(
      data.error || data.message || "请求失败（HTTP " + res.status + "）",
    );
  }
  return data as T;
}
export const tables: Record<string, string> = {
  ingredient_category: "分类",
  ingredient: "食材",
  supplier: "供应商",
  origin_site: "产地",
  ingredient_season: "供应季节",
  app_user: "账号",
  source_lot: "来源批号",
  shipment: "运输单",
  receipt: "验收单",
  production_run: "制作记录",
  stock_document: "库存单据",
};
const t = (key: string, label: string, optional = false): Field => ({
  key,
  label,
  optional,
});
const f = (key: string, label: string, ref: string): Field => ({
  key,
  label,
  ref,
  kind: "select",
});
const d = (key: string, label: string, optional = false): Field => ({
  key,
  label,
  optional,
  kind: "date",
});
const dt = (key: string, label: string): Field => ({
  key,
  label,
  kind: "datetime-local",
});
const n = (
  key: string,
  label: string,
  initial?: string,
  step = "1",
): Field => ({ key, label, kind: "number", initial, step });
const options = (
  key: string,
  label: string,
  values: [string, string][],
): Field => ({ key, label, kind: "select", options: values });
const enabled: Field = {
  key: "is_active",
  label: "启用资料",
  kind: "check",
  initial: "true",
};
export const field = { t, f, d, dt, n, options };
export const schema: Record<string, Field[]> = {
  ingredient_category: [
    t("name", "分类名称"),
    t("description", "说明", true),
    enabled,
  ],
  ingredient: [
    t("code", "食材编码"),
    t("name", "食材名称"),
    f("category_id", "食材分类", "ingredient_category"),
    options("base_unit", "基本单位", [
      ["g", "克（g）"],
      ["mL", "毫升（mL）"],
      ["piece", "个"],
    ]),
    n("warning_days", "临期提前天数", "3"),
    n("low_stock_threshold", "低库存阈值", "0", "0.001"),
    enabled,
  ],
  supplier: [
    t("code", "供应商编码"),
    t("name", "供应商名称"),
    t("contact_name", "联系人", true),
    t("contact_phone", "联系电话", true),
    t("address", "联系地址", true),
    f("purchase_owner_id", "采购负责人", "app_user"),
    enabled,
  ],
  origin_site: [
    t("code", "产地编码"),
    t("site_name", "产地名称"),
    t("country", "国家", true),
    t("province", "省份", true),
    t("city", "城市", true),
    t("producer_name", "生产者", true),
    t("source_note", "资料依据", true),
    enabled,
  ],
  ingredient_season: [
    f("ingredient_id", "食材", "ingredient"),
    f("origin_id", "产地", "origin_site"),
    t("label", "季节名称"),
    n("start_month", "起始月", "1"),
    n("end_month", "结束月", "12"),
    d("valid_from", "生效日期"),
    d("valid_to", "终止日期"),
    t("source_note", "规则依据", true),
    enabled,
  ],
  app_user: [
    t("username", "登录名"),
    t("display_name", "姓名"),
    { key: "password", label: "密码", kind: "password" },
    options("role", "账号角色", [
      ["CLERK", "店员"],
      ["ADMIN", "店长"],
    ]),
    enabled,
  ],
  source_lot: [
    t("lot_no", "供应商批号"),
    f("ingredient_id", "食材", "ingredient"),
    f("supplier_id", "供应商", "supplier"),
    f("origin_id", "产地", "origin_site"),
    d("harvested_on", "采收日期", true),
    d("produced_on", "生产日期", true),
    d("expires_on", "到期日期"),
    f("purchase_owner_id", "采购负责人", "app_user"),
  ],
  shipment: [
    t("shipment_no", "运输单号"),
    f("supplier_id", "供应商", "supplier"),
    t("carrier_name", "承运方"),
    t("tracking_no", "运单号"),
    t("carrier_contact", "承运联系人", true),
    dt("expected_arrival_at", "预计到货时间"),
    f("logistics_owner_id", "物流负责人", "app_user"),
  ],
  receipt: [
    t("receipt_no", "验收单号"),
    f("shipment_id", "到货运输单", "shipment"),
    dt("received_at", "收货时间"),
    f("received_by", "收货人", "app_user"),
    f("warehouse_owner_id", "库管负责人", "app_user"),
  ],
  production_run: [
    t("production_no", "制作编号"),
    t("product_name", "甜品名称"),
    f("maker_id", "制作负责人", "app_user"),
    dt("planned_at", "计划制作时间"),
  ],
  ISSUE: [
    t("document_no", "领用单号"),
    f("production_run_id", "制作记录", "production_run"),
    f("handled_by", "领用人", "app_user"),
    t("purpose", "用途"),
  ],
  WASTE: [
    t("document_no", "损耗单号"),
    f("handled_by", "处理人", "app_user"),
    t("waste_reason", "损耗原因"),
    t("disposal_note", "处理方式"),
    t("purpose", "处理说明", true),
  ],
};
export const lineSchema: Record<string, Field[]> = {
  shipment: [
    f("source_lot_id", "已确认来源", "source_lot"),
    n("shipped_quantity", "发货量", undefined, "0.001"),
  ],
  receipt: [
    f("shipment_line_id", "运输明细", "shipment_line"),
    n("delivered_quantity", "实收量", undefined, "0.001"),
    n("accepted_quantity", "合格量", undefined, "0.001"),
    n("rejected_quantity", "拒收量", "0", "0.001"),
    t("inspection_note", "检查结果"),
    t("reject_reason", "拒收原因", true),
    t("batch_code", "内部批号", true),
    t("storage_location", "存放位置", true),
  ],
  ISSUE: [
    f("batch_id", "领用批次", "inventory"),
    n("quantity", "用量", undefined, "0.001"),
  ],
  WASTE: [
    f("batch_id", "库存批次", "inventory"),
    n("quantity", "损耗量", undefined, "0.001"),
  ],
};
export const lineTables: Record<string, [string, string]> = {
  shipment: ["shipment_line", "shipment_id"],
  receipt: ["receipt_line", "receipt_id"],
  ISSUE: ["stock_document_line", "document_id"],
  WASTE: ["stock_document_line", "document_id"],
};
