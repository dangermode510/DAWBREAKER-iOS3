// Exercise the same canvas, WK message bridge and pointer handlers as the shipped face.
// Locate controls by their painted text, independently of the host's hit rectangles.
const assert = require('node:assert/strict');

async function prismHUD(page, viewport) {
  await page.setViewportSize(viewport);
  await page.evaluate(() => {
    const prototype = CanvasRenderingContext2D.prototype;
    const fillText = prototype.fillText;
    const drawImage = prototype.drawImage;
    window.drawnText = {};
    // The face's fixed parts (the bottom bar) are drawn once into the chrome canvas, kept apart.
    window.chromeText = {};
    const isChrome = c => !c.isConnected && c.width === document.querySelector('#fc').width && c.height === document.querySelector('#fc').height;
    // A frame starts by copying the chrome in (a floating card's cached shadow is copied in later).
    prototype.drawImage = function(...args) {
      if (this.canvas.id === 'fc' && isChrome(args[0])) window.drawnText = {};
      return drawImage.apply(this, args);
    };
    const clearRect = prototype.clearRect;
    prototype.clearRect = function(...args) {
      if (isChrome(this.canvas)) window.chromeText = {};
      return clearRect.apply(this, args);
    };
    prototype.fillText = function(text, x, y, ...rest) {
      if (isChrome(this.canvas)) {
        const point = this.getTransform().transformPoint(new DOMPoint(x, y));
        const rect = document.querySelector('#fc').getBoundingClientRect();
        window.chromeText[text] = {x: rect.left + point.x * rect.width / this.canvas.width, y: rect.top + point.y * rect.height / this.canvas.height};
      }
      if (this.canvas.id === 'fc') {
        const point = this.getTransform().transformPoint(new DOMPoint(x, y));
        const rect = this.canvas.getBoundingClientRect();
        window.drawnText[text] = {
          x: rect.left + point.x * rect.width / this.canvas.width,
          y: rect.top + point.y * rect.height / this.canvas.height
        };
      }
      return fillText.call(this, text, x, y, ...rest);
    };
    __dbf.open('PRISM EQ');
    __dbf.state({bands: [], rng: 12, phase: 0, k: {SCALE: 100}});
  });
  const painted = async label => {
    try { await page.waitForFunction(label => !!(window.drawnText[label] || window.chromeText[label]), label, {timeout: 2500}); }
    catch { throw Error('Missing painted '+label+' among '+await page.evaluate(() => Object.keys(window.drawnText).concat(Object.keys(window.chromeText)).join(' / '))); }
    return page.evaluate(label => window.drawnText[label] || window.chromeText[label], label);
  };
  const click = ({x, y}) => page.mouse.click(x, y);
  // A band is added by a double tap on the display; a single tap closes the HUD.
  const doubleTap = ({x, y}) => page.mouse.dblclick(x, y);
  const state = () => page.evaluate(() => __posts.filter(m => m.t === 'state').at(-1)?.e);
  const tap = async label => click(await painted(label));
  const drag = async (p, dx, dy, during) => {
    await page.mouse.move(p.x, p.y);
    await page.mouse.down();
    await page.mouse.move(p.x + dx, p.y + dy, {steps: 5});
    if (during) await during();
    await page.mouse.up();
  };
  const graphPoint = await page.evaluate(() => {
    const graph = FACES.find(f => f.name === 'PRISM EQ').hits.find(h => h.ptr);
    const r = document.querySelector('#fc').getBoundingClientRect(), k = r.width / SW;
    return {x: r.left + (graph.x + graph.w * .4) * k, y: r.top + (graph.y + graph.h * .35) * k};
  });
  await click(graphPoint);
  assert.equal((await state())?.bands?.length ?? 0, 0, 'a single tap must not add a band');
  await page.waitForTimeout(400);
  await doubleTap(graphPoint);
  const initial = await state();
  assert.equal(initial.bands.length, 1);
  assert.equal(initial.bands[0].s, 0, 'new band receives the first free patch slot');
  assert.equal(initial.bands[0].q, 0.75, 'new band defaults to Q 0.75');
  await page.evaluate(s => __dbf.state(s), initial);
  const node = await painted('1');
  const grab = {x:node.x+4,y:node.y-3};
  await drag(grab, 30, -12);
  const moved = await painted('1');
  assert.ok(Math.hypot(moved.x-grab.x-30,moved.y-grab.y+12)<2, 'band node must follow the cursor');
  await tap('On');
  assert.deepEqual((await state()).bands.map(b=>b.on),[0]);
  await tap('Off');
  for (const [shape, name] of ['Low shelf','High shelf','Low cut','High cut','Notch','Band pass','Tilt','Flat tilt','All pass','Bell'].entries()) {
    const before = await state();
    const current = ['Bell','Low shelf','High shelf','Low cut','High cut','Notch','Band pass','Tilt','Flat tilt','All pass'][before.bands[0].sh];
    await tap(current);
    await page.evaluate(s => { window.drawnText = {}; __dbf.state(s); }, before);
    await tap(name);
    const after = await state();
    assert.equal(after.bands.length, 1, 'HUD taps created an extra band');
    assert.equal(after.bands[0].sh, (shape + 1) % 10, 'Shape menu did not select ' + name);
    assert.equal(after.bands[0].s, 0);
    await page.waitForFunction(() => !FACES.find(f => f.name === 'PRISM EQ').menu);
  }
  // Dynamic and Spectral sit on the HUD; turning one on slides its controls out to the right of the
  // card at the same height.
  const card = () => page.evaluate(() => { const f = FACES.find(f => f.name === 'PRISM EQ'), c = document.querySelector('#fc').getBoundingClientRect(), k = c.width / SW;
    return {left: c.left + f.hudRect.x * k, base: c.left + (f.hudRect.x + 350) * k, right: c.left + (f.hudRect.x + f.hudRect.w) * k, h: f.hudRect.h, w: f.hudRect.w, menu: !!f.menu}; });
  const slid = () => page.waitForTimeout(320);   // a part finishes sliding open or shut
  const plain = await card();
  const isPainted = label => page.evaluate(label => new Promise(r => requestAnimationFrame(() => requestAnimationFrame(() => r(!!window.drawnText[label])))), label);
  assert.equal(await isPainted('Attack'), false, 'a plain band\'s HUD must not show the dynamics row');
  assert.equal(await isPainted('Threshold'), false, 'a plain band\'s HUD must not show the threshold');
  await tap('Dynamic');
  assert.deepEqual((await state()).bands.map(b=>[b.dy,b.sp]),[[1,0]]);
  await slid();
  {
    const open = await card();
    assert.equal(open.h, plain.h, 'Dynamic keeps the card\'s height');
    assert.ok(open.w > plain.w + 250, 'Dynamic widens the card to the right ('+plain.w+' → '+open.w+')');
    assert.ok(Math.abs(open.left - plain.left) < 1 || open.right < (await page.evaluate(() => document.querySelector('#fc').getBoundingClientRect().right)), 'the card\'s left edge stays put while there is room');
    for (const label of ['Threshold', 'Attack', 'Release', 'Range']) {
      const p = await painted(label);
      assert.ok(p.x > open.base && p.x < open.right, label + ' sits in the part that slid out to the right');
    }
  }
  // RANGE, ATTACK and RELEASE are numbers dragged up and down.
  for (const [label, key, dy, up] of [['Attack','at',-36,true], ['Release','re',-36,true], ['Range','rg',36,false]]) {
    const before = await state();
    const p = await painted(label);
    await drag({x: p.x, y: p.y + 20}, 0, dy);
    const after = await state();
    assert.equal(after.bands.length, 1, label + ' drag fell through');
    assert.ok(up ? after.bands[0][key] > before.bands[0][key] : after.bands[0][key] < before.bands[0][key], label + ' must change the band ('+before.bands[0][key]+' → '+after.bands[0][key]+')');
    assert.equal(after.bands[0].g, before.bands[0].g, label + ' must leave the gain alone');
  }
  // THRESHOLD: the vertical slider on its dB scale; a press at a scale mark sets that level.
  for (const mark of ['−24', '−48']) {
    const p = await painted(mark);
    await drag({x: p.x - 30, y: p.y}, 0, 0);
    const th = (await state()).bands[0].th;
    assert.ok(Math.abs(th - Number(mark.replace('−', '-'))) < 1, 'a press at the ' + mark + ' mark sets the threshold there ('+th+')');
  }
  {
    const p = await painted('−48'), q = await painted('−24'), before = (await state()).bands[0];
    await drag({x: p.x - 30, y: p.y}, 0, q.y - p.y);
    assert.ok(Math.abs((await state()).bands[0].th + 24) < 1 && (await state()).bands[0].g === before.g, 'dragging up the slider raises the threshold only');
  }
  // The range is drawn in red inside the GAIN ring.
  assert.ok(await page.evaluate(() => {
    const f = FACES.find(f => f.name === 'PRISM EQ'), r = f.hudRect, c = document.querySelector('#fc'), k = c.width / SW;
    const d = c.getContext('2d').getImageData(Math.round(r.x * k), Math.round(r.y * k), Math.round(r.w * k), Math.round(130 * k)).data;
    for (let i = 0; i < d.length; i += 4) if (d[i] > 200 && d[i+1] < 110 && d[i+2] < 90) return true;
    return false;
  }), 'a dynamic band draws its range in red inside the Gain ring');

  // Graph handles of the selected band, in page pixels.
  const handles = () => page.evaluate(() => {
    const f = FACES.find(f => f.name === 'PRISM EQ'), h = bandHandles(f, f.lastG);
    const plot = f.hits.find(z => z.ptr && z.ptr.pinch), r = document.querySelector('#fc').getBoundingClientRect(), k = r.width / SW;
    const px = x => r.left + (plot.x + 6 + x) * k, py = y => r.top + (plot.y + 6 + y) * k;
    return h && {range: {x: px(h.nx), y: py(h.ry)}, node: {x: px(h.nx), y: py(h.ny)}, lo: h.fy != null && {x: px(h.lo), y: py(h.fy)}, hi: h.fy != null && {x: px(h.hi), y: py(h.fy)}};
  });
  // The dynamics and spectral switches sit in the parts that slid out to the right.
  const side = async item => {
    const p = await painted(item), r = await card();
    assert.ok(p.x > r.base && p.x < r.right && !r.menu, item + ' sits in the part that slid out to the right');
    await click(p);
  };
  // More widens the band card further to the right (no second panel).
  const more = async item => {
    const open = () => page.evaluate(() => { const f = FACES.find(f => f.name === 'PRISM EQ'); return !!(f.pm && f.pm.open); });
    if (!await open()) { await tap('More'); await page.waitForTimeout(320); }
    assert.ok(await open(), 'More opens the card wider');
    const p = await painted(item);
    const r = await page.evaluate(() => { const f = FACES.find(f => f.name === 'PRISM EQ'), c = document.querySelector('#fc').getBoundingClientRect(), k = c.width / SW, plot = f.items.find(i => i.fn === DISP);
      return {right: c.left + (f.hudRect.x + f.hudRect.w) * k, part: c.left + (f.hudRect.x + f.hudRect.w - 200) * k, menu: !!f.menu}; });
    assert.ok(p.x > r.part && p.x < r.right && !r.menu, 'More\'s controls sit in the card\'s own widened part ('+item+')');
    await click(p);
  };
  await side('Auto threshold');
  assert.equal((await state()).bands[0].au, 1, 'Auto threshold turns on');
  await painted('Auto');
  await side('Auto threshold');
  assert.equal((await state()).bands[0].au, 0, 'Auto threshold turns off again');
  await side('Side chain key');
  assert.equal((await state()).bands[0].ex, 1, 'the side chain key switches detection to the side chain');
  await side('Side chain key');
  assert.equal((await state()).bands[0].ex, 0);
  // Listen solos the detector only while it is held.
  {
    const p = await painted('Listen');
    await page.mouse.move(p.x, p.y);
    await page.mouse.down();
    assert.equal((await state()).solo, 0, 'holding Listen solos the band\'s trigger');
    await page.mouse.up();
    assert.equal((await state()).solo ?? null, null, 'letting go of Listen ends the solo');
  }
  // Trigger: Band → Free shows the side-chain daggers along the foot of the graph.
  assert.equal((await handles()).lo, false, 'Band triggering has no daggers');
  await side('Trigger: Free');
  assert.equal((await state()).bands[0].tf, 1, 'Trigger picks Free');
  {
    const h = await handles(), before = (await state()).bands[0];
    assert.ok(h.lo && h.hi, 'Free triggering shows the low and high daggers');
    let tip = null;
    await drag(h.hi, -120, 0, async () => { tip = await page.evaluate(() => Object.keys(window.drawnText).find(t => t.includes('side chain high frequency'))); });
    const after = (await state()).bands[0];
    assert.ok(after.thi < before.thi && after.tlo === before.tlo, 'the high dagger sets the high cut only');
    assert.match(tip || '', /^Band 1 side chain high frequency: [0-9.]+ Hz$/, 'dragging a dagger shows its frequency');
    await drag((await handles()).lo, 80, 0);
    const lo = (await state()).bands[0];
    assert.ok(lo.tlo > after.tlo && lo.thi === after.thi && lo.thi >= lo.tlo * 1.1, 'the low dagger sets the low cut only');
  }
  // The right-click menu also offers Band / Free.
  {
    const p = await painted('Band 1');   // the band's own HUD opens the same menu
    await page.mouse.click(p.x, p.y, {button: 'right'});
    await painted('Band 1 trigger');
    await tap('Band');
    assert.equal((await state()).bands[0].tf, 0, 'right-click menu sets Band triggering');
  }
  await tap('Spectral');
  assert.deepEqual((await state()).bands.map(b=>[b.dy,b.sp,b.tl]),[[1,1,1]]);
  await slid();
  {
    const open = await card();
    assert.equal(open.h, plain.h, 'Spectral keeps the card\'s height');
    const p = await painted('Spectral density'), a = await painted('Attack');
    assert.ok(p.x > a.x && p.x < open.right, 'Spectral\'s controls slide out to the right of the dynamics');
  }
  {
    const before = await state();
    await drag(await painted('DENSITY 50%'), 40, 0);
    assert.ok((await state()).bands[0].dn > before.bands[0].dn, 'DENSITY slider must change the band');
  }
  await side('Tilt');
  assert.equal((await state()).bands[0].tl, 0, 'Tilt turns the spectral tilt off');
  await side('Resonance');
  const modes = (await state()).bands;
  assert.deepEqual(modes.map(b=>[b.s,b.dy,b.sp,b.rs]),[[0,1,1,1]]);
  await tap('Dynamic');
  assert.equal((await state()).bands[0].dy,0);
  await slid();
  assert.equal(await isPainted('Attack'), false, 'turning dynamics off slides the dynamics shut');
  assert.equal(await isPainted('Threshold'), false, 'turning dynamics off slides the threshold shut');
  assert.equal(await isPainted('Spectral density'), false, 'turning dynamics off slides the spectral part shut');
  assert.equal((await card()).w, plain.w, 'the card is back to its plain width');
  // The range handle under the node: a non-zero range makes the band dynamic, zero turns it off.
  {
    const h = await handles();
    await drag(h.range, 0, 60);
    const on = (await state()).bands[0];
    assert.ok(on.dy === 1 && on.rg < -1, 'dragging the range handle down makes the band dynamic '+JSON.stringify([on.dy,on.rg]));
    await page.keyboard.down('Alt');
    const n = (await handles()).range;   // over the graph, the selected band
    await page.mouse.move(n.x + 40, n.y + 20);
    await page.mouse.wheel(0, -8000);
    await page.waitForTimeout(100);
    assert.equal((await state()).bands[0].rg, 30, 'range stops at +30 dB');
    await page.mouse.wheel(0, 500);
    await page.waitForTimeout(100);
    await page.keyboard.up('Alt');
    const wheel = (await state()).bands[0];
    assert.ok(Math.abs(wheel.rg - 25) < .01 && wheel.dy === 1, 'Alt + wheel sets the range '+wheel.rg);
    await page.evaluate(() => { const f = FACES.find(f => f.name === 'PRISM EQ'); f.E.bands[0].rg = 0.1; f.ver++; });
    await drag((await handles()).range, 0, 1);
    const off = (await state()).bands[0];
    assert.ok(off.dy === 0 && off.rg === 0, 'a range back at zero turns the band off '+JSON.stringify([off.dy,off.rg]));
  }
  for (const [label, key] of [['Frequency','f'], ['Gain','g'], ['Q','q']]) {
    const before = await state();
    const p = await painted(label);
    await drag(p, 0, -36);
    const after = await state();
    assert.equal(after.bands.length, 1, label + ' drag fell through');
    assert.ok(after.bands[0][key] > before.bands[0][key], label + ' drag did not change the band');
  }
  await tap('Bell');
  await tap('Low cut');
  const start = await painted('24 dB/oct');
  const curve = () => page.evaluate(() => Array.from(FACES.find(f=>f.name==='PRISM EQ').st.tot));
  const shallow = await curve();
  const scale = await page.evaluate(() => document.querySelector('#fc').getBoundingClientRect().width / SW);
  await drag({x: start.x, y: start.y + 12 * scale}, 120 * scale, 0, async () => {
    const during = await state();
    assert.equal(during.bands[0].sl, 192, 'slope must reach the audio bridge before release');
    assert.equal(during.bands.length, 1);
    await page.waitForFunction(previous => FACES.find(f=>f.name==='PRISM EQ').st.tot.some((v,i)=>Math.abs(v-previous[i])>1),shallow);
  });
  const end = await painted('Brickwall');
  await drag({x: end.x, y: end.y + 12 * scale}, -120 * scale, 0);
  assert.equal((await state()).bands[0].sl, 6);
  const finger = await page.context().newCDPSession(page);
  const touch = (type,points) => finger.send('Input.dispatchTouchEvent',{type,touchPoints:points});
  const slider = await painted('6 dB/oct');
  const point = {x:slider.x-40*scale,y:slider.y+12*scale,id:1};
  const second = {...graphPoint,id:2};
  await touch('touchStart',[point]);
  await touch('touchStart',[point,second]);
  await touch('touchMove',[{...point,x:slider.x},second]);
  await touch('touchEnd',[second]);
  await touch('touchMove',[{...point,x:slider.x+80*scale}]);
  await touch('touchCancel',[]);
  const touched = await state();
  assert.equal(touched.bands.length,1,'second touch fell through the HUD');
  assert.equal(touched.bands[0].sl,192,'captured slider must continue after second finger lifts');
  const order = await page.evaluate(() => __posts.map(m=>m.t));
  assert.equal(order.filter(t=>t==='begin').length,order.filter(t=>t==='end').length,'unclosed edit gesture');
  await finger.detach();
  // Silent repaints must neither accumulate old HUD targets nor cover old graph positions.
  const counts = await page.evaluate(() => {
    const f = FACES.find(f => f.name === 'PRISM EQ');
    const c = document.querySelector('#fc'), ch = f.chk;
    const count = () => f.hits.length + (f.hudHits?.length || 0);
    const old = count();
    for(let i = 0; i < 30; i++) paint(f, c, ch, c.width / W);
    return [old, count()];
  });
  assert.equal(counts[0], counts[1]);
  const empty = {x:graphPoint.x - 120*scale, y:graphPoint.y-75*scale};
  // With the HUD open, a tap on the graph only closes it; the next tap adds a band.
  await click(empty);
  assert.equal(await isPainted('Band 1'), false, 'a tap on the graph must close the HUD');
  assert.equal((await state()).bands.length,1,'closing the HUD must not add a band');
  await page.waitForTimeout(400);
  await doubleTap(empty);
  assert.equal((await state()).bands.length,2,'graph should accept a new touch after slider cancellation');
  // The native patch returns bands in slot order, including a new one inserted into a gap.
  const sparse = {...initial,bands:[{...initial.bands[0],s:5}]};
  await page.evaluate(s=>__dbf.state(s),sparse);
  await page.waitForTimeout(400);
  await doubleTap(empty);
  const withNewBand = await state();
  assert.deepEqual(withNewBand.bands.map(b=>b.s),[5,0]);
  await tap('Bell');
  await page.evaluate(s=>__dbf.state(s),{...withNewBand,bands:[...withNewBand.bands].reverse()});
  await tap('High cut');
  assert.deepEqual((await state()).bands.map(b=>[b.s,b.sh]),[[0,4],[5,0]],'menu follows selected band after patch sorts slots');
  // Right-click on a band's node opens its menu with the stereo placements.
  const nodeOf = slot => page.evaluate(slot => {
    const f = FACES.find(f => f.name === 'PRISM EQ'), i = f.E.bands.findIndex(b => b.s === slot);
    const plot = f.hits.find(h => h.ptr && h.ptr.pinch);   // the graph's own touch area
    const [x, y] = [f.lastG.x(f.E.bands[i].f), f.lastG.y(0)];
    const r = document.querySelector('#fc').getBoundingClientRect(), k = r.width / SW;
    const G_ = b => b.sh <= 2 || b.sh === 7 || b.sh === 8;
    const yy = G_(f.E.bands[i]) ? f.lastG.y(f.E.bands[i].g * f.g('SCALE') / 100) : f.lastG.y(0);
    return {x: r.left + (plot.x + 6 + x) * k, y: r.top + (plot.y + 6 + yy) * k};
  }, slot);
  const bell = await nodeOf(5);
  await page.mouse.click(bell.x, bell.y, {button: 'right'});
  await tap('Left');
  assert.deepEqual((await state()).bands.map(b=>[b.s,b.pl]),[[0,0],[5,1]],'right-click menu sets the band placement');
  // A two-finger tap on a node opens the same menu.
  const fingers = await page.context().newCDPSession(page);
  const t = (type,points) => fingers.send('Input.dispatchTouchEvent',{type,touchPoints:points});
  const at = await nodeOf(5);
  await t('touchStart',[{x:at.x,y:at.y,id:1}]);
  await t('touchStart',[{x:at.x,y:at.y,id:1},{x:at.x+40,y:at.y,id:2}]);
  await t('touchEnd',[{x:at.x,y:at.y,id:1}]);
  await t('touchEnd',[]);
  await fingers.detach();
  await tap('Mid');
  assert.deepEqual((await state()).bands.map(b=>[b.s,b.pl]),[[0,0],[5,3]],'two-finger tap menu sets the band placement');
  assert.equal((await state()).bands.length, 2, 'the menu adds no band');
  // The card's drop-downs and band picker.
  await tap('Mid');
  await tap('Side');
  assert.deepEqual((await state()).bands.map(b=>[b.s,b.pl]),[[0,0],[5,4]],'placement drop-down sets the band placement');
  const sel = () => page.evaluate(() => FACES.find(f => f.name === 'PRISM EQ').E.sel);
  const before = await sel();
  await more('Next band ›');
  assert.notEqual(await sel(), before, '› picks the next band');
  await tap('✕');
  assert.equal(await sel(), -1, '✕ closes the card');
  // Graph: page pixels of a frequency and gain.
  const spot = (f, dB) => page.evaluate(([f, dB]) => {
    const F = FACES.find(F => F.name === 'PRISM EQ'), G = F.lastG, plot = F.hits.find(z => z.ptr && z.ptr.pinch);
    const r = document.querySelector('#fc').getBoundingClientRect(), k = r.width / SW;
    return {x: r.left + (plot.x + 6 + G.x(f)) * k, y: r.top + (plot.y + 6 + G.y(dB)) * k};
  }, [f, dB]);
  const reset = async bands => {
    await page.evaluate(bands => { __dbf.state({bands, rng: 12, phase: 0, k: {SCALE: 100}}); const F = FACES.find(F => F.name === 'PRISM EQ'); F.E.sel = -1; F.E.multi = []; F.ver++; }, bands);
    await page.waitForTimeout(150);
  };
  const flat = {used:1,on:1,sh:1,f:60,g:0,q:.71,sl:24,pl:0,dy:0,rg:0,th:-30,ex:0,sp:0,rs:0,dn:50,at:50,re:50,tl:1,au:0,tf:0,tlo:20,thi:20000};
  await reset([{...flat, s:0}]);
  // A tap on the overall curve adds nothing; dragging it up makes a band.
  await click(await spot(2000, 0));
  await page.waitForTimeout(400);
  assert.equal(await page.evaluate(() => FACES.find(F => F.name === 'PRISM EQ').E.bands.length), 1, 'a tap on the curve must not add a band');
  await drag(await spot(2000, 0), 0, (await spot(2000, 5)).y - (await spot(2000, 0)).y);
  {
    const b = (await state()).bands;
    assert.equal(b.length, 2, 'dragging the curve makes a band');
    const made = b.find(x => x.s !== 0);
    assert.ok(made.g > 4 && made.sh === 0 && Math.abs(Math.log2(made.f / 2000)) < .1, 'the new band follows the drag up from where the curve was pressed '+JSON.stringify([made.g, made.sh, made.f]));
  }
  // A tap on a band's coloured area selects it; nothing is added.
  await reset([{...flat, s:0, sh:0, f:1000, g:10, q:1}, {...flat, s:1, sh:0, f:6000, g:-8, q:1}]);
  await click(await spot(1000, 4));
  assert.equal(await sel(), 0, 'a tap on the band\'s coloured area selects it');
  assert.equal(await page.evaluate(() => FACES.find(F => F.name === 'PRISM EQ').E.bands.length), 2);
  // Several selected bands: dragging one scales their gains together.
  await page.evaluate(() => { const F = FACES.find(F => F.name === 'PRISM EQ'); F.E.sel = 0; F.E.multi = [0, 1]; F.ver++; });
  await page.waitForTimeout(100);
  await drag(await spot(1000, 10), 0, (await spot(1000, 5)).y - (await spot(1000, 10)).y);
  {
    const [a, b] = (await state()).bands.sort((p, q) => p.s - q.s);
    assert.ok(Math.abs(a.g - 5) < .6 && Math.abs(b.g / a.g + .8) < .02, 'gains scale together '+JSON.stringify([a.g, b.g]));
  }
  // Hover over empty graph shows where a new band would go.
  await page.mouse.move((await spot(150, 7)).x, (await spot(150, 7)).y);
  await page.waitForTimeout(100);
  assert.ok(await page.evaluate(() => !!FACES.find(F => F.name === 'PRISM EQ').st.hv), 'pointer hover previews a band');

  // The slim bottom bar: phase menu.
  await tap('Zero latency');
  await tap('Natural');
  assert.equal((await state()).phase, 1, 'the phase menu picks Natural');
  // Output key: OUTPUT knob, SCALE and PAN sliders, polarity, over the graph's bottom right.
  const face = fn => page.evaluate(fn);
  assert.equal(await isPainted('Ø Polarity'), false, 'the output panel starts closed');
  await tap('100%  ·  0.0 dB');
  await painted('Ø Polarity');
  {
    const before = await face(() => FACES.find(F => F.name === 'PRISM EQ').g('OUTPUT'));
    await drag(await painted('OUTPUT'), 0, -40);
    assert.ok(await face(() => FACES.find(F => F.name === 'PRISM EQ').g('OUTPUT')) > before, 'the OUTPUT knob turns');
    const scale = await face(() => FACES.find(F => F.name === 'PRISM EQ').g('SCALE'));
    await drag(await painted('SCALE'), 0, -30);
    assert.notEqual(await face(() => FACES.find(F => F.name === 'PRISM EQ').g('SCALE')), scale, 'the SCALE slider moves');
  }
  await tap('Ø Polarity');
  assert.equal((await state()).inv, 1, 'Polarity flips the output');
  await tap('✕ Close');
  assert.equal(await isPainted('Ø Polarity'), false, 'Close hides the output panel');
  // Instances slide up from the bottom bar; the app sends the song's PRISM EQs while it is open.
  const acts = () => page.evaluate(() => __posts.filter(m => m.t === 'act').map(m => m.a + ':' + m.v));
  await tap('PRISM EQ (3)');
  await painted('Instances');
  await page.waitForTimeout(600);   // the panel finishes sliding up
  assert.ok((await acts()).includes('INSTANCES:1'), 'opening the panel asks the app for the instances');
  await page.evaluate(() => __dbf.others([
    {name:'Drums', place:'Audio FX 2', cur:1, rng:12, bands:[{used:1,on:1,sh:0,f:100,g:4,q:1}], spec:Array.from({length:96},(_,i)=>-30-i*.2)},
    {name:'Bass', place:'Audio FX 1', rng:12, bands:[{used:1,on:1,sh:0,f:80,g:3,q:1}], spec:Array.from({length:96},(_,i)=>-28-i*.3)}]));
  await painted('Drums');
  await painted('PRISM EQ (2)');
  {
    // Another track's node is picked and dragged: the app hears down, moves and up for that row and slot.
    const open = await painted('Open'), close = await painted('✕');
    const node = await face(() => {
      const F = FACES.find(F => F.name === 'PRISM EQ'), h = F.hudHits;
      const c = z => [z.x + z.w / 2, z.y + z.h / 2];
      const o = h.find(z => z.w === 64 && z.h === 26), x = h.find(z => z.w === 34 && z.h === 28);
      const nodes = h.filter(z => z.ptr && z.w === 28 && z.ns);
      return {open: c(o), close: c(x), node: c(nodes.at(-1))};
    });
    const sx = (close.x - open.x) / (node.close[0] - node.open[0]), sy = sx;
    const at = {x: open.x + (node.node[0] - node.open[0]) * sx, y: open.y + (node.node[1] - node.open[1]) * sy};
    let readout = null;
    await drag(at, 60, -20, async () => {
      await page.waitForTimeout(120);
      readout = await page.evaluate(() => Object.keys(window.drawnText).find(t => / Hz|kHz/.test(t) && / dB$/.test(t)));
    });
    const moves = await page.evaluate(() => __posts.filter(m => m.t === 'act' && m.a === 'INSTANCE BAND').map(m => m.v));
    assert.equal(moves[0]?.ph, 'down', 'pressing another track\'s node opens its undo step '+JSON.stringify(moves));
    assert.equal(moves.at(-1).ph, 'up', 'letting go closes it');
    const last = moves.filter(m => m.ph === 'move').at(-1);
    assert.ok(last && last.r === 1 && last.s === 0 && last.f > 80 && last.g > 3, 'dragging right and up raises that band\'s frequency and gain '+JSON.stringify(last));
    assert.ok(readout, 'the held node shows its frequency and gain');
    assert.equal(await face(() => FACES.find(F => F.name === 'PRISM EQ').E.ipk?.r), 1, 'the node stays picked');
  }
  await tap('Open');
  assert.ok((await acts()).includes('OPEN INSTANCE:1'), 'Open asks the app for that instance\'s window');
  await tap('✕');
  await page.waitForTimeout(500);
  assert.equal(await isPainted('Drums'), false, '✕ slides the panel away');
  assert.ok((await acts()).includes('INSTANCES:0'), 'closing the panel stops the app sending');
  // The side chain menu lists what the app sends (None, inputs, tracks) and picking one keys the slot.
  await page.evaluate(() => __dbf.prismKeys(['None', 'Input 1-2', 'Input 1', 'Input 2', 'Kick', 'Lead Vox'], 0));
  await tap('SC: None');
  await tap('Kick');
  assert.ok((await acts()).includes('KEY:4'), 'picking a track in SC keys the slot from it');
  await page.evaluate(() => __dbf.prismKeys(['None', 'Input 1-2', 'Input 1', 'Input 2', 'Kick', 'Lead Vox'], 4));
  await painted('SC: Kick');
  // The analyzer, key, band levels and spectral movement are the processor's, and keep moving on
  // their own (no sound fed to the page in between).
  const measured = await face(() => {
    const F = FACES.find(F => F.name === 'PRISM EQ');
    __dbf.state({bands: [
      {s: 0, used: 1, on: 1, sh: 0, f: 100, g: 0, q: 1, sl: 24, pl: 0, dy: 1, rg: -12, th: -30, ex: 1, sp: 1, rs: 0, dn: 50, at: 50, re: 50, tl: 1, au: 0, tf: 0, tlo: 20, thi: 20000},
      {s: 1, used: 1, on: 1, sh: 0, f: 3000, g: 0, q: 1, sl: 24, pl: 0, dy: 1, rg: -6, th: -30, ex: 0, sp: 0, rs: 0, dn: 50, at: 50, re: 50, tl: 1, au: 0, tf: 0, tlo: 20, thi: 20000}],
      phase: 0, an: 3, k: {SCALE: 100, OUTPUT: 0, PAN: 0}});
    const N = 300, flat = v => Array.from({length: N}, () => v);
    const sm = Array.from({length: N}, (_, i) => i > 40 && i < 80 ? -9 : 0);
    const out = [];
    for (const post of [-20, -40]) {
      for (let k = 0; k < 40; k++) {
        __dbf.prismLive({pre: flat(-18), post: flat(post), key: flat(-6), dm: {0: -9, 1: -4.5}, lv: {0: -6, 1: -21}, sm, ag: 0});
        calc(F);
      }
      out.push({post: F.st.post[150], pre: F.st.pre[150], lv0: F.st.lv[0], lv1: F.st.lv[1], dm1: F.st.dm[1], mv: F.st.mv[60]});
    }
    return out;
  });
  assert.ok(Math.abs(measured[0].post + 20) < .5 && Math.abs(measured[1].post + 40) < 1, 'the output analyzer follows the processor without any sound fed to the page '+JSON.stringify(measured));
  assert.ok(Math.abs(measured[1].pre + 18) < .5, 'the input analyzer is the processor\'s input');
  assert.deepEqual([measured[1].lv0, measured[1].lv1, measured[1].dm1], [-6, -21, -4.5], 'band levels and movement are the processor\'s');
  assert.ok(Math.abs(measured[1].mv + 9) < .01, 'the spectral band shows the spectral stage\'s movement');
}
module.exports = prismHUD;
