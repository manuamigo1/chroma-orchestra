"""Pinta las ilustraciones de Chroma Orchestra (tools/art/*.js) y las guarda en godot/art/.

    python tools/bake_art.py                 todo
    python tools/bake_art.py tags creatures  solo esas: grains, cover, tags, creatures, hills, bar o icon

El dibujo se hace con el Canvas 2D de Chrome, sin ventana y en un perfil temporal. Solo hace falta
repetirlo si cambia algún archivo de tools/art/; el resultado se versiona.
"""
import functools
import http.server
import pathlib
import shutil
import subprocess
import sys
import tempfile
import threading

HERE = pathlib.Path(__file__).resolve().parent
OUT = HERE.parent / "godot" / "art"
SCRIPTS = ["art.js", "biomes.js", "cover.js", "papers.js", "bake.js"]
BROWSERS = [r"C:\Program Files\Google\Chrome\Application\chrome.exe",
            r"C:\Program Files (x86)\Microsoft\Edge\Application\msedge.exe"]
TIMEOUT = 170  # s


class Handler(http.server.BaseHTTPRequestHandler):
    def __init__(self, page, finished, *args):
        self.page, self.finished = page, finished
        super().__init__(*args)

    def _reply(self, status, body=b""):
        self.send_response(status)
        self.send_header("Content-Type", "text/html; charset=utf-8")
        self.end_headers()
        self.wfile.write(body)

    def do_GET(self):
        self._reply(200, self.page if self.path.split("?")[0] == "/" else b"")

    def do_POST(self):
        body = self.rfile.read(int(self.headers["Content-Length"]))
        name = self.path.removeprefix("/art/")
        if name == "fin":
            self._reply(200)
            self.finished.append(body.decode())
            return
        target = (OUT / name).resolve()
        if OUT not in target.parents:
            self._reply(403)
            return
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_bytes(body)
        print(f"  {name}: {len(body) // 1024} KB")
        self._reply(200)

    def log_message(self, *args):
        pass


def main() -> int:
    browser = next((b for b in BROWSERS if pathlib.Path(b).exists()), None)
    if browser is None:
        print("Hace falta Chrome o Edge.")
        return 1
    page = "<!DOCTYPE html><meta charset='utf-8'>" + "".join(
        f"<script>\n{(HERE / 'art' / name).read_text(encoding='utf-8')}</script>" for name in SCRIPTS)
    finished: list[str] = []
    server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), functools.partial(Handler, page.encode(), finished))
    threading.Thread(target=server.serve_forever, daemon=True).start()
    profile = tempfile.mkdtemp(prefix="chroma_art_")
    url = f"http://127.0.0.1:{server.server_port}/?only={','.join(sys.argv[1:])}"
    process = subprocess.Popen([browser, "--headless=new", f"--user-data-dir={profile}", "--no-first-run",
                                "--disable-extensions", "--force-color-profile=srgb", url],
                               stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    try:
        for _ in range(TIMEOUT * 10):
            if finished or process.poll() is not None:
                break
            threading.Event().wait(0.1)
    finally:
        process.terminate()
        process.wait()
        server.shutdown()
        shutil.rmtree(profile, ignore_errors=True)
    print(finished[0] if finished else "El navegador no ha terminado.")
    return 0 if finished and not finished[0].startswith("ERROR") else 1


if __name__ == "__main__":
    sys.exit(main())
