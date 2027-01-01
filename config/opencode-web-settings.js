// 在 OpenCode V2 Web 页面的浏览器开发者工具 Console 中执行。
// 这些偏好属于当前浏览器站点，不由服务端 opencode.jsonc 管理。
(() => {
  function readObject(key) {
    const value = JSON.parse(localStorage.getItem(key) ?? "{}");
    if (value === null || typeof value !== "object" || Array.isArray(value)) {
      throw new Error(`无法合并浏览器设置：${key} 不是对象`);
    }
    return value;
  }

  const prefix = "opencode.global.dat:";
  const key = prefix + "settings.v3";
  // 与 2.6.7 一致，仅在新键不存在时从 2.5.1 的偏好迁移。
  const settings = readObject(localStorage.getItem(key) === null ? "settings.v3" : key);
  const language = readObject(prefix + "language");
  const layout = readObject(prefix + "layout");
  settings.general = { ...settings.general, showCustomAgents: true };
  settings.navigation = {
    ...settings.navigation,
    enabled: true,
    mode: "sessions",
    groupBy: "status",
    rowDetails: "detailed",
    sidebarSort: "recent",
    rowActions: ["hideUntilReply"],
  };
  layout.sidebar = { ...layout.sidebar, opened: true };
  language.locale = "en";

  localStorage.setItem(key, JSON.stringify(settings));
  localStorage.setItem(prefix + "language", JSON.stringify(language));
  localStorage.setItem(prefix + "layout", JSON.stringify(layout));
  location.reload();
})();
