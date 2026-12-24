// ---------------------------------------------------------------------------------------------
// Dibujo a mano en Canvas 2D: línea de lápiz, aguada, letras propias y las ocho criaturas.
// ---------------------------------------------------------------------------------------------
const TAU = Math.PI * 2, mix = (a, b, t) => a + (b - a) * t, clamp = (x, a = 0, b = 1) => Math.min(b, Math.max(a, x));
const smooth = (a, b, x) => { x = clamp((x - a) / (b - a)); return x * x * (3 - 2 * x); };
const rnd = n => { const x = Math.sin(n * 127.1 + 311.7) * 43758.5453; return x - Math.floor(x); };
const n1 = x => { const i = Math.floor(x), f = x - i; return mix(rnd(i), rnd(i + 1), f * f * (3 - 2 * f)); };
const hex = h => { const n = parseInt(h.slice(1), 16); return [n >> 16, n >> 8 & 255, n & 255]; };
const css = (c, a = 1) => `rgba(${c.map(Math.round).join()},${a})`;
const blendHex = (a, b, t) => hex(a).map((x, i) => mix(x, hex(b)[i], t));
const tint = (a, b, t, alpha = 1) => css(blendHex(a, b, t), alpha);

const newCanvas = (w, h) => { const c = document.createElement("canvas"); c.width = Math.max(1, Math.round(w)); c.height = Math.max(1, Math.round(h)); return c; };

// Texturas que se repiten sin costura: pigmento acumulado, grano de lápiz y papel.
function tileNoise(size, cells, seed) {
  const g = Array.from({ length: cells * cells }, (_, i) => rnd(i + seed * 97.3)), out = new Float32Array(size * size);
  for (let y = 0; y < size; y++) for (let x = 0; x < size; x++) {
    const u = x / size * cells, v = y / size * cells, i = Math.floor(u), j = Math.floor(v);
    let a = u - i, b = v - j; a = a * a * (3 - 2 * a); b = b * b * (3 - 2 * b);
    const at = (p, q) => g[(q % cells) * cells + p % cells];
    out[y * size + x] = mix(mix(at(i, j), at(i + 1, j), a), mix(at(i, j + 1), at(i + 1, j + 1), a), b);
  }
  return out;
}
function texture(size, fn) {
  const c = newCanvas(size, size), k = c.getContext("2d"), im = k.createImageData(size, size);
  for (let i = 0; i < size * size; i++) im.data.set(fn(i), i * 4);
  k.putImageData(im, 0, 0); return c;
}
const TEX = (() => {
  const S = 512, a = tileNoise(S, 5, 1), b = tileNoise(S, 13, 2), c = tileNoise(S, 37, 3), d = tileNoise(S, 128, 4), e = tileNoise(S, 256, 5);
  const blot = i => 0.45 * a[i] + 0.30 * b[i] + 0.17 * c[i] + 0.08 * d[i], tooth = i => 0.40 * d[i] + 0.40 * e[i] + 0.20 * rnd(i);
  const raw = new Uint8Array(S * S * 4); for (let i = 0; i < S * S; i++) raw.set([255 * clamp((tooth(i) - 0.5) * 1.7 + 0.5), 255 * clamp((blot(i) - 0.5) * 1.9 + 0.5), 0, 255], i * 4);
  return {
    raw, pigment: texture(S, i => { const v = 255 - 105 * smooth(0.46, 0.72, blot(i)) - 26 * tooth(i); return [v, v, v, 255]; }),
    water: texture(S, i => [255, 255, 255, 215 * smooth(0.52, 0.30, blot(i))]),
    grain: texture(S, i => [0, 0, 0, 255 * smooth(0.60, 0.74, tooth(i))]),
    paper: texture(S, i => { const v = 255 - 34 * (1 - tooth(i)) - 10 * c[i]; return [v, v * 0.995, v * 0.98, 255]; }),
  };
})();
function pattern(c, name, px) { // px: tamaño de un píxel de la textura en unidades del dibujo
  const p = c.createPattern(TEX[name], "repeat"); p.setTransform(new DOMMatrix().scale(px)); return p;
}

