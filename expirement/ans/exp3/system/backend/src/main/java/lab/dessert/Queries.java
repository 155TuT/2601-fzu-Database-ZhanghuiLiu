package lab.dessert;

import static lab.dessert.Store.*;

import java.util.*;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;

@Service
@Transactional(
    readOnly = true,
    isolation = org.springframework.transaction.annotation.Isolation.REPEATABLE_READ)
class Queries {
  final Store db;

  Queries(Store db) {
    this.db = db;
  }

  Object today() {
    return db.one("SELECT CURRENT_DATE AS d").get("d");
  }

  Map<String, Object> data() {
    var out = new LinkedHashMap<String, Object>();
    for (String t : TABLES) {
      String cols = t.equals("app_user") ? "id,username,display_name,role,is_active" : "*";
      out.put(t, db.rows("SELECT " + cols + " FROM " + t + " ORDER BY id"));
    }
    out.put("business_date", today());
    out.put("inventory", db.rows("SELECT * FROM inventory ORDER BY expires_on,id"));
    return out;
  }

  static String in(Set<Long> ids, List<Object> args) {
    if (ids.isEmpty()) return "(NULL)";
    args.addAll(ids);
    return "(" + String.join(",", Collections.nCopies(ids.size(), "?")) + ")";
  }

  static Set<Long> ids(List<Map<String, Object>> rows, String key) {
    var set = new LinkedHashSet<Long>();
    for (var r : rows) if (r.get(key) != null) set.add(id(r, key));
    return set;
  }

  List<Map<String, Object>> by(String table, String col, Set<Long> values) {
    var p = new ArrayList<Object>();
    return db.rows(
        "SELECT * FROM " + table + " WHERE " + col + " IN " + in(values, p) + " ORDER BY id",
        p.toArray());
  }

  Map<String, Object> trace(String kind, long key) {
    require(Set.of("source_lot", "ingredient_batch", "production_run").contains(kind), "未知的追溯入口");
    db.row(kind, key, false);
    var picked = Set.of(key);
    List<Map<String, Object>> batches;
    if (kind.equals("source_lot")) batches = by("inventory", "source_lot_id", picked);
    else if (kind.equals("ingredient_batch")) batches = by("inventory", "id", picked);
    else
      batches =
          db.rows(
              """
SELECT DISTINCT v.* FROM inventory v JOIN stock_document_line l ON l.batch_id=v.id
JOIN stock_document d ON d.id=l.document_id WHERE d.production_run_id=? AND d.status='POSTED' ORDER BY v.id
""",
              key);
    Set<Long> lots = kind.equals("source_lot") ? picked : ids(batches, "source_lot_id");
    var shipments = ids(batches, "shipment_id");
    var receipts = ids(batches, "receipt_id");
    if (kind.equals("source_lot")) {
      var sl = by("shipment_line", "source_lot_id", lots);
      shipments.addAll(ids(sl, "shipment_id"));
      receipts.addAll(ids(by("receipt_line", "shipment_line_id", ids(sl, "id")), "receipt_id"));
    }
    var batchIds = ids(batches, "id");
    var p = new ArrayList<Object>();
    var usage =
        db.rows(
            """
SELECT l.batch_id,b.batch_code,l.quantity,d.id AS document_id,d.document_no,d.type,d.handled_by,d.posted_by,d.posted_at,
d.production_run_id,r.production_no,d.waste_reason,d.disposal_note
FROM stock_document_line l JOIN stock_document d ON d.id=l.document_id JOIN ingredient_batch b ON b.id=l.batch_id
LEFT JOIN production_run r ON r.id=d.production_run_id
WHERE d.status='POSTED' AND l.batch_id IN """
                + " "
                + in(batchIds, p)
                + (kind.equals("production_run")
                    ? " AND (d.type='RECEIVE' OR d.production_run_id=?)"
                    : "")
                + " ORDER BY d.posted_at,d.id,l.id",
            add(p, kind.equals("production_run") ? key : null));
    var docs = ids(usage, "document_id");
    var runs = ids(usage, "production_run_id");
    if (kind.equals("production_run")) runs.add(key);
    var filters = new ArrayList<String>();
    p.clear();
    for (var e :
        List.of(
            Map.entry("source_lot_id", lots),
            Map.entry("shipment_id", shipments),
            Map.entry("receipt_id", receipts),
            Map.entry("batch_id", batchIds),
            Map.entry("document_id", docs),
            Map.entry("production_run_id", runs)))
      filters.add(e.getKey() + " IN " + in(e.getValue(), p));
    var out = new LinkedHashMap<String, Object>();
    out.put("sources", by("source_lot", "id", lots));
    out.put("shipments", by("shipment", "id", shipments));
    out.put("nodes", by("shipment_event", "shipment_id", shipments));
    out.put("receipts", by("receipt", "id", receipts));
    out.put("batches", batches);
    out.put("documents", by("stock_document", "id", docs));
    out.put("runs", by("production_run", "id", runs));
    out.put("usage", usage);
    out.put(
        "events",
        db.rows(
            "SELECT * FROM trace_event WHERE "
                + String.join(" OR ", filters)
                + " ORDER BY occurred_at,recorded_at,id",
            p.toArray()));
    return out;
  }

