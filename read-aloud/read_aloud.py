"""Read selected text aloud: Kokoro (local) for English, edge-tts (online) for Indonesian.

  read-aloud            toggle: read the selected text, or stop if already reading
  read-aloud stop       stop reading
  read-aloud say TEXT   read TEXT
  read-aloud file PATH  read a file (markdown is cleaned first)
  read-aloud status     print what the helper is doing

A background helper keeps the Kokoro model in memory so the next read starts fast.
It exits by itself after IDLE_EXIT seconds without use.
"""
import asyncio
import json
import os
import queue
import re
import socket
import subprocess
import sys
import threading
import time
import tomllib
from pathlib import Path

HOME = Path(__file__).resolve().parent
SOCK = Path(os.environ.get("XDG_RUNTIME_DIR", "/tmp")) / "read-aloud.sock"
STATE_FILE = SOCK.with_suffix(".state")
CONFIG = Path.home() / ".config/read-aloud/config.toml"
IDLE_EXIT = 30 * 60
DEFAULTS = {
    "english_engine": "kokoro",
    "kokoro_model": "kokoro-v1.0.onnx",
    "kokoro_voice": "af_heart",
    "kokoro_speed": 1.0,
    "edge_voice_en": "en-US-AvaMultilingualNeural",
    "edge_voice_id": "id-ID-GadisNeural",
    "edge_rate": "+0%",
}

ID_WORDS = set("""yang dan di ke dari untuk dengan ini itu tidak adalah akan pada karena juga bisa ada atau sudah
kita kami saya kamu mereka dalam oleh sebagai lebih harus jadi agar tapi tetapi seperti sangat masih belum hanya
bagaimana kenapa apa siapa dimana kapan setiap semua banyak sedikit batu tambang bijih kadar terowongan""".split())


def config():
    cfg = dict(DEFAULTS)
    if CONFIG.exists():
        cfg.update(tomllib.loads(CONFIG.read_text()))
    return cfg


# ---------- text ----------

def clean(text):
    """Turn markdown / copied web text into plain sentences that sound right."""
    t = re.sub(r"<!--.*?-->", " ", text, flags=re.S)
    t = re.sub(r"```.*?```", " ", t, flags=re.S)
    t = re.sub(r"!\[\[[^\]]*\]\]|!\[[^\]]*\]\([^)]*\)", " ", t)
    t = re.sub(r"\[\[([^\]|]*\|)?([^\]]*)\]\]", r"\2", t)
    t = re.sub(r"\[([^\]]*)\]\([^)]*\)", r"\1", t)
    t = re.sub(r"https?://\S+", " ", t)
    t = re.sub(r"<[^>]+>", " ", t)
    lines = []
    for line in t.splitlines():
        line = re.sub(r"^\s*(>\s*)+", "", line)
        line = re.sub(r"^\s*\[![\w-]+\][-+]?\s*", "", line)
        if re.fullmatch(r"\s*\|?[\s:|-]+\|?\s*", line) and "-" in line:
            continue
        if line.strip().startswith("|"):
            line = ", ".join(c.strip() for c in line.strip().strip("|").split("|") if c.strip())
        heading = re.match(r"^\s*#{1,6}\s+(.*)", line)
        if heading:
            line = heading.group(1)
        line = re.sub(r"^\s*[-*+]\s+(\[[ xX]\]\s*)?", "", line)
        line = re.sub(r"[*_`~]{1,3}", "", line)
        line = re.sub(r"[─│┌┐└┘├┤┬┴┼═║╔╗╚╝▲▼►◄█▏▎▍▌▋▊▉░▒▓]+", " ", line)
        line = line.replace("→", ", then ").replace("←", " ").replace("≈", "about ").replace("×", " times ")
        line = re.sub(r"[✅❌🟡🔧➕➖🔁💡🔍💭✍️❓📌📥🧠🌅🌙📓💻⏭↩↺▶⏸🖍🔊⚠️·•]", " ", line)
        line = re.sub(r"\s+", " ", line).strip()
        line = re.sub(r"\s+([,.;:!?])", r"\1", line)
        if line:
            # A heading or list line without an end mark still needs a pause.
            lines.append(line if line[-1] in ".!?:;," else line + ".")
    return " ".join(lines)


