"""Small replay protocol used by differential.cjs; keeps Yjs out of the library."""
from std.collections import List
from std.sys import argv
from ymo.doc import Doc, AnyValue, Snapshot, any_int, to_delta, apply_delta, snapshot, doc_from_snapshot, cleanup_ytext


comptime OP_NEW = "new"
comptime OP_NEW_KIND = "new-kind"
comptime OP_NEW_RETAINED = "new-retained"
comptime OP_SELECT_ROOT = "select-root"
comptime OP_SAVE_SNAPSHOT = "save-snapshot"
comptime OP_RESTORE_SNAPSHOT = "restore-snapshot"
comptime OP_XML_ELEMENT = "xml-element"
comptime OP_INSERT = "insert"
comptime OP_INSERT_EMBED = "insert-embed"
comptime OP_INSERT_MARK = "insert-mark"
comptime OP_INSERT_TWO_MARKS = "insert-two-marks"
comptime OP_INSERT_ANY = "insert-any"
comptime OP_INSERT_TYPE = "insert-type"
comptime OP_ATTRIBUTE_SET = "attr-set"
comptime OP_ATTRIBUTE_REMOVE = "attr-remove"
comptime OP_ATTRIBUTE_GET = "attr-get"
comptime OP_MAP_SET = "map-set"
comptime OP_MAP_DELETE = "map-delete"
comptime OP_NESTED_MAP_SET = "nested-map-set"
comptime OP_NESTED_INSERT = "nested-insert"
comptime OP_FORMAT = "format"
comptime OP_DELTA_APPLY = "delta-apply"
comptime OP_DELETE = "delete"
comptime OP_APPLY = "apply"
comptime OP_RAW_APPLY = "raw-apply"
comptime OP_CLEANUP = "cleanup"
comptime OP_CLEANUP_COUNT = "cleanup-count"
comptime OP_APPLY_V2 = "apply-v2"
comptime OP_TEXT = "text"
comptime OP_VECTOR = "vector"
comptime OP_UPDATE = "update"
comptime OP_UPDATE_V2 = "update-v2"
comptime OP_DIFF = "diff"
comptime OP_DIFF_V2 = "diff-v2"
comptime OP_JSON = "json"
comptime OP_DELTA = "delta"


def from_hex(text: String) raises -> List[UInt8]:
    var raw = text.as_bytes()
    if len(raw) % 2:
        raise Error("odd hex input")
    var result = List[UInt8]()
    for index in range(0, len(raw), 2):
        var value = 0
        for offset in range(2):
            var byte = Int(raw[index + offset])
            var digit = byte - 48 if byte <= 57 else byte - 87
            if digit < 0 or digit > 15:
                raise Error("invalid hex input")
            value = value * 16 + digit
        result.append(UInt8(value))
    return result^


