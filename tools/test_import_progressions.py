"""Tests de import_progressions.py con acordes inventados: no necesitan el pack.

Uso: python tools/test_import_progressions.py
"""

import contextlib
import io
import subprocess
import tempfile
import unittest
from pathlib import Path
from unittest import mock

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

    def library(self, genre, count):
        """Un género inventado: `count` bucles mayores y otros tantos menores."""
        folder = self.root / "pack" / genre / importer.SOURCE_KEY_FOLDER / importer.PROGRESSIONS_FOLDER
        for mode, bass in (("Major", 48), ("Minor", 45)):
            for i in range(count):
                roots = [bass, bass + 1 + i % 6, bass + 7 - i % 4, bass + 2 + i // 3]
                write_midi(folder / f"{mode} Progressions" / f"{mode} Prog {i + 1:02} (x).mid",
                           [(4 * k, 4, [root, root + 16, root + 19]) for k, root in enumerate(roots)])
        return self.root / "pack"

    def test_tempo_comes_from_the_genre(self):
        slow = write_midi(self.root / "Classical" / importer.SOURCE_KEY_FOLDER / "a.mid", [(0, 4, [48, 64, 67])])
        other = write_midi(self.source / "a.mid", [(0, 4, [48, 64, 67])])
        self.assertIn("\nbpm 72\n", importer.convert(slow)[0])
        self.assertIn("\nbpm 84\n", importer.convert(other)[0])
        self.assertIn("\nbpm 95\n", importer.convert(slow, 95)[0])
        self.assertEqual(len(importer.GENRE_BPM), 8)
        self.assertTrue(all(60 <= bpm <= 118 for bpm in importer.GENRE_BPM.values()))

    def test_distance_hears_loops(self):
        def loop(*chords):
            return importer.beat_by_beat("\n".join(f"chord {beats} {root} {root} {root} {(root + 7) % 12}"
                                                   for beats, root in chords))
        base = loop((4, 0), (4, 7), (4, 9), (4, 5))
        self.assertEqual(importer.distance(base, loop((4, 9), (4, 5), (4, 0), (4, 7))), 0.0)  # Girado
        self.assertEqual(importer.distance(base, base + base), 0.0)  # Dos vueltas
        near, far = loop((4, 0), (4, 7), (4, 9), (4, 2)), loop((4, 1), (4, 3), (4, 6), (4, 10))
        self.assertLess(importer.distance(base, near), importer.distance(base, far))
        self.assertEqual(importer.distance(base, far), importer.distance(far, base))
        self.assertEqual(len(loop((1.5, 0), (2.5, 7))), 4)
        self.assertEqual(loop((0.5, 0), (3.5, 7))[0][0], 0)

    def test_pick_is_varied_and_keeps_what_was_there(self):
        def loop(*roots):
            return [(root, frozenset({root, (root + 7) % 12})) for root in roots for _ in range(4)]
        loops = {"a": loop(0, 7, 9, 5), "a2": loop(9, 5, 0, 7), "a3": loop(5, 0, 7, 9), "b": loop(2, 4, 6, 8), "c": loop(1, 3, 10, 11)}
        self.assertEqual(sorted(n[0] for n in importer.pick_varied(loops, [], 3)), ["a", "b", "c"])
        self.assertEqual(len(importer.pick_varied(loops, [], 5)), 3)  # Las copias no rellenan
        self.assertEqual(sorted(importer.pick_varied(loops, [loops["a3"]], 2)), ["b", "c"])
        self.assertEqual(importer.pick_varied(loops, [], 0) + importer.pick_varied({}, [], 2), [])

    def test_replaces_what_the_engine_rejects(self):
        pack, out = self.library("Jazz", 12), self.root / "fuera"
        before = importer.choose_from_library(pack, "Jazz", 8, out)
        bad = {before[0], before[-1]}
        with mock.patch.object(importer, "engine_plays", lambda _, path, *__: path not in bad):
            chosen, rejected = importer.choose_playable(pack, ["Jazz"], 8, out, Path("motor"))
        self.assertEqual(set(rejected), bad)
        self.assertEqual(len(chosen["Jazz"]), 8)
        self.assertFalse(bad & set(chosen["Jazz"]))
        self.assertEqual(sum(importer.is_minor(path) for path in chosen["Jazz"]), 4)

    @unittest.skipUnless(importer.ENGINE.is_file(), "sin dsp_test compilado")
    def test_asks_the_real_engine(self):
        good = write_midi(self.source / "a.mid", [(0, 4, [48, 64, 67]), (4, 4, [41, 60, 69])])
        self.assertTrue(importer.engine_plays(importer.ENGINE, good))
        # Un racimo de semitonos: el arreglador no tiene cómo abrirlo.
        hard = write_midi(self.source / "b.mid", [(0, 4, [48, 49, 50])])
        self.assertFalse(importer.engine_plays(importer.ENGINE, hard))
        # Una pareja se comprueba entera: aquí falla solo la B.
        other = write_midi(self.source / "c.mid", [(0, 4, [50, 65, 69]), (4, 4, [43, 59, 62])])
        with mock.patch.dict(importer.FORMS, {8: "A A B B", 4: "A A B B"}):
            self.assertTrue(importer.engine_plays(importer.ENGINE, good, other))
            self.assertFalse(importer.engine_plays(importer.ENGINE, good, hard))

    def loop(self, name, *roots, beats=4, third=4, genre="Jazz"):
        """Un bucle de tríadas en el pack inventado; las fundamentales son clases de altura."""
        folder = self.root / "pack" / genre / importer.SOURCE_KEY_FOLDER / importer.PROGRESSIONS_FOLDER
        return write_midi(folder / f"{name}.mid", [(beats * i, beats, [36 + root, 60 + root, 60 + root + third, 67 + root])
                                                   for i, root in enumerate(roots)])

    def pair(self, *files, engine=None, genre="Jazz"):
        return importer.pair_sections(self.root / "pack", {genre: list(files)}, engine)

    def test_pair_is_written_with_its_form(self):
        four, other = self.loop("Major Prog 01 (x)", 0, 9, 5, 7), self.loop("Major Prog 02 (x)", 2, 4, 11, 10)
        eight, long = self.loop("Major Prog 03 (x)", 0, 9, 5, 7, beats=8), self.loop("Major Prog 04 (x)", 2, 4, 11, 10, beats=8)
        text = importer.scene_text(four, other, 90)
        head, rest = text.split("\nsection A\n")
        a, b = rest.split("\nsection B\n")
        self.assertTrue(head.endswith("\nbpm 90\nform A A B B"))
        self.assertEqual([line.split()[2] for line in a.splitlines() if line.startswith("chord")], ["0", "9", "5", "7"])
        self.assertEqual([line.split()[2] for line in b.splitlines()], ["2", "4", "11", "10"])
        self.assertIn("\nform A B\n", importer.scene_text(eight, long))
        self.assertEqual(importer.scene_text(four, None, 90), importer.convert(four, 90)[0])  # Sin B, como siempre
        for beats, form in importer.FORMS.items():
            self.assertEqual(beats * len(form.split()), 64)  # 16 compases

    def test_partner_shares_genre_mode_and_length(self):
        a = self.loop("Major Prog 01 (x)", 0, 9, 5, 7)
        self.loop("Major Prog 02 (x)", 2, 4, 11, 10, beats=8)
        self.loop("Minor Prog 03 (x)", 2, 4, 11, 10, third=3)
        self.loop("Major Prog 04 (x)", 2, 4, 11, 10, genre="Folk")
        self.assertEqual(self.pair(a), {})
        b = self.loop("Major Prog 05 (x)", 2, 4, 11, 10)
        self.assertEqual(self.pair(a), {a: b})
        three = self.loop("Major Prog 06 (x)", 0, 9, 5)
        self.loop("Major Prog 07 (x)", 2, 4, 11)
        self.assertEqual(self.pair(three), {})  # 3 compases: no tiene forma

    def test_partner_differs_and_never_repeats_a_chord_at_the_seams(self):
        a = self.loop("Major Prog 01 (x)", 0, 9, 5, 7)
        for i, roots in enumerate([(9, 5, 7, 0), (5, 9, 5, 9), (7, 2, 4, 11), (2, 4, 11, 0), (9, 5, 7, 2)]):  # Giro, giro, costuras, casi igual
            self.loop(f"Major Prog 1{i} (x)", *roots)
        texts = importer.read_genre(self.root / "pack", "Jazz")
        named = {path.name[11:13]: importer.pair_cost(texts[a], text) for path, text in texts.items()}
        for name in ("01", "10", "12", "13", "14"):
            self.assertIsNone(named[name], name)
        self.assertIsNotNone(named["11"])
        # Las mismas notas con otro nombre también son una repetición: La menor séptima y Do sexta.
        same = (4.0, 9, 9, frozenset({9, 0, 4, 7})), (4.0, 0, 0, frozenset({0, 4, 7, 9}))
        self.assertTrue(importer.same_chord(*same))

    def test_partner_starts_elsewhere_and_links_well(self):
        a = self.loop("Major Prog 01 (x)", 0, 9, 5, 7)
        smooth_but_same = self.loop("Major Prog 02 (x)", 0, 4, 2, 11)
        rough = self.loop("Major Prog 03 (x)", 1, 4, 8, 6)
        self.assertEqual(self.pair(a), {a: rough})  # Antes otro grado que un enlace mejor
        smooth = self.loop("Major Prog 04 (x)", 4, 9, 2, 5)
        self.assertEqual(self.pair(a), {a: smooth})
        rough.unlink(), smooth.unlink()
        self.assertEqual(self.pair(a), {a: smooth_but_same})

        def chord(root):
            return 4.0, root, root, frozenset({root, (root + 4) % 12, (root + 7) % 12})
        costs = {move: importer.link_cost(chord(0), chord(move)) for move in range(12)}
        self.assertLess(costs[5], costs[2])
        self.assertLess(costs[2], costs[6])

    def test_pairs_do_not_repeat_nor_depend_on_the_order(self):
        files = [self.loop("Major Prog 01 (x)", 0, 9, 5, 7), self.loop("Major Prog 02 (x)", 0, 5, 9, 7)]
        partners = [self.loop("Major Prog 03 (x)", 4, 9, 2, 5), self.loop("Major Prog 04 (x)", 2, 4, 11, 10)]
        pairs = self.pair(*files)
        self.assertEqual(set(pairs), set(files))
        self.assertEqual(set(pairs.values()), set(partners))
        self.assertEqual(self.pair(*reversed(files)), pairs)

    def test_rejected_pair_is_replaced_or_left_as_a_loop(self):
        a = self.loop("Major Prog 01 (x)", 0, 9, 5, 7)
        self.loop("Major Prog 02 (x)", 4, 9, 2, 5), self.loop("Major Prog 03 (x)", 2, 4, 11, 10)
        first = self.pair(a)[a]
        with mock.patch.object(importer, "engine_plays", lambda _, path, partner, *__: partner != first):
            second = self.pair(a, engine=Path("motor"))[a]
        self.assertNotEqual(second, first)
        tried = []
        with mock.patch.object(importer, "engine_plays", lambda _, path, partner, *__: tried.append(partner)):
            self.assertEqual(self.pair(a, engine=Path("motor")), {})
        self.assertEqual(tried, [first, second])  # Todas, de mejor a peor, y una sola vez

    @mock.patch.object(importer, "engine_plays", lambda *_: True)
    def test_library_import(self):
        pack, out = self.library("Jazz", 12), self.root / "fuera"
        first = next(iter((pack / "Jazz").rglob("Major Prog 11*.mid")))
        self.assertEqual(self.run_main("--out", out, "--bpm", 84, first), 0)
        chosen = ("--out", out, "--library", pack, "--genre", "Jazz")
        self.assertEqual(self.run_main(*chosen, "--check"), 0)
        self.assertEqual(len(list(out.iterdir())), 1)
        self.assertEqual(self.run_main(*chosen), 0)
        scenes = {path.name: path.read_text(encoding="utf-8") for path in out.iterdir()}
        self.assertEqual(len(scenes), 8)
        self.assertEqual(sum("mode AMinor" in text for text in scenes.values()), 4)
        self.assertTrue(all("\nform A A B B\n" in text and "\nsection B\n" in text for text in scenes.values()))
        self.assertIn("jazz-major-prog-11.chroma-scene", scenes)  # Sigue, ya con su tempo
        self.assertTrue(all("\nbpm 100\n" in text for text in scenes.values()))
        self.assertEqual(self.run_main(*chosen), 0)
        self.assertEqual({path.name: path.read_text(encoding="utf-8") for path in out.iterdir()}, scenes)
        self.assertEqual(self.run_main("--out", out, "--library", pack, "--genre", "Folk"), 1)  # No está
        for wrong in ((), ("--library", pack, first), ("--library", pack, "--per-genre", 0)):
            with self.subTest(wrong), self.assertRaises(SystemExit):
                self.run_main("--out", out, *wrong)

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
