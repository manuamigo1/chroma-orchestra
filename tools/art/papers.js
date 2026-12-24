// ---------------------------------------------------------------------------------------------
// Colinas: un paisaje ilustrado que se pinta una sola vez (cielo, tierra y nubes por separado).
// Después solo se deslizan las nubes por detrás de la tierra; no se vuelve a pintar nada.
// ---------------------------------------------------------------------------------------------
const TINTS = [ // Carta de color del fondo «Papel»
  ["Blanco roto", "#f9f6ef"], ["Marfil", "#fbf3de"], ["Mantequilla", "#fbecb8"], ["Crema", "#f6e3c2"], ["Pergamino", "#ebd7b0"], ["Lino", "#e6dccb"],
  ["Melocotón", "#fbd9c0"], ["Rosa talco", "#f6d8dc"], ["Lavanda", "#e2daef"], ["Azul cielo", "#d5e7f2"], ["Gris niebla", "#dfe3e4"], ["Salvia", "#d6e1c9"],
];
const DOMES = [ // Cinco filas de lomas redondas, de lejos a cerca: [altura base, lomas (x, alto, ancho)]
  [500, [[0.05, 78, 0.07], [0.22, 128, 0.085], [0.41, 74, 0.075], [0.585, 104, 0.08], [0.84, 136, 0.095]]],
  [556, [[0.12, 78, 0.095], [0.40, 98, 0.10], [0.76, 74, 0.10], [0.99, 92, 0.085]]],
  [634, [[0.01, 88, 0.11], [0.27, 74, 0.09], [0.565, 108, 0.115], [0.88, 76, 0.10]]],
  [728, [[0.16, 82, 0.15], [0.45, 48, 0.12], [0.76, 90, 0.16]]],
  [842, [[0.02, 70, 0.17], [0.38, 62, 0.17], [0.96, 88, 0.20]]],
];
const domeY = (i, X) => DOMES[i][0] - DOMES[i][1].reduce((h, [at, a, w]) => Math.max(h, 0) + a * bump(X, at, w), 0) - 3 * n1(X * 40 + i * 9);

