"""Convierte progresiones de acordes MIDI en escenas de Chroma Orchestra.

Uso: python tools/import_progressions.py [--bpm 84] [--out carpeta] [--check] archivo.mid...
     python tools/import_progressions.py --library <carpeta del pack> [--genre Jazz] [--per-genre 8]

Con --library elige sola unas cuantas progresiones variadas de cada género de GENRE_BPM, mitad
mayores y mitad menores. Las que ya estén en la carpeta de escenas se conservan, cuentan para
el total y se reescriben. Repetirlo da siempre lo mismo. Cada elegida pasa por el motor
(dsp_test, si está compilado en Release): si no puede tocarla o satura, se cambia por otra.

Después empareja cada una con otra progresión de todo el pack, que será su sección B: del mismo
género, modo y duración, distinta, sin repetir acorde en las costuras y, si se puede, empezando
en otro grado. Suenan 16 compases: A A B B si la progresión tiene 4 y A B si tiene 8. El motor
comprueba también cada pareja y, si ninguna sirve, la progresión se queda como bucle.

Solo lee la tonalidad de origen (carpetas «01 - C Major - A Minor») y solo abre los archivos
que se le pasan. Escribe un .chroma-scene por progresión en
<Documentos>/Chroma Orchestra/scenes, nunca dentro de un repositorio Git: lo derivado de un
pack con licencia no se versiona ni se redistribuye. Con --check informa y no escribe nada.

De cada acorde guarda la fundamental, el bajo, las notas y la duración. El reparto entre los
instrumentos lo hace dsp_core (scene_arranger.cpp).
"""

import argparse
import ctypes
import os
import re
import subprocess
import sys
import tempfile
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

import mido

SOURCE_KEY_FOLDER = "01 - C Major - A Minor"
GRID = 0.5  # Beats: los acordes cambian en corcheas
MAX_CHORDS, MAX_TONES, MAX_BEATS = 16, 7, 64  # Los límites de arrange_scene() y make_chord()
MAX_FILE_BYTES = 1 << 20

# Los .mid no traen tempo. Los géneros de los biomas, con el suyo: los rápidos no pasan de 114
# para que el arpa y la celesta no se atropellen.
GENRE_BPM = {
    "Ambient & Downtempo": 60, "Classical": 72, "Neo-Soul": 78, "Gospel": 84,
    "Folk": 92, "Jazz": 100, "Pop & Future Pop": 108, "Techno & Melodic Techno": 114,
}
DEFAULT_BPM = 84
FORMS = {16: "A A B B", 32: "A B"}  # Por beats de cada sección; con otra duración no hay B
MIN_CONTRAST = 0.3  # Lo que se aparta la B de la A, según distance()
# Lo que cuesta enlazar dos acordes según lo que sube la fundamental: la quinta que cae es el
# enlace más natural, y el tritono, el más brusco. Sin moverse no hay enlace.
ROOT_MOTION = (1.0, 0.4, 0.25, 0.4, 0.4, 0.0, 0.9, 0.2, 0.35, 0.35, 0.3, 0.4)
PROGRESSIONS_FOLDER = "Chord Progressions"  # Al lado están los acordes sueltos
ENGINE = Path(__file__).resolve().parent.parent / "build/msvc2022/dsp_core/Release/dsp_test.exe"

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


def genre_of(path):
    parts = path.resolve().parts
    return parts[parts.index(SOURCE_KEY_FOLDER) - 1]


def is_minor(path):
    return "minor" in path.name.lower() or "minor prog" in path.parent.name.lower()


def convert(path, bpm=None):
    """(texto de la escena, resumen legible, avisos). Sin `bpm`, el tempo de su género."""
    if SOURCE_KEY_FOLDER not in path.resolve().parts:
        raise ImportProblem(f"no está en una carpeta «{SOURCE_KEY_FOLDER}»")
    notes, end = read_notes(path)
    chords, warnings = split_chords(notes, end)
    total = sum(beats for beats, _ in chords)
    if len(chords) > MAX_CHORDS:
        raise ImportProblem(f"{len(chords)} acordes: caben {MAX_CHORDS}")
    if total > MAX_BEATS:
        raise ImportProblem(f"{total / 4:g} compases: caben {MAX_BEATS // 4}")
    minor, genre = is_minor(path), genre_of(path)
    bpm = bpm or GENRE_BPM.get(genre, DEFAULT_BPM)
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
    words = re.findall(r"[a-z0-9]+", f"{genre_of(path)} {path.stem.split('(')[0]}".lower())
    return "-".join(words) + ".chroma-scene"


