#!/usr/bin/env python3
"""Box side of #8 experiment E3: an HTTP server the Durable Object POSTs R2 ranges to. Reads each body
(Content-Length) into a reused buffer and prints one JSON line per upload. Holds no secret. Stdlib only.

  python3 sink_http.py --port 8384
"""
import argparse
import json
import sys
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import parse_qs, urlparse

out_lock = threading.Lock()


class Ingest(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"  # allow keep-alive between uploads

    def do_POST(self) -> None:  # noqa: N802 - http.server API
        q = parse_qs(urlparse(self.path).query)
        n = int(self.headers.get("Content-Length") or 0)
        te = self.headers.get("Transfer-Encoding", "")
        buf, left, t0 = bytearray(4 << 20), n, time.time()
        view = memoryview(buf)
        while left:
            k = self.rfile.readinto(view[: min(left, len(buf))])
            if not k:
                break
            left -= k
        el = time.time() - t0
        got = n - left
        body = b"ok" if not left else b"short"
        self.send_response(200 if not left else 400)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)
        rec = {"run": q.get("run", ["?"])[0], "s": q.get("s", ["?"])[0], "peer": self.client_address[0],
               "bytes": got, "seconds": round(el, 3), "mb_per_s": round(got / 1e6 / el, 2) if el else 0,
               "transfer_encoding": te, "complete": not left}
        with out_lock:
            print(json.dumps(rec), flush=True)

    def log_message(self, *args) -> None:  # quiet: only our JSON lines
        pass


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--port", type=int, required=True)
    a = ap.parse_args()
    srv = ThreadingHTTPServer(("0.0.0.0", a.port), Ingest)
    srv.daemon_threads = True
    print(f"http sink on :{a.port}", file=sys.stderr, flush=True)
    srv.serve_forever()
    return 0


if __name__ == "__main__":
    sys.exit(main())
