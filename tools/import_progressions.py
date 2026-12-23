"""Convierte progresiones de acordes MIDI en escenas de Chroma Orchestra.

Uso: python tools/import_progressions.py [--bpm 84] [--out carpeta] [--check] archivo.mid...

Solo lee la tonalidad de origen (carpetas «01 - C Major - A Minor») y solo abre los archivos
que se le pasan. Escribe un .chroma-scene por progresión en
<Documentos>/Chroma Orchestra/scenes, nunca dentro de un repositorio Git: lo derivado de un
pack con licencia no se versiona ni se redistribuye. Con --check informa y no escribe nada.

De cada acorde guarda la fundamental, el bajo, las notas y la duración. El reparto entre los
instrumentos lo hace dsp_core (scene_arranger.cpp).
"""

import argparse
import ctypes
import re
import sys
from pathlib import Path

import mido

SOURCE_KEY_FOLDER = "01 - C Major - A Minor"
GRID = 0.5  # Beats: los acordes cambian en corcheas
MAX_CHORDS, MAX_TONES, MAX_BEATS = 16, 7, 64  # Los límites de arrange_scene() y make_chord()
MAX_FILE_BYTES = 1 << 20

DEGREES = {"i": 0, "ii": 1, "iii": 2, "iv": 3, "v": 4, "vi": 5, "vii": 6}
MAJOR_ROOTS = (0, 2, 4, 5, 7, 9, 11)
MINOR_ROOTS = (9, 11, 0, 2, 4, 5, 7)
NUMERAL = re.compile(r"([b#]?)(vii|vi|iv|v|iii|ii|i)", re.IGNORECASE)
NOTE_NAMES = ("C", "Db", "D", "Eb", "E", "F", "Gb", "G", "Ab", "A", "Bb", "B")


class ImportProblem(Exception):
    """El archivo no se puede convertir sin perder algo. El mensaje dice qué."""


def documents_folder():
    """La carpeta real de documentos: puede estar traducida, movida o en OneDrive."""
    if sys.platform != "win32":
        return Path.home() / "Documents"

    class Guid(ctypes.Structure):
        _fields_ = [("a", ctypes.c_uint32), ("b", ctypes.c_uint16), ("c", ctypes.c_uint16),
                    ("d", ctypes.c_ubyte * 8)]

    # FOLDERID_Documents, la misma que consulta OS.get_system_dir() de Godot
    folder_id = Guid(0xFDD39AD0, 0x238F, 0x46AF,
                     (ctypes.c_ubyte * 8)(0xAD, 0xB4, 0x6C, 0x85, 0x48, 0x03, 0x69, 0xC7))
    get_path = ctypes.windll.shell32.SHGetKnownFolderPath
    get_path.argtypes = [ctypes.POINTER(Guid), ctypes.c_uint32, ctypes.c_void_p,
                         ctypes.POINTER(ctypes.c_void_p)]
    get_path.restype = ctypes.c_long
    free = ctypes.windll.ole32.CoTaskMemFree
    free.argtypes = [ctypes.c_void_p]
    buffer = ctypes.c_void_p()
    try:
        result = get_path(ctypes.byref(folder_id), 0, None, ctypes.byref(buffer))
        if result != 0:
            raise OSError(f"Windows no da la carpeta de documentos (0x{result & 0xFFFFFFFF:08x})")
        return Path(ctypes.wstring_at(buffer.value))
    finally:
        free(buffer)


def enclosing_repository(folder):
    """El repositorio Git que contiene la carpeta, exista ya o no, o None."""
    resolved = Path(folder).resolve()  # Sigue enlaces y uniones
    for candidate in (resolved, *resolved.parents):
        if (candidate / ".git").exists():  # Carpeta, o archivo en worktrees y submódulos
            return candidate
        if (candidate / "HEAD").is_file() and (candidate / "objects").is_dir():
            return candidate  # Repositorio sin copia de trabajo
    return None


