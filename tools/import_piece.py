"""Convierte una obra en MIDI en una pieza de Chroma Orchestra: sus notas, una a una, y el acorde que suena en cada momento.

Uso: python tools/import_piece.py obra.mid --out godot/pieces/obra.chroma-piece --name "Preludio" --key E:min
         --melody 1 --accompaniment 2 [--sections 13,13] [--tempo 48] [--sustain] [--play A:harp:28:11]... [--source "de dónde sale"]

A diferencia de import_progressions.py, lo que se importa se toca tal como está escrito; nadie improvisa encima. Solo vale
para música libre de derechos: a diferencia de los *.chroma-scene, las piezas sí se versionan.

Reparto: la voz de arriba de la pista de la melodía es el clarinete; la de abajo del acompañamiento, el cello, que
toca en divisi lo que la viola no alcanza; y lo que quede en medio, la viola. Arpa y celesta no tienen parte: improvisan sobre los acordes, como en cualquier escena;
con --play, solo en los tramos que se digan.

Ninguna nota se cambia de altura. Con --sustain, las corcheas repetidas del acompañamiento, que son de piano, se funden en
notas largas de arco, más suaves que la melodía; sin él, cada una queda en su sitio y con su duración. Las que no están en su acorde (apoyaturas, notas de paso) se guardan igual, y solo se avisa de
cuántas son. Las que su instrumento no alcanza se quitan si la misma nota suena a la vez una o más octavas por encima, y
se dice cuáles; si no, la pieza no se importa. La anacrusa ocupa un compás entero, con el silencio que tenga delante.

El formato lo lee dsp_core (scene_file.cpp). Los beats son negras y se cuentan desde el principio de cada sección:
    chroma-piece 1
    name <texto>
    mode CMajor|AMinor                     carácter mayor o menor
    key <clase de altura>...               las 7 de la tonalidad, 0 = Do
    tempo <negras por minuto>
    meter <partes> <figura>                2 2, 4 4... : compases de cuatro negras
    form A B
    section A
    chord <beats> <fundamental> <bajo> <nota> <nota>...
    play <instrumento> <beat> <beats>      cuándo improvisa el que no tiene notas; sin ningún tramo, siempre
    note <instrumento> <beat> <beats que dura> <midi> <velocidad, de 1 a 127>
"""

import argparse
import bisect
import sys
from collections import namedtuple
from fractions import Fraction
from pathlib import Path

import mido

GRID = Fraction(1, 2)  # Los acordes cambian en corcheas
BAR = 4  # Negras. El motor solo cuenta así
MAX_CHORDS, MAX_NOTES, MAX_BARS = 48, 256, 16  # Por sección; las notas, por instrumento. Los de dsp_core
MAX_FILE_BYTES = 1 << 20
RANGES = {"cello": (35, 76), "viola": (48, 88), "clarinet": (50, 91)}  # Lo que saben tocar las voces de dsp_core
# Con --sustain: cuánta fuerza del piano llega a la cuerda y su techo, para que la melodía mande también en el clímax; lo que
# conservan los acordes que ya eran largos, y las voces de la viola. Aprobado de oído con el preludio de Chopin.
STRING_SHARE, STRING_CEILING, LONG_SHARE, VIOLA_VOICES = 0.54, 32, 0.65, 3
IMPROVISERS = ("harp", "celesta")
MOST_VOICES = {"cello": 3, "viola": 6}  # El clarinete toca una: si se pisan dos (un mordente), la nueva suelta a la otra
NOTE_NAMES = ("Do", "Do#", "Re", "Mib", "Mi", "Fa", "Fa#", "Sol", "Sol#", "La", "Sib", "Si")
LETTERS = {"C": 0, "D": 2, "E": 4, "F": 5, "G": 7, "A": 9, "B": 11}
SCALES = {"maj": (0, 2, 4, 5, 7, 9, 11), "min": (0, 2, 3, 5, 7, 8, 10)}
# Los acordes que se reconocen, de más a menos habituales: a igualdad, gana el primero.
CHORDS = ((0, 4, 7), (0, 3, 7), (0, 4, 7, 10), (0, 3, 7, 10), (0, 3, 6, 10), (0, 3, 6, 9), (0, 4, 7, 11), (0, 3, 6),
          (0, 4, 7, 10, 1), (0, 4, 7, 10, 2), (0, 5, 7), (0, 5, 7, 10), (0, 4, 6, 10), (0, 4, 8), (0, 3, 7, 11), (0, 2, 7), (0, 7))

