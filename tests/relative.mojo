# Fixtures generated with Yjs 13.6.33 (gc:false), UTF-16 indices, and captureTimeout:0.
from std.collections import List
from ymo.binary import bytes_equal
from ymo.doc import AnyValue, Doc, RelativePosition, absolute_index, absolute_position, any_int
from ymo.doc import decode_relative, encode_relative, manager, nested_relative_from_index
from ymo.doc import redo, relative_from_index, relative_from_json, relative_to_json, undo
from ymo.any import _from_hex as from_hex


def check_oracle(
    doc: Doc, pos: RelativePosition, expected_json: String, wire: String,
    client: Int, clock: Int, index: Int, assoc: Int, label: String, follow: Bool = True,
) raises:
    if relative_to_json(pos) != expected_json:
        raise Error(label + " json: " + relative_to_json(pos))
    if not bytes_equal(encode_relative(pos), from_hex(wire)):
        raise Error(label + " wire")
    var result = absolute_position(doc, pos, follow)
    if result.target.root != doc.store.root or result.target.client != client or result.target.clock != clock:
        raise Error(label + " target: " + String(result.target.client) + ":" + String(result.target.clock))
    if result.index != index or result.assoc != assoc or absolute_index(doc, pos, follow) != index:
        raise Error(label + " absolute: " + String(result.index))
    var decoded = decode_relative(from_hex(wire))
    var roundtrip = absolute_position(doc, decoded, follow)
    if roundtrip.target.client != client or roundtrip.target.clock != clock or roundtrip.index != index or roundtrip.assoc != assoc:
        raise Error(label + " decoded absolute")
    if not bytes_equal(encode_relative(decoded), from_hex(wire)):
        raise Error(label + " decoded wire")


