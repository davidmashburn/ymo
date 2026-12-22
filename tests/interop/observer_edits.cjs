// Regenerate the native event fixtures with the pinned peer implementation.
const assert = require('node:assert/strict');
const { readFileSync } = require('node:fs');
const path = require('node:path');
const Y = require('yjs');

assert.equal(require('yjs/package.json').version, '13.6.33');
const source = name => readFileSync(path.join(__dirname, '..', name + '.mojo'), 'utf8');
const hex = update => Buffer.from(update).toString('hex');
const doc = (id, gc = true) => {
  const d = new Y.Doc({ gc });
  d.clientID = id;
  return d;
};

function reentrant() {
  const d = doc(87);
  const text = d.getText('t');
  const other = d.getText('b');
  const packets = [];
  d.on('update', (u, origin) => packets.push([origin, hex(u)]));
  text.observe(() => d.transact(() => other.insert(0, 'n'), 'inner'));
  d.transact(() => text.insert(0, 'a'), 'outer');
  assert.deepEqual(packets.map(([origin]) => origin), ['outer', 'inner']);
  for (const [origin, packet] of packets) {
    assert.ok(source('reentrant').includes('"' + packet + '", "' + origin + ' packet"'));
  }
}

function formatting(mode) {
  const a = doc(10, false);
  const b = doc(20, false);
  const left = a.getText('t');
  const right = b.getText('t');
  left.insert(0, 'abc');
  Y.applyUpdate(b, Y.encodeStateAsUpdate(a));
  left.format(0, 2, { b: true });
  right.format(0, 2, { b: true });
  const fixture = source('delta_read');
  const constants = Object.fromEntries([...fixture.matchAll(/comptime (\w+) = "([a-f0-9]+)"/g)]
    .map(([, name, value]) => [name, value]));
  assert.equal(hex(Y.encodeStateAsUpdate(a)), constants.BASE);
  assert.equal(hex(Y.encodeStateAsUpdate(b)), constants.PEER);
  const events = [];
  const collect = (event, txn) => {
    events.push([txn.origin, mode === 'skip' && txn.origin ? null : event.delta]);
  };
  if (mode === 'deep') left.observeDeep(([e], txn) => collect(e, txn));
  else left.observe(collect);
  Y.applyUpdate(a, Y.encodeStateAsUpdate(b), 'peer');
  const cleanup = [{ retain: 2, attributes: { b: true } }];
  assert.deepEqual(events, mode === 'skip' ? [['peer', null], [null, cleanup]] : [['peer', []], [null, []]]);
  assert.ok(fixture.includes(JSON.stringify(cleanup)));
  const suffix = mode === 'skip' ? '010a010301' : '0114010001';
  assert.ok(fixture.includes('"' + suffix + '"'));
  assert.equal(hex(Y.encodeStateAsUpdate(a)), constants.MERGED + suffix);
}

function remap() {
  const writer = doc(81);
  const reader = doc(82);
  const local = new Y.PermanentUserData(writer);
  const live = new Y.PermanentUserData(reader);
  for (const name of ['first', 'second', 'first']) {
    local.setUserMapping(writer, 81, name);
    Y.applyUpdateV2(reader, Y.encodeStateAsUpdateV2(writer, Y.encodeStateVector(reader)));
    assert.equal(local.getUserByClientId(81), name);
    assert.equal(live.getUserByClientId(81), name);
  }
  const late = doc(83);
  Y.applyUpdate(late, Y.encodeStateAsUpdate(writer));
  assert.equal(new Y.PermanentUserData(late).getUserByClientId(81), 'second');
}

async function attribution() {
  const d = doc(47);
  new Y.PermanentUserData(d).setUserMapping(d, 47, 'writer');
  const text = d.getText('text');
  text.insert(0, 'abc');
  const packets = [];
  d.on('update', u => packets.push(hex(u)));
  text.delete(0, 1);
  text.delete(0, 1);
  assert.equal(packets.length, 2);
  await new Promise(resolve => setTimeout(resolve, 0));
  assert.equal(packets.length, 4);
  const fixture = source('deferred_users');
  for (const packet of packets) assert.ok(fixture.includes('"' + packet + '"'));
}

reentrant();
remap();
for (const mode of ['skip', 'direct', 'deep']) formatting(mode);
attribution().then(() => console.log('Yjs matched observer edits, delta cleanup and deferred attribution'));
