// 设计稿示例数据：全部为虚构内容，不含任何真实浏览器、代理或账号信息。
window.BW_DATA = (() => {
  const groups = [
    { id: "g-shop", name: "电商店铺", color: "#ff9f0a" },
    { id: "g-social", name: "社媒运营", color: "#bf5af2" },
    { id: "g-ads", name: "广告投放", color: "#30d158" },
    { id: "g-test", name: "测试环境", color: "#64d2ff" },
    { id: "g-mail", name: "邮箱账号", color: "#ff375f" },
  ];

  const proxies = [
    { id: "p1", name: "美西住宅 01", type: "SOCKS5", host: "203.0.113.24", port: 1080, auth: true, ip: "203.0.113.24", cc: "US", region: "美国 · 洛杉矶", latency: 182, status: "ok" },
    { id: "p2", name: "美东机房 02", type: "HTTP", host: "198.51.100.7", port: 8080, auth: true, ip: "198.51.100.7", cc: "US", region: "美国 · 纽约", latency: 236, status: "ok" },
    { id: "p3", name: "日本住宅 01", type: "SOCKS5", host: "192.0.2.88", port: 1080, auth: true, ip: "192.0.2.88", cc: "JP", region: "日本 · 东京", latency: 64, status: "ok" },
    { id: "p4", name: "德国机房 01", type: "HTTPS", host: "proxy-de.example.net", port: 443, auth: false, ip: "", region: "", latency: null, status: "fail" },
    { id: "p5", name: "英国住宅 03", type: "SOCKS5", host: "203.0.113.150", port: 1080, auth: true, ip: "203.0.113.150", cc: "GB", region: "英国 · 伦敦", latency: 211, status: "ok" },
    { id: "p6", name: "新加坡机房 01", type: "HTTP", host: "198.51.100.200", port: 3128, auth: true, ip: "", region: "", latency: null, status: "untested" },
  ];

  const platforms = {
    mac: { label: "macOS", platform: "MacIntel", ua: "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/142.0.0.0 Safari/537.36" },
    win: { label: "Windows", platform: "Win32", ua: "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/142.0.0.0 Safari/537.36" },
    linux: { label: "Linux", platform: "Linux x86_64", ua: "Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/142.0.0.0 Safari/537.36" },
  };

  const names = [
    ["店铺主号", "g-shop", "mac", "p1", "zh-CN", "Asia/Shanghai", "1920×1080", "running", "主店铺后台，勿清缓存"],
    ["店铺备用 A", "g-shop", "win", "p2", "en-US", "America/New_York", "1536×864", "stopped", ""],
    ["店铺备用 B", "g-shop", "win", "p5", "en-GB", "Europe/London", "1920×1080", "stopped", ""],
    ["X 运营 01", "g-social", "mac", "p1", "en-US", "America/Los_Angeles", "1440×900", "running", "每日 10 点发帖"],
    ["X 运营 02", "g-social", "mac", "p3", "ja-JP", "Asia/Tokyo", "1680×1050", "stopped", ""],
    ["IG 内容号", "g-social", "win", null, "en-US", "America/Chicago", "1920×1080", "stopped", ""],
    ["FB 广告 01", "g-ads", "win", "p2", "en-US", "America/New_York", "1920×1080", "launching", ""],
    ["FB 广告 02", "g-ads", "win", "p4", "de-DE", "Europe/Berlin", "1366×768", "error", "代理连接失败"],
    ["Google Ads", "g-ads", "mac", "p5", "en-GB", "Europe/London", "1440×900", "stopped", ""],
    ["回归测试", "g-test", "linux", null, "zh-CN", "Asia/Shanghai", "1280×800", "stopped", "CI 复现用"],
    ["兼容性 Win", "g-test", "win", null, "en-US", "America/Los_Angeles", "1366×768", "stopped", ""],
    ["Gmail 01", "g-mail", "mac", "p3", "ja-JP", "Asia/Tokyo", "1440×900", "stopped", ""],
    ["Gmail 02", "g-mail", "win", "p6", "en-US", "Asia/Singapore", "1920×1080", "stopped", ""],
    ["Outlook 01", "g-mail", "mac", null, "en-US", "America/Chicago", "1680×1050", "stopped", ""],
    ["临时调研", null, "mac", null, "zh-CN", "Asia/Shanghai", "1440×900", "stopped", ""],
    ["竞品观察", null, "win", "p1", "en-US", "America/Los_Angeles", "1920×1080", "running", ""],
  ];

  const browsers = names.map((n, i) => {
    const [name, groupId, os, proxyId, language, timezone, screen, status, note] = n;
    const day = 28 - Math.floor(i * 1.7);
    return {
      id: `b${i + 1}`,
      serial: 1001 + i,
      name, groupId, os, proxyId, language, timezone, screen, status, note,
      createdAt: `2026-11-${String(Math.max(day, 1)).padStart(2, "0")} ${String(9 + (i % 9)).padStart(2, "0")}:${String((i * 13) % 60).padStart(2, "0")}`,
      lastOpened: i % 3 === 0 ? "今天 09:4" + (i % 10) : i % 3 === 1 ? "昨天 21:1" + (i % 10) : "3 天前",
      disableCors: i === 9,
      customIcon: i % 4 === 0,
    };
  });

  const tempBrowsers = [
    { id: "t1", startedAt: "今天 10:12", pid: 48213, dir: "temp-chrome/7f3c…" },
    { id: "t2", startedAt: "今天 10:40", pid: 48877, dir: "temp-chrome/a91e…" },
  ];

  const levels = ["INFO", "INFO", "INFO", "WARN", "INFO", "ERROR", "INFO", "INFO", "WARN", "INFO"];
  const sources = ["launch", "proxy", "store", "temp-chrome", "fingerprint", "import"];
  const messages = {
    INFO: ["浏览器已启动", "浏览器已停止", "代理测试通过", "指纹已生成", "分组已更新", "临时浏览器已创建"],
    WARN: ["代理延迟较高", "Dock 图标残留，已重试清理", "进程未响应，等待退出"],
    ERROR: ["代理连接失败：连接超时", "启动失败：Chrome 路径不存在"],
  };
  const logs = Array.from({ length: 40 }, (_, i) => {
    const level = levels[i % levels.length];
    const list = messages[level];
    const m = 59 - i;
    return {
      id: i + 1,
      time: `11-29 10:${String(Math.max(m, 0)).padStart(2, "0")}:${String((i * 17) % 60).padStart(2, "0")}`,
      level,
      source: sources[i % sources.length],
      message: list[i % list.length],
      detail: level === "ERROR" ? "browser=FB 广告 02 proxy=proxy-de.example.net:443" : `browser=b${(i % 16) + 1}`,
    };
  });

  return { groups, proxies, platforms, browsers, tempBrowsers, logs };
})();