def check_nested() raises:
    var doc = Doc(41, "items", "array")
    var parent = doc.insert_type(0, "text")
    doc.nested_insert(41, parent, 0, "a😀b")
    check_oracle(doc, nested_relative_from_index(doc, 41, parent, 0, -2), "{\"type\":{\"client\":41,\"clock\":0},\"assoc\":-2}", "02290042", 41, 0, 0, -2, "nested-0--2", True)
    check_oracle(doc, nested_relative_from_index(doc, 41, parent, 1, -2), "{\"type\":{\"client\":41,\"clock\":0},\"item\":{\"client\":41,\"clock\":1},\"assoc\":-2}", "00290142", 41, 0, 1, -2, "nested-1--2", True)
    check_oracle(doc, nested_relative_from_index(doc, 41, parent, 2, -2), "{\"type\":{\"client\":41,\"clock\":0},\"item\":{\"client\":41,\"clock\":2},\"assoc\":-2}", "00290242", 41, 0, 2, -2, "nested-2--2", True)
    check_oracle(doc, nested_relative_from_index(doc, 41, parent, 3, -2), "{\"type\":{\"client\":41,\"clock\":0},\"item\":{\"client\":41,\"clock\":3},\"assoc\":-2}", "00290342", 41, 0, 3, -2, "nested-3--2", True)
    check_oracle(doc, nested_relative_from_index(doc, 41, parent, 4, -2), "{\"type\":{\"client\":41,\"clock\":0},\"item\":{\"client\":41,\"clock\":4},\"assoc\":-2}", "00290442", 41, 0, 4, -2, "nested-4--2", True)
    check_oracle(doc, nested_relative_from_index(doc, 41, parent, 5, -2), "{\"type\":{\"client\":41,\"clock\":0},\"item\":{\"client\":41,\"clock\":4},\"assoc\":-2}", "00290442", 41, 0, 4, -2, "nested-5--2", True)
    check_oracle(doc, nested_relative_from_index(doc, 41, parent, 6, -2), "{\"type\":{\"client\":41,\"clock\":0},\"item\":{\"client\":41,\"clock\":4},\"assoc\":-2}", "00290442", 41, 0, 4, -2, "nested-6--2", True)
    check_oracle(doc, nested_relative_from_index(doc, 41, parent, 0, -1), "{\"type\":{\"client\":41,\"clock\":0},\"assoc\":-1}", "02290041", 41, 0, 0, -1, "nested-0--1", True)
    check_oracle(doc, nested_relative_from_index(doc, 41, parent, 1, -1), "{\"type\":{\"client\":41,\"clock\":0},\"item\":{\"client\":41,\"clock\":1},\"assoc\":-1}", "00290141", 41, 0, 1, -1, "nested-1--1", True)
    check_oracle(doc, nested_relative_from_index(doc, 41, parent, 2, -1), "{\"type\":{\"client\":41,\"clock\":0},\"item\":{\"client\":41,\"clock\":2},\"assoc\":-1}", "00290241", 41, 0, 2, -1, "nested-2--1", True)
    check_oracle(doc, nested_relative_from_index(doc, 41, parent, 3, -1), "{\"type\":{\"client\":41,\"clock\":0},\"item\":{\"client\":41,\"clock\":3},\"assoc\":-1}", "00290341", 41, 0, 3, -1, "nested-3--1", True)
    check_oracle(doc, nested_relative_from_index(doc, 41, parent, 4, -1), "{\"type\":{\"client\":41,\"clock\":0},\"item\":{\"client\":41,\"clock\":4},\"assoc\":-1}", "00290441", 41, 0, 4, -1, "nested-4--1", True)
    check_oracle(doc, nested_relative_from_index(doc, 41, parent, 5, -1), "{\"type\":{\"client\":41,\"clock\":0},\"item\":{\"client\":41,\"clock\":4},\"assoc\":-1}", "00290441", 41, 0, 4, -1, "nested-5--1", True)
    check_oracle(doc, nested_relative_from_index(doc, 41, parent, 6, -1), "{\"type\":{\"client\":41,\"clock\":0},\"item\":{\"client\":41,\"clock\":4},\"assoc\":-1}", "00290441", 41, 0, 4, -1, "nested-6--1", True)
    check_oracle(doc, nested_relative_from_index(doc, 41, parent, 0, 0), "{\"type\":{\"client\":41,\"clock\":0},\"item\":{\"client\":41,\"clock\":1},\"assoc\":0}", "00290100", 41, 0, 0, 0, "nested-0-0", True)
    check_oracle(doc, nested_relative_from_index(doc, 41, parent, 1, 0), "{\"type\":{\"client\":41,\"clock\":0},\"item\":{\"client\":41,\"clock\":2},\"assoc\":0}", "00290200", 41, 0, 1, 0, "nested-1-0", True)
    check_oracle(doc, nested_relative_from_index(doc, 41, parent, 2, 0), "{\"type\":{\"client\":41,\"clock\":0},\"item\":{\"client\":41,\"clock\":3},\"assoc\":0}", "00290300", 41, 0, 2, 0, "nested-2-0", True)
    check_oracle(doc, nested_relative_from_index(doc, 41, parent, 3, 0), "{\"type\":{\"client\":41,\"clock\":0},\"item\":{\"client\":41,\"clock\":4},\"assoc\":0}", "00290400", 41, 0, 3, 0, "nested-3-0", True)
    check_oracle(doc, nested_relative_from_index(doc, 41, parent, 4, 0), "{\"type\":{\"client\":41,\"clock\":0},\"assoc\":0}", "02290000", 41, 0, 4, 0, "nested-4-0", True)
    check_oracle(doc, nested_relative_from_index(doc, 41, parent, 5, 0), "{\"type\":{\"client\":41,\"clock\":0},\"assoc\":0}", "02290000", 41, 0, 4, 0, "nested-5-0", True)
    check_oracle(doc, nested_relative_from_index(doc, 41, parent, 6, 0), "{\"type\":{\"client\":41,\"clock\":0},\"assoc\":0}", "02290000", 41, 0, 4, 0, "nested-6-0", True)
    check_oracle(doc, nested_relative_from_index(doc, 41, parent, 0, 1), "{\"type\":{\"client\":41,\"clock\":0},\"item\":{\"client\":41,\"clock\":1},\"assoc\":1}", "00290101", 41, 0, 0, 1, "nested-0-1", True)
    check_oracle(doc, nested_relative_from_index(doc, 41, parent, 1, 1), "{\"type\":{\"client\":41,\"clock\":0},\"item\":{\"client\":41,\"clock\":2},\"assoc\":1}", "00290201", 41, 0, 1, 1, "nested-1-1", True)
    check_oracle(doc, nested_relative_from_index(doc, 41, parent, 2, 1), "{\"type\":{\"client\":41,\"clock\":0},\"item\":{\"client\":41,\"clock\":3},\"assoc\":1}", "00290301", 41, 0, 2, 1, "nested-2-1", True)
    check_oracle(doc, nested_relative_from_index(doc, 41, parent, 3, 1), "{\"type\":{\"client\":41,\"clock\":0},\"item\":{\"client\":41,\"clock\":4},\"assoc\":1}", "00290401", 41, 0, 3, 1, "nested-3-1", True)
    check_oracle(doc, nested_relative_from_index(doc, 41, parent, 4, 1), "{\"type\":{\"client\":41,\"clock\":0},\"assoc\":1}", "02290001", 41, 0, 4, 1, "nested-4-1", True)
    check_oracle(doc, nested_relative_from_index(doc, 41, parent, 5, 1), "{\"type\":{\"client\":41,\"clock\":0},\"assoc\":1}", "02290001", 41, 0, 4, 1, "nested-5-1", True)
    check_oracle(doc, nested_relative_from_index(doc, 41, parent, 6, 1), "{\"type\":{\"client\":41,\"clock\":0},\"assoc\":1}", "02290001", 41, 0, 4, 1, "nested-6-1", True)
    check_oracle(doc, nested_relative_from_index(doc, 41, parent, 0, 2), "{\"type\":{\"client\":41,\"clock\":0},\"item\":{\"client\":41,\"clock\":1},\"assoc\":2}", "00290102", 41, 0, 0, 2, "nested-0-2", True)
    check_oracle(doc, nested_relative_from_index(doc, 41, parent, 1, 2), "{\"type\":{\"client\":41,\"clock\":0},\"item\":{\"client\":41,\"clock\":2},\"assoc\":2}", "00290202", 41, 0, 1, 2, "nested-1-2", True)
    check_oracle(doc, nested_relative_from_index(doc, 41, parent, 2, 2), "{\"type\":{\"client\":41,\"clock\":0},\"item\":{\"client\":41,\"clock\":3},\"assoc\":2}", "00290302", 41, 0, 2, 2, "nested-2-2", True)
    check_oracle(doc, nested_relative_from_index(doc, 41, parent, 3, 2), "{\"type\":{\"client\":41,\"clock\":0},\"item\":{\"client\":41,\"clock\":4},\"assoc\":2}", "00290402", 41, 0, 3, 2, "nested-3-2", True)
    check_oracle(doc, nested_relative_from_index(doc, 41, parent, 4, 2), "{\"type\":{\"client\":41,\"clock\":0},\"assoc\":2}", "02290002", 41, 0, 4, 2, "nested-4-2", True)
    check_oracle(doc, nested_relative_from_index(doc, 41, parent, 5, 2), "{\"type\":{\"client\":41,\"clock\":0},\"assoc\":2}", "02290002", 41, 0, 4, 2, "nested-5-2", True)
    check_oracle(doc, nested_relative_from_index(doc, 41, parent, 6, 2), "{\"type\":{\"client\":41,\"clock\":0},\"assoc\":2}", "02290002", 41, 0, 4, 2, "nested-6-2", True)
    var before = nested_relative_from_index(doc, 41, parent, 0, -1)
    var after = nested_relative_from_index(doc, 41, parent, 4)
    var inner = nested_relative_from_index(doc, 41, parent, 2)
    var left = nested_relative_from_index(doc, 41, parent, 2, -1)
    var live = nested_relative_from_index(doc, 41, parent, 3)
    doc.apply_update(from_hex("010429000701056974656d730204002900016184290104f09f988084290301620129010202"))
    check_oracle(doc, before, "{\"type\":{\"client\":41,\"clock\":0},\"assoc\":-1}", "02290041", 41, 0, 0, -1, "tombstone-before", True)
    check_oracle(doc, after, "{\"type\":{\"client\":41,\"clock\":0},\"assoc\":0}", "02290000", 41, 0, 2, 0, "tombstone-after", True)
    check_oracle(doc, inner, "{\"type\":{\"client\":41,\"clock\":0},\"item\":{\"client\":41,\"clock\":3},\"assoc\":0}", "00290300", 41, 0, 1, 0, "tombstone-inner", True)
    check_oracle(doc, left, "{\"type\":{\"client\":41,\"clock\":0},\"item\":{\"client\":41,\"clock\":2},\"assoc\":-1}", "00290241", 41, 0, 1, -1, "tombstone-left", True)
    check_oracle(doc, live, "{\"type\":{\"client\":41,\"clock\":0},\"item\":{\"client\":41,\"clock\":4},\"assoc\":0}", "00290400", 41, 0, 1, 0, "tombstone-live", True)
    doc.nested_insert(41, parent, 1, "XY")
    check_oracle(doc, inner, "{\"type\":{\"client\":41,\"clock\":0},\"item\":{\"client\":41,\"clock\":3},\"assoc\":0}", "00290300", 41, 0, 1, 0, "replacement-inner", True)
    check_oracle(doc, left, "{\"type\":{\"client\":41,\"clock\":0},\"item\":{\"client\":41,\"clock\":2},\"assoc\":-1}", "00290241", 41, 0, 1, -1, "replacement-left", True)
    check_oracle(doc, live, "{\"type\":{\"client\":41,\"clock\":0},\"item\":{\"client\":41,\"clock\":4},\"assoc\":0}", "00290400", 41, 0, 3, 0, "replacement-live", True)
    manager(doc, 0)
    doc.delete(0, 1)
    check_oracle(doc, before, "{\"type\":{\"client\":41,\"clock\":0},\"assoc\":-1}", "02290041", 41, 0, 0, -1, "parent-deleted-before", True)
    check_oracle(doc, after, "{\"type\":{\"client\":41,\"clock\":0},\"assoc\":0}", "02290000", 41, 0, 0, 0, "parent-deleted-after", True)
    check_oracle(doc, inner, "{\"type\":{\"client\":41,\"clock\":0},\"item\":{\"client\":41,\"clock\":3},\"assoc\":0}", "00290300", 41, 0, 0, 0, "parent-deleted-inner", True)
    check_oracle(doc, live, "{\"type\":{\"client\":41,\"clock\":0},\"item\":{\"client\":41,\"clock\":4},\"assoc\":0}", "00290400", 41, 0, 0, 0, "parent-deleted-live", True)
    undo(doc)
    check_oracle(doc, before, "{\"type\":{\"client\":41,\"clock\":0},\"assoc\":-1}", "02290041", 41, 7, 0, -1, "parent-undo-before", True)
    check_oracle(doc, before, "{\"type\":{\"client\":41,\"clock\":0},\"assoc\":-1}", "02290041", 41, 0, 0, -1, "parent-undo-no-follow-before", False)
    check_oracle(doc, after, "{\"type\":{\"client\":41,\"clock\":0},\"assoc\":0}", "02290000", 41, 7, 4, 0, "parent-undo-after", True)
    check_oracle(doc, after, "{\"type\":{\"client\":41,\"clock\":0},\"assoc\":0}", "02290000", 41, 0, 0, 0, "parent-undo-no-follow-after", False)
    check_oracle(doc, inner, "{\"type\":{\"client\":41,\"clock\":0},\"item\":{\"client\":41,\"clock\":3},\"assoc\":0}", "00290300", 41, 0, 0, 0, "parent-undo-inner", True)
    check_oracle(doc, inner, "{\"type\":{\"client\":41,\"clock\":0},\"item\":{\"client\":41,\"clock\":3},\"assoc\":0}", "00290300", 41, 0, 0, 0, "parent-undo-no-follow-inner", False)
    check_oracle(doc, live, "{\"type\":{\"client\":41,\"clock\":0},\"item\":{\"client\":41,\"clock\":4},\"assoc\":0}", "00290400", 41, 7, 3, 0, "parent-undo-live", True)
    check_oracle(doc, live, "{\"type\":{\"client\":41,\"clock\":0},\"item\":{\"client\":41,\"clock\":4},\"assoc\":0}", "00290400", 41, 0, 0, 0, "parent-undo-no-follow-live", False)
    redo(doc)
    check_oracle(doc, after, "{\"type\":{\"client\":41,\"clock\":0},\"assoc\":0}", "02290000", 41, 7, 0, 0, "parent-redo-after", True)
    check_oracle(doc, inner, "{\"type\":{\"client\":41,\"clock\":0},\"item\":{\"client\":41,\"clock\":3},\"assoc\":0}", "00290300", 41, 0, 0, 0, "parent-redo-inner", True)
    check_oracle(doc, live, "{\"type\":{\"client\":41,\"clock\":0},\"item\":{\"client\":41,\"clock\":4},\"assoc\":0}", "00290400", 41, 7, 0, 0, "parent-redo-live", True)


