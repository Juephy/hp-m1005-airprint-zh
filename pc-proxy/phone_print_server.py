# -*- coding: utf-8 -*-
"""Tiny LAN web uploader: phone browser -> 600 dpi print on HP M1005.

The page is served on TCP 8080. Uploaded images are auto-rotated, fitted to
A4 with 8 mm margins, rendered by the Windows HP LaserJet M1005 Class Driver
at 600 dpi, normalized by m1005_raw_proxy and sent to the ESP32 RAW bridge.
"""
import io
import os
import re
import socket
import subprocess
import sys
import threading
import time
import traceback
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

PRINTER_NAME = "HP M1005 ESP32 RAW9100"
LISTEN_PORT = 8080
MAX_UPLOAD = 60 * 1024 * 1024
PRINT_PS1 = os.path.join(os.path.dirname(os.path.abspath(__file__)), "print_image.ps1")
SPOOL_DIR = os.path.join(os.path.dirname(os.path.abspath(__file__)), "phone_spool")
LOG_PATH = os.path.join(os.path.dirname(os.path.abspath(__file__)), "phone_print.log")
POWERSHELL = r"C:\Windows\System32\WindowsPowerShell\v1.0\powershell.exe"

PRINT_LOCK = threading.Lock()
DRY_RUN = "--dry-run" in sys.argv

PAGE = """<!doctype html>
<html lang="zh-CN"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<title>M1005 手机打印 600dpi</title>
<style>
body{font-family:system-ui,-apple-system,"Microsoft YaHei",sans-serif;margin:0;padding:24px;background:#f4f6f8;color:#1c2733}
.card{max-width:460px;margin:0 auto;background:#fff;border-radius:14px;padding:22px;box-shadow:0 4px 20px rgba(0,0,0,.08)}
h1{font-size:20px;margin:0 0 8px}
p{line-height:1.55;color:#4a5967;font-size:14px;margin:8px 0}
input[type=file]{width:100%;padding:14px 10px;border:1px dashed #9fb0c0;border-radius:10px;box-sizing:border-box;background:#fafcff;font-size:15px}
button{width:100%;margin-top:16px;padding:14px;border:0;border-radius:10px;background:#1467c9;color:#fff;font-size:16px;font-weight:600}
button:active{background:#0f55a8}
.tip{font-size:12px;color:#7a8998;margin-top:14px}
.msg{padding:14px;border-radius:10px;margin-top:14px;font-size:14px;line-height:1.6}
.ok{background:#e8f7ec;color:#176b33}.err{background:#fdecec;color:#a12626}
a{color:#1467c9;text-decoration:none}
</style></head><body><div class="card">
<h1>HP M1005 手机打印（600dpi）</h1>
<p>选择手机相册中的照片或直接拍照，上传后由电脑以 600dpi 原生 XQX 打印到 A4 纸。</p>
<form method="post" action="/print" enctype="multipart/form-data">
<input type="file" name="photo" accept="image/*" required>
<button type="submit">上传并打印</button>
</form>
<div class="tip">支持 JPG / PNG / HEIC（若浏览器可解码）。图片自动旋转并铺满 A4 可打印区域，四周留 8mm 白边。打印期间请勿关闭电脑。</div>
__MSG__
</div></body></html>"""


def log(msg):
    try:
        stamp = time.strftime("%Y-%m-%d %H:%M:%S")
        with open(LOG_PATH, "a", encoding="utf-8") as f:
            f.write("[%s] %s\n" % (stamp, msg))
    except Exception:
        pass


def html_page(msg_class="", msg_text=""):
    msg = ""
    if msg_text:
        msg = '<div class="msg %s">%s</div>' % (msg_class, msg_text)
    return (PAGE.replace("__MSG__", msg)).encode("utf-8")


def extract_photo(body, content_type):
    m = re.search(r'boundary=([^;]+)', content_type, re.I)
    if not m:
        return None
    boundary = m.group(1).strip().strip('"').encode("latin-1")
    delim = b"--" + boundary
    for part in body.split(delim):
        if b"Content-Disposition" not in part:
            continue
        head, sep, data = part.partition(b"\r\n\r\n")
        if not sep:
            continue
        if b'name="photo"' not in head and b"name=photo" not in head:
            continue
        if data.endswith(b"\r\n"):
            data = data[:-2]
        if data:
            return data
    return None


