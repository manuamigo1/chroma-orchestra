// ---------------------------------------------------------------------------------------------
// Portada: un panorama que va del día a la noche, en cinco capas, con su título y su pregunta. Aquí
// solo se pinta; lo que se mueve (paralaje, pentagrama, criaturas, luciérnagas) es de godot/ui/welcome.gd.
// ---------------------------------------------------------------------------------------------
const NIGHT_OF = X => smooth(0.40, 0.66, X); // Cuánta noche hay en cada punto del panorama
const ramp = stops => X => { let i = 0; while (i < stops.length - 2 && X > stops[i + 1][0]) i++; const [a, b] = [stops[i], stops[i + 1]]; return blendHex(a[1], b[1], clamp((X - a[0]) / (b[0] - a[0]))); };
const SKY = [[0, "#fdf0d2"], [0.18, "#fde6bd"], [0.33, "#fbcfa2"], [0.45, "#f2a69a"], [0.55, "#b97fae"], [0.66, "#665a9c"], [0.80, "#33316f"], [1, "#1d1c49"]];
const FAR = [[0, "#b9d3dc"], [0.22, "#a9c8cf"], [0.38, "#c9a9b8"], [0.52, "#9a7cad"], [0.68, "#4f4a8c"], [1, "#2b2a62"]];
const MID = [[0, "#d3e08a"], [0.22, "#bcd67c"], [0.40, "#a8c284"], [0.52, "#6b8f86"], [0.68, "#34567c"], [1, "#20295c"]];
const NEAR = [[0, "#a3cb52"], [0.25, "#93c04f"], [0.42, "#79a856"], [0.54, "#437267"], [0.70, "#213f63"], [1, "#161f49"]];
const FRONT = [[0, "#6a9c42"], [0.3, "#588a44"], [0.5, "#2c5350"], [0.7, "#142c4c"], [1, "#0d1435"]];
const bump = (X, at, w) => Math.exp(-(((X - at) / w) ** 2));

const RIDGES = {
  far: X => 540 - 150 * bump(X, 0.10, 0.055) - 95 * bump(X, 0.205, 0.05) - 60 * bump(X, 0.36, 0.09) - 110 * bump(X, 0.70, 0.06) - 165 * bump(X, 0.80, 0.055) - 90 * bump(X, 0.99, 0.08) - 16 * n1(X * 38) - 7 * n1(X * 120),
  mid: X => 630 - 74 * bump(X, 0.02, 0.10) - 52 * bump(X, 0.42, 0.13) - 66 * bump(X, 0.74, 0.12) - 40 * bump(X, 1.02, 0.08) - 9 * n1(X * 22 + 5),
  near: X => 752 - 36 * bump(X, 0.13, 0.12) - 26 * bump(X, 0.46, 0.13) + 44 * bump(X, 0.655, 0.085) - 26 * bump(X, 0.93, 0.13) - 6 * n1(X * 26 + 9),
  front: X => 878 - 60 * bump(X, 0, 0.10) - 74 * bump(X, 1, 0.12) + 16 * bump(X, 0.5, 0.25) - 8 * n1(X * 30 + 3),
};

