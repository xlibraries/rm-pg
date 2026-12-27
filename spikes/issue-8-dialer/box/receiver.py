#!/usr/bin/env python3
"""Box side of the #8 spike (proposal J). Waits for the dialer to connect IN on a mapped port, asks for
byte ranges of one R2 object, and reports throughput. Holds no secret: it only answers whoever dials
the port, and asks for data the dialer's allow-list permits. Stdlib only.

  python3 receiver.py --port 6006 --key spike/10g.bin --total 10G --chunk 64M
"""
import argparse
import json
import socket
import sys
import time

UNITS = {"K": 1 << 10, "M": 1 << 20, "G": 1 << 30, "T": 1 << 40}


def size(s: str) -> int:
    s = s.strip().upper()
    return int(float(s[:-1]) * UNITS[s[-1]]) if s and s[-1] in UNITS else int(s)


def read_line(f) -> str:
    line = f.readline()
    if not line:
        raise EOFError("dialer closed the connection")
    return line.decode().rstrip("\n")


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--port", type=int, required=True, help="container port that Vast maps to the outside")
    ap.add_argument("--key", required=True, help="R2 object key, inside the dialer's ALLOWED_PREFIX")
    ap.add_argument("--total", default="1G", help="bytes to fetch (K/M/G/T suffix)")
    ap.add_argument("--chunk", default="64M", help="bytes per request")
    ap.add_argument("--probe-refusal", action="store_true", help="also ask for a key outside the allow-list")
    ap.add_argument("--wrap", default="0", help="object size: cycle through it to fetch more than it holds (0 = off)")
    args = ap.parse_args()
    total, chunk, wrap = size(args.total), size(args.chunk), size(args.wrap)

    srv = socket.create_server(("0.0.0.0", args.port))
    print(f"waiting for the dialer on :{args.port} ...", file=sys.stderr, flush=True)
    conn, peer = srv.accept()
    srv.close()  # one session: nobody else gets to connect
    conn.setsockopt(socket.SOL_SOCKET, socket.SO_RCVBUF, 8 << 20)
    f = conn.makefile("rb", buffering=1 << 20)
    w = conn.makefile("wb", buffering=0)
    hello = read_line(f)
    print(f"dialer {peer[0]}:{peer[1]} says {hello!r}", file=sys.stderr, flush=True)

    result = {"peer": peer[0], "requests": 0, "bytes": 0, "refusal_ok": None, "errors": []}
    if args.probe_refusal:
        w.write(b"R secret/other.bin 0 1\n")
        result["refusal_ok"] = read_line(f).startswith("ERR")

    t0, got, offset, first_byte = time.time(), 0, 0, None
    while got < total:
        want = min(chunk, total - got)
        if wrap:
            if offset >= wrap:
                offset = 0  # start over: measures the connection, not R2's cold reads
            want = min(want, wrap - offset)
        w.write(f"R {args.key} {offset} {want}\n".encode())
        head = read_line(f)
        if not head.startswith("OK "):
            result["errors"].append(head)
            break
        n = int(head[3:])
        if n == 0:
            break  # end of object
        left = n
        while left:
            b = f.read(min(left, 1 << 20))
            if not b:
                raise EOFError("short read")
            if first_byte is None:
                first_byte = time.time() - t0
            left -= len(b)
        got += n
        offset += n
        result["requests"] += 1
        if result["requests"] % 16 == 0:
            el = time.time() - t0
            print(f"  {got / 1e9:.2f} GB  {got / 1e6 / el:.0f} MB/s", file=sys.stderr, flush=True)
    w.write(b"Q\n")
    el = time.time() - t0
    result.update(bytes=got, seconds=round(el, 2), mb_per_s=round(got / 1e6 / el, 1) if el else 0,
                  first_byte_s=round(first_byte or 0, 3))
    print(json.dumps(result))
    conn.close()
    return 0 if not result["errors"] else 1


if __name__ == "__main__":
    sys.exit(main())
