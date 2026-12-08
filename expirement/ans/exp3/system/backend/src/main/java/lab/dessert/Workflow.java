package lab.dessert;

import static lab.dessert.Store.*;

import com.fasterxml.jackson.databind.ObjectMapper;
import java.math.BigDecimal;
import java.time.*;
import java.util.*;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;

@Service
public class Workflow {
  final Store db;
  final ObjectMapper mapper;
  final Posting posting;
  static final Map<String, String> CATALOG =
      Map.of(
          "app_user", "username display_name role is_active",
          "ingredient_category", "name description is_active",
          "ingredient",
              "code name category_id base_unit warning_days low_stock_threshold is_active",
          "supplier", "code name contact_name contact_phone address purchase_owner_id is_active",
          "origin_site", "code country province city site_name producer_name source_note is_active",
          "ingredient_season",
              "ingredient_id origin_id label start_month end_month valid_from valid_to source_note"
                  + " is_active");
  static final Map<String, String> DRAFT =
      Map.of(
          "source_lot",
              "lot_no ingredient_id supplier_id origin_id harvested_on produced_on expires_on"
                  + " purchase_owner_id",
          "shipment",
              "shipment_no supplier_id carrier_name tracking_no carrier_contact expected_arrival_at"
                  + " logistics_owner_id",
          "receipt", "receipt_no shipment_id received_at received_by warehouse_owner_id",
          "production_run", "production_no product_name maker_id planned_at",
          "stock_document",
              "document_no type production_run_id handled_by purpose waste_reason disposal_note");
  static final Map<String, String> OWNER =
      Map.of(
          "source_lot",
          "purchase_owner_id",
          "shipment",
          "logistics_owner_id",
          "receipt",
          "warehouse_owner_id",
          "production_run",
          "maker_id",
          "stock_document",
          "handled_by");
  static final Map<String, String> OBJECT =
      Map.of(
          "source_lot",
          "source_lot_id",
          "shipment",
          "shipment_id",
          "receipt",
          "receipt_id",
          "production_run",
          "production_run_id",
          "stock_document",
          "document_id");

  Workflow(Store db, ObjectMapper mapper, Posting posting) {
    this.db = db;
    this.mapper = mapper;
    this.posting = posting;
  }

  @Transactional
  public long apply(String action, Map<String, Object> m, Map<String, Object> u) {
    long actor = id(u, "id");
    switch (action) {
      case "save":
        return save(m, u);
      case "delete":
        return delete(m, u);
      case "append_node":
        return node(m, u);
      case "correct_event":
        return correct(m, u);
      case "handover":
        return handover(m, u);
    }
    long key = id(m, "id");
    switch (action) {
      case "confirm_source" -> confirmSource(key, u);
      case "dispatch", "arrive", "close_shipment" -> transport(action, key, m, u);
      case "inspect", "post_receipt", "cancel_receipt" ->
          posting.receipt(key, action, str(m, "note"), u);
      case "post_stock" -> posting.stock(key, u);
      case "complete_run" -> {
        var r = db.row("production_run", key, true);
        owns(u, r, "maker_id");
        if ("COMPLETED".equals(r.get("status"))) return key;
        require(
            db.count(
                    "SELECT COUNT(*) FROM stock_document WHERE production_run_id=? AND"
                        + " status='POSTED'",
                    key)
                > 0,
            "请先完成至少一笔制作领用");
        long n = id(m, "output_quantity");
        require(n > 0 && n <= Integer.MAX_VALUE, "产出数量必须为正整数");
        db.jdbc.update(
            "UPDATE production_run SET"
                + " status='COMPLETED',completed_at=CURRENT_TIMESTAMP,output_quantity=? WHERE id=?",
            (int) n,
            key);
        db.event("制作完成", "production_run_id", key, actor, id(r, "maker_id"), "成品数量 " + n + " 个");
      }
      default -> throw new IllegalArgumentException("未知操作");
    }
    return key;
  }