def read_notes(path):
    """[(inicio, fin, nota)] en beats, y dónde acaba el archivo."""
    if path.stat().st_size > MAX_FILE_BYTES:
        raise ImportProblem("el archivo es demasiado grande para ser una progresión")
    try:
        midi = mido.MidiFile(path)
    except (OSError, EOFError, ValueError, IndexError, KeyError) as error:
        raise ImportProblem(f"no se puede leer: {error}") from error
    if midi.type == 2 or midi.ticks_per_beat <= 0:
        raise ImportProblem("formato MIDI no compatible")
    notes, end = [], 0.0
    for track in midi.tracks:
        ticks, held = 0, {}
        for message in track:
            ticks += message.time
            beat = ticks / midi.ticks_per_beat
            if message.type == "time_signature" and (message.numerator, message.denominator) != (4, 4):
                raise ImportProblem(f"compás de {message.numerator}/{message.denominator}: solo 4/4")
            if message.type not in ("note_on", "note_off"):
                continue
            key = (message.channel, message.note)
            if key in held:
                notes.append((held.pop(key), beat, message.note))
            if message.type == "note_on" and message.velocity > 0:
                held[key] = beat
        if held:
            raise ImportProblem("hay notas que no terminan")
        end = max(end, ticks / midi.ticks_per_beat)
    if not notes:
        raise ImportProblem("no tiene notas")
    return notes, end


def snap(beat):
    return round(beat / GRID) * GRID


