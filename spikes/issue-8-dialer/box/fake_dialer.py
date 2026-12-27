#!/usr/bin/env python3
"""Local stand-in for the Durable Object in worker/src/index.ts: dials the receiver and serves byte ranges
of a local file with the same protocol and allow-list check. Only for a dry run of receiver.py and the
protocol on one machine; throughput numbers from it mean nothing.

  python3 fake_dialer.py --port 6006 --file /path/to/blob --key spike/blob --allowed spike/
"""
import argparse
import os
import socket
import time


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--host", default="127.0.0.1")
    ap.add_argument("--port", type=int, required=True)
    ap.add_argument("--file", required=True)
    ap.add_argument("--key", required=True, help="the key this file stands for")
    ap.add_argument("--allowed", default="spike/")
    a = ap.parse_args()
    for _ in range(50):  # the receiver may still be starting
        try:
            s = socket.create_connection((a.host, a.port))
            break
        except ConnectionRefusedError:
            time.sleep(0.1)
    else:
        raise SystemExit("receiver never came up")
    f, w, size = s.makefile("rb"), s.makefile("wb", buffering=0), os.path.getsize(a.file)
    w.write(b"HELLO fake-dialer\n")
    with open(a.file, "rb") as blob:
        while True:
            line = f.readline().decode().rstrip("\n")
            if not line or line == "Q":
                break
            parts = line.split(" ")
            if len(parts) != 4 or parts[0] != "R" or not parts[1].startswith(a.allowed) or ".." in parts[1] or parts[1] != a.key:
                w.write(b"ERR refused\n")
                continue
            off, length = int(parts[2]), int(parts[3])
            n = max(0, min(length, size - off))
            w.write(f"OK {n}\n".encode())
            blob.seek(off)
            w.write(blob.read(n))
    s.close()


if __name__ == "__main__":
    main()