// --- Curvas -----------------------------------------------------------------------------------
function curve(p, closed = false, detail = 10) {
  const n = p.length, out = [], at = i => closed ? p[(i + n) % n] : p[clamp(i, 0, n - 1)];
  if (n === 2 && !closed) { for (let i = 0; i <= detail; i++) out.push([mix(p[0][0], p[1][0], i / detail), mix(p[0][1], p[1][1], i / detail)]); return out; }
  for (let i = 0; i < (closed ? n : n - 1); i++) {
    const [a, b, c, d] = [at(i - 1), at(i), at(i + 1), at(i + 2)];
    for (let k = 0; k < detail; k++) {
      const t = k / detail, t2 = t * t, t3 = t2 * t;
      out.push([0, 1].map(j => 0.5 * (2 * b[j] + (c[j] - a[j]) * t + (2 * a[j] - 5 * b[j] + 4 * c[j] - d[j]) * t2 + (3 * b[j] - a[j] - 3 * c[j] + d[j]) * t3)));
    }
  }
  if (!closed) out.push(p[n - 1]);
  return out;
}
const wobble = (p, amp, seed) => p.map(([x, y], i) => [x + (n1(i * 0.37 + seed * 13.7) - 0.5) * 2 * amp, y + (n1(i * 0.37 + seed * 13.7 + 500) - 0.5) * 2 * amp]);
const oval = (x, y, rx, ry = rx, n = 40, turn = 0) => Array.from({ length: n }, (_, i) => { const a = i / n * TAU + turn; return [x + rx * Math.cos(a), y + ry * Math.sin(a)]; });
function path(list) {
  const P = new Path2D();
  for (let p of Array.isArray(list[0][0]) ? list : [list]) {
    let area = 0; for (let i = 0; i < p.length; i++) { const q = p[(i + 1) % p.length]; area += p[i][0] * q[1] - q[0] * p[i][1]; }
    if (area < 0) p = [...p].reverse();
    p.forEach(([x, y], i) => i ? P.lineTo(x, y) : P.moveTo(x, y)); P.closePath();
  }
  return P;
}

// Línea de lápiz: una cinta de grosor desigual. Cerrada, se pasa un poco del principio, como a mano.
function line(c, p, color, w, seed = 0, closed = false, taper = 0.12) {
  if (p.length < 2) return;
  if (closed) { const k = Math.floor(rnd(seed + 3) * p.length); p = [...p.slice(k), ...p.slice(0, k)]; p = p.concat(p.slice(0, Math.ceil(p.length * 0.06) + 1)); taper = 0.03; }
  const n = p.length, L = [], R = [];
  for (let i = 0; i < n; i++) {
    const a = p[Math.max(i - 1, 0)], b = p[Math.min(i + 1, n - 1)], l = Math.hypot(b[0] - a[0], b[1] - a[1]) || 1, u = i / (n - 1);
    const h = w * 0.5 * (0.55 + 0.80 * n1(i * 0.17 + seed * 7.1)) * Math.min(1, 0.25 + u / taper, 0.25 + (1 - u) / taper);
    const nx = -(b[1] - a[1]) / l * h, ny = (b[0] - a[0]) / l * h;
    L.push([p[i][0] + nx, p[i][1] + ny]); R.push([p[i][0] - nx, p[i][1] - ny]);
  }
  c.fillStyle = color; c.beginPath(); L.forEach(([x, y], i) => i ? c.lineTo(x, y) : c.moveTo(x, y));
  for (let i = n - 1; i >= 0; i--) c.lineTo(R[i][0], R[i][1]);
  c.fill();
}

// Aguada: el color, el pigmento que se posa, el agua que aclara y el borde húmedo, más oscuro.
function wash(c, P, fill, rim, unit, o = {}) {
  c.save();
  c.globalAlpha = o.alpha ?? 1; c.fillStyle = fill; c.fill(P); c.clip(P);
  c.globalAlpha = (o.alpha ?? 1) * (o.water ?? 0.35); c.fillStyle = pattern(c, "water", unit * (o.scale ?? 1)); c.fill(P);
  c.globalCompositeOperation = "multiply";
  c.globalAlpha = (o.alpha ?? 1) * (o.pigment ?? 0.45); c.fillStyle = pattern(c, "pigment", unit * (o.scale ?? 1)); c.fill(P);
  c.globalCompositeOperation = "source-over";
  c.lineJoin = "round"; c.strokeStyle = rim;
  for (const [w, a] of [[16, 0.14], [7, 0.20], [3, 0.30]]) { c.globalAlpha = (o.alpha ?? 1) * a * (o.rim ?? 1); c.lineWidth = w * unit; c.stroke(P); }
  c.restore();
}
// Rayado de lápiz dentro de una forma.
function hatch(c, P, box, color, gap, w, angle, seed, density = 0.8) {
  c.save(); c.clip(P); c.strokeStyle = color; c.lineCap = "round";
  const [x0, y0, x1, y1] = box, dx = Math.cos(angle), dy = Math.sin(angle), cx = (x0 + x1) / 2, cy = (y0 + y1) / 2, r = Math.hypot(x1 - x0, y1 - y0) / 2;
  let k = seed * 100;
  for (let s = -r; s < r; s += gap) for (let q = -r; q < r;) {
    k++; const len = Math.min(r * (0.12 + 0.35 * rnd(k)), gap * (2.2 + 3.4 * rnd(k + 0.45))), j = s + gap * (rnd(k + 0.3) - 0.5);
    if (rnd(k + 0.6) < density) { const x = cx - dy * j + dx * q, y = cy + dx * j + dy * q;
      c.lineWidth = w * (0.6 + 0.8 * rnd(k + 0.1)); c.beginPath(); c.moveTo(x, y); c.quadraticCurveTo(x + dx * len / 2 - dy * gap * 0.3, y + dy * len / 2 + dx * gap * 0.3, x + dx * len, y + dy * len); c.stroke(); }
    q += len * (1.05 + 0.4 * rnd(k + 0.8));
  }
  c.restore();
}

