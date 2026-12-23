/* 原型核心：状态 / 路由 / 书架 / 作品页 / 找书 / 文字游戏 / 我的 / AI 伴读 */
(function (W) {
  const D = W.D;
  const $ = (s, r = document) => r.querySelector(s);
  const $$ = (s, r = document) => Array.from(r.querySelectorAll(s));
  const esc = s => String(s ?? '').replace(/[&<>"]/g, c => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;' }[c]));
  const ic = (n, c = '') => `<svg class="${c}" viewBox="0 0 24 24" aria-hidden="true"><use href="#i-${n}"/></svg>`;
  Object.assign(W, { $, $$, esc, ic });

  const S = W.S = {
    tab: 'shelf', layers: [], dark: false, mode: 'light',
    shelf: { filter: 'all', view: 'grid', q: '', searching: false, sort: 'recent' },
    book: { id: 'b1', tab: 'toc', rev: false },
    game: { id: 'g1', step: 0, picks: [] },
    prov: { id: 'p1', preset: 'OpenCode Go', eye: false, tested: false, model: 'glm-5.3', fetched: false },
    ai: { open: false, size: 'half', msgs: [], stream: null, quote: null, ctx: 'reader' },
    screen: 'shelf',
  };
  W.acts = {};
  const on = (n, f) => { W.acts[n] = f; };
  const app = () => $('#app');
  const book = id => D.books.find(b => b.id === id) || D.books[0];

  /* ---------- 通用 ---------- */
  W.cover = (b, extra = '') => `<div class="cover ${extra}" style="--cA:${b.c[0]};--cB:${b.c[1]};--gx:${b.gx || '72%'};--gy:${b.gy || '28%'}">${b.up ? `<span class="bq ${b.up >= 10 ? 'up' : ''}">更新 ${b.up}</span>` : ''}<span class="ttl">${esc(b.t)}</span><span class="au">${esc(b.a)}</span>${b.origin === '原创' ? '<span class="seal">原</span>' : ''}</div>`;

  let toastT;
  W.toast = html => {
    const t = $('#toast'); t.innerHTML = `${ic('spark')}<span>${html}</span>`; t.classList.add('on');
    clearTimeout(toastT); toastT = setTimeout(() => t.classList.remove('on'), 2100);
  };
  let suppressClick = 0; W.suppressClick = () => { suppressClick = Date.now(); };
  const sheetOn = () => $('#sheet').classList.contains('on'), drawerOn = () => $('#drawer').classList.contains('on'), menuOn = () => $('#menu').classList.contains('open');
  W.syncMask = () => { const m = $('#mask'); const aiMask = S.ai.open && S.ai.ctx !== 'reader'; m.classList.toggle('lite', aiMask && !sheetOn() && !drawerOn()); m.classList.toggle('on', sheetOn() || drawerOn() || menuOn() || aiMask); };
  W.syncStatus = () => { const st = $('.status', app()); if (!st) return; const immersive = S.layers.includes('reader') && S.r && !S.r.chrome; st.classList.toggle('hid', immersive && !(S.ai.open && S.ai.size === 'full')); };
  W.openSheet = (html, cls = '') => { const s = $('#sheet'); const was = sheetOn(); s.className = `sheet ${cls}`; s.innerHTML = `<div class="grip"></div>${html}`; if (was) s.classList.add('on'); else requestAnimationFrame(() => requestAnimationFrame(() => { s.classList.add('on'); W.changed(); })); W.syncMask(); };
  W.closeSheet = () => { const s = $('#sheet'); s.classList.remove('on'); W.syncMask(); W.changed(); setTimeout(() => { if (!s.classList.contains('on')) { s.className = 'sheet'; s.innerHTML = ''; } }, 400); };
  W.openDrawer = html => { const d = $('#drawer'); d.innerHTML = html; requestAnimationFrame(() => requestAnimationFrame(() => { d.classList.add('on'); W.changed(); })); W.syncMask(); };
  W.closeDrawer = () => { const d = $('#drawer'); d.classList.remove('on'); W.syncMask(); W.changed(); };
  W.openMenu = html => { const m = $('#menu'); m.innerHTML = html; m.classList.add('open'); W.syncMask(); W.changed(); };
  W.closeMenu = () => { const m = $('#menu'); m.classList.remove('open'); m.innerHTML = ''; W.syncMask(); W.changed(); };
  W.closePop = () => { const p = $('#pop'); p.className = 'pop'; p.innerHTML = ''; W.changed(); };
  W.closeSelbar = () => { const sb = $('#selbar'); sb.classList.remove('open'); sb.innerHTML = ''; };

  W.pushLayer = (html, cls, key, dir = 'right') => {
    const a = app(); const top = a.querySelector('.layer.in:not(.out)');
    const el = document.createElement('div'); el.className = `layer ${cls} ${dir === 'up' ? 'up' : ''}`; el.dataset.key = key; el.innerHTML = html;
    a.appendChild(el); S.layers.push(key);
    requestAnimationFrame(() => requestAnimationFrame(() => { el.classList.add('in'); if (top && dir !== 'up') top.classList.add('under'); }));
    $('.tabbar', a).classList.add('hid'); W.closePop(); W.closeMenu();
    return el;
  };
  W.popLayer = () => {
    const a = app(); const el = a.querySelector('.layer.in:not(.out)'); if (!el) return;
    el.classList.add('out'); el.classList.remove('in'); S.layers.pop();
    const under = a.querySelector('.layer.under'); if (under) under.classList.remove('under');
    setTimeout(() => { el.remove(); if (el.dataset.key === 'reader') delete a.dataset.rt; if (!a.querySelector('.layer')) { $('.tabbar', a).classList.remove('hid'); $('.status', a).classList.remove('hid'); a.style.removeProperty('--r-ink'); } }, 400);
  };
  W.setTab = name => { S.tab = name; S.screen = name; $$('[data-s]', app()).forEach(s => s.classList.toggle('on', s.dataset.s === name)); $$('.tabbar .tab', app()).forEach(t => t.classList.toggle('on', t.dataset.tab === name)); W.changed(); };
  W.changed = () => { W.onScreen && W.onScreen(); };
  W.dark = v => { S.dark = v; app().classList.toggle('dark', v); W.docTheme && W.docTheme(v); };

  /* ---------- 书架 ---------- */
  const FILTERS = [['all', '全部'], ['orig', '原创'], ['reading', '在读'], ['updated', '有更新'], ['done', '读完'], ['site', '站点']];
  const inFilter = (b, f) => ({ orig: b.origin === '原创', site: b.origin !== '原创', reading: b.p > 0 && b.p < 100, updated: b.up > 0, done: b.p >= 100 }[f] ?? true);
  const bookList = () => { const st = S.shelf, q = st.q.trim().toLowerCase(); let l = D.books.filter(b => inFilter(b, st.filter)); if (q) l = l.filter(b => (b.t + b.a).toLowerCase().includes(q)); if (st.sort === 'title') l = [...l].sort((a, b) => a.t.localeCompare(b.t, 'zh')); return l; };
  const posOf = b => b.p >= 100 ? '已读完' : b.p > 0 ? `读到 第 ${b.chRead} 章 · ${b.p}%` : '未开始';
  function renderShelf() {
    const sc = $('[data-s="shelf"]', app()), st = S.shelf, list = bookList();
    const hero = !st.q && st.filter === 'all' ? book(D.lastRead) : null;
    const nRead = D.books.filter(b => b.p > 0 && b.p < 100).length, nOrig = D.books.filter(b => b.origin === '原创').length;
    const card = b => `<div class="bk" data-act="read" data-id="${b.id}" data-lp="book-menu">${W.cover(b)}<div class="bk-t">${esc(b.t)}</div><div class="bk-a">${esc(b.a)}</div><div class="bk-p"><i style="width:${b.p}%"></i></div></div>`;
    const row = b => `<div class="bkrow" data-act="read" data-id="${b.id}" data-lp="book-menu">${W.cover(b)}<div><div class="rt">${esc(b.t)}</div><div class="ra">${esc(b.a)} · ${esc(b.origin)}</div><div class="rp"><i><b style="width:${b.p}%"></b></i><span>${posOf(b)}</span></div></div><span class="icbtn sm" data-act="book" data-id="${b.id}">${ic('more')}</span></div>`;
    sc.innerHTML = `
      <header class="pghead"><div><h1>书架</h1><p class="sub">${D.books.length} 本 · 在读 ${nRead} · 原创 ${nOrig}</p></div>
        <div class="acts"><div class="vb">${[['grid', 'grid'], ['list', 'list']].map(([v, i]) => `<button data-act="shelf-view" data-v="${v}" class="${st.view === v ? 'on' : ''}" title="${v === 'grid' ? '网格' : '列表'}">${ic(i)}</button>`).join('')}</div>
        <button class="icbtn" data-act="shelf-search" title="搜索">${ic('search')}</button>
        <button class="pillbtn ai" data-act="ai-open" data-ctx="shelf">${ic('spark')}伴读</button></div></header>
      <div class="searchbar"><div class="sfield">${ic('search')}<input id="shelfq" data-in="shelf-q" placeholder="搜索书名或作者" value="${esc(st.q)}"></div><button class="scancel" data-act="shelf-search-cancel">取消</button></div>
      <div class="scroll">
        ${hero ? `<div class="hero-card" data-act="read" data-id="${hero.id}">
          <div class="hc-cover">${W.cover(hero)}</div>
          <div class="hc-k"><i></i>正在读 · 第 ${hero.chRead} 章 ${esc(D.chapters[hero.chRead - 1] ? D.chapters[hero.chRead - 1].t.replace('第' + hero.chRead + '章　', '') : '')}</div>
          <div class="hc-t">${esc(hero.t)}</div>
          <div class="hc-q">“${esc(hero.lastLine || '')}”</div>
          <div class="hc-bar"><i style="width:${hero.p}%"></i></div>
          <div class="hc-meta"><span>${hero.p}%</span><span>${hero.left || ''}</span></div>
          <div class="hc-acts"><button class="btn-fill btn-sm2" data-act="read" data-id="${hero.id}">继续阅读</button><button class="btn-line2 btn-sm2" data-act="book" data-id="${hero.id}">书籍详情</button></div>
        </div>` : '<div style="height:14px"></div>'}
        <div class="chips">${FILTERS.map(([k, n]) => `<button class="chip ${st.filter === k ? 'on' : ''}" data-act="shelf-filter" data-v="${k}">${n}<small>${D.books.filter(b => inFilter(b, k)).length}</small></button>`).join('')}<button class="chip tool" data-act="shelf-sort">${ic('swap')} ${st.sort === 'recent' ? '最近阅读' : '书名'}</button></div>
        ${list.length ? (st.view === 'grid' ? `<div class="shelf-grid">${list.map(card).join('')}</div>` : `<div class="shelf-list">${list.map(row).join('')}</div>`) : `<div class="empty"><div class="g">${ic('book')}</div><h3>${st.q ? '没有找到「' + esc(st.q) + '」' : '这里还没有书'}</h3><p>${st.q ? '换个关键词，或去站点找找。' : '去站点找一本书，或者让 AI 替你写一本。'}</p><div class="ea"><button class="btn-fill btn-sm2" data-act="tab" data-v="find">去找书</button><button class="btn-amber btn-sm2" data-act="ai-open" data-ctx="shelf">${ic('spark')}用 AI 写一本</button></div></div>`}
      </div>`;
    sc.classList.toggle('searching', st.searching);
  }
  on('tab', d => { W.closeMenu(); W.closeSheet(); S.shelf.searching = false; renderShelf(); W.setTab(d.v); });
  on('shelf-filter', d => { S.shelf.filter = d.v; renderShelf(); });
  on('shelf-view', d => { S.shelf.view = d.v; renderShelf(); });
  on('shelf-sort', () => { S.shelf.sort = S.shelf.sort === 'recent' ? 'title' : 'recent'; renderShelf(); W.toast(S.shelf.sort === 'title' ? '按书名排序' : '按最近阅读排序'); });
  on('shelf-search', () => { S.shelf.searching = true; renderShelf(); setTimeout(() => $('#shelfq') && $('#shelfq').focus(), 30); });
  on('shelf-search-cancel', () => { S.shelf.searching = false; S.shelf.q = ''; renderShelf(); });
  on('shelf-q', (d, e) => { S.shelf.q = e.target.value; renderShelf(); const i = $('#shelfq'); if (i) { i.focus(); i.setSelectionRange(i.value.length, i.value.length); } });
  on('book-menu', d => {
    const b = book(d.id); W.closePop();
    W.openMenu(`<div class="mp">${W.cover(b)}<div><div class="t">《${esc(b.t)}》</div><div class="d">${esc(b.a)} · ${posOf(b)}</div></div></div>
      <button class="mi" data-act="read" data-id="${b.id}">${ic('play')}继续阅读</button>
      <button class="mi" data-act="book" data-id="${b.id}">${ic('book')}书籍详情 · 目录 · 人物</button>
      <button class="mi ai" data-act="ai-open" data-ctx="shelf">${ic('spark')}让 AI 伴读这本书</button>
      <div class="sep"></div>
      <button class="mi" data-act="stub" data-v="更新目录">${ic('refresh')}更新目录</button>
      <button class="mi" data-act="stub" data-v="缓存管理">${ic('download')}缓存管理<small></small></button>
      <button class="mi" data-act="stub" data-v="设置封面">${ic('image')}设置封面</button>
      <button class="mi danger" data-act="book-remove" data-id="${b.id}">${ic('trash')}移出书架</button>`);
  });
  on('book-remove', d => { const b = book(d.id); W.openMenu(`<div class="confirm"><b>把《${esc(b.t)}》移出书架？</b><br>已缓存的章节、书签和人物卡都会保留一年，在「我的 · 不在书架的书」里可以随时找回。</div><div class="pa"><button class="p2" data-act="menu-close">先不移</button><button class="p1" data-act="book-remove-2" data-id="${b.id}">移出书架</button></div>`); });
  on('book-remove-2', d => { D.books = W.D.books = D.books.filter(b => b.id !== d.id); W.closeMenu(); renderShelf(); W.toast('已移出书架，一年内可在「我的」里找回'); });
  on('menu-close', () => W.closeMenu());
  on('stub', d => { W.closeMenu(); W.toast(d.v ? `「${d.v}」：沿用现有页面，套用新设计系统` : '原型演示'); });

  /* ---------- 作品页 ---------- */
  const BT = [['toc', '目录'], ['people', '人物'], ['lore', '设定'], ['side', '番外'], ['play', '互动']];
  const chTitle = i => ['夜航', '旧码头', '灯影', '雾中人', '断线', '归途', '枯苇', '寒潭', '渡口', '无名客'][(i * 7 + 3) % 10];
  function bookHTML(b) {
    return `<header class="navhead"><button class="icbtn" data-act="back">${ic('back')}</button><div class="nt"></div><button class="icbtn" data-act="book-more" data-id="${b.id}">${ic('more')}</button></header>
      <div class="scroll"><div class="bp-hero">${W.cover(b)}<div><h2>${esc(b.t)}</h2><p class="au">${esc(b.a)} <span class="tag ${b.origin === '原创' ? '' : 'g'}">${b.origin === '原创' ? '原创' : esc(b.origin)}</span></p>
        <p class="mt">${b.n} 章 · ${posOf(b)}${b.origin !== '原创' && b.up ? ' · 更新 ' + b.up + ' 章' : ''}</p><div class="bp-prog"><i style="--p:${b.p}%"></i></div></div></div>
      <div class="bp-acts"><button class="btn-fill" data-act="read" data-id="${b.id}">${b.p >= 100 ? '重读开头' : b.p > 0 ? '继续阅读 · 第 ' + b.chRead + ' 章' : '开始阅读'}</button><button class="btn-amber" data-act="ai-open" data-ctx="book">${ic('spark')}AI 创作</button></div>
      <div class="segp">${BT.map(([k, n]) => `<button data-act="book-tab" data-v="${k}" class="${S.book.tab === k ? 'on' : ''}">${n}${k === 'toc' ? `<small>${b.n}</small>` : k === 'side' && b.origin === '原创' ? '<small>2</small>' : ''}</button>`).join('')}</div>
      <div class="bp-body"></div></div>`;
  }
  const isMain = b => b.id === 'b1';
  function renderBookTab(el, b) {
    const box = $('.bp-body', el); const t = S.book.tab; $$('.segp button', el).forEach(x => x.classList.toggle('on', x.dataset.v === t));
    if (t === 'toc') {
      const n = isMain(b) ? D.chapters.length : Math.min(b.n, 30);
      let rows = ''; for (let i = 0; i < n; i++) { const j = S.book.rev ? n - 1 - i : i; const cur = j === b.chRead - 1 && b.p < 100; const notes = isMain(b) ? D.marks.filter(m => m.ch === j).length : 0; const read = j < b.chRead;
        rows += `<div class="chrow ${read ? 'read' : ''} ${cur ? 'cur' : ''}" data-act="chapter" data-i="${j}" data-id="${b.id}"><span class="n">${String(j + 1).padStart(2, '0')}</span><span class="t">${isMain(b) ? esc(D.chapters[j].t) : '第' + (j + 1) + '章　' + chTitle(j)}</span><span class="st">${cur ? '<span class="dot"></span>在读' : read ? ic('check') : ''}${notes ? ic('note') + ' ' + notes : ''}</span><button class="more" data-act="ch-more" data-i="${j}">${ic('more')}</button></div>`; }
      box.innerHTML = `<div class="bp-tools"><span>${b.p > 0 && b.p < 100 ? '读到 第 ' + b.chRead + ' 章' : ''}</span><span><button data-act="book-rev">${ic('swap')}${S.book.rev ? '正序' : '倒序'}</button><button data-act="stub" data-v="搜索章节内容">${ic('search')}搜索</button><button data-act="stub" data-v="刷新目录 / 缓存全部">${ic('refresh')}刷新</button></span></div>${rows}${!isMain(b) && b.n > 30 ? `<div style="padding:16px;text-align:center;font-size:12px;color:var(--a-ink-3)">仅展示前 30 章，共 ${b.n} 章</div>` : ''}`;
    } else if (t === 'people') {
      box.innerHTML = isMain(b) ? `<div class="chars">${D.chars.map(c => `<div class="char" data-act="stub" data-v="人物详情 · ${esc(c.n)}"><div class="av" style="--cA:${c.c[0]};--cB:${c.c[1]}"><b>${esc(c.n[0])}</b></div><div class="in"><div class="nm">${esc(c.n)}<i>${c.g}</i></div><div class="mt">${esc(c.meta)}</div><div class="al">${c.al.map(a => `<span>${esc(a)}</span>`).join('')}</div></div></div>`).join('')}<div class="char add" data-act="stub" data-v="新建人物卡">${ic('plus')}新建人物卡</div></div>`
        : `<div class="empty" style="padding-top:30px"><div class="g">${ic('user')}</div><h3>还没有人物卡</h3><p>让 AI 读完全书，自动梳理人物、别名与关系。</p><div class="ea"><button class="btn-amber btn-sm2" data-act="ai-open" data-ctx="book" data-chip="people">${ic('spark')}让 AI 梳理人物</button></div></div>`;
    } else if (t === 'lore') {
      box.innerHTML = (isMain(b) ? `<h4 style="margin:4px 0 8px;font-size:13px;color:var(--a-ink-3);letter-spacing:.08em">大纲</h4>${D.outline.map(o => `<div class="lc" data-act="stub" data-v="大纲编辑"><div class="i">${ic('layers')}</div><div><div class="t">${esc(o.t)}</div><div class="d">${esc(o.d)} · ${esc(o.w)}</div></div><span class="tag ${o.st === 'done' ? '' : 'g'}">${o.st === 'done' ? '已写' : o.st === 'plan' ? '规划中' : '写作中'}</span></div>`).join('')}` : '') + `<h4 style="margin:18px 0 8px;font-size:13px;color:var(--a-ink-3);letter-spacing:.08em">背景设定</h4>${(isMain(b) ? D.lore : [{ t: '世界设定', d: '尚未整理。让 AI 从正文里提炼地点、器物与事件。' }]).map(l => `<div class="lc" data-act="stub" data-v="设定编辑"><div class="i">${ic('note')}</div><div><div class="t">${esc(l.t)}</div><div class="d">${esc(l.d)}</div></div><span class="go">${ic('chevron-right')}</span></div>`).join('')}`;
    } else if (t === 'side') {
      box.innerHTML = isMain(b) ? D.sideStories.map(s => `<div class="lc" data-act="stub" data-v="番外目录 · ${esc(s.t)}"><div class="i" style="background:linear-gradient(150deg,${s.c[0]},${s.c[1]});color:#FFF7E8">${ic('branch')}</div><div><div class="t">${esc(s.t)}</div><div class="d">挂载于「${esc(s.at)}」 · ${s.n} 章 · ${esc(s.st)}</div></div><button class="tag" data-act="read" data-id="b1" data-i="0">去阅读</button></div>`).join('') + `<div style="margin-top:14px"><button class="btn-amber btn-sm2" data-act="ai-open" data-ctx="book" data-chip="write">${ic('spark')}让 AI 写一个番外</button></div>`
        : `<div class="empty" style="padding-top:30px"><div class="g">${ic('branch')}</div><h3>还没有番外</h3><p>选定一章作为锚点，让 AI 沿着原作的时间线写一个支线故事。</p><div class="ea"><button class="btn-amber btn-sm2" data-act="ai-open" data-ctx="book" data-chip="write">${ic('spark')}写一个番外</button></div></div>`;
    } else {
      const g = D.games.filter(x => x.id === 'g1'); box.innerHTML = (isMain(b) ? g : []).map(x => `<div class="lc" data-act="game-play" data-id="${x.id}"><div class="i" style="background:linear-gradient(150deg,${x.c[0]},${x.c[1]});color:#FFF7E8">${ic('game')}</div><div><div class="t">${esc(x.t)}</div><div class="d">${esc(x.st)} · ${esc(x.last)}</div></div><span class="tag">继续</span></div>`).join('') + `<div style="margin-top:14px"><button class="btn-line2 btn-sm2" data-act="game-new">${ic('plus')}基于这本书创建文字游戏</button></div>`;
    }
  }
  W.bookHTML = bookHTML; W.renderBookTab = renderBookTab;
  on('book', d => { S.book.id = d.id; S.book.tab = 'toc'; const el = W.pushLayer(bookHTML(book(d.id)), '', 'book'); renderBookTab(el, book(d.id)); S.screen = 'book'; W.changed(); });
  on('book-tab', d => { S.book.tab = d.v; const el = $('.layer[data-key="book"]', app()); if (el) renderBookTab(el, book(S.book.id)); W.changed(); });
  on('book-rev', () => { S.book.rev = !S.book.rev; const el = $('.layer[data-key="book"]', app()); if (el) renderBookTab(el, book(S.book.id)); });
  on('book-more', d => { W.openMenu(`<div class="mp">${W.cover(book(d.id))}<div><div class="t">《${esc(book(d.id).t)}》</div><div class="d">书籍操作</div></div></div><button class="mi" data-act="stub" data-v="编辑书名">${ic('edit')}编辑书名</button><button class="mi" data-act="stub" data-v="设置封面">${ic('image')}设置封面</button><button class="mi" data-act="stub" data-v="刷新目录">${ic('refresh')}刷新目录</button><button class="mi" data-act="stub" data-v="缓存管理">${ic('download')}缓存管理</button><div class="sep"></div><button class="mi danger" data-act="menu-close">${ic('x')}取消</button>`); });
  on('ch-more', (d, e) => { e.stopPropagation(); W.closeMenu(); W.toast('章节操作：插入 / 编辑 / 删除 / 重排 —— 收进二级菜单'); });
  on('chapter', d => { W.R.open(d.id, +d.i); });
  on('back', () => { if (menuOn()) return W.closeMenu(); if (sheetOn()) return W.closeSheet(); if (drawerOn()) return W.closeDrawer(); if (S.ai.open) return W.ai.close(); const top = app().querySelector('.layer.in:not(.out)'); if (top && top.dataset.key === 'reader' && W.R.back()) return; W.popLayer(); S.screen = S.layers.length ? S.layers[S.layers.length - 1] : S.tab; W.changed(); });

  /* ---------- 阅读 ---------- */
  on('read', d => W.R.open(d.id, d.i != null ? +d.i : undefined));

  /* ---------- 找书 ---------- */
  function renderFind() {
    $('[data-s="find"]', app()).innerHTML = `
      <header class="pghead"><div><h1>找书</h1><p class="sub">站点取书 · 自动识别目录</p></div><div class="acts"><button class="icbtn" data-act="stub" data-v="收藏夹">${ic('bookmark')}</button><button class="icbtn" data-act="stub" data-v="脚本管理">${ic('tune')}</button></div></header>
      <div class="sbox">${ic('search')}<input data-in="find-q" placeholder="搜书名、作者，或粘贴网址"></div>
      <div class="scroll">
        <div class="sec-h"><b>常用站点</b><button data-act="stub" data-v="管理站点">管理</button></div>
        <div class="sites">${D.sites.map(s => `<button class="site" data-act="web-open" data-site="${esc(s.n)}"><span class="lg" style="--cA:${s.c[0]};--cB:${s.c[1]}">${esc(s.k)}</span><small>${esc(s.n)}</small></button>`).join('')}</div>
        <div class="tip"><span class="i">${ic('spark')}</span><p><b>打开小说目录页，底部会自动出现「加入书架」。</b><br>章节列表、封面、简介一次识别，命中站点脚本时无需 AI。</p></div>
        <div class="sec-h"><b>最近访问</b><button data-act="stub" data-v="历史记录">全部</button></div>
        ${[['雪线以北 · 目录', '星文网', '10 分钟前'], ['药庐笔记 · 第 12 章', '星文网', '昨天'], ['人间烟火客 · 目录', '笔岸文学', '3 天前']].map(([t, s, w]) => `<div class="lc" data-act="web-open" data-site="${s}"><div class="i">${ic('clock')}</div><div><div class="t">${t}</div><div class="d">${s} · ${w}</div></div><span class="go">${ic('chevron-right')}</span></div>`).join('')}
      </div>`;
  }
  on('find-q', (d, e) => { const q = e.target.value.trim(); if (/^https?:\/\//.test(q)) { e.target.value = ''; W.webOpen(); } });
  on('web-open', d => W.webOpen(d.site));
  W.webOpen = site => { const el = W.pushLayer(`<header class="navhead"><button class="icbtn" data-act="back">${ic('back')}</button><div class="addr">${ic('lock', 'lk')}<span>m.xingwen.net/book/310</span></div><button class="icbtn" data-act="stub" data-v="浏览器菜单">${ic('more')}</button></header><div class="wprog"><i></i></div>
      <div class="webpage"><div class="wp-top"><span>星文网 · 书页</span><span>网页内容 · 原样渲染</span></div><div class="wp-hero">${W.cover(book('b10'))}<div><h3>雪线以北</h3><p>作者 江晚照 · 310 章 · 92.4 万字 · 连载中<br>雪线以北没有春天，只有一个执意要往北走的人。</p></div></div><div class="wp-toc"><div class="h"><span>目录</span><span>倒序</span></div><ul><li>第 310 章　白夜<span>2 小时前</span></li><li>第 309 章　冰缝<span>昨天</span></li><li>第 308 章　旧营地<span>2 天前</span></li><li>第 307 章　信标<span>3 天前</span></li><li>第 306 章　风雪夜归人<span>4 天前</span></li><li>第 305 章　燃料<span>5 天前</span></li></ul></div></div>
      <div class="detected"><span class="i">${ic('book')}</span><div><b>识别到小说《雪线以北》</b><small>310 章 · 作者 江晚照 · 命中站点脚本</small></div></div>
      <div class="webbar"><button class="icbtn" data-act="back">${ic('chevron-left')}</button><button class="icbtn" data-act="stub" data-v="网页后退">${ic('chevron-right')}</button><button class="icbtn" data-act="stub" data-v="刷新">${ic('refresh')}</button><button class="add" data-act="web-add">${ic('plus')}加入书架</button><button class="icbtn" data-act="stub" data-v="更多">${ic('more')}</button></div>`, 'web', 'web', 'up'); S.screen = 'web'; W.changed(); };
  on('web-add', () => { W.toast('已识别 310 章，正在缓存前 20 章…'); W.popLayer(); S.shelf.filter = 'all'; S.shelf.q = ''; renderShelf(); W.setTab('shelf'); setTimeout(() => W.toast('《雪线以北》已加入书架'), 1500); });

  /* ---------- 文字游戏 ---------- */
  const STORY = [
    { segs: [['n', '雪停了。江面黑得像一块铁，渡口只剩你一个人。'], ['n', '大年三十，老周把船交给你，说去镇上打一斤酒，天黑前回来。可现在已经是二更了。'], ['n', '远处长街的方向，有一盏灯亮着。你记得很清楚——那是沈家的灯笼。三年前灭掉的那一盏。']], ch: ['提着灯笼去苇荡看看', '守在船头，把篙横在膝上', '吹灭灯，屏住呼吸'] },
    { segs: [['p'], ['d', '苇荡里的脚步声停了。', '一个压得很低的声音从雪地里传来：“船家，今晚，还渡人么？”'], ['n', '那声音沙哑，像是许久没有说过话。你没有回答，只把灯笼举高了一些——光落在雪地上，照出半截缠着麻布的刀鞘。']], ch: ['“渡。上船吧。”', '“等一个人。他来了才渡。”', '把灯笼往声音那边扔过去'] },
    { segs: [['p'], ['dice', 7, '江风忽然变向，灯笼的火苗晃了一晃——他看见了你的脸。'], ['d', '“沈家的小九。”他说。不是问句。', '“三年零七天。”你听见自己回答，“周伯的记性差了，我的不差。”']], ch: ['先开口：“第十三刀，为什么砍空？”', '什么都不说，把船撑离渡口'] },
    { segs: [['p'], ['n', '苇荡里静了很久。久到灯笼里的油又矮了一截。'], ['n', '然后那个人从雪里走出来，斗笠上落满了雪。他没有提刀。他手里举着的，是一封发皱的信。'], ['n', '—— 第一章 · 渡口夜　完 ——']], ch: [] },
  ];
  function renderGameHome() {
    $('[data-s="game"]', app()).innerHTML = `<header class="pghead"><div><h1>文字游戏</h1><p class="sub">${D.games.length} 个存档 · 把小说玩成你的故事</p></div><div class="acts"><button class="pillbtn ai" data-act="game-new">${ic('spark')}新建游戏</button></div></header>
      <div class="scroll"><div class="games">${D.games.map(g => `<div class="game" data-act="game-play" data-id="${g.id}"><div class="gcover" data-k="${esc(g.k)}" style="--cA:${g.c[0]};--cB:${g.c[1]};${g.art ? '--art:' + g.art : ''}"><b>${esc(g.t)}</b><span class="gt">${ic('play')}</span></div><div class="in"><b>${esc(g.from)}</b><span>${esc(g.st)} · ${esc(g.last.replace('上次游玩 ', ''))}</span></div></div>`).join('')}<div class="game" style="display:grid;place-items:center;min-height:190px;border-style:dashed;box-shadow:none;background:transparent" data-act="game-new"><div style="text-align:center;color:var(--a-ink-3);font-size:13px">${ic('plus')}<div style="margin-top:6px">从一个点子开始</div></div></div></div></div>`;
  }
  function segHTML(s) { const [k, a, b] = s; if (k === 'n') return `<div class="seg-n">${esc(a)}</div>`; if (k === 'd') return `<div class="seg-d"><div class="who">${esc(a)}</div><div class="say">${esc(b)}</div></div>`; if (k === 'dice') return `<div><div class="seg-dice">命运骰子 <b>${a}</b> ${esc(b)}</div></div>`; if (k === 'p') return `<div class="seg-p">你选择：${esc(S.game.picks[S.game.picks.length - 1])}</div>`; return ''; }
  function renderPlay(el) { const g = D.games.find(x => x.id === S.game.id); $('.log', el).innerHTML = STORY.slice(0, S.game.step + 1).flatMap((st, i) => st.segs.map(segHTML)).join('') + (STORY[S.game.step].ch.length ? `<div class="choices">${STORY[S.game.step].ch.map((c, i) => `<button class="choice ${S.game.picked === i ? 'done' : ''}" data-act="game-choice" data-i="${i}"><i>${'ABC'[i]}</i>${esc(c)}</button>`).join('')}</div>` : ''); $('.nt', el).innerHTML = `${esc(g.t)}<small>${esc(g.k)} · 第 ${S.game.step + 1} 幕</small>`; const l = $('.log', el); l.scrollTop = l.scrollHeight; }
  on('game-play', d => { S.game.id = d.id; S.game.step = 0; S.game.picks = []; S.game.picked = null; const g = D.games.find(x => x.id === d.id); const el = W.pushLayer(`<header class="navhead"><button class="icbtn" data-act="back">${ic('back')}</button><div class="nt"></div><button class="icbtn" data-act="stub" data-v="查看游戏设定">${ic('book')}</button><button class="icbtn" data-act="stub" data-v="游戏菜单">${ic('more')}</button></header><div class="log"></div><div class="comp"><button class="plus" data-act="stub" data-v="生成当前场景插图">${ic('image')}</button><div class="fld"><textarea rows="1" data-in="game-in" placeholder="描述你的行动或台词…"></textarea><button class="send" data-act="stub" data-v="发送行动">${ic('send')}</button></div></div>`, 'play', 'play'); renderPlay(el); S.screen = 'game.play'; W.changed(); });
  on('game-choice', (d, e) => { if (S.game.picked != null) return; S.game.picked = +d.i; S.game.picks.push(STORY[S.game.step].ch[+d.i]); const el = $('.layer[data-key="play"]', app()); renderPlay(el); setTimeout(() => { if (S.game.step < STORY.length - 1) { S.game.step++; S.game.picked = null; } renderPlay(el); }, 900); });
  on('game-in', (d, e) => { e.target.style.height = 'auto'; e.target.style.height = Math.min(e.target.scrollHeight, 94) + 'px'; });
  on('game-new', () => { W.toast('新建游戏：告诉 AI 一个点子，或基于书架上的一本书'); W.ai.open({ ctx: 'shelf', size: 'full', chip: 'game' }); });

  /* ---------- 我的 ---------- */
  const it = (icn, t, sub, act, v, tail = '') => `<div class="it" role="button" ${act ? `data-act="${act}"` : ''} ${v ? `data-v="${esc(v)}"` : ''}><span class="ii">${ic(icn)}</span><span class="tx">${t}${sub ? `<small>${sub}</small>` : ''}</span>${tail || `<span class="vr">${ic('chevron-right')}</span>`}</div>`;
  const MODE = [['light', 'sun', '亮色'], ['dark', 'moon', '暗色'], ['system', 'globe', '跟随']];
  function renderMe() {
    const p = D.providers.find(x => x.cur);
    const inline = `<span class="inl" data-stop="1">${MODE.map(([k, i, n]) => `<button data-act="mode" data-v="${k}" class="${S.mode === k ? 'on' : ''}" title="${n}">${ic(i)}</button>`).join('')}</span>`;
    $('[data-s="me"]', app()).innerHTML = `<header class="pghead"><div><h1>我的</h1><p class="sub">本机数据 · 不需要账号</p></div><div class="acts"><button class="icbtn" data-act="stub" data-v="更多设置">${ic('more')}</button></div></header>
      <div class="scroll">
        <div class="me-hero" data-act="providers"><div class="k">${ic('spark')}AI 供应商</div><h3>${esc(p.n)} · ${esc(p.m)}<i></i></h3><p>API Key 仅保存在本机安全存储 · 模型列表缓存于 3 天前</p><span class="go">${ic('chevron-right')}</span></div>
        <div class="grp"><div class="gh">阅读</div>${it('tune', '阅读设置', '默认字体、行距、翻页方式', 'me-aa')}${it('sun', '主题模式', '亮色 / 暗色 / 跟随系统', '', '', inline)}${it('bookmark', '书签与笔记', '全部作品 · 6 条', 'stub', '书签与笔记')}</div>
        <div class="grp"><div class="gh">创作</div>${it('edit', '写作技巧', '管理 AI 写作的技巧与 Prompt', 'stub', '写作技巧管理')}${it('memory', 'Agent 记忆', '各场景的经验记忆', 'stub', 'Agent 记忆管理')}${it('image', '生图模型', '下载 / 导入模型包供 Agent 出图', 'stub', '生图模型管理')}<span style="display:none"></span></div>
        <div class="grp"><div class="gh">数据</div>${it('download', '缓存与下载', '已用 128 MB · 3 本书正在缓存', 'stub', '缓存管理')}${it('note', '日志与问题报告', '一键导出，方便反馈 BUG', 'stub', '日志与问题报告')}${it('wrench', '修复数据库', '补全缺失的表和列', 'stub', '修复数据库')}</div>
        <div class="grp"><div class="gh">关于</div>${it('info', '版本', '3.4.0 (175) · 已是最新', 'stub', '关于')}${it('update', '更新与通道', '稳定版 · 预览版通道关闭', 'stub', '更新')}${it('book', '新手引导', '重新查看首次启动引导', 'stub', '新手引导')}</div>
        <div style="height:110px"></div>
      </div>`;
  }
  const applyMode = () => W.dark(S.mode === 'dark' || (S.mode === 'system' && matchMedia('(prefers-color-scheme: dark)').matches));
  on('mode', d => { S.mode = d.v; applyMode(); renderMe(); });
  on('me-aa', () => W.R.openAa(true));
  W.meBack = () => { renderMe(); };

  /* ---------- AI 供应商 ---------- */
  function renderProviders() {
    const el = $('.layer[data-key="prov"]', app());
    el.innerHTML = `<header class="navhead"><button class="icbtn" data-act="back">${ic('back')}</button><div class="nt">AI 供应商<small>OpenAI 兼容 · 直连</small></div><button class="icbtn" data-act="prov-edit" data-v="">${ic('plus')}</button></header>
      <div class="scroll" style="padding-top:4px">${D.providers.map(p => `<button class="prov ${p.cur ? 'cur' : ''}" data-act="prov-edit" data-v="${p.id}"><span class="lg" style="--cA:${p.c[0]};--cB:${p.c[1]}">${esc(p.k)}</span><span><b>${esc(p.n)} ${p.cur ? '<span class="tag">当前使用</span>' : ''}</b><small>${esc(p.host)} · ${esc(p.m)}</small></span><span class="st"><i></i>${p.models.length >= 4 ? p.models.length + ' 个模型' : esc(p.m)}<br>${esc(p.cache)}</span></button>`).join('')}
        <div style="padding:14px 0 110px"><button class="btn-fill" style="width:100%" data-act="prov-edit" data-v="">${ic('plus')}添加供应商</button></div></div>`;
  }
  on('providers', () => { const el = $('.layer[data-key="prov"]', app()); if (el) return; W.pushLayer('', '', 'prov'); renderProviders(); S.screen = 'me.providers'; W.changed(); });
  function renderProvSheet() {
    const isNew = !S.prov.id; const p = isNew ? { n: '', host: '', models: [], cache: '尚未拉取' } : D.providers.find(x => x.id === S.prov.id);
    W.openSheet(`<div class="sheet-h"><div><div class="t">${isNew ? '添加供应商' : '编辑供应商'}</div><div class="sub">API Key 仅存本机安全存储</div></div><button class="x" data-act="sheet-close">${ic('x')}</button></div>
      <div class="form"><div class="lb" style="font-size:12px;font-weight:600;color:var(--a-ink-3)">预设</div><div class="presets">${D.presets.map(([n, e]) => `<button class="${(S.prov.preset || p.n) === n ? 'on' : ''}" data-act="prov-preset" data-v="${esc(n)}"><i>${e}</i>${esc(n)}</button>`).join('')}</div>
        <div class="fi"><label>名称</label><div class="in"><input data-in="prov-name" value="${esc(S.prov.name ?? p.n)}" placeholder="给这个供应商起个名字"></div></div>
        <div class="fi"><label>Base URL</label><div class="in"><input class="mono" data-in="prov-url" value="${esc(S.prov.url ?? (p.id === 'p1' ? 'https://opencode.ai/zen/go/v1' : p.id === 'p2' ? 'https://api.deepseek.com/v1' : 'https://api.siliconflow.cn/v1'))}" placeholder="https://api.example.com/v1"></div></div>
        <div class="fi"><label>API Key</label><div class="in"><input class="mono" type="${S.prov.eye ? 'text' : 'password'}" data-in="prov-key" value="${esc(S.prov.key ?? (isNew ? '' : 'sk-••••••••••••••••' + (p.id === 'p1' ? '7f3a' : 'c21e')))}" placeholder="sk-…"><span class="eye" data-act="prov-eye">${ic(S.prov.eye ? 'eye' : 'lock')}</span></div></div>
        <div class="fi"><label>默认模型</label><div class="in"><input class="mono" data-in="prov-model" value="${esc(S.prov.model ?? p.m)}" placeholder="模型 ID"><span class="tail" data-act="prov-fetch">拉取模型</span></div>
          ${S.prov.fetched || S.prov.showList ? `<div class="mlist" style="margin-top:8px">${(p.models.length ? p.models : ['glm-5.3', 'deepseek-v4.1-flash', 'qwen3.8-flash']).map(m => `<button class="${(S.prov.model || p.m) === m ? 'on' : ''}" data-act="prov-model-pick" data-v="${esc(m)}">${esc(m)}${(S.prov.model || p.m) === m ? ic('check') : ''}</button>`).join('')}</div>` : ''}
          <div class="cache"><span>${S.prov.fetched ? '刚刚拉取 · 已长期缓存，仅手动刷新时更新' : esc(p.cache)}</span><button data-act="prov-fetch">${ic('refresh')}刷新</button></div></div>
        <div class="test"><button class="btn-amber btn-sm2" data-act="prov-test">${ic('spark')}测试连接</button>${S.prov.tested ? `<span class="ok">${ic('check')} 连接正常 · 218 ms</span>` : '<span>保存前建议先测试</span>'}</div>
        <div class="aa-foot" style="padding-left:0;padding-right:0"><button class="f2" data-act="sheet-close">取消</button><button class="f1" data-act="prov-save">保存</button></div>
      </div>`);
  }
  on('prov-edit', d => { S.prov = { id: d.v || null, preset: null, eye: false, tested: false, model: null, fetched: false, name: null, url: null, key: null, showList: false }; renderProvSheet(); });
  on('prov-preset', d => { S.prov.preset = d.v; const u = { 'OpenCode Go': 'https://opencode.ai/zen/go/v1', 'OpenCode': 'https://opencode.ai/zen/v1', 'DeepSeek': 'https://api.deepseek.com/v1', '硅基流动': 'https://api.siliconflow.cn/v1', 'OpenAI': 'https://api.openai.com/v1', '通义千问': 'https://dashscope.aliyuncs.com/compatible-mode/v1', 'Kimi': 'https://api.moonshot.cn/v1', '智谱 GLM': 'https://open.bigmodel.cn/api/paas/v4', 'OpenRouter': 'https://openrouter.ai/api/v1' }; S.prov.url = u[d.v]; if (!S.prov.name && !S.prov.id) S.prov.name = d.v; renderProvSheet(); });
  on('prov-name', (d, e) => S.prov.name = e.target.value); on('prov-url', (d, e) => S.prov.url = e.target.value); on('prov-key', (d, e) => S.prov.key = e.target.value); on('prov-model', (d, e) => S.prov.model = e.target.value);
  on('prov-eye', () => { S.prov.eye = !S.prov.eye; renderProvSheet(); });
  on('prov-fetch', () => { S.prov.fetched = true; S.prov.showList = true; renderProvSheet(); W.toast('已拉取模型列表并写入长期缓存'); });
  on('prov-model-pick', d => { S.prov.model = d.v; S.prov.showList = true; renderProvSheet(); });
  on('prov-test', () => { S.prov.tested = true; renderProvSheet(); });
  on('prov-save', () => { W.closeSheet(); W.toast('已保存 · Key 已写入安全存储'); setTimeout(renderProviders, 50); });
  on('sheet-close', () => W.closeSheet());

  /* ---------- AI 伴读 ---------- */
  const curBook = () => book(S.layers.includes('book') ? S.book.id : S.r ? S.r.id : 'b1');
  const CHIP_SHELF = { write: '用 AI 写一本新书', game: '把一本书改成游戏' };
  const chipLabel = k => (S.ai.ctx === 'shelf' ? CHIP_SHELF[k] : null) || CHIP[k][0];
  const CHIP = { summary: ['本章概要', 'note'], recap: ['前情提要', 'history'], people: ['梳理人物', 'user'], write: ['写个番外', 'edit'], cont: ['续写本章', 'pen'], game: ['基于这本书做游戏', 'game'] };
  const R = {
    summary: { steps: ['读 第 2 章 · 1,640 字'], blocks: [{ card: `<div class="card"><div class="ct">本章概要</div><ul><li>沈九在江心向灰衣人交还半柄断剑，说明来意：完成父亲的遗命。</li><li>灰衣人承认三年前长街血案出自己手——前十二刀杀沈家七口，第十三刀砍空，目标是沈九。</li><li>沈九请老周停船，两人在灯笼下对峙，为下一章的刀战埋下伏笔。</li></ul></div>` }, { p: '这一章把“还剑”从一件事情，变成了两个人互相交底。要把概要存成笔记，还是接着讲前情？' }] },
    recap: { steps: ['读 第 1–2 章', '检索 “断雁” · 2 处'], blocks: [{ p: '三年前的除夕，长街沈家一夜之间走了七口人，凶器是一口刀背有七道缺口的刀，江湖上叫它“断雁”。' }, { p: '第一章，沈九在渡口等来了提刀的灰衣人，怀里抱着用油布裹了三层的半柄断剑。第二章在船上，他才知道第十三刀砍空，是因为父亲挡在了他身前。' }, { p: '而你正读到的第二章，就是这场“交底”——还剑的人，和等他还剑的人，终于坐在了同一条船上。' }] },
    people: { steps: ['读 第 1–2 章', '提取人物 · 3 位'], blocks: [{ card: `<div class="ct">本章出现的人物</div><div class="people">${D.chars.map(c => `<div class="pp"><div class="a" style="--cA:${c.c[0]};--cB:${c.c[1]}">${esc(c.n[0])}</div><b>${esc(c.n)}</b><small>${esc(c.meta.split(' · ')[1] || c.meta)}</small></div>`).join('')}</div>` }, { p: '三人的关系是一条直线：灰衣人杀了沈九的家人，老周是唯一的见证者。但“等”与“还”是同一件事的两面——他们都在等这一天。' }, { card: '<div class="card j" data-act="book-jump" data-v="people">' + ic('user', 'i') + '<div><b>已更新 3 张人物卡</b><small>新增别名“笠客”“老周头”</small></div><span class="go">查看</span></div>' }] },
    cont: { steps: ['读 第 2 章', '读 大纲 · 卷二'], blocks: [{ p: '接着“灯还亮着。看得见，就动手吧。”往下写——我建议让这盏灯在第一刀里就被刀风截断。灯灭了，江面上只剩声音。' }, { p: '这样第三章“断刀”就是一场黑暗里的刀战：读者看不见，只能听。和第二章“把话说亮”正好一明一暗。' }], more: true },
    game: { steps: ['读 设定 · 长街', '建游戏《长街渡 · 除夕夜》'], blocks: [{ p: '我把时间拨回三年前的除夕夜，让你来当那一晚的摆渡人。规则很简单：你说你做什么，我来说接下来发生了什么。' }, { card: `<div class="card j" data-act="game-jump">${ic('game', 'i')}<div><b>《长街渡 · 除夕夜》已建立</b><small>悬疑 · 3 幕 · 改编自《长街灯影》</small></div><span class="go">进入</span></div>` }] },
  };
  const writeFlow = (label) => ({ steps: ['读 第 1 章 · 渡口', '建番外《周伯的灯笼》', '写 第 1 章 · 812 字', '保存 第 1 章'], blocks: [{ p: '【番外 · 周伯的灯笼】第一章 等船' }, { p: '老周这辈子渡过多少人，自己也数不清了。他只记得每一年的除夕，沈老爷子都会提着那盏最大的灯笼到渡口来，亲手挂上去，说一句“灯在人在”。' }, { p: '三年前的那个除夕，他没有等到沈老爷子。等来的是一个提着刀的灰衣人，和一个抱着一封信、跑得满头是汗的孩子。' }, { card: '<div class="card j" data-act="side-jump">' + ic('branch', 'i') + '<div><b>番外《周伯的灯笼》已建立</b><small>挂载于「第一章　渡口」· 第 1 章 812 字 · 继续写第 2 章…</small></div><span class="go">去阅读</span></div>' }] });
  const askHTML = (label) => `<div class="card ask"><div class="ct">${ic('spark')}需要你定一下</div><div class="q">番外从哪一章展开？</div>${[['第一章 · 渡口（老周视角）', '渡口'], ['第二章 · 灯下客（灰衣人视角）', '灯下客'], ['第三章 · 断刀（老周的船上）', '断刀']].map(([t, v], i) => `<button class="opt" data-act="ai-answer" data-v="${esc(v)}">${esc(t)}<i>${ic('check')}</i></button>`).join('')}<button class="free" data-act="ai-free">也可以自己说一个点子…</button></div>`;
  const askNewHTML = () => `<div class="card ask"><div class="ct">${ic('spark')}想写一本什么样的书？</div><div class="q">选一个起点，书名、人物和大纲我们边写边定。</div>${[['悬疑 · 民国江湖，像《长街灯影》那样', '民国悬疑'], ['科幻 · 近未来，记忆可以买卖', '近未来科幻'], ['玄幻 · 修仙，但主角是反派', '反派修仙']].map(([t, v]) => `<button class="opt" data-act="ai-answer" data-v="${esc(v)}" data-new="1">${esc(t)}<i>${ic('check')}</i></button>`).join('')}<button class="free" data-act="ai-free">也可以自己说一个点子…</button></div>`;
  const newFlow = () => ({ steps: ['定书名 · 人物 · 大纲', '写 第 1 章 · 1,860 字', '保存 第 1 章', '加入书架'], blocks: [{ p: '【雾港夜航】第一章 缆绳' }, { p: '雾是从海面上漫过来的。林晚把最后一根缆绳缠上桩，回头看了看码头尽头的仓库——那里本该有一盏灯，今夜却黑着。' }, { p: '她记得三天前有人用一段记忆换过这张船票。至于那是谁的记忆、关于什么，她已经想不起来了。' }, { card: '<div class="card j" data-act="new-jump">' + ic('book', 'i') + '<div><b>新书《雾港夜航》已建立</b><small>第 1 章 1,860 字 · 已加入书架 · 继续写第 2 章…</small></div><span class="go">去书架</span></div>' }] });
  const generic = q => ({ steps: ['读 第 2 章'], blocks: [{ p: `收到。关于“${q.replace(/[“”]/g, '').slice(0, 18)}”——结合这一章，我的看法是：灰衣人的“等”和沈九的“还”，其实是同一件事的两面。` }, { p: '如果你愿意，我可以把这一段改写成灰衣人的视角，或者在第四章前插一段老周的独白。' }], more: true });

  function aiHTML() {
    const b = S.ai.ctx === 'shelf' && !S.layers.some(k => k === 'book' || k === 'reader') ? null : curBook(); const ch = D.chapters[Math.min(W.S.r ? W.S.r.ch : 1, D.chapters.length - 1)];
    return `<div class="grip" data-act="ai-size"></div><div class="ai-h"><div class="ttl"><b>${ic('spark')}伴读${b ? ` <span style="opacity:.4">·</span> 《${esc(b.t)}》` : ''}</b><small>${S.ai.ctx === 'reader' ? esc(ch.t) + ' · ' : ''}${b ? '' : '未指定书籍 · '}OpenCode Go / glm-5.3</small></div><button class="mchip" data-act="ai-model"><i></i>glm-5.3</button><button class="icbtn sm" data-act="ai-history">${ic('history')}</button></div>
      <div class="ai-q" id="aiQuote" ${S.ai.quote ? '' : 'hidden'}><b>选中</b><span>${esc(S.ai.quote || '')}</span></div>
      <div class="ai-m" id="aiMsgs"></div><div class="ai-chips" id="aiChips"></div>
      <div class="comp"><button class="plus" data-act="stub" data-v="添加图片">${ic('plus')}</button><div class="fld"><textarea id="aiIn" rows="1" data-in="ai-in" placeholder="${S.ai.ctx === 'reader' ? '问问这一章，或让我接着写…' : '想聊哪本书？或者让我写点什么…'}"></textarea><button class="send" id="aiSend" data-act="ai-send">${ic('send')}</button></div></div>`;
  }
  const msgHTML = m => m.role === 'u' ? `<div class="msg u"><span>${esc(m.text)}</span></div>` : `<div class="msg a" data-mid="${m.id}">${m.steps && m.steps.length ? `<div class="steps ${m.open ? 'openx' : ''}" data-act="ai-steps"><span class="stx"></span>${ic('chevron-down', 'cv')}</div><div class="steps-x ${m.open ? 'openx' : ''}">${m.steps.map(s => `<div>${ic('check')}${esc(s)}</div>`).join('')}</div>` : ''}<div class="tx">${m.html || ''}</div></div>`;
  function renderAI() {
    const el = $('#ai'); el.innerHTML = aiHTML(); el.dataset.size = S.ai.size; el.classList.toggle('on', S.ai.open); W.syncStatus();
    const box = $('#aiMsgs'); box.innerHTML = S.ai.msgs.map(msgHTML).join('') || '';
    if (!S.ai.msgs.length) box.innerHTML = `<div class="ai-empty"><div class="g">${ic('spark')}</div><h4>${S.ai.ctx === 'reader' ? '边读边聊' : '我是你的伴读'}</h4><p>${S.ai.ctx === 'reader' ? '在读《' + esc(curBook().t) + '》。下面是我能帮你做的事，点一下就开始。' : '可以梳理人物、写番外、把书玩成游戏，或者从零写一本新书。'}</p></div>`;
    const keys = S.ai.ctx === 'reader' ? ['summary', 'recap', 'people', 'write', 'cont'] : S.ai.ctx === 'book' ? ['write', 'cont', 'people', 'game'] : ['write', 'game'];
    $('#aiChips').innerHTML = keys.map(k => `<button data-act="ai-chip" data-v="${k}">${ic(CHIP[k][1])}${chipLabel(k)}</button>`).join('');
    const stx = $$('#ai .steps .stx'); stx.forEach((s, i) => { const m = S.ai.msgs.filter(x => x.role === 'a' && x.steps && x.steps.length)[i]; if (m) s.textContent = (m.running ? '正在 ' + m.steps[Math.min(m.done, m.steps.length - 1)].replace(/ ·.*$/, '') : '已 ' + m.steps[m.steps.length - 1].replace(/ ·.*$/, '') + ' · ' + m.steps.length + ' 步'); });
    if (S.ai.quote) $('#aiQuote').hidden = false;
    box.scrollTop = box.scrollHeight;
  }
  const scrollAI = () => { const b = $('#aiMsgs'); if (b) b.scrollTop = b.scrollHeight; };
  function stepRun(m, then) {
    m.done = 0; const tick = () => { if (!S.ai.stream || S.ai.stream.m !== m) return; m.done++; if (m.done > m.steps.length) { m.running = false; then(); return; } const el = $(`[data-mid="${m.id}"] .stx`); if (el) el.textContent = '正在 ' + m.steps[m.done - 1].replace(/ ·.*$/, ''); S.ai.stream.t = setTimeout(tick, 420); }; tick();
  }
  function typeBlocks(m, blocks, done) {
    const el = $(`[data-mid="${m.id}"] .tx`); if (!el) return done && done();
    let bi = 0;
    const nextB = () => {
      if (!S.ai.stream || S.ai.stream.m !== m) return;
      if (bi >= blocks.length) return done && done();
      const b = blocks[bi++]; if (b.card) { el.insertAdjacentHTML('beforeend', b.card); scrollAI(); S.ai.stream.t = setTimeout(nextB, 260); }
      else { const p = document.createElement('p'), cur = document.createElement('i'); cur.className = 'cursor'; el.appendChild(p); let k = 0;
        const tk = () => { if (!S.ai.stream || S.ai.stream.m !== m) return; k = Math.min(b.p.length, k + 2); p.textContent = b.p.slice(0, k); p.appendChild(cur); scrollAI(); if (k < b.p.length) S.ai.stream.t = setTimeout(tk, 14); else { cur.remove(); S.ai.stream.t = setTimeout(nextB, 280); } };
        tk(); }
    };
    nextB();
  }
  function finish(m, more) {
    if (S.ai.stream && S.ai.stream.m === m) S.ai.stream = null;
    $$('#ai .cursor').forEach(c => c.remove());
    const sb = $('#aiSend'); if (sb) { sb.classList.remove('stop'); sb.innerHTML = ic('send'); sb.dataset.act = 'ai-send'; }
    if (more) { const tx = $(`[data-mid="${m.id}"] .tx`); if (tx) tx.insertAdjacentHTML('beforeend', `<div class="ai-chips" style="padding:8px 0 0">${more.map(k => `<button data-act="ai-chip" data-v="${k}">${ic(CHIP[k][1])}${chipLabel(k)}</button>`).join('')}</div>`); }
    const t = $(`[data-mid="${m.id}"] .steps .stx`); if (t && m.steps) t.textContent = '已 ' + m.steps[m.steps.length - 1].replace(/ ·.*$/, '') + ` · ${m.steps.length} 步`;
  }
  function respond(res, more) {
    const m = { id: Date.now() + Math.random(), role: 'a', steps: res.steps || [], running: !!res.steps, done: 0, html: '' };
    S.ai.msgs.push(m); renderAI(); const sb = $('#aiSend'); sb.classList.add('stop'); sb.innerHTML = ic('stop'); sb.dataset.act = 'ai-stop';
    S.ai.stream = { m, t: null };
    if (res.ask) { m.running = false; m.html = res.ask === 2 ? askNewHTML() : askHTML(res.ask); renderAI(); S.ai.stream = null; sb.classList.remove('stop'); sb.innerHTML = ic('send'); sb.dataset.act = 'ai-send'; return; }
    if (res.steps) stepRun(m, () => typeBlocks(m, res.blocks, () => finish(m, more)));
    else typeBlocks(m, res.blocks, () => finish(m, more));
  }
  W.ai = {
    open(o = {}) {
      S.ai.ctx = o.ctx || 'reader'; S.ai.size = o.size || 'half'; S.ai.quote = o.quote || null; S.ai.open = true;
      if (!S.ai.msgs.length) S.ai.msgs = [{ role: 'a', id: 'intro', steps: [], html: S.ai.ctx === 'reader' ? `<p>在读《长街灯影》· 第 2 章 灯下客。关于这一章，想聊点什么？</p>` : S.ai.ctx === 'book' ? `<p>《${esc(curBook().t)}》一共 5 章，你读到第 2 章。想续写、写番外，还是先梳理人物？</p>` : `<p>想聊哪本书？可以直接说，或者让我从零写一本新的。</p>` }];
      renderAI(); W.syncMask();
      setTimeout(() => { const i = $('#aiIn'); if (i && S.ai.size === 'full') i.focus(); }, 400);
      if (o.chip) setTimeout(() => W.acts['ai-chip']({ v: o.chip }), 500);
      S.screen = S.layers.includes('reader') ? 'ai.reader' : 'ai'; W.changed();
    },
    close() { S.ai.stream = null; S.ai.open = false; $('#ai').classList.remove('on'); W.syncMask(); W.syncStatus(); S.screen = S.layers.includes('reader') ? 'reader' : S.layers.length ? S.layers[S.layers.length - 1] : S.tab; W.changed(); },
    /* 把一次已完成的对话直接摆出来：文档预设用 */
    u: (text, id) => ({ role: 'u', text, id }),
    static: (res, more, id) => ({ role: 'a', id, steps: res.steps || [], running: false, done: (res.steps || []).length, html: (res.blocks || []).map(b => b.card ? b.card : `<p>${esc(b.p)}</p>`).join('') + (more && more.length ? `<div class="ai-chips" style="padding:8px 0 0">${more.map(k => `<button data-act="ai-chip" data-v="${k}">${ic(CHIP[k][1])}${chipLabel(k)}</button>`).join('')}</div>` : '') }),
    ask: id => ({ role: 'a', id, steps: ['读 大纲 · 卷一'], running: false, done: 1, html: askHTML(1) }),
    specs: R,
    seed(o, msgs) { this.open(o); S.ai.msgs.push(...msgs); renderAI(); },
  };
  on('ai-open', d => { W.closeMenu(); W.closeSheet(); W.closeDrawer(); W.ai.open({ ctx: d.ctx, size: d.ctx === 'reader' ? 'half' : 'full', chip: d.chip }); });
  on('ai-size', () => { S.ai.size = S.ai.size === 'half' ? 'full' : 'half'; $('#ai').dataset.size = S.ai.size; W.syncStatus(); S.screen = S.ai.size === 'full' ? 'ai.full' : 'ai.reader'; W.changed(); });
  on('ai-steps', (d, e) => { const id = e.target.closest('[data-mid]').dataset.mid; const m = S.ai.msgs.find(x => String(x.id) === id); if (!m || m.running) return; m.open = !m.open; const el = e.target.closest('.msg'); $('.steps', el).classList.toggle('openx', m.open); $('.steps-x', el).classList.toggle('openx', m.open); });
  on('ai-chip', d => { if (S.ai.stream) return; const k = d.v; const label = chipLabel(k); S.ai.msgs.push({ role: 'u', text: label, id: Date.now() });
    if (k === 'write') respond({ ask: S.ai.ctx === 'shelf' ? 2 : 1, steps: [S.ai.ctx === 'shelf' ? '准备你的写作伙伴' : '读 大纲 · 卷一'] }); else if (k === 'summary') respond(R.summary, ['recap']); else if (k === 'recap') respond(R.recap, ['people']); else if (k === 'people') respond(R.people); else if (k === 'cont') respond(R.cont, ['write']); else if (k === 'game') respond(R.game); });
  on('ai-answer', (d, e) => {
    const host = e.target.closest('[data-mid]'), m = host && S.ai.msgs.find(x => String(x.id) === host.dataset.mid); if (S.ai.stream || (m && m.chosen)) return;
    const card = e.target.closest('.ask'); if (!card) return;
    if (m) { m.chosen = d.v; m.html = m.html.replace('<button class="opt" data-act="ai-answer" data-v="' + esc(d.v) + '"', '<button class="opt done" data-act="ai-answer" data-v="' + esc(d.v) + '"'); }
    $$('.opt', card).forEach(o => o.classList.toggle('done', o === e.target)); if (e.target.dataset.new) { S.ai.msgs.push({ role: 'u', text: '写「' + d.v + '」', id: Date.now() }); return respond(newFlow(), ['cont']); } S.ai.msgs.push({ role: 'u', text: '从「' + d.v + '」展开', id: Date.now() }); respond(writeFlow(d.v), ['cont']); });
  on('new-jump', () => { W.ai.close(); W.setTab('shelf'); W.toast('《雾港夜航》已加入书架（原型演示）'); });
  on('ai-free', () => { const i = $('#aiIn'); if (i) { i.focus(); i.placeholder = '说说你的番外点子…'; } });
  const send = () => { const i = $('#aiIn'); const q = (i.value || '').trim(); if (S.ai.stream || !q) return; i.value = ''; i.style.height = ''; S.ai.msgs.push({ role: 'u', text: q, id: Date.now() }); respond(S.ai.quote ? { steps: ['读 第 2 章', '定位选中内容'], blocks: [{ p: '这句是全章唯一一次由灰衣人直接说明动机。它同时解释了两件事：他为什么等了三年（等沈家的人来了结），以及他为什么把断剑还回去（刀债已清，剑不该在他手里）。' }, { p: '可以对比第一章老周那句“等一个该来的人”——两个人都在等，等的都是今晚。' }], more: true } : generic(q), ['cont', 'write']); };
  on('ai-send', send);
  on('ai-stop', () => { const m = S.ai.stream && S.ai.stream.m; if (!m) return; const tx = $(`[data-mid="${m.id}"] .tx`); if (tx) tx.insertAdjacentHTML('beforeend', '<p style="color:var(--a-ink-3);font-size:12.5px">（已停止）</p>'); m.running = false; finish(m); });
  on('ai-in', (d, e) => { e.target.style.height = 'auto'; e.target.style.height = Math.min(e.target.scrollHeight, 94) + 'px'; });
  on('ai-model', () => W.toast('模型选择器沿用 BYOK 设计稿：按供应商分组 · 长期缓存'));
  on('ai-history', () => W.toast('会话历史：切换 / 重命名 / 删除'));
  on('book-jump', d => { W.ai.close(); if (!$('.layer[data-key="book"]', app())) { S.book.id = 'b1'; S.book.tab = d.v; const el = W.pushLayer(bookHTML(book('b1')), '', 'book'); renderBookTab(el, book('b1')); } else { S.book.tab = d.v; renderBookTab($('.layer[data-key="book"]', app()), book('b1')); } S.screen = 'book.' + d.v; W.changed(); });
  on('side-jump', () => { W.toast('打开番外目录《周伯的灯笼》'); });
  on('game-jump', () => { W.ai.close(); W.acts['game-play']({ id: 'g1' }); });

  /* ---------- 事件总线 ---------- */
  let lpT = null, lpXY = null;
  W.initEvents = () => {
    const a = app();
    a.addEventListener('click', e => {
      const t = e.target.closest('[data-act]'); if (!t) return; if (Date.now() - suppressClick < 350) return;
      const act = t.dataset.act, f = W.acts[act]; if (f) { if (!/^(pop-|ai-steps|ai-size|r-sel)/.test(act)) W.closePop(); f(t.dataset, e, t); }
    });
    a.addEventListener('pointerdown', e => { const t = e.target.closest('[data-lp]'); if (!t) return; lpXY = [e.clientX, e.clientY]; lpT = setTimeout(() => { lpT = null; suppressClick = Date.now(); const f = W.acts[t.dataset.lp]; if (f) f(t.dataset, e, t); }, 460); });
    a.addEventListener('pointermove', e => { if (lpT && lpXY && Math.hypot(e.clientX - lpXY[0], e.clientY - lpXY[1]) > 10) { clearTimeout(lpT); lpT = null; } });
    ['pointerup', 'pointercancel'].forEach(ev => a.addEventListener(ev, () => { if (lpT) { clearTimeout(lpT); lpT = null; } }));
    a.addEventListener('contextmenu', e => { if (e.target.closest('[data-lp], .r-page')) e.preventDefault(); });
    a.addEventListener('input', e => { const t = e.target.closest('[data-in]'); if (!t) return; const f = W.acts[t.dataset.in]; if (f) f(t.dataset, e, t); });
    a.addEventListener('keydown', e => {
      const inKey = e.target.dataset && e.target.dataset.in;
      if (e.key === 'Enter' && inKey && inKey !== 'ai-in' && inKey !== 'game-in') { e.target.blur(); return; }
      if (e.key === 'Enter' && inKey === 'ai-in' && !e.shiftKey && !e.isComposing && e.keyCode !== 229) { e.preventDefault(); send(); return; }  // 229 = IME confirm
      if (e.key === 'Escape') W.acts.back();
    });
  };
  W.renderTabs = () => { renderShelf(); renderFind(); renderGameHome(); renderMe(); };
  W.reShelf = renderShelf;
})(window.WR);
