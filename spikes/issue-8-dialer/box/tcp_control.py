#!/usr/bin/env python3
"""Control test for the #8 spike: plain TCP throughput INTO a box's mapped port, without Cloudflare.
If this is fast and the dialer is slow, the bottleneck is the dialer path, not the box or Vast's port map.

  sink   (on the box):        python3 tcp_control.py sink --port 6006
  source (anywhere else):     python3 tcp_control.py source --host <box ip> --port <mapped port> --total 300M
"""
import argparse
import socket
import sys
import time

UNITS = {"K": 1 << 10, "M": 1 << 20, "G": 1 << 30}


def size(s: str) -> int:
    s = s.strip().upper()
    return int(float(s[:-1]) * UNITS[s[-1]]) if s[-1] in UNITS else int(s)


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("mode", choices=["sink", "source"])
    ap.add_argument("--host", default="0.0.0.0")
    ap.add_argument("--port", type=int, required=True)
    ap.add_argument("--total", default="300M")
    a = ap.parse_args()
    if a.mode == "sink":
        srv = socket.create_server(("0.0.0.0", a.port))
        print(f"sink waiting on :{a.port}", file=sys.stderr, flush=True)
        c, peer = srv.accept()
        srv.close()
        t0, n = time.time(), 0
        while True:
            b = c.recv(1 << 20)
            if not b:
                break
            n += len(b)
        el = time.time() - t0
        print(f"sink: {n} B from {peer[0]} in {el:.1f} s = {n / 1e6 / el:.1f} MB/s", flush=True)
    else:
        c = socket.create_connection((a.host, a.port), timeout=30)
        buf, left, t0 = b"\0" * (1 << 20), size(a.total), time.time()
        while left:
            k = min(left, len(buf))
            c.sendall(buf[:k])
            left -= k
        c.shutdown(socket.SHUT_WR)
        el = time.time() - t0
        print(f"source: sent {size(a.total)} B in {el:.1f} s = {size(a.total) / 1e6 / el:.1f} MB/s", flush=True)
    return 0


if __name__ == "__main__":
    sys.exit(main())