// --- Letras propias: esqueletos de un solo trazo. La línea base es y = 0 y la altura de la x, 1. ---
const LETTERS = {
  B: [1.02, [[0.05, -1.6], [0.05, 0]], [[0.05, -1.56], [0.55, -1.62], [0.80, -1.25], [0.52, -0.88], [0.06, -0.84]], [[0.06, -0.84], [0.66, -0.84], [0.94, -0.42], [0.60, 0], [0.05, 0]]],
  C: [1.18, [[1.02, -1.28], [0.75, -1.60], [0.30, -1.48], [0.02, -0.85], [0.25, -0.15], [0.68, 0.02], [1.08, -0.28]]],
  h: [0.86, [[0, -1.68], [0.03, -0.8], [0, 0]], [[0.03, -0.55], [0.30, -0.98], [0.62, -0.88], [0.68, -0.45], [0.70, 0]]],
  r: [0.66, [[0, -1], [0.03, -0.5], [0, 0]], [[0.03, -0.50], [0.24, -0.92], [0.56, -0.96]]],
  o: [0.98, "o"], O: [1.60, "O"],
  m: [1.24, [[0, -1], [0.03, -0.5], [0, 0]], [[0.03, -0.55], [0.26, -0.98], [0.50, -0.82], [0.54, -0.40], [0.53, 0]], [[0.54, -0.55], [0.78, -0.98], [1.03, -0.82], [1.07, -0.40], [1.07, 0]]],
  a: [0.94, [[0.70, -0.78], [0.40, -1.02], [0.05, -0.75], [0.02, -0.30], [0.28, 0], [0.60, -0.20], [0.70, -0.66]], [[0.73, -1], [0.72, -0.5], [0.76, -0.12], [0.90, 0]]],
  c: [0.82, [[0.72, -0.78], [0.42, -1.02], [0.08, -0.78], [0.02, -0.35], [0.30, 0], [0.74, -0.18]]],
  e: [0.88, [[0.05, -0.50], [0.40, -0.54], [0.70, -0.62], [0.60, -0.93], [0.32, -1.02], [0.05, -0.66], [0.10, -0.18], [0.42, 0.02], [0.76, -0.20]]],
  s: [0.72, [[0.58, -0.85], [0.34, -1.02], [0.08, -0.80], [0.30, -0.53], [0.57, -0.28], [0.38, 0], [0.02, -0.13]]],
  t: [0.70, [[0.26, -1.42], [0.25, -0.6], [0.32, -0.08], [0.60, -0.04]], [[0, -0.96], [0.55, -1.0]]],
  A: [1.14, [[0, 0], [0.5, -1.6]], [[0.5, -1.6], [1.0, 0]], [[0.2, -0.55], [0.82, -0.58]]],
  F: [0.88, [[0.05, -1.6], [0.04, -0.8], [0.05, 0]], [[0.05, -1.56], [0.8, -1.6]], [[0.05, -0.85], [0.65, -0.88]]],
  P: [1.0, [[0.05, -1.6], [0.05, 0]], [[0.05, -1.55], [0.6, -1.6], [0.9, -1.2], [0.6, -0.75], [0.05, -0.72]]],
  N: [1.12, [[0.02, 0], [0.05, -1.6]], [[0.05, -1.6], [0.9, -0.02]], [[0.9, -0.02], [0.93, -1.6]]],
  S: [1.02, [[0.88, -1.35], [0.55, -1.62], [0.12, -1.3], [0.45, -0.85], [0.88, -0.45], [0.5, 0.02], [0.02, -0.25]]],
  G: [1.24, [[1.0, -1.3], [0.65, -1.62], [0.15, -1.3], [0.02, -0.7], [0.3, -0.05], [0.8, -0.05], [1.02, -0.35], [1.03, -0.68]], [[0.6, -0.7], [1.12, -0.7]]],
  J: [0.94, [[0.7, -1.6], [0.72, -0.5], [0.5, 0], [0.1, -0.05], [0, -0.35]]],
  T: [1.04, [[0, -1.56], [1, -1.6]], [[0.5, -1.58], [0.5, 0]]],
  b: [0.88, [[0, -1.65], [0.02, 0]], [[0.02, -0.6], [0.35, -1], [0.7, -0.75], [0.65, -0.15], [0.3, 0.02], [0.02, -0.25]]],
  i: [0.34, [[0.05, -1], [0.07, 0]], [[0.03, -1.40], [0.09, -1.36]]],
  l: [0.40, [[0.05, -1.65], [0.05, -0.3], [0.22, 0]]],
  n: [0.86, [[0, -1], [0.03, -0.5], [0, 0]], [[0.03, -0.55], [0.30, -0.98], [0.62, -0.88], [0.68, -0.45], [0.70, 0]]],
  k: [0.80, [[0, -1.65], [0.02, 0]], [[0.6, -0.95], [0.03, -0.42]], [[0.2, -0.55], [0.65, 0]]],
  p: [0.90, [[0, -1], [0.02, 0.55]], [[0.02, -0.6], [0.35, -1], [0.7, -0.75], [0.65, -0.15], [0.3, 0.02], [0.02, -0.25]]],
  q: [0.92, [[0.70, -0.98], [0.70, 0.55]], [[0.70, -0.75], [0.36, -1.02], [0.02, -0.6], [0.15, -0.05], [0.48, -0.04], [0.70, -0.35]]],
  u: [0.86, [[0, -1], [0.03, -0.25], [0.3, 0.02], [0.62, -0.3]], [[0.65, -1], [0.67, 0]]],
  y: [0.80, [[0, -1], [0.30, -0.1]], [[0.65, -1], [0.30, -0.05], [0.02, 0.5]]],
  z: [0.80, [[0, -0.98], [0.62, -1]], [[0.62, -1], [0, -0.02]], [[0, -0.02], [0.68, 0]]],
  "-": [0.66, [[0.05, -0.5], [0.46, -0.52]]], " ": [0.55],
  "¿": [0.80, [[0.36, -1.02], [0.38, -0.98]], [[0.36, -0.62], [0.30, -0.22], [0.03, 0.12], [0.22, 0.52], [0.62, 0.38]]],
  "?": [0.80, [[0, -1.3], [0.35, -1.62], [0.68, -1.28], [0.40, -0.80], [0.35, -0.46]], [[0.34, -0.06], [0.37, -0.02]]],
};
LETTERS["á"] = [...LETTERS.a, [[0.36, -1.32], [0.58, -1.62]]]; LETTERS["é"] = [...LETTERS.e, [[0.34, -1.32], [0.56, -1.62]]];
function glyph(ch) {
  const [w, ...s] = LETTERS[ch] || LETTERS["-"];
  if (s[0] === "o") return [w, [curve(oval(0.42, -0.5, 0.42, 0.50, 10, -1.2).concat([oval(0.42, -0.5, 0.42, 0.50, 10, -1.2)[0]]))]];
  if (s[0] === "O") return [w, [curve(oval(0.72, -0.80, 0.70, 0.80, 12, -1.2).concat([oval(0.72, -0.80, 0.70, 0.80, 12, -1.2)[0]]))]];
  return [w, s.map(p => curve(p))];
}
const textWidth = (s, size) => [...s].reduce((w, ch) => w + (LETTERS[ch]?.[0] ?? 0.6) + 0.14, -0.14) * size;
function write(c, s, x, y, size, color, w = 0.16) { // Centrado en x
  x -= textWidth(s, size) / 2;
  [...s].forEach((ch, i) => { const [adv, strokes] = glyph(ch);
    strokes.forEach((p, j) => line(c, p.map(([u, v]) => [x + u * size, y + (v + 0.05 * (rnd(i + s.length) - 0.5)) * size]), color, w * size, i + j * 0.3, false, 0.02));
    x += (adv + 0.14) * size; });
}