def split_chords(notes, end):
    """[(beats, [notas MIDI])] y los avisos. Une los acordes repetidos."""
    warnings = []
    if any(abs(snap(start) - start) > 0.1 for start, _, _ in notes):
        warnings.append("ataques fuera de la corchea: se ajustan")
    notes = [(snap(start), max(snap(stop), snap(start) + GRID), note) for start, stop, note in notes]
    first = min(start for start, _, _ in notes)
    if first > 0:
        warnings.append(f"empieza en el beat {first:g}: el primer acorde se adelanta")
        notes = [(0.0 if start == first else start, stop, note) for start, stop, note in notes]
    starts = sorted({start for start, _, _ in notes})
    last = max(snap(end), max(stop for _, stop, _ in notes))
    chords = []
    for start, stop in zip(starts, starts[1:] + [4.0 * -(-last // 4.0)]):  # Compases enteros
        # Lo que ataca aquí, más lo que viene de antes y dura al menos medio tramo.
        chord = sorted({note for a, b, note in notes
                        if a == start or (a < start and min(b, stop) - start >= 0.5 * (stop - start))})
        if chords and chords[-1][1] == chord:
            chords[-1][0] += stop - start
        else:
            chords.append([stop - start, chord])
    return chords, warnings


def named_roots(path, minor, count):
    """Fundamentales según el nombre, si dice tantos acordes como hay (o una vuelta que se repite)."""
    inside = re.search(r"\((.+)\)\.midi?$", path.name, re.IGNORECASE)
    roots = []
    for token in inside[1].split("-") if inside else []:
        numeral = NUMERAL.match(token)
        if not numeral:
            return [None] * count
        shift = {"b": -1, "#": 1, "": 0}[numeral[1]]
        roots.append(((MINOR_ROOTS if minor else MAJOR_ROOTS)[DEGREES[numeral[2].lower()]] + shift) % 12)
    if not roots or count % len(roots):
        return [None] * count
    return roots * (count // len(roots))


def find_root(notes, hint=None):
    """La fundamental: la del nombre si encaja con las notas; si no, la que mejor las explica."""
    tones, bass = {n % 12 for n in notes}, min(notes) % 12

    def score(root):
        intervals = {(tone - root) % 12 for tone in tones}
        third = bool(intervals & {3, 4})
        value = 3.0 * (7 in intervals) + 2.0 * third + 1.0 * bool(intervals & {10, 11}) + 1.5 * (root == bass)
        value += 0.75 * (not third and 5 in intervals)  # Sus4
        value -= 1.0 * (1 in intervals) + 0.5 * (8 in intervals)
        return value + (2.5 if root == hint else 0.0)

    return max(sorted(tones), key=score)


def convert(path, bpm):
    """(texto de la escena, resumen legible, avisos)."""
    if SOURCE_KEY_FOLDER not in path.resolve().parts:
        raise ImportProblem(f"no está en una carpeta «{SOURCE_KEY_FOLDER}»")
    notes, end = read_notes(path)
    chords, warnings = split_chords(notes, end)
    total = sum(beats for beats, _ in chords)
    if len(chords) > MAX_CHORDS:
        raise ImportProblem(f"{len(chords)} acordes: caben {MAX_CHORDS}")
    if total > MAX_BEATS:
        raise ImportProblem(f"{total / 4:g} compases: caben {MAX_BEATS // 4}")
    minor = "minor" in path.name.lower() or "minor prog" in path.parent.name.lower()
    genre = path.resolve().parts[path.resolve().parts.index(SOURCE_KEY_FOLDER) - 1]
    lines = ["chroma-scene 1", "# Derivado de un pack con licencia: no versionar ni redistribuir",
             f"name {genre} - {path.stem.split('(')[0].strip()}", f"mode {'AMinor' if minor else 'CMajor'}",
             f"bpm {bpm:g}"]
    summary = []
    for (beats, chord), hint in zip(chords, named_roots(path, minor, len(chords))):
        root, bass = find_root(chord, hint), min(chord) % 12
        tones = sorted({n % 12 for n in chord}, key=lambda tone: (tone - root) % 12)
        if len(tones) > MAX_TONES:
            raise ImportProblem(f"un acorde de {len(tones)} notas distintas: caben {MAX_TONES}")
        if hint is not None and hint != root:
            warnings.append(f"el nombre dice {NOTE_NAMES[hint]} y las notas, {NOTE_NAMES[root]}")
        lines.append(f"chord {beats:g} {root} {bass} " + " ".join(map(str, tones)))
        slash = "" if bass == root else f"/{NOTE_NAMES[bass]}"
        summary.append(f"{NOTE_NAMES[root]}{slash}:{len(tones)}n x{beats:g}")
    return "\n".join(lines) + "\n", " ".join(summary), warnings


def file_name(path):
    genre = path.resolve().parts[path.resolve().parts.index(SOURCE_KEY_FOLDER) - 1]
    words = re.findall(r"[a-z0-9]+", f"{genre} {path.stem.split('(')[0]}".lower())
    return "-".join(words) + ".chroma-scene"


def main(arguments=None):
    for stream in (sys.stdout, sys.stderr):  # Al redirigir, Windows no usa UTF-8
        stream.reconfigure(encoding="utf-8", errors="replace")
    parser = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    parser.add_argument("files", nargs="+", type=Path)
    parser.add_argument("--bpm", type=float, default=84.0, help="los .mid no traen tempo")
    parser.add_argument("--out", type=Path, help="por defecto, <Documentos>/Chroma Orchestra/scenes")
    parser.add_argument("--check", action="store_true", help="informa sin escribir")
    options = parser.parse_args(arguments)
    if not 20 <= options.bpm <= 300:
        parser.error("--bpm debe estar entre 20 y 300")

    out = options.out or documents_folder() / "Chroma Orchestra" / "scenes"
    repository = enclosing_repository(out)
    if repository and not options.check:
        print(f"ERROR: {out} está dentro del repositorio Git {repository}. No se escribe nada.", file=sys.stderr)
        return 2

    failures = 0
    for path in options.files:
        try:
            text, summary, warnings = convert(path, options.bpm)
            if not options.check:
                out.mkdir(parents=True, exist_ok=True)
                (out / file_name(path)).write_text(text, encoding="utf-8", newline="\n")
        except (ImportProblem, OSError) as error:
            failures += 1
            print(f"[FALLO] {path.name}: {error}", file=sys.stderr)
            continue
        print(f"[ OK ] {file_name(path)}  {summary}")
        for warning in warnings:
            print(f"       aviso: {warning}")
    print(f"{len(options.files) - failures} de {len(options.files)} convertidas" + ("" if options.check else f" en {out}"))
    return 1 if failures else 0


if __name__ == "__main__":
    sys.exit(main())
