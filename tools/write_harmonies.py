"""Escribe las armonías propias de la app, godot/harmonies/*.chroma-scene: tres por bioma, en A A B B.

    python tools/write_harmonies.py            las escribe
    python tools/write_harmonies.py --check    además, las prueba en el motor (dsp_test en Release)

Son de este proyecto y se pueden redistribuir. No salen de ningún pack: las importadas siguen fuera del repositorio
(tools/import_progressions.py) y, si las hay, sustituyen a estas.
Un acorde es <fundamental><tipo>[/<bajo>][:<beats>], de 4 beats si no se dice.
"""
import re
import subprocess
import sys
import tempfile
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

from import_progressions import ENGINE, GENRE_BPM

OUT = Path(__file__).resolve().parent.parent / "godot/harmonies"
NOTES = {"C": 0, "Db": 1, "D": 2, "Eb": 3, "E": 4, "F": 5, "F#": 6, "Gb": 6, "G": 7, "G#": 8, "Ab": 8, "A": 9,
         "Bb": 10, "B": 11}
KINDS = {"": (0, 4, 7), "m": (0, 3, 7), "6": (0, 4, 7, 9), "m6": (0, 3, 7, 9), "7": (0, 4, 7, 10),
         "maj7": (0, 4, 7, 11), "m7": (0, 3, 7, 10), "add9": (0, 2, 4, 7), "9": (0, 2, 4, 7, 10),
         "maj9": (0, 2, 4, 7, 11), "m9": (0, 2, 3, 7, 10), "7b9": (0, 1, 4, 7, 10),
         "sus4": (0, 5, 7), "7sus4": (0, 5, 7, 10), "dim7": (0, 3, 6, 9), "m7b5": (0, 3, 6, 10)}

HARMONIES = {
    "Ambient & Downtempo": [
        ("Niebla baja", "CMajor", "Cmaj9 Em7/B Fmaj9 Gsus4", "Am9 Fmaj7 Dm9 G7sus4"),
        ("Deshielo", "AMinor", "Am9 Fmaj9 Cmaj7/E G6", "Dm9 Am7/E Fmaj7 Em7"),
        ("Nube alta", "CMajor", "Fmaj9 Cadd9/E Dm9 Cmaj7", "Am7 Em7/G Fmaj7 G7sus4"),
    ],
    "Classical": [
        ("Paseo", "CMajor", "C G/B Am Em/G", "F C/E Dm7 G7"),
        ("Reloj de arena", "AMinor", "Am E/G# C/G F", "Dm Am/C F:2 Dm/F:2 E7"),
        ("Espiral", "CMajor", "C Am F:2 Dm:2 G", "Em Am D7/F# G7"),
    ],
    "Neo-Soul": [
        ("Medianoche", "CMajor", "Dm9 G9 Em7 A7b9", "Fmaj9 Em7:2 A7b9:2 Dm9 G7sus4"),
        ("Marea lenta", "AMinor", "Am9 D9 Fmaj9 E7b9", "Dm9 G9 Cmaj9 Bm7b5:2 E7:2"),
        ("Coral", "CMajor", "Fmaj9 E7b9 Am9 Gm9:2 C9:2", "Dm9 Em7 Fmaj7 G7sus4"),
    ],
    "Gospel": [
        ("Rescoldo", "CMajor", "C C7/E F F#dim7", "C/G A7 Dm7 G7sus4:2 G7:2"),
        ("Domingo", "CMajor", "F C/E Dm7 C:2 C7:2", "Fmaj7 Em7 Dm7 Am7:2 G:2"),
        ("Candela", "AMinor", "Am Em/G Fmaj7 E7", "Dm7 G7 C:2 C/E:2 F:2 E7:2"),
    ],
    "Folk": [
        ("Camino", "CMajor", "C F/C Am G", "F C/E Dm G"),
        ("Trigo", "CMajor", "C G/B F/A G", "Am Em F G"),
        ("Vereda", "AMinor", "Am G Fmaj7 Em", "C G/B Dm7 E"),
    ],
    "Jazz": [
        ("Tejado", "CMajor", "Dm9 G9 Cmaj9 A7b9", "Fmaj7 Bm7b5:2 E7b9:2 Am7 D9:2 G7:2"),
        ("Bigotes", "AMinor", "Bm7b5 E7b9 Am9 Am6", "Dm9 G9 Cmaj9 Fmaj7"),
        ("Farola", "CMajor", "Cmaj9 Am7 Dm9 G9", "Em7 Ebdim7 Dm7 G7b9"),
    ],
    "Pop & Future Pop": [
        ("Confeti", "CMajor", "Fadd9 G Am7 C/E", "Dm7 Am7 F Gsus4:2 G:2"),
        ("Azucar", "CMajor", "Cadd9 Em7 F Fm6", "Am7 G/B C:2 C/E:2 F"),
        ("Globo", "AMinor", "Am7 Fmaj7 Cadd9 G/B", "Dm7 Fmaj7 Am7 Gsus4"),
    ],
    "Techno & Melodic Techno": [
        ("Orbita", "AMinor", "Am9 Fmaj7 Dm9 Em7", "Fmaj9 G6 Am7 Cmaj7/G"),
        ("Satelite", "AMinor", "Am7 Em7/G Fmaj9 Dm7", "Cmaj7 G6/B Dm9 Em7"),
        ("Pulsar", "CMajor", "Fmaj9 Am9 Cmaj7/G Em7", "Dm9 Fmaj7 Am7 G6"),
    ],
}


