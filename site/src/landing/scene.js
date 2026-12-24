import { installs } from './installs';
import { createOrbit } from './orbit.js';
import { createKites } from './kites.js';

const GAMES = [
    { id: 0, name: 'The Witcher 2', art: 'witcher', from: 'GOG', time: '31 h', glow: '#a8873f' },
    { id: 1, name: 'Mirror’s Edge', art: 'mirrors', from: 'GOG', time: '12 h', glow: '#4fa9dc' },
    { id: 2, name: 'Cyberpunk 2077', art: 'cyberpunk', from: 'GOG', time: '84 h', glow: '#d9cf1c' },
    { id: 3, name: 'Hollow Knight', art: 'hollow', from: 'GOG', time: '43 h', glow: '#2f6fe0' },
    { id: 4, name: 'Control', art: 'control', from: 'Epic', time: '19 h', glow: '#d3262a' },
    { id: 5, name: 'Dead Cells', art: 'deadcells', from: 'GOG', time: '27 h', glow: '#a55fd0' },
    { id: 6, name: 'Cuphead', art: 'cuphead', from: 'Steam', time: '16 h', glow: '#f0b41a' },
    { id: 7, name: 'Paper Kites', art: 'kites', from: 'itch.io', time: '5 h', glow: '#eda52c' },
];
const ORDER = [5, 3, 6, 7, 2, 1, 4, 0];
const ROW = ORDER.map((cell) => GAMES[cell]);
const N = ROW.length;
const KITES = 3;
const LOOKS = [
    ['universe', 'Universe'],
    ['switch2', 'Switch 2'],
    ['ps5', 'PS5'],
    ['wiiu', 'Wii U'],
    ['steam', 'Big Picture'],
    ['ps3', 'PS3'],
];
const DISTROS = installs.map(({ name, code }) => [name, code]);
const TOOLS = [
    ['play', 'Resume'],
    ['layout-grid', 'Library'],
    ['camera', 'Screenshot'],
    ['activity', 'MangoHud'],
    ['volume-2', 'Volume'],
];
const HERO = 0,
    LIBRARY = 1,
    PLAY = 2,
    LOOK = 3,
    DECK = 4,
    INSTALL = 5;

const $ = (s, el = document) => el.querySelector(s);
const $$ = (s, el = document) => [...el.querySelectorAll(s)];
const make = (tag, props = {}, html) => {
    const el = Object.assign(document.createElement(tag), props);
    if (html) el.innerHTML = html;
    return el;
};
const mix = (a, b, t) => a + (b - a) * t;
const clamp = (v, a, b) => Math.min(b, Math.max(a, v));
const smooth = (t) => {
    t = clamp(t, 0, 1);
    return t * t * (3 - 2 * t);
};
const icon = (n) => `<svg class="i" aria-hidden="true"><use href="#i-${n}"/></svg>`;

const root = document.documentElement;
const scene = $('.scene'),
    ui = $('.ui'),
    tv = $('.tv'),
    orbitCanvas = $('.orbit'),
    room = $('.room');
const pad = $('.pad'),
    hand = $('.handheld'),
    setup = $('.setup'),
    say = $('.say'),
    doing = $('.do'),
    looksBar = $('.looks'),
    dock = $('.dock');
const signs = $$('.signs > *'),
    status = $('.status'),
    game = $('.game'),
    shot = $('.shot'),
    kitesCanvas = $('.game canvas');
const orange = $('.pad .orange'),
    yellow = $('.pad .yellow');
const [primary, second] = $$('.act');
const still = matchMedia('(prefers-reduced-motion: reduce)');
const mouse = matchMedia('(hover: hover) and (pointer: fine)');
const day = matchMedia('(prefers-color-scheme: light)');
const upright = matchMedia('(max-aspect-ratio: 13/20)');
root.classList.add('js');

const covers = ROW.map((g, i) => {
    const el = make(
        'button',
        { className: 'cover', type: 'button', ariaLabel: g.name },
        `<img class="flat" src="/landing/cover-${g.id}.webp" alt=""><span class="wide"><img src="/landing/art-${g.art}.webp" alt=""><img class="mark" src="/landing/logo-${g.id}.webp" alt=""></span>`,
    );
    el.addEventListener('click', () => {
        if (suppress) return;
        if (i === sel && moment === LIBRARY) play();
        else select(i, true);
    });
    $('.covers').append(el);
    return el;
});
const arts = ROW.map((g) => {
    const el = make('img', { src: `/landing/art-${g.art}.webp`, alt: '' });
    $('.backdrop').append(el);
    return el;
});
const logos = ROW.map((g) => {
    const el = make('img', { src: `/landing/logo-${g.id}.webp`, alt: '' });
    $('.logos').append(el);
    return el;
});
const radios = (box, list, pick) =>
    list.map(([a, b], i) => {
        const el = make('button', { type: 'button', textContent: box === looksBar ? b : a });
        el.setAttribute('role', 'radio');
        el.addEventListener('click', () => pick(i, true));
        box.append(el);
        return el;
    });
const lookButtons = radios(looksBar, LOOKS, (i) => setLook(i, true));
const distroButtons = radios($('.distros'), DISTROS, (i) => setDistro(i));
const tools = TOOLS.map(([name, label], i) => {
    const el = make('button', { type: 'button', ariaLabel: label }, `${icon(name)}<span>${label}</span>`);
    el.addEventListener('click', () => {
        setTool(i);
        useTool();
    });
    $('.tools').append(el);
    return el;
});

let moment = 0,
    sel = 0,
    look = 0,
    tool = 0,
    distro = 0;