def check_root_redone() raises:
    var doc = Doc(51)
    doc.insert(0, "abcd")
    var saved = relative_from_index(doc, 2)
    manager(doc, 0)
    doc.delete(0, 4)
    check_oracle(doc, saved, "{\"tname\":\"text\",\"item\":{\"client\":51,\"clock\":2},\"assoc\":0}", "00330200", -1, 0, 0, 0, "root-deleted", True)
    undo(doc)
    check_oracle(doc, saved, "{\"tname\":\"text\",\"item\":{\"client\":51,\"clock\":2},\"assoc\":0}", "00330200", -1, 0, 2, 0, "root-undo", True)
    check_oracle(doc, saved, "{\"tname\":\"text\",\"item\":{\"client\":51,\"clock\":2},\"assoc\":0}", "00330200", -1, 0, 4, 0, "root-undo-no-follow", False)
    doc.insert(0, "X")
    check_oracle(doc, saved, "{\"tname\":\"text\",\"item\":{\"client\":51,\"clock\":2},\"assoc\":0}", "00330200", -1, 0, 3, 0, "root-prepend", True)
    check_oracle(doc, relative_from_index(doc, 0, -9007199254740991), "{\"tname\":\"text\",\"assoc\":-9007199254740991}", "010474657874ffffffffffffff1f", -1, 0, 0, -9007199254740991, "large--9007199254740991", True)
    check_oracle(doc, relative_from_index(doc, 0, -2147483648), "{\"tname\":\"text\",\"assoc\":-2147483648}", "010474657874c080808010", -1, 0, 0, -2147483648, "large--2147483648", True)
    check_oracle(doc, relative_from_index(doc, 0, 2147483648), "{\"tname\":\"text\",\"item\":{\"client\":51,\"clock\":8},\"assoc\":2147483648}", "0033088080808010", -1, 0, 0, 2147483648, "large-2147483648", True)
    check_oracle(doc, relative_from_index(doc, 0, 9007199254740991), "{\"tname\":\"text\",\"item\":{\"client\":51,\"clock\":8},\"assoc\":9007199254740991}", "003308bfffffffffffff1f", -1, 0, 0, 9007199254740991, "large-9007199254740991", True)

    var chained = Doc(52)
    chained.insert(0, "abcd")
    var chained_saved = relative_from_index(chained, 2)
    manager(chained, 0)
    chained.delete(0, 4)
    undo(chained)
    check_oracle(chained, chained_saved, "{\"tname\":\"text\",\"item\":{\"client\":52,\"clock\":2},\"assoc\":0}", "00340200", -1, 0, 2, 0, "chain-undo", True)
    redo(chained)
    check_oracle(chained, chained_saved, "{\"tname\":\"text\",\"item\":{\"client\":52,\"clock\":2},\"assoc\":0}", "00340200", -1, 0, 0, 0, "chain-redo", True)
    undo(chained)
    check_oracle(chained, chained_saved, "{\"tname\":\"text\",\"item\":{\"client\":52,\"clock\":2},\"assoc\":0}", "00340200", -1, 0, 2, 0, "chain-second-undo", True)
    check_oracle(chained, chained_saved, "{\"tname\":\"text\",\"item\":{\"client\":52,\"clock\":2},\"assoc\":0}", "00340200", -1, 0, 4, 0, "chain-second-undo-no-follow", False)


