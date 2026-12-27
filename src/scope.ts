// Which connections a window shows as its own (sidebar sections, status bar, stats polling) and which go
// under "Other folders". Pure, no vscode import, so tests/scope.js runs it with plain node.
import * as path from 'path';

// `child` is `parent` or inside it. path.relative, not a string prefix: /a/foo is not inside /a/fo.
export function within(child: string, parent: string): boolean {
  const rel = path.relative(path.resolve(parent), path.resolve(child));
  return rel === '' || (!rel.startsWith('..') && !path.isAbsolute(rel));
}

// Own: the synced folder and one of this window's workspace folders contain one another (the window has
// the project or a subfolder of it open), or this window made the connection (Connect can sync any folder,
// also one that isn't open here). Paths are expected already resolved (realpath) by the caller.
export function isOwn(local: string, session: string, workspaceFolders: readonly string[], madeHere: ReadonlySet<string>): boolean {
  return madeHere.has(session) || workspaceFolders.some(w => within(local, w) || within(w, local));
}

export function partition<T>(items: readonly T[], own: (t: T) => boolean): { own: T[]; others: T[] } {
  const r = { own: [] as T[], others: [] as T[] };
  for (const t of items) (own(t) ? r.own : r.others).push(t);
  return r;
}

// madeHere entries whose session still exists, so the per-window list can't grow without bound.
export function pruneMadeHere(madeHere: readonly string[], live: ReadonlySet<string>): string[] {
  return madeHere.filter(s => live.has(s));
}
