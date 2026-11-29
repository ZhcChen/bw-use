// bw-use 设计稿交互：纯原生 JavaScript，只做界面状态切换，不访问网络、不读写任何真实数据。
(() => {
  const D = window.BW_DATA;

  // —— 图标（线性风格，对应 SF Symbols 名称写在注释里，SwiftUI 实现时直接换成系统符号） ——
  const P = {
    globe: '<circle cx="12" cy="12" r="9"/><path d="M3 12h18M12 3c2.5 2.6 3.8 5.6 3.8 9s-1.3 6.4-3.8 9c-2.5-2.6-3.8-5.6-3.8-9S9.5 5.6 12 3z"/>', // globe
    plus: '<path d="M12 5v14M5 12h14"/>', // plus
    play: '<path d="M7 5l11 7-11 7z"/>', // play.fill
    stop: '<rect x="6" y="6" width="12" height="12" rx="2"/>', // stop.fill
    search: '<circle cx="11" cy="11" r="6.5"/><path d="M20 20l-4.2-4.2"/>', // magnifyingglass
    folder: '<path d="M3 7.5A1.5 1.5 0 0 1 4.5 6H9l2 2h8.5A1.5 1.5 0 0 1 21 9.5v8A1.5 1.5 0 0 1 19.5 19h-15A1.5 1.5 0 0 1 3 17.5z"/>', // folder
    tray: '<path d="M4 13l2.5-7h11L20 13v5a1 1 0 0 1-1 1H5a1 1 0 0 1-1-1z"/><path d="M4 13h4.5l1 2h5l1-2H20"/>', // tray.full
    bolt: '<path d="M13 3L5 14h6l-1 7 8-11h-6z"/>', // bolt
    network: '<circle cx="12" cy="5" r="2"/><circle cx="5" cy="19" r="2"/><circle cx="19" cy="19" r="2"/><path d="M12 7v5M12 12l-6 5M12 12l6 5"/>', // network
    clock: '<circle cx="12" cy="12" r="9"/><path d="M12 7v5l3 2"/>', // clock
    doc: '<path d="M7 3h7l5 5v12a1 1 0 0 1-1 1H7a1 1 0 0 1-1-1V4a1 1 0 0 1 1-1z"/><path d="M14 3v5h5M9 13h6M9 17h6"/>', // doc.text
    gear: '<circle cx="12" cy="12" r="3"/><path d="M19.4 15a1.7 1.7 0 0 0 .3 1.8l.1.1a2 2 0 1 1-2.8 2.8l-.1-.1a1.7 1.7 0 0 0-1.8-.3 1.7 1.7 0 0 0-1 1.5V21a2 2 0 1 1-4 0v-.1a1.7 1.7 0 0 0-1.1-1.5 1.7 1.7 0 0 0-1.8.3l-.1.1a2 2 0 1 1-2.8-2.8l.1-.1a1.7 1.7 0 0 0 .3-1.8 1.7 1.7 0 0 0-1.5-1H3a2 2 0 1 1 0-4h.1a1.7 1.7 0 0 0 1.5-1.1 1.7 1.7 0 0 0-.3-1.8l-.1-.1a2 2 0 1 1 2.8-2.8l.1.1a1.7 1.7 0 0 0 1.8.3H9a1.7 1.7 0 0 0 1-1.5V3a2 2 0 1 1 4 0v.1a1.7 1.7 0 0 0 1 1.5 1.7 1.7 0 0 0 1.8-.3l.1-.1a2 2 0 1 1 2.8 2.8l-.1.1a1.7 1.7 0 0 0-.3 1.8V9a1.7 1.7 0 0 0 1.5 1H21a2 2 0 1 1 0 4h-.1a1.7 1.7 0 0 0-1.5 1z"/>', // gearshape
    more: '<circle cx="5" cy="12" r="1.3"/><circle cx="12" cy="12" r="1.3"/><circle cx="19" cy="12" r="1.3"/>', // ellipsis
    back: '<path d="M15 5l-7 7 7 7"/>', // chevron.left
    chev: '<path d="M6 9l6 6 6-6"/>', // chevron.down
    dice: '<rect x="4" y="4" width="16" height="16" rx="3"/><circle cx="9" cy="9" r="1" fill="currentColor"/><circle cx="15" cy="15" r="1" fill="currentColor"/><circle cx="15" cy="9" r="1" fill="currentColor"/><circle cx="9" cy="15" r="1" fill="currentColor"/>', // dice
    shuffle: '<path d="M4 7h3.5c2 0 3 1 4.5 3.5S14.5 17 16.5 17H20M4 17h3.5c1.2 0 2-.4 2.8-1.2M14 7.8c.7-.6 1.5-.8 2.5-.8H20M17 4l3 3-3 3M17 14l3 3-3 3"/>', // shuffle
    refresh: '<path d="M20 11a8 8 0 1 0-2.3 5.7M20 5v6h-6"/>', // arrow.clockwise
    trash: '<path d="M4 7h16M9 7V4h6v3M6 7l1 13h10l1-13"/>', // trash
    copy: '<rect x="8" y="8" width="12" height="12" rx="2"/><path d="M16 8V5a1 1 0 0 0-1-1H5a1 1 0 0 0-1 1v10a1 1 0 0 0 1 1h3"/>', // doc.on.doc
    edit: '<path d="M4 20h4L19 9l-4-4L4 16z"/>', // pencil
    filter: '<path d="M4 6h16M7 12h10M10 18h4"/>', // line.3.horizontal.decrease
    sort: '<path d="M7 4v16M3 16l4 4 4-4M17 20V4M13 8l4-4 4 4"/>', // arrow.up.arrow.down
    apple: '<path d="M16.5 12.6c0-2.3 1.9-3.4 2-3.5-1.1-1.6-2.8-1.8-3.4-1.8-1.4-.1-2.8.9-3.5.9s-1.8-.9-3-.9C6.900 7.3 5.3 8.300 4.5 9.800c-1.7 2.900-.4 7.200 1.200 9.500.8 1.100 1.700 2.400 2.900 2.400 1.200-.1 1.600-.8 3-.8s1.800.8 3 .8c1.300 0 2.100-1.100 2.800-2.300.9-1.300 1.300-2.600 1.300-2.700-.1 0-2.600-1-2.600-4.100zM14.200 5.700c.6-.8 1.100-1.800 1-2.900-.9 0-2.100.6-2.700 1.400-.6.700-1.100 1.800-1 2.800 1 .1 2.100-.5 2.700-1.300z" fill="currentColor" stroke="none"/>', // apple.logo
    windows: '<path d="M3 5.5l7.5-1v7H3zM12 4.3L21 3v8.5h-9zM3 12.5h7.5v7L3 18.5zM12 12.5h9V21l-9-1.3z" fill="currentColor" stroke="none"/>',
    linux: '<path d="M12 2.8c-2.300 0-3.600 1.800-3.600 4.300 0 1.500-.6 2.500-1.600 3.900C5.700 12.500 5 14.200 5 16c0 2.400 1.700 4 3.800 4h6.400c2.100 0 3.800-1.600 3.800-4 0-1.800-.7-3.500-1.800-5-1-1.400-1.600-2.400-1.600-3.900 0-2.500-1.300-4.300-3.600-4.300z" fill="currentColor" stroke="none"/><ellipse class="cut" cx="12" cy="15.200" rx="3" ry="3.900"/><circle class="cut" cx="10.700" cy="7.300" r=".9"/><circle class="cut" cx="13.300" cy="7.300" r=".9"/><path d="M6.800 21h3.600M13.600 21h3.600" stroke-width="2"/>', // 企鹅轮廓
    import: '<path d="M12 3v12M7 10l5 5 5-5M4 17v2a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2v-2"/>', // square.and.arrow.down
    check: '<path d="M5 12.5l4.500 4.500L19 7.500"/>', // checkmark
    xmark: '<path d="M6 6l12 12M18 6L6 18"/>', // xmark
    info: '<circle cx="12" cy="12" r="9"/><path d="M12 11v6M12 7.5v.5"/>', // info.circle
    lock: '<rect x="5" y="11" width="14" height="9" rx="2"/><path d="M8 11V8a4 4 0 0 1 8 0v3"/>', // lock
    sidebar: '<rect x="3" y="4" width="18" height="16" rx="2"/><path d="M9 4v16"/>', // sidebar.left
    finder: '<rect x="3" y="4" width="18" height="16" rx="2"/><path d="M12 4v16M8 9v1M16 9v1M8 15c2.500 1.500 5.500 1.500 8 0"/>',
    tag: '<path d="M3 12V4a1 1 0 0 1 1-1h8l9 9-9 9z"/><circle cx="7.500" cy="7.500" r="1.300"/>', // tag
    spark: '<path d="M12 3v4M12 17v4M3 12h4M17 12h4M5.600 5.600l2.800 2.800M15.600 15.600l2.800 2.800M5.600 18.400l2.800-2.800M15.600 8.400l2.800-2.800"/>',
  };
  const icon = (name, cls = "i") => `<svg class="${cls}" viewBox="0 0 24 24">${P[name] || ""}</svg>`;
  const osIcon = (os) => icon(os === "mac" ? "apple" : os === "win" ? "windows" : "linux");

  // —— 状态 ——
  const state = {
    screen: "browsers", // browsers | editor | proxies | temp | logs | settings
    editorMode: "create", // create | edit
    editId: null,
    groupFilter: null,
    tab: "all", // all | running
    selected: new Set(),
    listState: "normal", // normal | empty | selected
    sheet: null, // groups | proxy | import-1..4 | delete | move
    menu: null, // { id, x, y }
    collapsed: new Set(["fp-adv"]),
    logLevel: "ALL",
    toast: null,
    query: "",
  };

  const $ = (sel) => document.querySelector(sel);
  const esc = (s) => String(s).replace(/[&<>"]/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;" })[c]);
  const groupOf = (id) => D.groups.find((g) => g.id === id);
  const proxyOf = (id) => D.proxies.find((p) => p.id === id);
  const statusLabel = { running: "运行中", stopped: "已停止", launching: "启动中", error: "启动失败" };
  const runningCount = () => D.browsers.filter((b) => b.status === "running").length;

  // —— 侧边栏 ——
  function sidebar() {
    const all = D.browsers.length;
    const item = (screen, ic, label, extra = "", active = false, attrs = "") =>
      `<div class="side-item${active ? " active" : ""}" data-act="nav" data-screen="${screen}" ${attrs}>${ic}<span>${label}</span>${extra}</div>`;
    const onList = state.screen === "browsers";
    const groups = D.groups
      .map((g) => {
        const n = D.browsers.filter((b) => b.groupId === g.id).length;
        return `<div class="side-item sub${onList && state.groupFilter === g.id ? " active" : ""}" data-act="group" data-id="${g.id}"><span class="dot" style="background:${g.color}"></span><span>${g.name}</span><span class="count">${n}</span></div>`;
      })
      .join("");
    const ungrouped = D.browsers.filter((b) => !b.groupId).length;
    return `
      <aside class="sidebar">
        <div class="traffic"><span></span><span></span><span></span></div>
        <div class="brand"><div class="logo">${icon("globe")}</div>bw-use</div>
        <button class="new-btn" data-act="create">${icon("plus")}新建浏览器</button>
        <div class="side-scroll">
          ${item("browsers", icon("globe"), "全部浏览器", `<span class="count">${all}</span>`, onList && !state.groupFilter)}
          <div class="side-title">分组<span class="act" data-act="sheet" data-sheet="groups" title="管理分组">${icon("gear")}</span></div>
          ${groups}
          <div class="side-item sub${onList && state.groupFilter === "none" ? " active" : ""}" data-act="group" data-id="none"><span class="dot" style="background:var(--text-3)"></span><span>未分组</span><span class="count">${ungrouped}</span></div>
          <div class="side-title">工具</div>
          ${item("proxies", icon("network"), "代理库", `<span class="count">${D.proxies.length}</span>`, state.screen === "proxies")}
          ${item("temp", icon("bolt"), "临时浏览器", `<span class="count">${D.tempBrowsers.length}</span>`, state.screen === "temp")}
          ${item("logs", icon("doc"), "日志", "", state.screen === "logs")}
          <div class="side-title">应用</div>
          ${item("settings", icon("gear"), "设置", "", state.screen === "settings")}
        </div>
        <div class="side-foot"><span class="run-pill">${runningCount()} 个运行中</span><span class="ver">v0.1.0</span></div>
      </aside>`;
  }

  // —— 浏览器列表 ——
  function filteredBrowsers() {
    let list = D.browsers;
    if (state.groupFilter === "none") list = list.filter((b) => !b.groupId);
    else if (state.groupFilter) list = list.filter((b) => b.groupId === state.groupFilter);
    if (state.tab === "running") list = list.filter((b) => b.status === "running" || b.status === "launching");
    const q = state.query.trim().toLowerCase();
    if (q) {
      list = list.filter((b) => {
        const p = proxyOf(b.proxyId);
        return [b.name, b.note, `#${b.serial}`, p && p.name, p && p.host, p && p.ip].some((s) => s && String(s).toLowerCase().includes(q));
      });
    }
    return list;
  }

  function browsersScreen() {
    const title = state.groupFilter === "none" ? "未分组" : state.groupFilter ? groupOf(state.groupFilter).name : "全部浏览器";
    const list = state.listState === "empty" ? [] : filteredBrowsers();
    const allInScope = state.groupFilter === "none" ? D.browsers.filter((b) => !b.groupId) : state.groupFilter ? D.browsers.filter((b) => b.groupId === state.groupFilter) : D.browsers;
    const runN = allInScope.filter((b) => b.status === "running" || b.status === "launching").length;

    const toolbar = `
      <div class="toolbar">
        <h1>${title}</h1>
        <div class="seg">
          <button class="${state.tab === "all" ? "on" : ""}" data-act="tab" data-tab="all">全部 <span class="n">${state.listState === "empty" ? 0 : allInScope.length}</span></button>
          <button class="${state.tab === "running" ? "on" : ""}" data-act="tab" data-tab="running">运行中 <span class="n">${state.listState === "empty" ? 0 : runN}</span></button>
        </div>
        <div class="spacer"></div>
        <div class="search">${icon("search")}<input id="list-search" placeholder="搜索名称、备注、代理" value="${esc(state.query)}" autocomplete="off" spellcheck="false">${state.query ? `<button class="search-clear" data-act="clear-query" title="清除搜索">${icon("xmark")}</button>` : "<kbd>⌘F</kbd>"}</div>
        <button class="btn icon" title="刷新状态" data-act="toast" data-msg="已刷新运行状态">${icon("refresh")}</button>
        <button class="btn primary" data-act="create">${icon("plus")}新建</button>
      </div>`;

    if (state.listState === "empty" || !D.browsers.length) {
      return `${toolbar}
        <div class="empty"><div>
          <div class="ill">${icon("globe")}</div>
          <h3>还没有浏览器</h3>
          <p>每个浏览器都有独立的指纹、代理和数据目录，互不影响。可以新建一个，或者把旧版 bw-use 的数据导入进来。</p>
          <div class="row"><button class="btn" data-act="sheet" data-sheet="import-1">${icon("import")}从旧版导入</button><button class="btn primary" data-act="create">${icon("plus")}新建浏览器</button></div>
        </div></div>`;
    }

    const sel = state.selected;
    const filters = `
      <div class="filterbar">
        <button class="chip">系统<span class="x">${icon("chev")}</span></button>
        <button class="chip">代理<span class="x">${icon("chev")}</span></button>
        <button class="chip">状态<span class="x">${icon("chev")}</span></button>
        <div class="spacer" style="flex:1"></div>
        <button class="btn ghost sm">${icon("sort")}创建时间：新到旧</button>
      </div>`;
    const bulk = sel.size
      ? `<div class="bulkbar">已选 ${sel.size} 个
          <button class="btn sm" data-act="toast" data-msg="已启动 ${sel.size} 个浏览器">${icon("play")}启动</button>
          <button class="btn sm" data-act="toast" data-msg="已停止所选浏览器">${icon("stop")}停止</button>
          <button class="btn sm" data-act="sheet" data-sheet="move">${icon("folder")}移动到分组</button>
          <button class="btn sm danger" data-act="sheet" data-sheet="delete">${icon("trash")}删除</button>
          <span class="spacer"></span>
          <button class="btn ghost sm" data-act="clear-sel">取消选择</button>
        </div>`
      : "";

    const statusbar = `<div class="statusbar"><span>${state.query ? `找到 ${list.length} 个` : `共 ${list.length} 个浏览器`}</span><span>${runningCount()} 个运行中</span><span class="spacer"></span><span>数据目录 ~/Library/Application Support/org.nsngc.bw-use</span></div>`;

    if (!list.length) {
      const [msg, action] = state.query
        ? [`没有名称、备注或代理包含“${esc(state.query)}”的浏览器。`, `<button class="btn" data-act="clear-query">清除搜索</button>`]
        : state.tab === "running"
          ? ["当前范围内没有正在运行的浏览器。", `<button class="btn" data-act="tab" data-tab="all">查看全部</button>`]
          : ["这个分组里还没有浏览器。", `<button class="btn primary" data-act="create">${icon("plus")}新建浏览器</button>`];
      return `${toolbar}${filters}
        <div class="empty"><div>
          <div class="ill muted-ill">${icon("search")}</div>
          <h3>没有匹配的浏览器</h3>
          <p>${msg}</p>
          <div class="row">${action}</div>
        </div></div>
        ${statusbar}`;
    }

    const rows = list
      .map((b) => {
        const g = groupOf(b.groupId);
        const p = proxyOf(b.proxyId);
        const on = sel.has(b.id);
        const launch =
          b.status === "running"
            ? `<button class="run-btn stop" data-act="toggle-run" data-id="${b.id}">${icon("stop")}停止</button>`
            : b.status === "launching"
              ? `<button class="run-btn wait" disabled><span class="spin"></span>启动中</button>`
              : `<button class="run-btn" data-act="toggle-run" data-id="${b.id}">${icon("play")}启动</button>`;
        const exit = p
          ? p.status === "ok"
            ? `<div class="stack"><span class="ip"><span class="cc">${p.cc}</span>${p.ip}</span><span class="tiny">${p.region} · <span class="lat ${p.latency < 150 ? "good" : p.latency < 250 ? "mid" : "bad"}">${p.latency} ms</span></span></div>`
            : p.status === "fail"
              ? `<div class="stack"><span class="bad-text">检测失败</span><span class="tiny">代理无法连接</span></div>`
              : `<div class="stack"><span class="muted">未检测</span><span class="tiny">启动时自动检测</span></div>`
          : `<div class="stack"><span class="muted">本机网络</span><span class="tiny">未使用代理</span></div>`;
        return `<tr class="${on ? "sel" : ""}" data-row="${b.id}">
          <td class="pin-l"><div class="first">
            <input type="checkbox" data-act="sel" data-id="${b.id}" ${on ? "checked" : ""}>
            <span class="os-mark ${b.os}" title="${D.platforms[b.os].label}">${osIcon(b.os)}</span>
            <div class="name-cell"><b>${b.name}</b><span><em>#${b.serial}</em>${b.note ? ` · ${b.note}` : ""}</span></div>
          </div></td>
          <td><span class="pill ${b.status}">${statusLabel[b.status]}</span>${b.status === "error" ? `<div class="tiny err-tip">${b.note}</div>` : ""}</td>
          <td>${g ? `<span class="tag" style="--c:${g.color}"><span class="dot"></span>${g.name}</span>` : '<span class="muted">未分组</span>'}</td>
          <td>${p ? `<div class="stack"><span class="ptype">${p.type}</span><span class="code">${p.host}:${p.port}</span></div>` : '<span class="muted">直连</span>'}</td>
          <td>${exit}</td>
          <td><div class="stack"><span>Chrome 142</span><span class="tiny">${D.platforms[b.os].platform}</span></div></td>
          <td><div class="stack"><span>${b.language}</span><span class="tiny">${b.timezone}</span></div></td>
          <td class="code">${b.screen}</td>
          <td><div class="stack"><span>${b.lastOpened}</span><span class="tiny">创建 ${b.createdAt.slice(5, 10)}</span></div></td>
          <td class="pin-r"><div class="last">
            ${launch}
            <button class="icon-btn" title="编辑" data-act="edit" data-id="${b.id}">${icon("edit")}</button>
            <button class="icon-btn" title="更多" data-act="menu" data-id="${b.id}">${icon("more")}</button>
          </div></td>
        </tr>`;
      })
      .join("");

    const allChecked = list.every((b) => sel.has(b.id));
    const someChecked = !allChecked && list.some((b) => sel.has(b.id));
    const th = (label, sortable = false, cls = "") => `<th class="${cls}">${label}${sortable ? `<span class="sort">${icon("sort")}</span>` : ""}</th>`;
    return `${toolbar}${filters}${bulk}
      <div class="table-wrap bt-wrap" data-scroll="browsers"><table class="grid bt">
        <thead><tr>
          <th class="pin-l"><div class="first"><input type="checkbox" data-act="sel-all" ${allChecked ? "checked" : ""} ${someChecked ? 'data-indeterminate="1"' : ""}><span>浏览器</span><span class="sort">${icon("sort")}</span></div></th>
          ${th("状态")}${th("分组")}${th("代理")}${th("出口 IP / 地区")}${th("内核")}${th("语言 / 时区")}${th("分辨率")}${th("最近打开", true)}
          <th class="pin-r"><div class="last">操作</div></th>
        </tr></thead>
        <tbody>${rows}</tbody>
      </table></div>
      ${statusbar}`;
  }

  // —— 创建 / 编辑 ——
  function seg(options, on) {
    return `<div class="seg">${options.map((o) => `<button class="${o === on ? "on" : ""}" data-act="seg">${o}</button>`).join("")}</div>`;
  }
  function field(label, ctl, cls = "") {
    return `<div class="field ${cls}"><label>${label}</label><div class="ctl">${ctl}</div></div>`;
  }
  function section(id, title, body, opts = {}) {
    const collapsible = opts.collapsible;
    const collapsed = collapsible && state.collapsed.has(id);
    const head = collapsible
      ? `<h2 class="collapse-head" data-act="collapse" data-id="${id}"><span class="chev">${icon("chev")}</span>${title}${opts.hint ? `<span class="hint">${opts.hint}</span>` : ""}${opts.acts ? `<span class="acts">${opts.acts}</span>` : ""}</h2>`
      : `<h2>${title}${opts.hint ? `<span class="hint">${opts.hint}</span>` : ""}${opts.acts ? `<span class="acts">${opts.acts}</span>` : ""}</h2>`;
    return `<div class="section${collapsed ? " collapsed" : ""}">${head}<div class="collapse-body">${body}</div></div>`;
  }

  function editorScreen() {
    const editing = state.editorMode === "edit";
    const b = editing ? D.browsers.find((x) => x.id === state.editId) : null;
    const os = b ? b.os : "win";
    const plat = D.platforms[os];
    const g = b ? groupOf(b.groupId) : D.groups[0];
    const p = b ? proxyOf(b.proxyId) : D.proxies[0];
    const name = b ? b.name : "";

    const basic = section(
      "basic",
      "基本信息",
      field("名称", `<input class="input w-full" placeholder="例如：店铺主号" value="${name}">`) +
        field("分组", `<span class="select">${g ? `<span class="tag"><span class="dot" style="background:${g.color}"></span>${g.name}</span>` : "未分组"}</span><button class="btn ghost sm" data-act="sheet" data-sheet="groups">管理分组</button>`) +
        field("备注", `<textarea class="textarea" placeholder="可选，显示在列表名称下方">${b ? b.note : ""}</textarea>`, "top"),
    );

    const proxy = section(
      "proxy",
      "代理",
      field("连接方式", seg(["不使用代理", "从代理库选择", "自定义"], p ? "从代理库选择" : "不使用代理")) +
        (p
          ? field(
              "",
              `<div class="proxy-pick"><span class="os-badge">${icon("network")}</span><div class="meta"><b>${p.name}</b><div>${p.type} · ${p.host}:${p.port}${p.auth ? " · 已设认证" : ""}</div></div>${p.status === "ok" ? `<span class="status ok">${p.latency} ms · ${p.region}</span>` : p.status === "fail" ? '<span class="status fail">连接失败</span>' : '<span class="status untested">未测试</span>'}<button class="btn sm" data-act="toast" data-msg="代理测试通过：${p.latency || 120} ms">测试</button><button class="btn sm">更换</button></div>`,
            )
          : "") +
        field("", `<span class="help">自定义时可直接粘贴 <code class="code">IP:端口:用户名:密码</code>，会自动拆分。语言、时区可跟随代理出口 IP 自动匹配。</span>`),
    );

    const fp = section(
      "fp",
      "指纹",
      field("操作系统", `<div class="seg"><button class="${os === "win" ? "on" : ""}" data-act="seg">${icon("windows")}Windows</button><button class="${os === "mac" ? "on" : ""}" data-act="seg">${icon("apple")}macOS</button><button class="${os === "linux" ? "on" : ""}" data-act="seg">${icon("linux")}Linux</button></div>`) +
        field("User-Agent", `<div class="with-dice"><textarea class="textarea mono" rows="2">${plat.ua}</textarea><span class="dice" title="随机" data-act="toast" data-msg="已随机生成 User-Agent">${icon("shuffle")}</span></div>`, "top") +
        field("语言", seg(["跟随代理 IP", "自定义"], "跟随代理 IP") + `<span class="help">当前：${b ? b.language : "en-US"}</span>`) +
        field("时区", seg(["跟随代理 IP", "自定义"], "跟随代理 IP") + `<span class="help">当前：${b ? b.timezone : "America/New_York"}</span>`) +
        field("分辨率", seg(["跟随系统", "自定义"], "自定义") + `<span class="select" style="min-width:130px">${b ? b.screen : "1920×1080"}</span><span class="help">像素比</span><span class="select" style="min-width:70px">2</span>`) +
        field("WebRTC", seg(["替换为代理 IP", "真实", "禁用"], "替换为代理 IP")) +
        field("Canvas", seg(["随机噪声", "真实"], "随机噪声")) +
        field("AudioContext", seg(["随机噪声", "真实"], "随机噪声")),
      { acts: `<button class="btn sm" data-act="toast" data-msg="已随机生成整套指纹">${icon("shuffle")}随机生成整套</button>` },
    );

    const fpAdv = section(
      "fp-adv",
      "高级指纹",
      field("WebGL", seg(["随机", "真实", "自定义"], "自定义")) +
        field("WebGL Vendor", `<div class="with-dice"><input class="input w-full mono" value="${os === "mac" ? "Google Inc. (Apple)" : os === "win" ? "Google Inc. (NVIDIA)" : "Google Inc. (Intel)"}"><span class="dice">${icon("shuffle")}</span></div>`) +
        field("WebGL Renderer", `<div class="with-dice"><input class="input w-full mono" value="${os === "mac" ? "ANGLE (Apple, ANGLE Metal Renderer: Apple M2, Unspecified Version)" : os === "win" ? "ANGLE (NVIDIA, NVIDIA GeForce RTX 3060 Direct3D11 vs_5_0 ps_5_0, D3D11)" : "ANGLE (Intel, Mesa Intel(R) UHD Graphics 630, OpenGL 4.6)"}"><span class="dice">${icon("shuffle")}</span></div>`) +
        field("CPU 核心", `<span class="select" style="min-width:90px">8</span><span class="help" style="margin-left:12px">内存</span><span class="select" style="min-width:90px">8 GB</span>`) +
        field("字体", seg(["随机", "跟随系统"], "随机")) +
        field("媒体设备", `<span class="help">麦克风</span><input class="input w-s" value="1"><span class="help">扬声器</span><input class="input w-s" value="1"><span class="help">摄像头</span><input class="input w-s" value="1">`) +
        field("网络类型", seg(["WiFi", "以太网", "4G"], "WiFi")) +
        field("Do Not Track", seg(["开启", "关闭", "不设置"], "不设置")) +
        field("触控点", seg(["0（桌面）", "1", "5"], "0（桌面）")),
      { collapsible: true, hint: "一般保持默认即可" },
    );

    const opts = section(
      "opts",
      "选项",
      field("禁用跨域限制", `<span class="toggle${b && b.disableCors ? " on" : ""}" data-act="toggle"></span><span class="help">仅调试用，启动参数加 --disable-web-security</span>`) +
        field("Dock 独立图标", `<span class="toggle${!b || b.customIcon ? " on" : ""}" data-act="toggle"></span><span class="help">每个浏览器在 Dock 中显示独立图标与名称，便于区分</span>`) +
        field("启动时打开", `<input class="input w-full" placeholder="可选，多个网址用换行分隔">`),
    );

    const preview = `
      <aside class="preview">
        <div class="pv-card">
          <div class="pv-hero"><div class="screen">${osIcon(os)}</div><span class="res">${b ? b.screen : "1920×1080"}</span></div>
          <div class="pv-title">${icon("spark")}指纹概览</div>
          <dl class="pv-list">
            <dt>系统</dt><dd>${plat.label} · ${plat.platform}</dd>
            <dt>User-Agent</dt><dd>${plat.ua}</dd>
            <dt>语言</dt><dd>跟随代理 IP</dd>
            <dt>时区</dt><dd>跟随代理 IP</dd>
            <dt>WebRTC</dt><dd>替换为代理 IP</dd>
            <dt>Canvas</dt><dd>随机噪声</dd>
            <dt>WebGL</dt><dd>${os === "mac" ? "Apple M2 (Metal)" : os === "win" ? "NVIDIA GeForce RTX 3060 (D3D11)" : "Mesa Intel UHD 630"}</dd>
            <dt>硬件</dt><dd>8 核 · 8 GB</dd>
            <dt>代理</dt><dd class="${p && p.status === "ok" ? "ok" : ""}">${p ? `${p.type} ${p.region || p.host}` : "直连"}</dd>
          </dl>
        </div>
        <div class="pv-actions">
          <button class="btn" data-act="toast" data-msg="已随机生成整套指纹">${icon("shuffle")}随机生成整套指纹</button>
          <button class="btn" data-act="toast" data-msg="已用当前配置打开检测页">${icon("globe")}用当前配置预览检测页</button>
        </div>
        <div class="tip-card"><b>提示</b>：语言、时区、WebRTC 跟随代理出口 IP 时，启动前会先测试代理；代理不可用会停止启动并提示原因。</div>
      </aside>`;

    return `
      <div class="toolbar">
        <button class="back" data-act="nav" data-screen="browsers">${icon("back")}</button>
        <h1>${editing ? `编辑浏览器` : "新建浏览器"}</h1>
        ${editing ? `<span class="sub">#${b.serial} · ${b.name}</span>` : ""}
        <div class="spacer"></div>
        ${editing ? "" : seg(["单个创建", "批量创建"], "单个创建")}
      </div>
      <div class="editor">
        <div class="form-scroll">${basic}${proxy}${fp}${fpAdv}${opts}</div>
        ${preview}
      </div>
      <div class="footerbar">
        <button class="btn ghost">${icon("copy")}从已有浏览器复制配置</button>
        <span class="spacer"></span>
        <button class="btn" data-act="nav" data-screen="browsers">取消</button>
        ${editing ? "" : `<button class="btn" data-act="toast" data-msg="已创建并启动">创建并启动</button>`}
        <button class="btn primary" data-act="save">${editing ? "保存" : "创建"}</button>
      </div>`;
  }

  // —— 代理库 ——
  function proxiesScreen() {
    const rows = D.proxies
      .map((p) => {
        const used = D.browsers.filter((b) => b.proxyId === p.id).length;
        const st = p.status === "ok" ? `<span class="status ok">${p.latency} ms</span>` : p.status === "fail" ? '<span class="status fail">连接失败</span>' : '<span class="status untested">未测试</span>';
        return `<tr>
          <td class="cb"><input type="checkbox"></td>
          <td><div class="name-cell"><b>${p.name}</b></div></td>
          <td><span class="ptype">${p.type}</span></td>
          <td class="code">${p.host}:${p.port}</td>
          <td>${p.auth ? `<span class="os">${icon("lock")}已设置</span>` : '<span class="muted">无</span>'}</td>
          <td>${p.ip ? `<div class="proxy-cell"><span class="code">${p.ip}</span><span class="tiny">${p.region}</span></div>` : '<span class="muted">—</span>'}</td>
          <td>${st}</td>
          <td class="muted">${used} 个</td>
          <td class="acts"><div class="row-acts"><button class="btn sm" data-act="toast" data-msg="测试中…">测试</button><button class="icon-btn" title="更多">${icon("more")}</button></div></td>
        </tr>`;
      })
      .join("");
    return `
      <div class="toolbar">
        <h1>代理库</h1><span class="sub">保存常用代理，创建浏览器时直接选用</span>
        <div class="spacer"></div>
        <div class="search">${icon("search")}<input placeholder="搜索名称、地址"></div>
        <button class="btn" data-act="toast" data-msg="正在测试全部代理…">${icon("bolt")}全部测试</button>
        <button class="btn primary" data-act="sheet" data-sheet="proxy">${icon("plus")}添加代理</button>
      </div>
      <div class="table-wrap"><table class="grid">
        <thead><tr><th class="cb"><input type="checkbox"></th><th>名称</th><th>类型</th><th>地址</th><th>认证</th><th>出口 IP / 地区</th><th>连通性</th><th>使用中</th><th></th></tr></thead>
        <tbody>${rows}</tbody>
      </table></div>
      <div class="statusbar"><span>共 ${D.proxies.length} 个代理</span><span>代理密码保存在系统钥匙串</span></div>`;
  }

  // —— 临时浏览器 ——
  function tempScreen() {
    const cards = D.tempBrowsers
      .map(
        (t, i) => `<div class="card">
          <div class="h"><span class="os-badge">${icon("bolt")}</span>临时浏览器 ${i + 1}<span class="status running" style="margin-left:auto">运行中</span></div>
          <dl class="kv"><dt>启动于</dt><dd>${t.startedAt}</dd><dt>进程</dt><dd>${t.pid}</dd><dt>目录</dt><dd>${t.dir}</dd></dl>
          <div class="row"><button class="btn sm">${icon("globe")}切到前台</button><button class="btn sm danger" data-act="toast" data-msg="已关闭并清理数据">${icon("xmark")}关闭并清理</button></div>
        </div>`,
      )
      .join("");
    return `
      <div class="toolbar">
        <h1>临时浏览器</h1><span class="sub">用完即删，不保存任何数据</span>
        <div class="spacer"></div>
        <button class="btn danger" data-act="toast" data-msg="已关闭全部临时浏览器">${icon("xmark")}全部关闭</button>
        <button class="btn primary" data-act="toast" data-msg="临时浏览器已启动">${icon("plus")}打开临时浏览器</button>
      </div>
      <div class="banner">${icon("info")}临时浏览器使用全新的空白配置，关闭后会自动删除它的数据目录；应用退出时也会一并清理。<span class="spacer"></span></div>
      <div class="cards">${cards}</div>`;
  }

  // —— 日志 ——
  function logsScreen() {
    const levels = ["ALL", "INFO", "WARN", "ERROR"];
    const list = D.logs.filter((l) => state.logLevel === "ALL" || l.level === state.logLevel);
    const rows = list
      .map((l) => `<tr><td class="code" style="padding-left:16px">${l.time}</td><td><span class="lvl ${l.level}">${l.level}</span></td><td class="code">${l.source}</td><td class="msg">${l.message}</td><td class="code">${l.detail}</td></tr>`)
      .join("");
    return `
      <div class="toolbar">
        <h1>日志</h1>
        <div class="seg">${levels.map((v) => `<button class="${state.logLevel === v ? "on" : ""}" data-act="lvl" data-lvl="${v}">${v === "ALL" ? "全部" : v}</button>`).join("")}</div>
        <div class="spacer"></div>
        <div class="search">${icon("search")}<input placeholder="搜索消息、来源"></div>
        <button class="btn">${icon("finder")}在 Finder 中显示</button>
        <button class="btn danger" data-act="toast" data-msg="日志已清空">${icon("trash")}清空</button>
      </div>
      <div class="table-wrap"><table class="grid logs">
        <thead><tr><th style="padding-left:16px">时间</th><th>级别</th><th>来源</th><th>消息</th><th>详情</th></tr></thead>
        <tbody>${rows}</tbody>
      </table></div>
      <div class="statusbar"><span>${list.length} 条</span><span>日志文件 ~/Library/Logs/bw-use/</span></div>`;
  }

  // —— 设置 ——
  function settingsScreen() {
    return `
      <div class="toolbar"><h1>设置</h1></div>
      <div class="settings">
        <div class="group"><h3>浏览器内核</h3><div class="box">
          <div class="line"><div class="l">Chrome 路径<div>用于启动所有浏览器</div></div><span class="path">/Applications/Google Chrome.app</span><button class="btn sm">更改…</button></div>
          <div class="line"><div class="l">检测到的版本</div><span class="muted">142.0.7444.60</span></div>
        </div></div>
        <div class="group"><h3>数据</h3><div class="box">
          <div class="line"><div class="l">数据目录<div>数据库与全部浏览器 profile</div></div><span class="path">~/Library/Application Support/org.nsngc.bw-use</span><button class="btn sm">${icon("finder")}显示</button></div>
          <div class="line"><div class="l">从旧版导入<div>把旧版 bw-use（网页版）的浏览器、分组、代理库导入进来，旧数据保持不变</div></div><button class="btn sm" data-act="sheet" data-sheet="import-1">${icon("import")}开始导入…</button></div>
          <div class="line"><div class="l">退出时关闭所有浏览器</div><span class="toggle on" data-act="toggle"></span></div>
        </div></div>
        <div class="group"><h3>代理</h3><div class="box">
          <div class="line"><div class="l">测试地址<div>用于代理连通性测试与出口 IP 检测</div></div><input class="input w-m" value="https://api.ipify.org?format=json"></div>
          <div class="line"><div class="l">启动前测试代理<div>代理不可用时停止启动</div></div><span class="toggle on" data-act="toggle"></span></div>
        </div></div>
        <div class="group"><h3>关于</h3><div class="box">
          <div class="line"><div class="l">bw-use<div>org.nsngc.bw-use · 版本 0.1.0</div></div><button class="btn sm">检查更新</button></div>
        </div></div>
      </div>`;
  }

  // —— Sheet ——
  function sheet() {
    const s = state.sheet;
    if (!s) return "";
    let html = "";
    if (s === "groups") {
      html = `<div class="sheet">
        <div class="sh-head"><h3>管理分组</h3><p>分组只用于归类，删除分组不会删除其中的浏览器（会变成未分组）。</p></div>
        <div class="sh-body"><div class="group-list">${D.groups
          .map((g) => `<div class="gl"><span class="dot" style="background:${g.color}"></span>${g.name}<span class="n">${D.browsers.filter((b) => b.groupId === g.id).length} 个</span><button class="btn ghost icon">${icon("edit")}</button><button class="btn ghost icon danger">${icon("trash")}</button></div>`)
          .join("")}</div>
          <div style="display:flex;gap:8px;margin-top:10px"><input class="input w-full" placeholder="新分组名称"><button class="btn">${icon("plus")}添加</button></div></div>
        <div class="sh-foot"><button class="btn primary" data-act="close-sheet">完成</button></div></div>`;
    } else if (s === "proxy") {
      html = `<div class="sheet">
        <div class="sh-head"><h3>添加代理</h3><p>可以直接粘贴代理串，自动拆分到下面各项。</p></div>
        <div class="sh-body">
          ${field("代理串", `<input class="input w-full mono" placeholder="IP:端口:用户名:密码" value="203.0.113.24:1080:user01:••••••">`)}
          ${field("名称", `<input class="input w-full" value="美西住宅 02">`)}
          ${field("类型", seg(["HTTP", "HTTPS", "SOCKS5"], "SOCKS5"))}
          ${field("地址", `<input class="input w-full mono" value="203.0.113.24"><span class="help">端口</span><input class="input w-s mono" value="1080">`)}
          ${field("用户名", `<input class="input w-full mono" value="user01">`)}
          ${field("密码", `<input class="input w-full mono" type="password" value="secret"><span class="help">${icon("lock")}存钥匙串</span>`)}
          <div class="note" style="margin-top:8px"><span class="status ok">测试通过 · 182 ms · 美国 · 洛杉矶 · 203.0.113.24</span></div>
        </div>
        <div class="sh-foot"><button class="btn left" data-act="toast" data-msg="代理测试通过">${icon("bolt")}测试</button><button class="btn" data-act="close-sheet">取消</button><button class="btn primary" data-act="close-sheet">保存</button></div></div>`;
    } else if (s === "delete") {
      const n = state.selected.size || 1;
      html = `<div class="sheet">
        <div class="sh-head"><h3>删除 ${n} 个浏览器？</h3><p>浏览器的指纹配置和整个数据目录（Cookie、登录状态、扩展、历史记录）都会被删除，无法恢复。运行中的浏览器会先被关闭。</p></div>
        <div class="sh-body"><label style="display:flex;gap:8px;align-items:center;font-size:12.5px"><input type="checkbox"> 只删除配置，保留数据目录（可再次导入）</label></div>
        <div class="sh-foot"><button class="btn" data-act="close-sheet">取消</button><button class="btn primary" style="background:var(--red)" data-act="do-delete">删除</button></div></div>`;
    } else if (s === "move") {
      html = `<div class="sheet">
        <div class="sh-head"><h3>移动到分组</h3><p>已选 ${state.selected.size} 个浏览器。</p></div>
        <div class="sh-body"><div class="group-list">${D.groups.map((g, i) => `<div class="gl"><input type="radio" name="mv" ${i === 0 ? "checked" : ""}><span class="dot" style="background:${g.color}"></span>${g.name}</div>`).join("")}<div class="gl"><input type="radio" name="mv"><span class="dot" style="background:var(--text-3)"></span>未分组</div></div></div>
        <div class="sh-foot"><button class="btn" data-act="close-sheet">取消</button><button class="btn primary" data-act="close-sheet">移动</button></div></div>`;
    } else if (s.startsWith("import-")) {
      const step = Number(s.split("-")[1]);
      const steps = `<div class="steps">${[1, 2, 3, 4].map((i) => `<span class="${i <= step ? "on" : ""}"></span>`).join("")}</div>`;
      let body = "";
      let foot = "";
      if (step === 1) {
        body = `${field("旧版数据目录", `<input class="input w-full mono" value="~/code/bw-use/data"><button class="btn sm">选择…</button>`)}
          <div class="note">需要选择旧版的 <code class="code">data</code> 目录（里面有 <code class="code">browsers.db</code> 和 <code class="code">profiles</code>）。导入过程只读取旧目录，<b>不会修改或删除</b>旧数据。<br>导入前请先关闭旧版里正在运行的浏览器。</div>`;
        foot = `<button class="btn" data-act="close-sheet">取消</button><button class="btn primary" data-act="sheet" data-sheet="import-2">下一步</button>`;
      } else if (step === 2) {
        body = `<div class="stat-grid">
            <div class="stat"><b>51</b><span>浏览器</span></div><div class="stat"><b>13</b><span>分组</span></div><div class="stat"><b>7</b><span>代理库</span></div>
            <div class="stat"><b>16 GB</b><span>浏览器数据</span></div><div class="stat"><b>0 B</b><span>额外占用（APFS 克隆）</span></div><div class="stat"><b>17,028</b><span>日志</span></div>
          </div>
          ${field("日志", seg(["不导入", "导入"], "不导入"))}
          ${field("孤立数据目录", seg(["跳过", "导入为未命名浏览器"], "跳过") + '<span class="help">发现 2 个没有记录的数据目录</span>')}
          <div class="note warn-note">代理密码会转存到系统钥匙串；指纹扩展和 Dock 图标会在新位置重新生成，扩展自身保存的少量数据会重置，登录状态不受影响。</div>`;
        foot = `<button class="btn left" data-act="sheet" data-sheet="import-1">上一步</button><button class="btn" data-act="close-sheet">取消</button><button class="btn primary" data-act="sheet" data-sheet="import-3">开始导入</button>`;
      } else if (step === 3) {
        body = `<div style="font-weight:500">正在导入… 32 / 51</div><div class="progress"><i></i></div>
          <div class="check-list">
            <div class="ok">${icon("check")}读取旧数据库（只读副本）</div>
            <div class="ok">${icon("check")}导入 13 个分组、7 个代理</div>
            <div class="run">${icon("refresh")}克隆浏览器数据目录：X 运营 02</div>
            <div class="wait">${icon("clock")}写入钥匙串</div>
            <div class="wait">${icon("clock")}校验结果</div>
          </div>`;
        foot = `<button class="btn" data-act="sheet" data-sheet="import-4">（演示）跳到完成</button>`;
      } else {
        body = `<div class="empty" style="padding:8px 0 4px"><div><div class="ill" style="background:var(--green-soft);color:var(--green)">${icon("check")}</div><h3>导入完成</h3><p>已导入 51 个浏览器、13 个分组、7 个代理，跳过 2 个孤立数据目录。旧版数据保持原样，确认无误后可以自行删除。</p></div></div>`;
        foot = `<button class="btn left">查看导入报告</button><button class="btn primary" data-act="close-sheet">完成</button>`;
      }
      html = `<div class="sheet wide"><div class="sh-head"><h3>从旧版导入</h3>${steps}</div><div class="sh-body">${body}</div><div class="sh-foot">${foot}</div></div>`;
    }
    return `<div class="overlay" data-act="overlay">${html}</div>`;
  }

  function menu() {
    if (!state.menu) return "";
    const b = D.browsers.find((x) => x.id === state.menu.id);
    return `<div class="menu" style="left:${state.menu.x}px;top:${state.menu.y}px">
      <div class="mi" data-act="edit" data-id="${b.id}">${icon("edit")}编辑<span class="k">⌘E</span></div>
      <div class="mi" data-act="toast" data-msg="已复制为新浏览器">${icon("copy")}复制为新浏览器<span class="k">⌘D</span></div>
      <div class="mi" data-act="sheet" data-sheet="move">${icon("folder")}移动到分组…</div>
      <hr>
      <div class="mi">${icon("finder")}在 Finder 中显示数据目录</div>
      <div class="mi" data-act="toast" data-msg="已清除缓存，保留登录状态">${icon("refresh")}清除缓存（保留登录）</div>
      <hr>
      <div class="mi danger" data-act="sheet" data-sheet="delete">${icon("trash")}删除…<span class="k">⌘⌫</span></div>
    </div>`;
  }

  // —— 渲染 ——
  function render() {
    document.documentElement.dataset.theme = state.theme || "light";
    let main = "";
    if (state.screen === "browsers") main = browsersScreen();
    else if (state.screen === "editor") main = editorScreen();
    else if (state.screen === "proxies") main = proxiesScreen();
    else if (state.screen === "temp") main = tempScreen();
    else if (state.screen === "logs") main = logsScreen();
    else main = settingsScreen();
    const prev = document.querySelector("[data-scroll]");
    const saved = prev ? { key: prev.dataset.scroll, left: prev.scrollLeft, top: prev.scrollTop } : null;
    // 整页重绘会丢失焦点，按 id 恢复输入框焦点与光标位置
    const active = document.activeElement;
    const focusId = active && active.id && active.closest("#app") ? active.id : null;
    const caret = focusId && typeof active.selectionStart === "number" ? [active.selectionStart, active.selectionEnd] : null;
    $("#app").innerHTML = `${sidebar()}<main class="main">${main}</main>${sheet()}${menu()}${state.toast ? `<div class="toast">${icon("check")}${state.toast}</div>` : ""}`;
    const wrap = document.querySelector("[data-scroll]");
    if (wrap) {
      if (saved && saved.key === wrap.dataset.scroll) { wrap.scrollLeft = saved.left; wrap.scrollTop = saved.top; }
      updatePinShadows(wrap);
    }
    document.querySelectorAll("[data-indeterminate]").forEach((el) => (el.indeterminate = true));
    if (focusId) {
      const el = document.getElementById(focusId);
      if (el) { el.focus(); if (caret) el.setSelectionRange(caret[0], caret[1]); }
    }
    syncDesignBar();
  }

  // 固定列阴影：左侧有内容被滚过时显示左阴影，右侧还有内容时显示右阴影
  function updatePinShadows(wrap) {
    wrap.classList.toggle("shadow-l", wrap.scrollLeft > 0);
    wrap.classList.toggle("shadow-r", wrap.scrollLeft + wrap.clientWidth < wrap.scrollWidth - 1);
  }
  document.addEventListener("scroll", (e) => {
    if (e.target instanceof Element && e.target.matches("[data-scroll]")) updatePinShadows(e.target);
  }, true);
  window.addEventListener("resize", () => { const w = document.querySelector("[data-scroll]"); if (w) updatePinShadows(w); });

  // 中间区域按住鼠标左右拖动（触控板横向滑动、Shift + 滚轮同样可用）
  let drag = null;
  let suppressClick = false;
  document.addEventListener("mousedown", (e) => {
    suppressClick = false;
    // ⇧ 点击行做连选时，阻止浏览器顺带选中文字
    if (e.shiftKey && e.target.closest("tr[data-row]")) e.preventDefault();
    const wrap = e.target.closest(".bt-wrap");
    if (!wrap || e.button !== 0 || e.target.closest("button, input, .pin-l, .pin-r, thead")) return;
    drag = { wrap, x: e.clientX, left: wrap.scrollLeft, moved: false };
  });
  document.addEventListener("mousemove", (e) => {
    if (!drag) return;
    const dx = e.clientX - drag.x;
    if (!drag.moved && Math.abs(dx) < 4) return;
    drag.moved = true;
    drag.wrap.classList.add("dragging");
    drag.wrap.scrollLeft = drag.left - dx;
  });
  document.addEventListener("mouseup", () => {
    if (drag) { drag.wrap.classList.remove("dragging"); suppressClick = drag.moved; }
    drag = null;
  });

  let toastTimer = null;
  function toast(msg) {
    state.toast = msg;
    render();
    clearTimeout(toastTimer);
    toastTimer = setTimeout(() => { state.toast = null; render(); }, 1800);
  }

  // 行选择：单击只选当前行（再点取消），⌘ 点击加选/取消，⇧ 点击从锚点连选
  let anchor = null;
  let lastRowClick = null;
  function selectRow(id, e) {
    const ids = filteredBrowsers().map((b) => b.id);
    const multi = e.metaKey || e.ctrlKey;
    if (e.shiftKey && anchor && ids.includes(anchor)) {
      const [a, z] = [ids.indexOf(anchor), ids.indexOf(id)].sort((x, y) => x - y);
      if (!multi) state.selected.clear();
      ids.slice(a, z + 1).forEach((x) => state.selected.add(x));
      return;
    }
    if (multi) state.selected.has(id) ? state.selected.delete(id) : state.selected.add(id);
    else if (state.selected.size === 1 && state.selected.has(id)) state.selected.clear();
    else { state.selected.clear(); state.selected.add(id); }
    anchor = id;
  }
  // 对未选中的行打开菜单时，先把选择切到这一行，保证菜单里的批量操作数量正确
  function openMenu(id, x, y) {
    if (!state.selected.has(id)) { state.selected.clear(); state.selected.add(id); anchor = id; }
    const w = $("#app").getBoundingClientRect();
    state.menu = { id, x: Math.max(8, Math.min(x - w.left, w.width - 200)), y: Math.max(8, Math.min(y - w.top, w.height - 220)) };
    render();
  }

  // —— 事件 ——
  document.addEventListener("click", (e) => {
    if (suppressClick) { suppressClick = false; return; }
    const el = e.target.closest("[data-act]");
    if (state.menu && !(el && el.closest(".menu"))) {
      state.menu = null;
      if (!el) return render();
    }
    if (!el) {
      const tr = e.target.closest("tr[data-row]");
      if (!tr || e.target.closest("button, input")) return;
      // 单击会整页重绘、替换行节点，原生 dblclick 不再触发，所以按两次点击的间隔自行判定双击
      const id = tr.dataset.row;
      const now = Date.now();
      if (lastRowClick && lastRowClick.id === id && now - lastRowClick.t < 400 && !e.shiftKey && !e.metaKey && !e.ctrlKey) {
        lastRowClick = null;
        state.screen = "editor"; state.editorMode = "edit"; state.editId = id; state.selected.clear();
        return render();
      }
      lastRowClick = { id, t: now };
      selectRow(id, e);
      return render();
    }
    const act = el.dataset.act;
    switch (act) {
      case "nav":
        state.screen = el.dataset.screen; state.groupFilter = null; state.selected.clear(); break;
      case "group":
        state.screen = "browsers"; state.groupFilter = el.dataset.id; state.selected.clear(); break;
      case "create":
        state.screen = "editor"; state.editorMode = "create"; state.editId = null; break;
      case "edit":
        state.screen = "editor"; state.editorMode = "edit"; state.editId = el.dataset.id; state.menu = null; break;
      case "tab": state.tab = el.dataset.tab; break;
      case "sel": {
        const id = el.dataset.id;
        state.selected.has(id) ? state.selected.delete(id) : state.selected.add(id);
        anchor = id;
        break;
      }
      case "sel-all": {
        const list = filteredBrowsers();
        const all = list.every((b) => state.selected.has(b.id));
        list.forEach((b) => (all ? state.selected.delete(b.id) : state.selected.add(b.id)));
        break;
      }
      case "clear-sel": state.selected.clear(); break;
      case "toggle-run": {
        const b = D.browsers.find((x) => x.id === el.dataset.id);
        b.status = b.status === "running" ? "stopped" : "running";
        return toast(b.status === "running" ? `已启动「${b.name}」` : `已停止「${b.name}」`);
      }
      case "menu": {
        const r = el.getBoundingClientRect();
        return openMenu(el.dataset.id, r.right - 190, r.bottom + 4);
      }
      case "clear-query": state.query = ""; break;
      case "sheet": state.sheet = el.dataset.sheet; state.menu = null; break;
      case "close-sheet": state.sheet = null; break;
      case "overlay": if (e.target === el) state.sheet = null; break;
      case "do-delete": state.sheet = null; state.selected.clear(); return toast("已删除");
      case "save": state.screen = "browsers"; return toast(state.editorMode === "edit" ? "已保存" : "已创建浏览器");
      case "seg": {
        const parent = el.parentElement;
        parent.querySelectorAll("button").forEach((b) => b.classList.toggle("on", b === el));
        return;
      }
      case "toggle": el.classList.toggle("on"); return;
      case "collapse": {
        const id = el.dataset.id;
        state.collapsed.has(id) ? state.collapsed.delete(id) : state.collapsed.add(id);
        break;
      }
      case "lvl": state.logLevel = el.dataset.lvl; break;
      case "toast": return toast(el.dataset.msg);
      default: return;
    }
    render();
  });

  document.addEventListener("contextmenu", (e) => {
    const tr = e.target.closest("tr[data-row]");
    if (!tr) return;
    e.preventDefault();
    openMenu(tr.dataset.row, e.clientX, e.clientY);
  });

  // 中文输入法组字期间不重绘，否则候选会被打断
  document.addEventListener("input", (e) => {
    if (e.target.id !== "list-search" || e.isComposing) return;
    state.query = e.target.value;
    render();
  });
  document.addEventListener("compositionend", (e) => {
    if (e.target.id !== "list-search") return;
    state.query = e.target.value;
    render();
  });

  document.addEventListener("keydown", (e) => {
    if (e.isComposing) return;
    if (e.key === "Escape") {
      if (state.menu) { state.menu = null; return render(); }
      if (state.sheet) { state.sheet = null; return render(); }
      if (e.target.id === "list-search") {
        if (state.query) { state.query = ""; return render(); }
        e.target.blur();
      }
      return;
    }
    if ((e.metaKey || e.ctrlKey) && e.key.toLowerCase() === "f" && state.screen === "browsers" && !state.sheet) {
      const input = $("#list-search");
      if (input) { e.preventDefault(); input.focus(); input.select(); }
    }
  });

  // —— 设计稿控制条 ——
  const screenSelect = $("#db-screen");
  const themeBtn = $("#db-theme");
  const listSelect = $("#db-list");
  const sheetSelect = $("#db-sheet");
  function syncDesignBar() {
    const v = state.screen === "editor" ? `editor-${state.editorMode}` : state.screen;
    screenSelect.value = v;
    themeBtn.textContent = state.theme === "dark" ? "切换到浅色" : "切换到深色";
    listSelect.value = state.listState;
    sheetSelect.value = state.sheet || "";
  }
  screenSelect.addEventListener("change", () => {
    const v = screenSelect.value;
    state.menu = null;
    if (v.startsWith("editor-")) {
      state.screen = "editor"; state.editorMode = v.slice(7); state.editId = state.editorMode === "edit" ? "b4" : null;
    } else { state.screen = v; state.groupFilter = null; }
    render();
  });
  themeBtn.addEventListener("click", () => { state.theme = state.theme === "dark" ? "light" : "dark"; save(); render(); });
  listSelect.addEventListener("change", () => {
    state.listState = listSelect.value; state.screen = "browsers"; state.groupFilter = null; state.selected.clear();
    if (state.listState === "selected") ["b2", "b3", "b5"].forEach((id) => state.selected.add(id));
    render();
  });
  sheetSelect.addEventListener("change", () => {
    state.sheet = sheetSelect.value || null;
    if (state.sheet === "move" || state.sheet === "delete") { if (!state.selected.size) ["b2", "b3"].forEach((id) => state.selected.add(id)); state.screen = "browsers"; }
    render();
  });

  function save() { try { localStorage.setItem("bw-ui-theme", state.theme); } catch (_) {} }
  try { state.theme = localStorage.getItem("bw-ui-theme") || (matchMedia("(prefers-color-scheme: dark)").matches ? "dark" : "light"); } catch (_) { state.theme = "light"; }

  render();
})();