// --- Criaturas. Unidad = medio cuerpo; el origen, en el centro. s: { w (fase del bucle, de 0 a TAU), a (0 dormida, 1 despierta), b (cuál de los tres dibujos), night } ----
const INK = "#3a2f45", INK_NIGHT = "#171038";
function solid(c, blobs, base, shade, s, o = {}) {
  const amp = o.amp ?? 0.010, inkc = s.night ? INK_NIGHT : INK;
  const shapes = blobs.map((p, i) => wobble(p, amp, s.b + i * 3.1)), P = path(shapes);
  if (s.night && !o.bare) { c.save(); c.lineJoin = "round"; c.strokeStyle = tint(base, "#ffffff", 0.35, 0.50); c.lineWidth = 0.13; c.stroke(P); c.restore(); }
  shapes.forEach((p, i) => line(c, p, inkc, 0.080, s.b + i, true));
  c.save(); c.translate(0.012, 0.010); wash(c, P, base, shade, 0.012, { pigment: s.night ? 0.22 : 0.30, water: 0.42, scale: 0.55, rim: 1.1 });
  c.clip(P);
  const [x0, y0, x1, y1] = o.box ?? [-0.6, -0.6, 0.6, 0.6], g = c.createLinearGradient(mix(x0, x1, 0.25), y0, mix(x0, x1, 0.80), y1);
  g.addColorStop(0.25, tint(shade, shade, 0, 0)); g.addColorStop(1, tint(shade, shade, 0, o.shadow ?? 0.62)); c.fillStyle = g; c.fill(P);
  const hx = mix(x0, x1, 0.28), hy = mix(y0, y1, 0.22), h = c.createRadialGradient(hx, hy, 0, hx, hy, (x1 - x0) * 0.32);
  h.addColorStop(0, "rgba(255,255,255,.62)"); h.addColorStop(1, "rgba(255,255,255,0)"); c.fillStyle = h; c.fill(P);
  c.restore();
  if (o.hatch !== 0) hatch(c, P, [mix(x0, x1, 0.45), mix(y0, y1, 0.45), x1, y1], tint(shade, inkc, 0.35, 0.42), 0.075, 0.020, -0.9, s.b, 0.55);
  return P;
}
const limb = (p, r) => { p = curve(p, false, 8); const n = p.length, L = [], R = [];
  p.forEach((q, i) => { const a = p[Math.max(i - 1, 0)], b = p[Math.min(i + 1, n - 1)], l = Math.hypot(b[0] - a[0], b[1] - a[1]) || 1, h = r(i / (n - 1));
    L.push([q[0] - (b[1] - a[1]) / l * h, q[1] + (b[0] - a[0]) / l * h]); R.push([q[0] + (b[1] - a[1]) / l * h, q[1] - (b[0] - a[0]) / l * h]); });
  const e = p[n - 1], d = p[n - 2], ang = Math.atan2(e[1] - d[1], e[0] - d[0]), h = r(1), cap = [];
  for (let i = 1; i < 6; i++) { const a = ang + Math.PI / 2 - Math.PI * i / 6; cap.push([e[0] + h * Math.cos(a), e[1] + h * Math.sin(a)]); }
  return [...L, ...cap, ...R.reverse()]; };