  long save(Map<String, Object> m, Map<String, Object> u) {
    String t = str(m, "table");
    long actor = id(u, "id");
    boolean edit = !str(m, "id").isEmpty();
    if (CATALOG.containsKey(t)) return catalog(t, m, u, edit);
    require(DRAFT.containsKey(t), "不支持修改此表");
    var data = fields(m, DRAFT.get(t));
    var old = edit ? db.row(t, id(m, "id"), false) : new LinkedHashMap<String, Object>();
    var merged = new LinkedHashMap<String, Object>(old);
    merged.putAll(data);
    if (t.equals("stock_document")) lockRuns(old, merged);
    if (t.equals("receipt")) db.row("shipment", id(merged, "shipment_id"), true);
    if (edit) {
      var locked = db.row(t, id(m, "id"), true);
      checkDraft(t, locked, u);
      require(
          Objects.equals(locked.get("production_run_id"), old.get("production_run_id")),
          "制作归属已变化，请刷新");
      merged = new LinkedHashMap<>(locked);
      merged.putAll(data);
      String parent =
          t.equals("shipment") ? "supplier_id" : t.equals("receipt") ? "shipment_id" : null;
      if (parent != null && !same(locked.get(parent), merged.get(parent)))
        require(m.containsKey("lines"), "变更所属单据或供应商时请重新选择明细");
    } else data.put("created_by", actor);
    String owner = OWNER.get(t);
    if (str(merged, owner).isEmpty()) {
      data.put(owner, actor);
      merged.put(owner, actor);
    }
    db.active("app_user", id(merged, owner));
    if (t.equals("source_lot")) {
      db.active("ingredient", id(merged, "ingredient_id"));
      db.active("supplier", id(merged, "supplier_id"));
      db.active("origin_site", id(merged, "origin_id"));
    }
    if (t.equals("shipment")) db.active("supplier", id(merged, "supplier_id"));
    if (t.equals("receipt")) {
      if (str(merged, "received_by").isEmpty()) {
        data.put("received_by", actor);
        merged.put("received_by", actor);
      }
      db.active("app_user", id(merged, "received_by"));
      var ship = db.row("shipment", id(merged, "shipment_id"), false);
      require("ARRIVED".equals(ship.get("status")), "请选择已到达且未结单的运输单");
    }
    if (t.equals("stock_document")) {
      require(Set.of("ISSUE", "WASTE").contains(str(merged, "type")), "入库单由验收自动生成");
      if (str(merged, "type").equals("ISSUE")) {
        var run = db.row("production_run", id(merged, "production_run_id"), false);
        require(!"COMPLETED".equals(run.get("status")), "制作已完成，不能追加领用");
      } else
        require(
            !str(merged, "waste_reason").isEmpty() && !str(merged, "disposal_note").isEmpty(),
            "损耗需填写原因和处理方式");
    }
    long key;
    if (edit) {
      key = id(m, "id");
      db.update(t, key, data);
    } else key = db.insert(t, data);
    if (Set.of("shipment", "receipt", "stock_document").contains(t)
        && (!edit || m.containsKey("lines"))) replaceLines(t, key, merged, lines(m));
    return key;
  }

  void lockRuns(Map<String, Object> old, Map<String, Object> next) {
    var runs = new TreeSet<Long>();
    for (var r : List.of(old, next))
      if (!str(r, "production_run_id").isEmpty()) runs.add(id(r, "production_run_id"));
    for (long key : runs) db.row("production_run", key, true);
  }

  void checkDraft(String t, Map<String, Object> r, Map<String, Object> u) {
    require(
        ("production_run".equals(t) ? "PLANNED" : "DRAFT").equals(r.get("status")), "只有草稿可以修改或删除");
    owns(u, r, "created_by");
  }

