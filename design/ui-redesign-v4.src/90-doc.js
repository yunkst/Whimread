/* 文档层：原型舞台 / 屏幕索引与说明 / 前后对比 / 目录高亮 / 主题 */
(function (W) {
  const $ = s => document.querySelector(s), $$ = s => Array.from(document.querySelectorAll(s));
  const NOTES = {
    'shelf': { t: '书架', b: ['<b>继续阅读卡</b>置顶：封面探出卡片、上次读到的最后一句、进度与剩余时间', '6 个<b>筛选</b>（全部/原创/在读/有更新/读完/站点）+ 排序 + <b>网格/列表</b>双视图', '卡片去掉双进度条和「继续阅读」按钮，只留一条发丝进度；<b>点书即读</b>，长按出菜单', '搜索可用了；右上角「伴读」取代全局悬浮球'], why: '顶尖阅读器的书架只回答一个问题：<b>“我接下来读什么？”</b>——所以把“正在读”做成第一视觉落点，其余信息降噪。', try: '点任意一本书直接进阅读器；<b>长按</b>书封出菜单；切换筛选与网格/列表；点 🔍 输入“灯”实时过滤。', before: 'shelf-book' },
    'shelf.menu': { t: '书架 · 长按菜单', b: ['操作按频率分组：<b>继续阅读 / 详情 / 伴读</b>在前，管理类在后', '「移出书架」有<b>二次确认</b>，并说明数据保留与找回路径'], why: '现状里「移出书架」在目录页溢出菜单中<b>无确认、且移出后再无入口找回</b>（取证时实测踩到：小说变成孤儿数据）。破坏性操作必须可逆。', try: '点「移出书架」看确认文案。', before: 'chapter-list' },
    'book': { t: '作品页 · 目录', b: ['封面 + 进度 + <b>「继续阅读 · 第 N 章」</b>主按钮', '5 个页签：<b>目录 / 人物 / 设定 / 番外 / 互动</b>——原本藏在溢出菜单和长按里的功能全部升到一级', '章节行只留“读”：已读/在读状态、批注数；插入/删除/重排收进行尾 ⋯'], why: '这本书的 AI 能力（人物卡、大纲、番外、文字游戏）都是<b>围绕“这一本书”</b>的，所以按书组织，而不是按功能散落在各处。', try: '切 5 个页签；点「倒序」；点任意章节进入阅读。', before: 'chapter-list' },
    'book.people': { t: '作品页 · 人物', b: ['人物卡网格：立绘位、姓名、性别、年龄职业、别名', '「新建人物卡」与「让 AI 梳理人物」并排'], why: '人物卡是写作 Agent 的记忆载体，也是读者的“人物辞典”（类似 Kindle X-Ray）。', try: '非原创书切到这里会看到 AI 引导空态。', before: null },
    'book.lore': { t: '作品页 · 设定', b: ['大纲按卷展示，带 已写 / 规划中 状态与一句话梗概', '背景设定条目化（地点 / 器物 / 事件）'], why: '大纲与背景设定之前是两个纯 Markdown 编辑器入口，读者看不出“写到哪了”。', try: '', before: null },
    'book.side': { t: '作品页 · 番外', b: ['番外列表：挂载锚点章、章数、连载状态、一键阅读', '「让 AI 写一个番外」直接拉起伴读'], why: '番外是这本书的衍生内容，归属在作品页比藏在阅读器 ⋮ 菜单更符合心智。', try: '', before: null },
    'book.play': { t: '作品页 · 互动', b: ['由本书改编的<b>文字游戏</b>入口 + 基于本书新建'], why: '文字游戏本就“改编自某本书”，在书里也要有入口。', try: '点「继续」进入游戏。', before: null },
    'reader': { t: '阅读器 · 沉浸态', b: ['<b>真分页</b>：按行度量切页，段落跨页自动顶格、两端对齐', '点击 <b>左 30% / 右 30%</b> 翻页，中间呼出菜单；左右滑动可拖拽翻页', '底边<b>发丝进度线</b>；底部「✦ 伴读」胶囊常驻，随时拉起 AI'], why: '阅读器是产品的心脏。现状是竖向无限滚动（代码确认无 PageView、无点击分区）——长篇网文读者最习惯的“翻页 + 点屏幕换页”完全缺席。', try: '点屏幕<b>右/左侧</b>翻页、<b>按住拖动</b>感受跟手翻页、点<b>中间</b>呼出菜单。', before: 'reader-immersive' },
    'reader.chrome': { t: '阅读器 · 菜单态', b: ['顶栏：返回 / 章名 / <b>书签</b> / 更多', '底栏五件套：<b>目录 · 日夜间 · Aa · 书签 · 伴读</b>', '底栏上方<b>章节滑杆</b>：第 N 章 + 全书百分比，拖动跳章'], why: '对标微信读书 / Kindle / 静读：翻页、目录、日夜、排版、AI <b>全部 1 步直达</b>。现状调一个字号要 4 步且点了确定才生效。', try: '拖动滑杆跳章；点书签图标；点太阳/月亮切夜间。', before: 'reader' },
    'reader.toc': { t: '目录抽屉', b: ['左侧抽屉，两个页签：<b>目录</b> / <b>书签 · 笔记</b>', '章节行标出在读、已读、批注数；笔记行可点<b>回跳原文</b>'], why: '书签/划线/笔记在现状里<b>不存在</b>（仅有段落标注且无列表）。它们是深度读者的刚需，也是 AI 批注的载体。', try: '切到「书签 · 笔记」，点一条笔记跳回原文。', before: 'chapter-list' },
    'reader.aa': { t: 'Aa 面板', b: ['三个页签 <b>字体 / 版式 / 翻页</b>，共 12 项设置', '<b>即改即见</b>：字号 ±、字体、行距、字距、边距、背景全部实时重排正文，无“确定”按钮', '6 种背景（纸白/米黄/护眼/水墨/夜间/纯黑）；翻页方式 5 选 1；设置按书记忆，可设为默认'], why: '排版自由度是阅读器的核心竞争力。现状只有 3 个滑杆，且要 4 步才能改一次字号。', try: '点 A−/A＋ 看正文实时重排；换字体、行距、背景；切到「翻页」换覆盖/平移/滚动。', before: 'reader-settings' },
    'reader.sel': { t: '划词菜单', b: ['长按正文<b>智能选整句</b>，浮出胶囊菜单：<b>复制 · 划线 · 想法 · 翻译 · 问 AI · 改写</b>', '划线/想法落到正文，页边出现笔记标记；点标记可回看、删除或问 AI', '「问 AI」带着选中内容拉起伴读；「改写」加入本章批注'], why: '现状长按段落只能写一条个人标注。划词是阅读中最高频的交互，也是 AI 能力最自然的入口——<b>琥珀色即 AI</b>，在菜单里一眼可辨。', try: '在正文上<b>长按</b>；点「划线」「问 AI」；点已有下划线看批注气泡。', before: 'annotation' },
    'ai.reader': { t: 'AI 伴读 · 半屏', b: ['<b>底部面板</b>取代模态弹窗：半屏时上方正文仍在，<b>边读边聊</b>', '快捷动作 chips：<b>本章概要 / 前情提要 / 梳理人物 / 写番外 / 续写</b>', '工具过程折叠成一行<b>人话</b>（“读 第 2 章”），点开才看细节；结果用卡片（概要、人物、跳转）'], why: '现状的对话是盖住 80% 屏幕的弹窗，工具卡直接显示 <code>save_chapter</code> 和转义 JSON——那是开发者控制台。AI 是这个产品最大的差异点，必须像“伴读”而不是像“终端”。', try: '拖/点把手切全屏；点「本章概要」看流式输出与过程折叠；点「写个番外」走提问卡。', before: 'chat-reader' },
    'ai.full': { t: 'AI 伴读 · 全屏', b: ['全屏态留出状态栏；输入框回车发送、Shift+回车换行', '生成中发送键变<b>停止</b>；需要你拍板时用<b>提问卡</b>（单选即答）'], why: '“回滚至此”“每条消息时间戳”“新建会话 +”等低频控件从主界面退到历史面板。', try: '点「写个番外」→ 选一个选项 → 观察步骤逐个完成、正文逐字出现、结果卡片可跳转。', before: 'chat-writing' },
    'ai': { t: 'AI 伴读 · 独立入口', b: ['从书架「伴读」或空态「用 AI 写一本」进入，全屏打开'], why: '去掉全局悬浮球后，AI 仍有固定的、不遮挡内容的入口。', try: '', before: 'chat-empty' },
    'find': { t: '找书', b: ['<b>搜索框</b>（书名/作者/粘贴网址）+ 常用站点 + 最近访问', '把“浏览器”重新定义为“<b>找书</b>”：目标是把书加进来，浏览器只是手段'], why: '现状浏览器首页是 360 搜索，添加小说靠两个悬浮方块，没有站点与历史管理。', try: '点任一站点进入网页态。', before: 'browser' },
    'web': { t: '找书 · 网页态', b: ['识别到小说后，底部自动出现<b>「加入书架」</b>主按钮与识别结果卡', '网页原样渲染；地址栏带锁标与域名'], why: '“发现小说 → 一键加入”是找书页唯一要顺的流程。', try: '点「加入书架」，回到书架看提示。', before: 'browser' },
    'game': { t: '文字游戏', b: ['存档卡片：氛围封面、改编来源、状态、上次游玩', '「新建游戏」在右上角，不再与列表抢空间'], why: '文字游戏是产品特色，保留一级 Tab，但首页要有“作品感”。', try: '点卡片进入游戏。', before: 'textgame' },
    'game.play': { t: '文字游戏 · 游玩', b: ['剧本式排版：叙述 / 对白 / 你的选择 / 命运骰子分层呈现', '选项卡逐条入场，选中即锁定；输入框直接写行动'], why: '沿用现有文字游戏能力，只重做视觉层级。', try: '选一个选项，看剧情推进。', before: null },
    'me': { t: '我的', b: ['顶部 <b>AI 供应商状态卡</b>：当前供应商·模型·连接状态，一眼可见', '分组：阅读 / 创作 / 数据 / 关于；主题模式直接内联切换'], why: 'BYOK 之后“AI 通不通”是用户最关心的状态；现状它与“修复数据库”平级躺在列表里。', try: '点顶部卡片进供应商管理；右侧切亮/暗/跟随。', before: 'settings' },
    'me.providers': { t: 'AI 供应商', b: ['每张卡：当前使用标识、模型数、缓存时间', '沿用 BYOK 设计稿的交互（预设 / 测试 / 拉模型）'], why: '功能不变，纳入新设计系统。', try: '点「＋」或任一卡片。', before: null },
    'me.provider.edit': { t: 'AI 供应商 · 编辑', b: ['预设 chips、Key 掩码、测试连接、拉取模型', '“已长期缓存，仅手动刷新时更新”的缓存说明直接呈现在模型列表下'], why: '与 v3.3.0 的模型长期缓存策略一致。', try: '点「拉取模型」「测试连接」。', before: null },
    'me.aa': { t: '默认阅读设置', b: ['与阅读器内 Aa 面板同一组件'], why: '一处实现，两处使用。', try: '', before: null },
    'book.menu': { t: '作品页 · 更多', b: ['编辑书名 / 封面 / 刷新目录 / 缓存管理'], why: '', try: '', before: null },
  };
  const GROUPS = [['书架', ['shelf', 'shelf.menu']], ['作品页', ['book', 'book.people', 'book.lore', 'book.side', 'book.play']], ['阅读器', ['reader', 'reader.chrome', 'reader.toc', 'reader.aa', 'reader.sel']], ['AI 伴读', ['ai.reader', 'ai.full', 'ai']], ['找书', ['find', 'web']], ['文字游戏', ['game', 'game.play']], ['我的', ['me', 'me.providers', 'me.provider.edit']]];
  let cur = '', compare = false, IMG = W.IMG || {};

  function reset(tab) {
    const a = $('#app'); S_reset();
    function S_reset() {
      W.closeMenu(); W.closeDrawer(); W.closePop(); const s = $('#sheet'); s.classList.remove('on'); s.className = 'sheet'; s.innerHTML = '';
      W.S.ai.stream = null; W.S.ai.open = false; $('#ai').classList.remove('on'); W.syncMask();
      $$('.layer', a).forEach(l => l.remove()); W.S.layers = []; $('.tabbar', a).classList.remove('hid'); $('.status', a).classList.remove('hid'); delete a.dataset.rt;
      W.S.ai.msgs = []; W.S.r && (W.S.r.chrome = false); if (W.S.r) { W.S.r.id = 'b1'; W.S.r.ch = 1; W.S.r.marks = []; W.S.r.bm = []; W.S.r.sel = null; }
      $('#selbar').classList.remove('open'); W.R.reset && W.R.reset();
    }
    Object.assign(W.S.shelf, { filter: 'all', view: 'grid', q: '', searching: false, sort: 'recent' }); W.S.book.rev = false; W.reShelf();
    W.setTab(tab || 'shelf');
  }
  const reader = (chrome) => { reset('shelf'); W.R.open('b1'); if (chrome) W.R.chrome(true); };
  const DEMO = {
    shelf: () => reset('shelf'), 'shelf.menu': () => { reset('shelf'); W.acts['book-menu']({ id: 'b1' }); },
    book: () => { reset('shelf'); W.acts.book({ id: 'b1' }); }, 'book.people': () => { reset('shelf'); W.acts.book({ id: 'b1' }); W.acts['book-tab']({ v: 'people' }); }, 'book.lore': () => { reset('shelf'); W.acts.book({ id: 'b1' }); W.acts['book-tab']({ v: 'lore' }); }, 'book.side': () => { reset('shelf'); W.acts.book({ id: 'b1' }); W.acts['book-tab']({ v: 'side' }); }, 'book.play': () => { reset('shelf'); W.acts.book({ id: 'b1' }); W.acts['book-tab']({ v: 'play' }); },
    reader: () => reader(false), 'reader.chrome': () => reader(true), 'reader.toc': () => { reader(true); W.acts['r-toc'](); }, 'reader.aa': () => { reader(false); W.acts['r-aa'](); }, 'reader.sel': () => { reader(false); setTimeout(() => W.R.demoSelect && W.R.demoSelect(), 520); },
    'ai.reader': () => { reader(false); setTimeout(() => { const A = W.ai, s = A.specs.summary; A.seed({ ctx: 'reader', size: 'half' }, [A.u('本章概要', 'd1'), A.static({ steps: s.steps, blocks: s.blocks.slice(0, 1) }, ['recap'], 'd2')]); }, 60); },
    'ai.full': () => { reader(false); setTimeout(() => { const A = W.ai; A.seed({ ctx: 'reader', size: 'full' }, [A.u('本章概要', 'd1'), A.static(A.specs.summary, null, 'd2'), A.u('写个番外', 'd3'), A.ask('d4')]); }, 60); }, ai: () => { reset('shelf'); W.ai.open({ ctx: 'shelf', size: 'full' }); },
    find: () => reset('find'), web: () => { reset('find'); W.webOpen(); }, game: () => reset('game'), 'game.play': () => { reset('game'); W.acts['game-play']({ id: 'g1' }); },
    me: () => reset('me'), 'me.providers': () => { reset('me'); W.acts.providers(); }, 'me.provider.edit': () => { reset('me'); W.acts.providers(); setTimeout(() => W.acts['prov-edit']({ v: 'p1' }), 500); },
  };
  function detect() {
    if ($('#menu').classList.contains('open')) return W.S.layers.includes('book') ? 'book.menu' : 'shelf.menu';
    if ($('#pop').className.includes('open') || $('#selbar').classList.contains('open')) return 'reader.sel';
    const TOP = () => W.S.layers[W.S.layers.length - 1];
    if ($('#sheet').classList.contains('on')) return TOP() === 'reader' ? 'reader.aa' : TOP() === 'prov' ? 'me.provider.edit' : 'me.aa';
    if ($('#drawer').classList.contains('on')) return 'reader.toc';
    if (W.S.ai.open) return W.S.ai.ctx === 'reader' ? (W.S.ai.size === 'full' ? 'ai.full' : 'ai.reader') : 'ai';
    const L = W.S.layers, T = TOP(); if (T === 'play') return 'game.play'; if (T === 'web') return 'web'; if (T === 'prov') return 'me.providers'; if (T === 'reader') return W.S.r.chrome ? 'reader.chrome' : 'reader'; if (T === 'book') return W.S.book.tab === 'toc' ? 'book' : 'book.' + W.S.book.tab;
    return W.S.tab;
  }
  function notes(k) {
    const n = NOTES[k] || { t: k, b: [], why: '' }; const box = $('#scrNotes');
    box.innerHTML = `<h4>${n.t}<span class="mono" style="font-size:11px;color:var(--ink-3);font-weight:400">${k}</span></h4><ul>${n.b.map(x => `<li>${x}</li>`).join('')}</ul>${n.why ? `<div class="why"><b>为什么</b>　${n.why}</div>` : ''}${n.try ? `<div class="try"><b>试试看：</b>${n.try}</div>` : ''}<div class="links">${n.before && IMG[n.before] ? `<button data-doc="compare">${compare ? '隐藏现状对比' : '并排看现状'}</button>` : ''}<button data-doc="reopen">重置此页</button></div>`;
    $$('#scrIndex button').forEach(b => b.classList.toggle('on', b.dataset.demo === k));
    const bw = $('#beforeWrap'); const has = compare && n.before && IMG[n.before];
    if (has) $('#beforeImg').src = IMG[n.before]; bw.hidden = !has; fit();
  }
  W.onScreen = () => { const k = detect(); if (k !== cur) { cur = k; notes(k); } };
  W.demo = name => { const d = DEMO[name] || DEMO.shelf; d(); };
  W.docTheme = dark => { document.documentElement.dataset.theme = dark ? 'dark' : 'light'; $$('.theme-fab, [data-doc="theme"]').forEach(b => b.dataset.dark = dark ? '1' : ''); const f = $('#themeFab'); if (f) f.innerHTML = `${dark ? '☀' : '☾'} ${dark ? '亮色' : '暗色'}`; };

  /* 缩放：让 390×844 的原型适配视口高度 */
  function fit() {
    const sc = $('#phonesScale'); if (!sc) return; const bw = $('#beforeWrap');
    const n = bw && !bw.hidden ? 2 : 1; const w = n === 2 ? 412 + 28 + 300 : 412; const h = 866;
    const st = $('#stage').getBoundingClientRect().width; const panelW = 400; const avail = Math.max(330, Math.min(window.innerWidth * 0.42, st - panelW - 48));
    const s = Math.max(.42, Math.min(1, (window.innerHeight - 150) / h, avail / w));
    sc.style.transform = `scale(${s})`; sc.style.width = (w * s) + 'px'; sc.style.height = (h * s + 30) + 'px';
  }
  function bind() {
    $('#scrIndex').innerHTML = GROUPS.map(([g, ks]) => `<div class="g">${g}</div>${ks.map(k => `<button data-demo="${k}">${NOTES[k] ? NOTES[k].t.replace(/^[^·]*·\s*/, '') : k}</button>`).join('')}`).join('');
    $('#scrIndex').addEventListener('click', e => { const b = e.target.closest('[data-demo]'); if (b) W.demo(b.dataset.demo); });
    document.addEventListener('click', e => {
      const d = e.target.closest('[data-demo],[data-doc]'); if (!d) return;
      if (d.dataset.demo) { W.demo(d.dataset.demo); const p = $('#proto'); if (p && !p.contains(e.target)) p.scrollIntoView({ behavior: 'smooth', block: 'start' }); }
      if (d.dataset.doc === 'compare') { compare = !compare; notes(cur); }
      if (d.dataset.doc === 'reopen') { W.demo(cur); }
      if (d.dataset.doc === 'to') { const t = document.querySelector(d.dataset.href); if (t) t.scrollIntoView({ behavior: 'smooth', block: 'start' }); }
      if (d.dataset.doc === 'theme') { W.S.mode = W.S.dark ? 'light' : 'dark'; W.dark(!W.S.dark); if (W.S.tab === 'me' && !W.S.layers.length) W.meBack(); }
    });
    window.addEventListener('resize', fit);
    /* 目录高亮 + 阅读进度 */
    const links = $$('.toc a'); const secs = links.map(a => document.querySelector(a.getAttribute('href')));
    const io = new IntersectionObserver(es => { es.forEach(x => { if (x.isIntersecting) links.forEach(a => a.classList.toggle('on', a.getAttribute('href') === '#' + x.target.id)); }); }, { rootMargin: '-20% 0px -70% 0px' });
    secs.forEach(s => s && io.observe(s));
    window.addEventListener('scroll', () => { const h = document.documentElement; $('#docprogress').style.width = (h.scrollTop / (h.scrollHeight - h.clientHeight) * 100) + '%'; }, { passive: true });
  }
  W.start = () => { $$('img[data-img]').forEach(i => { if (IMG[i.dataset.img]) i.src = IMG[i.dataset.img]; }); const id = $('#iconsDemo'); if (id) id.innerHTML = ['book', 'search', 'spark', 'toc', 'sun', 'moon', 'bookmark', 'highlight', 'note', 'translate', 'copy', 'send', 'stop', 'history', 'refresh', 'chevron-right', 'check', 'plus', 'game', 'globe', 'user', 'layers', 'branch'].map(n => `<svg viewBox="0 0 24 24"><use href="#i-${n}"/></svg>`).join(''); W.renderTabs(); W.initEvents(); $('#tabbar').innerHTML = [['shelf', 'book', '书架'], ['find', 'globe', '找书'], ['game', 'game', '文字游戏'], ['me', 'user', '我的']].map(([k, i, n]) => `<button class="tab ${k === 'shelf' ? 'on' : ''}" data-tab="${k}" data-act="tab" data-v="${k}">${W.ic(i)}<span>${n}</span></button>`).join(''); bind(); fit(); W.docTheme(false); W.onScreen(); };
  /* Aa 步进按钮点击后不丢焦点区域：面板每次重绘后保持滚动位置 */
  const boot = () => { try { W.start(); W.booted = true; } catch (e) { W.bootError = (e && e.stack) || String(e); console.error(e); } };
  if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded', boot); else boot();
})(window.WR);
