// ---------------------------------------------------------------------------------------------
// Pinta las ilustraciones una sola vez y las manda a tools/bake_art.py, que las guarda en godot/art/.
// ---------------------------------------------------------------------------------------------
const PX = 1.6; // Píxeles por unidad del dibujo: 2720 a lo ancho, para una pantalla de 2560
const EXTRA_SKY = 300; // Cielo de más, por encima, para pantallas altas
const send = (name, body) => fetch("/art/" + name, { method: "POST", body }).then(r => { if (!r.ok) throw new Error(name); });
const save = async (name, cv, quality = 0.92) => send(name, await new Promise(done => cv.toBlob(done, name.endsWith(".png") ? "image/png" : "image/webp", quality)));
function sheetOf(w, h, columns, count, scale, draw) { // Varias viñetas del mismo tamaño en una hoja
  const cv = newCanvas(w * columns * scale, h * Math.ceil(count / columns) * scale), c = cv.getContext("2d");
  for (let i = 0; i < count; i++) { c.save(); c.setTransform(scale, 0, 0, scale, (i % columns) * w * scale, Math.floor(i / columns) * h * scale); c.beginPath(); c.rect(0, 0, w, h); c.clip(); draw(c, i); c.restore(); }
  return cv;
}

// --- Texturas que se repiten ---
async function grains() {
  const S = 512, a = newCanvas(S, S), c = a.getContext("2d"), im = c.createImageData(S, S); im.data.set(TEX.raw); c.putImageData(im, 0, 0); await save("grain.png", a); // R: diente del papel; G: pigmento
  await save("grid.png", texture(256, i => { const v = 255 * rnd(i * 0.7331 + 0.19); return [v, v, v, 255]; })); // Ruido suelto: el shader lo suaviza al leerlo
  await save("cover/paper.png", TEX.paper);
}

// --- Portada ---
async function cover() {
  const M = 30, info = { px: PX, width: Cover.VW, margin: M, sky: EXTRA_SKY, layers: {} };
  Cover.k = PX;
  for (const [name, y0, y1] of [["sky", -EXTRA_SKY - M, 720], ["far", 340, 740], ["mid", 430, 860], ["near", 310, 940], ["front", 640, 940]]) {
    const cv = newCanvas((Cover.VW + 2 * M) * PX, (y1 - y0) * PX), c = cv.getContext("2d"); c.setTransform(PX, 0, 0, PX, M * PX, -y0 * PX);
    Cover.top = name === "sky" ? EXTRA_SKY : 0; Cover[name](c); await save(`cover/${name}.webp`, cv, 0.90); info.layers[name] = [y0, y1];
  }
  Cover.top = 0; info.branch = Cover.branch; info.near = Array.from({ length: 101 }, (_, i) => +RIDGES.near(i / 100).toFixed(1));
  const letters = Cover.letters(), wide = Math.max(...letters.map(l => l.w)), h = letters[0].h, title = newCanvas(wide * PX * 5, h * PX * 3), t = title.getContext("2d");
  letters.forEach((l, i) => t.drawImage(l.cv, (i % 5) * wide * PX, Math.floor(i / 5) * h * PX)); await save("cover/title.webp", title);
  info.title = { cell: [wide, h], base: letters[0].base, size: Cover.size, letters: letters.map(l => ({ x: +l.x.toFixed(2), mid: +l.mid.toFixed(2), night: l.night, color: l.col, moon: l.moon })) };
  await send("cover/cover.json", JSON.stringify(info));
}

