English · [Español](README.es.md)

# Chroma Orchestra

Painting is playing. An app where every stroke is a voice in a small orchestra: it sounds live as it is drawn, follows a shared harmony and, when the canvas is pushed, the drawing and the sound bend together.

It is built with Godot 4.8 and a custom C++20 audio engine that synthesizes every instrument in real time, with no sample playback. It runs on Windows, with a pen tablet or a mouse, and as a prototype on an Android tablet.

https://github.com/user-attachments/assets/1b85ef91-17b5-46b5-be8c-fd7a244c0821

> 🔊 GitHub plays the video muted. Turn the sound on: every instrument is synthesized in real time.

**[Project page](https://manuamigo1.github.io/chroma-orchestra/)** (in Spanish) · **[Download Android prototype (APK)](https://github.com/manuamigo1/chroma-orchestra/releases/latest)** · **[Architecture](#architecture)** · **[Build from source](#build-and-run)** · **[Tests](#tests)** · **[Benchmarks and limits](#benchmarks-and-current-limits)**

## What it does

- **It plays what you draw.** Up to 128 vector strokes, spread across 12 layers and 24 voices. The shape, height and color of each one decide its notes.
- **Everything sounds in the same chord.** One shared progression drives every stroke. Changing the scene changes the harmony, and what is already painted adapts.
- **It can be pushed.** Whatever is near the pen bends, and its filter, reverb, tremolo and pitch change with it.
- **Painted effects.** Water, Echo and Breeze are brushed over a stroke to soak it, repeat it or make it shimmer, in both image and sound.
- **Paper or night.** The same drawing is ink on paper or light on a dark background, and can be switched at any time.
- **Playback and export.** The piece repaints itself, with its music, and exports to 24-bit `.wav` or `.mp4` video (the latter on Windows only).

It ships with eight moods, each with three original harmonies ([`tools/write_harmonies.py`](tools/write_harmonies.py)), and one example piece: *The Great Wave*, set to Chopin's Prelude Op. 28 No. 4.

| Paper | Night |
|:---:|:---:|
| ![A drawing on paper](docs/media/papel.png) | ![The same drawing at night](docs/media/noche.png) |

## Instruments, strokes, and sound

Each tool can be played in two ways. In **loop** mode, the stroke starts a part written over the chords, which varies as it repeats. **By hand**, the pen plays the instrument: height picks the note, always within the chord, and the gesture then comes back at its place in the bar.

| Instrument | Tool (paper / night) | Played by hand | Synthesis | What you see |
|---|---|---|---|---|
| **Cello** | Charcoal / Chalk | Bow: pressure is bow force and opens up the timbre. Up to 6 at once | Subtractive: three detuned sawtooths through a low-pass filter driven by the bow, rosin noise and a convolution body | Bristles that follow the path of the pen |
| **Harp and celesta** | Drops / Dots; celesta with a light color | Each tap is a note; dragging plays every string it crosses | Harp: Karplus-Strong. Celesta: six damped modes plus the hammer strike | Drops that spike like ferrofluid on every note |
| **Viola** | Watercolor / Spray | Bow, with a warmer timbre. Up to 4 at once | Same method as the cello, with its own body | A rippling band of silk |
| **Clarinet** | Pencil | Breath: pressure is air. Up to 2 at once | Subtractive: odd and even harmonics balanced by register, filtered as the reed and tone holes would, plus breath noise | A thin line that gives off mist while it sounds |

**One gesture, two effects.** When the canvas is pushed, the shader deforms the strokes on the GPU while the CPU uses the same falloff, `1 - smoothstep(0, radius, distance)`, to work out how much each audio layer is affected. Drag distance drives the filter and reverb; speed drives tremolo and pitch.

## Controls

The interface is in Spanish only; on-screen labels are quoted as they appear.

| Action | Pen or mouse | Keyboard | Touchscreen |
|---|---|---|---|
| Paint | Drag | | Drag |
| Force | Pen: pressure. Mouse: speed; slower is stronger | | Speed: slower is stronger, with a wider range than the mouse |
| Push | Hold the right or barrel button | Hold Space | “Deformar” button |
| Mute or unmute a stroke | Short right-click or barrel click | | Short tap with “Deformar” on |
| Erase | Eraser button or flipped pen | | Eraser button |
| Symmetry: 2, 4, 6 or 8 copies | Toolbar button | M | Toolbar button |
| Undo / redo | Toolbar buttons | Ctrl+Z / Ctrl+Y | Toolbar buttons |
| Performance meter | Press and hold the stroke counter | F3 | Press and hold the stroke counter |

Playing mode, color and width are in the box that opens from the drop on the toolbar. Tested on PC with a Wacom Intuos; on the tablet, with a finger only.

## Architecture

```mermaid
flowchart LR
    subgraph app["Godot 4.8 + shaders"]
        input["Input<br/>pen, mouse and touch"]
        canvas["Canvas<br/>vector strokes"]
        gpu["Shaders<br/>deformation, ink and light"]
        input --> canvas --> gpu
    end

    subgraph bridge["GDExtension"]
        audio_bridge["AudioBridge"]
    end

    subgraph native["C++20"]
        device["audio_device<br/>miniaudio"]
        dsp["dsp_core<br/>harmony, voices, room and mix"]
        video["video_writer<br/>Media Foundation"]
        device -- "process(buffer, frames)" --> dsp
    end

    canvas <--> audio_bridge
    audio_bridge -- "events: SPSC queue<br/>modulation: atomics" --> device
    device -. "clock, section and levels:<br/>atomics" .-> audio_bridge
    audio_bridge -- "frames" --> video
    video -- "pulls audio" --> dsp
```

- **`dsp_core` knows nothing about Godot or the audio device.** It builds and is tested on its own. Live playback and export run the same code.
- **The audio thread never allocates or locks.** All memory is allocated up front. Events arrive through a lock-free SPSC queue, and continuous parameters through atomics that are smoothed per sample.
- **The clock counts samples.** Events are sample-accurate, and the output does not depend on block size.
- **Strokes are never baked into bitmaps.** They are meshes redrawn every frame, which is why they can be deformed, partially erased and painted again.

| Folder | Contents |
|---|---|
| [`dsp_core/`](dsp_core) | Music engine and synthesis, with their tests |
| [`audio_device/`](audio_device) | Live output, inter-thread queue and `.wav` export |
| [`video_writer/`](video_writer) | `.mp4` export |
| [`gdextension/`](gdextension) | Bridge between Godot and C++ |
| [`godot/`](godot) | App, shaders, interface and checks |
| [`tools/`](tools) | Importers, harmonies, artwork and APK |

The measurement log and pending work are in [`docs/ROADMAP.md`](docs/ROADMAP.md). [`CLAUDE.md`](CLAUDE.md) holds internal notes and repository conventions. Both are in Spanish, as are the code comments.

## Benchmarks and current limits

Measured in December 2026 with the app's built-in meter. On both machines, the strokes are those of its test load, with Water, Echo and Breeze on some of them.

| | PC (Ryzen 7 5800X, RX 6700 XT) | Redmi Pad 2 Pro (Adreno 810) |
|---|---|---|
| Resolution | 1920 x 1200 | 2560 x 1600 |
| Paper, 20 strokes | 165 fps¹ · GPU 2.0 ms | 57-58 fps² · GPU 15.0 ms |
| Night, 20 strokes | 165 fps¹ · GPU 1.9 ms | 60 fps¹ · GPU 11 ms |
| Paper, 128 strokes | 108-119 fps · GPU 5.6-6.3 ms | Not smooth · GPU 87 ms³ |
| Night, 128 strokes | 155-165 fps · GPU 3.8 ms | Not smooth · GPU 27 ms³ |
| Audio output | 3 x 480-sample buffer at 48 kHz (30 ms); actual latency not measured | 32-38 ms latency, as reported by Android |
| Audio dropouts | Not measured | 0 during testing |

¹ Capped by the display on PC and by the app on Android. ² 60 fps with the meter hidden. ³ Measured with the GPU at full load; frame rate at this load has not been measured.

- **The desktop version is the full one.** The Android build is a prototype: it runs smoothly with a typical drawing but not with a full canvas, and it does not export video.
- **The tablet stutters** for up to half a second on the first strokes. This is unresolved.
- **Missing on mobile:** handling of calls, backgrounding and audio route changes. iOS is planned but not started.
- **The interface is in Spanish only.**

## Build, run, and tests

### Build and run

**Windows requirements:** Visual Studio 2022 with the “Desktop development with C++” workload, CMake 3.25 or later, Git and standard Godot 4.8. CMake stops if it finds any other compiler.

```powershell
git clone --recurse-submodules https://github.com/manuamigo1/chroma-orchestra.git
cd chroma-orchestra
cmake --preset msvc2022
cmake --build --preset release
```

This puts the library in `godot/bin/`. The first time, the editor has to be opened briefly so that it registers the extension; after that, the app can be run. Change the path to match your Godot install:

```powershell
$godot = "C:\Tools\Godot\Godot_v4.8-stable_win64_console.exe"
& $godot --headless --path godot --editor --quit-after 300
& $godot --path godot
```

<details>
<summary><b>Android (APK)</b></summary>

This needs NDK 29.0.14206865, Ninja, Python with `mido` and the Godot 4.8 export templates, with the Android SDK set up in the Godot editor. The NDK and Godot paths are hard-coded in [`CMakePresets.json`](CMakePresets.json) and [`tools/export_apk.py`](tools/export_apk.py).

```powershell
cmake --preset android-arm64
cmake --build --preset android
python tools/export_apk.py --without-scenes
```

The result is `out/chroma_orchestra.apk`. Without `--without-scenes`, the output is `out/chroma_pruebas.apk`, which includes the imported progressions and must not be shared.

</details>

<details>
<summary><b>Importing progressions from a MIDI pack</b></summary>

The app can also use the progressions from a commercial pack, which is not in the repository because it cannot be redistributed. Anyone who owns it can import them with [`tools/import_progressions.py`](tools/import_progressions.py), which needs Python with `mido`. They are stored outside the repository, in `Documents/Chroma Orchestra/scenes`, and replace the original harmonies.

</details>

### Tests

```powershell
# Engine, audio device and video
ctest --preset release

# Bridge with the real audio device, muted
& $godot --headless --path godot --script res://tests/audio_bridge_check.gd

# Canvas gestures; can be limited to some groups
& $godot --headless --path godot --script res://tests/main_canvas_check.gd -- --only=trazos,arco,gotas
```

`ctest` passes 70 out of 70: 68 for the engine, one for the audio device and one for video. Among other things, they cover tuning, clicks, clipping, zero allocations on the audio thread and output that does not change with block size. They also leave several `.wav` files in `out/` for listening.

Separately, 31 groups of checks simulate gestures on the canvas. Without `--headless`, they also check the shaders on the GPU.

## License

The source code is released under the [MIT License](LICENSE). It does not cover the artwork in [`godot/art/`](godot/art/LICENSE.txt), the scripts that draw it in [`tools/art/`](tools/art/LICENSE.txt), the images in `docs/media/` or the demo video: all rights reserved.

It uses [Godot](https://godotengine.org) and [godot-cpp](https://github.com/godotengine/godot-cpp) (MIT), [miniaudio](https://miniaud.io) (public domain or MIT-0) and the Nunito font ([OFL](godot/fonts/OFL.txt)), which keep their own licenses. Instrument timbres were tuned by measuring CC0 recordings, which are not included. Full notices are in [`THIRD_PARTY_NOTICES.md`](THIRD_PARTY_NOTICES.md).
