# Spike: #8 proposal J (dial into the box, serve R2 from Cloudflare)

Question: can a Durable Object that **dials into the box's own mapped port** stream R2 data fast enough for training on 100s of TB? If not, J is dead and we stop here.

Why J: the box must hold no secret, and Vast co-tenants share the host's IP, so IP allow-lists don't bind to *your* container. Its mapped inbound port does: only your container receives on it. So the trusted side dials in (no key on the box), and reads R2 through a binding (no key anywhere).

```
Mac ──POST /dial (token, Mac only)──▶ Worker ──▶ Durable Object ──TCP dial──▶ box:mapped-port
                                                   │  R2 binding                 receiver.py
                                                   └─ "R key off len" ◀── requests, bytes ──▶
```

## Steps

1. **R2 (you):** bucket `rmpg-spike`, one test object `spike/10g.bin` (10 GB of random bytes). Upload from the Mac with your own tooling; your R2 keys stay on the Mac.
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
   rmpg @rmpg-test0 bg 'python3 spikes/issue-8-dialer/box/receiver.py --port 9000 --key spike/10g.bin --total 10G --chunk 64M --probe-refusal'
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

## Not tested here

Mac-asleep lifecycle (the trigger request stays open), writes / append-only outputs, parallel connections, data integrity hashing, reconnects. All of that only matters if the throughput passes.

## Local dry run

`box/fake_dialer.py` plays the Durable Object against a local file, to check `receiver.py` and the protocol on one machine (its MB/s mean nothing).