let picked = false,
    lookTouched = false,
    homeTouched = false,
    suppress = false;
let running = false,
    paused = false,
    hud = false,
    volume = 70;
let phase = 0,
    target = 0,
    from = 0,
    startedAt = 0,
    duration = 0,
    intro = still.matches ? 1 : 0,
    touched = false;
let K = [],
    base = {},
    view = {},
    V = { w: 1920, h: 1080 },
    slots = [];
let pos = 0,
    visible = true,
    ready = false,
    ticking = false,
    last = 0;
const input = { up: 0, left: 0, right: 0, aim: null, touched: false };
const timers = new Set();
const later = (fn, ms) => {
    const id = setTimeout(() => {
        timers.delete(id);
        fn();
    }, ms);
    timers.add(id);
};

let orbit = null;
const lost = () => {
    orbit = null;
    root.classList.add('flat');
    apply(true);
};
try {
    if (document.createElement('canvas').getContext('webgl2')) orbit = createOrbit(orbitCanvas, ORDER, day, lost);
} catch {
    orbit = null;
}
if (!orbit) root.classList.add('flat');
const kites = createKites(kitesCanvas);

function spots(name, s, w, h) {
    const small = w < 1200;
    const row = (left, top, one, big, gap, bw = big, bottom) =>
        ROW.map((_, i) => ({
            x: left + i * (one + gap) + (i > s ? bw - one : 0),
            y: i === s || !bottom ? top : top + big - one,
            w: i === s ? bw : one,
            h: i === s ? big : one,
        }));
    const slide = (list, edge) => {
        const last = list[N - 1],
            over = Math.max(0, last.x + last.w + edge - w);
        const shift = clamp(list[s].x - w * 0.3, 0, over);
        return list.map((r) => ({ ...r, x: r.x - shift }));
    };
    if (name === 'universe') return small ? slide(row(36, h - 206, 118, 170, 14, 170, true), 36) : row(80, h - 356, 176, 260, 24, 260, true);
    if (name === 'switch2') {
        const d = small ? 210 : 384,
            g = small ? 14 : 22,
            x = small ? 70 : 164;
        const list = ROW.map((_, i) => ({ x: x + i * (d + g), y: h * 0.48 - d * 0.58, w: d, h: d }));
        const shift = Math.max(0, s - (small ? 2 : 2)) * (d + g);
        return list.map((r) => ({ ...r, x: r.x - shift }));
    }
    if (name === 'ps5') return small ? slide(row(40, 84, 74, 116, 10), 40) : row(170, 138, 104, 176, 12);
    if (name === 'wiiu') {
        const d = small ? 116 : 214,
            gx = small ? 158 : 282,
            gy = small ? 146 : 304,
            x = small ? 130 : 298,
            y = small ? 78 : 176;
        return ROW.map((_, i) => ({ x: x + (i % 5) * gx, y: y + Math.floor(i / 5) * gy, w: d, h: d }));
    }
    if (name === 'steam') {
        const H = small ? 236 : 372,
            one = small ? 157 : 248,
            big = small ? 420 : 794,
            g = small ? 10 : 14,
            x = small ? 30 : 54,
            y = small ? 92 : 138;
        const list = ROW.map((_, i) => ({ x: x + i * (one + g) + (i > s ? big - one : 0), y, w: i === s ? big : one, h: H, wide: i === s }));
        return slide(list, x);
    }
    const u = small ? 0.62 : 1,
        x = 410 * u,
        y = small ? 230 : 416;
    return ROW.map((_, i) => {
        const d = (i - s + N) % N;
        return d
            ? { x: x + 86 * u, y: y + (224 + (d - 1) * 92) * u, w: 146 * u, h: 82 * u, wide: true, o: d > 4 ? 0 : 1 }
            : { x, y, w: 318 * u, h: 178 * u, wide: true };
    });
}

function dress() {
    const name = LOOKS[look][0],
        list = spots(name, sel, V.w, V.h);
    ui.dataset.look = name;
    covers.forEach((el, i) => {
        const r = list[i];
        el.style.cssText = `translate:calc(${r.x}*var(--u)) calc(${r.y}*var(--u));width:calc(${r.w}*var(--u));height:calc(${r.h}*var(--u));opacity:${r.o ?? 1};z-index:${i === sel ? 2 : 1}`;
        el.classList.toggle('as-wide', !!r.wide);
        el.tabIndex = moment > HERO && moment < INSTALL && moment !== PLAY && r.o !== 0 && r.x > -10 && r.x < V.w - 40 ? 0 : -1;
        if (i === sel) el.setAttribute('aria-current', 'true');
        else el.removeAttribute('aria-current');
    });
    for (const [i, el] of arts.entries()) el.classList.toggle('on', i === sel);
    for (const [i, el] of logos.entries()) el.classList.toggle('on', i === sel);
    for (const el of $$('.chrome .name', ui)) el.textContent = ROW[sel].name;
    for (const el of $$('.chrome .time', ui)) el.textContent = ROW[sel].time;
    const s = list[sel];
    ui.style.setProperty('--sx', s.x);
    ui.style.setProperty('--sy', s.y);
    ui.style.setProperty('--sw', s.w);
    ui.style.setProperty('--sh', s.h);
    scene.style.setProperty('--glow', name === 'wiiu' ? '#d3e6ea' : ROW[sel].glow);
    lookButtons.forEach((el, i) => {
        el.setAttribute('aria-checked', i === look);
        el.tabIndex = moment === LOOK && i === look ? 0 : -1;
    });
    slots = spots('universe', sel, V.w, V.h).map((r) => ({ x: (r.x + r.w / 2) / V.w - 0.5, y: (V.h / 2 - r.y - r.h / 2) / V.w, w: r.w / V.w }));
}