def check_all_deleted() raises:
    var doc = Doc(61, "items", "array")
    doc.apply_update(from_hex("01023d000701056974656d730204003d00026162013d010102"))
    check_oracle(doc, nested_relative_from_index(doc, 61, 0, 0, -1), "{\"type\":{\"client\":61,\"clock\":0},\"assoc\":-1}", "023d0041", 61, 0, 0, -1, "all-deleted-0--1", True)
    check_oracle(doc, nested_relative_from_index(doc, 61, 0, 1, -1), "{\"type\":{\"client\":61,\"clock\":0},\"item\":{\"client\":61,\"clock\":2},\"assoc\":-1}", "003d0241", 61, 0, 0, -1, "all-deleted-1--1", True)
    check_oracle(doc, nested_relative_from_index(doc, 61, 0, 4, -1), "{\"type\":{\"client\":61,\"clock\":0},\"item\":{\"client\":61,\"clock\":2},\"assoc\":-1}", "003d0241", 61, 0, 0, -1, "all-deleted-4--1", True)
    check_oracle(doc, nested_relative_from_index(doc, 61, 0, 0, 0), "{\"type\":{\"client\":61,\"clock\":0},\"assoc\":0}", "023d0000", 61, 0, 0, 0, "all-deleted-0-0", True)
    check_oracle(doc, nested_relative_from_index(doc, 61, 0, 1, 0), "{\"type\":{\"client\":61,\"clock\":0},\"assoc\":0}", "023d0000", 61, 0, 0, 0, "all-deleted-1-0", True)
    check_oracle(doc, nested_relative_from_index(doc, 61, 0, 4, 0), "{\"type\":{\"client\":61,\"clock\":0},\"assoc\":0}", "023d0000", 61, 0, 0, 0, "all-deleted-4-0", True)
    check_oracle(doc, nested_relative_from_index(doc, 61, 0, 0, 1), "{\"type\":{\"client\":61,\"clock\":0},\"assoc\":1}", "023d0001", 61, 0, 0, 1, "all-deleted-0-1", True)
    check_oracle(doc, nested_relative_from_index(doc, 61, 0, 1, 1), "{\"type\":{\"client\":61,\"clock\":0},\"assoc\":1}", "023d0001", 61, 0, 0, 1, "all-deleted-1-1", True)
    check_oracle(doc, nested_relative_from_index(doc, 61, 0, 4, 1), "{\"type\":{\"client\":61,\"clock\":0},\"assoc\":1}", "023d0001", 61, 0, 0, 1, "all-deleted-4-1", True)


