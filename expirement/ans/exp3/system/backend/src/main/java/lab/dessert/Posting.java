package lab.dessert;

import static lab.dessert.Store.*;

import java.math.BigDecimal;
import java.time.LocalDate;
import java.util.*;
import org.springframework.stereotype.Component;

/** All methods participate in the transaction opened by Workflow.apply. */
@Component
class Posting {
  final Store db;

  Posting(Store db) {
    this.db = db;
  }

  void receipt(long key, String action, String note, Map<String, Object> u) {
    var head = db.row("receipt", key, false);
    var ship = db.row("shipment", id(head, "shipment_id"), true);
    var r = db.row("receipt", key, true);
    require(same(ship.get("id"), r.get("shipment_id")), "运输归属已变化，请刷新");
    boolean post = action.equals("post_receipt");
    owns(u, r, action.equals("inspect") ? "received_by" : "warehouse_owner_id");
    String status = str(r, "status");
    long actor = id(u, "id");
    if (action.equals("cancel_receipt")) {
      if (status.equals("CANCELLED")) return;
      require(status.equals("DRAFT") || status.equals("INSPECTED"), "已入账的验收单不能撤销");
      require(!note.isBlank() && note.length() <= 500, "请输入不超过 500 字的撤销原因");
      db.jdbc.update("UPDATE receipt SET status='CANCELLED' WHERE id=?", key);
      db.event("验收撤销", "receipt_id", key, actor, id(r, "warehouse_owner_id"), note);
      return;
    }
    require(!status.equals("CANCELLED"), "验收单已撤销");
    if (status.equals("POSTED") || !post && status.equals("INSPECTED")) return;
    require("ARRIVED".equals(ship.get("status")), "运输单需处于到达状态");
    require(status.equals(post ? "INSPECTED" : "DRAFT"), "请先完成验收确认");
    var lines =
        db.rows(
            """
SELECT l.*,sl.shipped_quantity,sl.shipment_id,s.expires_on,s.season_basis_date,i.base_unit FROM receipt_line l
JOIN shipment_line sl ON sl.id=l.shipment_line_id JOIN source_lot s ON s.id=sl.source_lot_id
JOIN ingredient i ON i.id=s.ingredient_id WHERE l.receipt_id=? ORDER BY l.id
""",
            key);
    require(!lines.isEmpty(), "验收缺少明细");
    for (var l : lines) {
      var delivered = decimal(l, "delivered_quantity");
      var accepted = decimal(l, "accepted_quantity");
      var rejected = decimal(l, "rejected_quantity");
      var diff = delivered.subtract(accepted).subtract(rejected);
      require(diff.signum() == 0, "实收与合格、拒收之和相差 " + diff + " " + str(l, "base_unit"));
      require(rejected.signum() == 0 || !str(l, "reject_reason").isEmpty(), "拒收数量大于零，必须填写拒收原因");
      var other =
          db.jdbc.queryForObject(
              """
SELECT COALESCE(SUM(l.delivered_quantity),0) FROM receipt_line l JOIN receipt r ON r.id=l.receipt_id
WHERE l.shipment_line_id=? AND r.status='POSTED'
""",
              BigDecimal.class,
              id(l, "shipment_line_id"));
      var remain = decimal(l, "shipped_quantity").subtract(other);
      require(
          delivered.compareTo(remain) <= 0,
          "运输剩余可验 " + remain + "，本次超出 " + delivered.subtract(remain));
      if (post && accepted.signum() > 0) usable(l);
    }
    if (!post) {
      db.jdbc.update(
          "UPDATE receipt SET status='INSPECTED',inspected_by=?,inspected_at=CURRENT_TIMESTAMP"
              + " WHERE id=?",
          actor,
          key);
      db.event("到货验收", "receipt_id", key, actor, id(r, "received_by"), str(r, "receipt_no"));
      return;
    }
    long warehouse = id(r, "warehouse_owner_id");
    Long document = null;
    for (var line : lines) {
      var n = decimal(line, "accepted_quantity");
      if (n.signum() == 0) continue;
      if (document == null)
        document =
            db.insert(
                "stock_document",
                args(
                    "document_no",
                    "IN-R" + key,
                    "type",
                    "RECEIVE",
                    "receipt_id",
                    key,
                    "handled_by",
                    warehouse,
                    "created_by",
                    actor,
                    "purpose",
                    "合格验收入库"));
      long lineId = id(line, "id");
      String code = str(line, "batch_code");
      if (code.isEmpty()) code = "B-R" + key + "-" + lineId;
      long batch =
          db.insert(
              "ingredient_batch",
              args(
                  "batch_code",
                  code,
                  "receipt_line_id",
                  lineId,
                  "storage_location",
                  str(line, "storage_location").isEmpty() ? "门店仓库" : line.get("storage_location"),
                  "warehouse_owner_id",
                  warehouse,
                  "created_by",
                  actor));
      long detail =
          db.insert(
              "stock_document_line",
              args("document_id", document, "batch_id", batch, "quantity", n));
      movement(batch, detail, n);
      db.event(
          "批次入库",
          "batch_id",
          batch,
          actor,
          warehouse,
          code + " · " + n + " " + str(line, "base_unit"));
    }
    if (document != null) mark(document, actor);
    db.jdbc.update(
        "UPDATE receipt SET status='POSTED',posted_by=?,posted_at=CURRENT_TIMESTAMP WHERE id=?",
        actor,
        key);
    db.event(
        "验收入账",
        "receipt_id",
        key,
        actor,
        warehouse,
        str(r, "receipt_no") + (document == null ? " · 全部拒收" : " · 完成入库"));
  }

