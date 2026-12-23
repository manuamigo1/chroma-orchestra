"""Mide las huellas acústicas de cello, arpa, clarinete y celesta.

Uso: python tools/extract_instruments.py [--plot img.png]

Muestras: VSCO 2 Community Edition (CC0), https://github.com/sgossner/VSCO-2-CE. Las que
falten se descargan en tools/tmp_samples/<instrumento>/, fuera del repositorio. La
cabecera generada solo contiene constantes y respuestas de caja, nunca audio.

La biblioteca no tiene celesta: se mide su glockenspiel, también de barras de acero.
"""

import argparse
import urllib.parse
import urllib.request
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

import numpy as np
from scipy.optimize import least_squares

from extract_body_ir import (GRID, IR_LENGTH, SAMPLE_RATE, estimate_f0, harmonic_points, main_peaks,
                             minimum_phase_ir, power_spectrum, read_wav, response_db, smooth_curve,
                             stable_segment)

BASE_URL = "https://raw.githubusercontent.com/sgossner/VSCO-2-CE/master/"
HARP_NOTES = {"F2": 41, "A2": 45, "C3": 48, "E3": 52, "G3": 55, "B3": 59, "D4": 62, "F4": 65,
              "A4": 69, "C5": 72, "E5": 76, "G5": 79}
CLARINET_NOTES = ["D2", "F2", "A#2", "D3", "F3", "A#3", "D4", "F4", "A#4", "D5"]
SOURCES = {
    "cello": [f"Strings/Cello Section/susvib/susvib_{n}_v3_1.wav"
              for n in ("C1", "E1", "G1", "B1", "D2", "F2", "A2", "C3", "E3", "G3")],
    "harp": [f"Strings/Harp/KSHarp_{n}_mf.wav" for n in HARP_NOTES],
    "clarinet": [f"Woodwinds/Clarinet/susLong/DCClar_susLong_{n}_{v}_rr1_sum.wav"
                 for n in CLARINET_NOTES for v in ("v1", "v3")],
    # Alrededor del registro del ostinato (Sol#5 a Re6)
    "glock": [f"Percussion/Glock/glock_medium_{n}.wav" for n in ("G4", "C5", "G5", "C6")],
}


def ensure_samples(root):
    missing = [(url, root / name / url.rsplit("/", 1)[1]) for name, urls in SOURCES.items()
               for url in urls if not (root / name / url.rsplit("/", 1)[1]).exists()]

    def fetch(item):
        url, path = item
        path.parent.mkdir(parents=True, exist_ok=True)
        data = urllib.request.urlopen(BASE_URL + urllib.parse.quote(url), timeout=60).read()
        if data[:4] != b"RIFF":
            raise ValueError(f"{url}: no es un WAV")
        path.write_bytes(data)

    if missing:
        print(f"Descargando {len(missing)} muestras...")
        with ThreadPoolExecutor(6) as pool:
            list(pool.map(fetch, missing))


def paths(root, name):
    return [root / name / url.rsplit("/", 1)[1] for url in SOURCES[name]]


def db(x):
    return 20.0 * np.log10(np.maximum(x, 1e-12))


# --- Curvas de caja ----------------------------------------------------------------

def align(notes, high):
    """Como extract_body_ir.combine(), con el límite superior como parámetro."""
    offsets = np.zeros(len(notes))
    log_f = np.concatenate([np.log2(n[:, 0]) for n in notes])
    for _ in range(25):
        level = np.concatenate([n[:, 1] + o for n, o in zip(notes, offsets)])
        curve = smooth_curve(log_f, level)
        for i, note in enumerate(notes):
            inside = note[:, 0] < high
            offsets[i] = np.median(np.interp(np.log2(note[inside, 0]), GRID, curve) - note[inside, 1])
        offsets -= offsets.mean()
    residual = level - np.interp(log_f, GRID, curve)
    return curve, offsets, np.sqrt(np.mean(residual**2))


def shape_ends(curve, low, high, air):
    """Bajo la resonancia de aire limita la caída a 24 dB/oct (el resto es el filtro de
    graves de la grabación) y fuera de la zona medida cae 12 dB/oct."""
    curve = curve.copy()
    below = GRID < np.log2(air)
    slope = 24.0 * (np.log2(air) - GRID[below])
    curve[below] = np.maximum(curve[below], np.interp(np.log2(air), GRID, curve) - slope)
    lo, hi = np.log2(low), np.log2(high)
    outside = np.maximum(lo - GRID, 0.0) + np.maximum(GRID - hi, 0.0)
    return np.interp(np.clip(GRID, lo, hi), GRID, curve) - 12.0 * outside