  long catalog(String t, Map<String, Object> m, Map<String, Object> u, boolean edit) {
    allow(admin(u));
    long actor = id(u, "id"), key = edit ? id(m, "id") : 0;
    var data = fields(m, CATALOG.get(t));
    var old = edit ? db.row(t, key, true) : Map.<String, Object>of();
    var merged = new LinkedHashMap<>(old);
    merged.putAll(data);
    if (t.equals("app_user")) {
      if (!edit || !str(m, "password").isEmpty())
        data.put("password_hash", Api.passwordHash(str(m, "password")));
      if (key == actor)
        require(
            !"false".equals(str(merged, "is_active")) && "ADMIN".equals(str(merged, "role")),
            "当前店长账号需保持启用和店长权限");
    }
    if (t.equals("ingredient")) {
      db.active("ingredient_category", id(merged, "category_id"));
      if (data.containsKey("low_stock_threshold"))
        qty(data, "low_stock_threshold", str(merged, "base_unit"), true);
      if (edit && !same(old.get("base_unit"), merged.get("base_unit")))
        require(
            db.count("SELECT COUNT(*) FROM source_lot WHERE ingredient_id=?", key) == 0,
            "食材已有业务，不能更换单位");
    }
    if (t.equals("supplier")) {
      if (str(merged, "purchase_owner_id").isEmpty()) {
        merged.put("purchase_owner_id", actor);
        data.put("purchase_owner_id", actor);
      }
      db.active("app_user", id(merged, "purchase_owner_id"));
    }
    if (t.equals("ingredient_season")) {
      db.active("ingredient", id(merged, "ingredient_id"));
      db.active("origin_site", id(merged, "origin_id"));
      data.put("maintained_by", actor);
      if (!"false".equals(str(merged, "is_active"))) checkSeason(merged, key);
    }
    if (!edit) return db.insert(t, data);
    db.update(t, key, data);
    db.jdbc.update("UPDATE " + t + " SET updated_at=CURRENT_TIMESTAMP WHERE id=?", key);
    return key;
  }

  static boolean month(int m, int start, int end) {
    return start <= end ? start <= m && m <= end : m >= start || m <= end;
  }

  void checkSeason(Map<String, Object> m, long key) {
    int start = (int) id(m, "start_month"), end = (int) id(m, "end_month");
    var from = LocalDate.parse(str(m, "valid_from"));
    var to = LocalDate.parse(str(m, "valid_to"));
    require(
        start >= 1 && start <= 12 && end >= 1 && end <= 12 && !to.isBefore(from), "供应期的月份或有效日期不正确");
    for (var r :
        db.rows(
            "SELECT * FROM ingredient_season WHERE id<>? AND ingredient_id=? AND origin_id=? AND"
                + " valid_from<=? AND valid_to>=? AND is_active=true",
            key,
            id(m, "ingredient_id"),
            id(m, "origin_id"),
            java.sql.Date.valueOf(to),
            java.sql.Date.valueOf(from))) {
      for (int i = 1; i <= 12; i++)
        require(
            !(month(i, start, end)
                && month(i, (int) id(r, "start_month"), (int) id(r, "end_month"))),
            "与已有供应季节重叠：" + str(r, "label"));
    }
  }

