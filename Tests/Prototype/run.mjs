// Optional, offline UI regression for the single-file prototype. No browser profile is reused.
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import { createRequire } from 'node:module';
const { chromium } = createRequire(import.meta.url)('playwright-core');
const html = await readFile(new URL('../../docs/prototype/index.html', import.meta.url));
const proto = 'https://prototype.invalid/index.html';
const browser = await chromium.launch({
  executablePath: process.env.PIMTAP_CHROME || '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome',
  headless: true,
  args: ['--disable-background-networking', '--no-first-run', '--disable-sync'],
});
try {
  const page = await browser.newPage({ offline: true, locale: 'zh-CN', colorScheme: 'light' });
  const errors = [];
  page.on('pageerror', e => errors.push(e.message));
  // Serve the fixture in memory so the browser needs no access to the checkout.
  await page.route('**/*', route => {
    const request = route.request();
    if (request.isNavigationRequest() && request.frame() === page.mainFrame() &&
        request.url().split('#')[0] === proto) {
      return route.fulfill({ contentType: 'text/html; charset=utf-8', body: html });
    }
    errors.push('unexpected network request');
    return route.abort();
  });
  page.setDefaultTimeout(process.env.CI ? 10000 : 3000);
  const find = selector => page.locator(selector);
  const key = chord => page.keyboard.press(chord);
  const click = cmd => find('[data-do="' + cmd + '"]:not([inert] *)').first().click();
  const type = term => find('#q').fill(term);
  const text = selector => find(selector).innerText();
  const selected = () => text('#list [aria-selected="true"]');
  const focus = () => page.evaluate(() => document.activeElement.id);
  const scene = async name => {
    await page.goto('about:blank');
    await page.goto(proto + '#' + name);
    assert.deepEqual(errors, [], name);
    assert.equal(await page.title(), 'PimTap · 交互原型', name);
  };
  const pass = label => { assert.deepEqual(errors, []); console.log('PASS', label); };

  await scene('daily');
  await click('settings');
  assert.equal(await find('.prefTabs button').count(), 6);
  await key('ArrowLeft');
  await click('demoBackup');
  await click('prefTab:search');
  await click('keyEdit:launcher');
  await key('Escape');
  assert.equal(await find('[data-do="prefTab:search"]').getAttribute('aria-pressed'), 'true');
  assert.equal(await find('[data-do="keyEdit:launcher"]').evaluate(el => el === document.activeElement), true);
  await click('prefTab:features');
  assert.equal(await find('[data-do="keyEdit:launcher"]').count(), 0);
  await click('prefTab:search');
  await click('startSize:0');
  await key('ArrowRight');
  await click('setMode:mixed');
  await key('ArrowLeft');
  assert.equal(await find('[data-do="startSize:1"]').getAttribute('aria-pressed'), 'true');
  assert.equal(await find('[data-do="setMode:docs"]').getAttribute('aria-pressed'), 'true');
  await click('prefSwitch:mouseScreen');
  await click('prefTab:backup');
  await click('demoRestore');
  await click('prefTab:search');
  assert.equal(await find('[data-do="startSize:0"]').getAttribute('aria-pressed'), 'true');
  assert.equal(await find('[data-do="setMode:mixed"]').getAttribute('aria-pressed'), 'true');
  assert.equal(await find('[data-do="prefSwitch:mouseScreen"]').getAttribute('aria-checked'), 'true');
  await key('Escape');
  pass('settings: preview cards, group navigation and in-memory restore');

  await scene('daily');
  const statusButton = page.getByRole('button', {name: 'PimTap 菜单'});
  const mark = statusButton.locator('.menuRabbit');
  const motions = () => mark.evaluate(el => el.getAnimations({subtree: true}).map(a => a.animationName).sort());
  // MediaQueryList change listeners run during the next rendering update.
  const setMotion = async reducedMotion => {
    await page.emulateMedia({reducedMotion});
    await page.evaluate(() => new Promise(requestAnimationFrame));
  };
  await setMotion('no-preference');
  await mark.hover();
  assert.deepEqual(await motions(), ['rabbitJump', 'rabbitSpark']);
  await mark.evaluate(el => Promise.all(el.getAnimations({subtree: true}).map(a => a.finished)));
  assert.deepEqual(await motions(), []);
  await page.mouse.move(0, 0);
  await mark.hover();
  assert.equal((await motions()).length, 2);
  await mark.click();
  assert.deepEqual(await motions(), []);
  await key('Escape');
  assert.deepEqual(await motions(), []);
  await page.mouse.move(0, 0);
  await mark.hover();
  await page.mouse.move(0, 0);
  assert.deepEqual(await motions(), []);
  await setMotion('reduce');
  await mark.hover();
  assert.deepEqual(await motions(), []);
  await setMotion('no-preference');
  assert.deepEqual(await motions(), [], 'enabling animation waits for a fresh hover');
  await page.mouse.move(0, 0);
  await mark.hover();
  assert.equal((await motions()).length, 2);
  await setMotion('reduce');
  assert.deepEqual(await motions(), [], 'Reduce Motion cancels an active hop');
  await setMotion('no-preference');
  assert.deepEqual(await motions(), [], 'a cancelled hop cannot replay');
  await page.mouse.move(0, 0);
  await setMotion(null);
  pass('menu rabbit hops once, stops on exit and click, and respects reduced motion');

  await scene('projects');
  assert.match(await selected(), /JetBrains Toolbox/);
  assert.ok(await find('.row').count() >= 3);
  await key('ArrowDown');
  assert.equal(await find('.prjPeek').count(), 0);
  await key('ArrowUp');
  assert.equal(await find('.prjPeekList h4').count(), 2);
  assert.deepEqual(await find('.prjPeek .prjParent').allTextContents(), ['north/api','south/api','atlas','harbor']);
  await key('Tab');
  assert.equal(await focus(), 'q');
  assert.equal(await find('#q').getAttribute('placeholder'), '搜项目名或路径');
  assert.equal(await find('.prjHeading').count(), 2);
  await type('kcfw');
  assert.match(await selected(), /库存服务/);
  await type('gateway');
  await key('Enter');
  assert.equal(await find('.row.sel').count(), 0);
  await key('ArrowDown');
  await key('ArrowDown');
  assert.match(await selected(), /south\/api/);
  await key('ArrowRight');
  await click('settings');
  await key('Escape');
  assert.match(await text('.act.focus'), /复制路径/);
  assert.match(await selected(), /south\/api/);
  await click('prjDemo:replace');
  await key('Enter');
  assert.equal(await find('.row.sel').count(), 0);
  assert.equal(await find('#q').inputValue(), 'gateway');
  await key('Enter');
  assert.equal(await find('.row.sel').count(), 0);
  await key('Shift+Tab');
  assert.equal(await find('#q').inputValue(), 'tool');
  pass('Toolbox, pinyin, parent hints, focus, replacement and safe return');

  for (const [term, label] of [['idea','IntelliJ IDEA'],['zed','Zed'],['vscode','Visual Studio Code'],['cursor','Cursor']]) {
    await type(term);
    await find('.prjJump').click();
    assert.equal(await text('.back'), label);
    await key('Meta+o');
    assert.match(await text('[role=dialog]'), /选择项目文件夹/);
    await key('Escape');
    await key('Escape');
    assert.equal(await find('#q').inputValue(), term);
  }
  pass('single editor scope, folder picker and cancel');

  await scene('daily');
  await type('PimTap');
  assert.equal(await find('.prjRow').count(), 0);
  await type('项目');
  assert.match(await selected(), /最近项目/);
  assert.equal(await find('.prjPeek').count(), 0);
  await key('Tab');
  await type('pt');
  assert.equal(await find('.prjRow').count(), 2);
  await key('Enter');
  assert.equal(await find('.row.sel').count(), 0);
  await key('ArrowDown');
  await key('Meta+o');
  assert.equal(await text('button[data-default]:focus'), '取消');
  await key('Enter');
  assert.equal(await find('#q').inputValue(), 'pt');
  await key('Shift+Meta+o');
  await key('ArrowDown');
  assert.match(await text('.prjChoice:focus'), /Visual Studio Code.*最近用过/s);
  await key('Tab');
  await key('Shift+Tab');
  assert.match(await text('.prjChoice:focus'), /Visual Studio Code/);
  await key('Escape');
  await type('zed pt');
  assert.match(await selected(), /Zed/);
  await key('Enter');
  assert.match(await text('.dayReceipt'), /Zed.*PimTap/);
  await click('open');
  assert.equal(await find('#q').inputValue(), '');
  await click('filter');
  await click('scope:projects');
  assert.ok(await find('.prjRow').count() > 5);
  await type('研究手册');
  assert.equal(await find('.prjRow').count(), 0);
  await click('settings');
  await click('prefTab:files');
  await click('prefSwitch:extraWorkspace');
  await click('close');
  assert.equal(await find('.prjRow').count(), 1);
  await key('ArrowDown');
  assert.match(await selected(), /Cursor/);
  await key('Escape');
  pass('on-demand projects, ambiguous choices, editor filter and search roots');

  await type('tool');
  await click('settings');
  await click('prefSwitch:navigation');
  await click('close');
  await key('Control+Tab');
  assert.equal(await text('.back'), 'JetBrains Toolbox');
  await click('settings');
  await click('prefSwitch:login');
  await click('simulateLogin');
  assert.equal(await find('#q').count(), 0);
  await click('open');
  await type('wx');
  assert.match(await selected(), /雾星/);
  await key('Enter');
  await click('open');
  await type('设计');
  await key('Meta+o');
  assert.match(await text('[role=dialog]'), /用编辑器打开文件夹/);
  assert.doesNotMatch(await text('[role=dialog]'), /最近用过|undefined/);
  await key('Escape');
  assert.equal(await find('#q').inputValue(), '设计');
  await key('Meta+o');
  await click('prjWith:zed');
  assert.match(await text('.dayReceipt'), /Zed.*设计/);
  await click('open');
  await type('设计');
  await key('Control+Tab');
  await type('纪要');
  assert.ok(await find('.row').count() >= 2);
  pass('keyboard navigation, simulated login, application search and folder scope');

  await scene('daily');
  await type('tool');
  await click('settings');
  await click('prefTab:privacy');
  await click('shareImport');
  assert.equal(await text('button[data-default]'), '取消');
  assert.match(await text('#shareCount'), /已选 2 项.*1 项跳过/);
  assert.deepEqual(await find('[data-transfer]').evaluateAll(xs=>xs.map(x=>x.checked)), [false,false,true,true]);
  await key('ArrowDown');
  await key('Enter');
  assert.match(await text('#shareCount'), /已选 3 项/);
  await key('ArrowRight');
  assert.equal(await text('button:focus'), '应用所选');
  await key('ArrowLeft');
  await key('Enter');
  await click('shareImport');
  for (const box of await find('[data-transfer]').all()) await box.uncheck();
  assert.equal(await find('[data-do=shareApply]').isDisabled(), true);
  await find('[data-transfer="2"]').check();
  await click('shareApply');
  await click('shareExport');
  assert.match(await text('[role=dialog]'), /1 个应用别名/);
  await find('[data-export]').uncheck();
  assert.match(await text('#exportCount'), /0 个应用别名/);
  assert.doesNotMatch(await text('[role=dialog]'), /Workspace|http|Applications/);
  await key('Escape');
  await key('Escape');
  await type('zz');
  assert.match(await selected(), /Zed/);
  await key('Tab');
  assert.equal(await text('.back'), 'Zed');
  await key('Escape');
  await click('settings');
  await click('prefTab:privacy');
  await click('shareUndo');
  await click('close');
  assert.doesNotMatch(await text('#list'), /Zed/);
  pass('shareable preferences, cancel, selection, alias, preview and undo');

  await scene('daily');
  await click('settings');
  await click('prefTab:privacy');
  await click('shareImport');
  await click('shareApply');
  await click('prefTab:features');
  const zedAlias = find('[data-do^="aliasEdit:"]').filter({hasText:'Zed'});
  await zedAlias.click();
  assert.equal(await find('#alias').inputValue(), 'zz');
  await find('#alias').fill('jt');
  await key('Enter');
  assert.match(await text('#aliasHint'), /占用/);
  await find('#alias').fill('，私有');
  await key('Enter');
  assert.match(await text('#aliasHint'), /过滤前缀/);
  await key('Escape');
  assert.match(await zedAlias.innerText(), /zz/);
  await zedAlias.click();
  await find('#alias').fill('写代码');
  await key('Enter');
  assert.match(await zedAlias.innerText(), /写代码/);
  await click('prefTab:privacy');
  await click('shareUndo');
  assert.equal(await find('[data-do=shareUndo]').count(), 0);
  await click('close');
  await type('写代码');
  assert.match(await selected(), /Zed/);
  await click('settings');
  await click('prefTab:features');
  await zedAlias.click();
  await find('#alias').fill('');
  await key('Enter');
  assert.equal(await zedAlias.count(), 0);
  await key('Escape');
  assert.equal(await find('#q').inputValue(), '写代码');
  assert.equal(await find('.row.sel').count(), 0);
  pass('edit aliases independently, cancel, reject conflicts and retire stale undo');

  await scene('daily');
  await type('128*3.5');
  assert.equal(await find('.arithmetic').count(), 0);
  await type('计算');
  await key('Tab');
  assert.equal(await text('.back'), '计算器');
  await click('sampleCalc');
  assert.equal(await text('.arithmetic .number'), '448');
  await type('０．１＋０．２');
  assert.equal(await text('.arithmetic .number'), '0.3');
  await key('=');
  assert.equal(await find('#q').inputValue(), '0.3');
  await key('Meta+z');
  assert.equal(await find('#q').inputValue(), '０．１＋０．２');
  for (const input of ['5/0','12+','(1+2','1.1.2','9^9^9','1/9999999999999','('.repeat(17)+'2'+')'.repeat(17)]) {
    await type(input);
    await key('Enter');
    assert.equal(await find('.arithmetic .number').count(), 0);
    assert.equal(await find('#q').inputValue(), input);
  }
  await key('Escape');
  await click('settings');
  await click('prefSwitch:directCalculation');
  await click('close');
  for (const query of ['123','2026-12-22','２０２６／１２／２２','12/22/2026','0.5.0','/1/2','-56','abc-42',
                       '2026-','2026-0','2026-12-','01-02','12-22','12/22','123-456','1.2.3-1','12+','1/0']) {
    await type(query);
    assert.equal(await find('.arithmetic').count(), 0);
  }
  await type('2÷3');
  assert.equal(await text('.arithmetic .number'), '0.666666666667');
  await key('ArrowRight');
  await key('Enter');
  assert.equal(await text('.back'), '计算器');
  await key('Meta+z');
  assert.equal(await find('#q').inputValue(), '2÷3');
  assert.equal(await find('.inputbar .back').count(), 0);
  await key('Enter');
  assert.match(await text('.dayReceipt'), /已复制计算结果/);
  pass('explicit and opt-in calculations, exact decimals, invalid input, reuse, undo and copy');

  await scene('daily');
  await click('quickGuide');
  assert.match(await text('.guideRow:focus'), /跨编辑器/);
  await key('ArrowDown');
  await key('Enter');
  assert.equal(await text('.back'), 'JetBrains Toolbox');
  await key('Escape');
  await type('wx');
  await key('Meta+/');
  await key('Escape');
  assert.equal(await focus(), 'q');
  assert.equal(await find('#q').inputValue(), 'wx');
  await click('settings');
  await click('prefSwitch:navigation');
  await click('close');
  await key('Meta+/');
  assert.match(await text('[data-do="guideOpen:zed"]'), /⌃Tab/);
  await click('guideOpen:privacy');
  assert.equal(await find('[data-do="shareImport"]').isVisible(), true);
  await key('Escape');
  await key('Meta+/');
  await click('guideOpen:calc');
  assert.equal(await text('.back'), '计算器');
  await key('Escape');
  assert.equal(await find('#q').inputValue(), 'wx');
  pass('quick guide, keyboard routing and restore');

  await scene('daily');
  for (const [term, scope, remaining] of [['prj', 'projects', ''], ['项目', 'projects', ''],
      ['gateway', 'projects', 'gateway'], ['calc', 'calc', ''], ['计算', 'calc', ''], ['jisuan', 'calc', ''], ['2+3', 'calc', '2+3']]) {
    await type(term);
    await click('filter');
    await click('scope:' + scope);
    assert.equal(await find('#q').inputValue(), remaining);
    if (scope === 'projects') assert.ok(await find('.prjRow').count() >= 2);
    else assert.equal(await text('.back'), '计算器');
    if (term === '2+3') assert.equal(await text('.arithmetic .number'), '5');
    await key('Escape');
    assert.equal(await find('#q').inputValue(), term);
  }
  pass('source menu consumes command words, preserves filters and restores the original query');

  await scene('daily');
  for (const direct of [false, true]) {
    if (direct) {
      await click('settings');
      await click('prefSwitch:directCalculation');
      await click('close');
    } else {
      await type('calc');
      await key('Tab');
    }
    await type('1+2');
    await key('=');
    assert.equal(await find('#q').inputValue(), '3');
    await key('Meta+/');
    await key('Enter');
    assert.equal(await text('.back'), '最近项目');
    await key('Meta+z');
    assert.equal(await text('.back'), '最近项目');
    assert.equal(await find('#q').inputValue(), '');
    await key('Escape');
    assert.equal(await find('#q').inputValue(), '3');
    assert.doesNotMatch(await text('.arithmetic'), /撤销回填/);
    await key('Escape');
  }
  pass('calculator undo cannot escape into a different scope');

  await scene('daily');
  await click('settings');
  await click('prefSwitch:navigation');
  await click('close');
  await type('tool');
  await key('Tab');
  assert.equal(await find('#panel button:focus').count(), 1);
  await key('Escape');
  assert.equal(await focus(), 'q');
  assert.equal(await find('#q').inputValue(), 'tool');
  await key('Tab');
  await key('Control+Tab');
  assert.equal(await text('.back'), 'JetBrains Toolbox');
  assert.equal(await focus(), 'q');
  await key('Tab');
  await key('Escape');
  assert.equal(await text('.back'), 'JetBrains Toolbox');
  assert.equal(await focus(), 'q');
  await key('Escape');
  assert.equal(await find('#q').inputValue(), 'tool');
  pass('Escape returns buttons to the field and Control-Tab enters the selected scope');

  await scene('projects');
  await key('Tab');
  await type('gateway');
  await key('ArrowDown');
  const before = await selected();
  const composing = async (text, finish) => find('#q').evaluate((el, {text, finish}) => {
    if (finish) {
      el.value = text;
      el.dispatchEvent(new CompositionEvent('compositionend', {data:text, bubbles:true}));
      return;
    }
    el.dispatchEvent(new CompositionEvent('compositionstart', {bubbles:true}));
    el.value = text;
    el.dispatchEvent(new InputEvent('input', {isComposing:true, data:text, bubbles:true}));
    for (const key of ['Enter','Tab','ArrowDown','Escape','/']) {
      el.dispatchEvent(new KeyboardEvent('keydown', {key,bubbles:true,metaKey:key==='/'}));
    }
  }, {text,finish});
  await composing('库存', false);
  assert.equal(await selected(), before);
  assert.equal(await find('[role=dialog]').count(), 0);
  await composing('库存', true);
  assert.match(await selected(), /库存服务/);
  assert.equal(await focus(), 'q');
  pass('uncommitted IME text keeps selection, actions and the guide inert');

  await scene('projects');
  await click('theme');
  await key('Tab');
  for (const width of [320,390,480,520,592,593,600,720,800,865,1024,1280]) {
    await page.setViewportSize({width, height: 820});
    const overflow = await page.evaluate(() => [...document.querySelectorAll('html,.toolbar,.body,.prjRow,.inputbar,.prjName')]
      .filter(el => el.scrollWidth > el.clientWidth + 1).map(el => el.className || el.tagName));
    assert.deepEqual(overflow, [], 'overflow at width ' + width);
  }
  pass('narrow and wide layouts, light and dark');

  for (const width of [320,375,520,620,768,1024]) {
    await page.setViewportSize({width, height: width === 320 ? 568 : 780});
    await scene('daily');
    if ([375,620,1024].includes(width)) await click('theme');
    const menu = page.getByRole('button', {name: 'PimTap 菜单'});
    const rabbit = menu.locator('svg:first-child');
    assert.equal(await rabbit.getAttribute('aria-hidden'), 'true');
    const room = await menu.evaluate(el => {
      const status = el.closest('#menubar').querySelector('.status');
      return status.getBoundingClientRect().left - el.getBoundingClientRect().right;
    });
    assert.ok(room >= 0, 'menu overlaps status at ' + width);
    await rabbit.click();
    assert.equal(await menu.getAttribute('aria-expanded'), 'true');
    await key('Escape');
    assert.equal(await menu.getAttribute('aria-expanded'), 'false');
    assert.equal(await focus(), 'menuButton');
    const fit = async state => {
      const overflow = await page.evaluate(() => [...document.querySelectorAll(
        'html,.inputbar,.toolbar,.prefTabs,.prefRow,.prefLinks,.prefBody,.shareFoot,.shareChoice,.arithmetic,.guideRow,.guideRow span,.guideRow small,.prjChoice,.box,.modalTop,#dock,.body'
      )].filter(el => el.clientWidth && el.scrollWidth > el.clientWidth + 2).map(el => el.className || el.tagName));
      assert.deepEqual(overflow, [], state + ' at ' + width);
    };
    await click('quickGuide');
    await fit('guide');
    await click('guideOpen:privacy');
    await fit('privacy');
    await click('prefTab:search');
    await fit('settings cards');
    await click('prefTab:backup');
    await fit('backup');
    await click('prefTab:privacy');
    await click('shareImport');
    await fit('import');
    await click('shareApply');
    await click('shareExport');
    await fit('export');
    await key('Escape');
    await key('Escape');
    await type('calc');
    await key('Tab');
    await type('(-12345678901234567.0123456789+1)÷2');
    await fit('calculation');
    await key('Escape');
    await type('prj');
    await key('Tab');
    await type('zed pt');
    await key('Meta+o');
    await fit('editor list');
  }
  pass('rabbit menu and focus, guide, transfer, editor picker and long answers at six sizes in both themes');
  await scene('keys');
  await click('keyTry:Alt+Space');
  assert.match(await text('#keyStatus'), /其他应用 已占用/);
  assert.ok(await find('#keySave').isDisabled());
  await click('keyTry:Alt+Shift+Space');
  assert.ok(await find('#keySave').isEnabled());
  pass('first setup reports an occupied shortcut and accepts an available alternative');
  for (const name of ['home','files','browser','links','plugins','batches','clipboard','translate','ai']) {
    await scene(name);
    assert.ok(await find('#stage').isVisible());
  }
  pass('all legacy scene routes open offline');
} finally {
  await browser.close();
}
