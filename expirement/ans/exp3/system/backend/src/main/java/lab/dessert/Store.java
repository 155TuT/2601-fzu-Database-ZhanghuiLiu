package lab.dessert;

import java.math.BigDecimal;
import java.sql.*;
import java.time.*;
import java.util.*;
import java.util.stream.Collectors;
import org.springframework.http.HttpStatus;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.stereotype.Component;
import org.springframework.web.server.ResponseStatusException;

@Component
class Store {
  final JdbcTemplate jdbc;

  Store(JdbcTemplate jdbc) {
    this.jdbc = jdbc;
  }

  static final List<String> TABLES =
      List.of(
          "app_user",
          "ingredient_category",
          "ingredient",
          "supplier",
          "origin_site",
          "ingredient_season",
          "source_lot",
          "shipment",
          "shipment_line",
          "shipment_event",
          "receipt",
          "receipt_line",
          "ingredient_batch",
          "production_run",
          "stock_document",
          "stock_document_line",
          "stock_movement",
          "trace_event");

  static void require(boolean ok, String message) {
    if (!ok) throw new IllegalArgumentException(message);
  }

  static void allow(boolean ok) {
    if (!ok) throw new ResponseStatusException(HttpStatus.FORBIDDEN, "当前账号无此操作权限");
  }

  static String str(Map<String, Object> m, String key) {
    Object v = m.get(key);
    return v == null ? "" : v.toString().strip();
  }

  static long id(Map<String, Object> m, String key) {
    require(!str(m, key).isEmpty(), "缺少编号 " + key);
    return Long.parseLong(str(m, key));
  }

  static boolean same(Object a, Object b) {
    return a != null && b != null && a.toString().equals(b.toString());
  }

  static BigDecimal decimal(Map<String, Object> m, String k) {
    return new BigDecimal(str(m, k));
  }

  static BigDecimal qty(Map<String, Object> m, String k, String unit, boolean zero) {
    var n = decimal(m, k);
    require(
        (zero ? n.signum() >= 0 : n.signum() > 0)
            && n.scale() <= 3
            && n.precision() - n.scale() <= 11,
        "数量需合法，最多三位小数：" + k);
    require(!unit.equals("piece") || n.stripTrailingZeros().scale() <= 0, "单位为个的数量必须为整数");
    return n;
  }

  static Map<String, Object> fields(Map<String, Object> source, String names) {
    var result = new LinkedHashMap<String, Object>();
    for (String k : names.split(" ")) if (source.containsKey(k)) result.put(k, source.get(k));
    return result;
  }

  static Map<String, Object> args(Object... pairs) {
    var result = new LinkedHashMap<String, Object>();
    for (int i = 0; i < pairs.length; i += 2) result.put((String) pairs[i], pairs[i + 1]);
    return result;
  }

  static List<Map<String, Object>> lines(Map<String, Object> m) {
    require(m.get("lines") instanceof List<?>, "缺少单据明细");
    var result = new ArrayList<Map<String, Object>>();
    for (Object o : (List<?>) m.get("lines")) {
      require(o instanceof Map<?, ?>, "明细格式错误");
      var item = new LinkedHashMap<String, Object>();
      ((Map<?, ?>) o).forEach((k, v) -> item.put(k.toString(), v));
      result.add(item);
    }
    require(!result.isEmpty(), "至少填写一行明细");
    return result;
  }

  List<Map<String, Object>> rows(String sql, Object... args) {
    return jdbc.queryForList(sql, args);
  }

  Map<String, Object> one(String sql, Object... args) {
    var result = rows(sql, args);
    require(result.size() == 1, "记录不存在或关联不唯一");
    return result.get(0);
  }

  Map<String, Object> row(String table, long id, boolean lock) {
    return one("SELECT * FROM " + table + " WHERE id=?" + (lock ? " FOR UPDATE" : ""), id);
  }

  Map<String, Object> active(String table, long id) {
    var r = row(table, id, true);
    require(Boolean.TRUE.equals(r.get("is_active")), "所选资料或账号已停用");
    return r;
  }

  long count(String sql, Object... args) {
    return jdbc.queryForObject(sql, Long.class, args);
  }

  static Object typed(String k, Object v) {
    if (v == null || v instanceof String s && s.isBlank()) return null;
    String s = v.toString().strip();
    if (k.endsWith("_at")) return Timestamp.valueOf(LocalDateTime.parse(s.replace(' ', 'T')));
    if (k.endsWith("_on") || Set.of("valid_from", "valid_to", "season_basis_date").contains(k))
      return java.sql.Date.valueOf(s);
    if (k.endsWith("_id") || k.endsWith("_by")) return Long.parseLong(s);
    if (Set.of("start_month", "end_month", "warning_days", "output_quantity").contains(k))
      return Integer.parseInt(s);
    if (k.contains("quantity") || Set.of("low_stock_threshold", "temperature").contains(k))
      return new BigDecimal(s);
    if (k.equals("is_active")) {
      require(Set.of("true", "false").contains(s), "启用状态必须为布尔值");
      return Boolean.valueOf(s);
    }
    return v instanceof String ? s : v;
  }

  Object[] values(Map<String, Object> m) {
    return m.entrySet().stream().map(e -> typed(e.getKey(), e.getValue())).toArray();
  }

  long insert(String table, Map<String, Object> m) {
    var sql =
        "INSERT INTO "
            + table
            + " ("
            + String.join(",", m.keySet())
            + ") VALUES ("
            + String.join(",", Collections.nCopies(m.size(), "?"))
            + ") RETURNING id";
    return jdbc.queryForObject(sql, Long.class, values(m));
  }

  void update(String table, long id, Map<String, Object> m) {
    if (m.isEmpty()) return;
    var sets = m.keySet().stream().map(k -> k + "=?").collect(Collectors.joining(","));
    var params = new ArrayList<>(Arrays.asList(values(m)));
    params.add(id);
    jdbc.update("UPDATE " + table + " SET " + sets + " WHERE id=?", params.toArray());
  }

  void event(String type, String object, long id, long actor, long owner, String detail) {
    jdbc.update(
        "INSERT INTO trace_event(event_type,"
            + object
            + ",actor_user_id,responsible_user_id,actor_name_snapshot,responsible_name_snapshot,detail)"
            + " SELECT ?,?,a.id,b.id,a.display_name,b.display_name,? FROM app_user a,app_user b"
            + " WHERE a.id=? AND b.id=?",
        type,
        id,
        detail,
        actor,
        owner);
  }

  static boolean admin(Map<String, Object> user) {
    return "ADMIN".equals(user.get("role"));
  }

  static void owns(Map<String, Object> user, Map<String, Object> record, String field) {
    allow(admin(user) || same(user.get("id"), record.get(field)));
  }

  static Object json(Object v) {
    if (v instanceof Map<?, ?> m) {
      var out = new LinkedHashMap<String, Object>();
      m.forEach((k, x) -> out.put(k.toString(), json(x)));
      return out;
    }
    if (v instanceof Collection<?> c) return c.stream().map(Store::json).toList();
    if (v instanceof Timestamp t) return t.toLocalDateTime().toString();
    if (v instanceof java.sql.Date d) return d.toLocalDate().toString();
    if (v instanceof BigDecimal n) return n.toPlainString();
    return v;
  }
}
