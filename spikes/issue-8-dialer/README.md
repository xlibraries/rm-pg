# Spike: #8 proposal J (dial into the box, serve R2 from Cloudflare)

Question: can a Durable Object that **dials into the box's own mapped port** stream R2 data fast enough for training on 100s of TB? If not, J is dead and we stop here.

Why J: the box must hold no secret, and Vast co-tenants share the host's IP, so IP allow-lists don't bind to *your* container. Its mapped inbound port does: only your container receives on it. So the trusted side dials in (no key on the box), and reads R2 through a binding (no key anywhere).

```
Mac ──POST /dial (token, Mac only)──▶ Worker ──▶ Durable Object ──TCP dial──▶ box:mapped-port
                                                   │  R2 binding                 receiver.py
                                                   └─ "R key off len" ◀── requests, bytes ──▶
```

## Steps

1. **R2 (you):** bucket `rmpg-spike`, one test object `spike/256m.bin` (256 MiB of random bytes; wrangler uploads up to ~300 MB). The receiver cycles through it (`--wrap`) to pull 10 GB: that measures the dialer's connection, which is the question; repeated reads may hit Cloudflare's cache, so R2's cold-read speed is not measured here.
2. **Worker (you):** Workers Paid plan (CPU budget; the free plan allows 10 ms per request).
   ```sh
   cd spikes/issue-8-dialer/worker
   npx wrangler login
   npx wrangler secret put TRIGGER_TOKEN
   npx wrangler deploy
   ```
   Note the `*.workers.dev` URL. Keep the token in your Mac's environment only.
3. **Box port:** a container port that Vast maps to the outside and nothing listens on. Each box's mapping is in its environment as `VAST_TCP_PORT_<container port>=<external port>`.
4. **Run (Claude, via rmpg):** start the receiver on the box, then trigger from the Mac:
   ```sh
   rmpg @rmpg-test0 bg 'python3 spikes/issue-8-dialer/box/receiver.py --port 9000 --key spike/256m.bin --wrap 256M --total 10G --chunk 64M --probe-refusal'
   curl -X POST https://rmpg-dialer-spike.<account>.workers.dev/dial \
     -H "Authorization: Bearer $RMPG_SPIKE_TOKEN" \
     -d '{"host":"<box public IP>","port":<external port>,"run":"t1"}'
   rmpg @rmpg-test0 log -f
   ```
   The receiver prints JSON (MB/s, time to first byte, refusal check); `curl` returns the dialer's own stats.

## Pass / fail

200 TB in 7 days needs 200e12 B / 604,800 s ≈ **330 MB/s sustained**.

- **Keep J:** one connection ≥ 100 MB/s and the CPU/duration limits don't cut a 10 GB session; then a second round with parallel connections (one Durable Object each) to see it scale.
- **Kill J:** < 30 MB/s per connection, or sessions cut by limits that more connections can't work around.

## Results (2026-12-27: Workers Free, one connection, a Vast box in Korea)

| Path into the same box | Throughput |
|---|---|
| **J**: Durable Object dials the box's mapped port, streams R2 ranges (Workers Free) | **1.7 MB/s** (13 Mbit/s), steady for minutes, never cut |
| **J** again on Workers Paid, `cpu_ms = 300000` | **2.5 MB/s**, steady |
| Control: the box downloads from Cloudflare's edge (25 MB speed test) | 56 MB/s |
| Control: another Vast box pushes plain TCP into the same mapped port (`box/tcp_control.py`) | 82 MB/s |

- Dialing in works: the box saw `HELLO` from a Cloudflare address on its own mapped port, with no secret on the box.
- Throughput is at kill level (bar: keep ≥ 100 MB/s, kill < 30 MB/s). The box and Vast's port mapping are not the limit (56–82 MB/s); the dialer path is, ~48× slower than plain TCP into the same port.
- The Free plan's CPU cap was not the cause: Workers Paid moved it from 1.7 to 2.5 MB/s. **J is killed**: ~12× under the kill line, ~130× under the 330 MB/s target (≈ 130 parallel connections).
- Not chased: placing the Durable Object nearer the box (`locationHint`). If the limit is round-trip time, that is worth a few ×, not 12–130×.

## Not tested here

Mac-asleep lifecycle (the trigger request stays open), writes / append-only outputs, parallel connections, data integrity hashing, reconnects. All of that only matters if the throughput passes.

## Local dry run

`box/fake_dialer.py` plays the Durable Object against a local file, to check `receiver.py` and the protocol on one machine (its MB/s mean nothing).
