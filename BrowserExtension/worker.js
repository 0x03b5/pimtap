importScripts("tabs.js");

const provider = tabProvider(chrome);
let current = null;
let session = null;
let pending = null;
function badge(connected) {
  chrome.action.setBadgeText({text: connected ? "" : "!"});
  chrome.action.setTitle({title: connected ? "已连接本机 PimTap，点击重新连接" : "启动 PimTap 并启用本浏览器后，点击连接"});
}
async function receive(port, message) {
  if (port !== current || !message?.request) return;
  const {request, kind} = message;
  const reply = {request, kind, ok: false};
  try {
    if (kind === "hello") {
      const saved = await chrome.storage.local.get(["profile", "name"]);
      const profile = saved.profile || crypto.randomUUID();
      if (!saved.profile) await chrome.storage.local.set({profile});
      if (port !== current) return;
      session = request;
      Object.assign(reply, {profile, name: String(saved.name || "本机配置").slice(0, 40), ok: true});
      badge(true);
    } else if (session && message.session === session) {
      if (kind === "list") {
        pending = request;
        const snapshot = await provider.list();
        if (pending !== request) return;
        Object.assign(reply, snapshot, {ok: true});
      } else if (kind === "activate") {
        reply.ok = await provider.activate(message);
      } else if (kind === "verify") {
        reply.ok = await provider.verify(message);
      }
    }
  } catch {
    reply.ok = false;
  }
  if (current === port) port.postMessage(reply);
}
function connect() {
  if (chrome.extension.inIncognitoContext) return;
  current?.disconnect();
  session = null;
  pending = null;
  const port = chrome.runtime.connectNative("org.pimtap.tabs");
  current = port;
  port.onMessage.addListener(message => receive(port, message));
  port.onDisconnect.addListener(() => {
    void chrome.runtime.lastError;
    if (current === port) {
      current = null;
      session = null;
      badge(false);
    }
  });
}
function invalidate(number) {
  if (session && current) current.postMessage({kind: "invalidate", session, number});
}
chrome.tabs.onRemoved.addListener(invalidate);
chrome.tabs.onDetached.addListener(invalidate);
chrome.tabs.onReplaced.addListener((added, removed) => invalidate(removed));
chrome.tabs.onUpdated.addListener((number, change) => {
  if (change.url !== undefined || change.discarded || change.status === "loading") invalidate(number);
});
chrome.action.onClicked.addListener(connect);
chrome.runtime.onStartup.addListener(connect);
chrome.runtime.onInstalled.addListener(connect);
chrome.storage.onChanged.addListener((changes, area) => { if (area === "local" && changes.name) connect(); });
