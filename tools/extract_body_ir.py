"""Extrae la respuesta de caja de una viola a partir de notas sostenidas.

Uso: python tools/extract_body_ir.py [carpeta_wav] [cabecera_salida] [--plot img.png]

Muestras: VSCO 2 Community Edition (CC0), carpeta "Strings/Viola Section/susvib",
https://github.com/sgossner/VSCO-2-CE. No se guardan en el repositorio.

Los armónicos de cada nota muestrean la curva de la caja en k*f0. Tras deshacer la
caída 1/k de la cuerda frotada y alinear el nivel de las notas, todas describen
una misma curva que no depende de la nota tocada.
"""

import argparse
import re
import wave
from pathlib import Path

import numpy as np

SAMPLE_RATE = 48000
IR_LENGTH = 512
LOW_HZ, HIGH_HZ = 160.0, 7000.0  # Fuera de esta zona la curva cae suavemente
ROLLOFF_DB_PER_OCTAVE = 12.0
# Bajo la resonancia de aire una caja cae hasta ~24 dB/octava. Las muestras caen mucho
# más (la fundamental de Do3 queda ~39 dB abajo), lo que apunta a un filtro de graves
# de la grabación: copiarlo dejaría las notas graves sin fundamental.
AIR_RESONANCE_HZ = 270.0
MAX_LOW_SLOPE_DB_PER_OCTAVE = 24.0
SMOOTHING_OCTAVES = 1.0 / 12.0
GRID = np.arange(np.log2(60.0), np.log2(20000.0), 1.0 / 96.0)  # log2(Hz)

NOTE_NAMES = ["C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B"]


def read_wav(path):
    """Devuelve (muestras por canal en [-1, 1], frecuencia de muestreo)."""
    with wave.open(str(path)) as w:
        rate, channels, width = w.getframerate(), w.getnchannels(), w.getsampwidth()
        raw = np.frombuffer(w.readframes(w.getnframes()), np.uint8).reshape(-1, width)
    if width not in (2, 3, 4):
        raise ValueError(f"{path.name}: {8 * width} bits no soportados")
    padded = np.zeros((len(raw), 4), np.uint8)
    padded[:, 4 - width:] = raw  # Alinea el signo en el byte alto de un int32
    samples = padded.copy().view("<i4").reshape(-1, channels) / 2.0**31
    return samples, rate


