/* 阅读器引擎：分页 / 翻页 / 手势 / 划词 / Aa 面板 / 目录抽屉 */
(function (W) {
  const D = W.D, S = W.S, $ = W.$, $$ = W.$$, esc = W.esc, ic = W.ic, app = () => $('#app');
  const on = (n, f) => { W.acts[n] = f; };
  const clamp = (v, a, b) => Math.max(a, Math.min(b, v));
  const P = s => s.trim().split(/\n\s*/).map(x => x.trim()).filter(Boolean);
  const T2 = [
    { t: '第一章　雾锁平浪号', paras: P(`
江雾起时，平浪号正过秃鹫矶。
船老大胡万金在船头连拍三下巴掌，扯着嗓子喊：“各就各位，落帆，下锚——雾里不走了！”
话音未落，船尾传来一声闷响，像有什么沉重的东西倒了下去。
水老三提着灯笼赶到船尾时，看见一口棺材斜斜地抵在舱门上。棺材是下午在临江渡上的船，船钱给得很足，足到没有人多问一句里面躺着谁。
“棺材怎么会动？”他压低声音问。
“不是棺材动。”胡万金的嗓子发干，“是棺材里的人，在敲门。”
雾更浓了。灯笼的光只照得见舱板上那一小片湿漉漉的水迹——从棺材底下，一直延伸到船舷。那水迹是咸的，带着一股淤泥的腥气，像是从江底捞上来的东西留下的。
“平浪号上一共十九个人。”胡万金一个一个数过去，数到最后，脸色白得像纸。
“二十年前，也是这条船，也是这样的雾。那一次，一船的人，一个都没有回来。”
`) },
    { t: '第二章　银针验影', paras: P(`
天亮之前，雾不会散。
胡万金把人都赶到甲板上，一个一个看过去。船工九人，客商五人，连上他自己和水老三，一共十六个——可昨晚落帆的时候，他分明数过，是十七个。
“多出来的那一个呢？”他问。
没有人答话。江水拍着船帮，一下，又一下。
水老三从怀里摸出一根银针，在灯火上烧了烧，轻轻探进棺材底下那滩水迹里。针抽出来的时候，针尖是黑的。
“尸水。”他说，“死人身上才有的东西。”
“这船上没有死人。”胡万金说。
“棺材里有一个。”
两个人同时抬起头，看向那口棺材。棺盖上落了一层细细的水珠，像是谁在夜里，趴在上面喘了很久的气。
`) },
  ];
  S.r = { id: 'b1', ch: 1, page: 0, chrome: false, mode: 'cover', rt: 'paper', lastDark: 'night', ff: 'serif', fs: 19, lh: 1.85, ls: .02, mx: 24, al: 'justify', bold: false, vol: true, tap: true, ind: true, aaTab: 'font', global: false, sel: null, marks: [], bm: [], pages: [], busy: false };
  const R_DEF = JSON.parse(JSON.stringify(S.r));  // 快照：重置原型时回到这套默认排版
  const FONTS = { serif: ['思源宋体', "'Noto Serif SC','Source Han Serif SC','Songti SC','SimSun',serif"], sans: ['思源黑体', "'Noto Sans SC','Source Han Sans SC','PingFang SC','Microsoft YaHei',sans-serif"], kai: ['楷体', "'Kaiti SC','STKaiti','KaiTi','楷体',serif"], fang: ['仿宋', "'FangSong','STFangsong','仿宋',serif"], system: ['系统', "system-ui, -apple-system, 'Segoe UI', sans-serif"] };
  const RTS = { paper: ['纸白', '#FBF7EF', '#2A2520'], sepia: ['米黄', '#F3E7CD', '#3A2E22'], green: ['护眼', '#E2EBD6', '#2F3A2B'], ink: ['水墨', '#E9EAEB', '#26282B'], night: ['夜间', '#1B1917', '#B8B1A6'], black: ['纯黑', '#000', '#9A958C'] };
  const MODES = [['cover', '覆盖', 'cover'], ['slide', '平移', 'slide'], ['curl', '仿真', 'curl'], ['scroll', '滚动', 'list'], ['none', '无', 'none']];
  const R = W.R = {}; let el = null;
  const hasText = id => id === 'b1' || id === 'b2';
  const text = () => (S.r.id === 'b2' ? T2 : D.chapters)[Math.min(S.r.ch, (S.r.id === 'b2' ? T2 : D.chapters).length - 1)];
  const chCount = () => (S.r.id === 'b2' ? T2 : D.chapters).length;
  const curBook = () => D.books.find(b => b.id === S.r.id) || D.books[0];
  const W0 = 390;

  function apply() {
    const r = S.r; app().dataset.rt = r.rt;
    el.style.setProperty('--r-fs', r.fs + 'px'); el.style.setProperty('--r-lh', r.lh); el.style.setProperty('--r-ls', r.ls + 'em');
    el.style.setProperty('--r-ff', FONTS[r.ff][1]); el.style.setProperty('--r-mx', r.mx + 'px'); el.style.setProperty('--r-al', r.al); el.style.setProperty('--r-fw', r.bold ? 600 : 400);
    el.dataset.mode = r.mode; el.classList.toggle('noind', !r.ind);
  }
  function anchor() { const pg = S.r.pages[S.r.page]; return pg && pg[0] ? { p: pg[0].p, s: pg[0].s } : null; }
  function layout(keep) {
    const a = keep ? anchor() : null; const ch = text(); const meas = $('#measure', el), base = $('#rBase', el);
    meas.innerHTML = `<h2 class="r-ct">${esc(ch.t)}</h2>` + ch.paras.map((p, i) => `<p data-p="${i}">` + Array.from(p, c => `<span>${esc(c)}</span>`).join('') + '</p>').join('');
    const cs = getComputedStyle(base); const top = meas.getBoundingClientRect().top;
    const maxH = base.clientHeight - parseFloat(cs.paddingTop) - parseFloat(cs.paddingBottom) - 2;
    const lh = S.r.fs * S.r.lh; const pages = []; let cur = null, pageTop = 0, lastTop = null, slice = null, pi = -1, k = 0;
    const closeS = () => { if (slice) { cur.push(slice); slice = null; } };
    const newPage = t => { closeS(); if (cur) pages.push(cur); cur = []; pageTop = pages.length ? t : 0; };
    newPage(0);
    meas.querySelectorAll('span').forEach(sp => {
      const bcr = sp.getBoundingClientRect(), t = bcr.top - top, b = bcr.bottom - top, p = +sp.parentNode.dataset.p;
      if (p !== pi) { closeS(); pi = p; k = 0; }
      if (lastTop === null || Math.abs(t - lastTop) > lh * .5) { lastTop = t; if (b - pageTop > maxH) { newPage(t); lastTop = t; } }
      if (!slice) slice = { p, s: k, e: k };
      slice.e = ++k;
    });
    closeS(); if (cur && cur.length) pages.push(cur);
    S.r.pages = pages.length ? pages : [[]];
    if (a) { const i = pages.findIndex(pg => pg.some(sl => sl.p === a.p && a.s >= sl.s && a.s < sl.e)); S.r.page = i < 0 ? 0 : i; }
  }
  function ranges(p) {
    const out = []; S.r.marks.forEach((m, i) => { if (m.ch === S.r.ch && m.p === p && m.s >= 0) out.push({ a: m.s, b: m.s + m.q.length, cls: m.kind === 'hl' ? 'hl' : 'hl note', i }); });
    const sel = S.r.sel; if (sel && sel.p === p) out.push({ a: sel.s, b: sel.e, cls: 'sel' });
    return out.sort((x, y) => x.a - y.a);
  }
  function decor(p, s, txt) {
    const rs = ranges(p), e = s + txt.length; let out = '', pos = s;
    for (const r of rs) {
      if (r.b <= s || r.a >= e) continue; const a = Math.max(r.a, s), b = Math.min(r.b, e);
      out += esc(txt.slice(pos - s, a - s));
      out += `<span class="${r.cls}"${r.i != null ? ` data-act="r-mark" data-mi="${r.i}"` : ''}>${esc(txt.slice(a - s, b - s))}</span>`;
      if (r.i != null && r.b <= e) out += `<span class="nd" data-act="r-mark" data-mi="${r.i}">${ic('note')}</span>`;
      pos = b;
    }
    return out + esc(txt.slice(pos - s));
  }
  function bodyHTML(sl, ch) { return sl.map(x => { const para = ch.paras[x.p]; const cls = (x.s > 0 ? ' cont' : '') + (x.e < para.length ? ' cut' : ''); return `<p data-p="${x.p}" data-s="${x.s}" class="${cls.trim()}">${decor(x.p, x.s, para.slice(x.s, x.e))}</p>`; }).join(''); }
  function pageHTML(idx) {
    const ch = text(), pg = S.r.pages[idx] || []; const last = idx === S.r.pages.length - 1;
    return (idx === 0 ? `<h2 class="r-ct">${esc(ch.t)}</h2>` : '') + bodyHTML(pg, ch) + (last ? `<p class="end" data-act="r-nextch">本章完${S.r.ch < chCount() - 1 ? ' · 下一章 ' + esc((S.r.id === 'b2' ? T2 : D.chapters)[S.r.ch + 1].t) : ' · 全书完'}</p>` : '');
  }
  function fullHTML() { const ch = text(); return `<h2 class="r-ct">${esc(ch.t)}</h2>` + ch.paras.map((p, i) => `<p data-p="${i}">${decor(i, 0, p)}</p>`).join('') + (S.r.ch < chCount() - 1 ? `<p class="end" data-act="r-nextch">本章完 · 下一章</p>` : ''); }
  const pct = () => Math.round((S.r.ch + (S.r.mode === 'scroll' ? 1 : (S.r.page + 1) / S.r.pages.length)) / chCount() * 100);
  function render() {
    const b = $('#rBase', el); b.innerHTML = S.r.mode === 'scroll' ? fullHTML() : pageHTML(S.r.page); renderChrome();
  }
  function renderChrome() {
    const bm = S.r.bm.some(x => x.ch === S.r.ch);
    $$('.r-bm', el).forEach(x => x.classList.toggle('on', bm));
    $('.r-top .tt', el).innerHTML = `<b>${esc(text().t)}</b><small>《${esc(curBook().t)}》 · ${pct()}%</small>`;
    const sl = $('#rSlider', el); if (sl) { sl.max = chCount(); sl.value = S.r.ch + 1; sl.style.setProperty('--v', (S.r.ch / (chCount() - 1 || 1) * 100) + '%'); }
    const c = $('#rCh', el); if (c) c.textContent = '第 ' + (S.r.ch + 1) + ' 章';
    const pc = $('#rPct', el); if (pc) pc.textContent = pct() + '%';
    const h = $('#rHair', el); if (h) h.style.width = pct() + '%';
  }
  R.clearSel = (silent) => { const had = S.r.sel; S.r.sel = null; W.closeSelbar(); W.closePop(); if (had && !silent) render(); };
  R.go = (n, dir = 0, anim = true) => {
    if (S.r.busy) return; const N = S.r.pages.length;
    if (n < 0) { if (S.r.ch > 0) return R.chapter(S.r.ch - 1, 'last'); return W.toast('已经是第一章了'); }
    if (n >= N) { if (S.r.ch < chCount() - 1) return R.chapter(S.r.ch + 1, 'first'); return W.toast('已经是最后一章了'); }
    if (n === S.r.page) return;
    R.clearSel(); const base = $('#rBase', el), html = pageHTML(n), m = S.r.mode, dur = 380;
    if (!anim || m === 'none' || m === 'scroll') { S.r.page = n; return render(); }
    S.r.busy = true; const inc = document.createElement('div'); inc.className = 'r-page pg-in'; inc.innerHTML = html; $('.r-stage', el).appendChild(inc);
    const E = `transform ${dur}ms cubic-bezier(.3,0,0,1)`;
    if (m === 'curl' && dir >= 0) inc.classList.add('curl');
    else if (m === 'slide') { inc.style.transform = `translateX(${dir < 0 ? '-' : ''}100%)`; requestAnimationFrame(() => { inc.style.transition = E; base.style.transition = E; inc.style.transform = 'none'; base.style.transform = `translateX(${dir < 0 ? '' : '-'}100%)`; }); }
    else if (dir < 0) { inc.style.zIndex = 1; base.style.zIndex = 2; inc.classList.add('mode-cover'); requestAnimationFrame(() => { base.style.transition = E; base.style.transform = 'translateX(100%)'; }); }
    else { inc.classList.add('mode-cover'); inc.style.transform = 'translateX(100%)'; requestAnimationFrame(() => { inc.style.transition = E; inc.style.transform = 'none'; }); }
    S.r.page = n; renderChrome();
    setTimeout(() => { base.innerHTML = pageHTML(S.r.page); base.style.cssText = ''; inc.remove(); S.r.busy = false; }, dur + 40);
  };
  R.chapter = (i, pos = 'first') => {
    S.r.ch = clamp(i, 0, chCount() - 1); R.clearSel(true); layout(false); S.r.page = pos === 'last' ? S.r.pages.length - 1 : 0; render();
    $('#rBase', el).animate([{ opacity: 0, transform: 'translateY(12px)' }, { opacity: 1, transform: 'none' }], 320);
  };
  R.reset = () => { el = null; drag = null; delete S.r.lastLight; Object.assign(S.r, JSON.parse(JSON.stringify(R_DEF))); };
  R.demoSelect = () => { const ps = $$('#rBase p[data-p]'), p = ps[Math.min(2, ps.length - 1)]; if (!p) return; const r = p.getBoundingClientRect(); select(p, r.left + r.width * .5, r.top + Math.min(r.height * .18, 22)); };
  R.chrome = v => { S.r.chrome = v; el.classList.toggle('chrome', v); W.syncStatus(); W.changed(); };
  R.toggleChrome = () => R.chrome(!S.r.chrome);

  R.open = (id, ch) => {
    if (!hasText(id)) { W.toast('原型仅收录《长街灯影》《雾江渡棺》正文，先看书籍详情'); const b = D.books.find(x => x.id === id); S.book.id = id; S.book.tab = 'toc'; const e = W.pushLayer(W.bookHTML(b), '', 'book'); W.renderBookTab(e, b); S.screen = 'book'; return W.changed(); }
    if (el) return;
    const b = curBook(); S.r.id = id; S.r.ch = ch != null ? clamp(ch, 0, chCount() - 1) : (id === 'b1' ? 1 : 0);
    S.r.marks = (id === 'b1' ? D.marks : []).map(m => ({ ...m, s: (((D.chapters[m.ch] || {}).paras || [])[m.p] || '').indexOf(m.q) }));
    S.r.bm = D.bm.filter(x => id === 'b1').map(x => ({ ...x }));
    el = W.pushLayer(`<div class="r-stage"><div class="r-page measure" id="measure"></div><div class="r-page" id="rBase"></div></div>
      <div class="r-tz"><i data-act="r-prev"></i><i data-act="r-center"></i><i data-act="r-next"></i></div>
      <header class="r-top"><button class="icbtn" data-act="back" title="返回">${ic('back')}</button><div class="tt"></div><button class="icbtn r-bm" data-act="r-bm" title="书签">${ic('bookmark')}</button><button class="icbtn" data-act="r-more">${ic('more')}</button></header>
      <footer class="r-bot"><div class="r-prog"><span id="rCh"></span><input type="range" id="rSlider" min="1" max="5" value="1" data-in="r-slider"><span id="rPct"></span></div>
        <div class="r-tools"><button data-act="r-toc">${ic('toc')}<small>目录</small></button><button data-act="r-night">${ic('moon')}<small>夜间</small></button><button data-act="r-aa"><span class="aa">Aa</span><small>设置</small></button><button class="r-bm" data-act="r-bm">${ic('bookmark')}<small>书签</small></button><button class="ai" data-act="r-ai">${ic('spark')}<small>伴读</small></button></div></footer>
      <button class="r-peek" data-act="r-ai">${ic('spark')}伴读</button><div class="r-hair"><i id="rHair"></i></div>`, 'reader', 'reader', id === 'b1' ? 'up' : 'right');
    apply(); layout(false); S.r.page = S.r.id === 'b1' && ch == null ? Math.min(1, S.r.pages.length - 1) : 0; render(); nightBtn(); bindGestures(); R.chrome(false);
    S.screen = 'reader'; W.changed();
  };
  R.back = () => { if (S.r.sel || $('#pop').className.includes('open')) { R.clearSel(); return true; } if (S.r.chrome) { R.chrome(false); return true; } el = null; $('.status', app()).classList.remove('hid'); delete app().dataset.rt; return false; };

  /* 手势 */
  let drag = null;
  function caret(x, y, pEl) {
    let node = null, off = 0; const r = document.caretRangeFromPoint && document.caretRangeFromPoint(x, y);
    if (r) { node = r.startContainer; off = r.startOffset; } else if (document.caretPositionFromPoint) { const c = document.caretPositionFromPoint(x, y); node = c.offsetNode; off = c.offset; }
    if (!node || !pEl.contains(node)) return null; if (node.nodeType !== 3) { node = node.firstChild; off = 0; if (!node) return null; }
    const rg = document.createRange(); rg.selectNodeContents(pEl); rg.setEnd(node, off); return rg.toString().length;
  }
  function select(pEl, x, y) {
    R.clearSel(true); const pos = caret(x, y, pEl); if (pos == null) return;
    const pi = +pEl.dataset.p, para = text().paras[pi]; let a = +pEl.dataset.s + pos, b = a;
    const n = para.length;
    while (a > 0 && !'。！？…'.includes(para[a - 1])) a--;                 // back to the end of the previous sentence
    while (b < n && !'。！？…'.includes(para[b])) b++;                      // forward to the end of this one
    if (b < n) { b++; while (b < n && '”’」』'.includes(para[b])) b++; }     // keep the terminator and its closing quote
    while (a < b && '。”’」』'.includes(para[a])) a++;                      // a press right after a full stop selects the NEXT sentence
    if (b - a < 2) return;
    S.r.sel = { p: pi, s: a, e: b }; render();
    const sp = $('.sel', el); if (!sp) return; const r = sp.getBoundingClientRect(), ar = app().getBoundingClientRect(), k = ar.width / W0;
    const sb = $('#selbar'); sb.innerHTML = [['copy', '复制', 'copy'], ['hl', '划线', 'highlight'], ['note', '想法', 'note'], ['tr', '翻译', 'translate'], ['ai', '问 AI', 'spark'], ['edit', '改写', 'edit']].map(([v, n, i]) => `<button class="${v === 'ai' ? 'ai' : ''}" data-act="r-sel" data-v="${v}">${ic(i)}${n}</button>`).join('');
    sb.style.left = clamp((r.left + r.width / 2 - ar.left) / k, 118, 272) + 'px'; sb.style.top = Math.max(92, (r.top - ar.top) / k - 10) + 'px'; sb.classList.add('open'); W.changed();
  }
  function placePop(html, ref) {
    const r = ref.getBoundingClientRect(), ar = app().getBoundingClientRect(), k = ar.width / W0; const pop = $('#pop');
    const below = (r.top - ar.top) / k < 300; pop.className = `pop open ${below ? 'down' : 'up'}`; pop.innerHTML = html;
    pop.style.left = '195px'; pop.style.top = (below ? (r.bottom - ar.top) / k + 10 : (r.top - ar.top) / k - 10) + 'px'; W.changed();
  }
  function startDrag(dir) {
    const tn = S.r.page + dir; if (tn < 0 || tn >= S.r.pages.length || S.r.busy) return;
    const base = $('#rBase', el); const inc = document.createElement('div'); inc.className = 'r-page pg-in mode-cover'; inc.innerHTML = pageHTML(tn); $('.r-stage', el).appendChild(inc);
    inc.style.transition = 'none'; base.style.transition = 'none'; inc.style.zIndex = dir > 0 ? 3 : 1; base.style.zIndex = dir > 0 ? 2 : 3;
    drag = { dir, tn, inc, base, dx: 0 };
  }
  function moveDrag(dx) {
    const d = clamp(dx / (app().getBoundingClientRect().width / W0), -W0, W0); drag.dx = d;
    if (drag.dir > 0) { drag.inc.style.transform = `translateX(${W0 + d}px)`; drag.base.style.transform = `scale(${1 + d / W0 * .05})`; }
    else drag.base.style.transform = `translateX(${d}px)`;
  }
  function endDrag(v) {
    const { dir, tn, inc, base, dx } = drag; drag = null; const commit = Math.abs(dx) > W0 * .2 || Math.abs(v) > .45; const E = 'transform 300ms cubic-bezier(.3,0,0,1)';
    S.r.busy = true; W.suppressClick(); requestAnimationFrame(() => { inc.style.transition = E; base.style.transition = E;
      if (commit) { if (dir > 0) { inc.style.transform = 'none'; base.style.transform = 'scale(.95)'; } else base.style.transform = 'translateX(100%)'; S.r.page = tn; }
      else if (dir > 0) { inc.style.transform = `translateX(${W0}px)`; base.style.transform = 'none'; } else base.style.transform = 'none'; });
    setTimeout(() => { base.innerHTML = pageHTML(S.r.page); base.style.cssText = ''; inc.remove(); S.r.busy = false; render(); }, 320);
  }
  function bindGestures() {
    const stage = $('.r-stage', el); let down = null, lp = null;
    stage.addEventListener('pointerdown', e => {
      if (e.button !== 0) return; down = { x: e.clientX, y: e.clientY, t: performance.now() };
      const p = e.target.closest('p[data-p]'); if (p && !e.target.closest('[data-act]')) lp = setTimeout(() => { lp = null; W.suppressClick(); select(p, e.clientX, e.clientY); }, 470);
    });
    stage.addEventListener('pointermove', e => {
      if (!down) return; const dx = e.clientX - down.x, dy = e.clientY - down.y;
      if (lp && Math.hypot(dx, dy) > 10) { clearTimeout(lp); lp = null; }
      if (S.r.mode === 'none' || S.r.mode === 'scroll') return;
      if (!drag && !lp && Math.abs(dx) > 14 && Math.abs(dx) > Math.abs(dy) * 1.5 && Math.abs(dy) < 70) { try { stage.setPointerCapture(e.pointerId); } catch (_) {} startDrag(dx > 0 ? -1 : 1); }
      if (drag) moveDrag(dx);
    });
    const up = e => {
      if (lp) { clearTimeout(lp); lp = null; }
      if (drag) { endDrag((e.clientX - down.x) / Math.max(1, performance.now() - down.t)); down = null; return; }
      const d = down; down = null; if (!d) return;
      if (Math.hypot(e.clientX - d.x, e.clientY - d.y) > 10 || performance.now() - d.t > 600) return;  // a drag or a long press, not a tap
      if (e.target.closest('[data-act], .sel, button, a')) return;                                           // a real control: let its own click through
      const sr = stage.getBoundingClientRect(), fx = (e.clientX - sr.left) / Math.max(1, sr.width);
      const act = S.r.mode === 'scroll' ? 'r-center' : fx < .3 ? 'r-prev' : fx > .7 ? 'r-next' : 'r-center';
      const z = $('.r-tz [data-act="' + act + '"]', el); if (z) z.click();
    };
    stage.addEventListener('pointerup', up); stage.addEventListener('pointercancel', up);
    stage.addEventListener('scroll', () => { if (S.r.mode === 'scroll') { const h = $('#rHair', el); if (h) h.style.width = (stage.scrollTop / Math.max(1, stage.scrollHeight - stage.clientHeight) * 100) + '%'; } }, true);
  }
  on('r-prev', () => { if (S.r.sel) return R.clearSel(); R.go(S.r.page - 1, -1); });
  on('r-next', () => { if (S.r.sel) return R.clearSel(); R.go(S.r.page + 1, 1); });
  on('r-center', () => { if (S.r.sel) return R.clearSel(); R.toggleChrome(); });
  on('r-nextch', () => R.chapter(S.r.ch + 1));
  on('r-slider', (d, e) => { const v = +e.target.value - 1; if (v !== S.r.ch) R.chapter(v); });
  on('r-night', () => { const dark = ['night', 'black'].includes(S.r.rt); if (dark) S.r.rt = S.r.lastLight || 'paper'; else { S.r.lastLight = S.r.rt; S.r.rt = S.r.lastDark || 'night'; } apply(); render(); nightBtn(); });
  function nightBtn() { const b = $('[data-act="r-night"]', el); const dark = ['night', 'black'].includes(S.r.rt); b.innerHTML = `${ic(dark ? 'sun' : 'moon')}<small>${dark ? '日间' : '夜间'}</small>`; }
  on('r-ai', () => { R.clearSel(true); W.ai.open({ ctx: 'reader', size: 'half' }); });
  on('r-bm', () => { const i = S.r.bm.findIndex(x => x.ch === S.r.ch); if (i >= 0) { S.r.bm.splice(i, 1); W.toast('已移除书签'); } else { S.r.bm.push({ ch: S.r.ch }); W.toast('已加入书签'); } render(); });
  on('r-more', () => W.openMenu(`<div class="mp"><div><div class="t">${esc(text().t)}</div><div class="d">${esc(curBook().t)} · 本章操作</div></div></div>${[['refresh', '刷新章节'], ['history', '版本历史'], ['camera', '创建快照'], ['edit', '编辑模式'], ['branch', '本章番外'], ['download', '导出本章']].map(([i, t]) => `<button class="mi" data-act="stub" data-v="${t}">${ic(i === 'camera' ? 'image' : i)}${t}</button>`).join('')}`));

  /* 划词动作 */
  on('r-sel', (d, e) => {
    const sel = S.r.sel; if (!sel) return; const txt = text().paras[sel.p].slice(sel.s, sel.e); const ref = $('.sel', el);
    const add = (kind, note) => { S.r.marks.push({ ch: S.r.ch, p: sel.p, s: sel.s, q: txt, kind, note: note || '' }); R.clearSel(true); render(); };
    if (d.v === 'copy') { try { navigator.clipboard && navigator.clipboard.writeText(txt); } catch (_) {} R.clearSel(); W.toast('已复制到剪贴板'); }
    else if (d.v === 'hl') { add('hl'); W.toast('已划线'); }
    else if (d.v === 'edit') { add('ai', '已标记：交给 AI 按批注重写这一段。'); W.toast('已加入本章批注 · 点「伴读」查看'); }
    else if (d.v === 'note') placePop(`<div class="pk">${ic('note')}写想法</div><textarea id="noteTx" placeholder="这一段让你想到了什么…"></textarea><div class="pa"><button class="p2" data-act="pop-close">取消</button><button class="p1" data-act="pop-note">保存</button></div>`, ref);
    else if (d.v === 'tr') placePop(`<div class="pk">${ic('translate')}翻译 · 英文</div><div class="pt">${esc(txt)}</div><div class="pq">The lantern's light shrank to a small halo, falling on the three of them—and none of them said another word.</div><div class="pa"><button class="p2" data-act="pop-close">关闭</button><button class="p1" data-act="pop-copy">复制译文</button></div>`, ref);
    else if (d.v === 'ai') { R.clearSel(true); W.ai.open({ ctx: 'reader', size: 'half', quote: txt }); }
  });
  on('pop-close', () => { R.clearSel(); });
  on('pop-note', () => { const sel = S.r.sel; const v = $('#noteTx').value.trim() || '（未填写内容）'; if (sel) S.r.marks.push({ ch: S.r.ch, p: sel.p, s: sel.s, q: text().paras[sel.p].slice(sel.s, sel.e), kind: 'note', note: v }); R.clearSel(true); render(); W.toast('想法已保存'); });
  on('pop-copy', () => { W.toast('译文已复制'); });
  on('r-mark', (d, e) => { e.stopPropagation(); const m = S.r.marks[+d.mi]; if (!m) return; const ref = e.target.closest('.hl, .nd');
    placePop(`<div class="pk">${ic(m.kind === 'ai' ? 'spark' : m.kind === 'note' ? 'note' : 'highlight')}${m.kind === 'ai' ? 'AI 批注' : m.kind === 'note' ? '我的想法' : '划线'}</div><div class="pq">“${esc(m.q)}”</div>${m.note ? `<div class="pt">${esc(m.note)}</div>` : ''}<div class="pa"><button class="p2" data-act="pop-del" data-mi="${d.mi}">删除</button>${m.kind !== 'ai' ? `<button class="p1" data-act="pop-ai" data-q="${esc(m.q)}">问 AI</button>` : '<button class="p1" data-act="stub" data-v="按批注重写">按批注重写</button>'}</div>`, ref); });
  on('pop-del', d => { S.r.marks.splice(+d.mi, 1); R.clearSel(true); render(); W.toast('已删除'); });
  on('pop-ai', d => { R.clearSel(true); W.ai.open({ ctx: 'reader', size: 'half', quote: d.q }); });

  /* 目录抽屉 */
  function drawerHTML() {
    const t = S.r.tocTab, n = chCount(); const rows = Array.from({ length: n }, (_, i) => { const cur = i === S.r.ch; const mk = S.r.marks.filter(m => m.ch === i).length; const bm = S.r.bm.some(x => x.ch === i);
      return `<div class="chrow ${i < S.r.ch ? 'read' : ''} ${cur ? 'cur' : ''}" data-act="r-goto" data-v="${i}"><span class="n">${String(i + 1).padStart(2, '0')}</span><span class="t">${esc((S.r.id === 'b2' ? T2 : D.chapters)[i].t)}</span><span class="st">${bm ? ic('bookmark') : ''}${mk ? ic('note') + ' ' + mk : ''}</span></div>`; }).join('');
    const notes = [...S.r.bm.map((b, i) => ({ k: 'bm', ch: b.ch, i })), ...S.r.marks.map((m, i) => ({ k: 'mk', i, ch: m.ch, p: m.p, q: m.q, note: m.note, kind: m.kind })).filter(x => S.r.marks[x.i].s >= 0)].sort((a, b) => a.ch - b.ch || (a.p || 0) - (b.p || 0));
    const noteRows = notes.map((x, i) => `<div class="hn" data-act="r-goto-mark" data-v="${x.k}:${i}">${x.k === 'bm' ? `<div class="q">${esc((S.r.id === 'b2' ? T2 : D.chapters)[x.ch].t)}</div>` : `<div class="q">${esc(x.q)}</div>${x.note ? `<div class="n">${esc(x.note)}</div>` : ''}`}<div class="m">${ic(x.k === 'bm' ? 'bookmark' : x.kind === 'ai' ? 'spark' : 'highlight')} 第 ${x.ch + 1} 章</div></div>`).join('');
    return `<div class="dh"><div class="hd">${W.cover(curBook())}<div><div style="font:600 17px/1.3 var(--serif)">${esc(curBook().t)}</div><div class="mt" style="margin-top:2px">${esc(curBook().a)} · ${pct()}%</div></div></div></div>
      <div class="tabs2"><button class="${t === 'toc' ? 'on' : ''}" data-act="r-toc-tab" data-v="toc">目录<small style="font-size:11px;color:var(--a-ink-3)">${n}</small></button><button class="${t === 'notes' ? 'on' : ''}" data-act="r-toc-tab" data-v="notes">书签 · 笔记<small style="font-size:11px;color:var(--a-ink-3)">${notes.length}</small></button></div>
      <div class="dl">${t === 'toc' ? rows : noteRows || '<div class="empty" style="padding-top:50px"><div class="g">' + ic('bookmark') + '</div><h3>还没有书签和笔记</h3><p>长按正文可以划线、写想法；顶栏可以加书签。</p></div>'}</div>`;
  }
  on('r-toc', () => { S.r.tocTab = 'toc'; W.openDrawer(drawerHTML()); });
  on('r-toc-tab', d => { S.r.tocTab = d.v; W.openDrawer(drawerHTML()); });
  on('r-goto', d => { W.closeDrawer(); R.chapter(+d.v); });
  on('r-goto-mark', d => { const [k, i] = d.v.split(':'); const x = k === 'bm' ? S.r.bm[+i] : S.r.marks[+i]; W.closeDrawer(); R.chapter(x.ch); if (k === 'mk' && x.p != null) { const pi = S.r.pages.findIndex(pg => pg.some(sl => sl.p === x.p && x.s >= sl.s && x.s < sl.e)); if (pi >= 0) { S.r.page = pi; render(); } } });

  /* Aa 面板 */
  const seg = (act, items, cur) => `<div class="seg3">${items.map(([v, n, s]) => `<button class="${String(cur) === String(v) ? 'on' : ''}" data-act="${act}" data-v="${v}">${n}${s ? `<small>${s}</small>` : ''}</button>`).join('')}</div>`;
  const row = (t, sub, act, on) => `<div class="row"><span>${t}${sub ? `<small>${sub}</small>` : ''}</span><button class="sw2 ${on ? 'on' : ''}" data-act="${act}"></button></div>`;
  function aaHTML() {
    const r = S.r, t = r.aaTab, f = FONTS[r.ff];
    const prev = `font-family:${f[1]};font-size:${Math.min(r.fs, 18)}px;line-height:${r.lh};letter-spacing:${r.ls}em;font-weight:${r.bold ? 600 : 400};text-indent:${r.ind ? '2em' : '0'};text-align:${r.al}`;
    let body = '';
    if (t === 'font') body = `<div class="lb">实时预览</div><div class="prev" style="${prev}">暮色四合时，长街渡口只剩下最后一盏灯笼还亮着。摆渡的老周蹲在船头抽烟，烟锅里的火星一明一灭。</div>
      <div class="lb">字号<b>${r.fs}</b></div><div class="step"><button class="bminus" data-act="r-size" data-v="-1">−</button><div class="v">${r.fs}</div><button class="bplus" data-act="r-size" data-v="1">＋</button></div>
      <div class="lb">字体</div><div class="fonts">${Object.entries(FONTS).map(([k, [n, ff]]) => `<button class="${r.ff === k ? 'on' : ''}" data-act="r-font" data-v="${k}"><b style="font-family:${ff}">永</b><small>${n}</small></button>`).join('')}</div>
      <div class="lb">行距</div>${seg('r-lh', [[1.6, '紧凑', '1.60'], [1.85, '标准', '1.85'], [2.2, '宽松', '2.20']], r.lh)}
      <div class="lb">字距</div>${seg('r-ls', [[0, '紧', '0'], [.02, '标准', '0.02'], [.06, '宽', '0.06']], r.ls)}<div style="height:4px"></div>${row('加粗', '笔画更重，适合远距离阅读', 'r-bold', r.bold)}`;
    else if (t === 'layout') body = `<div class="lb">背景</div><div class="sws">${Object.entries(RTS).map(([k, [n, bg, fg]]) => `<button class="${r.rt === k ? 'on' : ''}" data-act="r-rt" data-v="${k}" data-n="${n}" style="background:${bg};color:${fg}"><span>灯</span></button>`).join('')}</div>
      <div class="lb">页边距</div>${seg('r-mx', [[16, '窄'], [24, '标准'], [34, '宽']], r.mx)}
      <div class="lb">对齐</div>${seg('r-al', [['justify', '两端对齐'], ['left', '左对齐']], r.al)}<div style="height:6px"></div>${row('首行缩进', '每段开头空两格', 'r-ind', r.ind)}${row('跟随系统切换日夜', '18:00 后自动切到夜间背景', 'r-auto', false)}`;
    else body = `<div class="lb">翻页方式</div><div class="modes">${MODES.map(([k, n, i]) => `<button class="${r.mode === k ? 'on' : ''}" data-act="r-mode" data-v="${k}">${ic(i)}${n}${k === 'curl' ? '<i>原生</i>' : ''}</button>`).join('')}</div>
      <div class="lb">点击翻页区</div><div class="tzprev"><i>上一页</i><i>呼出菜单</i><i>下一页</i></div>
      <div class="lb" style="margin-top:16px">手势与按键</div>${row('音量键翻页', '上 = 上一页，下 = 下一页', 'r-vol', r.vol)}${row('滑动翻页', '左右滑动切换页面', 'r-swipe', true)}`;
    return `<div class="sheet-h"><div><div class="t">阅读设置</div><div class="sub">${r.global ? '默认设置 · 新书沿用' : '仅这本书 · 即改即生效'}</div></div><button class="x" data-act="sheet-close">${ic('x')}</button></div>
      <div class="tabs3">${[['font', '字体'], ['layout', '版式'], ['flip', '翻页']].map(([k, n]) => `<button class="${t === k ? 'on' : ''}" data-act="r-aa-tab" data-v="${k}">${n}</button>`).join('')}</div>
      <div class="aa">${body}</div><div class="aa-foot"><button class="f2" data-act="r-aa-reset">恢复默认</button><button class="f1" data-act="r-aa-default">设为默认</button></div>`;
  }
  const relayout = () => { apply(); layout(true); render(); };
  R.openAa = global => { S.r.global = !!global; W.openSheet(aaHTML(), 'aasheet'); };
  on('r-aa', () => { R.clearSel(true); R.openAa(false); });
  on('r-aa-tab', d => { S.r.aaTab = d.v; W.openSheet(aaHTML(), 'aasheet'); });
  on('r-size', d => { S.r.fs = clamp(S.r.fs + +d.v, 13, 30); if (el) relayout(); W.openSheet(aaHTML(), 'aasheet'); });
  on('r-font', d => { S.r.ff = d.v; if (el) relayout(); W.openSheet(aaHTML(), 'aasheet'); });
  on('r-lh', d => { S.r.lh = +d.v; if (el) relayout(); W.openSheet(aaHTML(), 'aasheet'); });
  on('r-ls', d => { S.r.ls = +d.v; if (el) relayout(); W.openSheet(aaHTML(), 'aasheet'); });
  on('r-bold', () => { S.r.bold = !S.r.bold; if (el) relayout(); W.openSheet(aaHTML(), 'aasheet'); });
  on('r-rt', d => { S.r.rt = d.v; if (!['night', 'black'].includes(d.v)) S.r.lastLight = d.v; else S.r.lastDark = d.v; if (el) { apply(); render(); nightBtn(); } W.openSheet(aaHTML(), 'aasheet'); });
  on('r-mx', d => { S.r.mx = +d.v; if (el) relayout(); W.openSheet(aaHTML(), 'aasheet'); });
  on('r-al', d => { S.r.al = d.v; if (el) relayout(); W.openSheet(aaHTML(), 'aasheet'); });
  on('r-ind', () => { S.r.ind = !S.r.ind; if (el) relayout(); W.openSheet(aaHTML(), 'aasheet'); });
  on('r-mode', d => { S.r.mode = d.v; if (el) { apply(); layout(true); S.r.page = 0; render(); } W.openSheet(aaHTML(), 'aasheet'); });
  on('r-vol', () => { S.r.vol = !S.r.vol; W.openSheet(aaHTML(), 'aasheet'); });
  on('r-auto', () => W.toast('跟随系统切换日夜：开启后按时间自动换背景'));
  on('r-swipe', () => W.toast('滑动翻页默认开启'));
  on('r-aa-reset', () => { Object.assign(S.r, { ff: 'serif', fs: 19, lh: 1.85, ls: .02, mx: 24, al: 'justify', bold: false, ind: true, mode: 'cover', rt: 'paper' }); if (el) { relayout(); nightBtn(); } W.openSheet(aaHTML(), 'aasheet'); W.toast('已恢复默认'); });
  on('r-aa-default', () => { W.closeSheet(); W.toast('已设为默认 · 新书沿用这套设置'); });

})(window.WR);