def prepare_image(raw):
    from PIL import Image, ImageOps
    os.makedirs(SPOOL_DIR, exist_ok=True)
    with Image.open(io.BytesIO(raw)) as im:
        im = ImageOps.exif_transpose(im)
        if im.mode in ("RGBA", "LA", "P"):
            im = im.convert("RGBA")
            bg = Image.new("RGB", im.size, (255, 255, 255))
            bg.paste(im, mask=im.split()[-1])
            im = bg
        else:
            im = im.convert("RGB")
        w, h = im.size
        max_edge = 6800
        if max(w, h) > max_edge:
            r = max_edge / float(max(w, h))
            im = im.resize((max(1, int(w * r)), max(1, int(h * r))), Image.LANCZOS)
        path = os.path.join(SPOOL_DIR, "phone_%d.png" % int(time.time() * 1000))
        im.save(path, "PNG", optimize=False, compress_level=3)
        return path


def print_photo(path):
    if DRY_RUN:
        return True, "dry-run"
    cmd = [
        POWERSHELL, "-NoProfile", "-ExecutionPolicy", "Bypass",
        "-File", PRINT_PS1,
        "-ImagePath", path,
        "-PrinterName", PRINTER_NAME,
    ]
    flags = 0x08000000 if os.name == "nt" else 0  # CREATE_NO_WINDOW
    r = subprocess.run(cmd, capture_output=True, text=True, timeout=300,
                       creationflags=flags)
    if r.returncode == 0:
        return True, ""
    err = (r.stderr or r.stdout or "print failed").strip()
    return False, err[-800:]


def my_ips():
    ips = set()
    try:
        s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        s.connect(("192.168.110.207", 9100))
        ips.add(s.getsockname()[0])
        s.close()
    except Exception:
        pass
    return sorted(ips)


class Handler(BaseHTTPRequestHandler):
    server_version = "M1005Photo/1.0"

    def log_message(self, fmt, *args):
        log("HTTP " + (fmt % args))

    def send_html(self, code, body):
        self.send_response(code)
        self.send_header("Content-Type", "text/html; charset=utf-8")
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Cache-Control", "no-store")
        self.end_headers()
        self.wfile.write(body)

    def do_GET(self):
        if self.path in ("/", "/index.html"):
            self.send_html(200, html_page())
        elif self.path == "/health":
            data = b"ok"
            self.send_response(200)
            self.send_header("Content-Length", str(len(data)))
            self.end_headers()
            self.wfile.write(data)
        else:
            self.send_html(404, html_page("err", "页面不存在。"))

    def do_POST(self):
        if self.path != "/print":
            self.send_html(404, html_page("err", "页面不存在。"))
            return
        try:
            length = int(self.headers.get("Content-Length", "0"))
        except ValueError:
            length = 0
        if length <= 0 or length > MAX_UPLOAD:
            self.send_html(400, html_page("err", "文件为空或超过 60MB 限制。"))
            return
        ctype = self.headers.get("Content-Type", "")
        body = self.rfile.read(length)
        raw = extract_photo(body, ctype)
        if not raw:
            self.send_html(400, html_page("err", "没有收到图片，请重新选择。"))
            return
        tmp = None
        try:
            tmp = prepare_image(raw)
            client = self.client_address[0]
            log("upload from %s: %d bytes -> %s" % (client, len(raw), os.path.basename(tmp)))
            with PRINT_LOCK:
                started = time.time()
                ok, err = print_photo(tmp)
                elapsed = time.time() - started
            if ok:
                log("print OK in %.1fs (%s)" % (elapsed, "dry-run" if DRY_RUN else PRINTER_NAME))
                msg = "已发送到打印机，用时 %.0f 秒。请到打印机取纸。<br><a href='/'>继续打印下一张</a>" % elapsed
                self.send_html(200, html_page("ok", msg))
            else:
                log("print FAILED: " + err)
                self.send_html(500, html_page("err", "打印失败：" + err.replace("<", "&lt;")[:300] + "<br><a href='/'>返回重试</a>"))
        except Exception as exc:
            log("upload error: " + traceback.format_exc().replace("\n", " | "))
            self.send_html(500, html_page("err", "处理失败：" + str(exc)[:200] + "<br><a href='/'>返回重试</a>"))
        finally:
            if tmp and os.path.exists(tmp):
                try:
                    os.remove(tmp)
                except OSError:
                    pass


def main():
    os.makedirs(SPOOL_DIR, exist_ok=True)
    try:
        srv = ThreadingHTTPServer(("0.0.0.0", LISTEN_PORT), Handler)
    except OSError:
        return 0
    log("phone print server listening on 0.0.0.0:%d, ips=%s" % (LISTEN_PORT, ",".join(my_ips())))
    try:
        srv.serve_forever()
    except KeyboardInterrupt:
        pass
    return 0


if __name__ == "__main__":
    sys.exit(main())
