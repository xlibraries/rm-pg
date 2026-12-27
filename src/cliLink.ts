// Installs the rmpg CLI as a symlink, e.g. ~/.local/bin/rmpg -> <extension dir>/cli/rmpg.
// File-only (no vscode import), so tests/cli-link.js can run it against a temp dir.
import * as fs from 'fs';
import * as path from 'path';

export type LinkState =
  | { kind: 'missing' }
  | { kind: 'ours' } // already resolves to this extension's script
  | { kind: 'dangling'; target: string } // a symlink whose target is gone
  | { kind: 'link'; target: string } // a working symlink to something else
  | { kind: 'file' }; // a regular file or directory, not a symlink

export function linkState(link: string, src: string): LinkState {
  const st = lstat(link);
  if (!st) return { kind: 'missing' };
  if (!st.isSymbolicLink()) return { kind: 'file' };
  const target = path.resolve(path.dirname(link), fs.readlinkSync(link));
  let real: string;
  try {
    real = fs.realpathSync(link);
  } catch {
    return { kind: 'dangling', target };
  }
  return real === fs.realpathSync(src) ? { kind: 'ours' } : { kind: 'link', target };
}

// A link left by an earlier version of this extension. VS Code installs each version in its own
// <extensionsDir>/<publisher>.rm-pg-<version>/ dir, so an update strands the old link there.
export function isOldExtensionTarget(target: string, extensionsDir: string): boolean {
  const extRoot = path.dirname(path.dirname(target)); // .../<publisher>.rm-pg-<version>
  return (
    path.basename(target) === 'rmpg' &&
    path.basename(path.dirname(target)) === 'cli' &&
    path.dirname(extRoot) === path.resolve(extensionsDir) &&
    /\.rm-pg-[^/]+$/.test(extRoot)
  );
}

// On startup, without asking: should the existing link be re-pointed at this extension?
// Only links we left ourselves: into another rm-pg version dir (stale or not; an old CLI would
// drive this version's Mutagen daemon with an old client), or any dangling link into an rm-pg
// path. A working link elsewhere (e.g. a source checkout) or a real file is the user's; leave it.
export function shouldRelinkOnStartup(s: LinkState, extensionsDir: string): boolean {
  if (s.kind !== 'dangling' && s.kind !== 'link') return false;
  if (isOldExtensionTarget(s.target, extensionsDir)) return true;
  return s.kind === 'dangling' && /rm-pg[^/]*\/cli\/rmpg$/.test(s.target);
}

// Point `link` at `src`. The swap is atomic (temp link + rename), so a running shell never sees
// rmpg missing. A regular file or dir in the way is kept as <link>.bak-<ms>, never deleted.
// Returns the backup path, if one was made.
export function placeLink(src: string, link: string): string | undefined {
  fs.mkdirSync(path.dirname(link), { recursive: true });
  let backup: string | undefined;
  const st = lstat(link);
  if (st && !st.isSymbolicLink()) {
    backup = `${link}.bak-${Date.now()}`;
    fs.renameSync(link, backup);
  }
  const tmp = `${link}.tmp-${process.pid}`;
  fs.rmSync(tmp, { force: true });
  fs.symlinkSync(src, tmp);
  fs.renameSync(tmp, link);
  return backup;
}

export const onPath = (dir: string, envPath = process.env.PATH ?? '') =>
  envPath.split(path.delimiter).some(p => p !== '' && path.resolve(p) === path.resolve(dir));

function lstat(p: string): fs.Stats | undefined {
  try {
    return fs.lstatSync(p);
  } catch {
    return undefined;
  }
}