def chord_line(symbol):
    symbol, _, beats = symbol.partition(":")
    symbol, _, bass = symbol.partition("/")
    root, kind = re.fullmatch(r"([A-G][b#]?)(.*)", symbol).groups()
    tones = " ".join(str((NOTES[root] + step) % 12) for step in KINDS[kind])
    return f"chord {beats or 4} {NOTES[root]} {NOTES[bass or root]} {tones}"


def scene_text(genre, title, mode, first, second):
    lines = ["chroma-scene 1", "# Armonia propia de Chroma Orchestra (tools/write_harmonies.py)",
             f"name {genre} - {title}", f"mode {mode}", f"bpm {GENRE_BPM[genre]}"]
    for section, symbols in (("A", first), ("B", second)):
        chords = symbols.split()
        beats = sum(int(chord.partition(":")[2] or 4) for chord in chords)
        if beats != 16:
            sys.exit(f"{title}, {section}: {beats} beats")
        lines += [f"section {section}", f"# {symbols}", *map(chord_line, chords)]
    return "\n".join([*lines, "form A A B B", ""])


def play(path):
    with tempfile.TemporaryDirectory() as folder:
        done = subprocess.run([str(ENGINE), str(Path(folder) / "x.wav"), "escena", str(path)], capture_output=True,
                              text=True, encoding="utf-8", errors="replace")
    bad = [line for line in done.stdout.splitlines() if "FALLO" in line or "No se puede" in line]
    return path.stem, done.returncode, bad, done.stdout


def main():
    OUT.mkdir(exist_ok=True)
    wanted = {}
    for genre, scenes in HARMONIES.items():
        for title, *rest in scenes:
            name = re.sub(r"[^a-z0-9]+", "_", f"{genre.split(' & ')[0]} {title}".lower())
            wanted[OUT / f"{name}.chroma-scene"] = scene_text(genre, title, *rest)
    for old in OUT.glob("*.chroma-scene"):
        if old not in wanted:
            old.unlink()
    for path, text in wanted.items():
        path.write_text(text, encoding="utf-8", newline="\n")
    print(f"{len(wanted)} armonías en {OUT}")
    if "--check" not in sys.argv:
        return 0
    with ThreadPoolExecutor(6) as pool:
        results = list(pool.map(play, sorted(wanted)))
    failed = [result for result in results if result[1]]
    for name, _, bad, log in failed:
        print(name, *(bad or log.splitlines()[-3:]), sep="\n  ")
    print(f"El motor toca {len(results) - len(failed)} de {len(results)}")
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
