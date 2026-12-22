// Optional macOS integration test using Playwright Core and two temporary Google Chrome profiles.
import assert from 'node:assert/strict';
import { execFileSync, spawn } from 'node:child_process';
import { createHash } from 'node:crypto';
import { cpSync, mkdtempSync, readdirSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { createRequire } from 'node:module';
import { join } from 'node:path';
import { createInterface } from 'node:readline';
import { fileURLToPath } from 'node:url';

const { chromium } = createRequire(import.meta.url)('playwright-core');
const project = fileURLToPath(new URL('../../', import.meta.url));
const address = 'https://gitlab.qa-pimtap.invalid/review?team=1#spec';
const parking = 'https://qa-pimtap.invalid/parking';
const manifest = JSON.parse(readFileSync(join(project, 'BrowserExtension/manifest.json'), 'utf8'));
const digest = createHash('sha256').update(Buffer.from(manifest.key, 'base64')).digest('hex');
const extensionID = [...digest.slice(0, 32)].map((c) => String.fromCharCode(97 + parseInt(c, 16))).join('');
const origin = 'chrome-extension://' + extensionID + '/';
const home = mkdtempSync('/private/tmp/pimtap-tabs-');
const host = join(home, 'PimTapCheck');
const env = {
  HOME: home,
  CFFIXED_USER_HOME: home,
  LANG: 'en_US.UTF-8',
  PATH: process.env.PATH,
  TMPDIR: home,
};
const contexts = [];

async function startProfile(name, support) {
  const context = await chromium.launchPersistentContext(join(support, 'Google/Chrome'), {
    channel: 'chrome',
    headless: true,
    offline: true,
    chromiumSandbox: true,
    env,
    ignoreDefaultArgs: ['--disable-extensions'],
    // Extensions.loadUnpacked uses the temporary browser's local debugging pipe only.
    args: [
      '--disable-background-networking',
      '--disable-sync',
      '--disable-component-update',
      '--no-default-browser-check',
      '--no-first-run',
      '--enable-unsafe-extension-debugging',
    ],
  });
  contexts.push(context);
  context.setDefaultTimeout(5000);
  await context.route('**/*', (route) => {
    const url = route.request().url();
    if (url.startsWith(origin)) return route.continue();
    if (url === address.split('#')[0] || url === address || url === parking) {
      return route.fulfill({
        status: 200,
        contentType: 'text/html; charset=utf-8',
        body: '<title>同名评审</title>',
      });
    }
    return route.abort();
  });
  const target = await context.newPage();
  const other = await context.newPage();
  await target.goto(address);
  await other.goto(parking);
  const dev = await context.browser().newBrowserCDPSession();
  const loaded = await dev.send('Extensions.loadUnpacked', {
    path: join(support, 'PimTap/Bridge'),
  });
  assert.equal(loaded.id, extensionID);
  const matches = (worker) => worker.url().startsWith(origin);
  const worker =
    context.serviceWorkers().find(matches) ||
    (await context.waitForEvent('serviceworker', { predicate: matches }));
  const settings = await context.newPage();
  await settings.goto(origin + 'options.html');
  await settings.locator('#name').fill(name);
  await settings.locator('button').click();
  await settings.getByText('已保存').waitFor();
  await settings.close();
  await other.bringToFront();
  const current = () =>
    worker.evaluate(async () => {
      const tabs = await chrome.tabs.query({ active: true, lastFocusedWindow: true });
      return tabs[0]?.url;
    });
  assert.equal(await current(), parking);
  return {
    context,
    target,
    other,
    current,
    remove: () => dev.send('Extensions.uninstall', { id: extensionID }),
  };
}

async function run() {
  // Keep the app sources and the extension together while the compiler is running.
  const sources = join(home, 'PimTapKit');
  cpSync(join(project, 'Sources/PimTapKit'), sources, { recursive: true });
  cpSync(join(project, 'BrowserExtension'), join(home, 'BrowserExtension'), { recursive: true });
  cpSync(join(project, 'Tests/ChromeIntegration/main.swift'), join(home, 'main.swift'));
  const files = readdirSync(sources, { recursive: true }).filter((file) => file.endsWith('.swift'));
  // Compile the real app module and the test entry point as one executable, just as
  // both the regular PimTap app and its native messaging process use the same binary.
  execFileSync(
    '/usr/bin/swiftc',
    [
      '-swift-version',
      '6',
      '-module-cache-path',
      join(home, 'Modules'),
      ...files.map((file) => join(sources, file)),
      join(home, 'main.swift'),
      '-o',
      host,
    ],
    { cwd: home, stdio: 'inherit' },
  );
  const signal = (name) => writeFileSync(join(home, name), '');
  signal('.integration');
  const driver = spawn(host, [], { env, cwd: home, stdio: ['ignore', 'pipe', 'inherit'] });
  const exit = new Promise((resolve) => driver.once('close', resolve));
  const lines = createInterface({ input: driver.stdout })[Symbol.asyncIterator]();
  async function phase(expected) {
    const next = await lines.next();
    assert.equal(next.value, expected, 'AppKit did not reach ' + expected);
  }
  try {
    await phase('ready');
    const work = await startProfile('工作', join(home, 'Library/Application Support'));
    const personal = await startProfile('个人', join(home, 'Second'));
    signal('named');
    await phase('scoped');
    console.log('PASS · Scoped results released on Shift-Tab, original query restored');
    await phase('resumed');
    console.log('PASS · gitlab. matched both Chrome profiles by URL without a bookmark file');
    console.log('PASS · Exact tab and copy action restored after settings');
    await phase('work');
    assert.equal(await work.current(), address);
    assert.equal(await personal.current(), parking);
    console.log('PASS · AppKit selected only the work profile');
    await work.target.close();
    const replacement = await work.context.newPage();
    await replacement.goto(address);
    await work.other.bringToFront();
    signal('replaced');
    await phase('blocked');
    assert.equal(await work.current(), parking);
    assert.equal(await personal.current(), parking);
    console.log('PASS · Same-URL replacement did not inherit the old selection');
    await phase('suspended');
    await replacement.close();
    const newTab = await work.context.newPage();
    await newTab.goto(address);
    await work.other.bringToFront();
    signal('changed-in-settings');
    await phase('cleared');
    assert.equal(await work.current(), parking);
    assert.equal(await personal.current(), parking);
    console.log('PASS · Replacement during settings cleared both selection and action');
    signal('choose-personal');
    await phase('personal');
    assert.equal(await work.current(), parking);
    assert.equal(await personal.current(), address);
    console.log('PASS · AppKit selected only the personal profile');
    await personal.remove();
    signal('disconnected');
    await phase('done');
    assert.equal(await exit, 0);
    await work.remove();
    console.log('PASS · Disconnection, revocation and cache clearing');
  } finally {
    if (driver.exitCode === null && !driver.signalCode) driver.kill();
    await Promise.allSettled(contexts.map((context) => context.close()));
    await exit;
  }
}

try {
  await run();
} finally {
  rmSync(home, { recursive: true, force: true });
}