Note = namedtuple("Note", "beat beats midi velocity")  # beat y beats, fracciones de negra
Chord = namedtuple("Chord", "beat beats root bass tones")
Piece = namedtuple("Piece", "sections tempo meter report")
Section = namedtuple("Section", "chords parts")  # parts: instrumento -> notas


class ImportProblem(Exception):
    """La obra no se puede convertir sin perder algo. El mensaje dice qué."""


def pitch_name(midi):
    return f"{NOTE_NAMES[midi % 12]}{midi // 12 - 1}"


def number(value):
    """Con seis decimales basta: a 20 negras por minuto son tres millonésimas de segundo."""
    return f"{float(value):.6f}".rstrip("0").rstrip(".")


# --- Leer el MIDI ---------------------------------------------------------------------


def read_track(track, ticks_per_beat):
    """Las notas, con el volumen del canal (CC7) ya en su velocidad: ahí es donde muchos programas escriben los matices."""
    now, volume, sounding, notes = 0, {}, {}, []
    messages = []
    for message in track:
        now += message.time
        messages.append((now, message))
    # Los cambios de volumen, antes que las notas del mismo instante; y lo que se suelta, antes que lo que ataca.
    def turn(item):
        message = item[1]
        attacks = message.type == "note_on" and message.velocity > 0
        return item[0], 2 if attacks else 1 if message.type in ("note_on", "note_off") else 0
    for tick, message in sorted(messages, key=turn):
        if message.type == "control_change" and message.control == 7:
            volume[message.channel] = message.value
        elif message.type == "note_on" and message.velocity > 0:
            loudness = message.velocity * volume.get(message.channel, 127) / 127
            sounding.setdefault((message.channel, message.note), []).append((tick, max(1, round(loudness))))
        elif message.type in ("note_on", "note_off"):
            begun = sounding.get((message.channel, message.note))
            if begun:
                start, velocity = begun.pop(0)
                if tick > start:
                    notes.append(Note(Fraction(start, ticks_per_beat), Fraction(tick - start, ticks_per_beat), message.note, velocity))
    if any(sounding.values()):
        raise ImportProblem("hay notas que no acaban")
    return sorted(notes)


def read_header(midi):
    """El compás y el tempo que más dura. Los cambios de tempo no se siguen: el reloj del motor es uno por escena."""
    meter, tempos, end = (4, 4), [], 0
    for track in midi.tracks:
        now = 0
        for message in track:
            now += message.time
            if message.type == "time_signature":
                if now > 0 and (message.numerator, message.denominator) != meter:
                    raise ImportProblem("cambia de compás a mitad")
                meter = (message.numerator, message.denominator)
            elif message.type == "set_tempo":
                tempos.append((now, message.tempo))
        end = max(end, now)
    if Fraction(4 * meter[0], meter[1]) != BAR:
        raise ImportProblem(f"compás de {meter[0]}/{meter[1]}: el motor solo cuenta compases de cuatro negras")
    lasted = {}
    for (start, tempo), (stop, _) in zip(tempos, tempos[1:] + [(end, 0)]):
        lasted[tempo] = lasted.get(tempo, 0) + stop - start
    main = max(lasted, key=lasted.get) if lasted else 500000
    return meter, round(mido.tempo2bpm(main), 2), len(tempos)


# --- Repartirla -----------------------------------------------------------------------


