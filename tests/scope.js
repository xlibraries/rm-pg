#!/usr/bin/env node
// Tests for src/scope.ts: which connections a window shows as its own vs under "Other folders".
// Run: npm run compile && node tests/scope.js   (exit code = number of failures)
'use strict';
const { within, isOwn, partition, pruneMadeHere } = require('../out/scope');

let failures = 0;
function check(name, cond) {
  if (!cond) failures++;
  console.log(`${cond ? 'ok  ' : 'FAIL'} ${name}`);
}

check('within: same folder', within('/a/proj', '/a/proj'));
check('within: subfolder', within('/a/proj/src', '/a/proj'));
check('within: trailing slash and .. normalised', within('/a/proj/x/../src/', '/a/proj/'));
check('within: name-prefix sibling is not inside (/a/fo vs /a/foo)', !within('/a/foo', '/a/fo'));
check('within: parent is not inside its child', !within('/a', '/a/proj'));
check('within: unrelated', !within('/b/proj', '/a/proj'));

const none = new Set();
check('own: window has the synced folder open', isOwn('/u/rm-pg', 's1', ['/u/rm-pg'], none));
check('own: window has a parent folder open', isOwn('/u/work/ContStream', 's1', ['/u/work'], none));
check('own: window has a subfolder of the synced folder open', isOwn('/u/work/ContStream', 's1', ['/u/work/ContStream/models'], none));
check('own: any of several workspace folders', isOwn('/u/b', 's1', ['/u/a', '/u/b'], none));
check('other: unrelated folder (the issue: a training box in the rm-pg window)', !isOwn('/u/vast2/ContStream', 's1', ['/u/rm-pg'], none));
check('other: name-prefix folder', !isOwn('/u/rm-pg2', 's1', ['/u/rm-pg'], none));
check('own: connected from this window, folder not open here', isOwn('/u/elsewhere', 's1', ['/u/rm-pg'], new Set(['s1'])));
check('other: empty window, not made here', !isOwn('/u/rm-pg', 's1', [], none));
check('own: empty window, made here', isOwn('/u/rm-pg', 's1', [], new Set(['s1'])));

const p = partition([1, 2, 3, 4, 5], n => n % 2 === 1);
check('partition: split, order kept', JSON.stringify(p) === JSON.stringify({ own: [1, 3, 5], others: [2, 4] }));
check('partition: empty', JSON.stringify(partition([], () => true)) === JSON.stringify({ own: [], others: [] }));

check('prune: drops sessions that are gone, keeps order', JSON.stringify(pruneMadeHere(['a', 'b', 'c'], new Set(['c', 'a']))) === '["a","c"]');
check('prune: nothing live', pruneMadeHere(['a'], new Set()).length === 0);

console.log(failures ? `\n${failures} FAILED` : '\nall passed');
process.exit(failures);
