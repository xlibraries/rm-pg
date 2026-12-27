#!/usr/bin/env node
// Tests for src/cliLink.ts (the "rm-pg: Install CLI" logic). Offline: a fake extensions dir and a
// fake ~/.local/bin under tests/.tmp-cli-link, deleted on exit.
// Run: npm run compile && node tests/cli-link.js   (exit code = number of failures)
'use strict';
const fs = require('fs');
const path = require('path');
const { linkState, isOldExtensionTarget, shouldRelinkOnStartup, placeLink, onPath } = require('../out/cliLink');

const tmp = path.join(__dirname, '.tmp-cli-link');
fs.rmSync(tmp, { recursive: true, force: true });
process.on('exit', () => fs.rmSync(tmp, { recursive: true, force: true }));

const exts = path.join(tmp, 'extensions');
const src = path.join(exts, 'xlibraries.rm-pg-0.2.0', 'cli', 'rmpg'); // this version's script
const oldSrc = path.join(exts, 'xlibraries.rm-pg-0.1.0', 'cli', 'rmpg'); // previous version
const checkout = path.join(tmp, 'code', 'rm-pg', 'cli', 'rmpg'); // a source checkout
const other = path.join(tmp, 'other-tool');
const bin = path.join(tmp, 'home', '.local', 'bin');
const link = path.join(bin, 'rmpg');
for (const f of [src, oldSrc, checkout, other]) {
  fs.mkdirSync(path.dirname(f), { recursive: true });
  fs.writeFileSync(f, '#!/bin/sh\n');
}

let failures = 0;
function check(name, cond) {
  if (!cond) failures++;
  console.log(`${cond ? 'ok  ' : 'FAIL'} ${name}`);
}
function reset() {
  fs.rmSync(path.join(tmp, 'home'), { recursive: true, force: true });
}
const kind = () => linkState(link, src).kind;

// missing -> placeLink creates ~/.local/bin and the link
reset();
check('missing: state', kind() === 'missing');
check('missing: no startup relink', !shouldRelinkOnStartup(linkState(link, src), exts));
placeLink(src, link);
check('missing: placeLink makes it ours', kind() === 'ours');
check('link target is the absolute script path', fs.readlinkSync(link) === src);

// already ours -> no startup relink
check('ours: no startup relink', !shouldRelinkOnStartup(linkState(link, src), exts));

// old extension version, still on disk -> relink on startup (old client vs new Mutagen daemon)
reset();
fs.mkdirSync(bin, { recursive: true });
fs.symlinkSync(oldSrc, link);
check('old version: state link', kind() === 'link');
check('old version: is old extension target', isOldExtensionTarget(oldSrc, exts));
check('old version: startup relink', shouldRelinkOnStartup(linkState(link, src), exts));

// old extension version, deleted by VS Code -> dangling, relink on startup
reset();
fs.mkdirSync(bin, { recursive: true });
fs.symlinkSync(path.join(exts, 'xlibraries.rm-pg-0.0.9', 'cli', 'rmpg'), link);
check('deleted version: state dangling', kind() === 'dangling');
check('deleted version: startup relink', shouldRelinkOnStartup(linkState(link, src), exts));
placeLink(src, link);
check('deleted version: placeLink fixes it', kind() === 'ours');

// working link to a source checkout -> the user's choice, never touched on startup
reset();
fs.mkdirSync(bin, { recursive: true });
fs.symlinkSync(checkout, link);
check('checkout: state link', kind() === 'link');
check('checkout: not an old extension target', !isOldExtensionTarget(checkout, exts));
check('checkout: no startup relink', !shouldRelinkOnStartup(linkState(link, src), exts));

// dangling link into a removed checkout -> broken rm-pg link, relink on startup
reset();
fs.mkdirSync(bin, { recursive: true });
fs.symlinkSync(path.join(tmp, 'gone', 'rm-pg', 'cli', 'rmpg'), link);
check('removed checkout: startup relink', shouldRelinkOnStartup(linkState(link, src), exts));

// link to an unrelated tool -> not touched on startup; explicit install replaces it, no backup
reset();
fs.mkdirSync(bin, { recursive: true });
fs.symlinkSync(other, link);
check('other tool: no startup relink', !shouldRelinkOnStartup(linkState(link, src), exts));
check('other tool: placeLink no backup', placeLink(src, link) === undefined && kind() === 'ours');
check('other tool: target untouched', fs.readFileSync(other, 'utf8') === '#!/bin/sh\n');

// dangling link to an unrelated path -> not touched on startup
reset();
fs.mkdirSync(bin, { recursive: true });
fs.symlinkSync(path.join(tmp, 'nowhere', 'thing'), link);
check('unrelated dangling: no startup relink', !shouldRelinkOnStartup(linkState(link, src), exts));

// regular file -> kept as .bak, then linked
reset();
fs.mkdirSync(bin, { recursive: true });
fs.writeFileSync(link, 'my own rmpg\n');
check('file: state', kind() === 'file');
check('file: no startup relink', !shouldRelinkOnStartup(linkState(link, src), exts));
const bak = placeLink(src, link);
check('file: backup made', !!bak && fs.readFileSync(bak, 'utf8') === 'my own rmpg\n');
check('file: now ours', kind() === 'ours');

// directory in the way -> kept as .bak too
reset();
fs.mkdirSync(link, { recursive: true });
check('dir: state file', kind() === 'file');
const bakDir = placeLink(src, link);
check('dir: backup made, now ours', !!bakDir && fs.statSync(bakDir).isDirectory() && kind() === 'ours');

// no temp link left behind
check('no .tmp- leftovers', !fs.readdirSync(bin).some(f => f.includes('.tmp-')));

// PATH detection
check('onPath: present', onPath(bin, ['/usr/bin', bin].join(path.delimiter)));
check('onPath: trailing slash', onPath(bin, `/usr/bin${path.delimiter}${bin}/`));
check('onPath: absent', !onPath(bin, `/usr/bin${path.delimiter}/bin`));
check('onPath: empty entries ignored', !onPath(process.cwd(), `${path.delimiter}/usr/bin`));

console.log(failures ? `${failures} failed` : 'all passed');
process.exitCode = failures;
