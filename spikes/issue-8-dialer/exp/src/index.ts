// Experiment round 2 for #8. Same trust model as worker/ (box holds nothing; Durable Objects dial in;
// R2 through a binding; Mac-only bearer token), with knobs for the cheapest-config question:
//   POST /sock  E1/E2: one Durable Object opens `socks` TCP connections to the box at once, each serving
//               R2 ranges the box asks for (pipelined by the box). Several concurrent requests to the same
//               run id = several invocations inside ONE object (each has its own 6-connection allowance).
//   POST /http  E3: one Durable Object pushes R2 ranges to the box with fetch() POSTs, `streams` at once,
//               to a hostname (fetch to IP literals is blocked on deployed Workers).
// Every response carries the object's colo and start/end times, so billing analytics can be matched to
// each experiment window.
import { connect } from 'cloudflare:sockets';
import { DurableObject } from 'cloudflare:workers';

export interface Env {
  EXP: DurableObjectNamespace<Exp>;
  BUCKET: R2Bucket;
  TRIGGER_TOKEN: string;
  ALLOWED_PREFIX: string;
  MAX_CHUNK: string;
}

interface SockReq {
  host: string;
  port: number;
  run: string;
  hint?: string;
  socks: number;
}
interface HttpReq {
  host: string; // DNS name that resolves to the box
  port: number;
  run: string;
  hint?: string;
  streams: number;
  key: string;
  chunk: number;
  seconds: number;
}

const HINTS = ['wnam', 'enam', 'sam', 'weur', 'eeur', 'apac', 'apac-ne', 'apac-se', 'oc', 'afr', 'me'];
const okHost = (h: unknown) => typeof h === 'string' && /^[A-Za-z0-9.:-]{1,253}$/.test(h);
const okPort = (p: unknown) => Number.isInteger(p) && (p as number) >= 1 && (p as number) <= 65535;

export default {
  async fetch(req: Request, env: Env): Promise<Response> {
    const url = new URL(req.url);
    if (req.method !== 'POST' || (url.pathname !== '/sock' && url.pathname !== '/http')) return new Response('not found', { status: 404 });
    if (!env.TRIGGER_TOKEN || env.TRIGGER_TOKEN.length < 32) return new Response('not configured', { status: 503 });
    if (!timingSafeEqual(req.headers.get('authorization') ?? '', `Bearer ${env.TRIGGER_TOKEN}`)) return new Response('unauthorized', { status: 401 });
    let b: SockReq & HttpReq;
    try {
      b = (await req.json()) as SockReq & HttpReq;
    } catch {
      return new Response('bad json', { status: 400 });
    }
    if (!/^[A-Za-z0-9-]{1,64}$/.test(b.run ?? '')) return new Response('bad run id', { status: 400 });
    if (b.hint !== undefined && !HINTS.includes(b.hint)) return new Response('bad hint', { status: 400 });
    if (!okHost(b.host) || !okPort(b.port)) return new Response('bad host/port', { status: 400 });
    if (url.pathname === '/sock' && !(Number.isInteger(b.socks) && b.socks >= 1 && b.socks <= 32)) return new Response('bad socks', { status: 400 });
    if (url.pathname === '/http' && !(Number.isInteger(b.streams) && b.streams >= 1 && b.streams <= 8 && b.chunk >= 1 && b.seconds > 0)) {
      return new Response('bad streams/chunk/seconds', { status: 400 });
    }
    const id = env.EXP.idFromName(b.run);
    const stub = b.hint ? env.EXP.get(id, { locationHint: b.hint as DurableObjectLocationHint }) : env.EXP.get(id);
    return stub.fetch(`https://exp${url.pathname}`, { method: 'POST', body: JSON.stringify(b) });
  },
};

export class Exp extends DurableObject<Env> {
  async fetch(req: Request): Promise<Response> {
    const path = new URL(req.url).pathname;
    const body = await req.json();
    return path === '/http' ? this.http(body as HttpReq) : this.sockets(body as SockReq);
  }

  // E1/E2: `socks` connections from this one invocation, concurrently.
  async sockets({ host, port, run, socks }: SockReq): Promise<Response> {
    const colo = await whereAmI();
    const startedAt = new Date().toISOString();
    const sockets = await Promise.all(Array.from({ length: socks }, (_, i) => this.serveOne(host, port, run, i, colo)));
    const total = sockets.reduce((s, x) => s + x.mb_per_s, 0);
    return Response.json({ run, colo, socks, startedAt, endedAt: new Date().toISOString(), total_mb_per_s: +total.toFixed(2), sockets });
  }