  void replaceLines(
      String t, long key, Map<String, Object> parent, List<Map<String, Object>> lineItems) {
    String child = t + "_line";
    String fk = t.equals("stock_document") ? "document_id" : t + "_id";
    db.jdbc.update("DELETE FROM " + child + " WHERE " + fk + "=?", key);
    var totals = new TreeMap<Long, BigDecimal>();
    for (var l : lineItems) {
      Map<String, Object> data;
      if (t.equals("shipment")) {
        var s = db.row("source_lot", id(l, "source_lot_id"), false);
        require(
            "CONFIRMED".equals(s.get("status"))
                && same(s.get("supplier_id"), parent.get("supplier_id")),
            "运输明细须为同一供应商的已确认来源批号");
        qty(
            l,
            "shipped_quantity",
            str(db.row("ingredient", id(s, "ingredient_id"), false), "base_unit"),
            false);
        data = fields(l, "source_lot_id shipped_quantity");
      } else if (t.equals("receipt")) {
        var s =
            db.one(
                "SELECT sl.shipment_id,i.base_unit FROM shipment_line sl JOIN source_lot s ON"
                    + " s.id=sl.source_lot_id JOIN ingredient i ON i.id=s.ingredient_id WHERE"
                    + " sl.id=?",
                id(l, "shipment_line_id"));
        require(same(s.get("shipment_id"), parent.get("shipment_id")), "验收明细不属于当前运输单");
        qty(l, "delivered_quantity", str(s, "base_unit"), false);
        qty(l, "accepted_quantity", str(s, "base_unit"), true);
        qty(l, "rejected_quantity", str(s, "base_unit"), true);
        data =
            fields(
                l,
                "shipment_line_id delivered_quantity accepted_quantity rejected_quantity"
                    + " inspection_note reject_reason batch_code storage_location");
      } else {
        long batch = id(l, "batch_id");
        var r = db.row("inventory", batch, false);
        totals.merge(batch, qty(l, "quantity", str(r, "base_unit"), false), BigDecimal::add);
        continue;
      }
      data.put(fk, key);
      db.insert(child, data);
    }
    totals.forEach(
        (batch, quantity) ->
            db.insert(child, args(fk, key, "batch_id", batch, "quantity", quantity)));
  }

  long delete(Map<String, Object> m, Map<String, Object> u) {
    String t = str(m, "table");
    long key = id(m, "id");
    require(DRAFT.containsKey(t) || CATALOG.containsKey(t), "不能删除此类记录");
    var old = db.row(t, key, true);
    if (CATALOG.containsKey(t)) {
      allow(admin(u));
      require(!t.equals("app_user") || key != id(u, "id"), "不能删除当前账号");
    } else {
      checkDraft(t, old, u);
      if (Set.of("shipment", "receipt", "stock_document").contains(t)) {
        String fk = t.equals("stock_document") ? "document_id" : t + "_id";
        db.jdbc.update("DELETE FROM " + t + "_line WHERE " + fk + "=?", key);
      }
    }
    db.jdbc.update("DELETE FROM " + t + " WHERE id=?", key);
    return key;
  }

  void confirmSource(long key, Map<String, Object> u) {
    var s = db.row("source_lot", key, true);
    owns(u, s, "purchase_owner_id");
    if ("CONFIRMED".equals(s.get("status"))) return;
    db.active("ingredient", id(s, "ingredient_id"));
    var supplier = db.active("supplier", id(s, "supplier_id"));
    var site = db.active("origin_site", id(s, "origin_id"));
    var basis =
        LocalDate.parse(str(s, str(s, "harvested_on").isEmpty() ? "produced_on" : "harvested_on"));
    require(
        !basis.isAfter(LocalDate.now())
            && (str(s, "produced_on").isEmpty()
                || !LocalDate.parse(str(s, "produced_on")).isAfter(LocalDate.now())),
        "来源日期不能晚于当前业务日");
    var rules =
        db
            .rows(
                "SELECT * FROM ingredient_season WHERE ingredient_id=? AND origin_id=? AND"
                    + " is_active=true AND valid_from<=? AND valid_to>=?",
                id(s, "ingredient_id"),
                id(s, "origin_id"),
                java.sql.Date.valueOf(basis),
                java.sql.Date.valueOf(basis))
            .stream()
            .filter(
                r ->
                    month(
                        basis.getMonthValue(),
                        (int) id(r, "start_month"),
                        (int) id(r, "end_month")))
            .toList();
    require(rules.size() <= 1, "来源匹配到多个季节，请核实规则");
    var rule = rules.isEmpty() ? Map.<String, Object>of() : rules.get(0);
    String label = rules.isEmpty() ? "待补充" : str(rule, "label");
    var snapshot =
        args(
            "supplier_name",
            supplier.get("name"),
            "contact_name",
            supplier.get("contact_name"),
            "site_name",
            site.get("site_name"),
            "producer_name",
            site.get("producer_name"),
            "source_note",
            site.get("source_note"),
            "season_label",
            label,
            "season_rule",
            json(rule));
    String jsonText;
    try {
      jsonText = mapper.writeValueAsString(snapshot);
    } catch (Exception e) {
      throw new IllegalStateException(e);
    }
    db.jdbc.update(
        "UPDATE source_lot SET"
            + " season_basis_date=?,season_id=?,season_label=?,source_snapshot=?,confirmed_by=?,confirmed_at=CURRENT_TIMESTAMP,status='CONFIRMED'"
            + " WHERE id=?",
        java.sql.Date.valueOf(basis),
        rule.get("id"),
        label,
        jsonText,
        id(u, "id"),
        key);
    db.event(
        "来源确认",
        "source_lot_id",
        key,
        id(u, "id"),
        id(s, "purchase_owner_id"),
        str(s, "lot_no") + " · " + label);
  }