def beat_by_beat(text):
    """[(fundamental, {notas})] que suena en cada beat de una escena."""
    beats, now = {}, 0.0
    for line in text.splitlines():
        if line.startswith("chord "):
            length, root, _, *tones = line.split()[1:]
            for beat in range(int(-(-now // 1)), int(-(-(now + float(length)) // 1))):
                beats[beat] = (int(root), frozenset(map(int, tones)))
            now += float(length)
    return [beats[beat] for beat in range(int(now))]


def distance(first, second):
    """De 0 (el mismo bucle) a 1. Un bucle suena igual empiece en el compás que empiece."""
    long, short = sorted((first, second), key=len, reverse=True)

    def apart(a, b):
        return 0.5 * (a[0] != b[0]) + 0.5 * (1.0 - len(a[1] & b[1]) / len(a[1] | b[1]))

    return min(sum(apart(chord, short[(beat + shift) % len(short)]) for beat, chord in enumerate(long))
               for shift in range(0, len(short), 4)) / len(long)


def pick_varied(loops, chosen, count):
    """`count` nombres de `loops` ({nombre: beats}) que no se parezcan a los de `chosen` ni entre sí.

    De las más lejanas a lo ya elegido toma la más típica, para no quedarse solo con rarezas."""
    typical = {name: sum(distance(loop, other) for other in loops.values()) for name, loop in loops.items()}
    nearest = {name: min((distance(loop, other) for other in chosen), default=1.0) for name, loop in loops.items()}
    picked = []
    while len(picked) < count:
        furthest = max(nearest.values(), default=0.0)
        if furthest == 0.0:
            break  # Lo que queda es una copia de lo elegido
        best = min((name for name in sorted(loops) if nearest[name] >= 0.85 * furthest), key=typical.get)
        picked.append(best)
        nearest = {name: min(near, distance(loops[name], loops[best])) for name, near in nearest.items()}
    return picked


def choose_from_library(library, genre, per_genre, out, rejected=()):
    """Los archivos de un género que se importan: los que ya estaban y los nuevos."""
    folder = library / genre / SOURCE_KEY_FOLDER / PROGRESSIONS_FOLDER
    kept, fresh = {}, {False: {}, True: {}}  # Los nuevos, por modo menor
    for path in sorted(folder.rglob("*.mid")) if folder.is_dir() else ():
        if path in rejected:
            continue
        try:
            text, _, warnings = convert(path)
        except (ImportProblem, OSError):
            continue
        if (out / file_name(path)).exists():
            kept[path] = beat_by_beat(text)
        elif not warnings:  # Hay de sobra sin nada que ajustar
            fresh[is_minor(path)][path] = beat_by_beat(text)
    chosen = dict(kept)
    for minor, quota in ((False, per_genre - per_genre // 2), (True, per_genre // 2)):
        missing = min(quota - sum(is_minor(path) == minor for path in kept), per_genre - len(chosen))
        for path in pick_varied(fresh[minor], chosen.values(), missing):
            chosen[path] = fresh[minor][path]
    return list(chosen)


def read_chords(text):
    """[(beats, fundamental, bajo, {notas})] de una escena sin secciones."""
    chords = [line.split()[1:] for line in text.splitlines() if line.startswith("chord ")]
    return [(float(beats), int(root), int(bass), frozenset(map(int, tones))) for beats, root, bass, *tones in chords]


def same_chord(first, second):
    """El oído no nota un cambio: la misma fundamental, o las mismas notas con otro nombre."""
    return first[1] == second[1] or first[3] == second[3]


def link_cost(first, second):
    """De 0 a 1: lo brusco que es pasar de un acorde a otro, por fundamentales y por voces."""
    def steps(a, b):
        return min((a - b) % 12, (b - a) % 12)

    moved = sum(min(steps(tone, other) for other in first[3]) for tone in second[3]) / len(second[3])
    return 0.6 * ROOT_MOTION[(second[1] - first[1]) % 12] + 0.4 * min(1.0, moved / 2.0)


def pair_cost(a, b):
    """(empieza en el mismo grado, enlace) de la B para esa A, menos es mejor; None si no sirve."""
    first, second = read_chords(a), read_chords(b)
    if sum(chord[0] for chord in first) != sum(chord[0] for chord in second):
        return None
    if same_chord(first[-1], second[0]) or same_chord(second[-1], first[0]):
        return None
    if distance(beat_by_beat(a), beat_by_beat(b)) < MIN_CONTRAST:
        return None
    return first[0][1] == second[0][1], link_cost(first[-1], second[0]) + link_cost(second[-1], first[0])


def scene_text(path, partner=None, bpm=None):
    """La escena de `path`, con `partner` de sección B si la tiene."""
    text = convert(path, bpm)[0]
    if partner is None:
        return text
    form = FORMS[sum(chord[0] for chord in read_chords(text))]
    head, chords = text.split("\nchord ", 1)
    section_b = convert(partner, bpm)[0].split("\nchord ", 1)[1]
    return (f"{head}\nform {form}\nsection A\nchord {chords}"
            f"# {partner.stem.split('(')[0].strip()}\nsection B\nchord {section_b}")


def engine_plays(engine, path, partner=None, bpm=None):
    """Si el motor puede tocar la escena, sin saturar y dentro de sus voces."""
    with tempfile.TemporaryDirectory() as folder:
        scene, wav = Path(folder, "x.chroma-scene"), Path(folder, "x.wav")
        scene.write_text(scene_text(path, partner, bpm), encoding="utf-8", newline="\n")
        return subprocess.run([str(engine), str(wav), "escena", str(scene)], capture_output=True).returncode == 0


def check_all(engine, scenes, bpm=None):
    """Si el motor puede tocar cada una de `scenes`, [(A, B o None)]. Sin motor, todas valen."""
    if engine is None:
        return [True] * len(scenes)
    with ThreadPoolExecutor(min(6, os.cpu_count() or 1)) as pool:
        return list(pool.map(lambda scene: engine_plays(engine, *scene, bpm), scenes))


def choose_playable(library, genres, per_genre, out, engine, bpm=None):
    """({género: archivos}, los que el motor rechaza). Sin `engine` no se comprueba nada."""
    approved, rejected = set(), set()
    while True:
        chosen = {genre: choose_from_library(library, genre, per_genre, out, rejected) for genre in genres}
        unknown = [path for files in chosen.values() for path in files if path not in approved]
        if engine is None or not unknown:
            return chosen, sorted(rejected)
        for path, plays in zip(unknown, check_all(engine, [(path, None) for path in unknown], bpm)):
            (approved if plays else rejected).add(path)


def read_genre(library, genre):
    """{archivo: escena} de todas las progresiones del género que se leen sin ajustar nada."""
    loops = {}
    for path in sorted((library / genre / SOURCE_KEY_FOLDER / PROGRESSIONS_FOLDER).rglob("*.mid")):
        try:
            text, _, warnings = convert(path)
        except (ImportProblem, OSError):
            continue
        if not warnings:
            loops[path] = text
    return loops


def rank_partners(path, loops):
    """[(mismo grado, enlace, archivo)] de las que valen como sección B de `path`, de mejor a peor."""
    text = convert(path)[0]
    if sum(chord[0] for chord in read_chords(text)) not in FORMS:
        return []
    costs = ((pair_cost(text, loop), other) for other, loop in loops.items()
             if other != path and is_minor(other) == is_minor(path))
    return sorted((*cost, other) for cost, other in costs if cost is not None)


def pair_sections(library, chosen, engine, bpm=None):
    """{A: B} para las progresiones de `chosen`, {género: archivos}. Las que no están no tienen B.

    Dentro de un género procura no repetir ninguna. No depende del orden de los archivos, así
    que repetir la importación da las mismas parejas."""
    ranked, genres = {}, {}
    for genre, files in chosen.items():
        loops = read_genre(library, genre)
        for path in sorted(files):
            ranked[path], genres[path] = rank_partners(path, loops), genre
    pairs, taken = {}, {genre: set(files) for genre, files in chosen.items()}
    while True:
        trials = {}
        for path in sorted(ranked):
            if path in pairs or not ranked[path]:
                continue
            used = taken[genres[path]] | {trials[other] for other in trials if genres[other] == genres[path]}
            trials[path] = min(ranked[path], key=lambda option: (option[0], option[2] in used, *option[1:]))[2]
        if not trials:
            return pairs
        for (path, partner), plays in zip(trials.items(), check_all(engine, list(trials.items()), bpm)):
            if plays:
                pairs[path] = partner
                taken[genres[path]].add(partner)
            else:
                ranked[path] = [option for option in ranked[path] if option[2] != partner]


def main(arguments=None):
    for stream in (sys.stdout, sys.stderr):  # Al redirigir, Windows no usa UTF-8
        stream.reconfigure(encoding="utf-8", errors="replace")
    parser = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    parser.add_argument("files", nargs="*", type=Path)
    parser.add_argument("--library", type=Path, help="carpeta del pack, con una carpeta por género")
    parser.add_argument("--genre", action="append", choices=GENRE_BPM, help="con --library; se puede repetir")
    parser.add_argument("--per-genre", type=int, default=8, help="con --library (por defecto, 8)")
    parser.add_argument("--bpm", type=float, help=f"por defecto, el del género, o {DEFAULT_BPM}")
    parser.add_argument("--out", type=Path, help="por defecto, <Documentos>/Chroma Orchestra/scenes")
    parser.add_argument("--check", action="store_true", help="informa sin escribir")
    options = parser.parse_args(arguments)
    if bool(options.files) == bool(options.library):
        parser.error("indica archivos .mid o --library, y no las dos cosas")
    if options.per_genre < 1:
        parser.error("--per-genre debe ser al menos 1")
    if options.bpm is not None and not 20 <= options.bpm <= 300:
        parser.error("--bpm debe estar entre 20 y 300")

    out = options.out or documents_folder() / "Chroma Orchestra" / "scenes"
    repository = enclosing_repository(out)
    if repository and not options.check:
        print(f"ERROR: {out} está dentro del repositorio Git {repository}. No se escribe nada.", file=sys.stderr)
        return 2

    failures, files = 0, options.files
    library, pairs = {}, {}
    if options.library:
        engine = ENGINE if ENGINE.is_file() else None
        if engine is None:
            print("aviso: sin dsp_test compilado no se comprueba que el motor pueda tocarlas")
        library, rejected = choose_playable(options.library, options.genre or list(GENRE_BPM), options.per_genre, out, engine, options.bpm)
        for path in rejected:
            left = ", y sigue en la carpeta" if (out / file_name(path)).exists() else ""
            print(f"[ NO ] {file_name(path)}  el motor no la acepta{left}")
        pairs = pair_sections(options.library, library, engine, options.bpm)
    for genre, chosen in library.items():
        if len(chosen) < options.per_genre:
            failures += 1
            print(f"[FALLO] {genre}: {len(chosen)} progresiones de {options.per_genre}", file=sys.stderr)
        files = files + chosen
    converted = 0
    for path in files:
        try:
            _, summary, warnings = convert(path, options.bpm)
            text = scene_text(path, pairs.get(path), options.bpm)
            if path in pairs:
                summary += f"\n       B, {file_name(pairs[path])}  {convert(pairs[path])[1]}"
            elif options.library:
                warnings.append("ninguna pareja sirve de sección B: se queda como bucle")
            if not options.check:
                out.mkdir(parents=True, exist_ok=True)
                (out / file_name(path)).write_text(text, encoding="utf-8", newline="\n")
        except (ImportProblem, OSError) as error:
            failures += 1
            print(f"[FALLO] {path.name}: {error}", file=sys.stderr)
            continue
        converted += 1
        print(f"[ OK ] {file_name(path)}  {summary}")
        for warning in warnings:
            print(f"       aviso: {warning}")
    if options.library:
        print(f"{len(pairs)} con sección B")
    print(f"{converted} de {len(files)} convertidas" + ("" if options.check else f" en {out}"))
    return 1 if failures else 0


if __name__ == "__main__":
    sys.exit(main())