const CREATURES = {
  cloud(c, s) {
    const b = 0.018 * Math.sin(s.w), f = 0.05 * s.a;
    for (let i = 0; i < 4; i++) { // Gotas que se le caen al despertar
      const k = (2 * s.w / TAU + i * 0.25) % 1, x = -0.36 + i * 0.24, y = 0.42 + 0.50 * k;
      if (s.a > 0.05) wash(c, path(oval(x, y, 0.030, 0.052)), css(hex("#6fa3bf"), s.a * (1 - k)), "#4a7f9e", 0.006);
    }
    solid(c, [oval(-0.42, 0.10 + b, 0.27 + f * 0.6), oval(0.43, 0.08 - b, 0.29 + f * 0.6), oval(0, -0.13 - b, 0.41 + f), oval(0, 0.19, 0.64 + f, 0.19)], "#e9f6f8", "#79aec8", s, { box: [-0.7, -0.55, 0.72, 0.40], shadow: 0.55 });
    line(c, curve([[-0.55, 0.02], [-0.45, -0.07], [-0.33, -0.03], [-0.34, 0.06]]), "rgba(74,127,158,.6)", 0.028, 1);
    line(c, curve([[0.32, -0.08], [0.45, -0.12], [0.54, -0.02], [0.46, 0.05]]), "rgba(74,127,158,.6)", 0.028, 2);
  },
  sun(c, s) {
    const n = 11, sp = 0.05 * Math.sin(s.w) + s.a * 0.5;
    for (let i = 0; i < n; i++) { // Rayos recortados, uno largo y uno corto
      const a = i / n * TAU + sp, r0 = 0.57, r1 = (i % 2 ? 0.74 : 0.84) + 0.10 * s.a + 0.02 * Math.sin(s.w + i), w = 0.13;
      const p = curve([[r0 * Math.cos(a - w), r0 * Math.sin(a - w)], [mix(r0, r1, 0.6) * Math.cos(a - w * 0.5), mix(r0, r1, 0.6) * Math.sin(a - w * 0.5)], [r1 * Math.cos(a), r1 * Math.sin(a)], [mix(r0, r1, 0.6) * Math.cos(a + w * 0.5), mix(r0, r1, 0.6) * Math.sin(a + w * 0.5)], [r0 * Math.cos(a + w), r0 * Math.sin(a + w)]], true, 4);
      line(c, wobble(p, 0.006, s.b + i), INK, 0.034, i, true); wash(c, path(p), i % 2 ? "#ff9a5a" : "#ffcf5e", "#e2603f", 0.008);
    }
    solid(c, [oval(0, 0, 0.50)], "#ffcf5a", "#f4684a", s, { box: [-0.5, -0.5, 0.5, 0.5], shadow: 0.60 });
  },
  snail(c, s) {
    const w = 0.03 * Math.sin(s.w), out = s.a, hx = mix(-0.28, -0.40, out), hy = mix(0.12, -0.06, out);
    const skin = ["#b9dc72", "#3f8f52"], eye = (d, len) => limb([[hx + d * 0.08, hy - 0.10], [hx + d * 0.13 + w, hy - 0.24 * len], [hx + d * 0.17 + w * 2, hy - 0.42 * len]], u => mix(0.045, 0.036, u));
    const L = mix(0.55, 1, out);
    solid(c, [limb([[-0.36, 0.40], [0.1, 0.42], [0.52, 0.44], [0.80, 0.50]], u => mix(0.16, 0.035, u * u) + 0.008 * Math.sin(u * 14 - s.w)), eye(-1, L), eye(1, L),
      oval(hx - 0.17 + w * 2, hy - 0.43 * L, 0.062), oval(hx + 0.17 + w * 2, hy - 0.43 * L, 0.062), limb([[-0.22, 0.42], [-0.34, 0.25], [hx, hy]], u => mix(0.16, 0.25, u))], ...skin, s, { box: [-0.7, -0.5, 0.4, 0.6], shadow: 0.45 });
    solid(c, [oval(0.20, -0.02, 0.46, 0.45)], "#f2ad62", "#b4452a", s, { box: [-0.26, -0.48, 0.66, 0.44], shadow: 0.70 });
    const sp = []; for (let i = 0; i < 60; i++) { const a = i / 59 * TAU * 2.4, r = 0.44 * Math.exp(-0.155 * a); sp.push([0.20 + r * Math.cos(a + 1.9), -0.02 + r * Math.sin(a + 1.9)]); }
    line(c, wobble(sp, 0.007, s.b), "#7a2f22", 0.055, 1, false, 0.05);
    for (let i = 0; i < 9; i++) { const a = i / 9 * TAU * 0.9 + 0.6; line(c, [[0.20 + 0.33 * Math.cos(a), -0.02 + 0.33 * Math.sin(a)], [0.20 + 0.39 * Math.cos(a), -0.02 + 0.39 * Math.sin(a)]], "rgba(122,47,34,.55)", 0.022, i); }
  },
  popcorn(c, s) {
    for (let i = 0; i < 6; i++) { // Las que saltan al despertar
      const k = (s.w / TAU + rnd(i)) % 1, side = rnd(i + 4) * 2 - 1, x = side * (0.25 + 0.65 * k), y = -0.25 - 3.4 * k * (1 - k) * (0.7 + 0.4 * rnd(i + 8)) + 0.5 * k;
      if (s.a > 0.08) { c.save(); c.translate(x, y); c.rotate(s.w + i); c.scale(s.a, s.a); const q = [oval(-0.05, 0, 0.055, 0.055, 12), oval(0.05, 0.01, 0.055, 0.055, 12), oval(0, -0.055, 0.055, 0.055, 12)]; q.forEach((p, j) => line(c, p, INK, 0.022, j, true)); c.fillStyle = "#fff1cf"; c.fill(path(q)); c.restore(); }
    }
    const b = 0.012 * Math.sin(s.w), g = 0.03 * s.a;
    solid(c, [oval(0, 0.10, 0.44, 0.30), oval(-0.38, -0.12 - b, 0.22 + g), oval(0.39, -0.09 + b, 0.23 + g), oval(-0.23, -0.41 + b, 0.22 + g), oval(0.23, -0.43 - b, 0.235 + g), oval(0, -0.57 - b, 0.17 + g), oval(0, -0.08, 0.36)], "#fff6df", "#eeb04a", s, { box: [-0.6, -0.72, 0.62, 0.35], shadow: 0.58 });
    for (const p of [[[-0.42, -0.30], [-0.31, -0.22], [-0.18, -0.24]], [[0.18, -0.24], [0.30, -0.20], [0.42, -0.28]], [[-0.10, -0.44], [0, -0.38], [0.10, -0.45]]]) line(c, curve(p), "rgba(190,112,40,.65)", 0.032, p[0][0]);
    for (const [x, y] of [[-0.34, -0.10], [0.36, -0.12], [-0.20, -0.44], [0.20, -0.47], [0.01, -0.62]]) { const q = oval(x, y, 0.055, 0.038, 12, x * 3); c.fillStyle = "rgba(240,160,48,.75)"; c.fill(path(q)); line(c, q, "rgba(150,82,30,.55)", 0.018, x, true); }
    const top = 0.24, bot = 0.80, wide = 0.56, thin = 0.42, edge = []; // Cubilete
    for (let i = 0; i <= 28; i++) edge.push([mix(-wide, wide, i / 28), top - 0.040 * Math.abs(Math.sin(i / 28 * Math.PI * 4))]);
    const cup = [...edge, ...curve([[wide, top], [mix(wide, thin, 0.5), mix(top, bot, 0.5)], [thin, bot]], false, 6), ...curve([[thin, bot], [0, bot + 0.05], [-thin, bot]], false, 8), ...curve([[-thin, bot], [mix(-wide, -thin, 0.5), mix(top, bot, 0.5)], [-wide, top]], false, 6)];
    const P = path(cup); line(c, wobble(cup, 0.007, s.b), INK, 0.075, 3, true); wash(c, P, "#fff8ee", "#c99", 0.010);
    c.save(); c.clip(P);
    for (let i = 0; i < 7; i += 2) { const u = k => mix(-wide, wide, (i + k) / 7), v = k => mix(-thin, thin, (i + k) / 7), q = path(wobble(curve([[u(0), top - 0.08], [v(0), bot + 0.08]]).concat(curve([[v(1), bot + 0.08], [u(1), top - 0.08]])), 0.008, s.b + i)); wash(c, q, "#e8447e", "#a01a50", 0.010, { pigment: 0.5 }); }
    const g2 = c.createLinearGradient(-wide, 0, wide, 0); g2.addColorStop(0, "rgba(90,30,70,.16)"); g2.addColorStop(0.35, "rgba(255,255,255,.18)"); g2.addColorStop(1, "rgba(90,30,70,.38)"); c.fillStyle = g2; c.fill(P); c.restore();
  },
  jelly(c, s) {
    const pump = 0.04 * Math.sin(s.w), rx = 0.50 - pump, ry = 0.50 + pump;
    for (let i = -2; i <= 2; i++) { // Tentáculos
      const p = []; for (let k = 0; k <= 14; k++) { const u = k / 14; p.push([i * 0.17 + 0.07 * u * Math.sin(u * 6 - s.w + i) * (1 + s.a), 0.10 + u * (0.72 - 0.10 * Math.abs(i))]); }
      line(c, p, INK_NIGHT, 0.115, i + 3, false, 0.5); line(c, p, i % 2 ? "#8ff5ec" : "#5fc8f2", 0.070, i + 3, false, 0.5);
    }
    const dome = [], hem = 6; for (let i = 0; i <= 24; i++) { const a = Math.PI + i / 24 * Math.PI; dome.push([rx * Math.cos(a), 0.02 + ry * Math.sin(a)]); }
    for (let i = 0; i <= 36; i++) { const u = 1 - i / 36; dome.push([mix(-rx, rx, u), 0.04 + 0.15 * Math.sin(Math.PI * u) * 0.7 + 0.055 * Math.abs(Math.sin(u * Math.PI * hem))]); }
    solid(c, [dome], "#5cebe0", "#1a62d8", s, { box: [-0.5, -0.5, 0.5, 0.2], shadow: 0.70 });
    for (let i = 0; i < 5; i++) { c.fillStyle = "rgba(225,255,252,.75)"; c.beginPath(); c.ellipse(-0.26 + 0.13 * i, -0.30 - 0.09 * Math.sin(i / 4 * Math.PI), 0.030, 0.022, 0, 0, TAU); c.fill(); }
  },
  flame(c, s) {
    const w = 0.05 * Math.sin(s.w), v = 0.05 * Math.sin(s.w - 0.9), g = 0.16 * s.a;
    const body = curve([[0, 0.44], [-0.36, 0.30], [-0.45, 0.02], [-0.33, -0.22], [-0.25 + w * 0.5, -0.40], [-0.10 + w, -0.60 - g * 0.5], [0.12 + w * 1.6 + v, -0.86 - g], [0.13 + w, -0.56], [0.20 + v * 0.5, -0.34], [0.36 - v, -0.50 - g * 0.4], [0.44, -0.22], [0.46, 0.06], [0.33, 0.32]], true, 7);
    for (let i = 0; i < 7; i++) { const k = (s.w / TAU + rnd(i)) % 1; c.fillStyle = css([255, mix(210, 110, k), 90], (1 - k) * (0.35 + 0.65 * s.a)); c.beginPath(); c.arc((rnd(i + 7) - 0.5) * 0.9 + 0.12 * Math.sin(k * 6 + i), -0.45 - k * 0.8, 0.028 * (1 - k * 0.5), 0, TAU); c.fill(); }
    solid(c, [body], "#ff9433", "#de2a3c", s, { box: [-0.46, -0.7, 0.46, 0.45], shadow: 0.55 });
    const heart = curve([[0, 0.38], [-0.24, 0.24], [-0.27, 0.02], [-0.12, -0.16], [0.02 + w, -0.34 - g * 0.6], [0.14, -0.14], [0.27, 0.04], [0.23, 0.26]], true, 6);
    wash(c, path(wobble(heart, 0.008, s.b)), "#ffe07a", "#ff8a2c", 0.012, { alpha: 0.95 });
    for (const [a, b] of [[[-0.62, 0.50], [0.52, 0.62]], [[0.60, 0.48], [-0.50, 0.64]]]) { // Troncos
      const p = limb([a, [0, 0.555], b], () => 0.085), P = path(p); line(c, wobble(p, 0.006, s.b), INK_NIGHT, 0.065, a[0], true); wash(c, P, "#8a5238", "#3c1c22", 0.010);
      const e = oval(b[0], b[1], 0.060, 0.080, 16); c.fillStyle = "#e9b98a"; c.fill(path(e)); line(c, e, INK_NIGHT, 0.024, 1, true); line(c, oval(b[0], b[1], 0.028, 0.040, 12), "#a5653f", 0.016, 1, true);
    }
  },
  cat(c, s) {
    const m = Math.sin(s.w), ear = 0.03 * Math.sin(s.w) * s.a;
    const E = d => curve([[d * 0.14, -0.34], [d * 0.30, -0.52], [d * (0.40 + ear), -0.70], [d * 0.45, -0.46], [d * 0.44, -0.16]], true, 6);
    solid(c, [limb([[0.26, 0.62], [0.66, 0.60], [0.76 + 0.02 * m, 0.30], [0.62 + 0.12 * m, 0.02 - 0.12 * s.a]], u => mix(0.095, 0.082, u)), curve([[-0.40, 0.72], [-0.36, 0.30], [-0.20, 0.06], [0.20, 0.06], [0.36, 0.30], [0.40, 0.72], [0, 0.78]], true), E(-1), E(1), oval(0, -0.10, 0.50, 0.42)], "#98a2ff", "#3c36ba", s, { box: [-0.5, -0.6, 0.5, 0.7], shadow: 0.62 });
    for (const d of [-1, 1]) wash(c, path(curve([[d * 0.24, -0.42], [d * 0.36, -0.58], [d * 0.38, -0.36]], true, 5)), "#ffa58c", "#c8506a", 0.007);
    for (let i = -1; i <= 1; i++) line(c, curve([[i * 0.10, -0.48 + 0.03 * Math.abs(i)], [i * 0.095, -0.34 + 0.02 * Math.abs(i)]]), "#3c36ba", 0.055, i, false, 0.3);
    wash(c, path([oval(-0.065, 0.055, 0.105, 0.085), oval(0.065, 0.055, 0.105, 0.085), oval(0, 0.10, 0.09, 0.07)]), "#fff4ee", "#d8b4d6", 0.006);
    wash(c, path(oval(0, 0.45, 0.17, 0.20)), "rgba(226,226,255,.75)", "#98a2ff", 0.008);
    c.fillStyle = "#ff6f86"; c.fill(path(curve([[-0.045, 0.000], [0.045, 0.000], [0, 0.045]], true, 4)));
    line(c, curve([[-0.09, 0.070], [-0.05, 0.105], [0, 0.055], [0.05, 0.105], [0.09, 0.070]]), INK_NIGHT, 0.024, 4);
    for (const d of [-1, 1]) for (let i = 0; i < 2; i++) line(c, curve([[d * 0.24, 0.04 + 0.06 * i], [d * 0.40, 0.02 + 0.09 * i], [d * 0.56, 0.05 + 0.10 * i]]), "rgba(240,238,255,.85)", 0.018, i + d, false, 0.5);
    for (const d of [-1, 1]) line(c, curve([[d * 0.05, 0.74], [d * 0.13, 0.66], [d * 0.22, 0.74]]), INK_NIGHT, 0.028, d);
  },
  flower(c, s) { // La de los géneros sin criatura propia: casi blanca, para que Godot la tiña
    const sway = 0.05 * Math.sin(s.w), n = 6;
    line(c, curve([[0, 0.40], [0.05 + sway, 0.62], [-0.02, 0.86]]), INK_NIGHT, 0.105, 1, false, 0.1); line(c, curve([[0, 0.40], [0.05 + sway, 0.62], [-0.02, 0.86]]), "#e4e4dc", 0.055, 1, false, 0.1);
    const petals = Array.from({ length: n }, (_, i) => { const a = i / n * TAU + sway * 1.5 + 0.26, r = 0.40 + 0.05 * s.a + 0.012 * Math.sin(s.w + i), k = mix(0.20, 0.235, s.a);
      return Array.from({ length: 24 }, (_, j) => { const q = j / 24 * TAU, u = r + 0.27 * Math.cos(q), v = k * Math.sin(q) * (1 + 0.25 * Math.cos(q)); return [u * Math.cos(a) - v * Math.sin(a), -0.05 + u * Math.sin(a) + v * Math.cos(a)]; }); });
    solid(c, petals, "#ffffff", "#b9b4c4", s, { box: [-0.68, -0.72, 0.68, 0.62], shadow: 0.50 });
    solid(c, [oval(0, -0.05, 0.33)], "#fff4d8", "#c9b9a0", s, { box: [-0.33, -0.38, 0.33, 0.28], shadow: 0.45, hatch: 0 });
  },
  star(c, s) {
    const turn = 0.08 * Math.sin(s.w) + 0.08 * s.a * Math.sin(2 * s.w), p = [];
    for (let i = 0; i < 48; i++) { const a = i / 48 * TAU, k = Math.pow(0.5 + 0.5 * Math.cos(a * 4), 1.6), r = 0.40 + (0.34 + 0.05 * s.a) * k; p.push([r * Math.sin(a + turn), -r * Math.cos(a + turn)]); }
    for (let i = 0; i < 5; i++) { const a = (i * TAU + s.w) / 5, r = 0.86 + 0.05 * Math.sin(s.w), q = 0.055 + 0.03 * Math.sin(2 * s.w) + 0.035 * s.a, x = r * Math.cos(a), y = r * Math.sin(a) * 0.92;
      c.strokeStyle = css([255, 233, 180], 0.35 + 0.6 * s.a); c.lineWidth = 0.022; c.lineCap = "round"; c.beginPath(); c.moveTo(x - q, y); c.lineTo(x + q, y); c.moveTo(x, y - q); c.lineTo(x, y + q); c.stroke(); }
    solid(c, [p], "#d9c4ff", "#6f45ea", s, { box: [-0.6, -0.6, 0.6, 0.6], shadow: 0.62 });
  },
};
// Una criatura en su propio lienzo, para poder moverla, escalarla o hacerla volar.
const SPRITE = 3.0; // Lado del lienzo, en unidades
function drawCreature(canvas, name, unit, s) {
  const c = canvas.getContext("2d"), side = Math.round(unit * SPRITE);
  if (canvas.width !== side) canvas.width = canvas.height = side; else { c.setTransform(1, 0, 0, 1, 0, 0); c.clearRect(0, 0, side, side); }
  c.setTransform(unit, 0, 0, unit, side / 2, side / 2 + unit * 0.12);
  CREATURES[name](c, s);
  c.setTransform(1, 0, 0, 1, 0, 0); c.globalCompositeOperation = "destination-out"; c.globalAlpha = 0.30; // Grano: el papel asoma
  c.fillStyle = pattern(c, "grain", Math.max(1, unit / 90)); c.fillRect(0, 0, side, side); c.globalAlpha = 1; c.globalCompositeOperation = "source-over";
}
