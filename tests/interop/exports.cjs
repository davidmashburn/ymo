// Decode native fixture checkpoints with the pinned upstream implementation.
const assert = require('node:assert/strict');
const { readFileSync } = require('node:fs');
const Y = require('yjs');

assert.equal(require('yjs/package.json').version, '13.6.33');
const records = readFileSync(process.argv[2], 'utf8').split('\n');
let xml = 0;
let typed = 0;
for (const line of records) {
  const [kind, label, version, hex, projection] = line.split('\t');
  if (kind !== 'typed-wire' && kind !== 'xml-wire') continue;
  assert.ok(version === '1' || version === '2', label);
  const doc = new Y.Doc({ gc: false });
  const isXml = kind === 'xml-wire';
  const root = isXml ? doc.getXmlFragment('root') : doc.getText('root');
  const apply = version === '1' ? Y.applyUpdate : Y.applyUpdateV2;
  apply(doc, Buffer.from(hex, 'hex'));
  const actual = isXml ? root.toString() : JSON.parse(JSON.stringify(root.toDelta()));
  assert.deepEqual(actual, JSON.parse(projection), label + ' v' + version);
  if (isXml) xml++;
  else typed++;
  doc.destroy();
}
assert.equal(xml, 106, 'XML export count');
assert.equal(typed, 88, 'typed embed export count');
console.log('Yjs matched ' + xml + ' XML and ' + typed + ' typed embed projections');