function legends() {
    const g = ROW[sel];
    const words = {
        [HERO]: ['Steam, GOG, Epic, itch.io and emulators, from the sofa', 'Install', 'Try it here'],
        [LIBRARY]: [`<b>${g.name}</b> from ${g.from}`, 'Continue', 'Change look'],
        [PLAY]: paused
            ? ['', 'Select', 'Back to game']
            : [sel === KITES ? (mouse.matches ? 'Move to fly' : 'Hold to climb, drag to steer') : `<b>${g.name}</b>`, '', 'HOME'],
        [LOOK]: ['', 'Next look', ''],
        [DECK]: !view.side
            ? ['It runs in Steam’s Game Mode, back buttons included', running ? 'Hold to climb' : 'Play', running ? 'Back' : '']
            : [running ? 'Hold A to climb, press B to go back.' : 'It runs in Steam’s Game Mode, back buttons included. Press A to play.', '', ''],
        [INSTALL]: ['Pick your Linux', view.side && view.h > 480 ? 'Copy install command' : 'Copy command', 'Other ways'],
    }[moment];
    if (say.dataset.now !== words[0]) {
        say.dataset.now = words[0];
        say.innerHTML = `<p>${words[0]}</p>`;
    }
    [primary, second].forEach((el, i) => {
        el.hidden = !words[i + 1];
        el.lastChild.textContent = words[i + 1];
    });
    doing.hidden = !(words[1] || words[2]) || moment === LOOK;
    orange.ariaLabel = words[1] || 'Orange button';
    yellow.ariaLabel = words[2] || 'Yellow button';
}

function select(i, by) {
    sel = ((i % N) + N) % N;
    if (by) {
        picked = true;
        status.textContent = `${ROW[sel].name}, from ${ROW[sel].from}`;
    }
    target = phase = sel;
    dress();
    legends();
    wake();
}
function setLook(i, by) {
    look = ((i % LOOKS.length) + LOOKS.length) % LOOKS.length;
    if (by) lookTouched = true;
    dress();
    if (by && looksBar.contains(document.activeElement)) lookButtons[look].focus();
}
function setTool(i) {
    tool = ((i % TOOLS.length) + TOOLS.length) % TOOLS.length;
    for (const [n, el] of tools.entries()) el.classList.toggle('on', n === tool);
    legends();
}
function setDistro(i) {
    distro = ((i % DISTROS.length) + DISTROS.length) % DISTROS.length;
    distroButtons.forEach((el, n) => {
        el.setAttribute('aria-checked', n === distro);
        el.tabIndex = n === distro ? 0 : -1;
    });
    $('code', setup).textContent = DISTROS[distro][1];
    $('.copied').textContent = '';
    if (K.length) legends();
}

function pause(on) {
    if (!running) return;
    paused = on;
    scene.classList.toggle('paused', on);
    $('.tools').inert = !on;
    $('img', dock).src = `/landing/cover-${ROW[sel].id}.webp`;
    $('b', dock).textContent = ROW[sel].name;
    setTool(0);
    wake();
}
function useTool() {
    homeTouched = true;
    const name = TOOLS[tool][1];
    if (name === 'Resume') pause(false);
    if (name === 'Library') go(LIBRARY);
    if (name === 'Screenshot') {
        const f = $('.flash');
        for (const a of f.getAnimations()) a.cancel();
        f.animate([{ opacity: 0.9 }, { opacity: 0 }], { duration: 420, easing: 'ease-out' });
        status.textContent = 'Screenshot saved';
    }
    if (name === 'MangoHud') {
        hud = !hud;
        scene.classList.toggle('metered', hud);
        meter();
        tools[tool].classList.toggle('lit', hud);
    }
    if (name === 'Volume') {
        volume = volume >= 100 ? 10 : volume + 30;
        showVolume();
    }
}
let osdTimer;
function showVolume() {
    ui.style.setProperty('--volume', volume / 100);
    scene.classList.add('loud');
    clearTimeout(osdTimer);
    osdTimer = setTimeout(() => scene.classList.remove('loud'), 1400);
}
const onAir = () => moment === PLAY || moment === DECK;
function start() {
    running = true;
    paused = false;
    if (sel !== KITES) shot.style.backgroundImage = `url(/landing/play-${ROW[sel].art}.webp)`;
    game.classList.toggle('kites', sel === KITES);
    if (sel === KITES) frame();
    scene.classList.remove('paused');
    scene.classList.add('running');
    $('.tools').inert = true;
    legends();
    wake();
}
function stop() {
    running = paused = false;
    scene.classList.remove('running', 'paused');
    $('.tools').inert = true;
}
const go = (m) => scrollTo({ top: m * innerHeight, behavior: still.matches ? 'instant' : 'smooth' });
function play() {
    picked = true;
    go(PLAY);
}

async function copy() {
    const text = DISTROS[distro][1];
    let ok = true;
    try {
        await navigator.clipboard.writeText(text);
    } catch {
        const range = document.createRange();
        range.selectNodeContents($('code', setup));
        getSelection().removeAllRanges();
        getSelection().addRange(range);
        ok = document.execCommand('copy');
    }
    setup.classList.remove('done');
    void setup.offsetWidth;
    if (ok) setup.classList.add('done');
    if (!view.side) {
        say.firstChild.textContent = ok ? 'Copied. Paste it in a terminal.' : 'Selected. Hold it to copy.';
        say.dataset.now = '';
    }
    $('.copied').textContent = ok ? 'Copied. Paste it in a terminal.' : 'Selected. Press Ctrl+C to copy.';
    if (!still.matches) {
        from = phase;
        target = phase + 2;
        startedAt = performance.now();
        duration = 1600;
        wake();
    }
}