  void stock(long key, Map<String, Object> u) {
    var before = db.row("stock_document", key, false);
    var run =
        before.get("production_run_id") == null
            ? null
            : db.row("production_run", id(before, "production_run_id"), true);
    var d = db.row("stock_document", key, true);
    require(
        Objects.equals(d.get("production_run_id"), before.get("production_run_id")), "制作归属已变化，请刷新");
    boolean issue = "ISSUE".equals(d.get("type"));
    require(issue || "WASTE".equals(d.get("type")), "入库单须由验收流程入账");
    if (issue) owns(u, d, "handled_by");
    else allow(admin(u));
    if ("POSTED".equals(d.get("status"))) return;
    require(!issue || run != null && !"COMPLETED".equals(run.get("status")), "制作已完成，不能追加领用");
    var lines =
        db.rows("SELECT * FROM stock_document_line WHERE document_id=? ORDER BY batch_id", key);
    require(!lines.isEmpty(), "单据缺少批次明细");
    for (var l : lines) {
      long batch = id(l, "batch_id");
      var locked = db.row("ingredient_batch", batch, true);
      var v = db.row("inventory", batch, false);
      if (issue) usable(v);
      var n = qty(l, "quantity", str(v, "base_unit"), false);
      var available = decimal(locked, "quantity_on_hand");
      require(
          n.compareTo(available) <= 0,
          str(v, "batch_code")
              + " 可用 "
              + available
              + "，尚缺 "
              + n.subtract(available)
              + " "
              + str(v, "base_unit"));
      movement(batch, id(l, "id"), n.negate());
    }
    long actor = id(u, "id");
    mark(key, actor);
    if (issue)
      db.jdbc.update(
          "UPDATE production_run SET status='IN_PROGRESS' WHERE id=? AND status='PLANNED'",
          id(d, "production_run_id"));
    db.event(
        issue ? "制作领用" : "损耗确认",
        "document_id",
        key,
        actor,
        id(d, "handled_by"),
        str(d, "document_no") + " · " + str(d, issue ? "purpose" : "waste_reason"));
  }

  static void usable(Map<String, Object> r) {
    var date = LocalDate.now();
    require(
        !date.isBefore(LocalDate.parse(str(r, "season_basis_date")))
            && !date.isAfter(LocalDate.parse(str(r, "expires_on"))),
        "当前业务日不在批次有效期内，到期日 " + str(r, "expires_on"));
  }

  void movement(long batch, long line, BigDecimal delta) {
    db.jdbc.update("INSERT INTO stock_movement(line_id,quantity_delta) VALUES (?,?)", line, delta);
    db.jdbc.update(
        "UPDATE ingredient_batch SET quantity_on_hand=quantity_on_hand+? WHERE id=?", delta, batch);
  }

  void mark(long document, long actor) {
    db.jdbc.update(
        "UPDATE stock_document SET status='POSTED',posted_by=?,posted_at=CURRENT_TIMESTAMP WHERE"
            + " id=?",
        actor,
        document);
  }
}
