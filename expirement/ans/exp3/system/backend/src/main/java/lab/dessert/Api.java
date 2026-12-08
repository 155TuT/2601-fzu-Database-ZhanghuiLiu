package lab.dessert;

import static lab.dessert.Store.*;

import jakarta.servlet.http.*;
import java.security.*;
import java.util.*;
import javax.crypto.SecretKeyFactory;
import javax.crypto.spec.PBEKeySpec;
import org.springframework.dao.*;
import org.springframework.http.*;
import org.springframework.web.bind.annotation.*;
import org.springframework.web.server.ResponseStatusException;

@RestController
@RequestMapping("/api")
public class Api {
  private final Store db;
  private final Workflow workflow;
  private final Queries queries;

  Api(Store db, Workflow workflow, Queries queries) {
    this.db = db;
    this.workflow = workflow;
    this.queries = queries;
  }

  static byte[] derive(String password, byte[] salt) {
    try {
      var spec = new PBEKeySpec(password.toCharArray(), salt, 210000, 256);
      try {
        return SecretKeyFactory.getInstance("PBKDF2WithHmacSHA256")
            .generateSecret(spec)
            .getEncoded();
      } finally {
        spec.clearPassword();
      }
    } catch (GeneralSecurityException e) {
      throw new IllegalStateException(e);
    }
  }

  static String passwordHash(String password) {
    require(password.length() >= 8, "密码至少八个字符");
    byte[] salt = new byte[16];
    new SecureRandom().nextBytes(salt);
    return Base64.getEncoder().encodeToString(salt)
        + ":"
        + Base64.getEncoder().encodeToString(derive(password, salt));
  }

  @PostMapping("/login")
  public Object login(@RequestBody Map<String, Object> body, HttpServletRequest req) {
    var matches =
        db.rows(
            "SELECT * FROM app_user WHERE username=? AND is_active=true", str(body, "username"));
    if (!matches.isEmpty()) {
      var r = matches.get(0);
      var parts = r.get("password_hash").toString().split(":");
      if (MessageDigest.isEqual(
          Base64.getDecoder().decode(parts[1]),
          derive(str(body, "password"), Base64.getDecoder().decode(parts[0])))) {
        var old = req.getSession(false);
        if (old != null) old.invalidate();
        req.getSession(true).setAttribute("user_id", r.get("id"));
        return fields(r, "id username display_name role");
      }
    }
    throw new ResponseStatusException(HttpStatus.UNAUTHORIZED, "用户名或密码错误");
  }

  Map<String, Object> user(HttpServletRequest req) {
    var session = req.getSession(false);
    if (session != null && session.getAttribute("user_id") != null) {
      var found =
          db.rows(
              "SELECT id,username,display_name,role FROM app_user WHERE id=? AND is_active=true",
              session.getAttribute("user_id"));
      if (!found.isEmpty()) return found.get(0);
    }
    throw new ResponseStatusException(HttpStatus.UNAUTHORIZED, "请先登录");
  }

  @GetMapping("/me")
  public Object me(HttpServletRequest req) {
    return user(req);
  }

  @PostMapping("/logout")
  public Object logout(HttpServletRequest req) {
    var s = req.getSession(false);
    if (s != null) s.invalidate();
    return Map.of("ok", true);
  }

  @GetMapping("/data")
  public Object data(HttpServletRequest req) {
    user(req);
    return json(queries.data());
  }

  @GetMapping("/stats")
  public Object stats(HttpServletRequest req, @RequestParam Map<String, String> p) {
    user(req);
    return json(queries.stats(p));
  }

  @GetMapping("/trace")
  public Object trace(HttpServletRequest req, @RequestParam String kind, @RequestParam long id) {
    user(req);
    return json(queries.trace(kind, id));
  }

  @PostMapping("/action/{name}")
  public Object action(
      HttpServletRequest req, @PathVariable String name, @RequestBody Map<String, Object> body) {
    return Map.of("id", workflow.apply(name, body, user(req)));
  }

  @ExceptionHandler(ResponseStatusException.class)
  ResponseEntity<?> status(ResponseStatusException e) {
    return ResponseEntity.status(e.getStatusCode())
        .body(Map.of("error", Objects.toString(e.getReason(), "请求失败")));
  }

  @ExceptionHandler({IllegalArgumentException.class, java.time.DateTimeException.class})
  ResponseEntity<?> invalid(RuntimeException e) {
    return ResponseEntity.badRequest()
        .body(Map.of("error", Objects.toString(e.getMessage(), "字段格式错误")));
  }

  @ExceptionHandler(DataIntegrityViolationException.class)
  ResponseEntity<?> constraint(DataIntegrityViolationException e) {
    return ResponseEntity.status(409).body(Map.of("error", "编号重复、字段不符合约束或资料已有引用，请核对后重试"));
  }

  @ExceptionHandler(ConcurrencyFailureException.class)
  ResponseEntity<?> retry(ConcurrencyFailureException e) {
    return ResponseEntity.status(409).body(Map.of("error", "单据已被其他请求更新，请刷新后重试"));
  }
}
