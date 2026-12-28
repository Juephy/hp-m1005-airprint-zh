# -*- coding: utf-8 -*-
"""Local RAW-9100 relay for HP LaserJet M1005 on ESP32 AirPrint bridge.

Windows' inbox HP LaserJet M1005 Class Driver emits XQX with two quirks that
the M1005 silently ignores:
  * page header 0x20000006=4 (manual feed) instead of 7 (auto), 0x20000000=0
    instead of 1 (plain paper);
  * every 64 KiB JBIG block repeats the 20-byte BIH and the "first block" flag,
    while the printer expects later blocks to carry 0x40000003=1 instead.
This relay buffers one Windows print job, rewrites the XQX framing to the
canonical foo2xqx / firmware layout, and forwards it to the ESP32 at :9100.
"""
import os
import socket
import struct
import sys
import time
import traceback

LISTEN_HOST = "127.0.0.1"
LISTEN_PORT = 19101
PRINTER_IP = "192.168.110.207"
PRINTER_PORT = 9100

MARK = b"\x1b%-12345X,XQX"
FW_PRE = (
    b"\x1b%-12345X@PJL JOB\n"
    b"@PJL SET JAMRECOVERY=OFF\n"
    b"@PJL SET DENSITY=3\n"
    b"@PJL SET ECONOMODE=OFF\n"
    b"@PJL SET RET=MEDIUM\n"
    b"@PJL INFO STATUS\n"
    b"@PJL USTATUS DEVICE = ON\n"
    b"@PJL USTATUS JOB = ON\n"
    b"@PJL USTATUS PAGE = ON\n"
    b"@PJL USTATUS TIMED = 30\n"
    b'@PJL SET JOBATTR="JobAttr4=20261212000000"\x00'
    + MARK
)
FW_TAIL = b"\x1b%-12345X@PJL EOJ\n\x1b%-12345X"

if getattr(sys, "frozen", False):
    DIR = os.path.dirname(os.path.abspath(sys.executable))
else:
    DIR = os.path.dirname(os.path.abspath(__file__))
LOG_PATH = os.path.join(DIR, "m1005_raw_proxy.log")


def log(msg):
    try:
        stamp = time.strftime("%Y-%m-%d %H:%M:%S")
        with open(LOG_PATH, "a", encoding="utf-8") as f:
            f.write("[%s] %s\n" % (stamp, msg))
    except Exception:
        pass


def emit_items(typ, items):
    out = bytearray(struct.pack(">II", typ, len(items)))
    for key, val in items:
        out += struct.pack(">II", key, len(val))
        out += val
    return bytes(out)


def read_items(data, pos, count):
    items = []
    for _ in range(count):
        if pos + 8 > len(data):
            raise ValueError("truncated item header")
        key, ln = struct.unpack(">II", data[pos:pos + 8])
        pos += 8
        if ln > len(data) - pos:
            raise ValueError("truncated item value")
        items.append((key, data[pos:pos + ln]))
        pos += ln
    return items, pos


def normalize(data):
    """Rewrite a Windows HP M1005 XQX job into firmware-compatible framing.
    Returns the original bytes unchanged if the stream is not XQX."""
    start = data.find(MARK)
    if start < 0:
        return data
    pos = start + len(MARK)
    out = bytearray(FW_PRE)
    block_index = 0
    try:
        while pos + 8 <= len(data):
            typ, cnt = struct.unpack(">II", data[pos:pos + 8])
            pos += 8
            if typ in (1, 3, 5):
                items, pos = read_items(data, pos, cnt)
                if typ == 3:
                    block_index = 0
                    fixed = []
                    for key, val in items:
                        if key == 0x20000006 and len(val) == 4:
                            val = struct.pack(">I", 7)   # DMBIN_AUTO
                        elif key == 0x20000000 and len(val) == 4:
                            val = struct.pack(">I", 1)   # DMMEDIA_PLAIN
                        fixed.append((key, val))
                    items = fixed
                elif typ == 5:
                    if block_index == 0:
                        # keep first-block attributes including the 20-byte BIH
                        fixed = [(k, struct.pack(">I", 64) if k == 0x80000000 and len(v) == 4 else v)
                                 for k, v in items]
                        items = fixed
                    else:
                        items = [
                            (0x80000000, struct.pack(">I", 48)),
                            (0x40000000, struct.pack(">I", 0)),
                            (0x40000003, struct.pack(">I", 1)),
                            (0x80000001, struct.pack(">I", 0xDEADBEEF)),
                        ]
                    block_index += 1
                out += emit_items(typ, items)
            elif typ == 7:
                if cnt > len(data) - pos:
                    raise ValueError("truncated JBIG data")
                out += struct.pack(">II", typ, cnt)
                out += data[pos:pos + cnt]
                pos += cnt
            elif typ in (2, 4, 6):
                out += struct.pack(">II", typ, 0)
                if typ == 2:
                    out += FW_TAIL
                    return bytes(out)
            else:
                return data
        out += FW_TAIL
        return bytes(out)
    except Exception:
        return data


def recv_all(conn):
    chunks = []
    total = 0
    conn.settimeout(60)
    while True:
        try:
            buf = conn.recv(65536)
        except socket.timeout:
            break
        if not buf:
            break
        chunks.append(buf)
        total += len(buf)
        if total > 256 * 1024 * 1024:
            break
    return b"".join(chunks)


def forward(payload):
    with socket.create_connection((PRINTER_IP, PRINTER_PORT), 15) as s:
        s.settimeout(60)
        s.sendall(payload)
        try:
            s.shutdown(socket.SHUT_WR)
        except OSError:
            pass


def handle(conn, addr):
    try:
        raw = recv_all(conn)
    finally:
        try:
            conn.close()
        except OSError:
            pass
    if not raw:
        return
    out = normalize(raw)
    rewritten = len(out) != len(raw) or out != raw
    try:
        forward(out)
        log("job from %s: recv %d -> send %d%s OK" % (
            addr[0], len(raw), len(out), "" if rewritten else " (passthrough)"))
    except Exception as exc:
        log("job from %s: recv %d -> send %d FAILED: %s" % (
            addr[0], len(raw), len(out), exc))


def main():
    # Single instance: if the port is already taken, exit quietly.
    srv = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
    try:
        if os.name != "nt":
            srv.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
        srv.bind((LISTEN_HOST, LISTEN_PORT))
        srv.listen(8)
    except OSError:
        return 0
    log("listening on %s:%d -> %s:%d" % (LISTEN_HOST, LISTEN_PORT, PRINTER_IP, PRINTER_PORT))
    while True:
        try:
            conn, addr = srv.accept()
            handle(conn, addr)
        except Exception:
            log("listener error: " + traceback.format_exc().replace("\n", " | "))
            time.sleep(1)


if __name__ == "__main__":
    if len(sys.argv) >= 2 and sys.argv[1] == "--check":
        # offline self-test: normalize capture_raw.bin on stdout
        sys.stdout.buffer.write(normalize(open(sys.argv[2], "rb").read()))
    else:
        sys.exit(main())