const Cover = {
  VW: 1700, top: 0, k: 1, scale: 1, // Ancho del panorama y altura de cielo de más, en unidades del dibujo

  across(c, stops, light = 0) { const g = c.createLinearGradient(0, 0, this.VW, 0); for (const [x, col] of stops) g.addColorStop(x, light >= 0 ? tint(col, "#ffffff", light) : tint(col, "#100c30", -light)); return g; },
  ridge(f, step = 6) { const p = []; for (let x = -40; x <= this.VW + 40; x += step) p.push([x, f(x / this.VW)]); return p; },
  land(p) { return [...p, [this.VW + 60, 1000], [-60, 1000]]; },

  sky(c) {
    const { VW, top } = this, y0 = -top - 40, col = ramp(SKY);
    const g = c.createLinearGradient(0, 480, VW, 120); for (const [x, h] of SKY) g.addColorStop(x, h); c.fillStyle = g; c.fillRect(-40, y0, VW + 80, 1100 + top);
    // Aguadas grandes, unas sobre otras, con su borde húmedo.
    for (let i = 0; i < 74; i++) {
      const X = rnd(i), y = mix(y0, 640, rnd(i + 0.2)), r = 60 + 190 * rnd(i + 0.4), base = col(clamp(X + 0.16 * (rnd(i + 0.6) - 0.5))), n = NIGHT_OF(X);
      const p = wobble(oval(X * VW, y, r * 1.7, r * 0.55, 60, rnd(i) * 6), r * 0.22, i), light = rnd(i + 0.8) > 0.45;
      const to = light ? (n > 0.5 ? [112, 96, 190] : [255, 250, 232]) : (n > 0.5 ? [18, 16, 62] : [246, 176, 138]);
      wash(c, path(curve(p.filter((_, k) => k % 5 === 0), true)), css(base.map((v, k) => mix(v, to[k], 0.55)), 1), css(base.map(v => v * 0.8)), 1, { alpha: n > 0.5 ? 0.17 : 0.20, rim: 0.45, water: 0.5, pigment: n > 0.5 ? 0.35 : 0.05 });
    }
    const glow = (X, y, r, a, b) => { const q = c.createRadialGradient(X * VW, y, 0, X * VW, y, r); q.addColorStop(0, a); q.addColorStop(1, b); c.fillStyle = q; c.fillRect(-40, y0, VW + 80, 1100 + top); };
    glow(0.278, 566, 430, "rgba(255,240,176,.95)", "rgba(255,226,150,0)"); glow(0.52, 600, 420, "rgba(255,150,140,.40)", "rgba(255,150,140,0)"); glow(0.86, 640, 460, "rgba(112,92,200,.42)", "rgba(112,92,200,0)");
    c.lineCap = "round"; // Vetas largas de lápiz de color
    for (let i = 0; i < 360; i++) { const X = rnd(i + 0.11), y = mix(y0, 620, rnd(i + 0.31)), l = 40 + 150 * rnd(i + 0.51), n = NIGHT_OF(X);
      c.strokeStyle = n > 0.5 ? css([150, 136, 224], 0.05 + 0.07 * rnd(i)) : css([236, 150, 110], 0.05 + 0.08 * rnd(i)); c.lineWidth = 1 + 1.6 * rnd(i + 0.7);
      c.beginPath(); c.moveTo(X * VW, y); c.quadraticCurveTo(X * VW + l / 2, y - 6 + 12 * rnd(i + 0.9), X * VW + l, y - 3); c.stroke(); }
    for (let i = 0; i < 190; i++) { // Estrellas: puntos de tiza y alguna cruz
      const X = 0.54 + 0.46 * Math.sqrt(rnd(i + 0.13)), y = mix(y0, 520, rnd(i + 0.33)), n = NIGHT_OF(X), r = 0.9 + 2.2 * rnd(i + 0.53) ** 3; if (n < rnd(i + 0.73) * 0.9) continue;
      c.fillStyle = css(rnd(i) > 0.3 ? [255, 243, 214] : [186, 204, 255], n * (0.45 + 0.5 * rnd(i + 0.2))); c.beginPath(); c.arc(X * VW, y, r, 0, TAU); c.fill();
      if (i % 11 === 0) for (const [dx, dy] of [[1, 0], [0, 1]]) line(c, [[X * VW - dx * 11, y - dy * 11], [X * VW, y], [X * VW + dx * 11, y + dy * 11]], css([255, 243, 214], n * 0.9), 2.6, i, false, 0.5); }
    for (const [X, y, s] of [[0.205, 300, 0.8], [0.405, 372, 0.62], [0.030, 250, 0.7]]) this.puff(c, X * VW, y, s);
    for (const [X, y, s] of [[0.33, 330, 1], [0.352, 316, 0.8], [0.316, 312, 0.7]]) line(c, curve([[X * VW - 13 * s, y - 5 * s], [X * VW - 5 * s, y - 8 * s], [X * VW, y], [X * VW + 5 * s, y - 8 * s], [X * VW + 13 * s, y - 4 * s]]), "rgba(92,66,84,.75)", 2.6, X * 9);
  },

  puff(c, x, y, s) {
    const P = path([[-46, 4, 26], [-14, -12, 34], [26, -4, 28], [54, 8, 19]].map(([a, b, r], i) => wobble(oval(x + a * s, y + b * s, r * s), 1.4, i + x)).concat([oval(x + 4 * s, y + 14 * s, 66 * s, 15 * s)]));
    wash(c, P, "rgba(255,255,252,.9)", "#e2a98f", 0.9, { alpha: 0.75, rim: 0.7 });
    for (const [a, b, r, q] of [[-14, -12, 24, 3.6], [26, -4, 18, 3.9], [-46, 6, 15, 3.4]]) line(c, Array.from({ length: 16 }, (_, i) => [x + (a + r * Math.cos(q + i * 0.17)) * s, y + (b + r * Math.sin(q + i * 0.17)) * s]), "rgba(150,96,92,.45)", 1.8, a);
  },

  far(c) {
    const { VW } = this, p = this.ridge(RIDGES.far, 5), P = path(this.land(p));
    wash(c, P, this.across(c, FAR), "rgba(60,54,110,.55)", 1.1, { rim: 0.8, water: 0.5 });
    hatch(c, P, [-40, 360, VW + 40, 700], "rgba(70,64,120,.16)", 10, 1.6, 1.15, 3, 0.7);
    c.save(); c.clip(P);
    for (const [X, w, h] of [[0.10, 0.030, 46], [0.205, 0.022, 28], [0.80, 0.028, 52], [0.70, 0.022, 30]]) { // Nieve
      const y = RIDGES.far(X), z = []; for (let i = 0; i <= 8; i++) z.push([(X + w * (1 - i / 4)) * VW, y + h * (0.75 + 0.55 * (i % 2)) - 8]);
      const q = path([[(X - w) * VW, y - 30], [(X + w) * VW, y - 30], ...z]); wash(c, q, X < 0.5 ? "#fffaf0" : "#b9b4ee", X < 0.5 ? "#93b1bf" : "#6a64b4", 0.8, { alpha: 0.9 }); }
    const m = c.createLinearGradient(0, 470, 0, 640); m.addColorStop(0, "rgba(255,240,214,0)"); m.addColorStop(1, "rgba(255,240,214,.60)"); c.fillStyle = m; for (let i = 0; i < 40; i++) { c.globalAlpha = 1 - smooth(0.30, 0.66, i / 60); c.fillRect(-40 + i / 60 * VW, 400, VW / 60, 400); } c.globalAlpha = 1;
    c.restore();
    line(c, wobble(p, 0.8, 4), "rgba(72,60,104,.55)", 2.4, 1, false, 0.01);
  },

  mid(c) {
    const { VW } = this, p = this.ridge(RIDGES.mid), P = path(this.land(p));
    wash(c, P, this.across(c, MID), "rgba(40,60,70,.6)", 1.1, { water: 0.45 });
    c.save(); c.clip(P);
    // Bancales a lápiz que siguen la ladera; de día, cada franja con su color.
    for (let j = 1; j < 9; j++) { const q = this.ridge(X => RIDGES.mid(X) + j * 15 + j * j * 1.1 + 5 * Math.sin(X * 30 + j), 8);
      line(c, wobble(q, 1.2, j), this.across(c, [[0, "#6f9440"], [0.45, "#5c7f5c"], [0.62, "#4a6f96"], [1, "#4a4f98"]]), 1.7, j); }
    for (const [X, w, col] of [[0.055, 0.05, "#f0cf63"], [0.19, 0.04, "#e9a65a"], [0.44, 0.045, "#eec768"]]) { const q = []; for (let i = 0; i <= 10; i++) q.push([(X - w + 2 * w * i / 10) * VW, RIDGES.mid(X - w + 2 * w * i / 10) + 17]); for (let i = 10; i >= 0; i--) q.push([(X - w * 1.2 + 2.4 * w * i / 10) * VW, RIDGES.mid(X - w * 1.2 + 2.4 * w * i / 10) + 47]); wash(c, path(q), col, "#a8762a", 1, { alpha: 0.7 }); }
    c.restore();
    hatch(c, P, [-40, 540, VW + 40, 900], this.across(c, [[0, "#6f9440"], [0.45, "#5c7f5c"], [0.62, "#2c4a74"], [1, "#171c4c"]]), 13, 1.5, 1.2, 5, 0.42);
    line(c, wobble(p, 0.9, 7), this.across(c, [[0, "#4b6636"], [0.5, "#38545a"], [1, "#0f1236"]]), 3, 2, false, 0.01);
    for (const [X, s, k] of [[0.022, 1.05, 0], [0.052, 0.8, 1], [0.222, 0.62, 2], [0.408, 0.95, 0], [0.432, 0.7, 3]]) this.lolly(c, X * VW, RIDGES.mid(X) + 5, s, ["#a9c957", "#e3a04c", "#e9c04f", "#86b25c"][k]);
    for (const [X, s] of [[0.70, 0.9], [0.722, 1.25], [0.746, 1.0], [0.768, 0.75], [0.836, 0.9], [0.985, 1.1]]) this.pine(c, X * VW, RIDGES.mid(X) + 8, s);
  },

  lolly(c, x, y, s, col) {
    line(c, curve([[x, y], [x + 1.5 * s, y - 20 * s], [x, y - 42 * s]]), "#6f4a34", 7 * s, x, false, 0.03);
    const o = wobble(oval(x, y - 60 * s, 25 * s, 27 * s), 1.8 * s, x), P = path(o); wash(c, P, col, tint(col, "#3c4a20", 0.5), 0.8 * s); line(c, o, INK, 2.6 * s, x, true);
    const sp = []; for (let i = 0; i < 44; i++) { const a = i * 0.36, r = 21 * s * (1 - i / 48); sp.push([x + r * Math.cos(a), y - 60 * s + r * Math.sin(a)]); } line(c, sp, tint(col, INK, 0.55, 0.8), 1.8 * s, x);
  },
  pine(c, x, y, s) {
    line(c, [[x, y], [x, y - 22 * s]], "#171335", 8 * s, x, false, 0.02);
    for (let i = 0; i < 3; i++) { const b = y - (14 + 22 * i) * s, w = (30 - 7 * i) * s, h = 40 * s, p = wobble(curve([[x, b - h], [x + w * 0.45, b - h * 0.35], [x + w, b], [x + w * 0.35, b - 4 * s], [x - w * 0.35, b - 4 * s], [x - w, b], [x - w * 0.45, b - h * 0.35]], true, 5), 1.2, x + i);
      wash(c, path(p), "#2f5a82", "#11163f", 0.8 * s); line(c, p, "#100e30", 2.6 * s, x + i, true); }
  },

  near(c) {
    const { VW } = this, p = this.ridge(RIDGES.near), P = path(this.land(p));
    // La estrella cuelga de la rama; el árbol separa el día de la noche.
    this.tree(c, 0.487 * VW, RIDGES.near(0.487) + 14); this.house(c, 0.906 * VW, RIDGES.near(0.906) + 12);
    wash(c, P, this.across(c, NEAR), "rgba(24,44,48,.65)", 1.2, { water: 0.42, pigment: 0.55 });
    hatch(c, P, [-40, 680, VW + 40, 960], this.across(c, [[0, "#4f7a2c"], [0.42, "#3d6a40"], [0.60, "#1d3b56"], [1, "#0b1034"]]), 10, 1.7, 1.35, 9, 0.62);
    line(c, wobble(p, 1, 9), this.across(c, [[0, "#38551f"], [0.5, "#1f4442"], [1, "#0a0c2a"]]), 3.6, 3, false, 0.01);
    // Un sendero claro que cruza de un lado al otro.
    const road = [], back = []; for (let i = 0; i <= 40; i++) { const X = mix(0.17, 0.60, i / 40), y = 806 + 26 * Math.sin(i / 40 * 7.4) + 8 * (i / 40); road.push([X * VW, y - 9]); back.unshift([X * VW, y + 11]); }
    const R = wobble([...road, ...back], 1.6, 2), rg = c.createLinearGradient(0.17 * VW, 0, 0.60 * VW, 0); rg.addColorStop(0, "#f3dfae"); rg.addColorStop(0.7, "#d5b79a"); rg.addColorStop(1, "#6a6f9a"); wash(c, path(R), rg, "#8a6a40", 1, { alpha: 0.85 }); line(c, R, "rgba(58,47,69,.55)", 2, 4, true);
    this.pond(c, 0.662 * VW, 815);
    for (let i = 0; i < 260; i++) { // Matas de hierba
      const X = rnd(i + 0.17), y = mix(RIDGES.near(X) - 1, 895, rnd(i + 0.37) ** 1.4); if (Math.abs(X - 0.662) < 0.105 && y > 765) continue; const n = NIGHT_OF(X), h = 8 + 13 * rnd(i + 0.57);
      for (let k = -1; k <= 1; k++) line(c, curve([[X * VW + k * 3, y], [X * VW + k * 4, y - h * 0.6], [X * VW + k * 8, y - h]]), n > 0.5 ? "rgba(92,142,190,.60)" : "rgba(56,92,32,.75)", 2.2, i + k, false, 0.6); }
    for (let i = 0; i < 46; i++) { const X = rnd(i + 0.19), n = NIGHT_OF(X), y = mix(RIDGES.near(X) + 14, 885, rnd(i + 0.39)); if (Math.abs(X - 0.662) < 0.11 || Math.abs(X - 0.79) < 0.05) continue; this.flower(c, X * VW, y, 0.7 + 0.6 * rnd(i + 0.59), n > 0.5 ? ["#8fb6ff", "#c9a2ff", "#7fe0e0"][i % 3] : ["#f2647c", "#fff4e2", "#f7b63e", "#c67ad0"][i % 4], n > 0.5); }
    for (const [X, s] of [[0.052, 1.25], [0.078, 0.85], [0.262, 0.9]]) this.mushroom(c, X * VW, RIDGES.near(X) + 26, s);
    const g = c.createRadialGradient(0.79 * VW, 760, 0, 0.79 * VW, 760, 190); g.addColorStop(0, "rgba(255,150,64,.60)"); g.addColorStop(1, "rgba(255,120,60,0)"); c.save(); c.clip(P); c.globalCompositeOperation = "screen"; c.fillStyle = g; c.fillRect(0, 500, VW, 500); c.restore();
    for (let i = 0; i < 9; i++) { const a = i / 9 * TAU, o = wobble(oval(0.79 * VW + 66 * Math.cos(a), RIDGES.near(0.79) + 17 + 13 * Math.sin(a), 11, 8, 16), 1.4, i); wash(c, path(o), "#8b86a8", "#2c2850", 0.7); line(c, o, INK_NIGHT, 2.4, i, true); } // Piedras de la hoguera
  },

  flower(c, x, y, s, col, night) {
    line(c, curve([[x, y], [x + 2 * s, y - 9 * s], [x, y - 17 * s]]), night ? "#6b9cc0" : "#4b7430", 2.4 * s, x);
    for (let i = 0; i < 5; i++) { const a = i / 5 * TAU + x, q = oval(x + 5.4 * s * Math.cos(a), y - 19 * s + 5.4 * s * Math.sin(a), 4.4 * s, 4.4 * s, 12); c.fillStyle = col; c.fill(path(q)); line(c, q, night ? "rgba(23,16,56,.8)" : "rgba(58,47,69,.7)", 1.3 * s, i, true); }
    c.fillStyle = night ? "#fff3c4" : "#f6c445"; c.beginPath(); c.arc(x, y - 19 * s, 3.1 * s, 0, TAU); c.fill();
  },
  mushroom(c, x, y, s) {
    const st = curve([[x - 8 * s, y], [x - 6 * s, y - 22 * s], [x + 6 * s, y - 22 * s], [x + 9 * s, y]], true, 6); wash(c, path(st), "#fff1da", "#c79a78", 0.7 * s); line(c, st, INK, 2.8 * s, x, true);
    const cap = curve([[x - 25 * s, y - 20 * s], [x - 19 * s, y - 37 * s], [x, y - 46 * s], [x + 19 * s, y - 37 * s], [x + 25 * s, y - 20 * s], [x, y - 15 * s]], true, 6), P = path(cap); wash(c, P, "#e8584a", "#8e1f34", 0.8 * s); c.save(); c.clip(P); c.fillStyle = "#fff4e4";
    for (const [a, b, r] of [[-12, -30, 5], [3, -38, 4.4], [13, -27, 5.4], [-1, -23, 3.4]]) { c.beginPath(); c.arc(x + a * s, y + b * s, r * s, 0, TAU); c.fill(); } c.restore(); line(c, cap, INK, 3 * s, x + 1, true);
  },
  pond(c, x, y) {
    const o = wobble(oval(x, y, 158, 36, 60), 5, 6), P = path(curve(o.filter((_, i) => i % 5 === 0), true));
    const g = c.createLinearGradient(x - 150, 0, x + 150, 0); g.addColorStop(0, "#6f8fc4"); g.addColorStop(0.45, "#3aa6c4"); g.addColorStop(1, "#22407e"); wash(c, P, g, "#0b1840", 1.2, { water: 0.6 });
    c.save(); c.clip(P); const q = c.createRadialGradient(x, y - 4, 0, x, y - 4, 92); q.addColorStop(0, "rgba(140,255,246,.75)"); q.addColorStop(1, "rgba(140,255,246,0)"); c.fillStyle = q; c.fillRect(x - 170, y - 50, 340, 100); c.restore();
    line(c, curve(o.filter((_, i) => i % 5 === 0), true), INK_NIGHT, 3.6, 2, true);
    for (const [a, h] of [[-150, 44], [-140, 60], [-128, 38], [136, 52], [149, 36]]) { line(c, curve([[x + a, y + 8], [x + a + 3, y - h * 0.5], [x + a + 7, y - h]]), "#58a08c", 3.4, a, false, 0.4); if (h > 40) line(c, [[x + a + 6, y - h + 14], [x + a + 7, y - h - 5]], "#b8785a", 8, a, false, 0.3); }
  },

  tree(c, x, y) {
    const trunk = curve([[x - 62, y + 12], [x - 30, y - 24], [x - 23, y - 110], [x - 30, y - 200], [x - 92, y - 262], [x - 84, y - 276], [x - 14, y - 232], [x - 4, y - 300], [x + 12, y - 300], [x + 16, y - 236], [x + 96, y - 292], [x + 190, y - 300], [x + 192, y - 291], [x + 104, y - 274], [x + 34, y - 196], [x + 26, y - 110], [x + 36, y - 26], [x + 70, y + 12], [x + 20, y + 2], [x, y + 14], [x - 22, y + 2]], true, 7), P = path(trunk);
    const g = c.createLinearGradient(x - 60, 0, x + 80, 0); g.addColorStop(0, "#c08a5a"); g.addColorStop(0.5, "#8a5a55"); g.addColorStop(1, "#3b2f63"); wash(c, P, g, "#33203a", 1.2);
    hatch(c, P, [x - 100, y - 300, x + 190, y + 14], "rgba(48,28,46,.42)", 7, 1.8, 1.5, 4, 0.7); line(c, wobble(trunk, 0.8, 1), "#2a1c38", 4, 1, true);
    line(c, curve([[x - 6, y - 128], [x + 7, y - 138], [x + 13, y - 122], [x + 2, y - 108], [x - 9, y - 118], [x - 2, y - 127]]), "rgba(42,28,56,.8)", 2.8, 2); // Un nudo
    const day = ["#c2d45e", "#9cc152", "#86b04e", "#e6c552"], dark = ["#4f7fa0", "#3b5f94", "#46509e", "#2f4c80"];
    const crowns = [[-118, -262, 46], [-62, -300, 56], [96, -312, 48], [172, -306, 34], [-92, -330, 44], [44, -338, 56], [-14, -352, 60], [122, -338, 36], [-140, -296, 34], [-44, -262, 36], [58, -286, 38]];
    crowns.forEach(([a, b, r], i) => { const n = smooth(-46, 66, a), col = css(blendHex(day[i % 4], dark[i % 4], n)), o = wobble(oval(x + a, y + b, r, r * 0.90, 48), 3.6, i), Q = path(o);
      wash(c, Q, col, n > 0.5 ? "#151a48" : "#50661c", 1.1, { water: 0.5 }); hatch(c, Q, [x + a - r, y + b - r, x + a + r, y + b + r], n > 0.5 ? "rgba(14,16,56,.45)" : "rgba(66,88,24,.45)", 8, 1.8, -0.8, i, 0.6); line(c, o, n > 0.5 ? "#141238" : "#3b4426", 3.2, i, true);
      for (let k = 0; k < 9; k++) { const q = rnd(i * 9 + k) * TAU, d = r * 0.72 * Math.sqrt(rnd(i * 9 + k + 0.5)), u = x + a + d * Math.cos(q), v = y + b + d * Math.sin(q) * 0.9; line(c, curve([[u - 5, v + 2], [u, v - 4], [u + 5, v + 2]]), n > 0.5 ? "rgba(168,196,255,.45)" : "rgba(255,250,196,.80)", 2, k); } });
    for (const [a, b, k] of [[-122, -250, 0], [-84, -312, 1], [-36, -276, 0], [-20, -356, 1], [-138, -302, 1]]) { const o = oval(x + a, y + b, 8.5, 8.5, 18); wash(c, path(o), k ? "#f2647c" : "#f59a3c", "#8a2a30", 0.6); line(c, o, INK, 2.2, a, true); }
    for (const [a, b] of [[70, -262], [118, -270]]) { line(c, [[x + a, y + b - 30], [x + a, y + b]], "#1a1440", 2, a); const g2 = c.createRadialGradient(x + a, y + b + 10, 0, x + a, y + b + 10, 46); g2.addColorStop(0, "rgba(255,214,120,.70)"); g2.addColorStop(1, "rgba(255,200,100,0)"); c.fillStyle = g2; c.fillRect(x + a - 50, y + b - 40, 100, 100); const o = oval(x + a, y + b + 10, 9, 12, 20); wash(c, path(o), "#ffe08a", "#e2862e", 0.7); line(c, o, INK_NIGHT, 2.4, a, true); }
    this.branch = [x + 187, y - 294];
  },

  house(c, x, y) {
    const w = 78, roof = 520, wall = wobble(curve([[x - w + 6, y], [x - w + 14, y - 130], [x + w - 10, y - 130], [x + w, y]], true, 1).filter((_, i) => i % 1 === 0), 1.5, 3), W = path([[x - w + 4, y + 8], [x - w + 15, roof + 68], [x + w - 12, roof + 68], [x + w, y + 8]]);
    wash(c, W, "#6a5fae", "#1c1646", 1.2); hatch(c, W, [x - w, roof + 60, x + w, y], "rgba(23,16,56,.40)", 9, 1.7, 1.45, 6, 0.6);
    const chim = path([[x + 36, roof - 44], [x + 58, roof - 44], [x + 60, roof + 40], [x + 34, roof + 40]]); wash(c, chim, "#a35a72", "#2e1440", 1); line(c, [[x + 34, roof + 20], [x + 36, roof - 44], [x + 58, roof - 44], [x + 60, roof + 34]], INK_NIGHT, 3.4, 1, false, 0.02); line(c, [[x + 30, roof - 46], [x + 64, roof - 47]], INK_NIGHT, 7, 2, false, 0.03);
    const top = curve([[x - w - 22, roof + 84], [x - w + 4, roof + 44], [x - 34, roof + 4], [x - 8, roof - 6], [x + 28, roof + 4], [x + w - 6, roof + 40], [x + w + 24, roof + 80], [x + 40, roof + 72], [x - 40, roof + 76]], true, 7), R = path(top); wash(c, R, "#d0566e", "#4a1448", 1.2);
    c.save(); c.clip(R); for (let j = 0; j < 6; j++) for (let i = 0; i < 12; i++) { const u = x - 112 + i * 20 + (j % 2) * 10, v = roof - 2 + j * 15; line(c, curve([[u, v], [u + 10, v + 10], [u + 20, v]]), "rgba(56,16,62,.55)", 2, i + j); } c.restore(); line(c, wobble(top, 1, 2), INK_NIGHT, 4, 2, true);
    line(c, [[x - w + 14, roof + 74], [x - w + 5, y]], INK_NIGHT, 3.4, 5, false, 0.02); line(c, [[x + w - 12, roof + 72], [x + w - 1, y]], INK_NIGHT, 3.4, 6, false, 0.02);
    for (const [a, b, u, v] of [[-34, 112, 19, 24], [30, 108, 17, 21]]) { const g = c.createRadialGradient(x + a, roof + b, 0, x + a, roof + b, 74); g.addColorStop(0, "rgba(255,206,110,.62)"); g.addColorStop(1, "rgba(255,190,90,0)"); c.fillStyle = g; c.fillRect(x + a - 80, roof + b - 80, 160, 160);
      const q = wobble(oval(x + a, roof + b, u, v, 32), 1, a), Q = path(q); wash(c, Q, "#ffe08c", "#ef9a3a", 0.9); line(c, q, INK_NIGHT, 3.6, a, true); line(c, [[x + a, roof + b - v], [x + a, roof + b + v]], INK_NIGHT, 2.6, a); line(c, [[x + a - u, roof + b], [x + a + u, roof + b]], INK_NIGHT, 2.6, a + 1); }
    const door = curve([[x - 16, y + 6], [x - 16, y - 34], [x, y - 52], [x + 16, y - 34], [x + 16, y + 6]], false, 6); wash(c, path(door), "#e08a5a", "#5c2444", 1); line(c, door, INK_NIGHT, 3.4, 8); c.fillStyle = "#ffe08c"; c.beginPath(); c.arc(x + 8, y - 16, 2.6, 0, TAU); c.fill();
  },

  front(c) {
    const { VW } = this, p = this.ridge(RIDGES.front), P = path(this.land(p));
    for (let i = 0; i < 420; i++) { const X = rnd(i + 0.23), n = NIGHT_OF(X), edge = Math.max(bump(X, 0, 0.13), bump(X, 1, 0.14)), h = (16 + 24 * rnd(i + 0.43)) * (1 + 1.5 * edge), y = RIDGES.front(X) + 16, lean = (rnd(i + 0.63) - 0.5) * 34;
      line(c, curve([[X * VW, y], [X * VW + lean * 0.3, y - h * 0.6], [X * VW + lean, y - h]]), css(ramp(FRONT)(X).map(v => v * (0.85 + 0.5 * rnd(i + 0.83)))), 6, i, false, 0.9); }
    wash(c, P, this.across(c, FRONT), "rgba(10,14,34,.7)", 1.2);
    for (const [X, h, k] of [[0.018, 120, 0], [0.045, 88, 1], [0.074, 62, 0], [0.962, 112, 2], [0.986, 142, 3]]) { const x = X * VW, y = RIDGES.front(X) + 14, d = X < 0.5 ? 1 : -1, night = X > 0.5, tip = [x + d * 16, y - h];
      line(c, curve([[x, y], [x + d * 2, y - h * 0.5], tip]), night ? "#1c3a62" : "#3f6a2e", 6, x, false, 0.3);
      for (const q of [-1, 1]) { const l = curve([[x + d * 2, y - h * 0.42], [x + q * 22, y - h * 0.60], [x + q * 34, y - h * 0.52], [x + q * 18, y - h * 0.40]], true, 5); wash(c, path(l), night ? "#2f6285" : "#6f9e3c", night ? "#0f1c40" : "#30501e", 0.8); line(c, l, night ? INK_NIGHT : INK, 2.4, q, true); }
      const col = ["#f2647c", "#f7b63e", "#8f7dff", "#6fd6e6"][k], o = []; for (let i = 0; i < 40; i++) { const a = i / 40 * TAU; o.push([tip[0] + (17 + 6 * Math.cos(a * 6)) * Math.cos(a), tip[1] + (17 + 6 * Math.cos(a * 6)) * Math.sin(a)]); }
      wash(c, path(o), col, tint(col, INK, 0.5), 0.9); line(c, o, night ? INK_NIGHT : INK, 3, k, true); const m = oval(tip[0], tip[1], 7, 7, 16); wash(c, path(m), "#ffe9a6", "#c9852e", 0.6); line(c, m, INK, 2, k, true); }
  },

  // El título: letras gruesas recortadas y pintadas; de día, con pigmento; de noche, encendidas.
  letters() {
    const words = "Chroma Orchestra", { VW } = this, size = Math.min(62, VW * 0.0385), gap = 0.25, widths = [...words].map(ch => ch === " " ? 0.62 : LETTERS[ch][0] + gap), total = widths.reduce((a, b) => a + b, 0) * size;
    const day = ["#c8325a", "#e8622f", "#e9a21f", "#4f9a4a", "#2c8f9e", "#5a58b8"], night = ["#ffe9a8", "#ff9a7a", "#ffd257", "#8df0c4", "#7fd4ff", "#c9b2ff", "#ffa6d6", "#ffe08a", "#9fe6ff"];
    let x = 0.487 * VW - total / 2, k = 0; const out = [], px = this.k * this.scale;
    [...words].forEach((ch, i) => {
      if (ch !== " ") {
        const isNight = i > 6, col = isNight ? night[(i - 7) % 9] : day[k++ % 6], [, strokes] = glyph(ch), pad = size * 0.75, w = widths[i] * size + 2 * pad, h = size * 3.4, cv = newCanvas(w * px, h * px), c = cv.getContext("2d"), base = size * 2.4;
        c.setTransform(px, 0, 0, px, 0, 0);
        const pts = strokes.map((s, j) => wobble(s, 0.018, i + j).map(([u, v]) => [pad + (u + 0.05) * size, base + v * size])), rad = (q, u) => size * (0.150 + 0.045 * n1(u * 3 + i * 5 + q) + 0.030 * (1 - Math.abs(2 * u - 1)));
        const stamp = (extra, dy = 0) => { const P = new Path2D(); pts.forEach((s, q) => s.forEach(([u, v], n) => { for (let m = 0; m < 3; m++) { const f = s[Math.min(n + 1, s.length - 1)], a = mix(u, f[0], m / 3), b = mix(v, f[1], m / 3), r = rad(q, n / s.length) + extra; P.moveTo(a + r, b + dy); P.arc(a, b + dy, r, 0, TAU); } })); return P; };
        c.fillStyle = isNight ? "rgba(12,8,40,.55)" : "rgba(120,70,60,.28)"; c.fill(stamp(size * 0.06, size * 0.09)); // Sombra de recorte
        c.fillStyle = isNight ? "#171038" : INK; c.fill(stamp(size * 0.052));
        const t = newCanvas(cv.width, cv.height), d = t.getContext("2d"); d.setTransform(px, 0, 0, px, 0, 0);
        const P = stamp(0); d.fillStyle = col; d.fill(P); d.globalCompositeOperation = "source-atop";
        const g = d.createLinearGradient(0, base - size * 1.6, 0, base); g.addColorStop(0, "rgba(255,255,255,.45)"); g.addColorStop(0.45, "rgba(255,255,255,0)"); g.addColorStop(1, isNight ? "rgba(120,60,160,.38)" : "rgba(90,20,60,.38)"); d.fillStyle = g; d.fillRect(0, 0, w, h);
        d.fillStyle = pattern(d, "water", 0.42); d.globalAlpha = 0.45; d.fillRect(0, 0, w, h); d.globalAlpha = isNight ? 0.25 : 0.5; d.globalCompositeOperation = "source-atop"; d.fillStyle = pattern(d, "grain", 0.8); d.fillRect(0, 0, w, h);
        d.globalAlpha = 1; pts.forEach((s, q) => line(d, s.map(([u, v]) => [u - size * 0.045, v - size * 0.050]), "rgba(255,255,255,.55)", size * 0.050, q + i, false, 0.3));
        c.setTransform(1, 0, 0, 1, 0, 0); c.drawImage(t, 0, 0);
        out.push({ cv, x: x - pad, w, h, base, mid: x + widths[i] * size / 2, night: isNight, col, phase: i, lift: 0, moon: ch === "O" });
        if (ch === "O") { c.setTransform(px, 0, 0, px, 0, 0); const cx = pad + 0.77 * size, cy = base - 0.80 * size, q = c.createRadialGradient(cx, cy, 0, cx, cy, size * 0.56); q.addColorStop(0, "rgba(255,240,190,.34)"); q.addColorStop(1, "rgba(255,240,190,.10)"); c.fillStyle = q; c.beginPath(); c.ellipse(cx, cy, size * 0.54, size * 0.64, 0, 0, TAU); c.fill(); }
      }
      x += widths[i] * size;
    });
    this.size = size; this.titleY = 176 - this.top * 0.45; return out;
  },

  askArt() { // Cada letra lleva alrededor una aguada del tono contrario: se lee sobre el día, la noche y el cambio
    const q = "¿Con quién pintas hoy?", size = 20, wide = textWidth(q, size), w = wide + 60, h = 74, base = 46, px = this.k * this.scale, cv = newCanvas(w * px, h * px), c = cv.getContext("2d"); c.setTransform(px, 0, 0, px, 0, 0);
    const each = fn => { let x = 30; [...q].forEach((ch, i) => { const [adv, strokes] = glyph(ch), night = 0.487 * this.VW - w / 2 + x > 0.497 * this.VW; strokes.forEach((p, j) => fn(p.map(([u, v]) => [x + u * size, base + (v + 0.05 * (rnd(i + q.length) - 0.5)) * size]), night, i + j * 0.3)); x += (adv + 0.14) * size; }); };
    c.lineCap = c.lineJoin = "round"; const halo = (width, day, dark, blur) => each((p, night) => { c.shadowColor = c.strokeStyle = night ? dark : day; c.shadowBlur = blur * px; c.lineWidth = width; c.beginPath(); p.forEach(([a, b], i) => i ? c.lineTo(a, b) : c.moveTo(a, b)); c.stroke(); });
    halo(size * 0.62, "rgba(255,244,222,.30)", "rgba(44,24,76,.30)", 7); halo(size * 0.42, "rgba(255,246,228,.92)", "rgba(44,24,76,.92)", 1.5); c.shadowBlur = 0; c.shadowColor = "transparent";
    each((p, night, seed) => line(c, p, night ? "#fff3dc" : "#43263f", 0.165 * size, seed, false, 0.02)); return { cv, w, h, base };
  },
};