  void transport(String action, long key, Map<String, Object> m, Map<String, Object> u) {
    var s = db.row("shipment", key, true);
    owns(u, s, "logistics_owner_id");
    var status = str(s, "status");
    long actor = id(u, "id"), owner = id(s, "logistics_owner_id");
    if (action.equals("close_shipment")) {
      if (status.equals("CLOSED")) return;
      require(status.equals("ARRIVED"), "运输单尚未到达");
      require(
          db.count(
                  "SELECT COUNT(*) FROM receipt WHERE shipment_id=? AND status IN"
                      + " ('DRAFT','INSPECTED')",
                  key)
              == 0,
          "仍有未入账的验收单");
      for (var line :
          db.rows(
              """
SELECT sl.id,sl.shipped_quantity-COALESCE((SELECT SUM(l.delivered_quantity) FROM receipt_line l JOIN receipt r ON r.id=l.receipt_id
WHERE l.shipment_line_id=sl.id AND r.status='POSTED'),0) AS shortage FROM shipment_line sl WHERE sl.shipment_id=?
""",
              key)) {
        var n = decimal(line, "shortage");
        require(n.signum() >= 0, "累计实收已超出发货数量");
        require(n.signum() == 0 || !str(m, "shortage_reason").isEmpty(), "短缺 " + n + "，请填写差额原因");
        db.jdbc.update(
            "UPDATE shipment_line SET shortage_quantity=?,shortage_reason=? WHERE id=?",
            n,
            n.signum() == 0 ? null : str(m, "shortage_reason"),
            id(line, "id"));
      }
      db.jdbc.update("UPDATE shipment SET status='CLOSED' WHERE id=?", key);
      db.event("运输结单", "shipment_id", key, actor, owner, "结单 " + str(m, "shortage_reason"));
      return;
    }
    boolean dispatch = action.equals("dispatch");
    String next = dispatch ? "IN_TRANSIT" : "ARRIVED";
    if (status.equals(next)) return;
    require(status.equals(dispatch ? "DRAFT" : "IN_TRANSIT"), "当前运输状态不允许此操作");
    require(
        db.count("SELECT COUNT(*) FROM shipment_line WHERE shipment_id=?", key) > 0, "发货需至少一行来源明细");
    db.jdbc.update(
        "UPDATE shipment SET status=?,"
            + (dispatch ? "shipped_at" : "arrived_at")
            + "=CURRENT_TIMESTAMP WHERE id=?",
        next,
        key);
    db.jdbc.update(
        "INSERT INTO"
            + " shipment_event(shipment_id,event_type,location,occurred_at,recorded_by,responsible_user_id,note)"
            + " VALUES (?,?,?,CURRENT_TIMESTAMP,?,?,?)",
        key,
        dispatch ? "DISPATCH" : "ARRIVAL",
        str(m, "location").isEmpty() ? (dispatch ? "发货地" : "门店收货区") : str(m, "location"),
        actor,
        owner,
        str(m, "note"));
    db.event(dispatch ? "发货" : "到达", "shipment_id", key, actor, owner, str(s, "shipment_no"));
  }

