#!/usr/bin/env node
// Tests for src/ignores.ts: .rmpgignore vs .gitignore, the list given to Mutagen, drift, the pre-sync matcher.
// Run: npm run compile && node tests/ignores.js   (exit code = number of failures)
'use strict';
const fs = require('fs');
const path = require('path');
const { parseIgnoreFile, projectIgnores, syncIgnores, ignoreDrift, ignoreMatcher } = require('../out/ignores');

let failures = 0;
function check(name, cond) {
  if (!cond) failures++;
  console.log(`${cond ? 'ok  ' : 'FAIL'} ${name}`);
}
const eq = (a, b) => JSON.stringify(a) === JSON.stringify(b);

check('parse: drops blanks and # comments, trims, handles CRLF', eq(parseIgnoreFile('# c\n\n*.ckpt \r\n  /out/\r\n'), ['*.ckpt', '/out/']));

check('source: .rmpgignore wins over .gitignore', eq(projectIgnores({ rmpgignore: 'a\n', gitignore: 'b\n' }), { source: '.rmpgignore', patterns: ['a'] }));
check('source: empty .rmpgignore still replaces .gitignore', eq(projectIgnores({ rmpgignore: '', gitignore: 'b\n' }), { source: '.rmpgignore', patterns: [] }));
check('source: only .gitignore = today\'s behaviour', eq(projectIgnores({ gitignore: 'b\n' }), { source: '.gitignore', patterns: ['b'] }));
check('source: neither', eq(projectIgnores({}), { source: 'none', patterns: [] }));

check('list: defaults, project, extra, outputs (as /dir), no de-dup',
  eq(syncIgnores({ defaults: ['.env*', 'node_modules'], project: ['node_modules', '*.ckpt'], extra: ['!keep.ckpt'], outputs: ['runs/out'] }),
    ['.env*', 'node_modules', 'node_modules', '*.ckpt', '!keep.ckpt', '/runs/out']));

check('drift: same list, unchanged', !ignoreDrift(['a', 'b'], ['a', 'b']).changed);
check('drift: added / removed', eq(ignoreDrift(['a', 'b'], ['a', 'c']), { changed: true, added: ['c'], removed: ['b'] }));
check('drift: reorder only is a change (negations), nothing added/removed', eq(ignoreDrift(['a', '!b'], ['!b', 'a']), { changed: true, added: [], removed: [] }));

const m = ignoreMatcher(['node_modules', '/third-party/', '*.ckpt', 'models/', '/fo', 'data/**/cache']);
check('match: name anywhere', m('node_modules') && m('a/node_modules/x.js'));
check('match: anchored dir only at root', m('third-party/mutagen/x') && !m('src/third-party/x'));
check('match: glob', m('runs/step.ckpt') && !m('runs/step.ckpt.txt'));
check('match: dir pattern at any depth (issue #1: a code folder named models)', m('DiffusionForcing/models/x.py'));
check('match: /fo does not match foo', !m('foo') && m('fo/x'));
check('match: ** spans dirs', m('data/a/b/cache') && !m('data/cache2'));

const defaults = ['.env*', '*.pem'];
const reinclude = ignoreMatcher([...defaults, '!.env.local']);
check('negation: re-included secret is NOT ignored (so Connect warns it will upload)', !reinclude('.env.local'));
check('negation: other secrets stay ignored', reinclude('.env') && reinclude('k.pem'));
check('negation: last match wins (re-ignored after re-include)', ignoreMatcher(['*.log', '!a.log', 'a.*'])('a.log'));

// Issue #1's case: .gitignore has infer_*, yet git tracks infer_main.py; with a .rmpgignore that does not
// list infer_*, the file reaches the box.
const viaGit = ignoreMatcher(projectIgnores({ gitignore: 'infer_*\n' }).patterns);
const viaRmpg = ignoreMatcher(projectIgnores({ rmpgignore: '*.ckpt\n', gitignore: 'infer_*\n' }).patterns);
check('issue #1: .gitignore hides a tracked script from the box', viaGit('infer_main.py'));
check('issue #1: .rmpgignore lets it sync', !viaRmpg('infer_main.py'));

// This repo's own .rmpgignore keeps the Mutagen submodule and build output off the boxes.
const own = ignoreMatcher(projectIgnores({ rmpgignore: fs.readFileSync(path.join(__dirname, '..', '.rmpgignore'), 'utf8') }).patterns);
check('repo .rmpgignore: Mutagen submodule, build output, test scratch stay local', own('third-party/mutagen/build/mutagen') && own('out/extension.js') && own('tests/.tmp-log/box'));
check('repo .rmpgignore: code and tests sync', !own('cli/rmpg') && !own('src/extension.ts') && !own('tests/log.sh'));

console.log(failures ? `\n${failures} FAILED` : '\nall passed');
process.exit(failures);