// Los nombres de la portada. El papelito se corta a la medida de lo escrito: se mide cada trazo, no la
// tipografía. A los lados cuenta el borde que ve el ojo, no el punto que más sobresale: así la «k» de Folk no
// deja más aire que la «F». Una tilde lleva además un respiro encima.
function tagShape(name) {
  const size = 20, w = 0.155 * size, lines = []; let x = 0;
  [...name].forEach((ch, i) => { const [adv, strokes] = glyph(ch); strokes.forEach((p, j) => lines.push([p.map(([u, v]) => [x + u * size, (v + 0.05 * (rnd(i + name.length) - 0.5)) * size]), i + j * 0.3])); x += (adv + 0.14) * size; });
  const all = lines.flatMap(([p]) => p), top = Math.min(...all.map(p => p[1])) - w / 2, bottom = Math.max(...all.map(p => p[1])) + w / 2, bands = [[], [], [], [], []];
  for (const [u, v] of all) if (v > -1.7 * size && v < 0.1 * size) bands[clamp(Math.floor((v / size + 1.7) / 1.8 * 5), 0, 4)].push(u);
  const seen = bands.filter(b => b.length), edge = f => { const e = seen.map(b => f(...b)); return 0.65 * f(...e) + 0.35 * e.reduce((a, b) => a + b, 0) / e.length; }, left = edge(Math.min) - w / 2, right = edge(Math.max) + w / 2;
  const accent = /[áéíóúñ]/i.test(name), side = 0.72 * size, room = 0.50 * size; return { size, w, lines, box: [left - side, top - room - (accent ? 0.20 * size : 0), right + side, Math.max(w / 2 + room, bottom + 0.26 * size)] }; // Una «p» o una «g» cuelgan en el margen: no lo empujan enteras
}
function drawTag(c, name, night) {
  const { size, w, lines, box: [x0, y0, x1, y1] } = tagShape(name), seed = name.length * 3.1 + name.charCodeAt(0), r = Math.min(0.46 * (y1 - y0), 17), p = [];
  for (const [cx, cy, a] of [[x1 - r, y0 + r, -Math.PI / 2], [x1 - r, y1 - r, 0], [x0 + r, y1 - r, Math.PI / 2], [x0 + r, y0 + r, Math.PI]]) for (let i = 0; i <= 4; i++) p.push([cx + r * Math.cos(a + i / 4 * Math.PI / 2), cy + r * Math.sin(a + i / 4 * Math.PI / 2)]);
  const edge = grow => { const q = []; p.forEach((a, i) => { const b = p[(i + 1) % p.length], m = Math.max(1, Math.round(Math.hypot(b[0] - a[0], b[1] - a[1]) / 22)); for (let j = 0; j < m; j++) q.push([mix(a[0], b[0], j / m), mix(a[1], b[1], j / m)]); });
    const cx = (x0 + x1) / 2, cy = (y0 + y1) / 2; return curve(q.map(([x, y], i) => { const l = Math.hypot(x - cx, y - cy) || 1, k = 0.9 * (n1(i * 0.45 + seed + grow * 9) - 0.35) + grow; return [x + (x - cx) / l * k, y + (y - cy) / l * k]; }), true, 5); }; // El pulso solo abre hacia fuera: nunca aprieta las letras
  const P = path(edge(0.4)); c.save(); c.shadowColor = night ? "rgba(6,4,28,.55)" : "rgba(92,62,50,.32)"; c.shadowBlur = 9; c.shadowOffsetY = 4; c.fillStyle = night ? "#1f194a" : "#fff9ea"; c.fill(P); c.restore();
  line(c, edge(0.4), night ? "rgba(222,212,255,.85)" : "rgba(58,47,69,.80)", 1.9, seed, true); line(c, edge(-1.8), night ? "rgba(222,212,255,.22)" : "rgba(58,47,69,.20)", 1.1, seed + 4, true);
  for (const [q, k] of lines) line(c, q, night ? "#f6eed8" : INK, w, k, false, 0.02);
}
async function tags() {
  const scale = 3.2, w = 194, h = 88, base = 55, info = {};
  const cv = sheetOf(w, h, 3, BIOMES.length, scale, (c, i) => { const { box } = tagShape(BIOMES[i].name); c.translate(w / 2 - (box[0] + box[2]) / 2, base); drawTag(c, BIOMES[i].name, BIOMES[i].night); });
  BIOMES.forEach((b, i) => { const { box } = tagShape(b.name); info[b.name] = { cell: i, size: [+(box[2] - box[0]).toFixed(1), +(box[3] - box[1]).toFixed(1)], top: +(box[1] + base).toFixed(1) }; });
  await save("cover/tags.webp", cv); await send("cover/tags.json", JSON.stringify({ cell: [w, h], base, columns: 3, tags: info }));
  await save("cover/z.png", sheetOf(16, 16, 1, 1, 4, c => write(c, "z", 8, 13, 10, "#fff", 0.17)));
}