function flash(button) {
    button.classList.add('pushed');
    setTimeout(() => button.classList.remove('pushed'), 170);
}
function dpad(x, y, by = true) {
    const button = $(x < 0 ? '.d.left' : x > 0 ? '.d.right' : y < 0 ? '.d.up' : '.d.down');
    flash(button);
    if (by) touched = true;
    const s = x || y;
    if (moment === HERO) return spin(s, !by);
    if (moment === LIBRARY || moment === DECK) return select(sel + s, by);
    if (moment === PLAY && paused) {
        homeTouched = by || homeTouched;
        return setTool(tool + s);
    }
    if (moment === LOOK) return setLook(look + s, by);
    if (moment === INSTALL) setDistro(distro + s);
}
function press(which, by = true) {
    const a = which === 'orange';
    flash(a ? orange : yellow);
    if (moment === HERO) return go(a ? INSTALL : LIBRARY);
    if (moment === LIBRARY) return a ? play() : go(LOOK);
    if (moment === PLAY) {
        if (by) homeTouched = true;
        if (paused) return a ? useTool() : pause(false);
        if (!a) return pause(true);
        return;
    }
    if (moment === LOOK) return setLook(look + (a ? 1 : -1), true);
    if (moment === DECK) return deck(a);
    if (a) copy();
    else location.assign('/docs/getting-started/install/');
}

function deck(a) {
    homeTouched = true;
    if (a && !running) start();
    else if (!a && running) {
        stop();
        legends();
    }
}
function settle(to, ms) {
    target = to;
    if (still.matches) {
        phase = to;
        duration = 0;
    } else {
        from = phase;
        startedAt = performance.now();
        duration = ms;
    }
    sel = ((Math.round(to) % N) + N) % N;
    dress();
    if (touched) status.textContent = ROW[sel].name;
    wake();
}
function spin(by, self) {
    if (intro < 1) {
        intro = 1;
        duration = 0;
    }
    settle(Math.round(target) + by, self ? 900 : 520);
}

function measure() {
    const vw = scene.clientWidth,
        vh = scene.clientHeight,
        tall = upright.matches,
        side = vw >= 700;
    view = { w: vw, h: vh, side, tall };
    const R = tall ? { x: 0.0415, y: 0.3712, w: 0.915 } : { x: 0.2994, y: 0.2389, w: 0.4 };
    const ph = tall ? Math.max(vh, (vw * 2860) / 1320) : Math.max(vh, 440),
        pw = tall ? (ph * 1320) / 2860 : (ph * 16) / 9;
    const ox = (vw - pw) / 2,
        oy = tall ? clamp(0.352 * vh - R.y * ph, vh - ph, 0) : 0;
    const box = (x, y, w, r = 9 / 16) => ({ x, y, w, h: w * r });
    const heroTv = box(ox + R.x * pw, oy + R.y * ph, R.w * pw);
    const head = tall ? 60 : 72;
    const T1 = tall ? Math.min(vw * 0.16, (heroTv.y - head - 22) / 3) : Math.min(vw * 0.0655, (heroTv.y - head) * 0.86, vh * 0.125);
    const T2 = tall ? Math.min(vw * 0.12, (heroTv.y - head - 24) / 2.2) : Math.min(vw * 0.05, vh * 0.082);
    const signH = tall ? T2 * 2.1 : T2 * 1.06;
    const gap = tall ? 16 : 20;
    const top = tall ? heroTv.y : head + signH + gap + 8;
    const padZone = side ? clamp(vh * 0.172, vh < 480 ? 62 : 92, 220) : 0;
    const cw = tall ? vw - 16 : Math.min(vw * 0.9, ((vh - top - padZone) * 16) / 9);
    const close = box((vw - cw) / 2, top, cw);
    const ratio = 684 / 1539;
    const heroPad = (tall ? 0.56 : 0.41) * heroTv.w,
        handPad = side ? Math.min(480, cw * 0.4, (padZone * 1.1) / ratio) : Math.min(vw * 0.64, 280, (vh - close.y - close.h - 156) / ratio);
    const heroPadY = tall ? Math.min(0.757 * ph + oy, vh - (vh < 760 ? 88 : 136) - (heroPad * ratio) / 2) : Math.min(0.9 * ph, vh - heroPad * ratio * 0.6);
    const handPadY = side ? close.y + close.h + 12 + (handPad * ratio) / 2 : close.y + close.h + 26 + (handPad * ratio) / 2;
    const p0 = { x: vw / 2, y: heroPadY, w: heroPad, lift: 0 },
        p1 = { x: vw / 2, y: handPadY, w: handPad, lift: 1 };
    const hw = tall ? vw - 10 : Math.min(vw * 0.84, ((vh - top - 96) * 1650) / 666),
        hh = (hw * 666) / 1650;
    const hy = tall ? top + vh * 0.05 : top + (vh - top - 84 - hh) / 2;
    const held = { x: (vw - hw) / 2, y: hy, w: hw };
    const screen = { x: held.x + 0.223 * hw, y: hy + 0.0781 * hh, w: 0.5533 * hw, h: 0.8574 * hh };
    const below = { x: held.x, y: vh * 1.06, w: hw };
    const away = { ...p1, y: vh + handPad * ratio };
    const sign = (t, T, lines) => t.y - gap - T * lines;
    const W = Math.max(vw, (vh * 16) / 9) * 1.02,
        full = box((vw - W) / 2, (vh - (W * 9) / 16) / 2, W);
    const endPad =
        vh < 520
            ? handPad
            : side
              ? Math.max(handPad, Math.min(vw * 0.5, vh * 0.95, vw - 610))
              : Math.min(vw * 0.88, 360, Math.max(180, (vh - close.y - 304) / ratio));
    const p5 = { x: vw / 2, y: vh < 520 ? handPadY : side ? vh - endPad * ratio * 0.06 : vh - 138 - (endPad * ratio) / 2, w: endPad, lift: 1 };
    const pw0 = side ? hw * 0.62 : hw;
    const peek = side
        ? {
              x: vh < 520 ? -pw0 * 0.62 : Math.max(vw - pw0 * 0.47, vw / 2 + heroPad / 2 + 238),
              y: vh - Math.min(vh * 0.155, pw0 * 0.18),
              w: pw0,
              turn: vh < 520 ? 5 : -5,
          }
        : { x: (vw - pw0) / 2, y: vh - 30, w: pw0, turn: 0 };
    K = [
        { tv: heroTv, room: heroTv, pad: p0, hand: below, sign: sign(heroTv, 0, 0) },
        { tv: close, room: close, pad: p1, hand: below, sign: close.y - gap },
        { room: full, pad: away, sign: -T2 },
        { tv: close, room: close, pad: p1, hand: below, sign: close.y - gap },
        { tv: screen, room: { ...heroTv, y: tall ? hy - (heroTv.h - hh) / 2 : hy + 14 }, pad: away, hand: held, sign: held.y - gap },
        { room: full, pad: p5, sign: close.y - gap },
    ];
    base = {
        horizon: (vh / 2 - Math.max(close.y + (side ? 150 : 160), vh * 0.53)) / vw,
        tv: close,
        heroTv,
        hw,
        handPad: endPad,
        peek,
        below,
        pw,
        ph,
        ox,
        oy,
        R,
    };
    V = { w: tall ? 960 : 1920, h: tall ? 540 : 1080 };
    const css = {
        '--u': `${cw / V.w}px`,
        '--cw': `${cw}px`,
        '--ch': `${close.h}px`,
        '--pw': `${pw}px`,
        '--ph': `${ph}px`,
        '--t1': `${T1}px`,
        '--t2': `${T2}px`,
        '--padw': `${endPad}px`,
        '--under': `${close.y}px`,
        '--hw': `${hw}px`,
        '--tvx': `${(R.x + R.w / 2) * 100}%`,
        '--tvy': `${(R.y + heroTv.h / ph / 2) * 100}%`,
    };
    for (const [name, value] of Object.entries(css)) scene.style.setProperty(name, value);
    scene.classList.toggle('upright', tall);
    scene.classList.toggle('stacked', !side);
    if (running && sel === KITES) frame();
    dress();
}