  async serveOne(host: string, port: number, run: string, idx: number, colo: string) {
    const max = Number(this.env.MAX_CHUNK || 256 * 1024 * 1024);
    const t0 = Date.now();
    const st = { idx, connect_ms: 0, requests: 0, bytes: 0, ms: 0, mb_per_s: 0, error: '' };
    const socket = connect({ hostname: host, port }, { secureTransport: 'off', allowHalfOpen: false });
    const reader = socket.readable.getReader();
    let writer = socket.writable.getWriter();
    const enc = new TextEncoder();
    let buf = new Uint8Array(0);
    const readLine = async (): Promise<string | null> => {
      for (;;) {
        const nl = buf.indexOf(10);
        if (nl >= 0) {
          const line = new TextDecoder().decode(buf.subarray(0, nl));
          buf = buf.subarray(nl + 1);
          return line;
        }
        const { value, done } = await reader.read();
        if (done) return null;
        const next = new Uint8Array(buf.length + value.length);
        next.set(buf);
        next.set(value, buf.length);
        buf = next;
      }
    };
    let tData = t0;
    try {
      await socket.opened;
      st.connect_ms = Date.now() - t0;
      await writer.write(enc.encode(`HELLO rmpg-dialer-exp run=${run} sock=${idx} mode=r2 colo=${colo} connect_ms=${st.connect_ms}\n`));
      tData = Date.now();
      for (;;) {
        const line = await readLine();
        if (line === null || line === 'Q') break;
        const m = /^R (\S+) (\d+) (\d+)$/.exec(line);
        const key = m?.[1] ?? '';
        const offset = Number(m?.[2]);
        const length = Number(m?.[3]);
        if (!m || !key.startsWith(this.env.ALLOWED_PREFIX) || key.includes('..') || length < 1 || length > max) {
          await writer.write(enc.encode(`ERR refused\n`));
          continue;
        }
        const obj = await this.env.BUCKET.get(key, { range: { offset, length } });
        if (!obj) {
          await writer.write(enc.encode(`ERR not found\n`));
          continue;
        }
        const n = Math.max(0, Math.min(length, obj.size - offset));
        await writer.write(enc.encode(`OK ${n}\n`));
        writer.releaseLock();
        await obj.body.pipeTo(socket.writable, { preventClose: true });
        writer = socket.writable.getWriter();
        st.requests++;
        st.bytes += n;
      }
    } catch (e) {
      st.error = e instanceof Error ? e.message : String(e);
    } finally {
      st.ms = Date.now() - tData;
      st.mb_per_s = st.ms ? +(st.bytes / 1e6 / (st.ms / 1000)).toFixed(2) : 0;
      try {
        await socket.close();
      } catch {
        // already closed by the box
      }
    }
    return st;
  }

  // E3: push R2 ranges to the box over HTTP, `streams` at once, for `seconds`.
  async http({ host, port, run, streams, key, chunk, seconds }: HttpReq): Promise<Response> {
    const colo = await whereAmI();
    if (!key.startsWith(this.env.ALLOWED_PREFIX) || key.includes('..')) return new Response('refused', { status: 403 });
    const head = await this.env.BUCKET.head(key);
    if (!head) return new Response('not found', { status: 404 });
    const startedAt = new Date().toISOString();
    const one = async (s: number) => {
      const r = { s, requests: 0, bytes: 0, ms: 0, mb_per_s: 0, first_ms: 0, error: '' };
      const t0 = Date.now();
      let off = (s * chunk) % head.size;
      try {
        while (Date.now() - t0 < seconds * 1000) {
          if (off >= head.size) off = 0;
          const len = Math.min(chunk, head.size - off);
          const obj = await this.env.BUCKET.get(key, { range: { offset: off, length: len } });
          if (!obj) throw new Error('object vanished');
          const fixed = new FixedLengthStream(len); // known length: a plain Content-Length upload
          const pipe = obj.body.pipeTo(fixed.writable);
          const resp = await fetch(`http://${host}:${port}/ingest?run=${run}&s=${s}`, { method: 'POST', body: fixed.readable });
          await pipe;
          const txt = await resp.text();
          if (!resp.ok) throw new Error(`HTTP ${resp.status}: ${txt.slice(0, 120)}`);
          if (!r.first_ms) r.first_ms = Date.now() - t0;
          r.requests++;
          r.bytes += len;
          off += len;
        }
      } catch (e) {
        r.error = e instanceof Error ? e.message : String(e);
      }
      r.ms = Date.now() - t0;
      r.mb_per_s = r.ms ? +(r.bytes / 1e6 / (r.ms / 1000)).toFixed(2) : 0;
      return r;
    };
    const res = await Promise.all(Array.from({ length: streams }, (_, i) => one(i)));
    const total = res.reduce((a, x) => a + x.mb_per_s, 0);
    return Response.json({ run, colo, streams, host, startedAt, endedAt: new Date().toISOString(), total_mb_per_s: +total.toFixed(2), streams_detail: res });
  }
}

async function whereAmI(): Promise<string> {
  try {
    const t = await (await fetch('https://www.cloudflare.com/cdn-cgi/trace')).text();
    return /colo=(\w+)/.exec(t)?.[1] ?? '?';
  } catch {
    return '?';
  }
}

function timingSafeEqual(a: string, b: string): boolean {
  if (a.length !== b.length) return false;
  let d = 0;
  for (let i = 0; i < a.length; i++) d |= a.charCodeAt(i) ^ b.charCodeAt(i);
  return d === 0;
}