def check_other_nested_types() raises:
    var array = Doc(81, "items", "array")
    var array_parent = array.insert_type(0, "array")
    var values = List[AnyValue]()
    values.append(any_int(10))
    values.append(any_int(20))
    values.append(any_int(30))
    array.nested_insert_any(81, array_parent, 0, values)
    check_oracle(array, nested_relative_from_index(array, 81, array_parent, 0, -1), "{\"type\":{\"client\":81,\"clock\":0},\"assoc\":-1}", "02510041", 81, 0, 0, -1, "array-0--1", True)
    check_oracle(array, nested_relative_from_index(array, 81, array_parent, 1, -1), "{\"type\":{\"client\":81,\"clock\":0},\"item\":{\"client\":81,\"clock\":1},\"assoc\":-1}", "00510141", 81, 0, 1, -1, "array-1--1", True)
    check_oracle(array, nested_relative_from_index(array, 81, array_parent, 3, -1), "{\"type\":{\"client\":81,\"clock\":0},\"item\":{\"client\":81,\"clock\":3},\"assoc\":-1}", "00510341", 81, 0, 3, -1, "array-3--1", True)
    check_oracle(array, nested_relative_from_index(array, 81, array_parent, 0, 0), "{\"type\":{\"client\":81,\"clock\":0},\"item\":{\"client\":81,\"clock\":1},\"assoc\":0}", "00510100", 81, 0, 0, 0, "array-0-0", True)
    check_oracle(array, nested_relative_from_index(array, 81, array_parent, 1, 0), "{\"type\":{\"client\":81,\"clock\":0},\"item\":{\"client\":81,\"clock\":2},\"assoc\":0}", "00510200", 81, 0, 1, 0, "array-1-0", True)
    check_oracle(array, nested_relative_from_index(array, 81, array_parent, 3, 0), "{\"type\":{\"client\":81,\"clock\":0},\"assoc\":0}", "02510000", 81, 0, 3, 0, "array-3-0", True)
    check_oracle(array, nested_relative_from_index(array, 81, array_parent, 0, 1), "{\"type\":{\"client\":81,\"clock\":0},\"item\":{\"client\":81,\"clock\":1},\"assoc\":1}", "00510101", 81, 0, 0, 1, "array-0-1", True)
    check_oracle(array, nested_relative_from_index(array, 81, array_parent, 1, 1), "{\"type\":{\"client\":81,\"clock\":0},\"item\":{\"client\":81,\"clock\":2},\"assoc\":1}", "00510201", 81, 0, 1, 1, "array-1-1", True)
    check_oracle(array, nested_relative_from_index(array, 81, array_parent, 3, 1), "{\"type\":{\"client\":81,\"clock\":0},\"assoc\":1}", "02510001", 81, 0, 3, 1, "array-3-1", True)
    var mapped = Doc(82, "items", "array")
    var map_parent = mapped.insert_type(0, "map")
    mapped.nested_map_set(82, map_parent, "a", any_int(1))
    check_oracle(mapped, nested_relative_from_index(mapped, 82, map_parent, 0, -1), "{\"type\":{\"client\":82,\"clock\":0},\"assoc\":-1}", "02520041", 82, 0, 0, -1, "map--1", True)
    check_oracle(mapped, nested_relative_from_index(mapped, 82, map_parent, 0, 0), "{\"type\":{\"client\":82,\"clock\":0},\"assoc\":0}", "02520000", 82, 0, 0, 0, "map-0", True)
    var xml = Doc(83, "xml", "xml")
    var element = xml.insert_xml_element(0, "p")
    var text = xml.insert_xml_text(83, element, 0, "hi")
    var fragment = xml.nested_insert_xml_fragment(83, element, 1)
    _ = xml.nested_insert_xml_element(83, fragment, 0, "span")
    check_oracle(xml, nested_relative_from_index(xml, 83, element, 0, -1), "{\"type\":{\"client\":83,\"clock\":0},\"assoc\":-1}", "02530041", 83, 0, 0, -1, "xml-element-0--1", True)
    check_oracle(xml, nested_relative_from_index(xml, 83, element, 1, -1), "{\"type\":{\"client\":83,\"clock\":0},\"item\":{\"client\":83,\"clock\":1},\"assoc\":-1}", "00530141", 83, 0, 1, -1, "xml-element-1--1", True)
    check_oracle(xml, nested_relative_from_index(xml, 83, element, 0, 0), "{\"type\":{\"client\":83,\"clock\":0},\"item\":{\"client\":83,\"clock\":1},\"assoc\":0}", "00530100", 83, 0, 0, 0, "xml-element-0-0", True)
    check_oracle(xml, nested_relative_from_index(xml, 83, element, 1, 0), "{\"type\":{\"client\":83,\"clock\":0},\"item\":{\"client\":83,\"clock\":4},\"assoc\":0}", "00530400", 83, 0, 1, 0, "xml-element-1-0", True)
    check_oracle(xml, nested_relative_from_index(xml, 83, text, 0, -1), "{\"type\":{\"client\":83,\"clock\":1},\"assoc\":-1}", "02530141", 83, 1, 0, -1, "xml-text-0--1", True)
    check_oracle(xml, nested_relative_from_index(xml, 83, text, 1, -1), "{\"type\":{\"client\":83,\"clock\":1},\"item\":{\"client\":83,\"clock\":2},\"assoc\":-1}", "00530241", 83, 1, 1, -1, "xml-text-1--1", True)
    check_oracle(xml, nested_relative_from_index(xml, 83, text, 0, 0), "{\"type\":{\"client\":83,\"clock\":1},\"item\":{\"client\":83,\"clock\":2},\"assoc\":0}", "00530200", 83, 1, 0, 0, "xml-text-0-0", True)
    check_oracle(xml, nested_relative_from_index(xml, 83, text, 1, 0), "{\"type\":{\"client\":83,\"clock\":1},\"item\":{\"client\":83,\"clock\":3},\"assoc\":0}", "00530300", 83, 1, 1, 0, "xml-text-1-0", True)
    check_oracle(xml, nested_relative_from_index(xml, 83, fragment, 0, -1), "{\"type\":{\"client\":83,\"clock\":4},\"assoc\":-1}", "02530441", 83, 4, 0, -1, "xml-fragment-0--1", True)
    check_oracle(xml, nested_relative_from_index(xml, 83, fragment, 1, -1), "{\"type\":{\"client\":83,\"clock\":4},\"item\":{\"client\":83,\"clock\":5},\"assoc\":-1}", "00530541", 83, 4, 1, -1, "xml-fragment-1--1", True)
    check_oracle(xml, nested_relative_from_index(xml, 83, fragment, 0, 0), "{\"type\":{\"client\":83,\"clock\":4},\"item\":{\"client\":83,\"clock\":5},\"assoc\":0}", "00530500", 83, 4, 0, 0, "xml-fragment-0-0", True)
    check_oracle(xml, nested_relative_from_index(xml, 83, fragment, 1, 0), "{\"type\":{\"client\":83,\"clock\":4},\"assoc\":0}", "02530400", 83, 4, 1, 0, "xml-fragment-1-0", True)


