export function createKites(canvas) {
    const g = canvas.getContext('2d');
    const sky = Object.assign(new Image(), { src: '/landing/kites-sky.webp' });
    const roofs = Object.assign(new Image(), { src: '/landing/kites-roofs.webp' });
    const TAIL = 16;
    const kite = { x: 0.36, y: 0.42, vx: 0, vy: 0, a: 0 };
    const others = [
        { x: 0.74, y: 0.24, s: 0.42, p: 1 },
        { x: 0.88, y: 0.44, s: 0.27, p: 3 },
    ];
    let far = 0,
        popped = 0;
    let t = 0;
    const trail = (k) => Array.from({ length: TAIL }, (_, i) => ({ x: k.x - i * 0.013, y: k.y + 0.05 + i * 0.008 }));
    kite.tails = [trail(kite), trail(kite)];
    for (const k of others) k.tails = [trail(k)];

    function pull(points, x, y, link, sway) {
        points[0].x = x;
        points[0].y = y;
        for (let i = 1; i < points.length; i++) {
            const a = points[i - 1],
                b = points[i];
            b.x -= 0.0042;
            b.y += 0.0012 + Math.sin(t * 5 - i * 0.55 + sway) * 0.0011;
            const dx = b.x - a.x,
                dy = b.y - a.y,
                d = Math.hypot(dx, dy) || 1e-6;
            b.x = a.x + (dx / d) * link;
            b.y = a.y + (dy / d) * link;
        }
    }

    const bows = [];
    let worn = [],
        due = 0,
        wide = 16 / 9,
        size = 1;
    function fit() {
        const next = canvas.width / canvas.height;
        if (next === wide && bows.length) return;
        wide = next;
        size = wide < 1 ? 0.66 : 1;
        kite.tails = [0, 1].map(() => trail({ x: kite.x * wide, y: kite.y }));
        bows.length = 0;
        for (const [x, y] of [
            [0.62, 0.3],
            [0.93, 0.5],
        ])
            bows.push({ x: x * wide, y, p: x * 9, c: bows.length });
    }

    function step(dt, input) {
        t += dt;
        far += dt * 0.035;
        const free = !input.touched;
        const goal = free ? bows.find((b) => b.x > kite.x * wide - 0.02) : null;
        const aim = goal ? { x: 0.36, y: goal.y } : input.aim;
        if (aim?.y != null) kite.vy += ((aim.y - kite.y) * (free ? 2.2 : 16) - kite.vy * (free ? 2.4 : 6.5)) * dt;
        else kite.vy += ((input.up ? -0.95 : 0.5) - kite.vy * 2.4) * dt * 0.8;
        if (aim) kite.vx += ((aim.x - kite.x) * (free ? 2 : 16) - kite.vx * (free ? 2.4 : 6.5)) * dt;
        else kite.vx += ((input.right - input.left) * 1.4 - kite.vx * 3) * dt;
        kite.y += kite.vy * dt;
        kite.x += kite.vx * dt;
        if (kite.y < 0.13) {
            kite.y = 0.13;
            kite.vy *= -0.2;
        }
        if (kite.y > 0.68) {
            kite.y = 0.68;
            kite.vy *= -0.4;
        }
        kite.x = Math.min(0.92, Math.max(0.1, kite.x));
        kite.a += (Math.max(-0.5, Math.min(1.25, 0.42 + kite.vy * 0.9 + kite.vx * 0.7)) + Math.sin(t * 1.7) * 0.05 - kite.a) * Math.min(1, dt * 7);
        const s = 0.105 * size;
        const X = kite.x * wide;
        const foot = { x: X - Math.sin(kite.a) * s * 1.15, y: kite.y + Math.cos(kite.a) * s * 1.15 };
        pull(kite.tails[0], foot.x, foot.y, 0.0165 * size, 0);
        pull(kite.tails[1], foot.x, foot.y, 0.0125 * size, 1.4);
        due -= dt;
        if (due < 0) {
            due = 1.5;
            if (bows.length < 5) bows.push({ x: wide + 0.1, y: 0.17 + ((Math.sin(t * 7.3) + 1) / 2) * 0.46, p: t, c: Math.floor(t * 3) % 3 });
        }
        for (const b of bows) {
            b.x -= dt * 0.17;
            if (Math.hypot(b.x - X, b.y - kite.y) < 0.115 * size) {
                b.x = -9;
                worn = [...worn, b.c].slice(-6);
                popped = 1;
            }
        }
        for (let i = bows.length; i--; ) if (bows[i].x < -0.1) bows.splice(i, 1);
        popped = Math.max(0, popped - dt * 3.4);
        for (const k of others) {
            k.a = 0.4 + Math.sin(t * 1.3 + k.p) * 0.12;
            k.cy = k.y + Math.sin(t * 0.7 + k.p) * 0.03;
            pull(k.tails[0], k.x - Math.sin(k.a) * s * 1.15 * k.s, k.cy + Math.cos(k.a) * s * 1.15 * k.s, 0.014 * k.s * 1.4, k.p);
        }
    }

    function ribbon(points, H, wide, colour) {
        g.lineJoin = g.lineCap = 'round';
        const edge = (side) =>
            points.map((p, i) => {
                const n = points[Math.min(points.length - 1, i + 1)],
                    q = points[Math.max(0, i - 1)];
                const dx = n.x - q.x,
                    dy = n.y - q.y,
                    d = Math.hypot(dx, dy) || 1;
                const w = side * wide * (1 - (i / points.length) * 0.35) * (0.62 + 0.38 * Math.cos(i * 0.9 - t * 4));
                return [(p.x - (dy / d) * w) * H, (p.y + (dx / d) * w) * H];
            });
        const ring = [...edge(1), ...edge(-1).reverse()];
        g.fillStyle = colour;
        g.beginPath();
        for (const [x, y] of ring) g.lineTo(x, y);
        g.fill();
    }

    function paper(k, H, s) {
        g.save();
        g.shadowColor = 'rgb(90 40 10 / .34)';
        g.shadowBlur = H * 0.02 * s;
        g.shadowOffsetX = H * 0.012 * s;
        g.shadowOffsetY = H * 0.022 * s;
        for (const [i, points] of k.tails.entries()) ribbon(points, H, 0.0085 * s, i ? '#b82c1a' : '#d23a22');
        g.translate(k.x * H, (k.cy ?? k.y) * H);
        g.rotate(k.a);
        const u = 0.105 * s * H;
        const at = [
            [0, -u],
            [u * 0.74, -u * 0.12],
            [0, u * 1.15],
            [-u * 0.74, -u * 0.12],
        ];
        const face = (list, colour) => {
            g.fillStyle = colour;
            g.beginPath();
            for (const [x, y] of list) g.lineTo(x, y);
            g.fill();
        };
        face(at, '#cf351f');
        g.shadowColor = 'transparent';
        const c = [0, -u * 0.12];
        face([at[0], at[1], c], '#e4543a');
        face([at[1], at[2], c], '#c92f1b');
        face([at[2], at[3], c], '#d8402a');
        face([at[3], at[0], c], '#ee6a4d');
        g.strokeStyle = 'rgb(255 225 200 / .5)';
        g.lineWidth = Math.max(1, u * 0.018);
        g.beginPath();
        g.moveTo(...at[0]);
        g.lineTo(...at[2]);
        g.moveTo(...at[3]);
        g.lineTo(...at[1]);
        g.stroke();
        g.restore();
    }

    const PAPER = [
        ['#f4b52e', '#d9931a'],
        ['#3f8fa6', '#2c6f85'],
        ['#fff6e3', '#e6d3b1'],
    ];
    function bow(x, y, a, s, c, H) {
        g.save();
        g.translate(x * H, y * H);
        g.rotate(a);
        const u = s * H;
        g.shadowColor = 'rgb(90 40 10 / .34)';
        g.shadowBlur = u * 0.3;
        g.shadowOffsetX = u * 0.12;
        g.shadowOffsetY = u * 0.3;
        for (const d of [-1, 1]) {
            g.fillStyle = PAPER[c][0];
            g.beginPath();
            g.moveTo(0, 0);
            g.lineTo(d * u, -u * 0.62);
            g.lineTo(d * u * 0.92, u * 0.6);
            g.fill();
            g.shadowColor = 'transparent';
            g.fillStyle = PAPER[c][1];
            g.beginPath();
            g.moveTo(0, 0);
            g.lineTo(d * u * 0.95, 0);
            g.lineTo(d * u * 0.92, u * 0.6);
            g.fill();
        }
        g.restore();
    }

    function pan(image, shift, top, h, W) {
        if (!image.complete || !image.naturalWidth) return;
        const w = (image.naturalWidth / image.naturalHeight) * h;
        const first = Math.floor(shift / w);
        for (let n = first; n * w - shift < W; n++) {
            const x = n * w - shift;
            g.save();
            if (((n % 2) + 2) % 2) {
                g.translate(x + w, 0);
                g.scale(-1, 1);
            } else g.translate(x, 0);
            g.drawImage(image, 0, top, w + 0.6, h);
            g.restore();
        }
    }

    function draw() {
        const W = canvas.width,
            H = canvas.height;
        g.clearRect(0, 0, W, H);
        pan(sky, far * H * 0.7, 0, H * 1.02, W);
        for (const k of others) {
            const x = k.x;
            const shift = x * wide - x;
            g.save();
            g.translate(shift * H, 0);
            paper(k, H, k.s * size);
            g.restore();
        }
        for (const b of bows) bow(b.x, b.y + Math.sin(t * 1.8 + b.p) * 0.012, Math.sin(t * 1.4 + b.p) * 0.3, 0.036 * size, b.c, H);
        paper({ ...kite, x: kite.x * wide }, H, size * (1 + Math.sin(popped * Math.PI) * 0.12));
        worn.forEach((c, i) => {
            const p = kite.tails[0][3 + i * 2],
                q = kite.tails[0][2 + i * 2];
            bow(p.x, p.y, Math.atan2(p.y - q.y, p.x - q.x) + Math.PI / 2, 0.021 * size, c, H);
        });
        pan(roofs, far * H * 4.2, H * 0.755, H * 0.25, W);
    }
    fit();
    for (let i = 0; i < 160; i++) step(1 / 60, { touched: false, left: 0, right: 0 });
    return { step, draw, fit, ready: Promise.all([sky, roofs].map((i) => i.decode().catch(() => {}))) };
}