// --- Criaturas: una hoja por criatura, 8 viñetas por fila. Duermen en 10 dibujos, se despiertan en 2 y, despiertas,
// se mueven en 20; los dos bucles se cierran sin salto. La cara la dibuja creature.gd, para que mire y parpadee.
const CELL = 384;
async function creatures() {
  for (const name of Object.keys(CREATURES)) { const night = BIOMES.find(b => b.creature === name)?.night ?? true, cv = newCanvas(CELL * 8, CELL * 4), c = cv.getContext("2d"), one = newCanvas(1, 1);
    for (let i = 0; i < 32; i++) { const [w, a] = i < 10 ? [i / 10, 0] : i < 12 ? [0, i === 10 ? 0.35 : 0.70] : [(i - 12) / 20, 1]; drawCreature(one, name, CELL / SPRITE, { w: w * TAU, a, b: i % 3, night }); c.drawImage(one, (i % 8) * CELL, Math.floor(i / 8) * CELL); }
    await save(`creatures/${name}.webp`, cv, 0.90); }
}

// --- Colinas ---
async function hills() { const a = paintHills(1700 * PX, 900 * PX); await save("papers/hills_sky.webp", a.sky, 0.92); await save("papers/hills_land.webp", a.land, 0.92); await save("papers/hills_clouds.webp", a.clouds, 0.92); }