def to_hex(data: List[UInt8]) -> String:
    var digits = String("0123456789abcdef")
    var raw = digits.as_bytes()
    var result = String()
    for index in range(len(data)):
        var byte = Int(data[index])
        result += chr(Int(raw[byte // 16]))
        result += chr(Int(raw[byte % 16]))
    return result^


def string_from_hex(text: String) raises -> String:
    var data = from_hex(text)
    return String(from_utf8=data[:])


def print_string(text: String):
    var raw = text.as_bytes()
    var data = List[UInt8]()
    for index in range(len(raw)):
        data.append(raw[index])
    print(to_hex(data))


def main() raises:
    var args = argv()
    var docs = List[Doc]()
    var snapshots = List[Snapshot]()
    var cursor = 1
    while cursor < len(args):
        var operation = args[cursor]
        var slot = Int(args[cursor + 1])
        cursor += 2
        if operation == OP_NEW:
            docs.append(Doc(slot))
        elif operation == OP_NEW_KIND:
            docs.append(Doc(slot, args[cursor], args[cursor]))
            cursor += 1
        elif operation == OP_NEW_RETAINED:
            docs.append(Doc(slot, gc=False))
        elif operation == OP_SELECT_ROOT:
            docs[slot].select_root(string_from_hex(args[cursor]), args[cursor + 1])
            cursor += 2
        elif operation == OP_SAVE_SNAPSHOT:
            snapshots.append(snapshot(docs[slot]))
        elif operation == OP_RESTORE_SNAPSHOT:
            docs.append(doc_from_snapshot(docs[slot], snapshots[Int(args[cursor])]))
            cursor += 1
        elif operation == OP_XML_ELEMENT:
            _ = docs[slot].insert_xml_element(Int(args[cursor]), string_from_hex(args[cursor + 1]))
            cursor += 2
        elif operation == OP_INSERT:
            var index = Int(args[cursor])
            var bytes = from_hex(args[cursor + 1])
            docs[slot].insert(index, String(from_utf8=bytes[:]))
            cursor += 2
        elif operation == OP_INSERT_EMBED:
            docs[slot].insert_embed(Int(args[cursor]), string_from_hex(args[cursor + 1]))
            cursor += 2
        elif operation == OP_INSERT_MARK:
            docs[slot].insert_with_mark(
                Int(args[cursor]), string_from_hex(args[cursor + 1]),
                string_from_hex(args[cursor + 2]), string_from_hex(args[cursor + 3]),
            )
            cursor += 4
        elif operation == OP_INSERT_TWO_MARKS:
            docs[slot].insert_with_two_marks(
                Int(args[cursor]), string_from_hex(args[cursor + 1]),
                string_from_hex(args[cursor + 2]), string_from_hex(args[cursor + 3]),
                string_from_hex(args[cursor + 4]), string_from_hex(args[cursor + 5]),
            )
            cursor += 6
        elif operation == OP_INSERT_ANY:
            var values = List[AnyValue]()
            values.append(any_int(Int(args[cursor + 1])))
            docs[slot].insert_any(Int(args[cursor]), values)
            cursor += 2
        elif operation == OP_INSERT_TYPE:
            _ = docs[slot].insert_type(Int(args[cursor]), args[cursor + 1])
            cursor += 2
        elif operation == OP_ATTRIBUTE_SET:
            docs[slot].set_attribute(string_from_hex(args[cursor]), any_int(Int(args[cursor + 1])))
            cursor += 2
        elif operation == OP_ATTRIBUTE_REMOVE:
            docs[slot].remove_attribute(string_from_hex(args[cursor]))
            cursor += 1
        elif operation == OP_ATTRIBUTE_GET:
            var key = string_from_hex(args[cursor])
            var props = docs[slot].get_attributes()
            if key in props:
                print(props[key].value.number)
            else:
                print("missing")
            cursor += 1
        elif operation == OP_MAP_SET:
            docs[slot].map_set(string_from_hex(args[cursor]), any_int(Int(args[cursor + 1])))
            cursor += 2
        elif operation == OP_MAP_DELETE:
            docs[slot].map_delete(string_from_hex(args[cursor]))
            cursor += 1
        elif operation == OP_NESTED_MAP_SET:
            docs[slot].nested_map_set(
                Int(args[cursor]), Int(args[cursor + 1]),
                string_from_hex(args[cursor + 2]), any_int(Int(args[cursor + 3])),
            )
            cursor += 4
        elif operation == OP_NESTED_INSERT:
            docs[slot].nested_insert(
                Int(args[cursor]), Int(args[cursor + 1]), Int(args[cursor + 2]),
                string_from_hex(args[cursor + 3]),
            )
            cursor += 4
        elif operation == OP_DELTA_APPLY:
            apply_delta(docs[slot], string_from_hex(args[cursor]))
            cursor += 1
        elif operation == OP_FORMAT:
            docs[slot].format_range(
                Int(args[cursor]), Int(args[cursor + 1]),
                string_from_hex(args[cursor + 2]), string_from_hex(args[cursor + 3]),
            )
            cursor += 4
        elif operation == OP_DELETE:
            docs[slot].delete(Int(args[cursor]), Int(args[cursor + 1]))
            cursor += 2
        elif operation == OP_RAW_APPLY:
            # Test-only setup of a valid local state that has not been cleaned.
            docs[slot].store.apply_update(from_hex(args[cursor]))
            cursor += 1
        elif operation == OP_CLEANUP or operation == OP_CLEANUP_COUNT:
            var count = cleanup_ytext(docs[slot])
            if operation == OP_CLEANUP_COUNT:
                print(count)
        elif operation == OP_APPLY or operation == OP_APPLY_V2:
            var update = from_hex(args[cursor])
            if operation == OP_APPLY:
                docs[slot].apply_update(update)
            else:
                docs[slot].apply_update_v2(update)
            cursor += 1
        elif operation == OP_TEXT:
            print_string(docs[slot].to_string())
        elif operation == OP_JSON:
            print_string(docs[slot].to_json())
        elif operation == OP_DELTA:
            print_string(to_delta(docs[slot]))
        elif operation == OP_VECTOR:
            print(to_hex(docs[slot].encode_state_vector()))
        elif operation == OP_UPDATE:
            print(to_hex(docs[slot].encode_update()))
        elif operation == OP_UPDATE_V2:
            print(to_hex(docs[slot].encode_update_v2()))
        elif operation == OP_DIFF or operation == OP_DIFF_V2:
            var vector = from_hex(args[cursor])
            if operation == OP_DIFF:
                print(to_hex(docs[slot].encode_diff(vector)))
            else:
                print(to_hex(docs[slot].encode_diff_v2(vector)))
            cursor += 1
        else:
            raise Error("unknown driver operation")