def expect_bad_absolute(doc: Doc, pos: RelativePosition) raises:
    var rejected = False
    try:
        _ = absolute_position(doc, pos)
    except:
        rejected = True
    if not rejected:
        raise Error("invalid absolute accepted")


def expect_bad_wire(wire: String) raises:
    var rejected = False
    try:
        _ = decode_relative(from_hex(wire))
    except:
        rejected = True
    if not rejected:
        raise Error("invalid relative wire accepted: " + wire)


def check_invalid_and_legacy() raises:
    var doc = Doc(71)
    doc.insert(0, "abc")
    expect_bad_absolute(doc, relative_from_json("{}"))
    expect_bad_absolute(doc, relative_from_json("{\"tname\":\"missing\"}"))
    expect_bad_absolute(doc, relative_from_json("{\"item\":{\"client\":71,\"clock\":3}}"))
    expect_bad_absolute(doc, relative_from_json("{\"item\":{\"client\":72,\"clock\":0}}"))
    expect_bad_absolute(doc, relative_from_json("{\"type\":{\"client\":71,\"clock\":0}}"))
    var rejected = False
    try:
        _ = encode_relative(relative_from_json("{}"))
    except:
        rejected = True
    if not rejected:
        raise Error("unanchored relative encoded")
    rejected = False
    try:
        _ = relative_from_index(doc, -1)
    except:
        rejected = True
    if not rejected:
        raise Error("negative position index accepted")
    rejected = False
    try:
        _ = nested_relative_from_index(doc, 71, 0, 0)
    except:
        rejected = True
    if not rejected:
        raise Error("non-type parent accepted")
    expect_bad_wire("")
    expect_bad_wire("03")
    expect_bad_wire("02")
    expect_bad_wire("0247")
    expect_bad_wire("02470080")
    expect_bad_wire("0247008080808080808020")
    if absolute_index(doc, decode_relative(from_hex("004701"))) != 1:
        raise Error("legacy item association")
    if absolute_index(doc, decode_relative(from_hex("010474657874"))) != 3:
        raise Error("legacy root association")
    var nested = Doc(72, "items", "array")
    var parent = nested.insert_type(0, "text")
    nested.nested_insert(72, parent, 0, "abc")
    if absolute_index(nested, decode_relative(from_hex("024800"))) != 3:
        raise Error("legacy nested association")
    var saved = nested_relative_from_index(nested, 72, parent, 1)
    var boundary = nested_relative_from_index(nested, 72, parent, 3)
    nested.delete(0, 1)
    nested.try_gc()
    expect_bad_absolute(nested, saved)
    expect_bad_absolute(nested, boundary)
    var root_saved = relative_from_index(doc, 1)
    doc.delete(0, 3)
    doc.try_gc()
    if absolute_index(doc, root_saved) != 0:
        raise Error("root ContentDeleted item position")


def main() raises:
    check_nested()
    check_root_redone()
    check_all_deleted()
    check_other_nested_types()
    check_invalid_and_legacy()
    print("relative position Yjs fixtures passed")