// --- Barra: iconos en blanco, que Godot tiñe; la marca de cada instrumento, y las muestras de la carta de color ---
const ICON = {
  play: '<path d="M8.2 5.2c.2 4.500.1 9-.1 13.600 4-2 7.600-4.200 11-6.900-3.500-2.500-7-4.700-10.900-6.700z" fill="currentColor"/>', pause: '<path d="M8.300 5.300c.2 4.500.1 9 0 13.500M15.800 5.200c-.1 4.500 0 9 .1 13.600" stroke-width="3.600"/>',
  land: '<path d="M2.500 18.500c2.500-5.200 5-8 7.400-7.700 2.600.300 3.600 3.200 5 4.200 1.300-1.700 2.700-2.700 4.200-2.300 1.300.300 2 2.800 2.600 5.800z"/><path d="M17.300 6.100a2.300 2.300 0 1 0 .1 0z"/><path d="M5.800 18.300c.700-1.500 1.500-2.500 2.600-3.300M10.300 18.400c.300-.900.700-1.500 1.300-2.100"/>',
  paper: '<path d="M5.200 4.200c4.600-.300 9.100-.300 13.700.100.200 5.200.2 10.300-.2 15.400-4.500.300-9 .300-13.500 0-.300-5.100-.300-10.300 0-15.500z"/><path d="M5.400 15.600c2.200-3 3.800-4.200 5.200-2.900 1.200 1.100 1.700 2 2.700 1.900 1.300-.100 2.100-3.100 5.500-3.300M9 8a1.300 1.300 0 1 0 .1 0"/>',
  eraser: '<path d="M4.300 15.200 13.200 5.500c.700-.700 1.600-.700 2.300 0l4 3.700c.700.700.700 1.500 0 2.200l-7.100 7.700H8.100l-3.700-2.400c-.500-.400-.5-1-.1-1.500zM8.900 10.200l6 5.700M12.800 19.200c2.500.1 4.800.1 7.200-.100"/>',
  undo: '<path d="M8.700 5.200 4.300 9.300l4.700 3.800M4.800 9.300c5.500-.500 10.500-.300 13 3 1.700 2.400.8 5.300-2.600 6.700"/>',
  redo: '<path d="M15.300 5.200 19.700 9.300l-4.700 3.800M19.200 9.300c-5.500-.500-10.500-.300-13 3-1.700 2.400-.8 5.300 2.600 6.700"/>', clear: '<path d="M6.800 8.100c.200 4 .5 7.700 1 11.300 2.800.400 5.500.400 8.300 0 .5-3.700.8-7.400.9-11.300M4.300 7.600c5.200-.500 10.300-.5 15.500 0M9.300 7.200c.3-2.200 1-3 2.800-3s2.500.900 2.700 3M10.300 11l.3 5.200M13.700 11l-.2 5.200"/>',
  mancha: '<path d="M7 6.500c2.400-2.600 5-1 6.500-1.700 2.500-1.100 5.200 1.300 5 4-.1 2 1.300 3 .7 5.200-.8 2.800-3.700 2.500-5.200 4-1.900 1.800-5.600 1.600-6.900-.700-.9-1.600-3-2-3-4.600 0-2.700 1.200-4.300 2.900-6.200z" fill="currentColor" fill-opacity=".32"/>', cielo: '<path d="M3 8.200c3-1.600 5.200 1 8.200 0s5.400-1.800 9.600-.300M3.200 12.900c3.200-1.400 5 1 8.300.200 3-.8 5.500-1.500 9.200-.100M5.200 17.300c2.500-1 4.200.700 6.600.100 2.200-.6 4.200-.9 6.800-.100"/>',
  colina: '<path d="M2.300 19c2.700-7.500 6-11.300 9.300-11.200 3.600.1 6.800 4 10 11.200z" fill="currentColor" fill-opacity=".32"/><path d="M8 18.500c.5-2.300 1.300-4 2.600-5.300M12.800 18.600c.2-1.500.6-2.700 1.300-3.700"/>', hierba: '<path d="M5.500 19.500c.2-3.800-.5-6.800-2.300-9.500M8.800 19.500c-.2-5.500.4-10 2.200-14.500M12.200 19.500c.2-4.200 1.300-7.700 3.600-10.500M15.700 19.500c.4-2.900 1.800-5.300 4.800-7.200"/>',
  silueta: '<path d="M12 3.500c4.200 3.500 6.500 7 5.800 10.200-.4 1.900-2 2.900-4.300 2.900l.3 3.700h-3.600l.3-3.700c-2.500 0-4.100-1.200-4.400-3.100C5.600 10.300 8.300 6.800 12 3.500z" fill="currentColor" fill-opacity=".85"/>', book: '<path d="M12 6.600C9.500 5 6.600 4.500 3.600 4.800c-.200 4.700-.2 9.200 0 13.600 3-.200 5.800.200 8.400 1.700 2.600-1.500 5.400-1.900 8.400-1.700.2-4.500.2-9 0-13.600-3-.3-5.900.2-8.400 1.800zM12 6.600c.1 4.500.1 9 0 13.300"/>',
};
Object.assign(ICON, { deform: '<path d="M2.800 9.200c4.300-.4 5.200 8.900 9.300 8.900 4 0 4.900-9.100 9.100-8.900"/><path d="M12 3.200c.2 3.300.1 6.300 0 9.700M8.900 10c1.200 1 2.200 2 3.100 3.200 1-1.300 2-2.300 3.200-3.200"/>',
  shades: '<path d="M4.200 19.600c.200-2.700 1.500-4 3.300-3.900 1.700.100 2.500 1.700 1.700 3-.9 1.300-2.900 1.500-5 .9z"/><path d="M8.900 15.300 17.600 5.200c.800-.8 2.200.300 1.600 1.400l-7.600 10.600"/><path d="M4 9.300c1.300-1.200 2.500-1.200 3.700 0M5.600 5.600c1.700-1.500 3.400-1.500 5 0M16 19.500c1.200-1 2.500-1 3.800 0" stroke-width="1.6"/>',
  touch: '<path d="M15.300 3.300c-2.600 3.100-4.900 6.300-6.900 9.900l-.4 4.300 3.700-2.300c2.400-3.300 4.700-6.500 6.800-10z"/><path d="M4.300 15.200c-1 2.700.4 5 3.200 5.500M12.200 20.500c2.300.1 4-.8 5-2.700"/>' });
const SPEAKER = '<path d="M3.2 9.6c1.2 -.2 2.4 -.2 3.6 -.1 1.6 -1.5 3.2 -2.9 5 -4.1 .2 4.4 .2 8.8 0 13.2 -1.8 -1.2 -3.4 -2.6 -5 -4.1 -1.2 .1 -2.4 .1 -3.6 -.1 -.2 -1.6 -.2 -3.2 0 -4.8z" fill="currentColor" fill-opacity=".32"/>';
Object.assign(ICON, { none: '', sound: SPEAKER + '<path d="M14.6 9c1.7 1.7 1.8 4.3 .1 6.2M17.3 6.3c3.3 3.2 3.4 8.3 .2 11.7"/>',
  muted: SPEAKER + '<path d="M15.2 9.3c1.8 1.7 3.5 3.5 5.3 5.5M20.6 9.2c-1.9 1.8 -3.6 3.7 -5.4 5.7"/>' });
