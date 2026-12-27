#!/usr/bin/env python3
"""Box side of the #8 ceiling experiments. Accepts any number of dialer connections, concurrently; on each
it requests byte ranges for --seconds with two requests in flight (so round-trip gaps don't cap the
measurement), then prints one JSON line for that connection. Holds no secret. Stdlib only.

  python3 sink_server.py --port 6006 --key spike/256m.bin --wrap 256M --chunk 8M --seconds 15
"""
import argparse
import json
import socket
import sys
import threading
import time

UNITS = {"K": 1 << 10, "M": 1 << 20, "G": 1 << 30}
out_lock = threading.Lock()


def size(s: str) -> int:
    s = s.strip().upper()
    return int(float(s[:-1]) * UNITS[s[-1]]) if s[-1] in UNITS else int(s)


class Wire:
    """Line and payload reads on one socket, with recv_into a reused buffer (low CPU per byte)."""

    def __init__(self, s: socket.socket):
        self.s, self.buf, self.scratch = s, bytearray(), bytearray(4 << 20)

    def line(self) -> str:
        while b"\n" not in self.buf:
            d = self.s.recv(65536)
            if not d:
                raise EOFError("dialer closed")
            self.buf += d
        i = self.buf.index(b"\n")
        text = self.buf[:i].decode()
        del self.buf[: i + 1]
        return text

    def skip(self, n: int) -> None:
        take = min(n, len(self.buf))
        del self.buf[:take]
        n -= take
        view = memoryview(self.scratch)
        while n:
            k = self.s.recv_into(view, min(n, len(self.scratch)))
            if not k:
                raise EOFError("short payload")
            n -= k


def serve(conn: socket.socket, peer, a) -> None:
    w, res = Wire(conn), {"peer": peer[0], "bytes": 0, "requests": 0, "error": ""}
    try:
        hello = w.line()
        res.update(kv.split("=", 1) for kv in hello.split() if "=" in kv)  # run, mode, colo, connect_ms
        offset, inflight, t0 = 0, 0, time.time()

        def ask() -> None:
            nonlocal offset, inflight
            if offset >= a.wrap:
                offset = 0
            n = min(a.chunk, a.wrap - offset)
            conn.sendall(f"R {a.key} {offset} {n}\n".encode())
            offset += n
            inflight += 1

        ask()
        ask()
        while inflight:
            head = w.line()
            inflight -= 1
            if not head.startswith("OK "):
                res["error"] = head
                break
            n = int(head[3:])
            w.skip(n)
            res["bytes"] += n
            res["requests"] += 1
            if time.time() - t0 < a.seconds:
                ask()
        el = time.time() - t0
        conn.sendall(b"Q\n")
        res.update(seconds=round(el, 2), mb_per_s=round(res["bytes"] / 1e6 / el, 2) if el else 0)
    except Exception as e:  # noqa: BLE001 - spike: report, don't crash the server
        res["error"] = str(e)
    finally:
        conn.close()
    with out_lock:
        print(json.dumps(res), flush=True)


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--port", type=int, required=True)
    ap.add_argument("--key", required=True)
    ap.add_argument("--wrap", default="256M", help="object size; requests cycle through it")
    ap.add_argument("--chunk", default="8M")
    ap.add_argument("--seconds", type=float, default=15)
    a = ap.parse_args()
    a.wrap, a.chunk = size(a.wrap), size(a.chunk)
    srv = socket.create_server(("0.0.0.0", a.port), backlog=64)
    print(f"sink server on :{a.port}", file=sys.stderr, flush=True)
    while True:
        conn, peer = srv.accept()
        conn.setsockopt(socket.SOL_SOCKET, socket.SO_RCVBUF, 8 << 20)
        threading.Thread(target=serve, args=(conn, peer, a), daemon=True).start()


if __name__ == "__main__":
    sys.exit(main())