function frame() {
    const deck = moment === DECK,
        w = deck ? K[DECK].tv.w : view.w,
        h = deck ? K[DECK].tv.h : view.h;
    const k = Math.min(devicePixelRatio, 2, Math.sqrt(4.6e6 / (w * h)));
    kitesCanvas.width = Math.round(w * k);
    kitesCanvas.height = Math.round(h * k);
    kites.fit();
}

const clip = (r) => {
    const x = Math.max(0, r.x),
        y = Math.max(0, r.y);
    return { x, y, w: Math.min(view.w, r.x + r.w) - x, h: Math.min(view.h, r.y + r.h) - y };
};
const lerpBox = (a, b, t) => {
    const w = a.w * (b.w / a.w) ** t,
        k = Math.abs(b.w - a.w) < 0.5 ? t : (w - a.w) / (b.w - a.w);
    return { x: mix(a.x, b.x, k), y: mix(a.y, b.y, k), w, h: mix(a.h ?? 0, b.h ?? 0, k) };
};
const at = (el, x, y, s = 1) => {
    el.style.transform = `translate3d(${x}px,${y}px,0) scale(${s})`;
};

function apply() {
    const i = Math.min(4, Math.floor(pos)),
        f = pos - i,
        e = smooth((f - 0.14) / 0.72);
    const a = K[i],
        b = K[i + 1];
    const wall = lerpBox(a.room, b.room, e),
        near = i === 3 ? smooth((f - 0.02) / 0.6) : i === 4 ? 1 - smooth((f - 0.08) / 0.34) : 0;
    const hold = lerpBox(K[0].hand, K[4].hand, near),
        away = K[4].hand;
    const swap = view.tall ? 0.5 : 0.66,
        inHand = (i === 3 && f > swap) || (i === 4 && f < 0.1);
    const now = inHand ? { ...K[4].tv, y: K[4].tv.y + hold.y - away.y } : clip(wall);
    ui.style.opacity = i === 4 && !inHand ? 0 : 1;
    tv.style.opacity =
        i === 3
            ? inHand
                ? smooth((f - swap) / 0.08)
                : view.tall
                  ? 1 - smooth((f - swap + 0.09) / 0.09)
                  : 1
            : i === 4 && inHand
              ? 1 - smooth((f - 0.02) / 0.07)
              : 1;
    const inside = !inHand && now.y < 24;
    scene.classList.toggle('inside', inside);
    const fade = (from, to) => smooth((f - from) / (to - from));
    scene.style.setProperty(
        '--sign',
        i === 1
            ? 1 - fade(0.1, 0.32)
            : i === 2
              ? fade(0.76, 0.92)
              : i === 4
                ? f < 0.6
                    ? view.tall
                        ? 1 - fade(0.03, 0.12)
                        : 1 - fade(0.12, 0.26)
                    : fade(0.68, 0.9)
                : 1,
    );
    scene.style.setProperty(
        '--legend',
        i === 1
            ? f < 0.5
                ? 1 - fade(0.06, 0.26)
                : fade(0.7, 0.9)
            : i === 2
              ? f < 0.5
                  ? 1 - fade(0.02, 0.2)
                  : fade(0.82, 0.96)
              : i === 3 && f < 0.3
                ? 1 - fade(0.01, 0.09)
                : i === 4 && f > 0.52
                  ? fade(0.76, 0.94)
                  : 1,
    );
    scene.style.setProperty(
        '--head',
        i === 1 ? 1 - fade(0.1, 0.32) : i === 2 ? fade(0.6, 0.82) : i === 4 ? (f < 0.6 ? 1 - fade(0.34, 0.5) : fade(0.7, 0.9)) : 1,
    );
    scene.style.setProperty('--arrive', i === 4 ? fade(0.7, 0.94) : 0);
    scene.style.setProperty('--near', near);
    const soft = i === 3 ? (view.tall ? smooth((f - swap + 0.1) / 0.16) : smooth((f - swap) / 0.16)) : i === 4 ? 1 - smooth((f - 0.04) / 0.14) : near;
    scene.style.setProperty('--blur', soft);
    hand.style.zIndex = (i === 3 || i === 4) && !inHand ? 1 : '';
    scene.style.setProperty('--off', soft);
    const next = i + (f > (i === 3 ? 0.3 : i === 4 ? 0.56 : 0.5) ? 1 : 0);
    if (next !== moment || !scene.dataset.ready) enter(next);

    const rs = wall.w / base.heroTv.w;
    at(room, wall.x - base.R.x * base.pw * rs, wall.y - (base.heroTv.y - base.oy) * rs, rs);
    const s = now.w / base.tv.w;
    tv.style.setProperty('--s', s);
    tv.style.height = `${now.h / s}px`;
    const vh = Math.round(now.h / s / (base.tv.w / V.w));
    if (Math.abs(vh - V.h) > 0.5) {
        V.h = vh;
        ui.classList.add('live');
        dress();
    } else if (e === 0 || e === 1) ui.classList.remove('live');
    if (inside) at(tv, -1, -1, (view.w + 2) / base.tv.w);
    else at(tv, now.x, now.y, s);
    const rest = f === 0 ? 'auto' : '';
    tv.style.willChange = pad.style.willChange = rest;
    if (i === 0) {
        const t = smooth(f / 0.42),
            p = base.peek;
        hand.style.transform = `translate3d(${p.x}px,${mix(p.y, base.below.y, t)}px,0) rotate(${p.turn}deg) scale(${p.w / base.hw})`;
        hand.style.visibility = t === 1 ? 'hidden' : 'visible';
    } else {
        at(hand, hold.x, hold.y, 1);
        hand.style.visibility = hold.y > view.h ? 'hidden' : 'visible';
    }
    hand.classList.toggle('lying', i === 0);
    hand.classList.toggle('showing', i === 0 || i === 3 || i === 4);
    const pe = i === 3 ? smooth((f - 0.06) / 0.24) : i === 4 ? smooth((f - 0.6) / 0.34) : e;
    const pw = mix(a.pad.w, b.pad.w, pe),
        px = view.w / 2,
        py = mix(a.pad.y, b.pad.y, pe),
        lift = mix(a.pad.lift, b.pad.lift, e);
    const ps = pw / base.handPad;
    at(pad, px - pw / 2, py - (pw * 684) / 1539 / 2, ps);
    pad.style.visibility = py - (pw * 684) / 1539 / 2 > view.h ? 'hidden' : 'visible';
    pad.style.setProperty('--lift', lift);
    scene.style.setProperty('--padx', `${pw / 2}px`);
    scene.style.setProperty('--pady', `${Math.min(py, view.h - 62)}px`);
    scene.style.setProperty('--padb', `${py + ((pw * 684) / 1539) / 2}px`);
    $('.signs').style.transform = `translate3d(0,${mix(a.sign, b.sign, e)}px,0)`;

    const flight = i === 0 ? e : 1;
    const solo = i === 4 ? smooth((f - 0.08) / 0.1) : 0;
    const seen = i === 0 ? 1 - smooth((e - 0.86) / 0.14) : solo;
    orbitCanvas.style.opacity = seen;
    orbitCanvas.style.visibility = seen ? 'visible' : 'hidden';
    if (orbit && ready && seen) orbit.draw({ view, tv: i === 4 ? clip(wall) : now, phase, intro, flight, slots, solo: i === 4, horizon: base.horizon });
}