def split_voices(melody, accompaniment):
    """(partes, notas que se han quitado). Las que atacan juntas se reparten de fuera adentro."""
    parts, dropped = {"cello": [], "viola": [], "clarinet": []}, []
    onsets = {}
    for note in melody:
        onsets.setdefault(note.beat, ([], []))[0].append(note)
    for note in accompaniment:
        onsets.setdefault(note.beat, ([], []))[1].append(note)
    for beat, (above, below) in sorted(onsets.items()):
        together = above + below
        for notes in (above, below):
            notes.sort(key=lambda note: note.midi)
            while notes and notes[0].midi < RANGES["cello"][0]:
                low = notes.pop(0)
                if not any(note.midi > low.midi and note.midi % 12 == low.midi % 12 for note in together):
                    raise ImportProblem(f"{pitch_name(low.midi)}, en el beat {number(beat)}, no la alcanza ni el cello")
                dropped.append(low)
        if above:
            parts["clarinet"].append(above.pop())
        if below:
            parts["cello"].append(below.pop(0))
        for note in above + below:
            parts["viola" if note.midi >= RANGES["viola"][0] else "cello"].append(note)
    check_parts(parts)
    return parts, dropped


def check_parts(parts):
    for name, notes in parts.items():
        notes.sort()
        low, high = RANGES[name]
        for note in notes:
            if not low <= note.midi <= high:
                raise ImportProblem(f"{pitch_name(note.midi)}, en el beat {number(note.beat)}, no cabe en {name}")
        if most_together(notes) > MOST_VOICES.get(name, len(notes)):
            raise ImportProblem(f"{name} tendría que tocar {most_together(notes)} notas a la vez")


