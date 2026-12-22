import {test} from "node:test";
import assert from "node:assert/strict";
import {readFileSync} from "node:fs";
import {createHash} from "node:crypto";
import {runInNewContext} from "node:vm";

const file = name => readFileSync(new URL("../../BrowserExtension/" + name, import.meta.url), "utf8");
const provider = runInNewContext(file("tabs.js") + "\ntabProvider", {URL, TextEncoder});
const address = "https://example.org/Review?team=1#notes";
const request = {number: 42, window: 7, url: address};
function fixture() {
  const calls = [];
  const windows = [{id: 7, type: "normal", incognito: false}, {id: 8, type: "normal", incognito: true}, {id: 9, type: "popup", incognito: false}];
  const rows = [{id: 42, windowId: 7, incognito: false, title: "工作文档", url: address},
    {id: 43, windowId: 7, incognito: false, title: "工作文档", url: address},
    {id: 44, windowId: 7, incognito: true, title: "隐私", url: address},
    {id: 45, windowId: 7, title: "未知", url: address},
    {id: 46, windowId: 7, incognito: false, url: "file:///tmp/test"},
    {id: 47, windowId: 7, incognito: false, url: "https://account@example.org/"},
    {id: 48, windowId: 7, incognito: false, url: address, pendingUrl: "https://elsewhere.invalid/"},
    {id: 49, windowId: 7, incognito: false, url: address, discarded: true}];
  const api = {
    windows: {
      getAll: async () => windows,
      get: async id => windows.find(w => w.id === id),
      update: async (id, opts) => { calls.push(["focus", id, opts.focused]); return {...windows.find(w => w.id === id), focused: true}; },
    },
    tabs: {
      get: async id => rows.find(t => t.id === id),
      query: async ({windowId}) => { calls.push(["read", windowId]); return rows; },
      update: async (id, opts) => { calls.push(["activate", id, opts.active]); return rows.find(t => t.id === id); },
    },
  };
  return {api, windows, rows, calls, service: provider(api)};
}

test("extension ID, permissions and native allowlist agree", () => {
  const manifest = JSON.parse(file("manifest.json"));
  assert.equal(manifest.name, "PimTap Bridge");
  const native = file("../Sources/PimTapKit/Browser/LocalPipe.swift");
  assert.ok(native.includes('static let name = "org.pimtap.tabs"'));
  assert.ok(file("worker.js").includes('connectNative("org.pimtap.tabs")'));
  assert.equal(manifest.incognito, "not_allowed");
  assert.deepEqual(manifest.permissions.sort(), ["nativeMessaging", "storage", "tabs"]);
  assert.equal(manifest.host_permissions, undefined);
  const digest = createHash("sha256").update(Buffer.from(manifest.key, "base64")).digest("hex");
  const id = Array.from(digest.slice(0, 32), c => "abcdefghijklmnop"[parseInt(c, 16)]).join("");
  assert.ok(native.includes("chrome-extension://" + id + "/"));
});
test("only verified normal windows and HTTP(S) tabs enter a snapshot", async () => {
  const {service, calls} = fixture();
  const data = await service.list();
  assert.deepEqual(calls, [["read", 7]]);
  assert.deepEqual(Array.from(data.tabs, tab => tab.number), [42, 43]);
});
test("same-address copies activate by stable ID", async () => {
  const {service, calls} = fixture();
  assert.equal(await service.activate(request), true);
  assert.deepEqual(calls, [["activate", 42, true], ["focus", 7, true]]);
});
for (const [name, change] of Object.entries({
  "closed": f => f.rows.shift(),
  "replaced": f => f.rows[0].id = 50,
  "private tab": f => f.rows[0].incognito = true,
  "private window": f => f.windows[0].incognito = true,
  "unverified window": f => delete f.windows[0].incognito,
  "moved": f => f.rows[0].windowId = 8,
  "navigated": f => f.rows[0].url = address.replace("Review", "review"),
  "fragment changed": f => f.rows[0].url = address + "#extra",
  "pending navigation": f => f.rows[0].pendingUrl = address + "x",
})) {
  test("refuse " + name, async () => {
    const f = fixture();
    change(f);
    assert.equal(await f.service.activate(request), false);
    assert.deepEqual(f.calls, []);
  });
}
test("never focus after a concurrent navigation", async () => {
  const {service, calls, api, rows} = fixture();
  api.tabs.update = async id => ({...rows[0], id, url: address + "#elsewhere"});
  assert.equal(await service.activate(request), false);
  assert.deepEqual(calls, []);
});
test("bounded result set reports truncation", async () => {
  const {service, rows} = fixture();
  for (let i = 0; i < 1050; i++) rows.push({...rows[0], id: i + 100});
  const result = await service.list();
  assert.equal(result.partial, true);
  assert.equal(result.tabs.length, 1000);
});