Object.assign(ICON, { // Los tres matices
  water: '<path d="M12 3.300c2.400 3.100 3.900 5.300 3.900 7.300a3.900 3.900 0 0 1-7.800 0c0-2 1.500-4.200 3.900-7.300z"/><path d="M3.300 17.300c1.900-1.500 3.700-1.500 5.700 0s3.900 1.500 5.900 0 3.900-1.500 5.800 0M6.300 21c1.300-.900 2.500-.900 3.800 0s2.500.900 3.800 0 2.500-.9 3.700 0"/>',
  echo: '<path d="M4.600 6.800c1.700 3.300 1.700 7 0 10.500" stroke-width="2.700"/><path d="M9.500 5.700c2.300 4 2.300 8.600 0 12.700"/><path d="M14.300 4.700c2.800 4.700 2.800 10 0 14.700" stroke-width="1.500"/><path d="M19 3.900c3.100 5.300 3.100 11.100 0 16.300" stroke-width="1.000"/>',
  breeze: '<path d="M2.900 9.700c4 .4 7.700.3 11.500-.2 2.500-.400 3.400-2 2.700-3.500-.8-1.600-3.200-1.500-3.600.200M3.900 13.500c5 .5 9.600.4 14.300-.200 2.600-.300 3.700 1.300 3 2.900-.7 1.500-2.900 1.500-3.300 0M3 17.200c2.700.4 5.200.3 7.700 0 1.900-.200 2.700 1 2.200 2.200-.5 1.200-2.100 1.200-2.500.1"/>' });
// La simetría: pétalos alrededor del centro, tantos como copias. Sin ella, uno solo y el eje punteado.
function petals(count, first, wide, faint = "") {
  let out = ""; const at = (a, r, side) => `${(12 + r * Math.cos(a) - side * Math.sin(a)).toFixed(2)} ${(12 + r * Math.sin(a) + side * Math.cos(a)).toFixed(2)}`;
  for (let k = 0; k < count; k++) { const a = first + k / Math.max(count, 2) * TAU; out += `<path d="M${at(a, 2.6, 0)}C${at(a, 4.6, wide)} ${at(a, 8.2, wide)} ${at(a, 10.2, 0)}C${at(a, 8.2, -wide)} ${at(a, 4.6, -wide)} ${at(a, 2.6, 0)}z" fill="currentColor" fill-opacity=".32" stroke-width="1.7"/>`; }
  return out + faint;
}
const AXIS = '<path d="M12 2.6v3M12 8v3M12 13.4v3M12 18.8v3" stroke-width="1.4"/>', CROSS = '<path d="M12 2.2v3.6M12 18.2v3.6M2.2 12h3.6M18.2 12h3.6" stroke-width="1.4"/>';
Object.assign(ICON, { mirror1: petals(1, Math.PI, 5.2, AXIS), mirror2: petals(2, 0, 5.2, AXIS), mirror4: petals(4, Math.PI / 4, 3.7, CROSS), mirror6: petals(6, Math.PI / 6, 3.2), mirror8: petals(8, Math.PI / 8, 2.4) });
// El equilibrio: gotas de distinto tamaño; iguales, para devolverlas a su sitio. Y guardar la música.
const drip = (x, y, r) => `<path d="M${x} ${y - 1.7 * r}C${x + 0.5 * r} ${y - 0.9 * r} ${x + r} ${y - 0.5 * r} ${x + r} ${y}A${r} ${r} 0 0 1 ${x - r} ${y}C${x - r} ${y - 0.5 * r} ${x - 0.5 * r} ${y - 0.9 * r} ${x} ${y - 1.7 * r}z" fill="currentColor" fill-opacity=".32" stroke-width="1.7"/>`;
Object.assign(ICON, { balance: drip(4.6, 17.9, 1.9) + drip(10.7, 16.6, 3.0) + drip(18.3, 15.0, 4.3), even: drip(4.9, 14, 2.7) + drip(12, 14, 2.7) + drip(19.1, 14, 2.7) + '<path d="M3 20.3c6-.300 12-.300 18 0"/>',
  save: '<path d="M12 3.400c.1 3.600.1 7.200 0 10.800M8 10.500c1.500 1.200 2.800 2.500 4 4 1.200-1.600 2.500-2.900 4-4.100M4.200 15.600c0 1.500.1 3 .3 4.400 5 .3 10 .3 15 0 .2-1.400.3-2.900.3-4.500"/>' });
