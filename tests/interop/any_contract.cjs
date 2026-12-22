const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const encoding = require('lib0/encoding');
const Y = require('yjs');

assert.equal(require('yjs/package.json').version, '13.6.33');
const values = [
  null, undefined, true, false, 0, -0, 2147483647, -2147483647, 2147483648,
  -2147483648, 1.5, Math.PI, -9007199254740993n, 'a🍎', Uint8Array.of(0, 255),
  { nested: [true, null, undefined, 'é'] },
];
const encoder = encoding.createEncoder();
for (const value of values) encoding.writeAny(encoder, value);
const doc = new Y.Doc({ gc: false });
doc.clientID = 7;
doc.getArray('data').insert(0, [values]);
const fixtures = {
  RAW: encoding.toUint8Array(encoder),
  V1: Y.encodeStateAsUpdate(doc),
  V2: Y.encodeStateAsUpdateV2(doc),
};
const source = fs.readFileSync(path.join(__dirname, '../any_contract.mojo'), 'utf8');
for (const [name, bytes] of Object.entries(fixtures)) {
  const expected = 'comptime ' + name + ' = "' + Buffer.from(bytes).toString('hex') + '"';
  if (process.argv.includes('--print')) console.log(expected);
  else assert.ok(source.split('\n').includes(expected), 'stale Any fixture ' + name);
}
doc.destroy();