function enter(m) {
    const before = moment;
    moment = m;
    scene.dataset.moment = m;
    scene.dataset.ready = '1';
    for (const id of timers) clearTimeout(id);
    timers.clear();
    signs.forEach((el, i) => {
        el.classList.toggle('on', i === m);
        el.classList.toggle('gone', i < m);
    });
    $$('.steps a').forEach((el, i) => {
        if (i + 1 === m) el.setAttribute('aria-current', 'step');
        else el.removeAttribute('aria-current');
    });
    marker();
    looksBar.inert = m !== LOOK;
    setup.inert = m !== INSTALL;
    orbitCanvas.style.pointerEvents = m === HERO ? 'auto' : 'none';
    if (running) stop();
    if (m === LIBRARY || m === HERO || m === PLAY) look = 0;
    if (m === PLAY) {
        if (!picked) sel = KITES;
        homeTouched = false;
        input.touched = false;
        input.aim = null;
        later(start, still.matches ? 0 : before === m ? 0 : 260);
        later(
            () => {
                if (!homeTouched && !input.touched) {
                    flash(yellow);
                    pause(true);
                }
            },
            still.matches ? 10 : 5600,
        );
        later(() => {
            if (running && !paused && !still.matches)
                second.animate([{ scale: 1 }, { scale: 1.12 }, { scale: 1 }], { duration: 520, iterations: 2, easing: 'ease-in-out' });
        }, 9000);
    }
    if (m === LOOK) {
        if (!lookTouched && !still.matches) {
            later(() => {
                if (!lookTouched) {
                    flash($('.d.right'));
                    setLook(1);
                }
            }, 900);
            later(() => {
                if (!lookTouched) {
                    flash($('.d.right'));
                    setLook(3);
                }
            }, 3000);
        }
    }
    if (m === DECK) {
        look = 0;
        sel = KITES;
        homeTouched = false;
        input.touched = false;
        input.aim = null;
    }
    if (m === INSTALL) {
        $('.copied').textContent = '';
        setup.classList.remove('done');
    }
    if (m === HERO) {
        phase = target = sel;
        duration = 0;
    }
    dress();
    legends();
}
function marker() {
    const on = $('.steps a[aria-current]'),
        line = $('.steps i');
    line.style.opacity = on ? 1 : 0;
    if (on) line.style.cssText += `;translate:${on.offsetLeft + 12}px 0;scale:${on.offsetWidth - 24} 1`;
}