Object.assign(ICON, { // Volver a ver: el tiempo que da la vuelta sobre un trazo; la película; y volver al lienzo
  replay: '<path d="M5.300 7.600c2.700-3.900 8.300-5 12.200-2 4.100 3.200 4.300 9.300.5 12.800-3.300 3-8.300 2.900-11.500.1"/><path d="M4.700 3.500c.1 1.700.2 3.200.5 4.700 1.600-.1 3.100-.4 4.700-.8"/><path d="M8 13.900c1.400-2.900 2.700-2.800 3.700-.6 1 2.100 2.300 1.900 4-1.600" stroke-width="2.4"/>',
  film: '<path d="M3.300 6.400c5.800-.4 11.600-.4 17.400 0 .3 3.800.3 7.500 0 11.300-5.800.4-11.600.4-17.400 0-.3-3.800-.3-7.500 0-11.300z"/><path d="M10 9.300c.1 1.900.1 3.700 0 5.500 1.700-.8 3.200-1.700 4.700-2.800-1.500-1-3-1.900-4.700-2.700z" fill="currentColor"/><path d="M6.500 8.200v1.300M6.500 11.400v1.300M6.500 14.600v1.300M17.600 8.200v1.300M17.600 11.400v1.300M17.600 14.600v1.300" stroke-width="1.700"/>',
  back: '<path d="M10.200 5.300c-2.200 2.100-4.300 4.300-6.200 6.800 2 2.200 4.200 4.300 6.500 6.300M4.400 12c5.300.4 10.500.3 15.700-.2"/>' });
