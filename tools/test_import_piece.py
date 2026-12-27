"""Tests de import_piece.py con una obra inventada.

Uso: python tools/test_import_piece.py
"""

import contextlib
import io
import tempfile
import unittest
from pathlib import Path

import mido

import import_piece as importer

TICKS = 480


def track_of(notes, controls=(), meta=()):
    """`notes`: [(beat, beats, midi, velocidad)]; `controls`: [(beat, volumen)]; `meta`: [(beat, mensaje)]"""
    events = [(beat, 0, message) for beat, message in meta]
    events += [(beat, 1, mido.Message("control_change", control=7, value=value)) for beat, value in controls]
    for beat, beats, midi, velocity in notes:
        events += [(beat, 3, mido.Message("note_on", note=midi, velocity=velocity)), (beat + beats, 2, mido.Message("note_off", note=midi))]
    track, now = mido.MidiTrack(), 0
    for beat, _, message in sorted(events, key=lambda event: event[:2]):
        ticks = round(beat * TICKS)
        track.append(message.copy(time=ticks - now))
        now = ticks
    return track


def chords(first, bars, notes=(45, 52, 57), velocity=60):
    return [(first + 0.5 * i, 0.5, midi, velocity) for i in range(8 * bars) for midi in notes]


class PieceTest(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.root = Path(folder.name)

    def convert(self, melody, accompaniment, controls=(), meta=(), **options):
        midi = mido.MidiFile(ticks_per_beat=TICKS)
        midi.tracks += [track_of([], meta=meta), track_of(melody, controls), track_of(accompaniment)]
        path = self.root / "obra.mid"
        midi.save(path)
        return importer.convert(path, 1, 2, **options)

    def fails(self, words, *arguments, **options):
        with self.assertRaises(importer.ImportProblem) as problem:
            self.convert(*arguments, **options)
        self.assertIn(words, str(problem.exception))

    def test_every_note_stays(self):
        melody = [(0, 1, 69, 100), (1, 0.5, 70, 100), (1.5, 0.0625, 73, 100), (1.5625, 2.4375, 72, 100)]  # Cromáticas y un mordente
        piece = self.convert(melody, chords(0, 1))
        heard = [(float(n.beat), float(n.beats), n.midi) for n in piece.sections[0].parts["clarinet"]]
        self.assertEqual(heard, [note[:3] for note in melody])
        self.assertTrue(any("2 notas ajenas" in line and "Sib4 en 1," in line and "Do#5 en 1.5" in line for line in piece.report), piece.report)

    def test_voices(self):
        parts = self.convert([(0, 4, 69, 90)], chords(0, 1, (45, 52, 57, 60))).sections[0].parts
        self.assertEqual({note.midi for note in parts["cello"]}, {45})
        self.assertEqual({note.midi for note in parts["viola"]}, {52, 57, 60})
        self.assertEqual(importer.most_together(parts["viola"]), 3)
        parts = self.convert([(0, 4, 69, 90)], chords(0, 1, (40, 47, 52))).sections[0].parts
        self.assertEqual({note.midi for note in parts["cello"]}, {40, 47})  # La viola no baja hasta ahí

    def test_low_octaves(self):
        piece = self.convert([(0, 4, 69, 90)], chords(0, 1, (28, 40, 52)))
        self.assertEqual({note.midi for note in piece.sections[0].parts["cello"]}, {40})
        self.assertTrue(any("sin Mi1" in line for line in piece.report))
        self.fails("no la alcanza", [(0, 4, 69, 90)], chords(0, 1, (28, 47, 53)))
        self.fails("no cabe en clarinet", [(0, 4, 96, 90)], chords(0, 1))

    def test_dynamics(self):
        piece = self.convert([(0, 2, 69, 127), (2, 2, 71, 127)], chords(0, 1), controls=[(0, 64), (2, 100)])
        self.assertEqual([note.velocity for note in piece.sections[0].parts["clarinet"]], [64, 100])

    def sustained(self, melody, accompaniment, **options):
        piece = self.convert(melody, accompaniment, sustained=True, **options)
        return piece, [{name: [(float(n.beat), float(n.beats), n.midi) for n in section.parts[name]] for name in ("cello", "viola")} for section in piece.sections]

    def test_sustain(self):
        # Am, Am con Sol en medio y otra vez Am en el compás siguiente: solo se mueve una voz, y el arco se renueva en el compás.
        eighths = [(0.5 * i, 0.5, midi, 60) for i in range(16) for midi in (45, 55 if 4 <= i < 8 else 57, 60)]
        melody = [(0, 4, 69, 90), (4, 4, 71, 90)]
        plain, (piece, (parts,)) = self.convert(melody, eighths), self.sustained(melody, eighths)
        self.assertEqual(parts["cello"], [(0, 4, 45), (4, 4, 45)])
        self.assertEqual(parts["viola"], [(0, 2, 57), (0, 4, 60), (2, 2, 55), (4, 4, 57), (4, 4, 60)])
        self.assertEqual(piece.sections[0].parts["clarinet"], plain.sections[0].parts["clarinet"])
        self.assertEqual(piece.sections[0].chords, plain.sections[0].chords)
        # Nada cruza de una sección a otra.
        _, sections = self.sustained(melody, eighths, bars=[1, 1])
        self.assertEqual([section["cello"] for section in sections], [[(0, 4, 45)], [(0, 4, 45)]])

    def test_sustain_rests(self):
        # Un bajo a solo y detrás su acorde; un silencio, que se respeta, y un acorde que ya era largo.
        song = [(0, 0.5, 45, 60)] + [(0.5 * i, 0.5, midi, 60) for i in (1, 2, 3) for midi in (52, 57)] + [(4, 3, midi, 60) for midi in (45, 52, 57)]
        _, (parts,) = self.sustained([(0, 8, 69, 90)], song)
        self.assertEqual(parts["cello"], [(0, 2, 45), (4, 3, 45)])
        self.assertEqual(parts["viola"], [(0.5, 1.5, 52), (0.5, 1.5, 57), (4, 3, 52), (4, 3, 57)])

    def test_sustain_octaves(self):
        # Cinco notas: la viola se queda en tres voces y pierde la octava doblada de arriba. El bajo doblado se queda.
        piece, (parts,) = self.sustained([(0, 4, 76, 90)], chords(0, 1, (35, 47, 57, 60, 66, 69)))
        self.assertEqual(parts, {"cello": [(0, 4, 35), (0, 4, 47)], "viola": [(0, 4, 57), (0, 4, 60), (0, 4, 66)]})
        self.assertTrue(any("sin La4 en el beat 0" in line for line in piece.report), piece.report)

    def test_sustain_dynamics(self):
        # La cuerda crece de compás en compás, siempre por debajo de la melodía y con un techo; los acordes largos bajan menos.
        song = chords(0, 1, velocity=40) + chords(4, 1, velocity=50) + chords(8, 1, velocity=110) + [(12, 4, midi, 60) for midi in (45, 52, 57)]
        piece, _ = self.sustained([(0, 16, 69, 60)], song)
        for name in ("cello", "viola"):
            self.assertEqual(sorted({(float(n.beat), n.velocity) for n in piece.sections[0].parts[name]}), [(0, 22), (4, 27), (8, 32), (12, 39)])

    def test_upbeat(self):
        # Una negra antes del compás 1: queda al final de un compás propio, y el acorde de detrás lo cubre.
        piece = self.convert([(0, 1, 64, 90), (1, 4, 69, 90)], chords(1, 1))
        section = piece.sections[0]
        self.assertEqual([float(note.beat) for note in section.parts["clarinet"]], [3, 4])
        self.assertEqual([(float(c.beat), float(c.beats)) for c in section.chords], [(0, 8)])

    def test_chords(self):
        accompaniment = []
        for i, notes in enumerate([(45, 52, 60), (43, 52, 60), (47, 53, 56, 62)]):  # Am, Am7/G sin la fundamental y un disminuido
            accompaniment += [(2 * i, 2, midi, 60) for midi in notes]
        accompaniment += [(6, 0.5, 40, 60), (6.5, 1.5, 56, 60), (6.5, 1.5, 59, 60), (6.5, 1.5, 62, 60)]  # Bajo y, detrás, su acorde
        found = self.convert([(0, 8, 76, 90)], accompaniment).sections[0].chords
        self.assertEqual([(float(c.beats), c.root, c.bass) for c in found], [(2, 9, 9), (2, 0, 7), (2, 11, 11), (2, 4, 4)])
        self.assertEqual(found[3].tones, [4, 8, 11, 2])

    def test_header(self):
        tempo = lambda bpm: mido.MetaMessage("set_tempo", tempo=mido.bpm2tempo(bpm))
        meter = lambda a, b: mido.MetaMessage("time_signature", numerator=a, denominator=b)
        song = [(0, 8, 69, 90)], chords(0, 2)
        piece = self.convert(*song, meta=[(0, meter(2, 2)), (0, tempo(48)), (7, tempo(30))])
        self.assertEqual((piece.tempo, piece.meter), (48, (2, 2)))
        self.assertTrue(any("cambia 1 veces de tempo" in line for line in piece.report))
        self.assertEqual(self.convert(*song, tempo=61.5).tempo, 61.5)
        self.fails("compás de 3/4", *song, meta=[(0, meter(3, 4))])
        self.fails("a mitad", *song, meta=[(0, meter(4, 4)), (4, meter(2, 2))])

    def test_sections(self):
        song = [(0, 4, 69, 90), (4, 4, 71, 90)], chords(0, 2)
        first, second = self.convert(*song, bars=[1, 1]).sections
        self.assertEqual([float(note.beat) for note in second.parts["clarinet"]], [0])
        self.assertEqual(sum(chord.beats for chord in first.chords), 4)
        self.fails("son 2 compases", *song, bars=[1, 2])
        self.fails("caben 16", [(0, 68, 69, 90)], chords(0, 17))
        self.fails("caben 256", [(4 * i, 4, 69, 90) for i in range(16)],
                   [(0.25 * i, 0.25, midi, 60) for i in range(256) for midi in (45, 52, 57)])

    def test_file(self):
        midi = mido.MidiFile(ticks_per_beat=TICKS)
        midi.tracks += [track_of([]), track_of([(0, 1 / 3, 69, 90), (4, 4, 71, 90)]), track_of(chords(0, 2))]
        midi.save(self.root / "obra.mid")
        out = self.root / "nueva" / "obra.chroma-piece"
        arguments = [str(self.root / "obra.mid"), "--out", str(out), "--name", "Obra", "--key", "A:min", "--melody", "1", "--accompaniment", "2"]
        with contextlib.redirect_stdout(io.StringIO()):
            self.assertEqual(importer.main(arguments + ["--sections", "1,1", "--source", "inventada"]), 0)
        lines = out.read_text(encoding="utf-8").splitlines()
        self.assertEqual(lines[:2], ["chroma-piece 1", "# inventada"])
        for line in ("mode AMinor", "key 9 11 0 2 4 5 7", "tempo 120", "meter 4 4", "form A B", "section B", "note clarinet 0 0.333333 69 90", "chord 4 9 9 9 4"):
            self.assertIn(line, lines)
        self.assertFalse(any(line.startswith("play") for line in lines))
        with contextlib.redirect_stdout(io.StringIO()):
            self.assertEqual(importer.main(arguments + ["--sections", "1,1", "--play", "A:harp:1:2.5", "--play", "B:celesta:0:4"]), 0)
        with_cues = out.read_text(encoding="utf-8").splitlines()
        first, second = with_cues[:with_cues.index("section B")], with_cues[with_cues.index("section B"):]
        self.assertIn("play harp 1 2.5", first)
        self.assertIn("play celesta 0 4", second)
        self.assertEqual([line for line in with_cues if not line.startswith("play") and "inventada" not in line], [line for line in lines if "inventada" not in line])
        for wrong in ("A:harp:3:2", "C:harp:0:1", "A:viola:0:1", "A:harp:0", "A:harp:0:x"):
            with contextlib.redirect_stderr(io.StringIO()):
                self.assertEqual(importer.main(arguments + ["--sections", "1,1", "--play", wrong]), 1)
        for wrong in ("H:min", "A", "A:dor"):
            with contextlib.redirect_stderr(io.StringIO()):
                self.assertEqual(importer.main(arguments[:6] + [wrong] + arguments[7:]), 1)


if __name__ == "__main__":
    unittest.main()