def stable_segment(x, rate):
    """Parte sostenida: 1 s después del inicio y 0.75 s antes del final audible."""
    hop = rate // 20
    level = np.sqrt((x[: len(x) // hop * hop].reshape(-1, hop, x.shape[1]) ** 2).mean((1, 2)))
    loud = np.flatnonzero(level > 0.25 * np.median(level))  # -12 dB
    start, stop = loud[0] * hop + rate, (loud[-1] + 1) * hop - 3 * rate // 4
    if stop - start < 2 * rate:
        raise ValueError("segmento estable demasiado corto")
    return x[start:stop]


def power_spectrum(x, rate):
    """Welch, promediando la potencia de los canales (sumarlos crearía un peine)."""
    size = 1 << int(np.ceil(np.log2(0.35 * rate)))
    window = np.hanning(size)[:, None]
    frames = [
        (np.abs(np.fft.rfft(x[i: i + size] * window, axis=0)) ** 2).mean(1)
        for i in range(0, len(x) - size + 1, size // 2)
    ]
    return np.fft.rfftfreq(size, 1.0 / rate), np.mean(frames, axis=0)


def estimate_f0(freqs, power, low=100.0, high=800.0):
    """Primer máximo fuerte de la autocorrelación, afinado con los armónicos 1-6."""
    rate = 2.0 * freqs[-1]
    acf = np.fft.irfft(power)
    lags = np.arange(int(rate / high), int(rate / low))
    values = acf[lags]
    peaks = [i for i in range(1, len(lags) - 1) if values[i] >= max(values[i - 1], values[i + 1])]
    best = max(values[i] for i in peaks)
    coarse = rate / lags[next(i for i in peaks if values[i] > 0.85 * best)]
    candidates = coarse * 2.0 ** (np.arange(-60, 61) / 1200.0)
    score = [sum(np.log(np.interp(k * f, freqs, power)) for k in range(1, 7)) for f in candidates]
    return candidates[int(np.argmax(score))]


def harmonic_points(freqs, power, f0):
    """Pares (Hz, dB) de la caja: amplitud de cada armónico por k (deshace 1/k)."""
    points = []
    for k in range(1, int(1.3 * HIGH_HZ / f0) + 1):
        centre = k * f0
        # El vibrato ensancha cada armónico en proporción a su frecuencia.
        half = min(max(8.0, centre * (2.0 ** (45.0 / 1200.0) - 1.0)), 0.5 * f0)
        band = np.abs(freqs - centre) <= half
        energy = power[band].sum()
        if half < 0.35 * f0:  # Hay hueco entre armónicos: resta ahí el ruido de fondo
            gap = np.abs(np.abs(freqs - centre) - 0.5 * f0) < 0.1 * f0
            floor = np.median(power[gap]) * band.sum()
            if energy < 2.0 * floor:
                continue
            energy -= floor
        points.append((centre, 10.0 * np.log10(energy) + 20.0 * np.log10(k)))
    return np.array(points)


def smooth_curve(log_f, level):
    """Media gaussiana de ~1/12 de octava; se ensancha donde faltan armónicos."""
    distance = np.abs(GRID[:, None] - log_f[None, :])
    third_nearest = np.sort(distance, axis=1)[:, 2]
    sigma = np.maximum(SMOOTHING_OCTAVES / 2.355, 0.5 * third_nearest)[:, None]
    weight = np.exp(-0.5 * (distance / sigma) ** 2)
    return (weight * level).sum(1) / weight.sum(1)


def combine(notes):
    """Alinea el nivel de las notas (dinámica distinta) y devuelve la curva común."""
    offsets = np.zeros(len(notes))
    for _ in range(50):
        log_f = np.concatenate([np.log2(n[:, 0]) for n in notes])
        level = np.concatenate([n[:, 1] + o for n, o in zip(notes, offsets)])
        curve = smooth_curve(log_f, level)
        for i, note in enumerate(notes):
            inside = note[:, 0] < HIGH_HZ
            offsets[i] = np.median(np.interp(np.log2(note[inside, 0]), GRID, curve) - note[inside, 1])
        offsets -= offsets.mean()
    residual = level - np.interp(log_f, GRID, curve)
    return curve, offsets, np.sqrt(np.mean(residual**2))


def taper(curve):
    """Limita la caída bajo la resonancia de aire y suaviza los extremos de la curva."""
    air = np.log2(AIR_RESONANCE_HZ)
    below = GRID < air
    limit = np.interp(air, GRID, curve) - MAX_LOW_SLOPE_DB_PER_OCTAVE * (air - GRID[below])
    curve = curve.copy()
    curve[below] = np.maximum(curve[below], limit)
    low, high = np.log2(LOW_HZ), np.log2(HIGH_HZ)
    inside = np.interp(np.clip(GRID, low, high), GRID, curve)
    outside = np.maximum(low - GRID, 0.0) + np.maximum(GRID - high, 0.0)
    return inside - ROLLOFF_DB_PER_OCTAVE * outside


def minimum_phase_ir(curve):
    """Cepstrum real plegado -> fase mínima, recorte con fundido final y RMS unidad."""
    size = 1 << 16
    freqs = np.fft.rfftfreq(size, 1.0 / SAMPLE_RATE)
    db = np.interp(np.log2(np.maximum(freqs, 1.0)), GRID, curve)
    below = freqs < 2.0 ** GRID[0]
    db[below] = curve[0] - ROLLOFF_DB_PER_OCTAVE * (GRID[0] - np.log2(np.maximum(freqs[below], 5.0)))
    cepstrum = np.fft.irfft(db * np.log(10.0) / 20.0)
    fold = np.zeros(size)
    fold[0] = fold[size // 2] = 1.0
    fold[1: size // 2] = 2.0
    ir = np.fft.irfft(np.exp(np.fft.rfft(cepstrum * fold)))[:IR_LENGTH]
    # Solo se funde el final: en fase mínima la energía está al principio.
    fade = IR_LENGTH // 4
    ir[-fade:] *= 0.5 + 0.5 * np.cos(np.pi * (np.arange(fade) + 1) / fade)
    return ir / np.sqrt(np.sum(ir**2))


def response_db(ir):
    size = 1 << 16
    return np.interp(2.0**GRID, np.fft.rfftfreq(size, 1.0 / SAMPLE_RATE),
                     20.0 * np.log10(np.abs(np.fft.rfft(ir, size)) + 1e-12))


def main_peaks(db):
    """Máximos que sobresalen al menos 1.5 dB de los valles vecinos."""
    found = []
    for i in range(1, len(db) - 1):
        if not (db[i] > db[i - 1] and db[i] >= db[i + 1] and LOW_HZ * 0.9 < 2.0 ** GRID[i] < HIGH_HZ):
            continue
        higher_left = np.flatnonzero(db[:i] > db[i])
        higher_right = np.flatnonzero(db[i:] > db[i])
        left = db[(higher_left[-1] if len(higher_left) else 0): i].min()
        right = db[i: (i + higher_right[0] if len(higher_right) else len(db))].min()
        if db[i] - max(left, right) >= 1.5:
            found.append((2.0 ** GRID[i], db[i]))
    return found


def write_header(path, ir, peaks, note_names):
    rows = [", ".join(f"{v:.8e}f" for v in ir[i: i + 5]) for i in range(0, len(ir), 5)]
    peak_text = "\n".join(f"//   {hz:5.0f} Hz  {db:+5.1f} dB" for hz, db in peaks)
    path.write_text(f"""#pragma once

// Generado por tools/extract_body_ir.py. No editar a mano.
//
// Respuesta de caja de viola: fase mínima, {len(ir)} muestras a {SAMPLE_RATE} Hz, suma de
// cuadrados = 1. Derivada de VSCO 2 Community Edition (CC0), "Viola Section/susvib",
// notas {', '.join(note_names)}. Es una sección con vibrato: incluye algo de sala.
//
// Picos principales de la respuesta final:
{peak_text}

namespace chroma {{

inline constexpr int kViolaBodyIRLength = {len(ir)};
inline constexpr double kViolaBodyIRSampleRate = {SAMPLE_RATE}.0;

inline constexpr float kViolaBodyIR[{len(ir)}] = {{
    {(","+chr(10)+"    ").join(rows)}}};

}} // namespace chroma
""", encoding="utf-8", newline="\n")


def plot(path, notes, offsets, names, target, ir):
    import matplotlib
    matplotlib.use("Agg")
    import matplotlib.pyplot as plt
    fig, (a, b) = plt.subplots(2, 1, figsize=(11, 8))
    for note, offset, name in zip(notes, offsets, names):
        a.semilogx(note[:, 0], note[:, 1] + offset, ".", ms=4, label=name)
    a.semilogx(2.0**GRID, target, "k", lw=1.2, label="curva")
    actual = response_db(ir)
    mid = (GRID > np.log2(LOW_HZ)) & (GRID < np.log2(HIGH_HZ))
    a.semilogx(2.0**GRID, actual + np.mean((target - actual)[mid]), "r", lw=1, label="FIR 512")
    a.set_xlim(80, 16000)
    a.legend(ncol=5, fontsize=7)
    a.grid(alpha=0.3, which="both")
    b.plot(np.arange(len(ir)) / SAMPLE_RATE * 1000, ir, lw=0.8)
    b.set_xlabel("ms")
    fig.tight_layout()
    fig.savefig(path, dpi=80)


def main():
    root = Path(__file__).resolve().parent
    parser = argparse.ArgumentParser(description="Extrae la IR de caja de la viola")
    parser.add_argument("samples", nargs="?", type=Path, default=root / "tmp_samples")
    parser.add_argument("header", nargs="?", type=Path,
                        default=root.parent / "dsp_core" / "include" / "viola_body_ir.h")
    parser.add_argument("--plot", type=Path)
    args = parser.parse_args()

    paths = sorted(args.samples.glob("*.wav"))
    if len(paths) < 6:
        raise SystemExit(f"Se necesitan al menos 6 notas en {args.samples}; hay {len(paths)}")

    measured = []
    for path in paths:
        x, rate = read_wav(path)
        freqs, power = power_spectrum(stable_segment(x, rate), rate)
        f0 = estimate_f0(freqs, power)
        midi = 69.0 + 12.0 * np.log2(f0 / 440.0)
        name = f"{NOTE_NAMES[round(midi) % 12]}{round(midi) // 12 - 1}"
        label = re.search(r"_([A-G]#?)-?\d_", path.name)
        if label and label.group(1) != name[:-1]:
            raise SystemExit(f"{path.name}: f0 = {f0:.1f} Hz ({name}) no coincide con el nombre")
        points = harmonic_points(freqs, power, f0)
        print(f"{path.name}: f0 {f0:7.2f} Hz = {name} {100 * (midi - round(midi)):+.0f} cents, "
              f"{len(points)} armónicos")
        measured.append((f0, name, points))
    measured.sort(key=lambda m: m[0])
    names, notes = [m[1] for m in measured], [m[2] for m in measured]

    curve, offsets, residual = combine(notes)
    target = taper(curve)
    ir = minimum_phase_ir(target)
    actual = response_db(ir)
    mid = (GRID > np.log2(LOW_HZ)) & (GRID < np.log2(HIGH_HZ))
    error = (actual - target)[mid]
    peaks = main_peaks(actual)

    print(f"Dispersión entre notas: {residual:.1f} dB RMS; ajustes de nivel "
          + ", ".join(f"{o:+.1f}" for o in offsets))
    print(f"FIR de {IR_LENGTH} frente a la curva: {np.std(error):.1f} dB RMS, "
          f"máx. {np.abs(error - error.mean()).max():.1f} dB")
    print("Picos: " + ", ".join(f"{hz:.0f} Hz ({db:+.1f} dB)" for hz, db in peaks))
    write_header(args.header, ir, peaks, names)
    print(f"Escrito {args.header}")
    if args.plot:
        plot(args.plot, notes, offsets, names, target, ir)


if __name__ == "__main__":
    main()