Object.assign(ICON, { graphite: '<path d="M18.700 3.300c.9.500 1.600 1.200 2.100 2.100-2.500 3.300-5.200 6.300-8.200 9.100l-3.900 1.500 1.300-3.900c2.700-3.100 5.600-6 8.700-8.800z"/><path d="M3.200 19.300c1.700-2.200 3-2.300 3.600-.700.6 1.500 1.600 1.600 2.900.300 1.300-1.200 2.400-.9 3.200.200 1 1.300 3 1.300 6.100-.200" stroke-width="1.5"/>' }); // El lápiz mudo y su línea
const ICONS = ["play", "pause", "land", "paper", "eraser", "undo", "clear", "mancha", "cielo", "colina", "hierba", "silueta", "book", "deform", "shades", "touch", "none", "sound", "muted", "water", "echo", "breeze", "mirror1", "mirror2", "mirror4", "mirror6", "mirror8", "balance", "even", "save", "replay", "film", "back", "redo", "graphite"];
function drawIcon(c, name) {
  c.strokeStyle = c.fillStyle = "#fff"; c.lineWidth = 1.9; c.lineCap = c.lineJoin = "round";
  for (const [, attrs] of ICON[name].matchAll(/<path ([^>]*)\/>/g)) { const get = k => attrs.match(new RegExp(` ${k}="([^"]*)"`))?.[1], P = new Path2D(attrs.match(/d="([^"]*)"/)[1]);
    if (get("fill")) { c.globalAlpha = +(get("fill-opacity") ?? 1); c.fill(P); c.globalAlpha = 1; } c.lineWidth = +(get("stroke-width") ?? 1.9); c.stroke(P); }
}
function drawMark(c, i) { // Polvo, aguada, plumilla, boceto o gotas. En gris: Godot pone el color
  const col = "#fff", rim = "#8f8f8f";
  if (i === 0) { const P = path(curve([[7, 26], [12, 13], [29, 9], [33, 17], [27, 29], [13, 32]], true)); c.globalAlpha = 0.5; c.fillStyle = col; c.fill(P); c.globalAlpha = 1; hatch(c, P, [4, 4, 36, 36], col, 2.6, 2.3, -0.8, 1, 0.95); }
  else if (i === 1) wash(c, path(curve([[6, 21], [10, 10], [20, 7], [31, 10], [34, 21], [28, 31], [17, 33], [9, 29]], true)), col, rim, 0.5, { alpha: 0.88, rim: 1.3 });
  else if (i === 2) { line(c, curve([[5, 27], [12, 12], [19, 24], [26, 11], [35, 16]]), col, 4.6, 2, false, 0.35); line(c, curve([[7, 32], [17, 29], [27, 21], [35, 22]]), col, 1.3, 3); }
  else if (i === 3) for (let k = 0; k < 3; k++) line(c, wobble(curve([[6, 24 + k], [13, 11 + k * 1.5], [16, 27], [23, 11 + k], [26, 28 - k], [34, 12 + k * 2]]), 1.2, k), col, 1.9, k);
  else if (i === 4) for (const [x, y, r] of [[13, 25, 6.5], [25, 15, 7.5], [13, 11, 3.4], [29, 28, 4], [21, 31, 2], [33, 21, 1.8]]) wash(c, path(wobble(oval(x, y, r), 0.6, x)), col, rim, 0.45, { rim: 1.6 });
  else { c.translate(7, 7); wash(c, path(curve([[13, 3], [18.5, 11], [20, 17], [13, 23], [6, 17], [7.5, 11]], true)), col, rim, 0.4, { rim: 1.2 }); } // La gota de los colores del paisaje
}
function daub(c, i, col) {
  const rim = tint(col, "#8a6a58", 0.50), deep = tint(col, "#c39a7c", 0.16);
  const form = [[[6, 27], [13, 12], [31, 8], [52, 11], [60, 23], [53, 37], [34, 41], [14, 38]], [[4, 30], [12, 17], [30, 14], [48, 9], [62, 13], [55, 27], [38, 32], [22, 40], [9, 38]], [[33, 4], [42, 15], [50, 27], [44, 39], [32, 43], [20, 39], [15, 27], [24, 14]], [[5, 20], [20, 11], [38, 13], [61, 9], [58, 22], [62, 33], [40, 36], [21, 34], [7, 38]]][i % 4], p = wobble(curve(form, true, 8), 1.1, i * 3.1), Q = path(p);
  wash(c, Q, col, rim, 0.55, { rim: 1.5, water: 0.5, pigment: 0.16 }); c.save(); c.clip(Q); for (let k = 0; k < 4; k++) line(c, curve([[4, 13 + k * 8 + 3 * rnd(i + k)], [32, 10 + k * 8], [63, 14 + k * 8 - 4 * rnd(i * 3 + k)]]), deep, 2.6, i * 7 + k, false, 0.3); c.restore();
  line(c, p, "rgba(58,47,69,.72)", 1.5, i, true); for (let k = 0; k < 2 + i % 2; k++) { const a = rnd(i * 5 + k) * TAU, x = 33 + 29 * Math.cos(a), y = 24 + 19 * Math.sin(a), o = wobble(oval(x, y, 1.6 + 1.3 * rnd(i + k * 3)), 0.3, k); wash(c, path(o), col, rim, 0.3); line(c, o, "rgba(58,47,69,.6)", 1, k, true); }
}

async function bar() {
  await save("ui/icons.png", sheetOf(24, 24, 8, ICONS.length, 4, (c, i) => drawIcon(c, ICONS[i]))); await save("ui/marks.png", sheetOf(40, 40, 6, 6, 3, drawMark));
  await save("ui/tints.webp", sheetOf(66, 48, 6, TINTS.length, 3, (c, i) => daub(c, i, TINTS[i][1])));
}

