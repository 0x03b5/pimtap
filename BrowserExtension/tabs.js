// This script never opens URLs or uses tab positions. Window and tab IDs are
// scoped to one running instance of the extension in one browser profile.
function tabProvider(api) {
  const normal = window => window?.incognito === false && window.type === "normal";
  function readable(tab) {
    if (!Number.isSafeInteger(tab?.id) || tab.id < 0 || tab.incognito !== false || tab.pendingUrl || tab.discarded) return false;
    try {
      const url = new URL(tab.url);
      return ["http:", "https:"].includes(url.protocol) && !url.username && !url.password && tab.url.length <= 8192;
    } catch {
      return false;
    }
  }
  async function list() {
    const tabs = [];
    let bytes = 0;
    const encoder = new TextEncoder();
    const windows = await api.windows.getAll({populate: false, windowTypes: ["normal"]});
    for (const window of windows) {
      if (!normal(window)) continue;
      const candidates = await api.tabs.query({windowId: window.id});
      for (const tab of candidates) {
        if (!readable(tab) || tab.windowId !== window.id) continue;
        const item = {number: tab.id, window: window.id, title: (tab.title || "").slice(0, 512), url: tab.url};
        bytes += encoder.encode(JSON.stringify(item)).length + 1;
        if (tabs.length >= 1000 || bytes >= 660000) return {tabs, partial: true};
        tabs.push(item);
      }
    }
    return {tabs, partial: false};
  }
  async function verify(request) {
    const {window, number, url} = request;
    if (!Number.isSafeInteger(number) || !Number.isSafeInteger(window) || !normal(await api.windows.get(window))) return false;
    const tab = await api.tabs.get(number);
    return readable(tab) && tab.id === number && tab.windowId === window && tab.url === url;
  }
  async function activate(request) {
    if (!await verify(request)) return false;
    const tab = await api.tabs.update(request.number, {active: true});
    if (!readable(tab) || tab.windowId !== request.window || tab.id !== request.number || tab.url !== request.url) return false;
    if (!await verify(request)) return false;
    const window = await api.windows.update(request.window, {focused: true});
    return normal(window) && window.id === request.window && window.focused === true;
  }
  return {list, verify, activate};
}
