"""Tests de import_progressions.py con acordes inventados: no necesitan el pack.

Uso: python tools/test_import_progressions.py
"""

import contextlib
import io
import subprocess
import tempfile
import unittest
from pathlib import Path

import mido

import import_progressions as importer


def write_midi(path, chords, meter=None):
    """`chords`: [(inicio, beats, notas)]"""
    midi, track = mido.MidiFile(ticks_per_beat=480), mido.MidiTrack()
    midi.tracks.append(track)
    if meter:
        track.append(mido.MetaMessage("time_signature", numerator=meter[0], denominator=meter[1]))
    events = []
    for start, beats, notes in chords:
        for note in notes:
            events += [(start, 1, "note_on", note), (start + beats, 0, "note_off", note)]
    now = 0
    for beat, _, kind, note in sorted(events):
        ticks = round(beat * 480)
        track.append(mido.Message(kind, note=note, velocity=100, time=ticks - now))
        now = ticks
    path.parent.mkdir(parents=True, exist_ok=True)
    midi.save(path)
    return path


class ImportTest(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.root = Path(folder.name)
        self.source = self.root / "Genero" / importer.SOURCE_KEY_FOLDER / "Prog"

    def chords(self, name, chords, **options):
        text, _, warnings = importer.convert(write_midi(self.source / name, chords, **options), 90)
        return [line[6:] for line in text.splitlines() if line.startswith("chord ")], warnings

    def run_main(self, *arguments):
        with contextlib.redirect_stdout(io.TextIOWrapper(io.BytesIO())), \
                contextlib.redirect_stderr(io.TextIOWrapper(io.BytesIO())):
            return importer.main([str(a) for a in arguments])

    def test_slash_chords_and_half_bars(self):
        chords, warnings = self.chords("Major Prog 01 (I-V-IV).mid", [
            (0, 2, [48, 60, 64, 67]), (2, 2, [47, 62, 67]), (4, 4, [45, 60, 65])])
        self.assertEqual(chords, ["2 0 0 0 4 7", "2 7 11 7 11 2", "4 5 9 5 9 0"])
        self.assertEqual(warnings, [])

    def test_extended_and_suspended(self):
        chords, _ = self.chords("Minor Prog 02 (im9-ivsus).mid", [
            (0, 4, [45, 60, 64, 67, 71]), (4, 4, [38, 57, 62, 67])])
        self.assertEqual(chords, ["4 9 9 9 11 0 4 7", "4 2 2 2 7 9"])

    def test_repeated_chords_are_joined_and_last_bar_is_filled(self):
        chords, _ = self.chords("x.mid", [(0, 2, [48, 64, 67]), (2, 2, [48, 64, 67]), (4, 3, [41, 60, 69])])
        self.assertEqual(chords, ["4 0 0 0 4 7", "4 5 5 5 9 0"])

    def test_wrong_name_does_not_win(self):
        chords, warnings = self.chords("Major Prog 03 (V).mid", [(0, 4, [48, 60, 64, 67])])
        self.assertEqual(chords, ["4 0 0 0 4 7"])
        self.assertEqual(len(warnings), 1)

    def test_rejects_what_does_not_fit(self):
        triad = [48, 64, 67]
        cases = {
            "acordes": [(i, 1, [n + i % 5 for n in triad]) for i in range(20)],
            "compases": [(i * 8, 8, [n + i % 5 for n in triad]) for i in range(9)],
            "notas": [(0, 4, list(range(48, 56)))],
        }
        for name, chords in cases.items():
            with self.subTest(name), self.assertRaises(importer.ImportProblem):
                self.chords(f"{name}.mid", chords)
        with self.assertRaises(importer.ImportProblem):
            self.chords("vals.mid", [(0, 3, triad)], meter=(3, 4))
        broken = self.source / "roto.mid"
        broken.write_bytes(b"MThd\x00\x00")
        with self.assertRaises(importer.ImportProblem):
            importer.convert(broken, 90)

    def test_only_the_source_key(self):
        path = write_midi(self.root / "02 - Db Major - Bb Minor" / "a.mid", [(0, 4, [49, 65, 68])])
        with self.assertRaises(importer.ImportProblem):
            importer.convert(path, 90)

    def test_never_writes_inside_a_repository(self):
        path = write_midi(self.source / "a.mid", [(0, 4, [48, 64, 67])])
        repository = self.root / "repo"
        subprocess.run(["git", "init", "-q", str(repository)], check=True)
        worktree = self.root / "worktree"
        worktree.mkdir()
        (worktree / ".git").write_text("gitdir: en otra parte")
        project = Path(__file__).resolve().parent.parent
        for out in (repository, repository / "sin" / "crear", worktree / "a", project / "out", repository / "a" / ".." / "b"):
            with self.subTest(out):
                self.assertEqual(self.run_main("--out", out, path), 2)
        self.assertEqual(list(self.root.rglob("*.chroma-scene")) + list(project.glob("out/*.chroma-scene")), [])
        self.assertEqual(self.run_main("--out", self.root / "fuera", path), 0)
        self.assertEqual(len(list((self.root / "fuera").glob("*.chroma-scene"))), 1)

    def test_documents_folder_exists(self):
        self.assertTrue(importer.documents_folder().is_dir())


if __name__ == "__main__":
    unittest.main()