def sustain(parts, chords):
    """(partes, octavas dobladas que se quitan). Las corcheas de cada acorde, fundidas en una nota larga: de un acorde a otro
    solo se mueve la voz que cambia, y el arco se renueva en cada compás, que es donde la cuerda puede crecer."""
    hand = sorted(parts["cello"] + parts["viola"])
    spans = []
    for chord in chords:
        start, end = chord.beat, chord.beat + chord.beats
        while start < end:
            stop = min(end, (start // BAR + 1) * BAR)
            spans.append((start, stop))
            start = stop
    drawn, tied, doubled = {"cello": [], "viola": []}, {}, []
    for start, end in spans:
        inside = [note for note in hand if start <= note.beat < end]
        voices = {}  # altura -> sus notas; las que atacan a medio acorde entran cuando les toca y duran hasta el final
        for note in inside:
            voices.setdefault(note.midi, []).append(note)
        end = min(end, max((note.beat + note.beats for note in inside), default=end))
        pitches = sorted(voices)
        high = [midi for midi in pitches[1:] if midi >= RANGES["viola"][0]]
        for midi in reversed(high[:]):  # La octava de arriba se acerca a la melodía
            if len(high) > VIOLA_VOICES and midi - 12 in high:
                high.remove(midi)
                doubled.append(voices[midi][0])
        now = {}
        for midi in pitches:
            name = "viola" if midi in high else "cello"
            if voices[midi][0] in doubled:
                continue
            first, velocities = voices[midi][0].beat, [note.velocity for note in voices[midi]]
            long = [note for note in voices[midi] if note.beats > GRID]
            until = long[-1].beat + long[-1].beats if long else end
            bow = tied.get((name, midi))
            if bow and bow["until"] == first and first % BAR and not long:
                bow["until"] = until
                bow["velocities"] += velocities
            else:
                bow = {"midi": midi, "from": first, "until": until, "velocities": velocities, "long": bool(long)}
                drawn[name].append(bow)
            now[name, midi] = bow
        tied = now
    changed = dict(parts)
    for name, bows in drawn.items():
        changed[name] = sorted(Note(bow["from"], bow["until"] - bow["from"], bow["midi"], bow_velocity(bow)) for bow in bows)
    return changed, doubled


def bow_velocity(bow):
    mean = sum(bow["velocities"]) / len(bow["velocities"])
    return max(1, round(LONG_SHARE * mean) if bow["long"] else min(STRING_CEILING, round(STRING_SHARE * mean)))


def most_together(notes):
    edges = sorted([(note.beat, 1) for note in notes] + [(note.beat + note.beats, -1) for note in notes])
    most = now = 0
    for _, change in edges:  # Lo que acaba, antes que lo que empieza
        now += change
        most = max(most, now)
    return most


# --- Los acordes ----------------------------------------------------------------------


def name_chord(pitches, bass):
    """La fundamental: la del acorde conocido al que menos le falta y menos le sobra."""
    best = None
    for rank, shape in enumerate(CHORDS):
        for root in sorted(pitches):
            heard = {(pitch - root) % 12 for pitch in pitches}
            missing = sum(0.4 if tone == 7 else 1.0 for tone in shape if tone not in heard)
            cost = missing + 1.5 * len(heard - set(shape)) + (0.0 if root == bass else 0.3) + 0.01 * rank
            if best is None or cost < best[0]:
                best = (cost, root)
    return best[1]


def read_chords(melody, accompaniment, start, end):
    """Un acorde por cada cambio de armonía del acompañamiento, en corcheas. Un bajo solo es ya del acorde que viene detrás."""
    slots = []  # (beat, clases de altura, bajo)
    chorded = {note.beat for note in melody if sum(other.beat == note.beat for other in melody) > 1}
    beat = start
    while beat < end:
        below = [note for note in accompaniment if note.beat < beat + GRID and note.beat + note.beats > beat]
        above = [note for note in melody if note.beat < beat + GRID and note.beat + note.beats > beat]
        pitches = {note.midi % 12 for note in below} | {note.midi % 12 for note in above if note.beat in chorded}
        if below:
            if 1 < len(pitches) < 3:  # Con dos notas no se sabe: la melodía lo dice, si está quieta
                pitches |= {note.midi % 12 for note in above if note.beats >= 1}
            slots.append((beat, pitches, min(below, key=lambda note: note.midi).midi % 12))
        beat += GRID
    if not slots:
        raise ImportProblem("una sección no tiene acompañamiento")
    for i, (beat, alone, bass) in enumerate(slots[:-1]):
        chord = slots[i + 1][1]
        if len(alone) == 1 and len(chord) > 1 and slots[i + 1][0] == beat + GRID:
            slots[i] = (beat, alone | chord, bass)
            for j in range(i + 1, len(slots)):
                if slots[j][1] != chord:
                    break
                slots[j] = (slots[j][0], alone | chord, bass)
    changes = []
    for beat, pitches, bass in slots:
        if not changes or changes[-1][1:] != (pitches, bass):
            changes.append((beat, pitches, bass))
    chords = []
    for i, (beat, pitches, bass) in enumerate(changes):
        begins = start if i == 0 else beat  # El silencio de delante es ya del primer acorde
        until = changes[i + 1][0] if i + 1 < len(changes) else end
        root = name_chord(pitches, bass)
        chords.append(Chord(begins - start, until - begins, root, bass, sorted(pitches, key=lambda pitch: (pitch - root) % 12)))
    return chords


def strangers(section):
    """Las notas que no son del acorde sobre el que atacan. Se quedan como están."""
    starts = [chord.beat for chord in section.chords]
    for name, notes in section.parts.items():
        for note in notes:
            chord = section.chords[bisect.bisect_right(starts, note.beat) - 1]
            if note.midi % 12 not in chord.tones:
                yield name, note


# --- Todo junto -------------------------------------------------------------------------


def convert(path, melody_track, accompaniment_track, bars=None, tempo=None, sustained=False):
    if path.stat().st_size > MAX_FILE_BYTES:
        raise ImportProblem("archivo demasiado grande")
    midi = mido.MidiFile(path)
    if not all(0 <= track < len(midi.tracks) for track in (melody_track, accompaniment_track)):
        raise ImportProblem(f"el archivo tiene {len(midi.tracks)} pistas, de la 0 a la {len(midi.tracks) - 1}")
    meter, written_tempo, tempos = read_header(midi)
    melody, accompaniment = (read_track(midi.tracks[track], midi.ticks_per_beat) for track in (melody_track, accompaniment_track))
    if not melody or not accompaniment:
        raise ImportProblem("la melodía o el acompañamiento no tienen notas")
    report = []
    if tempos > 1 and tempo is None:
        report.append(f"el archivo cambia {tempos - 1} veces de tempo; se queda en {written_tempo:g}, el que más dura")
    # El acompañamiento entra en un primer tiempo: lo que haya antes es la anacrusa.
    first, lead_in = min(melody[0].beat, accompaniment[0].beat), accompaniment[0].beat
    shift = first if first == lead_in else lead_in - BAR * -(-(lead_in - first) // BAR)
    melody, accompaniment = ([note._replace(beat=note.beat - shift) for note in notes] for notes in (melody, accompaniment))
    parts, dropped = split_voices(melody, accompaniment)
    for note in dropped:
        report.append(f"sin {pitch_name(note.midi)} en el beat {number(note.beat)}: queda su octava, más arriba")
    last = max(note.beat for note in melody + accompaniment)
    total = int(last // BAR) + 1
    bars = bars or [total]
    if len(bars) > 2 or sum(bars) != total:
        raise ImportProblem(f"son {total} compases, contando el de la anacrusa, en una o dos secciones; no {'+'.join(map(str, bars))}")
    if max(bars) > MAX_BARS:
        raise ImportProblem(f"una sección de {max(bars)} compases: caben {MAX_BARS}")
    sections, start = [], 0
    for length in bars:
        end = start + BAR * length
        chords = read_chords(melody, accompaniment, Fraction(start), Fraction(end))
        own = {name: [note._replace(beat=note.beat - start) for note in notes if start <= note.beat < end] for name, notes in parts.items()}
        letter = "AB"[len(sections)]
        if sustained:
            before = len(own["cello"]) + len(own["viola"])
            own, doubled = sustain(own, chords)
            check_parts(own)
            report.append(f"sección {letter}: {before} notas del acompañamiento, fundidas en {len(own['cello']) + len(own['viola'])}")
            for note in doubled:
                report.append(f"sección {letter}: sin {pitch_name(note.midi)} en el beat {number(note.beat)}: queda su octava, más abajo")
        sections.append(Section(chords, own))
        if len(chords) > MAX_CHORDS:
            raise ImportProblem(f"sección {letter}: {len(chords)} acordes; caben {MAX_CHORDS}")
        for name, notes in own.items():
            if not notes:
                raise ImportProblem(f"sección {letter}: {name} no toca nada")
            if len(notes) > MAX_NOTES:
                raise ImportProblem(f"sección {letter}: {len(notes)} notas de {name}; caben {MAX_NOTES}")
        counts = ", ".join(f"{name} {len(notes)} (hasta {most_together(notes)} a la vez)" for name, notes in own.items())
        report.append(f"sección {letter}: {length} compases, {len(chords)} acordes; notas: {counts}")
        outside = list(strangers(sections[-1]))
        if outside:
            listed = ", ".join(f"{pitch_name(note.midi)} en {number(note.beat)}" for _, note in outside)
            report.append(f"sección {letter}: {len(outside)} notas ajenas a su acorde, sin tocar: {listed}")
        start = end
    return Piece(sections, tempo or written_tempo, meter, report)


def read_key(text):
    """«E:min» -> las siete clases de altura, desde la tónica."""
    letter, _, kind = text.partition(":")
    if not letter or letter[0].upper() not in LETTERS or letter[1:] not in ("", "#", "b") or kind not in SCALES:
        raise ImportProblem(f"tonalidad «{text}»: se escribe como E:min o Bb:maj")
    tonic = LETTERS[letter[0].upper()] + {"": 0, "#": 1, "b": -1}[letter[1:]]
    return kind, [(tonic + step) % 12 for step in SCALES[kind]]


def read_cue(text):
    """«A:harp:28:11» -> sección, instrumento, beat y beats."""
    words = text.split(":")
    try:
        letter, part, beat, beats = words[0], words[1], float(words[2]), float(words[3])
    except (IndexError, ValueError):
        letter = part = ""
    if len(words) != 4 or letter not in ("A", "B") or part not in IMPROVISERS:
        raise ImportProblem(f"tramo «{text}»: se escribe como A:harp:28:11, con {' o '.join(IMPROVISERS)}")
    return letter, part, beat, beats


def check_cues(piece, cues):
    for letter, part, beat, beats in cues:
        index = "AB".index(letter)
        length = sum(chord.beats for chord in piece.sections[index].chords) if index < len(piece.sections) else 0
        if not (beat >= 0 and beats > 0 and beat + beats <= length):
            raise ImportProblem(f"tramo de {part} en el beat {number(beat)}: no cabe en la sección {letter}")


def write_piece(piece, name, key, source="", sustained=False, cues=()):
    check_cues(piece, cues)
    kind, pitches = read_key(key)
    lines = ["chroma-piece 1"] + ([f"# {source}"] if source else []) + ["# Escrita por tools/import_piece.py"]
    if sustained:
        lines.append("# Las corcheas repetidas del acompañamiento, fundidas en notas largas y más suaves (--sustain)")
    lines += [f"name {name}", f"mode {'CMajor' if kind == 'maj' else 'AMinor'}", "key " + " ".join(map(str, pitches)),
              f"tempo {number(piece.tempo)}", f"meter {piece.meter[0]} {piece.meter[1]}"]
    if len(piece.sections) == 2:
        lines.append("form A B")
    for letter, section in zip("AB", piece.sections):
        if len(piece.sections) == 2:
            lines.append(f"section {letter}")
        lines += [f"chord {number(chord.beats)} {chord.root} {chord.bass} " + " ".join(map(str, chord.tones)) for chord in section.chords]
        lines += [f"play {part} {number(beat)} {number(beats)}" for at, part, beat, beats in cues if at == letter]
        for part, notes in section.parts.items():
            lines += [f"note {part} {number(note.beat)} {number(note.beats)} {note.midi} {note.velocity}" for note in notes]
    return "\n".join(lines) + "\n"


def main(arguments=None):
    parser = argparse.ArgumentParser(description="Convierte una obra MIDI, libre de derechos, en una pieza de Chroma Orchestra.")
    parser.add_argument("midi", type=Path)
    parser.add_argument("--out", type=Path, required=True)
    parser.add_argument("--name", required=True)
    parser.add_argument("--key", required=True, help="E:min, Bb:maj...")
    parser.add_argument("--melody", type=int, required=True, help="pista de la melodía, desde 0")
    parser.add_argument("--accompaniment", type=int, required=True)
    parser.add_argument("--sections", type=lambda text: [int(bars) for bars in text.split(",")], help="compases de A y de B: 13,13")
    parser.add_argument("--tempo", type=float, help="negras por minuto; si falta, el del archivo")
    parser.add_argument("--sustain", action="store_true", help="funde las corcheas repetidas del acompañamiento en notas largas, más suaves")
    parser.add_argument("--play", action="append", default=[], help="sección:instrumento:beat:beats en los que improvisa el arpa o la celesta: A:harp:28:11")
    parser.add_argument("--source", default="", help="una línea: la edición, la licencia y la dirección")
    options = parser.parse_args(arguments)
    try:
        piece = convert(options.midi, options.melody, options.accompaniment, options.sections, options.tempo, options.sustain)
        text = write_piece(piece, options.name, options.key, options.source, options.sustain, [read_cue(text) for text in options.play])
    except (ImportProblem, OSError, EOFError, ValueError) as problem:
        print(f"{options.midi.name}: {problem}", file=sys.stderr)
        return 1
    options.out.parent.mkdir(parents=True, exist_ok=True)
    options.out.write_text(text, encoding="utf-8", newline="\n")
    print(f"{options.out}: {piece.tempo:g} negras por minuto, compás de {piece.meter[0]}/{piece.meter[1]}")
    for line in piece.report:
        print("  " + line)
    return 0


if __name__ == "__main__":
    sys.exit(main())