const meter = () => {
    $('.hud').textContent = `FPS      ${String(Math.min(fps, 240)).padStart(3)}\nFRAME  ${(1000 / Math.max(1, fps)).toFixed(1).padStart(5)} ms`;
};
let leanAt = 0,
    frames = 0,
    fpsAt = 0,
    fps = 60;
function tick(now) {
    const dt = clamp((now - last) / 1000, 0, 0.05);
    last = now;
    let busy = false;
    const lean = leanAt ? clamp((now - leanAt) / 1900, 0, 1) : 1;
    if (leanAt && (lean === 1 || touched || scrollY > 2)) leanAt = 0;
    const want = clamp(scrollY / view.h + (leanAt ? 0.34 * Math.sin(lean * Math.PI) ** 2 : 0), 0, 5);
    if (leanAt) busy = true;
    if (still.matches) {
        const s = Math.round(want);
        busy = false;
        pos = s;
    } else if (Math.abs(want - pos) > 0.0004) {
        pos += (want - pos) * (1 - Math.exp(-dt * 11));
        busy = true;
    } else pos = want;
    if (intro < 1 && ready) {
        startedAt ||= now;
        intro = Math.min(1, (now - startedAt) / 2600);
        busy = true;
        if (intro === 1) setTimeout(() => !touched && moment === HERO && dpad(1, 0, false), 420);
        if (intro === 1)
            setTimeout(() => {
                if (!touched && scrollY < 2 && moment === HERO) {
                    leanAt = performance.now();
                    wake();
                }
            }, 1900);
    } else if (duration) {
        const t = Math.min(1, (now - startedAt) / duration);
        phase = from + (target - from) * (1 - (1 - t) ** 3.2);
        if (t === 1) {
            duration = 0;
            phase = target;
        }
        busy = true;
    }
    apply();
    if (running && !paused && onAir()) {
        if (sel === KITES) {
            if (!still.matches) kites.step(dt, input);
            kites.draw();
        }
        busy = !still.matches;
        frames++;
        if (now - fpsAt > 500) {
            fps = Math.round((frames * 1000) / (now - fpsAt));
            frames = 0;
            fpsAt = now;
        }
        if (hud) meter();
    }
    if (busy && visible) requestAnimationFrame(tick);
    else ticking = false;
}
function wake() {
    if (ticking || !visible || !K.length) return;
    ticking = true;
    last = performance.now();
    requestAnimationFrame(tick);
}

for (const [cls, x, y] of [
    ['left', -1, 0],
    ['right', 1, 0],
    ['up', 0, -1],
    ['down', 0, 1],
])
    $(`.d.${cls}`).addEventListener('click', () => {
        if (!(moment === PLAY && !paused)) dpad(x, y);
    });
orange.addEventListener('click', () => press('orange'));
yellow.addEventListener('click', () => press('yellow'));
primary.addEventListener('click', () => press('orange'));
second.addEventListener('click', () => press('yellow'));
for (const [cls, d] of [
    ['.deck-left', -1],
    ['.deck-right', 1],
])
    $(cls).addEventListener('click', () => {
        homeTouched = true;
        if (running) return;
        select(sel + d, true);
    });
$('.deck-a').addEventListener('click', () => deck(true));
$('.deck-b').addEventListener('click', () => deck(false));
const steer = (name, on) => {
    if (!onAir() || paused || !running) return;
    input[name] = on;
    if (on && name !== 'up') input.aim = null;
    if (on) input.touched = homeTouched = true;
};
const hold = (el, name) => {
    el.addEventListener('pointerdown', (e) => {
        if (onAir() && running && !paused) {
            el.setPointerCapture(e.pointerId);
            steer(name, 1);
        }
    });
    for (const type of ['pointerup', 'pointercancel'])
        el.addEventListener(type, () => {
            input[name] = 0;
        });
};
let seenX = -1,
    seenY = -1;
addEventListener('pointermove', (e) => {
    const moved = Math.hypot(e.clientX - seenX, e.clientY - seenY) > 2 && seenX >= 0;
    seenX = e.clientX;
    seenY = e.clientY;
    if (!moved || !onAir() || !running || paused || sel !== KITES || !game.contains(e.target)) return;
    if (e.pointerType !== 'mouse' && !input.up) return;
    const r = game.getBoundingClientRect();
    input.aim = { x: (e.clientX - r.left) / r.width, y: e.pointerType === 'mouse' ? (e.clientY - r.top) / r.height : null };
    input.touched = homeTouched = true;
});
hold(orange, 'up');
hold(primary, 'up');
hold(game, 'up');
hold($('.d.up'), 'up');
hold($('.d.left'), 'left');
hold($('.d.right'), 'right');
hold($('.deck-a'), 'up');

