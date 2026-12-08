import { useCallback, useEffect, useState } from "react";
import { createRoot } from "react-dom/client";
import {
  ArrowRight,
  Boxes,
  CalendarDays,
  ChartColumnIncreasing,
  Check,
  ChevronRight,
  ClipboardCheck,
  Coffee,
  Database,
  History,
  LockKeyhole,
  LogOut,
  Menu,
  RefreshCw,
  Route,
  Sprout,
  Trash2,
  Truck,
  UserRound,
  X,
} from "lucide-react";
import { Inventory, Stats, Trace, type TraceChoice } from "./analytics";
import { Records, type PageProps } from "./records";
import {
  api,
  type Change,
  type Scalar,
  type Store,
  type Tab,
  type User,
  rows,
  status,
  val,
} from "./model";
import { Editor, ErrorLine, type FormArgs } from "./ui";
import "./style.css";

const nav = [
  {
    id: "inventory",
    name: "库存工作台",
    icon: Boxes,
    group: "库存管理",
    summary: "查看批次余额、食材效期与补货提醒。",
  },
  {
    id: "masters",
    name: "基础资料",
    icon: Database,
    group: "库存管理",
    summary: "维护食材、供应商、产地、供应季节及门店账号。",
  },
  {
    id: "sources",
    name: "来源批号",
    icon: Sprout,
    group: "进销存业务",
    summary: "登记供应商批号，并在确认时保存产地与供应季节。",
  },
  {
    id: "shipments",
    name: "物流跟踪",
    icon: Truck,
    group: "进销存业务",
    summary: "跟踪发货、运输与到达节点，核对每次到货的数量差额。",
  },
  {
    id: "receipts",
    name: "验收入库",
    icon: ClipboardCheck,
    group: "进销存业务",
    summary: "登记实收与质量检查结果，按合格数量建立库存批次。",
  },
  {
    id: "production",
    name: "制作与领用",
    icon: Coffee,
    group: "进销存业务",
    summary: "按制作记录领用食材，优先使用较早到期的库存批次。",
  },
  {
    id: "waste",
    name: "损耗处理",
    icon: Trash2,
    group: "进销存业务",
    summary: "记录发生损耗的批次、处理原因与数量，由店长确认入账。",
  },
  {
    id: "trace",
    name: "双向追溯",
    icon: Route,
    group: "查询与分析",
    summary: "从供应批号查看食材去向，或由制作编号反查原料来源。",
  },
  {
    id: "stats",
    name: "统计分析",
    icon: ChartColumnIncreasing,
    group: "查询与分析",
    summary: "核对库存、领用、损耗及到货差异，按来源和日期筛选。",
  },
] as const;
const groups: Partial<Record<Tab, string>> = {
  masters: "masters",
  sources: "source_lot",
  shipments: "shipment",
  receipts: "receipt",
  production: "production",
  waste: "WASTE",
};
function Brand() {
  return (
    <div className="brand">
      <span className="mark">
        <Sprout size={24} strokeWidth={1.65} />
      </span>
      <span>
        <strong>食材手记</strong>
        <small>甜品店批次管理</small>
      </span>
    </div>
  );
}
function Login({ onLogin }: { onLogin: (u: User) => void }) {
  const [username, setUsername] = useState(""),
    [password, setPassword] = useState(""),
    [error, setError] = useState(""),
    [busy, setBusy] = useState(false);
  return (
    <div className="login">
      <aside className="login-side">
        <Brand />
        <div>
          <div className="login-motif" aria-hidden="true">
            <Sprout strokeWidth={0.8} />
          </div>
          <h1>
            甜品店
            <br />
            食材批次管理
          </h1>
          <p>从一批原料的到货，查到每一次制作领用。</p>
        </div>
        <footer>数据库应用实践 · 实验三</footer>
      </aside>
      <main>
        <form
          onSubmit={async (e) => {
            e.preventDefault();
            setBusy(true);
            setError("");
            try {
              onLogin(await api<User>("login", { username, password }));
            } catch (e) {
              setError((e as Error).message);
            } finally {
              setBusy(false);
            }
          }}
        >
          <div className="login-mobile">
            <Brand />
          </div>
          <h2>登录工作台</h2>
          <p>使用门店账号继续。</p>
          <label className="field">
            <span>账号</span>
            <div className="login-input">
              <UserRound size={17} />
              <input
                autoFocus
                required
                autoComplete="username"
                placeholder="请输入登录账号"
                value={username}
                onChange={(e) => setUsername(e.target.value)}
              />
            </div>
          </label>
          <label className="field">
            <span>密码</span>
            <div className="login-input">
              <LockKeyhole size={17} />
              <input
                required
                type="password"
                autoComplete="current-password"
                placeholder="请输入密码"
                value={password}
                onChange={(e) => setPassword(e.target.value)}
              />
            </div>
          </label>
          <ErrorLine text={error} />
          <button className="primary" disabled={busy}>
            {busy ? "正在登录…" : "登录"}
            <ArrowRight size={17} />
          </button>
        </form>
      </main>
    </div>
  );
}
function fromHash(): Tab {
  const value = location.hash.slice(1).split("?")[0];
  return nav.find((n) => n.id === value)?.id || "inventory";
}
function App() {
  const [user, setUser] = useState<User | null>(null),
    [loading, setLoading] = useState(true),
    [db, setDb] = useState<Store | null>(null),
    [loadError, setLoadError] = useState("");
  const [tab, setTab] = useState<Tab>(fromHash),
    [menu, setMenu] = useState(false),
    [editing, setEditing] = useState<FormArgs | null>(null),
    [notice, setNotice] = useState({ msg: "", bad: false }),
    [refreshing, setRefreshing] = useState(false);
  const [route, setRoute] = useState(0);
  const refresh = useCallback(async () => {
    setRefreshing(true);
    setLoadError("");
    try {
      setDb(await api<Store>("data"));
    } catch (e) {
      setLoadError((e as Error).message);
      throw e;
    } finally {
      setRefreshing(false);
    }
  }, []);
  useEffect(() => {
    let alive = true;
    api<User>("me")
      .then((u) => {
        if (alive && u?.id) setUser(u);
      })
      .catch(() => {})
      .finally(() => {
        if (alive) setLoading(false);
      });
    return () => {
      alive = false;
    };
  }, []);
  useEffect(() => {
    if (user) refresh().catch(() => {});
    else {
      setDb(null);
      setEditing(null);
      setNotice({ msg: "", bad: false });
    }
  }, [user, refresh]);
  useEffect(() => {
    const hash = () => {
      setTab(fromHash());
      setRoute((r) => r + 1);
      setMenu(false);
      setEditing(null);
      window.scrollTo(0, 0);
    };
    const expired = () => setUser(null);
    window.addEventListener("hashchange", hash);
    window.addEventListener("session-ended", expired);
    return () => {
      window.removeEventListener("hashchange", hash);
      window.removeEventListener("session-ended", expired);
    };
  }, []);
  useEffect(() => {
    if (!notice.msg) return;
    const timer = setTimeout(() => setNotice({ msg: "", bad: false }), 5000);
    return () => clearTimeout(timer);
  }, [notice]);
  const change: Change = async (action, payload) => {
    await api("action/" + action, payload);
    try {
      await refresh();
      setNotice({ msg: "操作已保存", bad: false });
    } catch {
      setNotice({ msg: "操作已保存，刷新数据时连接中断", bad: true });
    }
  };
  const warn = (msg: string) => setNotice({ msg, bad: true });
  const trace = (kind: string, id: Scalar) => {
    location.hash = "trace?" + new URLSearchParams({ kind, id: val(id) });
  };
  const selected = nav.find((n) => n.id === tab)!;
  const defaultTrace = (): TraceChoice => {
    const params = new URLSearchParams(location.hash.split("?")[1] || "");
    if (
      db &&
      ["source_lot", "ingredient_batch", "production_run"].includes(
        params.get("kind") || "",
      ) &&
      params.get("id")
    )
      return { kind: params.get("kind")!, id: params.get("id")! };
    const first = db && rows(db, "production_run")[0];
    return { kind: "production_run", id: first ? val(first.id) : "" };
  };
  if (loading)
    return (
      <div className="loading">
        <Sprout />
        正在连接门店工作台…
      </div>
    );
  if (!user) return <Login onLogin={setUser} />;
  const props: PageProps | undefined = db
    ? { db, user, change, edit: setEditing, trace, warn }
    : undefined;
  return (
    <div className="workspace">
      {menu && (
        <button
          aria-label="关闭导航"
          className="veil"
          onClick={() => setMenu(false)}
        />
      )}
      <aside className={"sidebar " + (menu ? "show" : "")}>
        <Brand />
        <nav aria-label="业务导航">
          {["库存管理", "进销存业务", "查询与分析"].map((g) => (
            <section key={g}>
              <h2>{g}</h2>
              {nav
                .filter((n) => n.group === g)
                .map((n) => (
                  <a
                    key={n.id}
                    className={n.id === tab ? "chosen" : ""}
                    href={"#" + n.id}
                    aria-current={n.id === tab ? "page" : undefined}
                    onClick={() => setMenu(false)}
                  >
                    <n.icon size={17} strokeWidth={1.6} />
                    {n.name}
                  </a>
                ))}
            </section>
          ))}
        </nav>
        <div className="account">
          <span className="avatar">
            {(user.display_name || user.username).slice(-1)}
          </span>
          <span>
            <b>{user.display_name}</b>
            <small>{status(user.role)}</small>
          </span>
          <button
            type="button"
            className="icon"
            aria-label="退出登录"
            title="退出登录"
            onClick={async () => {
              try {
                await api("logout", {});
                setUser(null);
              } catch (e) {
                warn((e as Error).message);
              }
            }}
          >
            <LogOut size={17} />
          </button>
        </div>
      </aside>
      <div className="main">
        <header className="topbar">
          <button
            className="mobile-menu icon"
            onClick={() => setMenu(true)}
            aria-label="打开导航"
          >
            <Menu size={20} />
          </button>
          <span>门店工作台</span>
          <ChevronRight size={14} />
          <b>{selected.name}</b>
          <div className="date">
            <CalendarDays size={15} />
            {db?.business_date || "—"}
          </div>
        </header>
        <main className="content">
          <div className="page-heading">
            <div>
              <h1>{selected.name}</h1>
              <p>{selected.summary}</p>
            </div>
            <button
              className="refresh"
              disabled={refreshing}
              onClick={() => refresh().catch(() => {})}
            >
              <RefreshCw size={15} className={refreshing ? "spin" : ""} />
              刷新
            </button>
          </div>
          <ErrorLine text={loadError} />
          {!db && !loadError && (
            <div className="loading">
              <RefreshCw size={17} />
              正在读取业务数据…
            </div>
          )}
          {props && db && (
            <>
              {tab === "inventory" ? (
                <Inventory {...props} />
              ) : tab === "stats" ? (
                <Stats db={db} />
              ) : tab === "trace" ? (
                <Trace
                  key={route}
                  db={db}
                  user={user}
                  edit={setEditing}
                  initial={defaultTrace()}
                />
              ) : (
                <Records key={tab} {...props} group={groups[tab]!} />
              )}
            </>
          )}
        </main>
      </div>
      {editing && db && (
        <Editor
          key={
            tab +
            "-" +
            (editing.table || editing.action) +
            "-" +
            (editing.row?.id || "new")
          }
          args={editing}
          user={user}
          db={db}
          change={change}
          onClose={() => setEditing(null)}
        />
      )}
      {notice.msg && (
        <div
          className={"toast " + (notice.bad ? "bad" : "")}
          role={notice.bad ? "alert" : "status"}
        >
          {notice.bad ? <History size={17} /> : <Check size={17} />}
          <span>{notice.msg}</span>
          <button
            aria-label="关闭消息"
            onClick={() => setNotice({ msg: "", bad: false })}
          >
            <X size={14} />
          </button>
        </div>
      )}
    </div>
  );
}
createRoot(document.getElementById("root")!).render(<App />);