function paintHills(w, h) { // En píxeles reales
  const k = h / 900, VW = w / k, make = (W, H, fn) => { const cv = newCanvas(W * k, H * k), c = cv.getContext("2d"); c.setTransform(k, 0, 0, k, 0, 0); fn(c); return cv; };
  const ridge = i => { const p = []; for (let x = -30; x <= VW + 30; x += 6) p.push([x, domeY(i, x / VW)]); return p; }, sun = [0.700 * VW, 318];

  const sky = make(VW, 900, c => {
    const g = c.createLinearGradient(0, 0, 0, 620); for (const [y, col] of [[0, "#bfe0ea"], [0.24, "#dcebe0"], [0.46, "#fbeecb"], [0.68, "#fdd9a9"], [0.88, "#fbc3a0"], [1, "#f6c3ae"]]) g.addColorStop(y, col); c.fillStyle = g; c.fillRect(0, 0, VW, 900);
    const halo = c.createRadialGradient(...sun, 0, ...sun, 430); halo.addColorStop(0, "rgba(255,248,206,.95)"); halo.addColorStop(0.35, "rgba(255,236,170,.50)"); halo.addColorStop(1, "rgba(255,230,160,0)"); c.fillStyle = halo; c.fillRect(0, 0, VW, 900);
    for (let i = 0; i < 40; i++) { const y = 20 + 520 * rnd(i + 0.2), r = 70 + 150 * rnd(i + 0.4), p = wobble(oval(rnd(i) * VW, y, r * 2.1, r * 0.34, 50), r * 0.10, i); wash(c, path(curve(p.filter((_, j) => j % 5 === 0), true)), ["#fffbea", "#ffe2bd", "#cfe8ec"][y < 170 ? 2 * (i % 2) : i % 2], y < 170 ? "#86b7c8" : "#e59c78", 1, { alpha: 0.20, rim: 0.5, water: 0.5, pigment: 0.05 }); }
    for (const [r, a] of [[118, 0.26], [92, 0.40]]) wash(c, path(wobble(oval(...sun, r), 4, r)), "#ffeaa6", "#f3b65c", 1, { alpha: a, rim: 0.6, pigment: 0, water: 0.6 });
    for (let i = 0; i < 18; i++) { const a = i / 18 * TAU + 0.1, r0 = 80, r1 = i % 2 ? 104 : 122; line(c, curve([[sun[0] + r0 * Math.cos(a), sun[1] + r0 * Math.sin(a)], [sun[0] + (r0 + r1) / 2 * Math.cos(a + 0.03), sun[1] + (r0 + r1) / 2 * Math.sin(a + 0.03)], [sun[0] + r1 * Math.cos(a), sun[1] + r1 * Math.sin(a)]]), "rgba(226,138,66,.70)", 4.4, i, false, 0.4); }
    const o = wobble(oval(...sun, 62), 1.6, 3); wash(c, path(o), "#ffd05e", "#f08a3c", 1, { pigment: 0.12, water: 0.55 }); line(c, o, "rgba(170,92,52,.75)", 2.6, 2, true);
    line(c, Array.from({ length: 50 }, (_, i) => [sun[0] + 46 * (1 - i / 54) * Math.cos(i * 0.36), sun[1] + 46 * (1 - i / 54) * Math.sin(i * 0.36)]), "rgba(238,150,62,.55)", 2.4, 5);
    for (const [X, y, s] of [[0.42, 250, 1.1], [0.445, 232, 0.8], [0.40, 226, 0.7]]) line(c, curve([[X * VW - 14 * s, y - 5 * s], [X * VW - 5 * s, y - 9 * s], [X * VW, y], [X * VW + 5 * s, y - 9 * s], [X * VW + 14 * s, y - 4 * s]]), "rgba(92,66,84,.6)", 2.6, X * 9);
  });

  const cypress = (c, x, y, s) => { const p = wobble(curve([[x, y - 78 * s], [x + 11 * s, y - 42 * s], [x + 9 * s, y - 8 * s], [x, y], [x - 9 * s, y - 8 * s], [x - 11 * s, y - 42 * s]], true, 7), 1, x); wash(c, path(p), "#8fb36c", "#48683c", 0.6); line(c, p, "rgba(58,60,56,.75)", 2.1, x, true); line(c, curve([[x + 2 * s, y - 62 * s], [x - 2 * s, y - 36 * s], [x + 2 * s, y - 12 * s]]), "rgba(66,96,54,.55)", 1.7, x); };
  const house = (c, x, y, s) => { const q = (list, fill, rim, w = 2.2) => { const p = list.map(([a, b]) => [x + a * s, y + b * s]); wash(c, path(p), fill, rim, 0.5); line(c, [...p, p[0]], "rgba(58,47,69,.75)", w, x + list.length, false, 0.02); };
    q([[14, -46], [22, -46], [22, -30], [14, -30]], "#d9a08c", "#8a4a3a", 1.7); q([[-26, 0], [-26, -24], [26, -24], [26, 0]], "#fff6e2", "#c9a07c"); q([[-33, -22], [-17, -44], [19, -44], [33, -22]], "#e8806a", "#9c3c34"); q([[-6, 0], [-6, -15], [4, -15], [4, 0]], "#a86a58", "#5c3430", 1.6); for (const a of [-20, 11]) q([[a, -8], [a, -16], [a + 9, -16], [a + 9, -8]], "#a9d3de", "#4c7886", 1.4); };

  const land = make(VW, 900, c => {
    const tones = [["#c3cbe0", "#e6d9d8", "#8e93b8"], ["#b9d3c0", "#dfe6c8", "#7fa08c"], ["#cfdc93", "#e8ebba", "#8fa055"], ["#bfd884", "#dde9ae", "#7f9e52"], ["#b0d077", "#cfe29a", "#6b9446"]];
    tones.forEach(([top, low, rim], i) => {
      const p = ridge(i), P = path([...p, [VW + 60, 1000], [-60, 1000]]), g = c.createLinearGradient(0, DOMES[i][0] - 100, 0, DOMES[i][0] + 110); g.addColorStop(0, top); g.addColorStop(1, low);
      if (i === 1) cypress(c, 0.405 * VW, domeY(1, 0.405) + 4, 0.55), cypress(c, 0.417 * VW, domeY(1, 0.417) + 4, 0.70), cypress(c, 0.430 * VW, domeY(1, 0.430) + 4, 0.50);
      if (i === 2) { for (const [X, s, col] of [[0.045, 0.72, "#b9d26e"], [0.070, 0.55, "#eebb6a"], [0.655, 0.60, "#e9c869"], [0.680, 0.74, "#a9c96a"]]) Cover.lolly(c, X * VW, domeY(2, X) + 4, s, col); house(c, 0.560 * VW, domeY(2, 0.560) + 5, 1.05); cypress(c, 0.528 * VW, domeY(2, 0.528) + 4, 0.92); }
      if (i === 3) { for (const [X, s, col] of [[0.115, 1.0, "#a6c862"], [0.150, 0.78, "#eab467"], [0.860, 0.95, "#9cc25e"]]) Cover.lolly(c, X * VW, domeY(3, X) + 5, s, col); for (const [X, s] of [[0.800, 1.05], [0.822, 1.30], [0.842, 0.95]]) cypress(c, X * VW, domeY(3, X) + 5, s); }
      c.fillStyle = low; c.fill(P); wash(c, P, g, rim, 1.1, { water: 0.45, pigment: i ? 0.17 : 0.08, rim: 0.8, scale: 1.5 });
      c.save(); c.clip(P);
      if (i === 2) for (let j = 1; j < 7; j++) line(c, wobble(p.map(([x, y]) => [x, y + 9 * j + j * j * 1.3 + 3 * Math.sin(x / VW * 30 + j)]), 1, j), "rgba(150,164,82,.55)", 1.6, j); // Bancales
      if (i === 3) { // Campos y un sendero que sube a la casa
        for (const [X, w2, col] of [[0.30, 0.055, "#f0d27c"], [0.61, 0.050, "#f3c98e"]]) { const y = X2 => domeY(3, X2) + 20, q = []; for (let j = 0; j <= 10; j++) { const X2 = X - w2 + 0.2 * w2 * j; q.push([X2 * VW, y(X2)]); } for (let j = 10; j >= 0; j--) { const X2 = X - w2 * 1.25 + 0.25 * w2 * j; q.push([X2 * VW, y(X2) + 44]); } const Q = path(q); wash(c, Q, col, "#b98a44", 1, { alpha: 0.80 }); hatch(c, Q, [(X - w2 * 1.3) * VW, y(X) - 20, (X + w2 * 1.3) * VW, y(X) + 60], "rgba(168,122,58,.45)", 7, 1.5, 1.35, X * 9, 0.9); }
        const a = [], b = []; for (let j = 0; j <= 30; j++) { const u = j / 30, x = (0.548 - 0.10 * u + 0.030 * Math.sin(u * 7)) * VW, y = mix(domeY(3, 0.548) - 4, 900, u), w2 = mix(4, 26, u); a.push([x - w2, y]); b.unshift([x + w2, y]); } const R = wobble([...a, ...b], 1.4, 3); wash(c, path(R), "#fbeccb", "#c79f6c", 0.9); line(c, R, "rgba(120,92,70,.50)", 1.8, 4, true); }
      hatch(c, P, [-30, DOMES[i][0] - 110, VW + 30, DOMES[i][0] + 150], tint(rim, "#ffffff", 0, i ? 0.30 : 0.14), 8, 1.4, 0.75, i + 2, i ? 0.30 : 0.20);
      if (i === 4) for (let j = 0; j < 150; j++) { const X = rnd(j + 0.17), y = mix(domeY(4, X) + 2, 892, rnd(j + 0.37)), h2 = 7 + 9 * rnd(j + 0.57); for (let q = -1; q <= 1; q++) line(c, curve([[X * VW + q * 3, y], [X * VW + q * 4, y - h2 * 0.6], [X * VW + q * 7, y - h2]]), "rgba(94,136,58,.60)", 1.9, j + q, false, 0.6); }
      c.restore(); line(c, wobble(p, 0.9, i + 3), tint(rim, INK, 0.45, [0.45, 0.60, 0.72, 0.80, 0.85][i]), [1.8, 2.1, 2.5, 2.8, 3.1][i], i, false, 0.01);
      if (i < 3) { const m = c.createLinearGradient(0, DOMES[i][0] - 20, 0, DOMES[i][0] + 90); m.addColorStop(0, "rgba(255,240,208,0)"); m.addColorStop(1, `rgba(255,240,208,${[0.55, 0.42, 0.22][i]})`); c.fillStyle = m; c.save(); c.clip(P); c.fillRect(0, DOMES[i][0] - 20, VW, 200); c.restore(); }
    });
    for (let j = 0; j < 26; j++) { const X = rnd(j + 0.19); Cover.flower(c, X * VW, mix(domeY(4, X) + 26, 884, rnd(j + 0.39)), 0.6 + 0.5 * rnd(j + 0.59), ["#f58ca0", "#fff6e4", "#f8c65a", "#d3a0dc"][j % 4], false); }
  });

  const cloud = (c, x, y, s) => { // Un solo contorno de bucles, claro por arriba y melocotón por debajo
    const p = []; for (const [a, b, r, q0, q1] of [[-62, 6, 22, 2.2, 4.4], [-30, -16, 30, 2.9, 5.3], [14, -24, 34, 3.7, 5.9], [54, -2, 25, 4.3, 7.4]]) for (let i = 0; i <= 14; i++) { const q = mix(q0, q1, i / 14); p.push([x + (a + r * Math.cos(q)) * s, y + (b + r * Math.sin(q)) * s]); } for (let i = 1; i < 14; i++) p.push([x + mix(62, -74, i / 14) * s, y + (24 + 3 * Math.sin(i * 1.3)) * s]);
    const o = wobble(p, 0.9, x), P = path(o), g = c.createLinearGradient(0, y - 58 * s, 0, y + 26 * s); g.addColorStop(0, "#fffef8"); g.addColorStop(0.55, "#fff6e6"); g.addColorStop(1, "#fbdcc6"); wash(c, P, g, "#eeb596", 0.8, { pigment: 0, water: 0.6 });
    line(c, o, "rgba(150,104,100,.60)", 2.3, x, true); for (const [a, b, r, q] of [[-24, -10, 17, 3.5], [20, -16, 19, 3.9], [50, 4, 12, 4.3]]) line(c, Array.from({ length: 14 }, (_, i) => [x + (a + r * Math.cos(q + i * 0.13)) * s, y + (b + r * Math.sin(q + i * 0.13)) * s]), "rgba(190,140,126,.55)", 1.9, a);
  };
  const CW = 2400, clouds = make(CW, 380, c => { for (const [x, y, s] of [[230, 120, 1.25], [640, 230, 0.80], [1010, 96, 0.95], [1420, 205, 1.35], [1830, 110, 0.75], [2170, 250, 1.05]]) cloud(c, x, y, s); });
  return { sky, land, clouds };
}
