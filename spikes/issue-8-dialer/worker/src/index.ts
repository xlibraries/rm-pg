// Spike for #8, proposal J: a Durable Object on Cloudflare's network dials INTO the box's own mapped port,
// then serves byte ranges from R2 over that connection. The box holds no secret: co-tenants on the same
// host share its IP but cannot receive on its port. The trigger (POST /dial) comes from the Mac with a
// bearer token that never goes to the box. Spike only: no retries, one connection per run, sequential
// requests; the point is to measure throughput and limits.
import { connect } from 'cloudflare:sockets';
import { DurableObject } from 'cloudflare:workers';

export interface Env {
  DIALER: DurableObjectNamespace<Dialer>;
  BUCKET: R2Bucket;
  TRIGGER_TOKEN: string; // wrangler secret put TRIGGER_TOKEN (Mac side only)
  ALLOWED_PREFIX: string; // reads outside it are refused
  MAX_CHUNK: string; // bytes per request, cap
}

interface DialReq {
  host: string;
  port: number;
  run: string;
}

export default {
  async fetch(req: Request, env: Env): Promise<Response> {
    const url = new URL(req.url);
    if (req.method !== 'POST' || url.pathname !== '/dial') return new Response('not found', { status: 404 });
    // Fail closed: before `wrangler secret put TRIGGER_TOKEN`, the token is undefined and would otherwise
    // match the literal header "Bearer undefined".
    if (!env.TRIGGER_TOKEN || env.TRIGGER_TOKEN.length < 32) return new Response('not configured', { status: 503 });
    if (!timingSafeEqual(req.headers.get('authorization') ?? '', `Bearer ${env.TRIGGER_TOKEN}`)) {
      return new Response('unauthorized', { status: 401 });
    }
    let body: DialReq;
    try {
      body = (await req.json()) as DialReq;
    } catch {
      return new Response('bad json', { status: 400 });
    }
    if (!/^[A-Za-z0-9.:-]{1,253}$/.test(body.host ?? '') || !Number.isInteger(body.port) || body.port < 1 || body.port > 65535) {
      return new Response('bad host/port', { status: 400 });
    }
    if (!/^[A-Za-z0-9-]{1,64}$/.test(body.run ?? '')) return new Response('bad run id', { status: 400 });
    // One Durable Object per run: the connection and its state live there.
    const stub = env.DIALER.get(env.DIALER.idFromName(body.run));
    return stub.fetch('https://dialer/session', { method: 'POST', body: JSON.stringify(body) });
  },
};

export class Dialer extends DurableObject<Env> {
  // Serves one dialed session: request lines from the box, R2 bytes back. Returns stats when the box
  // sends "Q" or closes. The trigger request stays open meanwhile (spike simplification).
  async fetch(req: Request): Promise<Response> {
    const { host, port } = (await req.json()) as DialReq;
    const max = Number(this.env.MAX_CHUNK || 256 * 1024 * 1024);
    const t0 = Date.now();
    const stats = { host, port, requests: 0, bytes: 0, refused: 0, ms: 0, error: '' };
    const socket = connect({ hostname: host, port }, { secureTransport: 'off', allowHalfOpen: false });
    const reader = socket.readable.getReader();
    let writer = socket.writable.getWriter();
    const enc = new TextEncoder();
    let buf = new Uint8Array(0);
    // Next "\n"-terminated line from the box, or null on EOF.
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
    try {
      await writer.write(enc.encode(`HELLO rmpg-dialer-spike\n`));
      for (;;) {
        const line = await readLine();
        if (line === null || line === 'Q') break;
        // R <key> <offset> <length>
        const m = /^R (\S+) (\d+) (\d+)$/.exec(line);
        const key = m?.[1] ?? '';
        const offset = Number(m?.[2]);
        const length = Number(m?.[3]);
        if (!m || !key.startsWith(this.env.ALLOWED_PREFIX) || key.includes('..') || length < 1 || length > max) {
          stats.refused++;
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
        // Native stream-to-socket pipe: no per-chunk JS copying, so CPU time stays low.
        writer.releaseLock();
        await obj.body.pipeTo(socket.writable, { preventClose: true });
        writer = socket.writable.getWriter();
        stats.requests++;
        stats.bytes += n;
      }
    } catch (e) {
      stats.error = e instanceof Error ? e.message : String(e);
    } finally {
      stats.ms = Date.now() - t0;
      try {
        await socket.close();
      } catch {
        // already closed by the box
      }
    }
    return Response.json({ ...stats, mb_per_s: stats.ms ? +(stats.bytes / 1e6 / (stats.ms / 1000)).toFixed(1) : 0 });
  }
}

function timingSafeEqual(a: string, b: string): boolean {
  if (a.length !== b.length) return false;
  let d = 0;
  for (let i = 0; i < a.length; i++) d |= a.charCodeAt(i) ^ b.charCodeAt(i);
  return d === 0;
}