def widen(curve, octaves, hz):
    """Suaviza la curva a `octaves`, o a `hz` en graves si es más: una IR de 512 muestras
    no distingue detalles más finos y, si se le piden, los convierte en huecos falsos."""
    sigma = np.maximum(octaves, np.log2(1.0 + hz / 2.0**GRID))[:, None] / 2.355
    weight = np.exp(-0.5 * ((GRID[:, None] - GRID[None, :]) / sigma) ** 2)
    return (weight * curve).sum(1) / weight.sum(1)


def fit_error(actual, target, low, high):
    zone = (GRID > np.log2(low)) & (GRID < np.log2(high))
    return np.std((actual - target)[zone])


def bell_db(freqs, hz, q, gain_db):
    """Campana analógica: la misma que hace el SVF del motor en graves."""
    a = 10.0 ** (gain_db / 40.0)
    s = 1j * freqs / hz
    return db(np.abs((s * s + s * a / q + 1.0) / (s * s + s / (a * q) + 1.0)))


# --- Cello ---------------------------------------------------------------------------

def measure_cello(root):
    notes, f0s = [], []
    for path in paths(root, "cello"):
        x, rate = read_wav(path)
        freqs, power = power_spectrum(stable_segment(x, rate), rate)
        f0s.append(estimate_f0(freqs, power, 55.0, 480.0))
        notes.append(harmonic_points(freqs, power, f0s[-1]))
    curve, _, spread = align(notes, 7000.0)
    target = shape_ends(curve, 60.0, 7000.0, 100.0)

    # A0 y B1: dos campanas sobre una recta, ajustadas a los puntos de 60 a 290 Hz. Sin el
    # tope de 15 dB, A0 degenera en un filtro de graves y deja de describir un modo.
    freqs = 2.0**GRID
    zone = (freqs > 60.0) & (freqs < 290.0)

    def model(p):
        line = p[6] + p[7] * (GRID[zone] - np.log2(140.0))
        return line + bell_db(freqs[zone], p[0], p[1], p[2]) + bell_db(freqs[zone], p[3], p[4], p[5])

    fit = least_squares(lambda p: model(p) - target[zone],
                        [100.0, 3.0, 8.0, 196.0, 6.0, 10.0, 50.0, 10.0],
                        bounds=([80, 1.0, 1.0, 165, 1.5, 1.0, 0, -10],
                                [125, 8.0, 15.0, 230, 14.0, 15.0, 90, 40]), loss="soft_l1")
    modes = [tuple(fit.x[0:3]), tuple(fit.x[3:6])]
    bells = sum(bell_db(freqs, *mode) for mode in modes)
    ir = minimum_phase_ir(target - bells)
    whole = response_db(ir) + bells
    alone = fit_error(response_db(minimum_phase_ir(target)), target, 60.0, 250.0)
    print(f"Cello: f0 {min(f0s):.1f}-{max(f0s):.1f} Hz, dispersión {spread:.1f} dB")
    print("  modos: " + ", ".join(f"{n} {hz:.1f} Hz, Q {q:.1f}, {g:+.1f} dB"
                                  for n, (hz, q, g) in zip(("A0", "B1"), modes)))
    print(f"  60-250 Hz frente a la curva: {fit_error(whole, target, 60.0, 250.0):.1f} dB RMS "
          f"(solo FIR: {alone:.1f}); 250-7000 Hz: {fit_error(whole, target, 250.0, 7000.0):.1f} dB")
    return {"modes": modes, "ir": ir, "peaks": main_peaks(whole), "target": target, "response": whole}


# --- Arpa ------------------------------------------------------------------------------

