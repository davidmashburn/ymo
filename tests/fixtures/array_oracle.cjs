// With yjs@13.6.33 resolvable by Node, run from the ymo checkout:
// node tests/fixtures/array_oracle.cjs [seed] [random cases] [--durable]
// Transcript rows are "seed values...", "left|right index deleteCount [insertValue]"
// or "sync". Durable sync rows also carry both original Yjs packets.
// Expectations are computed independently in Yjs on every run.
const assert = require('node:assert/strict')
const fs = require('node:fs')
const os = require('node:os')
const path = require('node:path')
const { execFileSync } = require('node:child_process')
const Y = require('yjs')
assert.equal(require('yjs/package.json').version, '13.6.33')

const args = process.argv.slice(2)
const durable = args.at(-1) === '--durable'
if (durable) args.pop()
assert(args.length <= 2)
const seed = Number(args[0] ?? 20261221)
const cases = Number(args[1] ?? 24)
assert(Number.isInteger(seed) && seed > 0 && seed < 2147483647)
assert(Number.isSafeInteger(cases) && cases >= 0)
console.log('Yjs 13.6.33 array oracle seed', seed, 'random cases', cases)
let state = seed
const pick = n => (state = state * 48271 % 2147483647) % n
const hex = bytes => Buffer.from(bytes).toString('hex')
const rows = []
let deleteOnlyEvents = 0
const LEFT = 'left'
const RIGHT = 'right'

function peer(id) {
  const doc = new Y.Doc()
  doc.clientID = id
  const array = doc.getArray('array')
  const p = {doc, array, events: [], updates: []}
  array.observe(e => p.events.push(e.delta))
  doc.on('update', u => p.updates.push(u))
  return p
}

function record(p, command, change) {
  p.events.length = p.updates.length = 0
  p.doc.transact(change)
  assert.equal(p.events.length, 1)
  assert.equal(p.updates.length, 1)
  rows.push(command + '|' + [hex(p.updates[0]), JSON.stringify(p.events[0]), JSON.stringify(p.array.toArray())].join(' '))
}

function pair(values) {
  const left = peer(1)
  const right = peer(2)
  record(left, 'seed ' + values.join(' '), () => left.array.insert(0, values))
  Y.applyUpdate(right.doc, left.updates[0])

  function edit(side, index, count, value) {
    const p = side === LEFT ? left : right
    const command = [side, index, count]
    if (value !== undefined) command.push(value)
    record(p, command.join(' '), () => {
      if (count) p.array.delete(index, count)
      if (value !== undefined) p.array.insert(index, [value])
    })
  }

  function sync() {
    const toLeft = Y.encodeStateAsUpdate(right.doc, Y.encodeStateVector(left.doc))
    const toRight = Y.encodeStateAsUpdate(left.doc, Y.encodeStateVector(right.doc))
    let events
    for (let i = 0; i < 2; i++) {
      left.events.length = right.events.length = 0
      Y.applyUpdate(left.doc, toLeft)
      Y.applyUpdate(right.doc, toRight)
      assert.deepEqual(left.array.toArray(), right.array.toArray())
      if (i === 0) {
        events = JSON.stringify([left.events, right.events])
        if (durable) {
          for (const [receiver, packet] of [[left, toLeft], [right, toRight]]) {
            if (receiver.events.length && !Y.decodeUpdate(packet).structs.length) deleteOnlyEvents++
          }
        }
      } else assert.equal(left.events.length + right.events.length, 0)
    }
    const vector = Y.encodeStateVector(left.doc)
    rows.push('sync|' + [hex(vector), hex(Y.encodeStateAsUpdate(left.doc, vector)),
      JSON.stringify(left.array.toArray()), events].join(' ') +
      (durable ? '|' + hex(toLeft) + '|' + hex(toRight) : ''))
  }
  return {left, right, edit, sync}
}

// Exercise every boundary of a multi-value item, including the entire range.
// Concurrent identical writes must survive as two independently removable items.
const initial = [0, 1, 1, -2, 64, 0, 7, 7, 8, 9, 127, 2, 2]
for (let index = 0; index < initial.length; index++) {
  const {edit, sync} = pair(initial)
  edit(LEFT, index, 1, initial[index])
  edit(RIGHT, index, 1, initial[index])
  sync()
  edit(RIGHT, index, 1)
  sync()
  edit(LEFT, index, initial.length - index)
  edit(LEFT, index, 0, 42)
  sync()
}

// Replacing in the middle must anchor before a tombstone, including when
// a concurrent insertion is different and the visible order exposes a mistake.
{
  const {edit, sync} = pair(initial)
  edit(LEFT, 5, 3, 11)
  edit(RIGHT, 5, 3, 22)
  sync()
  edit(LEFT, 5, 2)
  sync()
  edit(RIGHT, 5, 0, 11)
  edit(LEFT, 5, 0, 11)
  sync()
}

for (let test = 0; test < cases; test++) {
  const values = Array.from({length: 6 + pick(27)}, () => pick(7) - 3)
  const {left, right, edit, sync} = pair(values)
  for (let round = 0; round < 4; round++) {
    for (const side of [LEFT, RIGHT]) {
      const p = side === LEFT ? left : right
      const steps = 1 + pick(4)
      for (let i = 0; i < steps; i++) {
        const n = p.array.length
        const index = pick(n + 1)
        const count = index === n || pick(3) === 0 ? 0 : 1 + pick(Math.min(n - index, 4))
        const value = count && pick(2) ? undefined : pick(7) - 3
        edit(side, index, count, value)
      }
    }
    sync()
  }
}

const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'ymo-array-'))
try {
  const transcript = path.join(dir, 'oracle.txt')
  fs.writeFileSync(transcript, rows.join('\n'))
  const options = {cwd: path.resolve(__dirname, '../..'), stdio: 'inherit'}
  const mojo = (...args) => execFileSync('pixi', ['run', '--locked', 'mojo', ...args], options)
  if (durable) {
    assert(deleteOnlyEvents > 0, 'missing delete-only synchronization')
    const obj = path.join(dir, 'journal.o')
    const exe = path.join(dir, 'oracle')
    execFileSync('cc', ['-std=c11', '-c', 'native/journal.c', '-o', obj], options)
    mojo('build', '-O2', '-I', '.', '-I', 'tests', '-Xlinker', obj, '-Xlinker', '-lsqlite3',
      'tests/array_oracle_durable.mojo', '-o', exe)
    execFileSync(exe, [transcript, dir], options)
    console.log('PASS', rows.length, 'durable array oracle rows,', deleteOnlyEvents, 'delete-only notifications')
  } else {
    mojo('run', '-I', '.', 'tests/array_oracle.mojo', transcript)
    console.log('PASS', rows.length, 'array oracle rows')
  }
} finally {
  fs.rmSync(dir, {recursive: true})
}
