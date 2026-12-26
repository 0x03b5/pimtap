// Same optional Playwright installation and isolated Chrome profile as run.mjs.
import assert from 'node:assert/strict';
import { createRequire } from 'node:module';
const { chromium } = createRequire(import.meta.url)('playwright-core');
const browser = await chromium.launch({
  executablePath: process.env.PIMTAP_CHROME || '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome',
  headless: true, args: ['--disable-background-networking', '--no-first-run', '--disable-sync'],
});
try {
  const page = await browser.newPage({ offline: true, locale: 'zh-CN', colorScheme: 'light' });
  const errors = [];
  page.on('pageerror', e => errors.push(e.message));
  page.on('request', r => { if (!r.url().startsWith('file:')) errors.push(r.url()); });
  page.setDefaultTimeout(3000);
  const find = selector => page.locator(selector);
  const click = selector => find(selector).click();
  const key = chord => page.keyboard.press(chord);
  const focus = () => page.evaluate(() => document.activeElement.id);
  const q = find('#q');
  const receipt = find('#receipt');
  const checkSize = async name => {
    for (const width of [320, 390, 600, 700, 920, 1100]) {
      await page.setViewportSize({width, height:820});
      const overflow = await page.evaluate(() => [...document.querySelectorAll('html,nav,.window,.sheet,.actions,header,footer,.site,.content,.bar,.row')]
        .filter(el => el.clientWidth && el.scrollWidth > el.clientWidth + 1).map(el => el.className || el.tagName));
      assert.deepEqual(overflow, [], name + ' at ' + width);
    }
  };
  await page.goto(new URL('../../docs/prototype/website-shortcuts.html', import.meta.url).href);
  assert.equal(await focus(), 'q');
  await checkSize('open');
  await key('Enter');
  assert.equal(await receipt.innerText(), '模拟打开 · https://github.com/');
  await q.fill('ＧＨ');
  await key('Tab');
  assert.equal(await q.inputValue(), '');
  assert.equal(await focus(), 'q');
  await q.fill('   ');
  await key('Enter');
  assert.equal(await receipt.isVisible(), false);
  await q.fill('  中文 C++ & #?%/  ');
  const address = 'https://github.com/search?q=%E4%B8%AD%E6%96%87%20C%2B%2B%20%26%20%23%3F%25%2F&type=repositories';
  assert.equal(await find('#destination .url').textContent(), address);
  await q.dispatchEvent('compositionstart');
  await key('Enter');
  assert.equal(await receipt.isVisible(), false);
  await q.dispatchEvent('compositionend');
  await key('Enter');
  assert.equal(await receipt.innerText(), '模拟打开 · ' + address);
  await checkSize('search');
  await key('Shift+Tab');
  assert.equal(await q.inputValue(), 'ＧＨ');
  await key('Alt+2');
  await key('Enter');
  assert.equal(await find('#scope').innerText(), 'GitHub');
  await key('Escape');
  assert.equal(await q.inputValue(), 'ＧＨ');
  await click('#manage');
  await click('#add');
  await find('#name').fill('示例文档');
  await find('#home').fill('https://docs.example.org/start');
  for (const alias of ['GH','calc']) {
    await find('#alias').fill(alias);
    await click('#save');
    assert.equal(await focus(), 'alias');
  }
  await find('#alias').fill('wd');
  const template = find('#template');
  for (const value of ['https://{{query}}.example.org/', 'https://example.org/search?q=x', 'http://example.org/?q={{query}}',
      'https://example.org/?q={{query}}&x={{query}}', 'https://example.org/?{{query}}=1', 'https://a@example.org/?q={{query}}']) {
    await template.fill(value);
    await click('#save');
    assert.equal(await focus(), 'template',value);
  }
  await template.fill('');
  await click('#save');
  assert.equal(await q.inputValue(),'wd');
  assert.equal(await find('#actions button').count(),2);
  await key('Enter');
  assert.match(await receipt.innerText(),/docs\.example\.org\/start$/);
  await click('#actions button:last-child');
  await template.fill('https://docs.example.org/?lang=zh&q=');
  await click('#insert');
  assert.equal(await find('#sampleURL').innerText(),'https://docs.example.org/?lang=zh&q=Swift%20UI');
  await click('#language');
  await click('#theme');
  await checkSize('editor');
  await find('#alias').fill('doc');
  await click('#save');
  await key('Tab');
  await q.fill('x&lang=en');
  await key('Enter');
  assert.equal(await receipt.innerText(),'Simulated open · https://docs.example.org/?lang=zh&q=x%26lang%3Den');
  await click('#manage');
  await checkSize('directory');
  await click('.site:last-child .remove');
  assert.equal(await focus(),'done');
  await key('Enter');
  assert.equal(await find('.site').count(),2);
  await click('.site:last-child .remove');
  await key('Tab');
  await key('Enter');
  assert.equal(await find('.site').count(),1);
  await click('#done');
  assert.equal(await q.inputValue(),'');
  await q.fill('gh');
  await page.setViewportSize({width:390,height:820});
  await click('#detail');
  assert.ok(await find('#preview').isVisible());
  await key('Escape');
  assert.ok(await find('.list').isVisible());
  await click('#manage');
  await click('#add');
  await find('#name').fill('A long website name '.repeat(4));
  await find('#alias').fill('very-long-alias-'.repeat(6));
  await find('#home').fill('https://example.org/');
  await click('#save');
  await click('#manage');
  await checkSize('long alias');
  await click('.site:last-child .try');
  assert.equal(await q.inputValue(),'very-long-alias-'.repeat(6));
  assert.deepEqual(errors,[]);
  console.log('PASS website shortcuts, template validation, keyboard navigation, both languages and offline layouts');
} finally {
  await browser.close();
}