def track(x, rate, start, freqs, window, hop, count):
    """Amplitud de cada frecuencia en ventanas sucesivas: matriz (ventana, frecuencia)."""
    count = min(count, (len(x) - start - window) // hop + 1)
    index = start + hop * np.arange(count)[:, None] + np.arange(window)
    w = np.hanning(window)
    kernel = np.exp(-2j * np.pi * np.outer(np.arange(window) / rate, freqs)) * w[:, None]
    power = sum(np.abs(x[:, c][index] @ kernel) ** 2 for c in range(x.shape[1])) / x.shape[1]
    return np.sqrt(power) * 2.0 / w.sum()


def onset(x, rate):
    hop = rate // 500
    level = np.sqrt((x[: len(x) // hop * hop].reshape(-1, hop, x.shape[1]) ** 2).mean((1, 2)))
    return int(np.argmax(level > 0.1 * level.max())) * hop


def spectrum(x, rate, size=1 << 18):
    window = np.hanning(len(x))[:, None]
    power = (np.abs(np.fft.rfft(x * window, size, axis=0)) ** 2).mean(1)
    return np.fft.rfftfreq(size, 1.0 / rate), np.sqrt(power) * 2.0 / window.sum()


def peak_near(freqs, amplitude, hz, width):
    band = np.flatnonzero(np.abs(freqs - hz) < width)
    return freqs[band[np.argmax(amplitude[band])]]


def decays(level, floor, hop_s, drop):
    """Recta en dB desde el máximo hasta caer `drop` dB o llegar al ruido: (dB en t=0, 1/s)."""
    first = int(np.argmax(level[:6]))
    limit = max(level[first] - drop, floor + 6.0)
    below = np.flatnonzero(level[first:] < limit)
    last = first + (below[0] if len(below) else len(level) - first)
    if last - first < 4:
        return None
    slope, start = np.polyfit(np.arange(first, last) * hop_s, level[first:last], 1)
    return (start, -slope / 8.686) if slope < -0.5 else None


def measure_harp(root):
    notes = []
    for path, midi in zip(paths(root, "harp"), HARP_NOTES.values()):
        x, rate = read_wav(path)
        start = onset(x, rate)
        nominal = 440.0 * 2.0 ** ((midi - 69) / 12.0)
        freqs, amplitude = spectrum(x[start + rate // 20: start + rate // 20 + rate], rate)
        f0 = peak_near(freqs, amplitude, nominal, 0.03 * nominal)
        ks = np.arange(1, int(min(40, 9000.0 / f0)) + 1)
        partials = np.array([peak_near(freqs, amplitude, k * f0, max(6.0, 0.007 * k * f0)) for k in ks])
        window = int(max(0.060, 4.0 / f0) * rate)
        hop = window // 4
        both = db(track(x, rate, start, np.concatenate([partials, (ks + 0.5) * f0]), window, hop,
                        3 * rate // hop))
        rows = []
        for i, k in enumerate(ks):
            fit = decays(both[:, i], np.median(both[:, len(ks) + i]), hop / rate, 25.0)
            if fit:
                rows.append((k, partials[i], *fit))
        notes.append((f0, np.array(rows)))

    # Amortiguamiento: alfa(f, f0) = base + por_hz * f0 + f0/2 * ln(1 + B f^2 / f0). El último
    # término es exactamente la pérdida por vuelta de un paso bajo de un polo en el lazo.
    f0 = np.concatenate([np.full(len(r), f) for f, r in notes])
    f, alpha = np.concatenate([r[:, 1] for _, r in notes]), np.concatenate([r[:, 3] for _, r in notes])

    def damping(p):
        return p[0] + p[1] * f0 + 0.5 * f0 * np.log1p(p[2] * 1e-6 * f * f / f0)

    fit = least_squares(lambda p: np.log(damping(p) / alpha), [0.4, 0.003, 4.0],
                        bounds=([0.05, 0.0, 0.1], [3.0, 0.02, 50.0]), loss="soft_l1", f_scale=0.3)
    base, per_hz, loss = fit.x[0], fit.x[1], fit.x[2] * 1e-6
    print(f"Arpa: alfa = {base:.2f} + {per_hz:.5f} f0 + f0/2 ln(1 + {loss:.2e} f^2/f0), "
          f"desvío mediano x{np.exp(np.median(np.abs(np.log(damping(fit.x) / alpha)))):.2f}")

    # Tabla armónica: amplitud inicial entre sin(pi k beta) / k, la fuerza de una cuerda
    # pulsada en beta. Cada nota tiene su beta; se busca la que mejor encaja con la curva.
    betas = np.full(len(notes), 0.45)
    grid = np.arange(0.20, 0.501, 0.005)

    def body(rows, beta):
        k = rows[:, 0]
        comb = np.maximum(np.abs(np.sin(np.pi * k * beta)), 0.12)
        return np.stack([rows[:, 1], rows[:, 2] + db(k) - db(comb)], 1)

    for _ in range(8):
        points = [body(r, b) for (_, r), b in zip(notes, betas)]
        curve, offsets, spread = align(points, 5000.0)
        for i, (_, rows) in enumerate(notes):
            errors = []
            for beta in grid:
                trial = body(rows, beta)
                e = trial[:, 1] - np.interp(np.log2(trial[:, 0]), GRID, curve)
                errors.append(np.mean(np.abs(e - np.median(e))))
            betas[i] = grid[int(np.argmin(errors))]
    # Cada cuerda se aparta tanto de la media que promediar en dB daría una caja más oscura
    # que cualquiera de las notas: se promedia la energía.
    log_f = np.concatenate([np.log2(p[:, 0]) for p in points])
    level = np.concatenate([p[:, 1] + o for p, o in zip(points, offsets)])
    curve = 10.0 * np.log10(smooth_curve(log_f, 10.0 ** (level / 10.0)))
    # Por lo mismo, los picos estrechos son azar de cada nota.
    target = widen(shape_ends(curve, 85.0, 5000.0, 110.0), 0.25, 70.0)
    ir = minimum_phase_ir(target)
    actual = response_db(ir)
    print(f"  pulsación mediana {np.median(betas):.2f} de la cuerda; dispersión {spread:.1f} dB; "
          f"FIR frente a la curva: {fit_error(actual, target, 150.0, 5000.0):.1f} dB RMS")
    return {"base": base, "per_hz": per_hz, "loss": loss, "beta": float(np.median(betas)), "ir": ir,
            "peaks": main_peaks(actual), "target": target, "response": actual}


# --- Clarinete ---------------------------------------------------------------------------

def measure_clarinet(root):
    """Fuente: impares 1/k. Los pares pasan por un paso alto de 2 polos en h * f0 (bajo
    para el clarino, alto para el chalumeau) y todo por la caña (1 polo) y el corte de la
    red de agujeros (2 polos)."""
    notes = []
    noise_bands = []
    edges = np.geomspace(400.0, 14000.0, 19)
    for path in paths(root, "clarinet"):
        x, rate = read_wav(path)
        freqs, power = power_spectrum(stable_segment(x, rate), rate)
        f0 = estimate_f0(freqs, power, 130.0, 1300.0)
        ks = np.arange(1, int(9000.0 / f0) + 1)
        level = np.array([power[np.abs(freqs - k * f0) < max(8.0, 0.012 * k * f0)].sum() for k in ks])
        gaps = np.abs((freqs / f0 + 0.5) % 1.0 - 0.5) > 0.3  # Lejos de cualquier armónico
        bins = max(1, int(16.0 / (freqs[1] - freqs[0])))
        floor = np.array([np.median(power[gaps & (np.abs(freqs - k * f0) < f0)]) * bins for k in ks])
        keep = level > 6.0 * floor
        notes.append((f0, "_v3_" in path.name, ks[keep], 10.0 * np.log10(level[keep] / level.max())))
        # Soplo: densidad entre armónicos por tercios de octava, relativa al total.
        band = [np.median(power[gaps & (freqs >= a) & (freqs < b)]) * (b - a) / (freqs[1] - freqs[0])
                if (gaps & (freqs >= a) & (freqs < b)).any() else np.nan
                for a, b in zip(edges[:-1], edges[1:])]
        noise_bands.append(np.array(band) / power.sum())

    f0 = np.array([n[0] for n in notes])
    midi = 69.0 + 12.0 * np.log2(f0 / 440.0)

    def shape(p, i):
        f, k = notes[i][0], notes[i][2]
        reed = p[1] * p[2] if notes[i][1] else p[1]
        blend = np.clip((midi[i] - 65.0) / 6.0, 0.0, 1.0)  # Chalumeau hasta Fa4, clarino desde Si4
        corner = np.exp((1.0 - blend) * np.log(p[3]) + blend * np.log(p[4]))
        ratio = (k / corner) ** 2
        even = db(ratio / np.sqrt(1.0 + ratio**2)) * (k % 2 == 0)
        hz = k * f
        return (-db(k) + even - 10.0 * np.log10(1.0 + (hz / reed) ** 2)
                - 10.0 * np.log10(1.0 + (hz / p[0]) ** 4))

    def errors(p):
        out = []
        for i, note in enumerate(notes):
            e = note[3] - shape(p, i)
            out.append(e - np.median(e))
        return np.concatenate(out)

    fit = least_squares(errors, [3000.0, 700.0, 3.0, 6.0, 1.8], loss="soft_l1", f_scale=4.0,
                        bounds=([1000, 150, 1.0, 2.0, 0.3], [6000, 4000, 40.0, 14.0, 4.0]),
                        x_scale=[1000, 300, 2, 3, 1])
    cutoff, reed_soft, reed_ratio, low_corner, high_corner = fit.x

    def odd_even(low, high):
        values = []
        for (f, _, k, level), m in zip(notes, midi):
            if low <= m <= high:
                p = 10.0 ** (level / 10.0)
                first = k <= 7
                values.append(10.0 * np.log10(p[first & (k % 2 == 1)].sum() / p[first & (k % 2 == 0)].sum()))
        return float(np.mean(values))

    noise = 10.0 * np.log10(np.nanmedian(np.array(noise_bands), axis=0))
    centres = np.sqrt(edges[:-1] * edges[1:])
    weight = 10.0 ** (noise / 10.0)
    log_centre = np.sum(weight * np.log2(centres)) / weight.sum()
    width = np.sqrt(np.sum(weight * (np.log2(centres) - log_centre) ** 2) / weight.sum())
    result = {
        "cutoff": cutoff, "reed_soft": reed_soft, "reed_hard": reed_soft * reed_ratio,
        "low_corner": low_corner, "high_corner": high_corner,
        "low_ratio": odd_even(48, 65), "high_ratio": odd_even(71, 90),
        "noise_hz": 2.0**log_centre, "noise_octaves": 2.355 * width,
        "noise_db": 10.0 * np.log10(weight.sum()), "notes": notes,
    }
    print(f"Clarinete: impares/pares (k <= 7) {result['low_ratio']:+.1f} dB en chalumeau y "
          f"{result['high_ratio']:+.1f} dB en clarino; residuo mediano "
          f"{np.median(np.abs(errors(fit.x))):.1f} dB")
    print(f"  corte de agujeros {cutoff:.0f} Hz; caña {reed_soft:.0f} Hz (piano) a "
          f"{result['reed_hard']:.0f} Hz (forte); pares desde {low_corner:.1f} f0 / {high_corner:.1f} f0")
    print(f"  soplo: centro {result['noise_hz']:.0f} Hz, {result['noise_octaves']:.1f} octavas, "
          f"{result['noise_db']:.0f} dB")
    return result


# --- Celesta (glockenspiel) -----------------------------------------------------------------

def measure_celesta(root):
    partials, strikes = [], []
    for path in paths(root, "glock"):
        x, rate = read_wav(path)
        start = max(0, int(np.argmax(np.abs(x).max(1) > 0.1 * np.abs(x).max())) - 40)
        freqs, amplitude = spectrum(x[start: start + rate // 5], rate)
        found = []
        audible = (freqs > 500.0) & (freqs < 16000.0)
        remaining = np.where(audible, amplitude, 0.0)
        for _ in range(12):
            hz = freqs[int(np.argmax(remaining))]
            found.append(hz)
            remaining[np.abs(freqs - hz) < 120.0] = 0.0
        found = np.array(sorted(found))
        level = db(track(x, rate, start, found, rate // 50, rate // 200, 300))
        rows = []
        for i, hz in enumerate(found):
            fit = decays(level[:, i], -110.0, 0.005, 30.0)
            if fit:
                rows.append((hz, *fit))
        # La fundamental es el primer parcial fuerte: nombre del archivo + una octava.
        rows = np.array(rows)
        f0 = rows[np.flatnonzero(rows[:, 1] > rows[:, 1].max() - 20.0)[0], 0]
        base = rows[rows[:, 0] == f0][0]
        partials += [(hz / f0, a - base[1], alpha, path.name) for hz, a, alpha in rows if hz >= f0]

        # Macillo: lo que queda lejos de los modos en los primeros milisegundos.
        size, hop = 256, 32
        index = start - 128 + hop * np.arange(60)[:, None] + np.arange(size)
        frames = np.abs(np.fft.rfft(x[:, 0][np.maximum(index, 0)] * np.hanning(size), axis=1)) ** 2
        bins = np.fft.rfftfreq(size, 1.0 / rate)
        clear = (bins > 300.0) & (np.abs(bins[:, None] - rows[None, :, 0]).min(1) > 350.0)
        energy = frames[:, clear].sum(1)
        top = int(np.argmax(energy))
        fading = np.flatnonzero(energy[top:] < 0.01 * energy[top])
        duration = (fading[0] if len(fading) else len(energy) - top) * hop / rate
        weight, log_f = frames[top, clear], np.log2(bins[clear])
        centre = np.sum(weight * log_f) / weight.sum()
        spread = np.sqrt(np.sum(weight * (log_f - centre) ** 2) / weight.sum())
        level_ratio = np.sqrt(energy[top] / frames[top].sum())
        strikes.append((duration, 2.0**centre, 2.355 * spread, level_ratio))

    # Modos: agrupa razones parecidas entre notas y se queda con los más fuertes.
    partials.sort()
    groups = [[partials[0]]]
    for p in partials[1:]:
        if p[0] / np.exp(np.mean(np.log([q[0] for q in groups[-1]]))) < 1.07:
            groups[-1].append(p)
        else:
            groups.append([p])
    modes = []
    for group in groups:
        names = {p[3] for p in group}
        if len(names) < 2:
            continue
        # Una nota puede dar dos picos vecinos (modo desdoblado): cuenta el más fuerte.
        best = [max((p for p in group if p[3] == n), key=lambda p: p[1]) for n in names]
        modes.append((float(np.median([p[0] for p in best])), float(np.mean([p[1] for p in best])),
                      float(np.median([p[2] for p in best])), len(names)))
    fundamental = modes[0]
    modes = [fundamental] + sorted(sorted(modes[1:], key=lambda m: -m[1])[:5])
    strike = np.median(np.array(strikes), axis=0)
    print("Celesta (glock): " + "; ".join(f"x{r:.3f} {a:+.1f} dB, T60 {6.908 / d:.2f} s ({n} notas)"
                                          for r, a, d, n in modes))
    print(f"  macillo: {1000 * strike[0]:.1f} ms, centro {strike[1]:.0f} Hz, {strike[2]:.1f} octavas, "
          f"{db(strike[3]):.0f} dB respecto al golpe")
    return {"modes": modes, "strike": strike}


# --- Salida -----------------------------------------------------------------------------------

def array_text(values):
    rows = [", ".join(f"{v:.8e}f" for v in values[i: i + 5]) for i in range(0, len(values), 5)]
    return (",\n    ").join(rows)


def peaks_text(peaks):
    strongest = sorted(sorted(peaks, key=lambda p: -p[1])[:8])
    return ", ".join(f"{hz:.0f} Hz ({level:+.0f})" for hz, level in strongest)


def write_header(path, cello, harp, clarinet, celesta):
    low_modes = ",\n    ".join(f"{{{hz:.1f}f, {q:.2f}f, {g:.2f}f}}" for hz, q, g in cello["modes"])
    modes = ",\n    ".join(f"{{{r:.4f}f, {10 ** (a / 20):.4f}f, {6.908 / d:.3f}f}}"
                           for r, a, d, _ in celesta["modes"])
    strike = celesta["strike"]
    path.write_text(f"""#pragma once

// Generado por tools/extract_instruments.py. No editar a mano.
//
// Constantes medidas sobre VSCO 2 Community Edition (CC0). No contiene audio: solo
// respuestas de caja de fase mínima y parámetros físicos. Son medidas: lo que se ajustó de
// oído está en cada voz y, para los modos graves del cello, en engine.cpp.

namespace chroma {{

inline constexpr int kInstrumentIRLength = {IR_LENGTH};
inline constexpr double kInstrumentIRSampleRate = {SAMPLE_RATE}.0;

// --- Cello ("Cello Section/susvib", Do2 a Sol4) ---
// 512 muestras no resuelven los graves: A0 (aire) y B1 (cuerpo) van en dos campanas en
// serie, y la IR lleva solo el resto de la curva. Suma de cuadrados = 1.
// Picos del conjunto en dB: {peaks_text(cello["peaks"])}
struct BodyMode {{
    float hz;
    float q;
    float gain_db;
}};
inline constexpr BodyMode kCelloLowModes[2] = {{
    {low_modes}}};
inline constexpr float kCelloBodyIR[kInstrumentIRLength] = {{
    {array_text(cello["ir"])}}};

// --- Arpa ("Harp", Fa2 a Sol5) ---
// Amortiguamiento de la cuerda, en 1/s:
//   alfa(f) = kHarpDecayBase + kHarpDecayPerHz f0 + f0/2 ln(1 + kHarpDecayLoss f^2 / f0)
inline constexpr float kHarpDecayBase = {harp["base"]:.4f}f;
inline constexpr float kHarpDecayPerHz = {harp["per_hz"]:.6f}f;
inline constexpr float kHarpDecayLoss = {harp["loss"]:.4e}f;
inline constexpr float kHarpPluckPosition = {harp["beta"]:.3f}f; // Fracción de la cuerda, mediana
// Tabla armónica. Picos en dB: {peaks_text(harp["peaks"])}
inline constexpr float kHarpBodyIR[kInstrumentIRLength] = {{
    {array_text(harp["ir"])}}};

// --- Clarinete ("Clarinet/susLong", Re3 a Re6, piano y forte) ---
// Impares frente a pares hasta el armónico 7: {clarinet["low_ratio"]:+.1f} dB en el chalumeau
// y {clarinet["high_ratio"]:+.1f} dB en el clarino. Los pares crecen 12 dB/oct hasta alcanzar a los
// impares en el armónico indicado.
inline constexpr float kClarinetEvenCornerLow = {clarinet["low_corner"]:.2f}f;  // Hasta Fa4
inline constexpr float kClarinetEvenCornerHigh = {clarinet["high_corner"]:.2f}f; // Desde Si4
inline constexpr float kClarinetToneHoleHz = {clarinet["cutoff"]:.0f}.0f; // 2 polos
inline constexpr float kClarinetReedSoftHz = {clarinet["reed_soft"]:.0f}.0f; // 1 polo, piano
inline constexpr float kClarinetReedHardHz = {clarinet["reed_hard"]:.0f}.0f; // 1 polo, forte
inline constexpr float kClarinetBreathHz = {clarinet["noise_hz"]:.0f}.0f;
inline constexpr float kClarinetBreathOctaves = {clarinet["noise_octaves"]:.2f}f;
inline constexpr float kClarinetBreathDb = {clarinet["noise_db"]:.1f}f; // Respecto a la nota

// --- Celesta ("Glock": la biblioteca no tiene celesta) ---
struct BarMode {{
    float ratio;     // Respecto a la fundamental
    float amplitude; // Inicial
    float t60_s;
}};
inline constexpr BarMode kCelestaModes[{len(celesta["modes"])}] = {{
    {modes}}};
inline constexpr float kCelestaStrikeSeconds = {strike[0]:.4f}f; // Hasta -20 dB
inline constexpr float kCelestaStrikeHz = {strike[1]:.0f}.0f;
inline constexpr float kCelestaStrikeOctaves = {strike[2]:.2f}f;
inline constexpr float kCelestaStrikeLevel = {strike[3]:.3f}f; // Amplitud respecto al golpe completo

}} // namespace chroma
""", encoding="utf-8", newline="\n")


def plot(path, cello, harp):
    import matplotlib
    matplotlib.use("Agg")
    import matplotlib.pyplot as plt
    fig, axes = plt.subplots(2, 1, figsize=(11, 9))
    for ax, name, data in zip(axes, ("cello", "arpa"), (cello, harp)):
        zone = (GRID > np.log2(200.0)) & (GRID < np.log2(5000.0))
        shift = np.mean((data["target"] - data["response"])[zone])
        ax.semilogx(2.0**GRID, data["target"], "k", label=f"{name}: curva medida")
        ax.semilogx(2.0**GRID, data["response"] + shift, "r", label="modelo (IR y modos)")
        ax.set_xlim(50, 16000)
        ax.grid(alpha=0.3, which="both")
        ax.legend()
    fig.tight_layout()
    fig.savefig(path, dpi=65)


def main():
    root = Path(__file__).resolve().parent
    parser = argparse.ArgumentParser(description="Mide cello, arpa, clarinete y celesta")
    parser.add_argument("--samples", type=Path, default=root / "tmp_samples")
    parser.add_argument("--header", type=Path,
                        default=root.parent / "dsp_core" / "include" / "instrument_profiles.h")
    parser.add_argument("--plot", type=Path)
    args = parser.parse_args()

    ensure_samples(args.samples)
    cello, harp = measure_cello(args.samples), measure_harp(args.samples)
    clarinet, celesta = measure_clarinet(args.samples), measure_celesta(args.samples)
    write_header(args.header, cello, harp, clarinet, celesta)
    print(f"Escrito {args.header}")
    if args.plot:
        plot(args.plot, cello, harp)


if __name__ == "__main__":
    main()