  static Object[] add(List<Object> values, Object last) {
    if (last != null) values.add(last);
    return values.toArray();
  }

  Map<String, Object> stats(Map<String, String> params) {
    var p = new ArrayList<Object>();
    var restrictions = new ArrayList<String>();
    for (String k : List.of("ingredient_id", "supplier_id", "origin_id", "season_label")) {
      var v = params.get(k);
      if (v == null || v.isBlank()) continue;
      restrictions.add("s." + k + "=?");
      p.add(k.endsWith("_id") ? Long.parseLong(v) : v);
    }
    var start = params.get("start");
    var end = params.get("end");
    require(
        start == null
            || start.isBlank()
            || end == null
            || end.isBlank()
            || !java.time.LocalDate.parse(start).isAfter(java.time.LocalDate.parse(end)),
        "统计开始日应早于或等于结束日");
    String inventory =
        """
SELECT v.ingredient_id,SUM(v.quantity_on_hand) AS stock,SUM(CASE WHEN v.expiry_status<>'EXPIRED' THEN v.quantity_on_hand ELSE 0 END) AS available,
SUM(CASE WHEN v.expiry_status='EXPIRED' THEN v.quantity_on_hand ELSE 0 END) AS expired FROM inventory v JOIN scope s ON s.id=v.source_lot_id GROUP BY v.ingredient_id
""";
    String movements =
        """
SELECT s.ingredient_id,SUM(CASE WHEN d.type='ISSUE' THEN l.quantity ELSE 0 END) AS issued,
SUM(CASE WHEN d.type='WASTE' THEN l.quantity ELSE 0 END) AS wasted FROM stock_document_line l
JOIN stock_document d ON d.id=l.document_id JOIN inventory v ON v.id=l.batch_id JOIN scope s ON s.id=v.source_lot_id
WHERE d.status='POSTED'
"""
            + dateRange("d.posted_at", start, end, p)
            + " GROUP BY s.ingredient_id";
    String receipts =
        """
SELECT s.ingredient_id,SUM(l.delivered_quantity) AS received,SUM(l.accepted_quantity) AS accepted,SUM(l.rejected_quantity) AS rejected
FROM receipt_line l JOIN receipt r ON r.id=l.receipt_id JOIN shipment_line sl ON sl.id=l.shipment_line_id
JOIN scope s ON s.id=sl.source_lot_id WHERE r.status='POSTED'
"""
            + dateRange("r.posted_at", start, end, p)
            + " GROUP BY s.ingredient_id";
    String shortage =
        """
SELECT s.ingredient_id,SUM(sl.shortage_quantity) AS shortage FROM shipment_line sl JOIN scope s ON s.id=sl.source_lot_id
JOIN shipment sh ON sh.id=sl.shipment_id JOIN (SELECT shipment_id,MIN(occurred_at) AS closed_at FROM trace_event
WHERE event_type='运输结单' GROUP BY shipment_id) closed ON closed.shipment_id=sh.id WHERE sh.status='CLOSED'
"""
            + dateRange("closed.closed_at", start, end, p)
            + " GROUP BY s.ingredient_id";
    String filter = restrictions.isEmpty() ? "" : (" WHERE " + String.join(" AND ", restrictions));
    String sql =
        "WITH scope AS (SELECT * FROM source_lot s"
            + filter
            + "), inv AS ("
            + inventory
            + "), mov AS ("
            + movements
            + "), rec AS ("
            + receipts
            + "), sh AS ("
            + shortage
            + ") "
            + """
SELECT i.id AS ingredient_id,i.name AS ingredient_name,i.base_unit,
COALESCE(inv.stock,0) AS stock,COALESCE(inv.available,0) AS available,COALESCE(inv.expired,0) AS expired,
COALESCE(mov.issued,0) AS issued,COALESCE(mov.wasted,0) AS wasted,COALESCE(rec.received,0) AS received,
COALESCE(rec.accepted,0) AS accepted,COALESCE(rec.rejected,0) AS rejected,COALESCE(sh.shortage,0) AS shortage
FROM ingredient i LEFT JOIN inv ON inv.ingredient_id=i.id LEFT JOIN mov ON mov.ingredient_id=i.id
LEFT JOIN rec ON rec.ingredient_id=i.id LEFT JOIN sh ON sh.ingredient_id=i.id
"""
            + (restrictions.isEmpty()
                ? ""
                : " WHERE EXISTS (SELECT 1 FROM scope s WHERE s.ingredient_id=i.id)")
            + " ORDER BY i.id";
    return args("business_date", today(), "rows", db.rows(sql, p.toArray()));
  }

  static String dateRange(String col, String start, String end, List<Object> p) {
    String sql = "";
    if (start != null && !start.isBlank()) {
      sql += " AND " + col + ">=?";
      p.add(java.sql.Date.valueOf(start));
    }
    if (end != null && !end.isBlank()) {
      sql += " AND " + col + "<?";
      p.add(java.sql.Date.valueOf(java.time.LocalDate.parse(end).plusDays(1)));
    }
    return sql;
  }
}
