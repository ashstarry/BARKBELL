/* BARKBELL site: language, the cover, reveals, the character select with the coaches' own voices, scroll-linked
   motion everywhere (parallax, tape, pinned pack burst, page peel, door), pressable phone and watch screens, holo foil,
   caption flips, click sound words. One requestAnimationFrame loop reads scroll once per frame and writes transforms,
   individual translate/rotate or CSS custom properties only. No libraries, no network beyond this site's own files. */
(function () {
  const $ = (s, r = document) => r.querySelector(s), $$ = (s, r = document) => [...r.querySelectorAll(s)];
  const root = document.documentElement;
  const calm = root.classList.contains('calm');
  const sda = root.classList.contains('sda');
  const clamp = (v, a = 0, b = 1) => Math.min(b, Math.max(a, v));
  const ease = t => 1 - Math.pow(1 - t, 3);
  const back = t => { const c = 1.6; return 1 + (c + 1) * Math.pow(t - 1, 3) + c * Math.pow(t - 1, 2); };
  const seg = (p, a, b) => clamp((p - a) / (b - a));
  const lerp = (a, b, t) => a + (b - a) * t;
  let vw = innerWidth, vh = innerHeight, cycleIdx = 0;

  /* ---------- indices for staggered CSS ---------- */
  $$('.pop').forEach((e, i) => e.style.setProperty('--i', i));
  $$('.tabs button').forEach((e, i) => e.style.setProperty('--i', i));
  $$('.thumbs img').forEach((e, i) => e.style.setProperty('--n', i));
  $$('.copy li').forEach((e, i) => e.style.setProperty('--i', i));
  $$('.meter .tag').forEach((e, i) => e.style.setProperty('--j', i));

  /* ---------- crackle: clusters of ink dots around a centre ---------- */
  function crackle(svg, n, r0, r1, seed, size = 1) {
    let s = seed;
    const rnd = () => (s = (s * 9301 + 49297) % 233280) / 233280;
    const vb = svg.viewBox.baseVal, sx = vb.width / 200, sy = vb.height / 200;
    let out = '';
    for (let k = 0; k < n; k++) {
      const a = (k / n) * Math.PI * 2 + rnd() * .35, r = r0 + rnd() * (r1 - r0);
      const cx = Math.cos(a) * r * sx, cy = Math.sin(a) * r * sy, big = (4 + rnd() * 5) * size;
      let g = `<circle cx="${cx.toFixed(1)}" cy="${cy.toFixed(1)}" r="${big.toFixed(1)}"/>`;
      const m = 3 + Math.floor(rnd() * 4);
      for (let j = 1; j <= m; j++) {
        const d = big + j * (2.6 + rnd() * 2.4) * size, aa = a + (rnd() - .5) * 1.2;
        g += `<circle cx="${(cx + Math.cos(aa) * d).toFixed(1)}" cy="${(cy + Math.sin(aa) * d).toFixed(1)}" r="${Math.max(.6 * size, big * (1 - j / (m + 1)) * .7).toFixed(1)}"/>`;
      }
      out += `<g style="--d:${(rnd()).toFixed(2)}">${g}</g>`;
    }
    svg.innerHTML = out;
  }
  $$('.cover-fx .crackle').forEach(s => crackle(s, 16, 74, 98, 7, .38));
  $$('.stage .crackle').forEach(s => crackle(s, 16, 46, 80, 3, .8));

  /* ---------- language ---------- */
  const ES = window.BB_ES || {}, CO = window.BB_COACHES || {}, SC = window.BB_SCREEN || {};
  const tEls = $$('[data-t]');
  tEls.forEach(el => el._en = el.innerHTML);
  const EN_TITLE = document.title, ES_TITLE = 'BARKBELL · Tu app de gimnasio te trata demasiado bien. BARKBELL no.';
  let lang = 'en', current = 'mack';
  const T = k => { const el = tEls.find(e => e.dataset.t === k); return lang === 'es' ? (ES[k] || '') : (el ? el._en : ''); };
  function pickLang() {
    const q = new URLSearchParams(location.search).get('lang');
    if (q === 'es' || q === 'en') return q;
    return (navigator.languages || [navigator.language || 'en']).some(l => /^es\b/i.test(l)) ? 'es' : 'en';
  }
  function setLang(l) {
    stopVoice();
    lang = l; root.lang = l;
    tEls.forEach(el => { const v = l === 'es' ? ES[el.dataset.t] : el._en; if (v != null && el.innerHTML !== v) el.innerHTML = v; });
    $$('img[data-img]').forEach(im => { const src = `img/scr-${l}-${im.dataset.img}.webp`; if (!im.src.endsWith(src)) im.src = src; });
    document.title = l === 'es' ? ES_TITLE : EN_TITLE;
    $$('.w').forEach(w => w.setAttribute('data-g', w.textContent));
    $$('.run').forEach(r => { const s = r.firstElementChild; r.innerHTML = ''; for (let k = 0; k < 4; k++) r.appendChild(s.cloneNode(true)); r._w = 0; });
    showCoach(current, false);
    $$('.screen').forEach(buildScreen);
    cycleIdx = 0; const c = $('[data-cycle]'); if (c) c.textContent = T('st.1');
  }

  /* ---------- the coaches' voices: only on a tap, never on their own ---------- */
  const V = { ctx: null, el: null, an: null, data: null, targets: [], raf: 0 };
  function stopVoice() {
    if (V.el) { V.el.pause(); V.el = null; }
    cancelAnimationFrame(V.raf);
    V.targets.forEach(t => { t.classList.remove('talking'); t.style.setProperty('--amp', 0); });
    V.targets = [];
  }
  function speak(src, targets) {
    stopVoice();
    const a = new Audio(src);
    V.el = a; V.targets = targets.filter(Boolean); V.an = null;
    try {
      const C = window.AudioContext || window.webkitAudioContext;
      if (C) {
        if (!V.ctx) V.ctx = new C();
        const s = V.ctx.createMediaElementSource(a), an = V.ctx.createAnalyser();
        an.fftSize = 512; s.connect(an); an.connect(V.ctx.destination);
        V.an = an; V.data = new Uint8Array(an.fftSize);
        if (V.ctx.state === 'suspended') V.ctx.resume();
      }
    } catch (e) { V.an = null; }
    V.targets.forEach(t => t.classList.add('talking'));
    a.addEventListener('ended', stopVoice);
    a.play().catch(stopVoice);
    let sm = 0;
    const tick = now => {
      if (!V.el) return;
      let amp;
      if (V.an) {
        V.an.getByteTimeDomainData(V.data);
        let sum = 0; for (let i = 0; i < V.data.length; i++) { const d = (V.data[i] - 128) / 128; sum += d * d; }
        amp = clamp(Math.sqrt(sum / V.data.length) * 4.5);
      } else amp = .45 + .35 * Math.sin(now / 70);
      sm += (amp - sm) * .45;
      const v = calm ? 0 : sm.toFixed(3);
      V.targets.forEach(t => t.style.setProperty('--amp', v));
      V.raf = requestAnimationFrame(tick);
    };
    V.raf = requestAnimationFrame(tick);
  }

  /* ---------- roster: character select ---------- */
  const sel = $('.sel'), fig = $('.fig', sel), figImg = $('img', fig), tabs = $$('.tabs button');
  let userPicked = false, nextLine = 1;
  function showCoach(c, animate) {
    if (c !== current) stopVoice();
    current = c; nextLine = 1;
    const d = (CO[c] || {})[lang]; if (!d) return;
    tabs.forEach(b => b.setAttribute('aria-selected', b.dataset.c === c ? 'true' : 'false'));
    const name = c[0].toUpperCase() + c.slice(1);
    $('[data-name]', sel).textContent = name;
    $('[data-role]', sel).textContent = d.role;
    $('[data-sfx]', sel).textContent = d.sfx;
    $('[data-q1] span', sel).textContent = d.q1;
    $('[data-q2] span', sel).textContent = d.q2;
    figImg.srcset = `img/coach-${c}.webp 600w, img/coach-${c}-l.webp 900w`;
    figImg.src = `img/coach-${c}.webp`;
    figImg.alt = name; fig.setAttribute('aria-label', (lang === 'es' ? 'Escuchar a ' : 'Hear ') + name);
    if (animate && !calm) { sel.classList.remove('swap'); void sel.offsetWidth; sel.classList.add('swap'); }
  }
  tabs.forEach(b => b.addEventListener('click', () => { userPicked = true; if (b.dataset.c !== current) showCoach(b.dataset.c, true); }));
  $('.tabs').addEventListener('keydown', e => {
    if (e.key !== 'ArrowRight' && e.key !== 'ArrowLeft') return;
    const i = tabs.findIndex(b => b.dataset.c === current), n = tabs[(i + (e.key === 'ArrowRight' ? 1 : 3)) % 4];
    n.focus(); n.click();
  });
  $$('[data-say]').forEach(el => el.addEventListener('click', e => {
    e.stopPropagation(); userPicked = true;
    const k = el.dataset.say;
    if (k === 'care') { const tile = el.closest('.t-care'); speak(`audio/vera-care-${lang}.m4a`, [$('.balloon', tile), $('.fig', tile)]); return; }
    const n = el === fig ? nextLine : +k;
    nextLine = n === 1 ? 2 : 1;
    speak(`audio/${current}-${n}-${lang}.m4a`, [$(n === 1 ? '[data-q1]' : '[data-q2]', sel), fig]);
  }));
  // keep the roster alive: until someone picks or taps, the next coach steps up every few seconds while it is on screen
  let rosterSeen = false;
  if (!calm) setInterval(() => {
    if (userPicked || !rosterSeen || document.hidden || V.el) return;
    const r = sel.getBoundingClientRect(); if (r.top > vh * .75 || r.bottom < vh * .25) return;
    const i = tabs.findIndex(b => b.dataset.c === current);
    showCoach(tabs[(i + 1) % 4].dataset.c, true);
  }, 5200);

  /* ---------- pressable screens: light, fake, just fun ---------- */
  const fmtW = (w, dec) => (Number.isInteger(w) ? String(w) : w.toFixed(1)).replace('.', dec);
  const mmss = s => `${Math.floor(s / 60)}:${String(s % 60).padStart(2, '0')}`;
  const hms = s => [Math.floor(s / 3600), Math.floor(s / 60) % 60, s % 60].map(n => String(n).padStart(2, '0')).join(':');
  const timers = [];
  setInterval(() => timers.forEach(f => f()), 1000);
  function toast(scr, text) {
    if (calm) return;
    const t = document.createElement('b'); t.className = 'toast'; t.textContent = text; scr.appendChild(t);
    setTimeout(() => t.remove(), 1000);
  }
  function press(h) { h.classList.remove('press'); void h.offsetWidth; h.classList.add('press'); }
  function buildScreen(scr) {
    const img = $('img', scr), kind = scr.dataset.screen, S = SC[lang] || SC.en;
    $$('.ov,.hot,.flipper,.toast', scr).forEach(e => e.remove());
    if (scr._timer) { const i = timers.indexOf(scr._timer); if (i >= 0) timers.splice(i, 1); scr._timer = null; }
    const W = +img.getAttribute('width'), H = +img.getAttribute('height');
    const place = (el, r) => { el.style.left = r[0] / W * 100 + '%'; el.style.top = r[1] / H * 100 + '%'; el.style.width = (r[2] - r[0]) / W * 100 + '%'; el.style.height = (r[3] - r[1]) / H * 100 + '%'; return el; };
    const ov = (r, css, text, cls = '') => { const e = place(document.createElement('b'), r); e.className = 'ov ' + cls; Object.assign(e.style, css); if (text != null) e.textContent = text; e.hidden = true; scr.appendChild(e); return e; };
    const show = (e, text) => { if (text != null) e.textContent = text; e.hidden = false; e.classList.remove('bump'); void e.offsetWidth; e.classList.add('bump'); };
    const hot = (r, label, fn) => { const b = place(document.createElement('button'), r); b.type = 'button'; b.className = 'hot'; b.setAttribute('aria-label', label); b.addEventListener('click', e => { e.stopPropagation(); press(b); fn(b); }); scr.appendChild(b); return b; };
    // a strip of the screenshot itself, moved somewhere else (to restyle a row exactly as the app draws it)
    const copy = (src, dstY) => { const e = place(document.createElement('b'), [src[0], dstY, src[2], dstY + (src[3] - src[1])]); e.className = 'ov copy';
      e.style.backgroundImage = `url(${img.currentSrc || img.src})`; e.style.backgroundSize = `${W / (src[2] - src[0]) * 100}% ${H / (src[3] - src[1]) * 100}%`;
      e.style.backgroundPosition = `${src[0] / (W - (src[2] - src[0])) * 100}% ${src[1] / (H - (src[3] - src[1])) * 100}%`; e.hidden = true; scr.appendChild(e); return e; };
    const fs = px => (px / W * 100).toFixed(2) + 'cqw';
    const set = S.set, es = lang === 'es';

    if (kind === 'logger') {
      const dy = es ? 23 : 0, card = '#16151C';
      // the session clock keeps running
      let secs = 14 * 60 + 26;
      const clock = ov([89, 88, 252, 130], { background: '#0D0C11', fontSize: fs(29.5) }, hms(secs), 'mono'); clock.hidden = false;
      scr._timer = () => { secs++; clock.textContent = hms(secs); }; timers.push(scr._timer);
      const done = ov([94, 131, 345, 153], { background: '#0D0C11', font: `600 ${fs(19)}/1 Barlow`, color: '#A6A5AE', justifyContent: 'flex-start' });
      const ROW1 = [40, 783 + dy, 560, 849 + dy], ROW2 = [40, 851 + dy, 560, 917 + dy], R2 = 851 + dy, R3 = 919 + dy;
      const row2 = copy(ROW1, R2), row3done = copy(ROW1, R3), row3ring = copy(ROW2, R3);
      const badge = (y, n) => ov([64, y + 15, 101, y + 53], { background: '#23242A', font: `700 ${fs(22)}/1 Barlow` }, n);
      const last = (y, t) => ov([116, y + 13, 226, y + 56], { background: card, font: `600 ${fs(19)}/1 Barlow`, color: '#8E8D96' }, t);
      const b2 = badge(R2, '2'), l2 = last(R2, '195×8'), b3a = badge(R3, '3'), l3a = last(R3, '195×7'), b3b = badge(R3, '3'), l3b = last(R3, '195×7');
      [b3a, l3a, b3b, l3b, b2, l2].forEach(e => e.style.zIndex = 2);
      let w = 205, step = 0;
      const wcell = ov([247, 862 + dy, 345, 907 + dy], { background: '#fff', color: '#0D0C11', font: `700 ${fs(30)}/1 Barlow` });
      const wcell3 = ov([247, 930 + dy, 345, 975 + dy], { background: '#fff', color: '#0D0C11', font: `700 ${fs(30)}/1 Barlow`, zIndex: 3 });
      const reset = () => { [row2, row3done, row3ring, b2, l2, b3a, l3a, b3b, l3b, done, wcell, wcell3].forEach(e => e.hidden = true); step = 0; w = 205; check.style.top = (855 + dy) / H * 100 + '%'; wHot.style.top = (857 + dy) / H * 100 + '%'; };
      const check = hot([481, 855 + dy, 547, 914 + dy], es ? 'Anotar serie' : 'Log set', () => {
        if (step === 0) {
          show(row2); show(b2); show(l2); show(row3ring); show(b3b); show(l3b); wcell.hidden = true;
          show(done, S.done.replace('{n}', 3).replace('{lb}', (2720 + w * 8).toLocaleString('en-US')));
          check.style.top = (923 + dy) / H * 100 + '%'; wHot.style.top = (925 + dy) / H * 100 + '%'; w = 205; step = 1; toast(scr, es ? '¡ANOTADA!' : 'LOGGED!');
        } else if (step === 1) {
          row3ring.hidden = b3b.hidden = l3b.hidden = wcell3.hidden = true; show(row3done); show(b3a); show(l3a);
          show(done, S.done.replace('{n}', 4).replace('{lb}', (2720 + 205 * 8 + w * 8).toLocaleString('en-US')));
          step = 2; toast(scr, es ? '¡LISTO!' : 'DONE!');
        } else reset();
      });
      const wHot = hot([241, 857 + dy, 351, 912 + dy], es ? 'Subir peso' : 'Add weight', () => {
        if (step > 1) return;
        w += 5; show(step === 0 ? wcell : wcell3, String(w));
      });
      // swap the machine: the picture flips to another move
      const fl = place(document.createElement('div'), [27, 255, 574, 615]); fl.className = 'flipper';
      fl.innerHTML = '<div class="card3d"><i class="face2"></i></div>'; $('.face2', fl).style.backgroundImage = 'url(img/ex-dumbbell-goblet-squat.webp)'; scr.appendChild(fl);
      const title = ov(es ? [40, 626, 496, 712] : [40, 630, 496, 684], { background: card, flexDirection: 'column', alignItems: 'flex-start', justifyContent: 'center', gap: '.25em', textAlign: 'left' });
      title.innerHTML = `<span style="font:400 ${fs(es ? 26 : 31)}/1 Anton;color:#fff;white-space:normal">${S.swap}</span><span style="font:700 ${fs(17)}/1 Barlow;color:#F2675A;letter-spacing:.04em">${S.mus}</span>`;
      hot(es ? [501, 642, 557, 694] : [501, 628, 557, 682], es ? 'Cambiar ejercicio' : 'Swap exercise', () => { fl.classList.toggle('on'); title.hidden = !fl.classList.contains('on'); });
    }

    if (kind === 'lock') {
      const unit = es ? 2.5 : 5; let w = es ? 92.5 : 205, reps = 8, n = 1, rest = 8;
      const wv = ov([90, 848, 150, 892], { background: '#16151C', font: `400 ${fs(26)}/1 Anton` });
      const rv = ov([262, 848, 296, 892], { background: '#16151C', font: `400 ${fs(26)}/1 Anton` });
      const chip = ov([187, 797, es ? 274 : 263, 823], { background: '#ECECD1', color: '#0D0C11', font: `400 ${fs(14.5)}/1 Anton`, letterSpacing: '.04em' });
      const timer = ov([274, 900, 354, 950], { background: '#000', color: '#F1EFDF', font: `400 ${fs(34)}/1 Anton` }, mmss(rest));
      const slots = [0, 1, 2].map(k => ov([389 + k * 21.5, 799, 407 + k * 21.5, 821], { background: 'var(--lime)', borderRadius: '3px' }));
      let live = false;
      scr._timer = () => { if (!live) return; if (rest > 0) { rest--; timer.textContent = mmss(rest); timer.hidden = false; } }; timers.push(scr._timer);
      scr._start = () => { live = true; };
      hot([34, 836, 86, 894], '−', () => { w = Math.max(unit, w - unit); show(wv, fmtW(w, '.')); });
      hot([150, 836, 204, 894], '+', () => { w += unit; show(wv, fmtW(w, '.')); });
      hot([210, 836, 262, 894], '−', () => { reps = Math.max(1, reps - 1); show(rv, String(reps)); });
      hot([294, 836, 346, 894], '+', () => { reps = Math.min(20, reps + 1); show(rv, String(reps)); });
      hot([354, 832, 450, 952], es ? 'Anotar' : 'Log', () => {
        if (n >= 4) { n = 1; slots.forEach(s => s.hidden = true); chip.hidden = true; rest = 8; timer.textContent = mmss(rest); toast(scr, es ? '¡OTRA VEZ!' : 'AGAIN!'); return; }
        show(slots[n - 1]); n++; show(chip, set.replace('{n}', n)); rest = 90; show(timer, mmss(rest)); live = true;
        toast(scr, es ? '¡ANOTADA!' : 'LOGGED!');
      });
    }

    if (kind === 'watch') {
      const unit = es ? 2.5 : 5; let w = es ? 92.5 : 205, reps = 8, n = 1;
      const wv = ov([24, 160, 154, 262], { background: '#16151A', font: `400 ${fs(84)}/1 Anton` });
      const rv = ov([180, 160, 250, 262], { background: '#151E02', color: '#B8FF00', font: `400 ${fs(84)}/1 Anton` });
      const chip = ov([16, 50, es ? 128 : 110, 80], { background: '#B8FF00', color: '#0D0C11', font: `400 ${fs(20)}/1 Anton`, letterSpacing: '.04em', borderRadius: '4px' });
      hot([18, 94, 158, 264], es ? 'Subir peso' : 'Add weight', () => { w += unit; if (w > (es ? 110 : 245)) w = es ? 82.5 : 185; show(wv, fmtW(w, ',')); });
      hot([164, 94, 268, 264], es ? 'Subir repeticiones' : 'Add a rep', () => { reps = reps >= 12 ? 5 : reps + 1; show(rv, String(reps)); });
      hot([12, 266, 288, 348], es ? 'Anotar' : 'Log set', () => {
        n = n >= 4 ? 1 : n + 1; show(chip, set.replace('{n}', n));
        toast(scr, es ? '¡ANOTADA!' : 'LOGGED!');
        const wt = scr.closest('.watch'), bz = $('.s-bzzt', scr.closest('.panel'));
        if (!calm) { wt.classList.remove('shake'); void wt.offsetWidth; wt.classList.add('shake'); if (bz) { bz.style.animation = 'none'; void bz.offsetWidth; bz.style.animation = 'sfxPop .45s var(--spring) both'; } }
      });
    }
  }

  setLang(pickLang());
  $('.lang').addEventListener('click', () => {
    setLang(lang === 'en' ? 'es' : 'en');
    const u = new URL(location.href); u.searchParams.set('lang', lang); history.replaceState(null, '', u);
  });

  /* ---------- reveals ---------- */
  function countUp(b) {
    const to = +b.dataset.count;
    if (calm) { b.textContent = to; return; }
    const t0 = performance.now();
    const step = now => { const t = clamp((now - t0) / 1300); b.textContent = Math.round(ease(t) * to); if (t < 1) requestAnimationFrame(step); };
    b.textContent = 0; requestAnimationFrame(step);
  }
  function reveal(el) {
    el.classList.add('in');
    $$('.count', el).forEach(countUp);
    $$('.screen', el).forEach(s => s._start && s._start());
    if (el === sel) { rosterSeen = true; if (!calm) { sel.classList.add('swap'); } }
  }
  if (calm || !('IntersectionObserver' in window)) $$('[data-in]').forEach(reveal);
  else {
    const io = new IntersectionObserver(es => es.forEach(e => { if (e.isIntersecting) { reveal(e.target); io.unobserve(e.target); } }),
      { threshold: .18, rootMargin: '0px 0px -6% 0px' });
    $$('[data-in]').forEach(el => io.observe(el));
    const pre = new IntersectionObserver(es => { if (es.some(e => e.isIntersecting)) { ['mack', 'roxie', 'rocco', 'vera'].forEach(c => { const i = new Image(); i.sizes = figImg.sizes; i.srcset = `img/coach-${c}.webp 600w, img/coach-${c}-l.webp 900w`; }); pre.disconnect(); } }, { rootMargin: '0px' });
    pre.observe(sel);
  }

  /* ---------- cover: start once the type is in; the starburst keeps cycling the promises ---------- */
  let started = false;
  const go = () => { if (!started) { started = true; root.classList.add('go'); } };
  if (calm) go();
  else { (document.fonts ? document.fonts.ready : Promise.resolve()).then(() => requestAnimationFrame(go)); setTimeout(go, 1200); }
  const sticker = $('.sticker'), cyc = $('[data-cycle]');
  if (!calm) setTimeout(() => setInterval(() => {
    if (document.hidden || scrollY > vh) return;
    cycleIdx = (cycleIdx + 1) % 5; cyc.textContent = T('st.' + (cycleIdx + 1));
    sticker.classList.remove('again'); void sticker.offsetWidth; sticker.classList.add('again');
  }, 2200), 2600);

  /* ---------- scroll-linked motion ---------- */
  const cover = $('.cover'), peel = $('.peel'), packs = $('.packs'), scene = $('.scene'), stage = $('.stage');
  const cards = $$('.tcard', stage), pack = $('.pack', stage), disc = $('.disc', stage), speed = $('.speed', stage);
  const finalS = $('.final'), door = $('.door', finalS), runs = $$('.run'), tape = $('.tape');
  const heats = [['top', 1], ['coaches', .7], ['features', .5], ['cards', .9], ['free', .6], ['faq', .35], ['get', 1]].map(([id, h]) => [document.getElementById(id), h]);
  const SPOT = [[-2.05, -.02, -18], [-1.05, -.4, -9], [0, -.54, 0], [1.05, -.4, 9], [2.05, -.02, 18]];
  // parallax: each element's resting centre on the page is measured without transforms (offsetTop chain), so the
  // motion never feeds back into the measurement
  const movers = $$('[data-par],[data-rot],[data-spin]').map(el => ({ el, par: +el.dataset.par || 0, rot: +el.dataset.rot || 0, spin: +el.dataset.spin || 0, y: 0, h: 0 }));
  const docTop = el => { let y = 0; for (let e = el; e; e = e.offsetParent) y += e.offsetTop; return y; };
  let pointerFoil = false;

  function packScene(p, now) {
    const W = stageW, H = stageH, cw = cardW, ch = cw * 1.5;
    const a = seg(p, .05, .26) * (p < .27 ? 1 : 0);
    const j = Math.sin(now / 22) * a, j2 = Math.cos(now / 29) * a;
    const b = ease(seg(p, .26, .36));
    stage.classList.toggle('boom', p > .27);
    disc.style.opacity = (b * .95).toFixed(3);
    disc.style.transform = `scale(${(.3 + .8 * back(seg(p, .26, .36))).toFixed(3)})`;
    speed.style.opacity = (b * .8).toFixed(3);
    speed.style.transform = `scale(${(1.35 - .35 * b).toFixed(3)}) rotate(${(p * 40).toFixed(2)}deg)`;
    const py = lerp(0, H * .25, b), ps = (1 + a * .05) * lerp(1, .7, b);
    pack.style.transform = `translate(${(j * 8).toFixed(1)}px,${(py + j2 * 4).toFixed(1)}px) rotate(${(j * 4 + b * -4).toFixed(2)}deg) scale(${ps.toFixed(3)})`;
    const ux = Math.min(cw * 1.08, (W / 2 - cw * .78) / 2.05), oy = -H * .02;
    cards.forEach((c, i) => {
      const s = .3 + i * .045, f = seg(p, s, s + .2), fb = back(f), [sx, sy, sr] = SPOT[i];
      const drift = Math.sin(p * 9 + i) * seg(p, .7, 1) * cw * .06;   // once out, the fan keeps breathing as you scroll
      const x = lerp(0, sx * ux, fb), y = lerp(H * .1, sy * ch + oy, fb) + drift, r = lerp(0, sr, fb) + drift * .1, sc = lerp(.45, 1, ease(f));
      c.style.transform = `translate(${x.toFixed(1)}px,${y.toFixed(1)}px) rotate(${r.toFixed(2)}deg) scale(${sc.toFixed(3)})`;
      c.style.opacity = f > 0 ? 1 : 0;
      c.style.zIndex = f > 0 ? 5 + (i === 2 ? 2 : i === 1 || i === 3 ? 1 : 0) : 1;
      c.firstElementChild.style.setProperty('--flip', (180 * (1 - ease(seg(p, s + .07, s + .25)))).toFixed(1) + 'deg');
      if (!pointerFoil) $('.holo', c).style.setProperty('--mx', (-60 + 220 * seg(p, .6, .92) - i * 12).toFixed(1) + '%');
    });
  }

  let lastY = -1, lastW = -1, stageTop = 0, stageH = 1, stageW = 1, cardW = 1, vel = 0, tapeOff = 0;
  const measure = () => {
    vw = innerWidth; vh = innerHeight;
    stageTop = parseFloat(getComputedStyle(stage).top) || 0; stageH = stage.offsetHeight; stageW = stage.clientWidth; cardW = cards[0].offsetWidth;
    movers.forEach(m => { m.y = docTop(m.el) + m.el.offsetHeight / 2; });
    runs.forEach(r => r._w = 0);
    lastW = -1;
  };
  measure();
  addEventListener('load', measure);
  if (document.fonts) document.fonts.ready.then(measure);
  new ResizeObserver(() => measure()).observe(document.body);

  function frame(now) {
    requestAnimationFrame(frame);
    const y = scrollY;
    const dy = lastY < 0 ? 0 : y - lastY;
    const moved = dy !== 0 || vw !== lastW; lastY = y; lastW = vw;
    vel += (dy - vel) * .15;
    // reads first ...
    const sr = scene.getBoundingClientRect();
    let heat = null, pr = null, fr = null, tr = null;
    if (moved) {
      for (const [s, h] of heats) { const r = s.getBoundingClientRect(); if (r.top < vh / 2 && r.bottom > vh / 2) { heat = h; break; } }
      pr = packs.getBoundingClientRect(); fr = finalS.getBoundingClientRect();
    }
    tr = tape.getBoundingClientRect();
    // ... then writes. The section in the middle of the screen sets how hot the halftone runs.
    if (heat != null && window.BB_heat) window.BB_heat(heat);
    if (calm) return;
    if (moved) {
      if (!sda) {
        if (y < vh * 1.2) cover.style.setProperty('--hero', clamp(y / vh).toFixed(4));
        if (pr.top < vh && pr.bottom > 0) peel.style.setProperty('--peel', (1 - ease(clamp((vh - pr.top) / (vh * .75)))).toFixed(4));
      }
      const mid = y + vh / 2;
      for (const m of movers) {
        const p = (m.y - mid) / vh;                      // -1 … 1 while it crosses the screen
        if (p < -1.6 || p > 1.6) continue;
        if (m.par) m.el.style.translate = `0 ${clamp(p * m.par * vh * -.5, -vh * .07, vh * .07).toFixed(1)}px`;
        if (m.rot || m.spin) m.el.style.rotate = `${(p * (m.rot + m.spin)).toFixed(2)}deg`;
      }
      if (fr.top < vh && fr.bottom > 0) door.style.setProperty('--fp', ease(clamp((vh - fr.top) / (vh * .9))).toFixed(4));
    }
    // the tape always runs, faster while you scroll
    if (tr.bottom > -50 && tr.top < vh + 50) {
      tapeOff += 1.2 + Math.abs(vel) * .9;
      runs.forEach(r => {
        if (!r._w) r._w = r.scrollWidth / 4 || 1;
        const d = +r.dataset.run, x = ((tapeOff * d) % r._w + r._w) % r._w;
        r.style.transform = `translate3d(${(-x).toFixed(1)}px,0,0)`;
      });
    }
    // the pack is pinned while its scene scrolls past; it shakes on its own clock, so it runs every frame while on screen
    if (sr.bottom > 0 && sr.top < vh) packScene(clamp((stageTop - sr.top) / Math.max(1, sr.height - stageH)), now);
  }
  if (calm) packScene(1, 0);
  addEventListener('resize', measure, { passive: true });
  requestAnimationFrame(frame);

  /* ---------- tiles tilt toward the pointer; a tap gives them a nudge ---------- */
  $$('[data-tilt]').forEach(t => {
    if (calm) return;
    t.addEventListener('pointermove', e => {
      if (e.pointerType !== 'mouse') return;
      const r = t.getBoundingClientRect(), x = (e.clientX - r.left) / r.width - .5, y = (e.clientY - r.top) / r.height - .5;
      t.style.setProperty('--rx', (x * 6).toFixed(2) + 'deg'); t.style.setProperty('--ry', (-y * 6).toFixed(2) + 'deg');
    });
    t.addEventListener('pointerleave', () => { t.style.setProperty('--rx', '0deg'); t.style.setProperty('--ry', '0deg'); });
    t.addEventListener('pointerdown', e => {
      if (e.pointerType === 'mouse' || e.target.closest('.hot,.talkable')) return;
      const r = t.getBoundingClientRect(), x = (e.clientX - r.left) / r.width - .5, y = (e.clientY - r.top) / r.height - .5;
      t.classList.add('tap'); t.style.setProperty('--rx', (x * 8).toFixed(2) + 'deg'); t.style.setProperty('--ry', (-y * 8).toFixed(2) + 'deg');
      setTimeout(() => { t.classList.remove('tap'); t.style.setProperty('--rx', '0deg'); t.style.setProperty('--ry', '0deg'); }, 380);
    }, { passive: true });
  });

  /* ---------- holo foil follows the pointer or finger ---------- */
  stage.addEventListener('pointermove', e => {
    cards.forEach(c => {
      const r = c.getBoundingClientRect(); if (!r.width) return;
      const x = (e.clientX - r.left) / r.width, y = (e.clientY - r.top) / r.height, near = x > -.2 && x < 1.2 && y > -.2 && y < 1.2;
      $('.holo', c).style.setProperty('--mx', (150 - x * 200).toFixed(1) + '%');
      const fl = c.firstElementChild;
      fl.style.setProperty('--tx', near && !calm ? ((x - .5) * 24).toFixed(1) + 'deg' : '0deg');
      fl.style.setProperty('--ty', near && !calm ? ((.5 - y) * 24).toFixed(1) + 'deg' : '0deg');
    });
    pointerFoil = true;
  }, { passive: true });
  stage.addEventListener('pointerleave', () => { pointerFoil = false; cards.forEach(c => { c.firstElementChild.style.setProperty('--tx', '0deg'); c.firstElementChild.style.setProperty('--ty', '0deg'); }); });

  /* ---------- questions open like a caption flipping down, and fold back up ---------- */
  $$('.faq details').forEach(d => {
    $('summary', d).addEventListener('click', e => {
      if (!d.open || calm) return;
      e.preventDefault();
      d.classList.add('shut');
      setTimeout(() => { d.open = false; d.classList.remove('shut'); }, 260);
    });
  });

  /* ---------- click on empty page: a sound word ---------- */
  if (!calm) {
    let live = 0;
    addEventListener('click', e => {
      if (live > 4 || e.target.closest('a,button,summary,.tcard,.tile,.sel,input,label')) return;
      const words = (window.BB_POW || {})[lang] || ['POW!'];
      const d = document.createElement('div'); d.className = 'pow'; d.setAttribute('aria-hidden', 'true');
      d.innerHTML = '<svg><use href="#shout"/></svg><span></span>';
      d.lastChild.textContent = words[Math.floor(Math.random() * words.length)];
      d.style.left = e.clientX + 'px'; d.style.top = e.clientY + 'px'; d.style.setProperty('--r', (Math.random() * 24 - 12).toFixed(0) + 'deg');
      document.body.appendChild(d); live++;
      setTimeout(() => { d.remove(); live--; }, 720);
    });
  }
})();
