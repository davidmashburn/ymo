const assert = require('node:assert/strict');
const { readFileSync } = require('node:fs');
const path = require('node:path');
const Y = require('yjs');

assert.equal(require('yjs/package.json').version, '13.6.33');
const ledger = readFileSync(path.join(__dirname, '../../FEATURES.md'), 'utf8');
const rows = [...ledger.matchAll(/^\| `([^`]+)` \| (present|partial) \| .+ \|$/gm)];
const names = rows.map(row => row[1]);
assert.deepEqual(names.sort(), Object.keys(Y).sort(), 'missing, duplicate or unexpected export');
const present = rows.filter(row => row[2] === 'present').length;
const totals = `Of ${rows.length} exports, ${present} are present and ${rows.length - present} are partial.`;
assert.ok(ledger.includes(totals), 'stale disposition count');
console.log(totals);