  long node(Map<String, Object> m, Map<String, Object> u) {
    var s = db.row("shipment", id(m, "shipment_id"), true);
    owns(u, s, "logistics_owner_id");
    require(!"DRAFT".equals(s.get("status")), "请先确认发货");
    var data =
        fields(
            m,
            "shipment_id event_type location occurred_at external_handler temperature note"
                + " supersedes_id");
    require(
        Set.of("DISPATCH", "TRANSIT", "ARRIVAL", "EXCEPTION", "HANDLING", "CORRECTION")
            .contains(str(m, "event_type")),
        "节点类型不正确");
    require(!str(m, "location").isEmpty() && !str(m, "occurred_at").isEmpty(), "需填写节点地点与发生时间");
    if ("CORRECTION".equals(str(m, "event_type")) || !str(m, "supersedes_id").isEmpty()) {
      var orig = db.row("shipment_event", id(m, "supersedes_id"), false);
      require(
          same(orig.get("shipment_id"), s.get("id")) && !str(m, "note").isEmpty(),
          "更正需关联本单原节点并填写理由");
    }
    long owner =
        str(m, "responsible_user_id").isEmpty()
            ? id(s, "logistics_owner_id")
            : id(m, "responsible_user_id");
    db.active("app_user", owner);
    data.put("recorded_by", id(u, "id"));
    data.put("responsible_user_id", owner);
    long result = db.insert("shipment_event", data);
    db.jdbc.update(
        """
INSERT INTO trace_event(event_type,shipment_id,actor_user_id,responsible_user_id,occurred_at,
    actor_name_snapshot,responsible_name_snapshot,detail)
SELECT '运输节点',e.shipment_id,a.id,b.id,e.occurred_at,a.display_name,b.display_name,?
FROM shipment_event e JOIN app_user a ON e.recorded_by=a.id JOIN app_user b ON e.responsible_user_id=b.id WHERE e.id=?
""",
        str(m, "location") + " · " + str(m, "note"),
        result);
    return result;
  }

  long handover(Map<String, Object> m, Map<String, Object> u) {
    allow(admin(u));
    String t = str(m, "table");
    require(OWNER.containsKey(t), "此类记录不能交接");
    var r = db.row(t, id(m, "id"), true);
    long next = id(m, "responsible_user_id");
    var owner = db.active("app_user", next);
    require(!str(m, "note").isEmpty(), "请填写交接理由");
    String col = OWNER.get(t);
    var prior = db.row("app_user", id(r, col), false);
    db.update(t, id(r, "id"), args(col, next));
    db.event(
        "责任交接",
        OBJECT.get(t),
        id(r, "id"),
        id(u, "id"),
        next,
        str(prior, "display_name") + " → " + str(owner, "display_name") + "；" + str(m, "note"));
    return id(r, "id");
  }

  long correct(Map<String, Object> m, Map<String, Object> u) {
    var r = db.row("trace_event", id(m, "id"), false);
    owns(u, r, "actor_user_id");
    require(!str(m, "note").isEmpty(), "更正需要填写原因和更正内容");
    var data =
        fields(
            r,
            "source_lot_id shipment_id receipt_id batch_id document_id production_run_id"
                + " responsible_user_id responsible_name_snapshot");
    data.putAll(
        args(
            "event_type",
            "记录更正",
            "supersedes_id",
            id(r, "id"),
            "actor_user_id",
            id(u, "id"),
            "actor_name_snapshot",
            u.get("display_name"),
            "detail",
            str(m, "note")));
    return db.insert("trace_event", data);
  }
}