def is_indonesian(text):
    words = re.findall(r"[a-zA-Z]+", text.lower())
    if not words:
        return False
    return sum(w in ID_WORDS for w in words) / len(words) > 0.08


def cpu_busy():
    """Kokoro falls far behind real time when the CPU is already loaded (measured: 1.6x idle, 0.2x busy)."""
    return os.getloadavg()[0] > 0.6 * (os.cpu_count() or 4)


def chunks(text, first=70, size=320):
    """Split into sentence groups. The first one is short so speech starts quickly."""
    sentences = re.split(r"(?<=[.!?;:])\s+", text)
    out, cur, limit = [], "", first
    for s in sentences:
        if cur and len(cur) + len(s) > limit:
            out.append(cur)
            cur, limit = "", size
        cur = f"{cur} {s}".strip()
    if cur:
        out.append(cur)
    return out


# ---------- helper (daemon) ----------

class Reader:
    @property
    def state(self):
        return self._state

    @state.setter
    def state(self, value):
        # The bar widget reads this file instead of starting Python every few seconds.
        self._state = value
        try:
            STATE_FILE.write_text(value)
        except OSError:
            pass

    def __init__(self):
        self.kokoro = None
        self.player = None
        self.cancel = threading.Event()
        self.thread = None
        self.state = "idle"
        self.last_used = time.time()
        self.note_id = None

    def notify(self, body, close=False):
        try:
            if close:
                if self.note_id:
                    subprocess.run(["notify-send", "-r", self.note_id, "-t", "1", "Read aloud", "done"], check=False)
                return
            args = ["notify-send", "-p", "-t", "4000", "-a", "read-aloud"]
            if self.note_id:
                args += ["-r", self.note_id]
            r = subprocess.run(args + ["🔊 Read aloud", body], capture_output=True, text=True, check=False)
            self.note_id = r.stdout.strip() or self.note_id
        except FileNotFoundError:
            pass

    def busy(self):
        return self.thread is not None and self.thread.is_alive()

    def stop(self):
        self.cancel.set()
        if self.player and self.player.poll() is None:
            self.player.kill()
        if self.thread:
            self.thread.join(timeout=5)
        self.state = "idle"

    def say(self, text):
        self.stop()
        self.cancel.clear()
        self.last_used = time.time()
        self.thread = threading.Thread(target=self.run, args=(text,), daemon=True)
        self.thread.start()

    def run(self, text):
        cfg = config()
        text = clean(text)
        if not text:
            self.notify("Nothing selected. Select some text first.")
            return
        try:
            if is_indonesian(text):
                self.state = "reading (Indonesian, edge-tts)"
                self.notify("Membaca (Indonesia)… press the hotkey again to stop")
                if not self.edge(text, cfg["edge_voice_id"], cfg) and not self.cancel.is_set():
                    self.notify("No internet: Indonesian needs edge-tts (online).")
            elif cfg["english_engine"] == "edge" or (cfg["english_engine"] == "auto" and cpu_busy()):
                self.state = "reading (English, edge-tts)"
                self.notify("Reading… press the hotkey again to stop")
                if not self.edge(text, cfg["edge_voice_en"], cfg) and not self.cancel.is_set():
                    self.state = "reading (English, Kokoro offline)"
                    self.notify("No internet: reading with the offline voice (slower)…")
                    self.local(text, cfg)
            else:
                self.state = "reading (English, Kokoro)"
                self.notify("Reading… press the hotkey again to stop")
                self.local(text, cfg)
        except Exception as e:
            self.notify(f"Error: {e}")
        finally:
            self.state = "idle"
            self.last_used = time.time()
            if not self.cancel.is_set():
                self.notify("", close=True)

    def local(self, text, cfg):
        if self.kokoro is None:
            from kokoro_onnx import Kokoro
            self.kokoro = Kokoro(str(HOME / cfg["kokoro_model"]), str(HOME / "voices-v1.0.bin"))
        self.player = subprocess.Popen(
            ["pw-cat", "--playback", "--raw", "--format", "f32", "--rate", "24000", "--channels", "1", "-"],
            stdin=subprocess.PIPE, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        # Make the next piece while the current one plays.
        q = queue.Queue(maxsize=2)

        def produce():
            for part in chunks(text):
                if self.cancel.is_set():
                    break
                samples, _ = self.kokoro.create(part, voice=cfg["kokoro_voice"], speed=float(cfg["kokoro_speed"]), lang="en-us")
                q.put(samples.astype("float32").tobytes())
            q.put(None)

        threading.Thread(target=produce, daemon=True).start()
        while not self.cancel.is_set():
            data = q.get()
            if data is None:
                break
            try:
                self.player.stdin.write(data)
                self.player.stdin.flush()
            except (BrokenPipeError, ValueError):
                break
        if self.player.poll() is None and not self.cancel.is_set():
            self.player.stdin.close()
            self.player.wait()

    def edge(self, text, voice, cfg):
        """Stream from edge-tts into mpv. Returns False when no audio came (e.g. no internet)."""
        import edge_tts
        got = False

        async def stream():
            nonlocal got
            com = edge_tts.Communicate(text, voice, rate=cfg["edge_rate"])
            async for chunk in com.stream():
                if self.cancel.is_set():
                    return
                if chunk["type"] != "audio":
                    continue
                if not got:
                    self.player = subprocess.Popen(
                        ["mpv", "--no-video", "--really-quiet", "--no-terminal", "--cache=no", "-"],
                        stdin=subprocess.PIPE)
                    got = True
                self.player.stdin.write(chunk["data"])
                self.player.stdin.flush()

        try:
            asyncio.run(stream())
        except (BrokenPipeError, ValueError):
            return True
        except Exception:
            if not got:
                return False
        if got and self.player.poll() is None and not self.cancel.is_set():
            self.player.stdin.close()
            self.player.wait()
        return got


def serve():
    if SOCK.exists():
        SOCK.unlink()
    srv = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
    srv.bind(str(SOCK))
    srv.listen(4)
    srv.settimeout(30)
    reader = Reader()
    while True:
        try:
            conn, _ = srv.accept()
        except socket.timeout:
            if not reader.busy() and time.time() - reader.last_used > IDLE_EXIT:
                break
            continue
        with conn:
            msg = json.loads(conn.makefile().readline() or "{}")
            cmd = msg.get("cmd")
            if cmd == "toggle" and reader.busy():
                reader.stop()
                reply = "stopped"
            elif cmd in ("toggle", "say"):
                reader.say(msg.get("text", ""))
                reply = "reading"
            elif cmd == "stop":
                reader.stop()
                reply = "stopped"
            elif cmd == "status":
                reply = reader.state if reader.busy() else "idle"
            elif cmd == "quit":
                reader.stop()
                conn.sendall(b"bye\n")
                break
            else:
                reply = "unknown command"
            conn.sendall((reply + "\n").encode())
    srv.close()
    SOCK.unlink(missing_ok=True)
    STATE_FILE.unlink(missing_ok=True)


# ---------- client ----------

def send(msg, start=True):
    for attempt in range(60):
        try:
            with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as s:
                s.connect(str(SOCK))
                s.sendall((json.dumps(msg) + "\n").encode())
                return s.makefile().readline().strip()
        except (FileNotFoundError, ConnectionRefusedError):
            if not start:
                return "not running"
            if attempt == 0:
                subprocess.Popen([sys.executable, __file__, "--serve"], start_new_session=True,
                                 stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
            time.sleep(0.1)
    return "the helper did not start"


def selection():
    for args in (["wl-paste", "--primary", "--no-newline"], ["wl-paste", "--no-newline"]):
        r = subprocess.run(args, capture_output=True, text=True, check=False)
        if r.returncode == 0 and r.stdout.strip():
            return r.stdout
    return ""


def main(argv):
    cmd = argv[0] if argv else "toggle"
    if cmd == "--serve":
        serve()
    elif cmd == "toggle":
        if send({"cmd": "status"}, start=False).startswith("reading"):
            print(send({"cmd": "stop"}))
        else:
            print(send({"cmd": "say", "text": selection()}))
    elif cmd == "say":
        print(send({"cmd": "say", "text": " ".join(argv[1:])}))
    elif cmd == "file":
        print(send({"cmd": "say", "text": Path(argv[1]).read_text()}))
    elif cmd in ("stop", "status", "quit"):
        print(send({"cmd": cmd}, start=False))
    elif cmd == "clean":
        print(clean(Path(argv[1]).read_text() if len(argv) > 1 else sys.stdin.read()))
    else:
        print(__doc__)


if __name__ == "__main__":
    main(sys.argv[1:])