// --- El icono de la app y la pantalla de arranque: la medusa despierta. Android recorta el suyo a su gusto, así que
// va en dos capas, con el dibujo dentro del círculo que siempre se ve. La cara es la de creature.gd.
function mascot(c, x, y, unit, night = true) {
  const one = newCanvas(1, 1), X = u => x + u * unit, Y = v => y + (v - 0.25) * unit; drawCreature(one, "jelly", unit, { w: 0.08 * TAU, a: 1, b: 0, night }); c.drawImage(one, X(0) - one.width / 2, Y(0) - one.height / 2);
  const disc = (u, v, r, fill, tall = 1) => { c.fillStyle = fill; c.beginPath(); c.ellipse(X(u), Y(v), r * unit, r * tall * unit, 0, 0, TAU); c.fill(); };
  for (const side of [-1, 1]) { const u = side * 0.16, v = 0.04, g = c.createRadialGradient(X(u + side * 0.10), Y(v + 0.085), 0, X(u + side * 0.10), Y(v + 0.085), 0.095 * unit);
    g.addColorStop(0, "rgba(255,84,110,.55)"); g.addColorStop(1, "rgba(255,84,110,0)"); disc(u + side * 0.10, v + 0.085, 0.095, g); disc(u, v, 0.050, "#171038", 1.64); disc(u - 0.014, v - 0.030, 0.020, "#fff"); }
  c.strokeStyle = "#171038"; c.lineWidth = 0.030 * unit; c.lineCap = "round"; c.beginPath(); c.moveTo(X(-0.045), Y(0.123)); c.quadraticCurveTo(X(0), Y(0.191), X(0.045), Y(0.123)); c.stroke();
}
function deepSea(c, S) { // Noche, el resplandor de la medusa y unas burbujas
  const g = c.createLinearGradient(0, 0, 0, S); g.addColorStop(0, "#1b1250"); g.addColorStop(1, "#0a2a55"); c.fillStyle = g; c.fillRect(0, 0, S, S);
  const h = c.createRadialGradient(S / 2, S * 0.47, 0, S / 2, S * 0.47, S * 0.50); h.addColorStop(0, "rgba(63,230,220,.50)"); h.addColorStop(0.5, "rgba(63,180,230,.20)"); h.addColorStop(1, "rgba(63,180,230,0)"); c.fillStyle = h; c.fillRect(0, 0, S, S);
  for (const [x, y, r] of [[0.17, 0.34, 0.016], [0.22, 0.23, 0.009], [0.84, 0.40, 0.012], [0.80, 0.24, 0.018], [0.21, 0.70, 0.011], [0.79, 0.72, 0.014]]) { c.strokeStyle = "rgba(200,250,255,.60)"; c.lineWidth = S * 0.005; c.beginPath(); c.arc(x * S, y * S, r * S, 0, TAU); c.stroke(); }
}
async function icon() {
  const sheet = async (name, S, draw) => { const cv = newCanvas(S, S), c = cv.getContext("2d"); draw(c, S); await save(`icon/${name}.png`, cv); };
  await sheet("icon", 512, (c, S) => { c.beginPath(); c.roundRect(0, 0, S, S, S * 0.21); c.clip(); deepSea(c, S); mascot(c, S / 2, S / 2, S * 0.50); });
  await sheet("android_back", 432, deepSea); await sheet("android_front", 432, (c, S) => mascot(c, S / 2, S / 2, S * 0.39));
  await sheet("android_mono", 432, (c, S) => { // Android lo tiñe entero: silueta blanca con la cara recortada
    const unit = S * 0.39, X = u => S / 2 + u * unit, Y = v => S / 2 + (v - 0.25) * unit; mascot(c, S / 2, S / 2, unit, false);
    c.globalCompositeOperation = "source-in"; c.fillStyle = "#fff"; c.fillRect(0, 0, S, S); c.globalCompositeOperation = "destination-out";
    for (const side of [-1, 1]) { c.beginPath(); c.ellipse(X(side * 0.16), Y(0.04), 0.055 * unit, 0.09 * unit, 0, 0, TAU); c.fill(); }
    c.lineWidth = 0.035 * unit; c.lineCap = "round"; c.beginPath(); c.moveTo(X(-0.055), Y(0.123)); c.quadraticCurveTo(X(0), Y(0.20), X(0.055), Y(0.123)); c.stroke(); });
  await sheet("splash", 640, (c, S) => mascot(c, S / 2, S / 2, S * 0.42));
}

const WORK = { grains, cover, tags, creatures, hills, bar, icon }, only = new URLSearchParams(location.search).get("only");
(async () => { const spent = {}; try { for (const [name, fn] of Object.entries(WORK)) if (!only || only.split(",").includes(name)) { const t = performance.now(); await fn(); spent[name] = Math.round(performance.now() - t); } await send("fin", JSON.stringify(spent)); } catch (e) { await send("fin", "ERROR " + e.stack); } })();
