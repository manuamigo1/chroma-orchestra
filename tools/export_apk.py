"""Hace el APK para Android.

    python tools/export_apk.py                   out/chroma_pruebas.apk: con las escenas importadas, solo para la tablet propia
    python tools/export_apk.py --without-scenes  out/chroma_orchestra.apk: el que se puede repartir

Antes: cmake --preset android-arm64 && cmake --build --preset android

Exporta desde una copia del proyecto, fuera del repositorio, con las escenas de <Documentos>/Chroma Orchestra/scenes dentro.
Esas escenas salen de un pack con licencia: ese APK no se versiona ni se comparte. El otro lleva solo las armonías propias
(godot/harmonies/), y no se da por bueno si dentro hay cualquier otra.
La copia se conserva entre dos usos, para no volver a importar las imágenes.
"""

import argparse
import re
import shutil
import subprocess
import sys
import tempfile
import zipfile
from pathlib import Path

from import_progressions import documents_folder, enclosing_repository

ROOT = Path(__file__).resolve().parent.parent
GODOT = Path("C:/Tools/Godot/Godot_v4.8-stable_win64_console.exe")
LIBRARY = "bin/libchroma.android.template_debug.arm64.so"
PRESET = "Pruebas en la tablet"
SCENES = "escenas_privadas"  # Como SCENES en godot/scripts/tablet.gd
OWN = "harmonies"
OUT = ROOT / "out/chroma_pruebas.apk"
PUBLIC = ROOT / "out/chroma_orchestra.apk"
SKIPPED = {".godot", "tests"}


def run_godot(stage, *arguments):
    done = subprocess.run([str(GODOT), "--headless", "--path", str(stage), *arguments],
                          capture_output=True, text=True, encoding="utf-8", errors="replace", timeout=540)
    return done.returncode, done.stdout + done.stderr


def copy_project(stage):
    """Deja en `stage` el proyecto tal como está ahora, sin tocar lo que Godot ya haya importado allí."""
    source = ROOT / "godot"
    wanted = set()
    for path in source.rglob("*"):
        relative = path.relative_to(source)
        if relative.parts[0] in SKIPPED or path.is_dir() or path.suffix == ".pdb":
            continue
        wanted.add(relative)
        target = stage / relative
        if path.suffix == ".import" and target.exists():
            continue  # El de la copia lleva además las texturas de Android
        if not target.exists() or target.read_bytes() != path.read_bytes():
            target.parent.mkdir(parents=True, exist_ok=True)
            shutil.copyfile(path, target)
    for path in list(stage.rglob("*")):
        relative = path.relative_to(stage)
        if path.is_file() and relative.parts[0] not in {".godot", SCENES} and relative not in wanted:
            path.unlink()
    project = stage / "project.godot"
    text = project.read_text(encoding="utf-8")
    project.write_text(text.replace("[rendering]\n", "[rendering]\n\ntextures/vram_compression/import_etc2_astc=true"), encoding="utf-8")
    shutil.copyfile(ROOT / "tools/android/export_presets.cfg", stage / "export_presets.cfg")


def copy_scenes(stage, wanted):
    folder = stage / SCENES
    shutil.rmtree(folder, ignore_errors=True)
    if not wanted:
        return 0
    folder.mkdir()
    scenes = sorted((documents_folder() / "Chroma Orchestra/scenes").glob("*.chroma-scene"))
    for scene in scenes:
        shutil.copyfile(scene, folder / scene.name)
    return len(scenes)


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--without-scenes", action="store_true", help="el que se puede repartir: solo con las armonías propias")
    options = parser.parse_args()
    if not (ROOT / "godot" / LIBRARY).exists():
        sys.exit(f"Falta godot/{LIBRARY}: cmake --build --preset android")
    stage = Path(tempfile.gettempdir()).resolve() / "chroma_apk"
    if enclosing_repository(stage):
        sys.exit(f"{stage} está dentro de un repositorio: las escenas no pueden pasar por ahí")
    stage.mkdir(exist_ok=True)
    copy_project(stage)
    count = copy_scenes(stage, not options.without_scenes)
    if count == 0 and not options.without_scenes:
        sys.exit("No hay escenas en <Documentos>/Chroma Orchestra/scenes")

    # Registra la extensión e importa las imágenes. Con --import, Godot 4.8 se cierra con un fallo (CLAUDE.md).
    code, log = run_godot(stage, "--editor", "--quit-after", "300")
    if code != 0:
        sys.exit(f"Godot no ha podido preparar la copia ({code}):\n{log[-4000:]}")
    out = PUBLIC if options.without_scenes else OUT
    out.parent.mkdir(exist_ok=True)
    out.unlink(missing_ok=True)
    code, log = run_godot(stage, "--export-debug", PRESET, str(out))
    problems = [line for line in log.splitlines() if re.search(r"error|warning", line, re.IGNORECASE)]
    if problems:
        print("\n".join(problems))
    if code != 0 or not out.exists():
        sys.exit(f"Godot no ha podido exportar ({code}):\n{log[-4000:]}")
    with zipfile.ZipFile(out) as apk:
        names = apk.namelist()
        scenes = [name for name in names if name.endswith(".chroma-scene")]
        derived = [name for name in scenes if b"pack con licencia" in apk.read(name)]
    private = [name for name in scenes if f"/{OWN}/" not in name]
    own = len(list((ROOT / "godot" / OWN).glob("*.chroma-scene")))
    libraries = [name for name in names if name.endswith(".so")]
    if len(private) != count or len(scenes) - count != own or not any("libchroma" in name for name in libraries):
        sys.exit(f"El APK no está completo: {len(private)} escenas de {count}, {len(scenes)} en total, {libraries}")
    if options.without_scenes and (private or derived):
        out.unlink()
        sys.exit(f"El APK llevaba escenas del pack y se ha borrado: {private or derived}")
    print(f"{out} ({out.stat().st_size / 1e6:.0f} MB, {count} escenas importadas y {own} propias, {', '.join(libraries)})")


if __name__ == "__main__":
    main()
