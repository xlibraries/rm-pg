// What a connection syncs: the ignore list given to `mutagen sync create`, where it comes from, and whether a
// live session still matches it. Pure, no vscode import, so tests/ignores.js runs it with plain node.

// Project-owned sync rules (#1). When present it replaces .gitignore as the project's rules: what goes into
// git and what goes to the box are different questions.
export const RMPGIGNORE = '.rmpgignore';

export type IgnoreSource = '.rmpgignore' | '.gitignore' | 'none';

// Lines of an ignore file: no blank lines, no # comments, surrounding whitespace trimmed.
export function parseIgnoreFile(text: string): string[] {
  return text
    .split('\n')
    .map(l => l.trim())
    .filter(l => l && !l.startsWith('#'));
}

// The project's rules: .rmpgignore when it exists (even empty), else the root .gitignore, else none.
export function projectIgnores(files: { rmpgignore?: string; gitignore?: string }): { source: IgnoreSource; patterns: string[] } {
  if (files.rmpgignore !== undefined) return { source: RMPGIGNORE, patterns: parseIgnoreFile(files.rmpgignore) };
  if (files.gitignore !== undefined) return { source: '.gitignore', patterns: parseIgnoreFile(files.gitignore) };
  return { source: 'none', patterns: [] };
}

// The full list, in Mutagen's order (a later `!pattern` re-includes): built-in defaults, the project's rules,
// rmpg.extraIgnores, then the output folders (they have their own one-way sessions). Not de-duplicated, so
// sessions made before .rmpgignore existed still compare equal.
export function syncIgnores(parts: {
  defaults: readonly string[];
  project: readonly string[];
  extra: readonly string[];
  outputs: readonly string[];
}): string[] {
  return [...parts.defaults, ...parts.project, ...parts.extra, ...parts.outputs.map(o => `/${o}`)];
}

// A live session's ignores vs what Connect would use now. Mutagen fixes ignores when a session is created,
// so `changed` means "reconnect to apply". Order matters (negations), so changed compares in order.
export function ignoreDrift(session: readonly string[], wanted: readonly string[]): { changed: boolean; added: string[]; removed: string[] } {
  const s = new Set(session);
  const w = new Set(wanted);
  return {
    changed: session.join('\n') !== wanted.join('\n'),
    added: [...w].filter(p => !s.has(p)),
    removed: [...s].filter(p => !w.has(p)),
  };
}

// Approximate gitignore/Mutagen matcher for Connect's pre-sync summary (file count, secret check); Mutagen
// does the real matching. The last matching pattern decides, so `!pattern` re-includes: a project that
// re-includes a secret-looking file must trigger the upload warning, not be reported as kept local.
export function ignoreMatcher(patterns: readonly string[]): (rel: string) => boolean {
  const rules = patterns.map(p => {
    const neg = p.startsWith('!');
    const q = neg ? p.slice(1) : p;
    const anchored = q.startsWith('/') || q.slice(0, -1).includes('/');
    const body = q
      .replace(/^\//, '')
      .replace(/\/$/, '')
      .replace(/[.+^${}()|[\]\\]/g, '\\$&')
      .replace(/\*\*/g, '\0')
      .replace(/\*/g, '[^/]*')
      .replace(/\?/g, '[^/]')
      .replace(/\0/g, '.*');
    return { neg, re: new RegExp(anchored ? `^${body}(/|$)` : `(^|/)${body}(/|$)`) };
  });
  return (rel: string) => {
    let ignored = false;
    for (const r of rules) if (r.re.test(rel)) ignored = !r.neg;
    return ignored;
  };
}