const KEYS = { ArrowLeft: 'left', ArrowRight: 'right' };
addEventListener('keydown', (e) => {
    if (e.altKey || e.ctrlKey || e.metaKey) return;
    const flying = onAir() && running && !paused;
    if (flying && KEYS[e.key]) {
        e.preventDefault();
        return steer(KEYS[e.key], 1);
    }
    if (flying && e.key === 'Enter' && !e.target.closest('a,button')) return steer('up', 1);
    if (KEYS[e.key]) {
        e.preventDefault();
        return dpad(e.key === 'ArrowLeft' ? -1 : 1, 0);
    }
    if (e.key === 'Enter' && !e.target.closest('a,button')) return press('orange');
    if (e.key === 'Escape' && moment === PLAY && running) pause(!paused);
});
addEventListener('keyup', (e) => {
    if (KEYS[e.key]) input[KEYS[e.key]] = 0;
    if (e.key === 'Enter') input.up = 0;
});

let drag = null;
orbitCanvas.addEventListener('pointerdown', (e) => {
    if (e.button || moment !== HERO) return;
    if (intro < 1) intro = 1;
    touched = true;
    drag = { x: e.clientX, phase, at: e.timeStamp, last: e.clientX, speed: 0 };
    duration = 0;
    orbitCanvas.setPointerCapture(e.pointerId);
    orbitCanvas.classList.add('held');
});
orbitCanvas.addEventListener('pointermove', (e) => {
    if (!drag) return;
    drag.speed = 0.6 * drag.speed + 0.4 * ((e.clientX - drag.last) / Math.max(1, e.timeStamp - drag.at));
    drag.last = e.clientX;
    drag.at = e.timeStamp;
    phase = drag.phase - (e.clientX - drag.x) / (base.heroTv.w * 0.42);
    wake();
});
function release() {
    if (!drag) return;
    settle(Math.round(phase - (drag.speed * 140) / (base.heroTv.w * 0.42)), 520);
    drag = null;
    orbitCanvas.classList.remove('held');
}
orbitCanvas.addEventListener('pointerup', release);
orbitCanvas.addEventListener('pointercancel', release);

let swipe = null;
ui.addEventListener('pointerdown', (e) => {
    swipe = { x: e.clientX, y: e.clientY };
    suppress = false;
});
ui.addEventListener('pointerup', (e) => {
    if (!swipe) return;
    const dx = e.clientX - swipe.x;
    if (Math.abs(dx) > 34 && Math.abs(dx) > Math.abs(e.clientY - swipe.y) && !(running && !paused)) {
        suppress = true;
        setTimeout(() => {
            suppress = false;
        }, 50);
        dpad(dx < 0 ? 1 : -1, 0);
    }
    swipe = null;
});

let polling = false,
    held = '';
function poll() {
    const p = navigator.getGamepads().find((one) => one);
    if (!p) {
        polling = false;
        return;
    }
    const b = (n) => p.buttons[n]?.pressed,
        ax = p.axes[0] ?? 0,
        ay = p.axes[1] ?? 0;
    const x = b(14) || ax < -0.5 ? -1 : b(15) || ax > 0.5 ? 1 : 0,
        y = b(12) || ay < -0.5 ? -1 : b(13) || ay > 0.5 ? 1 : 0;
    const now = `${x}${y}${b(0) ? 'a' : ''}${b(1) || b(16) || b(3) ? 'b' : ''}`;
    if (onAir() && running && !paused) {
        if (x || b(0) || y < 0) input.touched = homeTouched = true;
        if (input.touched) {
            input.left = +(x < 0);
            input.right = +(x > 0);
            input.up = +(b(0) || y < 0);
        }
    }
    if (now !== held && visible) {
        if (now.includes('a') && !held.includes('a')) press('orange');
        else if (now.includes('b') && !held.includes('b')) press('yellow');
        else if (x && !held.startsWith(`${x}`) && !(moment === PLAY && !paused)) dpad(x, 0);
        else if (y && moment !== HERO) go(clamp(moment + y, 0, 5));
    }
    held = now;
    requestAnimationFrame(poll);
}
addEventListener('gamepadconnected', () => {
    if (!polling) {
        polling = true;
        poll();
    }
});

document.addEventListener('focusin', (e) => {
    if (e.target.closest('.scene')) scene.scrollTop = scene.scrollLeft = 0;
});
addEventListener('scroll', wake, { passive: true });
new IntersectionObserver(([entry]) => {
    visible = entry.isIntersecting;
    wake();
}).observe(scene);
new ResizeObserver(() => {
    measure();
    apply();
    marker();
    wake();
}).observe(scene);
document.fonts.ready.then(marker);
document.addEventListener('visibilitychange', () => {
    visible = !document.hidden;
    wake();
});
day.addEventListener('change', () => {
    orbit?.light();
    wake();
});

setDistro(0);
setTool(0);
measure();
pos = clamp(scrollY / view.h, 0, 5);
if (pos > 0.5) intro = 1;
apply();
(orbit ? orbit.load() : Promise.resolve()).then(() => {
    ready = true;
    if (still.matches || pos > 0.5) phase = target = sel;
    scene.classList.add('live');
    wake();
});
kites.ready.then(wake);
