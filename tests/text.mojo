from std.collections import List
from ymo.binary import bytes_equal
from ymo.delete_set import DeleteSet
from ymo.any import any_child, any_key
from ymo.doc import AnyValue, Doc, Edit, StateClock, Transaction, any_array, any_bool, any_f32, any_f64
from ymo.doc import attribute_delete_edit, attribute_set_edit, delete_edit, insert_any_edit
from ymo.doc import insert_edit, last_transaction, map_delete_edit, map_set_edit, transact
from ymo.doc import xml_element_edit, xml_text_edit
from ymo.doc import manager, redo, stop_capturing, undo
from ymo.doc import any_bytes, any_bytes_data, any_int, any_is_undefined, any_null, any_object
from ymo.doc import any_string, any_undefined
from ymo.doc import create_snapshot, decode_snapshot, decode_snapshot_v2, doc_from_snapshot
from ymo.doc import empty_snapshot
from ymo.doc import encode_snapshot, encode_snapshot_v2
from ymo.doc import decode_state_vector, encode_state_clocks, equal_snapshots, snapshot
from ymo.doc import Snapshot, snapshot_contains_update
from ymo.doc import array_snapshot, map_get_all_snapshot, map_get_snapshot, snapshot_text
from ymo.doc import TypeChild, deleted_structs, is_parent_of, nested_type_children
from ymo.doc import root_is_parent_of, type_children
from ymo.doc import connector, root_kind, root_name, struct_at
from ymo.doc import set_user, user_of, user_of_deleted
from ymo.doc import convert_update_v1_to_v2, convert_update_v2_to_v1
from ymo.doc import read_update, read_update_v2
from ymo.doc import encode_state_vector_from_update, merge_updates, parse_update_meta
from ymo.doc import DecodedDelete, DecodedStruct, decode_update, decode_update_v2
from ymo.doc import cleanup_ytext, log_type, log_update, log_update_v2
from ymo.doc import encode_state_vector_from_update_v2, merge_updates_v2, parse_update_meta_v2
from ymo.doc import obfuscate_update, obfuscate_update_v2
from ymo.doc import absolute_index, array_event, decode_relative, encode_relative, map_event, xml_event
from ymo.doc import relative_equal, relative_from_index, text_event
from ymo.doc import apply_delta, to_delta
from ymo.doc import RelativePosition, relative_from_json, relative_to_json


def hex_value(byte: Int) raises -> Int:
    if byte >= 48 and byte <= 57:
        return byte - 48
    if byte >= 97 and byte <= 102:
        return byte - 87
    raise Error("bad hex")


def from_hex(text: String) raises -> List[UInt8]:
    var raw = text.as_bytes()
    if len(raw) % 2 != 0:
        raise Error("odd hex")
    var out = List[UInt8]()
    var index = 0
    while index < len(raw):
        var value = hex_value(Int(raw[index])) * 16 + hex_value(Int(raw[index + 1]))
        out.append(UInt8(value))
        index += 2
    return out^


def to_hex(data: List[UInt8]) -> String:
    var digits = String("0123456789abcdef")
    var raw = digits.as_bytes()
    var out = String()
    for index in range(len(data)):
        var byte = Int(data[index])
        out += chr(Int(raw[byte // 16]))
        out += chr(Int(raw[byte % 16]))
    return out^


def expect(mut doc: Doc, text: String, hex_text: String, label: String) raises:
    if doc.to_string() != text:
        raise Error(label + " text")
    var encoded = doc.encode_update()
    var expected = from_hex(hex_text)
    if not bytes_equal(encoded, expected):
        raise Error(label + " bytes " + to_hex(encoded))


def expect_bytes(data: List[UInt8], hex_text: String, label: String) raises:
    var expected = from_hex(hex_text)
    if not bytes_equal(data, expected):
        raise Error(label + " " + to_hex(data))


def expect_event(got: String, want: String, label: String) raises:
    if got != want:
        raise Error(label + " " + got)


def expect_relative_json(pos: RelativePosition, text: String, label: String) raises:
    var written = relative_to_json(pos)
    if written != text:
        raise Error(label + " " + written)
    if not relative_equal(relative_from_json(text), pos):
        raise Error(label + " read")


def expect_pair(pair: StateClock, client: Int, clock: Int, label: String) raises:
    if pair.client != client or pair.clock != clock:
        raise Error(label)


def expect_contained(snap: Snapshot, update: List[UInt8], want: Bool, label: String) raises:
    if snapshot_contains_update(snap, update) != want:
        raise Error(label)


def expect_vector(data: List[UInt8], hex_text: String, label: String) raises:
    var expected = from_hex(hex_text)
    if not bytes_equal(data, expected):
        raise Error(label + " " + to_hex(data))
    var again = encode_state_clocks(decode_state_vector(data))
    if not bytes_equal(again, expected):
        raise Error(label + " round trip " + to_hex(again))


def pack2(left: List[UInt8], right: List[UInt8]) -> List[List[UInt8]]:
    var updates = List[List[UInt8]]()
    updates.append(left.copy())
    updates.append(right.copy())
    return updates^


def expect_value(
    mut doc: Doc,
    index: Int,
    tag: Int,
    number: Int,
    text: String,
    label: String,
) raises:
    var value = doc.get_any(index)
    if value.tag != tag or value.number != number or value.text != text:
        raise Error(label)


def expect_json(mut doc: Doc, index: Int, text: String, label: String) raises:
    if doc.json_at(index) != text:
        raise Error(label)


def array_doc(client: Int) raises -> Doc:
    var doc = Doc(client, "array", "array")
    return doc^


def map_doc(client: Int) raises -> Doc:
    var doc = Doc(client, "map", "map")
    return doc^


def expect_any(value: AnyValue, tag: Int, number: Int, text: String, label: String) raises:
    if value.tag != tag or value.number != number or value.text != text:
        raise Error(label)


def expect_ints(values: List[AnyValue], expected: List[Int], label: String) raises:
    if len(values) != len(expected):
        raise Error(label)
    for index in range(len(values)):
        if values[index].tag != 125 or values[index].number != expected[index] or values[index].text != "":
            raise Error(label)


def expect_keys(keys: List[String], expected: List[String], label: String) raises:
    if len(keys) != len(expected):
        raise Error(label)
    for index in range(len(keys)):
        if keys[index] != expected[index]:
            raise Error(label)


def expect_child(
    child: TypeChild, client: Int, clock: Int, length: Int, deleted: Bool, label: String
) raises:
    if (
        child.client != client
        or child.clock != clock
        or child.length != length
        or child.deleted != deleted
    ):
        raise Error(label)



def expect_decode_struct(
    item: DecodedStruct, client: Int, clock: Int, length: Int, content_ref: Int, label: String
) raises:
    if (
        item.client != client
        or item.clock != clock
        or item.length != length
        or item.content_ref != content_ref
    ):
        raise Error(label)


def expect_decode_delete(item: DecodedDelete, client: Int, clock: Int, length: Int, label: String) raises:
    if item.client != client or item.clock != clock or item.length != length:
        raise Error(label)


def check_decode_updates() raises:
    var empty_bytes = from_hex("0000")
    var empty = decode_update(empty_bytes.copy())
    if len(empty.structs) != 0 or len(empty.deletes) != 0:
        raise Error("empty decode count")
    expect_bytes(empty.encode(), "0000", "empty decode")

    var hi_bytes = from_hex("010101000401047465787402686900")
    var hi = decode_update(hi_bytes.copy())
    if len(hi.structs) != 1 or len(hi.deletes) != 0:
        raise Error("hi decode count")
    expect_decode_struct(hi.structs[0], 1, 0, 2, 4, "hi decode")
    expect_bytes(hi.encode(), "010101000401047465787402686900", "hi decode")

    var deleted_bytes = from_hex("01020100010104746578740184010001690101010001")
    var deleted = decode_update(deleted_bytes.copy())
    if len(deleted.structs) != 2 or len(deleted.deletes) != 1:
        raise Error("deleted content count")
    expect_decode_struct(deleted.structs[0], 1, 0, 1, 1, "deleted content head")
    expect_decode_struct(deleted.structs[1], 1, 1, 1, 4, "deleted content tail")
    expect_decode_delete(deleted.deletes[0], 1, 0, 1, "deleted content range")
    expect_bytes(deleted.encode(), "01020100010104746578740184010001690101010001", "deleted content")

    var kept_bytes = from_hex("0102010004010474657874016884010001690101010001")
    var kept = decode_update(kept_bytes.copy())
    if len(kept.structs) != 2 or len(kept.deletes) != 1:
        raise Error("kept string count")
    expect_decode_struct(kept.structs[0], 1, 0, 1, 4, "kept string head")
    expect_decode_struct(kept.structs[1], 1, 1, 1, 4, "kept string tail")
    expect_decode_delete(kept.deletes[0], 1, 0, 1, "kept string range")
    expect_bytes(kept.encode(), "0102010004010474657874016884010001690101010001", "kept string")

    var gc_bytes = from_hex("01010100000300")
    var gc = decode_update(gc_bytes.copy())
    if len(gc.structs) != 1 or len(gc.deletes) != 0:
        raise Error("gc decode count")
    expect_decode_struct(gc.structs[0], 1, 0, 3, 0, "gc decode")
    expect_bytes(gc.encode(), "01010100000300", "gc decode")

    var skip_bytes = from_hex("010101000a0500")
    var skip = decode_update(skip_bytes.copy())
    if len(skip.structs) != 1 or len(skip.deletes) != 0:
        raise Error("skip decode count")
    expect_decode_struct(skip.structs[0], 1, 0, 5, 10, "skip decode")
    expect_bytes(skip.encode(), "010101000a0500", "skip decode")

    var later_bytes = from_hex("01010101840100015200")
    var later = decode_update(later_bytes.copy())
    if len(later.structs) != 1 or len(later.deletes) != 0:
        raise Error("later clock count")
    expect_decode_struct(later.structs[0], 1, 1, 1, 4, "later clock")
    expect_bytes(later.encode(), "01010101840100015200", "later clock")

    var only_delete_bytes = from_hex("000101010001")
    var only_delete = decode_update(only_delete_bytes.copy())
    if len(only_delete.structs) != 0 or len(only_delete.deletes) != 1:
        raise Error("delete only count")
    expect_decode_delete(only_delete.deletes[0], 1, 0, 1, "delete only")
    expect_bytes(only_delete.encode(), "000101010001", "delete only")

    var any_bytes = from_hex("010101000801056172726179057d01770161787e7900")
    var any_update = decode_update(any_bytes.copy())
    if len(any_update.structs) != 1 or len(any_update.deletes) != 0:
        raise Error("any decode count")
    expect_decode_struct(any_update.structs[0], 1, 0, 5, 8, "any decode")
    expect_bytes(any_update.encode(), "010101000801056172726179057d01770161787e7900", "any decode")

    var embed_bytes = from_hex("0101010005010474657874077b2261223a317d00")
    var embed = decode_update(embed_bytes.copy())
    if len(embed.structs) != 1 or len(embed.deletes) != 0:
        raise Error("embed decode count")
    expect_decode_struct(embed.structs[0], 1, 0, 1, 5, "embed decode")
    expect_bytes(embed.encode(), "0101010005010474657874077b2261223a317d00", "embed decode")

    var clients_bytes = from_hex("0201020004010474657874014201010004010474657874014100")
    var clients = decode_update(clients_bytes.copy())
    if len(clients.structs) != 2 or len(clients.deletes) != 0:
        raise Error("two client decode count")
    expect_decode_struct(clients.structs[0], 2, 0, 1, 4, "two client first")
    expect_decode_struct(clients.structs[1], 1, 0, 1, 4, "two client second")
    expect_bytes(clients.encode(), "0201020004010474657874014201010004010474657874014100", "two client decode")


def check_decode_updates_v2() raises:
    var empty_bytes = from_hex("00000000000001000000000000")
    var empty = decode_update_v2(empty_bytes.copy())
    if len(empty.structs) != 0 or len(empty.deletes) != 0:
        raise Error("v2 empty decode count")
    expect_bytes(empty.encode_v2(), "00000000000001000000000000", "v2 empty decode")

    var hi_bytes = from_hex("0000010100000104090674657874686904020101000001010000")
    var hi = decode_update_v2(hi_bytes.copy())
    if len(hi.structs) != 1 or len(hi.deletes) != 0:
        raise Error("v2 hi decode count")
    expect_decode_struct(hi.structs[0], 1, 0, 2, 4, "v2 hi decode")
    expect_bytes(hi.encode_v2(), "0000010100000104090674657874686904020101000001010000", "v2 hi decode")

    var deleted_bytes = from_hex("00000241000100000301008408057465787469040101010001010102000101010000")
    var deleted = decode_update_v2(deleted_bytes.copy())
    if len(deleted.structs) != 2 or len(deleted.deletes) != 1:
        raise Error("v2 deleted decode count")
    expect_decode_struct(deleted.structs[0], 1, 0, 1, 1, "v2 deleted head")
    expect_decode_struct(deleted.structs[1], 1, 1, 1, 4, "v2 deleted tail")
    expect_decode_delete(deleted.deletes[0], 1, 0, 1, "v2 deleted range")
    expect_bytes(
        deleted.encode_v2(),
        "00000241000100000301008408057465787469040101010001010102000101010000",
        "v2 deleted decode",
    )

    var later_bytes = from_hex("000002410001000001840301520100000001010100")
    var later = decode_update_v2(later_bytes.copy())
    if len(later.structs) != 1 or len(later.deletes) != 0:
        raise Error("v2 later decode count")
    expect_decode_struct(later.structs[0], 1, 1, 1, 4, "v2 later decode")
    expect_bytes(later.encode_v2(), "000002410001000001840301520100000001010100", "v2 later decode")

    var client_bytes = from_hex("00000102000001040805746578745a04010101000001010000")
    var client = decode_update_v2(client_bytes.copy())
    if len(client.structs) != 1 or len(client.deletes) != 0:
        raise Error("v2 client decode count")
    expect_decode_struct(client.structs[0], 2, 0, 1, 4, "v2 client decode")
    expect_bytes(client.encode_v2(), "00000102000001040805746578745a04010101000001010000", "v2 client decode")

    var clients_bytes = from_hex("000002020100000104100b746578745a7465787468690401040201010000020100010000")
    var clients = decode_update_v2(clients_bytes.copy())
    if len(clients.structs) != 2 or len(clients.deletes) != 0:
        raise Error("v2 two client decode count")
    expect_decode_struct(clients.structs[0], 2, 0, 1, 4, "v2 two client first")
    expect_decode_struct(clients.structs[1], 1, 0, 2, 4, "v2 two client second")
    expect_bytes(
        clients.encode_v2(),
        "000002020100000104100b746578745a7465787468690401040201010000020100010000",
        "v2 two client decode",
    )

    # The embed has no lib0 value. Its next byte is an invalid Any tag.
    try:
        _ = decode_update_v2(from_hex("0000010100000105090674657874686904020101000001010000"))
    except e:
        if String(e) != "content any is not implemented":
            raise Error("v2 embed decode message " + String(e))
    else:
        raise Error("v2 embed decode accepted")
    var embed = decode_update(from_hex("0101010005010474657874077b2261223a317d00"))
    var embed_v2 = String("00000101000001050604746578740401010000010100760101617d0100")
    expect_bytes(embed.encode_v2(), embed_v2, "v2 embed rewrite")
    var embed_decoded = decode_update_v2(from_hex(embed_v2))
    if len(embed_decoded.structs) != 1 or len(embed_decoded.deletes) != 0:
        raise Error("v2 embed decode count")
    expect_decode_struct(embed_decoded.structs[0], 1, 0, 1, 5, "v2 embed decode")
    expect_bytes(embed_decoded.encode_v2(), embed_v2, "v2 embed decode rewrite")

    var around_v2 = String(
        "0000024101020002000504008500840a0674657874616204410001010000010300760101617d0100"
    )
    var around_decoded = decode_update_v2(from_hex(around_v2))
    if len(around_decoded.structs) != 3 or len(around_decoded.deletes) != 0:
        raise Error("v2 embed around decode count")
    expect_decode_struct(around_decoded.structs[0], 1, 0, 1, 4, "v2 embed around a")
    expect_decode_struct(around_decoded.structs[1], 1, 1, 1, 5, "v2 embed around embed")
    expect_decode_struct(around_decoded.structs[2], 1, 2, 1, 4, "v2 embed around b")
    expect_bytes(around_decoded.encode_v2(), around_v2, "v2 embed around rewrite")

    var gone_v2 = String("00000101000001010604746578740401010001010101000101010000")
    var gone_decoded = decode_update_v2(from_hex(gone_v2))
    if len(gone_decoded.structs) != 1 or len(gone_decoded.deletes) != 1:
        raise Error("v2 deleted embed decode count")
    expect_decode_struct(gone_decoded.structs[0], 1, 0, 1, 1, "v2 deleted embed struct")
    expect_decode_delete(gone_decoded.deletes[0], 1, 0, 1, "v2 deleted embed range")
    expect_bytes(gone_decoded.encode_v2(), gone_v2, "v2 deleted embed rewrite")

    var bold_v2 = String(
        "0002000202410102000400050600840086130e74657874626f6c646869626f6c644400020401010000010300787e00"
    )
    var bold_decoded = decode_update_v2(from_hex(bold_v2))
    if len(bold_decoded.structs) != 3 or len(bold_decoded.deletes) != 0:
        raise Error("v2 bold decode count")
    expect_decode_struct(bold_decoded.structs[0], 1, 0, 1, 6, "v2 bold open")
    expect_decode_struct(bold_decoded.structs[1], 1, 1, 2, 4, "v2 bold text")
    expect_decode_struct(bold_decoded.structs[2], 1, 3, 1, 6, "v2 bold close")
    expect_bytes(bold_decoded.encode_v2(), bold_v2, "v2 bold rewrite")

    var format_after_v2 = String(
        "0002000202410101020100050400460086130e746578746869626f6c64626f6c640402440001010000010300787e00"
    )
    var format_after_decoded = decode_update_v2(from_hex(format_after_v2))
    if len(format_after_decoded.structs) != 3 or len(format_after_decoded.deletes) != 0:
        raise Error("v2 format after decode count")
    expect_decode_struct(format_after_decoded.structs[0], 1, 0, 2, 4, "v2 format after text")
    expect_decode_struct(format_after_decoded.structs[1], 1, 2, 1, 6, "v2 format after open")
    expect_decode_struct(format_after_decoded.structs[2], 1, 3, 1, 6, "v2 format after close")
    expect_bytes(format_after_decoded.encode_v2(), format_after_v2, "v2 format after rewrite")

    var middle_v2 = String(
        "000200020241030301000201020704008400c600860c08746578746162696904410201010000010400797e00"
    )
    var middle_decoded = decode_update_v2(from_hex(middle_v2))
    if len(middle_decoded.structs) != 4 or len(middle_decoded.deletes) != 0:
        raise Error("v2 middle mark decode count")
    expect_decode_struct(middle_decoded.structs[0], 1, 0, 1, 4, "v2 middle a")
    expect_decode_struct(middle_decoded.structs[1], 1, 1, 1, 4, "v2 middle b")
    expect_decode_struct(middle_decoded.structs[2], 1, 2, 1, 6, "v2 middle open")
    expect_decode_struct(middle_decoded.structs[3], 1, 3, 1, 6, "v2 middle close")
    expect_bytes(middle_decoded.encode_v2(), middle_v2, "v2 middle mark rewrite")

    var two_v2 = String(
        "00030003010241030400020402000706008600840086171074657874626f6c64696869626f6c64694400010204010101000001050078797e7e00"
    )
    var two_decoded = decode_update_v2(from_hex(two_v2))
    if len(two_decoded.structs) != 5 or len(two_decoded.deletes) != 0:
        raise Error("v2 two attr decode count")
    expect_decode_struct(two_decoded.structs[0], 1, 0, 1, 6, "v2 two bold")
    expect_decode_struct(two_decoded.structs[1], 1, 1, 1, 6, "v2 two i")
    expect_decode_struct(two_decoded.structs[2], 1, 2, 2, 4, "v2 two text")
    expect_decode_struct(two_decoded.structs[3], 1, 4, 1, 6, "v2 two close bold")
    expect_decode_struct(two_decoded.structs[4], 1, 5, 1, 6, "v2 two close i")
    expect_bytes(two_decoded.encode_v2(), two_v2, "v2 two attr rewrite")

    var cleared_v2 = String(
        "0000024101020004000501008400810906746578746869040201010002410001030001010200000200"
    )
    var cleared_decoded = decode_update_v2(from_hex(cleared_v2))
    if len(cleared_decoded.structs) != 3 or len(cleared_decoded.deletes) != 2:
        raise Error("v2 cleared decode count")
    expect_decode_struct(cleared_decoded.structs[0], 1, 0, 1, 1, "v2 cleared open")
    expect_decode_struct(cleared_decoded.structs[1], 1, 1, 2, 4, "v2 cleared text")
    expect_decode_struct(cleared_decoded.structs[2], 1, 3, 1, 1, "v2 cleared close")
    expect_decode_delete(cleared_decoded.deletes[0], 1, 0, 1, "v2 cleared delete open")
    expect_decode_delete(cleared_decoded.deletes[1], 1, 3, 1, "v2 cleared delete close")
    expect_bytes(cleared_decoded.encode_v2(), cleared_v2, "v2 cleared rewrite")


def check_to_json() raises:
    var empty_array = array_doc(1)
    if empty_array.to_json() != "[]":
        raise Error("empty array json " + empty_array.to_json())
    expect_bytes(empty_array.encode_update(), "0000", "empty array json")

    var values = List[AnyValue]()
    values.append(any_int(1))
    values.append(any_bool(False))
    values.append(any_null())
    values.append(any_string("z"))
    var mixed = array_doc(1)
    mixed.insert_any(0, values)
    if mixed.to_json() != "[1,false,null,\"z\"]":
        raise Error("array json " + mixed.to_json())
    expect_bytes(
        mixed.encode_update(),
        "010101000801056172726179047d01797e77017a00",
        "array json",
    )
    mixed.delete(1, 1)
    if mixed.to_json() != "[1,null,\"z\"]":
        raise Error("array delete json " + mixed.to_json())
    expect_bytes(
        mixed.encode_update(),
        "010301000801056172726179017d0181010001880101027e77017a0101010101",
        "array delete json",
    )

    var inner = List[AnyValue]()
    inner.append(any_undefined())
    var outer = List[AnyValue]()
    outer.append(any_array(inner))
    var nested = array_doc(1)
    nested.insert_any(0, outer)
    if nested.to_json() != "[[null]]":
        raise Error("nested undefined json " + nested.to_json())
    expect_bytes(
        nested.encode_update(),
        "0101010008010561727261790175017f00",
        "nested undefined json",
    )

    var raw = array_doc(1)
    raw.insert_bytes(0, from_hex("0102"))
    if raw.to_json() != "[{\"0\":1,\"1\":2}]":
        raise Error("binary json " + raw.to_json())
    expect_bytes(
        raw.encode_update(),
        "01010100030105617272617902010200",
        "binary json",
    )

    var empty_map = map_doc(1)
    if empty_map.to_json() != "{}":
        raise Error("empty map json " + empty_map.to_json())
    expect_bytes(empty_map.encode_update(), "0000", "empty map json")

    var keyed = map_doc(1)
    keyed.map_set("b", any_bool(False))
    keyed.map_set("a", any_int(1))
    if keyed.to_json() != "{\"b\":false,\"a\":1}":
        raise Error("map json " + keyed.to_json())
    expect_bytes(
        keyed.encode_update(),
        "010201002801036d6170016201792801036d61700161017d0100",
        "map json",
    )
    keyed.map_delete("b")
    if keyed.to_json() != "{\"a\":1}":
        raise Error("map delete json " + keyed.to_json())
    expect_bytes(
        keyed.encode_update(),
        "010201002101036d61700162012801036d61700161017d010101010001",
        "map delete json",
    )

    var hi = Doc(1)
    hi.insert(0, "hi")
    if hi.to_json() != "hi":
        raise Error("text json " + hi.to_json())
    hi.delete(0, 1)
    if hi.to_json() != "i":
        raise Error("text delete json " + hi.to_json())


def check_log_type() raises:
    var empty = Doc(1)
    expect_event(log_type(empty), "children\ncontent", "log type empty")
    var hi = Doc(1)
    hi.insert(0, "hi")
    expect_event(log_type(hi), "children\n1 0 2 0\ncontent\nhi", "log type hi")
    var chopped = Doc(1)
    chopped.insert(0, "hi")
    chopped.delete(0, 1)
    expect_event(
        log_type(chopped),
        "children\n1 0 1 1\n1 1 1 0\ncontent\ni",
        "log type delete",
    )
    var marked = Doc(1)
    marked.insert_with_mark(0, "hi", "bold", "true")
    expect_event(
        log_type(marked),
        "children\n1 0 1 0\n1 1 2 0\n1 3 1 0\ncontent\nhi",
        "log type mark",
    )
    var numbers = array_doc(1)
    var pair = List[AnyValue]()
    pair.append(any_int(1))
    pair.append(any_int(2))
    numbers.insert_any(0, pair)
    expect_event(log_type(numbers), "children\n1 0 2 0\ncontent\n1\n2", "log type array")
    var keyed = map_doc(1)
    keyed.map_set("a", any_int(1))
    expect_event(log_type(keyed), "children\ncontent", "log type map")


def check_log_updates() raises:
    expect_event(log_update(from_hex("0000")), "", "log empty")
    expect_event(
        log_update(from_hex("010101000401047465787402686900")),
        "struct 1 0 2 4",
        "log hi",
    )
    expect_event(
        log_update(from_hex("01020100010104746578740184010001690101010001")),
        "struct 1 0 1 1\nstruct 1 1 1 4\ndelete 1 0 1",
        "log deleted",
    )
    expect_event(log_update(from_hex("01010100000300")), "struct 1 0 3 0", "log gc")
    expect_event(log_update(from_hex("010101000a0500")), "struct 1 0 5 10", "log skip")
    expect_event(log_update(from_hex("000101010001")), "delete 1 0 1", "log delete")
    expect_event(
        log_update_v2(from_hex("0000010100000104090674657874686904020101000001010000")),
        "struct 1 0 2 4",
        "log v2 hi",
    )
    expect_event(
        log_update_v2(
            from_hex("00000241000100000301008408057465787469040101010001010102000101010000")
        ),
        "struct 1 0 1 1\nstruct 1 1 1 4\ndelete 1 0 1",
        "log v2 deleted",
    )
    try:
        _ = log_update_v2(from_hex("0000010100000105090674657874686904020101000001010000"))
    except e:
        if String(e) != "content any is not implemented":
            raise Error("log v2 embed message " + String(e))
    else:
        raise Error("log v2 embed accepted")
    expect_event(
        log_update_v2(
            from_hex(
                "0002000202410102000400050600840086130e74657874626f6c646869626f6c644400020401010000010300787e00"
            )
        ),
        "struct 1 0 1 6\nstruct 1 1 2 4\nstruct 1 3 1 6",
        "log v2 bold",
    )


def check_obfuscate_updates() raises:
    expect_bytes(
        obfuscate_update(from_hex("010101000401047465787402686900")),
        "010101000401047465787402303000",
        "obfuscate hi",
    )
    expect_bytes(
        obfuscate_update(from_hex("01020100010104746578740184010001690101010001")),
        "01020100010104746578740184010001310101010001",
        "obfuscate deleted",
    )
    expect_bytes(
        obfuscate_update(from_hex("010101000801056172726179057d01770161787e7900")),
        "010101000801056172726179057d007d007d007d007d0000",
        "obfuscate any",
    )
    expect_bytes(
        obfuscate_update(from_hex("010101000201056172726179020131013200")),
        "010101000201056172726179020130013000",
        "obfuscate json",
    )
    expect_bytes(
        obfuscate_update(from_hex("01010100030105617272617902040500")),
        "010101000301056172726179010000",
        "obfuscate binary",
    )
    expect_bytes(
        obfuscate_update(from_hex("0101010005010474657874077b2261223a317d00")),
        "0101010005010474657874027b7d00",
        "obfuscate embed",
    )
    expect_bytes(
        obfuscate_update(from_hex("01010100090105617272617903616263760000")),
        "0101010009010561727261790130760000",
        "obfuscate subdoc",
    )
    expect_bytes(
        obfuscate_update(from_hex("010101002801036d61700161017d0100")),
        "010101002801036d61700130017d0000",
        "obfuscate map",
    )
    expect_bytes(
        obfuscate_update(from_hex("01010100070103786d6c03017000")),
        "01010100070103786d6c03066e6f64652d3000",
        "obfuscate xml",
    )
    expect_bytes(
        obfuscate_update(
            from_hex(
                "010301000601047465787404626f6c64047472756584010002686986010204626f6c64046e756c6c00"
            )
        ),
        "01030100060104746578740130077b2269223a307d8401000231318601020130046e756c6c00",
        "obfuscate format",
    )
    expect_bytes(obfuscate_update(from_hex("01010100000300")), "01010100000300", "obfuscate gc")
    expect_bytes(obfuscate_update(from_hex("010101000a0500")), "010101000a0500", "obfuscate skip")
    expect_bytes(
        obfuscate_update(from_hex("0201020004010474657874014201010004010474657874014100")),
        "0201020004010474657874013001010004010474657874013100",
        "obfuscate two clients",
    )
    expect_bytes(
        obfuscate_update_v2(from_hex("0000010100000104090674657874686904020101000001010000")),
        "0000010100000104090674657874303004020101000001010000",
        "obfuscate v2 hi",
    )
    try:
        _ = obfuscate_update_v2(
            from_hex("0000010100000105090674657874686904020101000001010000")
        )
    except e:
        if String(e) != "content any is not implemented":
            raise Error("obfuscate v2 message " + String(e))
    else:
        raise Error("obfuscate v2 accepted")
    expect_bytes(
        obfuscate_update_v2(
            from_hex(
                "0002000202410102000400050600840086130e74657874626f6c646869626f6c644400020401010000010300787e00"
            )
        ),
        "00020002024101020004000506008400860d0874657874303131300401020101010000010300760101697d007e00",
        "obfuscate v2 bold",
    )


def check_transact() raises:
    var together = Doc(1)
    var both = List[Edit]()
    both.append(insert_edit(0, "h"))
    both.append(insert_edit(1, "i"))
    expect_bytes(transact(together, both), "010101000401047465787402686900", "transact hi")
    expect(together, "hi", "010101000401047465787402686900", "transact hi doc")

    var apart = Doc(1)
    var first = List[Edit]()
    first.append(insert_edit(0, "h"))
    expect_bytes(transact(apart, first), "0101010004010474657874016800", "transact h")
    var second = List[Edit]()
    second.append(insert_edit(1, "i"))
    expect_bytes(transact(apart, second), "01010101840100016900", "transact i")
    expect(apart, "hi", "010101000401047465787402686900", "transact apart doc")

    var deleted = Doc(1)
    var cut = List[Edit]()
    cut.append(insert_edit(0, "hi"))
    cut.append(delete_edit(0, 1))
    expect_bytes(
        transact(deleted, cut),
        "01020100010104746578740184010001690101010001",
        "transact delete h",
    )
    if deleted.to_string() != "i":
        raise Error("transact delete text")
    var quiet = List[Edit]()
    expect_bytes(transact(deleted, quiet), "", "transact empty after delete")
    var fresh = Doc(1)
    var none = List[Edit]()
    expect_bytes(transact(fresh, none), "", "transact empty")
    var zed = List[Edit]()
    zed.append(insert_edit(1, "Z"))
    expect_bytes(transact(deleted, zed), "01010102840101015a00", "transact Z")
    expect(deleted, "iZ", "01020100010104746578740184010002695a0101010001", "transact Z doc")

    var rest = Doc(1)
    rest.insert(0, "hi")
    rest.delete(0, 1)
    var drop_i = List[Edit]()
    drop_i.append(delete_edit(0, 1))
    expect_bytes(transact(rest, drop_i), "000101010101", "transact added delete")
    expect(rest, "", "0101010001010474657874020101010002", "transact added delete doc")

    var numbers = array_doc(1)
    var pair = List[Edit]()
    pair.append(insert_any_edit(0, any_int(1)))
    pair.append(insert_any_edit(1, any_int(2)))
    var pair_update = "010101000801056172726179027d017d0200"
    expect_bytes(transact(numbers, pair), pair_update, "transact array 12")
    expect_bytes(numbers.encode_update(), pair_update, "transact array 12 update")
    expect_bytes(numbers.encode_state_vector(), "010102", "transact array 12 vector")
    if numbers.any_length() != 2:
        raise Error("transact array 12 length")
    expect_value(numbers, 0, 125, 1, "", "transact array 1")
    expect_value(numbers, 1, 125, 2, "", "transact array 2")
    var no_clients = List[StateClock]()
    var no_deletes = List[DecodedDelete]()
    var after_pair = List[StateClock]()
    after_pair.append(StateClock(1, 2))
    expect_transaction(
        last_transaction(numbers),
        no_clients,
        after_pair,
        no_deletes,
        "transact array 12",
    )
    expect_event(array_event(numbers), "[{\"insert\":[1,2]}]", "transact array 12")

    var drop_first = List[Edit]()
    drop_first.append(delete_edit(0, 1))
    expect_bytes(transact(numbers, drop_first), "000101010001", "transact array delete")
    expect_bytes(
        numbers.encode_update(),
        "01020100010105617272617901880100017d020101010001",
        "transact array delete update",
    )
    expect_bytes(numbers.encode_state_vector(), "010102", "transact array delete vector")
    if numbers.any_length() != 1:
        raise Error("transact array delete length")
    expect_value(numbers, 0, 125, 2, "", "transact array kept 2")
    var clock_two = List[StateClock]()
    clock_two.append(StateClock(1, 2))
    var clock_two_after = List[StateClock]()
    clock_two_after.append(StateClock(1, 2))
    var deleted_first = List[DecodedDelete]()
    deleted_first.append(DecodedDelete(1, 0, 1))
    expect_transaction(
        last_transaction(numbers),
        clock_two,
        clock_two_after,
        deleted_first,
        "transact array delete",
    )

    var quiet_array = List[Edit]()
    expect_bytes(transact(numbers, quiet_array), "", "transact array empty after delete")
    var still_two = List[StateClock]()
    still_two.append(StateClock(1, 2))
    var still_two_after = List[StateClock]()
    still_two_after.append(StateClock(1, 2))
    var no_added = List[DecodedDelete]()
    expect_transaction(
        last_transaction(numbers),
        still_two,
        still_two_after,
        no_added,
        "transact array empty after delete",
    )

    var fresh_array = array_doc(1)
    var none_array = List[Edit]()
    expect_bytes(transact(fresh_array, none_array), "", "transact array empty")
    var fresh_before = List[StateClock]()
    var fresh_after = List[StateClock]()
    var fresh_deletes = List[DecodedDelete]()
    expect_transaction(
        last_transaction(fresh_array),
        fresh_before,
        fresh_after,
        fresh_deletes,
        "transact array empty",
    )

    var keyed = map_doc(1)
    var keys = List[Edit]()
    keys.append(map_set_edit("a", any_int(1)))
    keys.append(map_set_edit("b", any_bool(False)))
    var keys_update = "010201002801036d61700161017d012801036d61700162017900"
    expect_bytes(transact(keyed, keys), keys_update, "transact map ab")
    expect_bytes(keyed.encode_update(), keys_update, "transact map ab update")
    expect_bytes(keyed.encode_state_vector(), "010102", "transact map ab vector")
    var map_before = List[StateClock]()
    var map_after = List[StateClock]()
    map_after.append(StateClock(1, 2))
    var map_deletes = List[DecodedDelete]()
    expect_transaction(last_transaction(keyed), map_before, map_after, map_deletes, "transact map ab")
    expect_event(
        map_event(keyed),
        "{\"a\":{\"action\":\"add\"},\"b\":{\"action\":\"add\"}}",
        "transact map ab",
    )

    var overwritten = map_doc(1)
    var first_a = List[Edit]()
    first_a.append(map_set_edit("a", any_int(1)))
    _ = transact(overwritten, first_a)
    var second_a = List[Edit]()
    second_a.append(map_set_edit("a", any_int(2)))
    expect_bytes(
        transact(overwritten, second_a),
        "01010101a80100017d020101010001",
        "transact map overwrite",
    )
    expect_any(overwritten.map_get("a"), 125, 2, "", "transact map a is 2")
    expect_bytes(
        overwritten.encode_update(),
        "010201002101036d6170016101a80100017d020101010001",
        "transact map overwrite update",
    )
    var overwrite_before = List[StateClock]()
    overwrite_before.append(StateClock(1, 1))
    var overwrite_after = List[StateClock]()
    overwrite_after.append(StateClock(1, 2))
    var overwrite_deletes = List[DecodedDelete]()
    overwrite_deletes.append(DecodedDelete(1, 0, 1))
    expect_transaction(
        last_transaction(overwritten),
        overwrite_before,
        overwrite_after,
        overwrite_deletes,
        "transact map overwrite",
    )

    var removed = map_doc(1)
    removed.map_set("a", any_int(1))
    var drop_a = List[Edit]()
    drop_a.append(map_delete_edit("a"))
    expect_bytes(transact(removed, drop_a), "000101010001", "transact map delete")
    if removed.map_has("a"):
        raise Error("transact map delete has")
    expect_bytes(
        removed.encode_update(),
        "010101002101036d61700161010101010001",
        "transact map delete update",
    )
    expect_bytes(removed.encode_state_vector(), "010101", "transact map delete vector")
    var map_clock = List[StateClock]()
    map_clock.append(StateClock(1, 1))
    var map_clock_after = List[StateClock]()
    map_clock_after.append(StateClock(1, 1))
    var map_cut = List[DecodedDelete]()
    map_cut.append(DecodedDelete(1, 0, 1))
    expect_transaction(
        last_transaction(removed),
        map_clock,
        map_clock_after,
        map_cut,
        "transact map delete",
    )
    expect_event(
        map_event(removed),
        "{\"a\":{\"action\":\"delete\",\"oldValue\":1}}",
        "transact map delete",
    )
    var gone = List[Edit]()
    gone.append(map_delete_edit("missing"))
    expect_bytes(transact(removed, gone), "", "transact map delete missing")
    expect_bytes(
        removed.encode_update(),
        "010101002101036d61700161010101010001",
        "transact map delete missing update",
    )

    var xml = Doc(1, "xml", "xml")
    var insert_p = List[Edit]()
    insert_p.append(xml_element_edit(0, "p"))
    var p_update = "01010100070103786d6c03017000"
    expect_bytes(transact(xml, insert_p), p_update, "transact xml p")
    expect(xml, "<p></p>", p_update, "transact xml p doc")
    expect_bytes(xml.encode_state_vector(), "010101", "transact xml p vector")
    var xml_before = List[StateClock]()
    var xml_after = List[StateClock]()
    xml_after.append(StateClock(1, 1))
    var xml_deletes = List[DecodedDelete]()
    expect_transaction(last_transaction(xml), xml_before, xml_after, xml_deletes, "transact xml p")
    expect_event(
        xml_event(xml),
        "{\"childListChanged\":true,\"attributesChanged\":[],\"delta\":[{\"insert\":[\"<p></p>\"]}],\"keys\":{}}",
        "transact xml p",
    )

    var set_id = List[Edit]()
    set_id.append(attribute_set_edit(1, 0, "id", any_string("a")))
    expect_bytes(transact(xml, set_id), "01010101280001000269640177016100", "transact xml attr")
    expect(
        xml,
        "<p id=\"a\"></p>",
        "01020100070103786d6c030170280001000269640177016100",
        "transact xml attr doc",
    )
    var attr_before = List[StateClock]()
    attr_before.append(StateClock(1, 1))
    var attr_after = List[StateClock]()
    attr_after.append(StateClock(1, 2))
    var attr_deletes = List[DecodedDelete]()
    expect_transaction(
        last_transaction(xml),
        attr_before,
        attr_after,
        attr_deletes,
        "transact xml attr",
    )
    expect_event(
        xml_event(xml),
        "{\"childListChanged\":false,\"attributesChanged\":[\"id\"],\"delta\":[],\"keys\":{\"id\":{\"action\":\"add\"}}}",
        "transact xml attr",
    )

    var drop_id = List[Edit]()
    drop_id.append(attribute_delete_edit(1, 0, "id"))
    expect_bytes(transact(xml, drop_id), "000101010101", "transact xml attr delete")
    expect(
        xml,
        "<p></p>",
        "01020100070103786d6c03017021000100026964010101010101",
        "transact xml attr delete doc",
    )
    expect_bytes(xml.encode_state_vector(), "010102", "transact xml attr delete vector")
    if xml.nested_map_has(1, 0, "id"):
        raise Error("transact xml attr delete has")
    var attr_clock = List[StateClock]()
    attr_clock.append(StateClock(1, 2))
    var attr_clock_after = List[StateClock]()
    attr_clock_after.append(StateClock(1, 2))
    var attr_cut = List[DecodedDelete]()
    attr_cut.append(DecodedDelete(1, 1, 1))
    expect_transaction(
        last_transaction(xml),
        attr_clock,
        attr_clock_after,
        attr_cut,
        "transact xml attr delete",
    )
    expect_event(
        xml_event(xml),
        "{\"childListChanged\":false,\"attributesChanged\":[\"id\"],\"delta\":[],\"keys\":{\"id\":{\"action\":\"delete\",\"oldValue\":\"a\"}}}",
        "transact xml attr delete",
    )

    var fresh_p = Doc(1, "xml", "xml")
    if fresh_p.insert_xml_element(0, "p") != 0:
        raise Error("transact xml text element")
    var hi_xml = List[Edit]()
    hi_xml.append(xml_text_edit(1, 0, 0, "hi"))
    expect_bytes(
        transact(fresh_p, hi_xml),
        "0102010107000100060400010102686900",
        "transact xml text",
    )
    expect(
        fresh_p,
        "<p>hi</p>",
        "01030100070103786d6c03017007000100060400010102686900",
        "transact xml text doc",
    )
    expect_bytes(fresh_p.encode_state_vector(), "010104", "transact xml text vector")
    var text_before = List[StateClock]()
    text_before.append(StateClock(1, 1))
    var text_after = List[StateClock]()
    text_after.append(StateClock(1, 4))
    var text_deletes = List[DecodedDelete]()
    expect_transaction(
        last_transaction(fresh_p),
        text_before,
        text_after,
        text_deletes,
        "transact xml text",
    )
    expect_event(
        xml_event(fresh_p),
        "{\"childListChanged\":true,\"attributesChanged\":[],\"delta\":[{\"insert\":[\"hi\"]}],\"keys\":{}}",
        "transact xml text",
    )


def expect_transaction(
    got: Transaction,
    before: List[StateClock],
    after: List[StateClock],
    deletes: List[DecodedDelete],
    label: String,
) raises:
    if not got.local:
        raise Error(label + " local")
    if got.has_origin:
        raise Error(label + " origin")
    if len(got.before_clients) != len(before):
        raise Error(label + " before")
    for index in range(len(before)):
        if got.before_clients[index].client != before[index].client or got.before_clients[index].clock != before[index].clock:
            raise Error(label + " before")
    if len(got.after_clients) != len(after):
        raise Error(label + " after")
    for index in range(len(after)):
        if got.after_clients[index].client != after[index].client or got.after_clients[index].clock != after[index].clock:
            raise Error(label + " after")
    if len(got.deletes) != len(deletes):
        raise Error(label + " deletes")
    for index in range(len(deletes)):
        if got.deletes[index].client != deletes[index].client or got.deletes[index].clock != deletes[index].clock or got.deletes[index].length != deletes[index].length:
            raise Error(label + " deletes")


def check_last_transaction() raises:
    var doc = Doc(1)
    var quiet = List[Edit]()
    var no_clients = List[StateClock]()
    var no_deletes = List[DecodedDelete]()
    expect_bytes(transact(doc, quiet), "", "transaction empty update")
    expect_transaction(last_transaction(doc), no_clients, no_clients, no_deletes, "transaction empty")

    var h = List[Edit]()
    h.append(insert_edit(0, "h"))
    expect_bytes(transact(doc, h), "0101010004010474657874016800", "transaction h update")
    var after_h = List[StateClock]()
    after_h.append(StateClock(1, 1))
    expect_transaction(last_transaction(doc), no_clients, after_h, no_deletes, "transaction h")

    var i = List[Edit]()
    i.append(insert_edit(1, "i"))
    expect_bytes(transact(doc, i), "01010101840100016900", "transaction i update")
    var before_i = List[StateClock]()
    before_i.append(StateClock(1, 1))
    var after_i = List[StateClock]()
    after_i.append(StateClock(1, 2))
    expect_transaction(last_transaction(doc), before_i, after_i, no_deletes, "transaction i")

    var bang = List[Edit]()
    bang.append(insert_edit(2, "!"))
    bang.append(delete_edit(0, 1))
    _ = transact(doc, bang)
    var before_bang = List[StateClock]()
    before_bang.append(StateClock(1, 2))
    var after_bang = List[StateClock]()
    after_bang.append(StateClock(1, 3))
    var deleted_h = List[DecodedDelete]()
    deleted_h.append(DecodedDelete(1, 0, 1))
    expect_transaction(last_transaction(doc), before_bang, after_bang, deleted_h, "transaction bang")
    if doc.to_string() != "i!":
        raise Error("transaction bang text")


def check_undo() raises:
    var doc = Doc(1)
    manager(doc)
    doc.insert(0, "hi")
    undo(doc)
    expect(doc, "", "01010100040104746578740268690101010002", "undo hi")
    redo(doc)
    expect(doc, "hi", "01020100040104746578740268694401000268690101010002", "redo hi")

    var typed = Doc(1)
    manager(typed)
    typed.insert(0, "h")
    typed.insert(1, "i")
    undo(typed)
    expect(typed, "", "01010100040104746578740268690101010002", "undo hi chars")

    var cut = Doc(1)
    manager(cut)
    cut.insert(0, "hi")
    stop_capturing(cut)
    cut.delete(0, 1)
    undo(cut)
    expect(cut, "hi", "01030100040104746578740168840100016944010001680101010001", "undo delete h")
    redo(cut)
    expect(cut, "i", "010301000401047465787401688401000169440100016801010200010201", "redo delete h")

    var bang = Doc(1)
    manager(bang)
    bang.insert(0, "hi")
    stop_capturing(bang)
    bang.insert(2, "!")
    undo(bang)
    expect(bang, "hi", "010201000401047465787402686984010101210101010201", "undo bang")

    var fresh = Doc(1)
    manager(fresh)
    undo(fresh)
    expect(fresh, "", "0000", "undo empty")
    redo(fresh)
    expect(fresh, "", "0000", "redo empty")

    var early = map_doc(1)
    early.map_set("a", any_int(1))
    early.map_set("a", any_int(2))
    manager(early)
    undo(early)
    redo(early)
    expect_any(early.map_get("a"), 125, 2, "", "edit before manager")
    expect(
        early,
        "",
        "010201002101036d6170016101a80100017d020101010001",
        "edit before manager",
    )

    var stacked = array_doc(1)
    var first = List[AnyValue]()
    first.append(any_int(1))
    var second = List[AnyValue]()
    second.append(any_int(2))
    manager(stacked)
    stacked.insert_any(0, first)
    stacked.insert_any(1, second)
    if stacked.any_length() != 2:
        raise Error("array insert length")
    expect_any(stacked.get_any(0), 125, 1, "", "array insert 1")
    expect_any(stacked.get_any(1), 125, 2, "", "array insert 2")
    expect(stacked, "", "010101000801056172726179027d017d0200", "array insert")
    undo(stacked)
    if stacked.any_length() != 0:
        raise Error("array undo length")
    expect(stacked, "", "010101000801056172726179027d017d020101010002", "array undo")
    redo(stacked)
    if stacked.any_length() != 2:
        raise Error("array redo length")
    expect_any(stacked.get_any(0), 125, 1, "", "array redo 1")
    expect_any(stacked.get_any(1), 125, 2, "", "array redo 2")
    expect(
        stacked,
        "",
        "010201000801056172726179027d017d02480100027d017d020101010002",
        "array redo",
    )

    var cut_array = array_doc(1)
    var pair = List[AnyValue]()
    pair.append(any_int(1))
    pair.append(any_int(2))
    manager(cut_array)
    cut_array.insert_any(0, pair)
    stop_capturing(cut_array)
    cut_array.delete(0, 1)
    if cut_array.any_length() != 1:
        raise Error("array delete length")
    expect_any(cut_array.get_any(0), 125, 2, "", "array delete value")
    expect(
        cut_array,
        "",
        "010201000801056172726179017d01880100017d020101010001",
        "array delete",
    )
    undo(cut_array)
    if cut_array.any_length() != 2:
        raise Error("array delete undo length")
    expect_any(cut_array.get_any(0), 125, 1, "", "array delete undo 1")
    expect_any(cut_array.get_any(1), 125, 2, "", "array delete undo 2")
    expect(
        cut_array,
        "",
        "010301000801056172726179017d01880100017d02480100017d010101010001",
        "array delete undo",
    )
    redo(cut_array)
    if cut_array.any_length() != 1:
        raise Error("array delete redo length")
    expect_any(cut_array.get_any(0), 125, 2, "", "array delete redo")
    expect(
        cut_array,
        "",
        "010301000801056172726179017d01880100017d02480100017d0101010200010201",
        "array delete redo",
    )

    var empty_array = array_doc(1)
    manager(empty_array)
    undo(empty_array)
    redo(empty_array)
    if empty_array.any_length() != 0:
        raise Error("empty array undo length")
    expect(empty_array, "", "0000", "empty array undo")

    var map_stack = map_doc(1)
    manager(map_stack)
    map_stack.map_set("a", any_int(1))
    map_stack.map_set("a", any_int(2))
    expect_any(map_stack.map_get("a"), 125, 2, "", "map stack value")
    expect(
        map_stack,
        "",
        "010201002801036d61700161017d01a80100017d020101010001",
        "map stack",
    )
    undo(map_stack)
    if map_stack.map_has("a"):
        raise Error("map stack undo has")
    expect(
        map_stack,
        "",
        "010101002801036d61700161027d017d020101010002",
        "map stack undo",
    )

    var map_stopped = map_doc(1)
    manager(map_stopped)
    map_stopped.map_set("a", any_int(1))
    stop_capturing(map_stopped)
    map_stopped.map_set("a", any_int(2))
    expect_any(map_stopped.map_get("a"), 125, 2, "", "map stop value")
    expect(
        map_stopped,
        "",
        "010201002801036d61700161017d01a80100017d020101010001",
        "map stop",
    )
    undo(map_stopped)
    expect_any(map_stopped.map_get("a"), 125, 1, "", "map stop undo")
    expect(
        map_stopped,
        "",
        "010301002801036d61700161017d01a80100017d02a80101017d010101010002",
        "map stop undo bytes",
    )
    redo(map_stopped)
    expect_any(map_stopped.map_get("a"), 125, 2, "", "map stop redo")
    expect(
        map_stopped,
        "",
        "010401002801036d61700161017d01a80100017d02a80101017d01a80102017d020101010003",
        "map stop redo bytes",
    )

    var map_cut = map_doc(1)
    manager(map_cut)
    map_cut.map_set("a", any_int(1))
    stop_capturing(map_cut)
    map_cut.map_delete("a")
    if map_cut.map_has("a"):
        raise Error("map delete has")
    expect(map_cut, "", "010101002801036d61700161017d010101010001", "map delete")
    undo(map_cut)
    expect_any(map_cut.map_get("a"), 125, 1, "", "map delete undo")
    expect(
        map_cut,
        "",
        "010201002801036d61700161017d01a80100017d010101010001",
        "map delete undo bytes",
    )

    var xml_insert = Doc(1, "xml", "xml")
    manager(xml_insert)
    if xml_insert.insert_xml_element(0, "p") != 0:
        raise Error("xml undo element clock")
    expect(xml_insert, "<p></p>", "01010100070103786d6c03017000", "xml undo element")
    undo(xml_insert)
    expect(xml_insert, "", "01010100070103786d6c0301700101010001", "xml undo element undo")
    redo(xml_insert)
    expect(
        xml_insert,
        "<p></p>",
        "01020100070103786d6c0301704701000301700101010001",
        "xml undo element redo",
    )

    var xml_attr_undo = Doc(1, "xml", "xml")
    manager(xml_attr_undo)
    if xml_attr_undo.insert_xml_element(0, "p") != 0:
        raise Error("xml undo attr clock")
    stop_capturing(xml_attr_undo)
    xml_attr_undo.nested_map_set(1, 0, "id", any_string("a"))
    expect(
        xml_attr_undo,
        "<p id=\"a\"></p>",
        "01020100070103786d6c030170280001000269640177016100",
        "xml undo attr",
    )
    undo(xml_attr_undo)
    expect(
        xml_attr_undo,
        "<p></p>",
        "01020100070103786d6c03017028000100026964017701610101010101",
        "xml undo attr undo",
    )
    redo(xml_attr_undo)
    expect(
        xml_attr_undo,
        "<p id=\"a\"></p>",
        "01030100070103786d6c0301702800010002696401770161a80101017701610101010101",
        "xml undo attr redo",
    )

    var xml_text_undo = Doc(1, "xml", "xml")
    manager(xml_text_undo)
    if xml_text_undo.insert_xml_element(0, "p") != 0:
        raise Error("xml undo text element clock")
    stop_capturing(xml_text_undo)
    if xml_text_undo.insert_xml_text(1, 0, 0, "hi") != 1:
        raise Error("xml undo text clock")
    expect(
        xml_text_undo,
        "<p>hi</p>",
        "01030100070103786d6c03017007000100060400010102686900",
        "xml undo text",
    )
    undo(xml_text_undo)
    expect(
        xml_text_undo,
        "<p></p>",
        "01030100070103786d6c0301700700010006040001010268690101010103",
        "xml undo text undo",
    )
    redo(xml_text_undo)
    expect(
        xml_text_undo,
        "<p>hi</p>",
        "01050100070103786d6c03017007000100060400010102686947010106040001040268690101010103",
        "xml undo text redo",
    )

    var xml_cut = Doc(1, "xml", "xml")
    manager(xml_cut)
    if xml_cut.insert_xml_element(0, "p") != 0:
        raise Error("xml undo delete p clock")
    if xml_cut.insert_xml_element(1, "q") != 1:
        raise Error("xml undo delete q clock")
    stop_capturing(xml_cut)
    xml_cut.delete(0, 1)
    expect(
        xml_cut,
        "<q></q>",
        "01020100070103786d6c0301708701000301710101010001",
        "xml undo delete",
    )
    undo(xml_cut)
    expect(
        xml_cut,
        "<p></p><q></q>",
        "01030100070103786d6c0301708701000301714701000301700101010001",
        "xml undo delete undo",
    )
    redo(xml_cut)
    expect(
        xml_cut,
        "<q></q>",
        "01030100070103786d6c03017087010003017147010003017001010200010201",
        "xml undo delete redo",
    )

    var xml_empty = Doc(1, "xml", "xml")
    manager(xml_empty)
    undo(xml_empty)
    expect(xml_empty, "", "0000", "xml undo empty")

    var bold_mark = "[{\"insert\":\"hi\",\"attributes\":{\"bold\":true}}]"
    var marked_undo = Doc(1, "text", "text")
    manager(marked_undo)
    marked_undo.insert_with_mark(0, "hi", "bold", "true")
    expect_event(to_delta(marked_undo), bold_mark, "undo insert mark delta")
    expect(
        marked_undo,
        "hi",
        "010301000601047465787404626f6c64047472756584010002686986010204626f6c64046e756c6c00",
        "undo insert mark",
    )
    undo(marked_undo)
    expect_event(to_delta(marked_undo), "[]", "undo insert mark undone delta")
    expect(
        marked_undo,
        "",
        "010301000601047465787404626f6c64047472756584010002686986010204626f6c64046e756c6c0101010004",
        "undo insert mark undone",
    )
    redo(marked_undo)
    expect_event(to_delta(marked_undo), bold_mark, "undo insert mark redone delta")
    expect(
        marked_undo,
        "hi",
        "010601000601047465787404626f6c64047472756584010002686986010204626f6c64046e756c6c46010004626f6c640474727565c401000101026869c60102010304626f6c64046e756c6c0101010004",
        "undo insert mark redone",
    )

    var plain_mark = "[{\"insert\":\"hi\"}]"
    var format_undo = Doc(1, "text", "text")
    manager(format_undo)
    format_undo.insert(0, "hi")
    stop_capturing(format_undo)
    format_undo.format_range(0, 2, "bold", "true")
    expect_event(to_delta(format_undo), bold_mark, "undo format mark delta")
    expect(
        format_undo,
        "hi",
        "010301000401047465787402686946010004626f6c64047472756586010104626f6c64046e756c6c00",
        "undo format mark",
    )
    undo(format_undo)
    expect_event(to_delta(format_undo), plain_mark, "undo format mark undone delta")
    expect(
        format_undo,
        "hi",
        "010301000401047465787402686946010004626f6c64047472756586010104626f6c64046e756c6c0101010202",
        "undo format mark undone",
    )
    redo(format_undo)
    expect_event(to_delta(format_undo), bold_mark, "undo format mark redone delta")
    expect(
        format_undo,
        "hi",
        "010501000401047465787402686946010004626f6c64047472756586010104626f6c64046e756c6c46010204626f6c640474727565c60101010304626f6c64046e756c6c0101010202",
        "undo format mark redone",
    )
    format_undo.format_range(0, 2, "bold", "true")
    expect_event(to_delta(format_undo), bold_mark, "repeated format after undo and redo")


def check_events() raises:
    var fresh_text = Doc(1)
    if text_event(fresh_text) != "":
        raise Error("text event before edit")
    fresh_text.insert(0, "hi")
    expect_event(text_event(fresh_text), "[{\"insert\":\"hi\"}]", "insert hi")

    var marked = Doc(1)
    marked.insert(0, "hi")
    marked.insert(1, "X")
    expect_event(text_event(marked), "[{\"retain\":1},{\"insert\":\"X\"}]", "insert X")

    var cut_event = Doc(1)
    cut_event.insert(0, "hi")
    cut_event.delete(0, 1)
    expect_event(text_event(cut_event), "[{\"delete\":1}]", "delete start")

    var bold = Doc(1)
    bold.insert(0, "hi")
    bold.format_range(0, 2, "bold", "true")
    expect_event(
        text_event(bold),
        "[{\"retain\":2,\"attributes\":{\"bold\":true}}]",
        "format bold",
    )

    var italic = Doc(1)
    italic.insert(0, "ab")
    italic.format_range(1, 1, "i", "false")
    expect_event(
        text_event(italic),
        "[{\"retain\":1},{\"retain\":1,\"attributes\":{\"i\":false}}]",
        "format false",
    )

    var together = Doc(1)
    var both = List[Edit]()
    both.append(insert_edit(0, "h"))
    both.append(insert_edit(1, "i"))
    _ = transact(together, both)
    expect_event(text_event(together), "[{\"insert\":\"hi\"}]", "transact hi")

    var fresh_array = array_doc(1)
    if array_event(fresh_array) != "":
        raise Error("array event before edit")
    var three = List[AnyValue]()
    three.append(any_int(1))
    three.append(any_int(2))
    three.append(any_int(3))
    fresh_array.insert_any(0, three)
    expect_event(array_event(fresh_array), "[{\"insert\":[1,2,3]}]", "insert 123")
    fresh_array.delete(1, 1)
    expect_event(array_event(fresh_array), "[{\"retain\":1},{\"delete\":1}]", "delete mid")
    var nine = List[AnyValue]()
    nine.append(any_int(9))
    fresh_array.insert_any(1, nine)
    expect_event(array_event(fresh_array), "[{\"retain\":1},{\"insert\":[9]}]", "insert 9")

    var fresh_map = map_doc(1)
    if map_event(fresh_map) != "":
        raise Error("map event before edit")
    fresh_map.map_set("a", any_int(1))
    expect_event(map_event(fresh_map), "{\"a\":{\"action\":\"add\"}}", "map add")
    fresh_map.map_set("a", any_int(2))
    expect_event(
        map_event(fresh_map),
        "{\"a\":{\"action\":\"update\",\"oldValue\":1}}",
        "map update",
    )
    fresh_map.map_set("b", any_bool(False))
    expect_event(map_event(fresh_map), "{\"b\":{\"action\":\"add\"}}", "map false")
    fresh_map.map_delete("a")
    expect_event(
        map_event(fresh_map),
        "{\"a\":{\"action\":\"delete\",\"oldValue\":2}}",
        "map delete",
    )

    var fresh_xml = Doc(1, "xml", "xml")
    if xml_event(fresh_xml) != "":
        raise Error("xml event before edit")
    _ = fresh_xml.insert_xml_element(0, "p")
    expect_event(
        xml_event(fresh_xml),
        "{\"childListChanged\":true,\"attributesChanged\":[],\"delta\":[{\"insert\":[\"<p></p>\"]}],\"keys\":{}}",
        "xml insert p",
    )
    fresh_xml.nested_map_set(1, 0, "id", any_string("a"))
    expect_event(
        xml_event(fresh_xml),
        "{\"childListChanged\":false,\"attributesChanged\":[\"id\"],\"delta\":[],\"keys\":{\"id\":{\"action\":\"add\"}}}",
        "xml attr add",
    )
    fresh_xml.nested_map_set(1, 0, "id", any_string("b"))
    expect_event(
        xml_event(fresh_xml),
        "{\"childListChanged\":false,\"attributesChanged\":[\"id\"],\"delta\":[],\"keys\":{\"id\":{\"action\":\"update\",\"oldValue\":\"a\"}}}",
        "xml attr update",
    )
    _ = fresh_xml.insert_xml_text(1, 0, 0, "hi")
    expect_event(
        xml_event(fresh_xml),
        "{\"childListChanged\":true,\"attributesChanged\":[],\"delta\":[{\"insert\":[\"hi\"]}],\"keys\":{}}",
        "xml insert text",
    )
    fresh_xml.delete(0, 1)
    expect_event(
        xml_event(fresh_xml),
        "{\"childListChanged\":true,\"attributesChanged\":[],\"delta\":[{\"delete\":1}],\"keys\":{}}",
        "xml delete element",
    )
    if fresh_xml.any_length() != 0:
        raise Error("xml delete length")


def check_users() raises:
    var users = Doc(1)
    if user_of(users, 1) != "":
        raise Error("unmapped user")
    set_user(users, 1, "alice")
    if user_of(users, 1) != "alice" or user_of(users, 2) != "":
        raise Error("alice mapping")
    set_user(users, 7, "bob")
    if user_of(users, 7) != "bob" or user_of(users, 1) != "alice":
        raise Error("bob mapping")

    var named = Doc(1)
    set_user(named, 1, "alice")
    named.insert(0, "hi")
    named.delete(0, 1)
    var named_children = type_children(named)
    if len(named_children) != 2:
        raise Error("named children")
    var deleted_child = named_children[0]
    var visible_child = named_children[1]
    if not deleted_child.deleted or visible_child.deleted:
        raise Error("named child order")
    if user_of_deleted(named, deleted_child.client, deleted_child.clock) != "alice":
        raise Error("deleted user")
    if user_of_deleted(named, visible_child.client, visible_child.clock) != "":
        raise Error("visible user")



def check_cleanup_ytext() raises:
    var plain = Doc(1)
    plain.insert(0, "hi")
    if cleanup_ytext(plain) != 0:
        raise Error("cleanup plain count")
    expect(plain, "hi", "010101000401047465787402686900", "cleanup plain")

    var marked = Doc(1)
    marked.insert_with_mark(0, "hi", "bold", "true")
    if cleanup_ytext(marked) != 0:
        raise Error("cleanup mark count")
    expect(
        marked,
        "hi",
        "010301000601047465787404626f6c64047472756584010002686986010204626f6c64046e756c6c00",
        "cleanup mark",
    )
    if marked.format_json(0, "bold") != "true":
        raise Error("cleanup mark format")

    var stacked = Doc(1)
    # Bypass remote cleanup to exercise the explicit cleanup API.
    stacked.store.apply_update(
        from_hex(
            "010401000601047465787404626f6c64047472756586010004626f6c640474727565840101016186010204626f6c64046e756c6c00"
        )
    )
    if stacked.to_string() != "a":
        raise Error("stacked text")
    if cleanup_ytext(stacked) != 1:
        raise Error("cleanup stacked count")
    if stacked.to_string() != "a":
        raise Error("cleanup stacked text")
    if stacked.format_json(0, "bold") != "true":
        raise Error("cleanup stacked format")
    var kids = type_children(stacked)
    if len(kids) != 4:
        raise Error("cleanup stacked children")
    expect_child(kids[0], 1, 0, 1, True, "first bold")
    expect_child(kids[1], 1, 1, 1, False, "second bold")
    expect_child(kids[2], 1, 2, 1, False, "stacked a")
    expect_child(kids[3], 1, 3, 1, False, "close bold")
    var decoded = decode_update(stacked.encode_update())
    if len(decoded.structs) != 4 or len(decoded.deletes) != 1:
        raise Error("cleanup stacked decode")
    expect_decode_struct(decoded.structs[0], 1, 0, 1, 1, "first bold struct")
    expect_decode_struct(decoded.structs[1], 1, 1, 1, 6, "second bold struct")
    expect_decode_struct(decoded.structs[2], 1, 2, 1, 4, "stacked a struct")
    expect_decode_struct(decoded.structs[3], 1, 3, 1, 6, "close bold struct")
    expect_decode_delete(decoded.deletes[0], 1, 0, 1, "first bold delete")


def expect_struct_at(
    doc: Doc,
    client: Int,
    clock: Int,
    want_client: Int,
    want_clock: Int,
    want_length: Int,
    want_deleted: Bool,
    label: String,
) raises:
    var found = struct_at(doc, client, clock)
    if (
        found.client != want_client
        or found.clock != want_clock
        or found.length != want_length
        or found.deleted != want_deleted
    ):
        raise Error(label)


def check_struct_root_connector() raises:
    var hi = Doc(1)
    hi.insert(0, "hi")
    expect_struct_at(hi, 1, 0, 1, 0, 2, False, "hi clock 0")
    expect_struct_at(hi, 1, 1, 1, 0, 2, False, "hi clock 1")
    if root_name(hi) != "text" or root_kind(hi) != "text":
        raise Error("text root")
    hi.delete(0, 1)
    expect_struct_at(hi, 1, 0, 1, 0, 1, True, "deleted h")
    expect_struct_at(hi, 1, 1, 1, 1, 1, False, "kept i")

    var gc = Doc(1)
    gc.apply_update(from_hex("01010100000300"))
    expect_struct_at(gc, 1, 0, 1, 0, 3, True, "gc struct")
    try:
        _ = struct_at(gc, 1, 5)
    except e:
        if String(e) != "missing struct":
            raise Error("missing struct message " + String(e))
    else:
        raise Error("missing struct accepted")

    var values = Doc(1, "array", "array")
    if root_name(values) != "array" or root_kind(values) != "array":
        raise Error("array root")
    var xml = Doc(1, "xml", "xml")
    if root_name(xml) != "xml" or root_kind(xml) != "xml":
        raise Error("xml root")

    var empty = Doc(1)
    var link = connector(empty)
    if link.client_id != empty.store.client_id or link.root != empty.store.root:
        raise Error("connector doc")
    expect(empty, "", "0000", "connector empty")



def check_delta() raises:
    var empty = Doc(1)
    expect_event(to_delta(empty), "[]", "to_delta empty")
    expect(empty, "", "0000", "to_delta empty bytes")
    apply_delta(empty, "[]")
    expect(empty, "", "0000", "apply empty")
    expect_event(to_delta(empty), "[]", "apply empty delta")

    var hi = Doc(1)
    hi.insert(0, "hi")
    expect_event(to_delta(hi), "[{\"insert\":\"hi\"}]", "to_delta hi")
    expect(hi, "hi", "010101000401047465787402686900", "to_delta hi bytes")
    var hi_applied = Doc(1)
    apply_delta(hi_applied, "[{\"insert\":\"hi\"}]")
    expect(hi_applied, "hi", "010101000401047465787402686900", "apply hi")
    expect_event(to_delta(hi_applied), "[{\"insert\":\"hi\"}]", "apply hi delta")

    var marked = Doc(1)
    marked.insert_with_mark(0, "hi", "bold", "true")
    var marked_json = "[{\"insert\":\"hi\",\"attributes\":{\"bold\":true}}]"
    var marked_hex = "010301000601047465787404626f6c64047472756584010002686986010204626f6c64046e756c6c00"
    expect_event(to_delta(marked), marked_json, "to_delta mark")
    expect(marked, "hi", marked_hex, "to_delta mark bytes")
    var marked_applied = Doc(1)
    apply_delta(marked_applied, marked_json)
    expect(marked_applied, "hi", marked_hex, "apply mark")
    expect_event(to_delta(marked_applied), marked_json, "apply mark delta")

    var italic = Doc(1)
    italic.insert(0, "ab")
    italic.format_range(1, 1, "i", "false")
    var italic_json = "[{\"insert\":\"a\"},{\"insert\":\"b\",\"attributes\":{\"i\":false}}]"
    var italic_hex = "010401000401047465787401618401000162c60100010101690566616c73658601010169046e756c6c00"
    expect_event(to_delta(italic), italic_json, "to_delta italic")
    expect(italic, "ab", italic_hex, "to_delta italic bytes")
    var italic_applied = Doc(1)
    apply_delta(italic_applied, "[{\"insert\":\"ab\"}]")
    apply_delta(italic_applied, "[{\"retain\":1},{\"retain\":1,\"attributes\":{\"i\":false}}]")
    expect(italic_applied, "ab", italic_hex, "apply italic")
    expect_event(to_delta(italic_applied), italic_json, "apply italic delta")

    var cut = Doc(1)
    cut.insert(0, "hi")
    cut.delete(0, 1)
    expect_event(to_delta(cut), "[{\"insert\":\"i\"}]", "to_delta delete h")
    var gone = Doc(1)
    gone.insert(0, "hi")
    gone.delete(0, 2)
    expect_event(to_delta(gone), "[]", "to_delta delete hi")
    expect(gone, "", "0101010001010474657874020101010002", "to_delta delete hi bytes")

    var tail = Doc(1)
    tail.insert(0, "hi")
    apply_delta(tail, "[{\"retain\":1},{\"delete\":1}]")
    expect_event(to_delta(tail), "[{\"insert\":\"h\"}]", "apply delete i")
    expect(tail, "h", "01020100040104746578740168810100010101010101", "apply delete i bytes")

    var middle = Doc(1)
    middle.insert(0, "ab")
    apply_delta(middle, "[{\"retain\":1},{\"insert\":\"X\"}]")
    expect(middle, "aXb", "010301000401047465787401618401000162c401000101015800", "apply insert X")
    expect_event(to_delta(middle), "[{\"insert\":\"aXb\"}]", "apply insert X delta")

    var bold = Doc(1)
    bold.insert(0, "hi")
    apply_delta(bold, "[{\"retain\":2,\"attributes\":{\"bold\":true}}]")
    var bold_json = "[{\"insert\":\"hi\",\"attributes\":{\"bold\":true}}]"
    var bold_hex = "010301000401047465787402686946010004626f6c64047472756586010104626f6c64046e756c6c00"
    expect(bold, "hi", bold_hex, "apply format hi")
    expect_event(to_delta(bold), bold_json, "apply format hi delta")

    var embed_json = "[{\"insert\":\"a\"},{\"insert\":{\"a\":1}},{\"insert\":\"b\"}]"
    var embed_hex = "01030100040104746578740161850100077b2261223a317d840101016200"
    var embed = Doc(1)
    apply_delta(embed, embed_json)
    expect(embed, "ab", embed_hex, "apply embed")
    expect_event(to_delta(embed), embed_json, "apply embed delta")
    if embed.visible_length() != 3 or embed.embed_json(1) != "{\"a\":1}":
        raise Error("apply embed value")

    var past = Doc(1)
    apply_delta(past, "[{\"retain\":3}]")
    expect(past, "\n\n\n", "0101010004010474657874030a0a0a00", "retain past empty")
    past.insert(0, "hi")
    apply_delta(past, "[{\"retain\":5}]")
    expect(past, "hi\n\n\n", "0102010004010474657874030a0a0a44010002686900", "retain past end")

    var two_bold_i = Doc(1)
    apply_delta(
        two_bold_i,
        "[{\"insert\":\"hi\",\"attributes\":{\"bold\":true,\"i\":true}}]",
    )
    var two_bold_i_json = "[{\"insert\":\"hi\",\"attributes\":{\"bold\":true,\"i\":true}}]"
    var two_bold_i_hex = "010501000601047465787404626f6c6404747275658601000169047472756584010102686986010304626f6c64046e756c6c8601040169046e756c6c00"
    expect(two_bold_i, "hi", two_bold_i_hex, "apply two bold i")
    expect_event(to_delta(two_bold_i), two_bold_i_json, "apply two bold i delta")
    if two_bold_i.format_json(0, "bold") != "true" or two_bold_i.format_json(0, "i") != "true":
        raise Error("apply two bold i format")

    var two_i_bold = Doc(1)
    apply_delta(
        two_i_bold,
        "[{\"insert\":\"hi\",\"attributes\":{\"i\":true,\"bold\":true}}]",
    )
    var two_i_bold_json = "[{\"insert\":\"hi\",\"attributes\":{\"i\":true,\"bold\":true}}]"
    var two_i_bold_hex = "01050100060104746578740169047472756586010004626f6c6404747275658401010268698601030169046e756c6c86010404626f6c64046e756c6c00"
    expect(two_i_bold, "hi", two_i_bold_hex, "apply two i bold")
    expect_event(to_delta(two_i_bold), two_i_bold_json, "apply two i bold delta")

    var two_false = Doc(1)
    apply_delta(
        two_false,
        "[{\"insert\":\"hi\",\"attributes\":{\"bold\":false,\"i\":true}}]",
    )
    var two_false_json = "[{\"insert\":\"hi\",\"attributes\":{\"bold\":false,\"i\":true}}]"
    var two_false_hex = "010501000601047465787404626f6c640566616c73658601000169047472756584010102686986010304626f6c64046e756c6c8601040169046e756c6c00"
    expect(two_false, "hi", two_false_hex, "apply two bold false")
    expect_event(to_delta(two_false), two_false_json, "apply two bold false delta")
    if two_false.format_json(0, "bold") != "false" or two_false.format_json(0, "i") != "true":
        raise Error("apply two bold false format")

    var two_mid = Doc(1)
    two_mid.insert(0, "ab")
    apply_delta(
        two_mid,
        "[{\"retain\":1},{\"insert\":\"X\",\"attributes\":{\"bold\":true,\"i\":false}}]",
    )
    var two_mid_json = "[{\"insert\":\"a\"},{\"insert\":\"X\",\"attributes\":{\"bold\":true,\"i\":false}},{\"insert\":\"b\"}]"
    var two_mid_hex = "010701000401047465787401618401000162c60100010104626f6c640474727565c60102010101690566616c7365c4010301010158c60104010104626f6c64046e756c6cc6010501010169046e756c6c00"
    expect(two_mid, "aXb", two_mid_hex, "apply two into middle")
    expect_event(to_delta(two_mid), two_mid_json, "apply two into middle delta")
    if two_mid.format_json(1, "bold") != "true" or two_mid.format_json(1, "i") != "false":
        raise Error("apply two into middle format")
    try:
        _ = two_mid.format_json(0, "bold")
    except e:
        if String(e) != "no format":
            raise Error("apply two into middle plain " + String(e))
    else:
        raise Error("apply two into middle plain accepted")

    var two_head = Doc(1)
    two_head.insert(0, "ab")
    apply_delta(
        two_head,
        "[{\"insert\":\"X\",\"attributes\":{\"bold\":true,\"i\":false}}]",
    )
    var two_head_json = "[{\"insert\":\"X\",\"attributes\":{\"bold\":true,\"i\":false}},{\"insert\":\"ab\"}]"
    var two_head_hex = "010601000401047465787402616246010004626f6c640474727565c60102010001690566616c7365c4010301000158c60104010004626f6c64046e756c6cc6010501000169046e756c6c00"
    expect(two_head, "Xab", two_head_hex, "apply two at start")
    expect_event(to_delta(two_head), two_head_json, "apply two at start delta")
    if two_head.format_json(0, "bold") != "true" or two_head.format_json(0, "i") != "false":
        raise Error("apply two at start format")

    var two_tail = Doc(1)
    two_tail.insert(0, "ab")
    apply_delta(
        two_tail,
        "[{\"retain\":2},{\"insert\":\"X\",\"attributes\":{\"i\":true,\"bold\":false}}]",
    )
    var two_tail_json = "[{\"insert\":\"ab\"},{\"insert\":\"X\",\"attributes\":{\"i\":true,\"bold\":false}}]"
    var two_tail_hex = "01060100040104746578740261628601010169047472756586010204626f6c640566616c736584010301588601040169046e756c6c86010504626f6c64046e756c6c00"
    expect(two_tail, "abX", two_tail_hex, "apply two at end")
    expect_event(to_delta(two_tail), two_tail_json, "apply two at end delta")
    if two_tail.format_json(2, "i") != "true" or two_tail.format_json(2, "bold") != "false":
        raise Error("apply two at end format")


def check_v2_updates() raises:
    var v2_empty = Doc(1)
    expect_bytes(v2_empty.encode_update_v2(), "00000000000001000000000000", "v2 empty")
    expect(v2_empty, "", "0000", "v2 empty keeps v1")
    var v2_empty_read = Doc(2)
    v2_empty_read.apply_update_v2(from_hex("00000000000001000000000000"))
    expect(v2_empty_read, "", "0000", "v2 empty apply")

    var v2_hi = Doc(1)
    v2_hi.insert(0, "hi")
    expect_bytes(
        v2_hi.encode_update_v2(),
        "0000010100000104090674657874686904020101000001010000",
        "v2 hi",
    )
    expect(v2_hi, "hi", "010101000401047465787402686900", "v2 hi keeps v1")
    var v2_hi_read = Doc(3)
    v2_hi_read.apply_update_v2(from_hex("0000010100000104090674657874686904020101000001010000"))
    expect(v2_hi_read, "hi", "010101000401047465787402686900", "v2 hi apply")

    var read_v2_hi = Doc(1)
    read_update_v2(
        read_v2_hi, from_hex("0000010100000104090674657874686904020101000001010000")
    )
    expect(read_v2_hi, "hi", "010101000401047465787402686900", "read v2 hi")

    var v2_del = Doc(1)
    v2_del.insert(0, "hi")
    v2_del.delete(0, 1)
    expect_bytes(
        v2_del.encode_update_v2(),
        "00000241000100000301008408057465787469040101010001010102000101010000",
        "v2 delete",
    )
    expect(v2_del, "i", "01020100010104746578740184010001690101010001", "v2 delete keeps v1")
    var v2_del_read = Doc(4)
    v2_del_read.apply_update_v2(
        from_hex("00000241000100000301008408057465787469040101010001010102000101010000")
    )
    expect(v2_del_read, "i", "01020100010104746578740184010001690101010001", "v2 delete apply")

    var v2_embed = Doc(1)
    v2_embed.insert_embed(0, "{\"a\":1}")
    var v2_embed_v1 = String("0101010005010474657874077b2261223a317d00")
    var v2_embed_v2 = String("00000101000001050604746578740401010000010100760101617d0100")
    if v2_embed.to_string() != "" or v2_embed.embed_json(0) != "{\"a\":1}":
        raise Error("v2 embed value")
    expect(v2_embed, "", v2_embed_v1, "v2 embed keeps v1")
    expect_bytes(v2_embed.encode_update_v2(), v2_embed_v2, "v2 embed")
    var v2_embed_decoded = decode_update_v2(from_hex(v2_embed_v2))
    if len(v2_embed_decoded.structs) != 1 or len(v2_embed_decoded.deletes) != 0:
        raise Error("v2 embed doc decode count")
    expect_decode_struct(v2_embed_decoded.structs[0], 1, 0, 1, 5, "v2 embed doc decode")
    expect_bytes(v2_embed_decoded.encode_v2(), v2_embed_v2, "v2 embed doc rewrite")
    var v2_embed_read = Doc(7)
    v2_embed_read.apply_update_v2(from_hex(v2_embed_v2))
    expect(v2_embed_read, "", v2_embed_v1, "v2 embed apply")
    if v2_embed_read.embed_json(0) != "{\"a\":1}":
        raise Error("v2 embed apply json")
    var v2_embed_again = Doc(8)
    read_update_v2(v2_embed_again, from_hex(v2_embed_v2))
    expect(v2_embed_again, "", v2_embed_v1, "read v2 embed")
    if v2_embed_again.embed_json(0) != "{\"a\":1}":
        raise Error("read v2 embed json")

    var v2_around = Doc(1)
    v2_around.insert(0, "a")
    v2_around.insert_embed(1, "{\"a\":1}")
    v2_around.insert(2, "b")
    var v2_around_v1 = String("01030100040104746578740161850100077b2261223a317d840101016200")
    var v2_around_v2 = String(
        "0000024101020002000504008500840a0674657874616204410001010000010300760101617d0100"
    )
    if v2_around.to_string() != "ab" or v2_around.embed_json(1) != "{\"a\":1}":
        raise Error("v2 embed around value")
    expect(v2_around, "ab", v2_around_v1, "v2 embed around keeps v1")
    expect_bytes(v2_around.encode_update_v2(), v2_around_v2, "v2 embed around")
    var v2_around_decoded = decode_update_v2(from_hex(v2_around_v2))
    if len(v2_around_decoded.structs) != 3 or len(v2_around_decoded.deletes) != 0:
        raise Error("v2 embed around doc decode count")
    expect_decode_struct(v2_around_decoded.structs[0], 1, 0, 1, 4, "v2 embed around doc a")
    expect_decode_struct(v2_around_decoded.structs[1], 1, 1, 1, 5, "v2 embed around doc embed")
    expect_decode_struct(v2_around_decoded.structs[2], 1, 2, 1, 4, "v2 embed around doc b")
    var v2_around_read = Doc(9)
    v2_around_read.apply_update_v2(from_hex(v2_around_v2))
    expect(v2_around_read, "ab", v2_around_v1, "v2 embed around apply")
    if v2_around_read.embed_json(1) != "{\"a\":1}":
        raise Error("v2 embed around apply json")

    var v2_gone = Doc(1)
    v2_gone.insert_embed(0, "{\"a\":1}")
    v2_gone.delete(0, 1)
    var v2_gone_v1 = String("0101010001010474657874010101010001")
    var v2_gone_v2 = String("00000101000001010604746578740401010001010101000101010000")
    expect(v2_gone, "", v2_gone_v1, "v2 deleted embed keeps v1")
    expect_bytes(v2_gone.encode_update_v2(), v2_gone_v2, "v2 deleted embed")
    var v2_gone_decoded = decode_update_v2(from_hex(v2_gone_v2))
    if len(v2_gone_decoded.structs) != 1 or len(v2_gone_decoded.deletes) != 1:
        raise Error("v2 deleted embed doc decode count")
    expect_decode_struct(v2_gone_decoded.structs[0], 1, 0, 1, 1, "v2 deleted embed doc struct")
    expect_decode_delete(v2_gone_decoded.deletes[0], 1, 0, 1, "v2 deleted embed doc range")

    var empty_v1 = String("0000")
    var empty_v2 = String("00000000000001000000000000")
    expect_bytes(convert_update_v1_to_v2(from_hex(empty_v1)), empty_v2, "convert empty v1 to v2")
    expect_bytes(convert_update_v2_to_v1(from_hex(empty_v2)), empty_v1, "convert empty v2 to v1")

    var hi_v1 = String("010101000401047465787402686900")
    var hi_v2 = String("0000010100000104090674657874686904020101000001010000")
    expect_bytes(convert_update_v1_to_v2(from_hex(hi_v1)), hi_v2, "convert hi v1 to v2")
    expect_bytes(convert_update_v2_to_v1(from_hex(hi_v2)), hi_v1, "convert hi v2 to v1")

    var del_v1 = String("01020100010104746578740184010001690101010001")
    var del_v2 = String("00000241000100000301008408057465787469040101010001010102000101010000")
    expect_bytes(convert_update_v1_to_v2(from_hex(del_v1)), del_v2, "convert delete v1 to v2")
    expect_bytes(convert_update_v2_to_v1(from_hex(del_v2)), del_v1, "convert delete v2 to v1")

    expect_bytes(
        convert_update_v1_to_v2(from_hex(v2_embed_v1)),
        v2_embed_v2,
        "convert embed v1 to v2",
    )
    expect_bytes(
        convert_update_v2_to_v1(from_hex(v2_embed_v2)),
        v2_embed_v1,
        "convert embed v2 to v1",
    )

    var v2_diff_hi = Doc(1)
    v2_diff_hi.insert(0, "hi")
    expect_bytes(
        v2_diff_hi.encode_diff_v2(from_hex("00")),
        "0000010100000104090674657874686904020101000001010000",
        "v2 diff hi",
    )
    var v2_hi_vector = v2_diff_hi.encode_state_vector()
    expect_vector(v2_hi_vector, "010102", "v2 diff hi vector")
    expect_bytes(
        v2_diff_hi.encode_diff_v2(v2_hi_vector),
        "00000000000001000000000000",
        "v2 diff covered",
    )
    v2_diff_hi.delete(0, 1)
    expect_bytes(
        v2_diff_hi.encode_diff_v2(v2_hi_vector),
        "0000000000000100000000000101010000",
        "v2 diff delete",
    )

    var v2_qr = Doc(1)
    v2_qr.insert(0, "Q")
    var v2_q_state = v2_qr.encode_state_vector()
    v2_qr.insert(1, "R")
    var v2_r_diff = v2_qr.encode_diff_v2(v2_q_state)
    expect_bytes(v2_r_diff, "000002410001000001840301520100000001010100", "v2 diff R")
    var v2_only_q = Doc(1)
    v2_only_q.insert(0, "Q")
    v2_only_q.apply_update_v2(v2_r_diff)
    if v2_only_q.to_string() != "QR":
        raise Error("v2 diff R text " + v2_only_q.to_string())

    var v2_diff_embed = Doc(1)
    v2_diff_embed.insert(0, "a")
    v2_diff_embed.insert_embed(1, "{\"a\":1}")
    v2_diff_embed.insert(2, "b")
    var v2_diff_embed_full = String(
        "0000024101020002000504008500840a0674657874616204410001010000010300760101617d0100"
    )
    expect_bytes(
        v2_diff_embed.encode_diff_v2(from_hex("00")),
        v2_diff_embed_full,
        "v2 diff embed",
    )
    var v2_diff_embed_tail = v2_diff_embed.encode_diff_v2(from_hex("010101"))
    expect_bytes(
        v2_diff_embed_tail,
        "0000024101020002000385008403016201000000010201760101617d0100",
        "v2 diff embed after a",
    )
    var v2_only_a = Doc(1)
    v2_only_a.insert(0, "a")
    v2_only_a.apply_update_v2(v2_diff_embed_tail)
    if v2_only_a.embed_json(1) != "{\"a\":1}":
        raise Error("v2 diff embed json " + v2_only_a.embed_json(1))
    expect(
        v2_only_a,
        "ab",
        "01030100040104746578740161850100077b2261223a317d840101016200",
        "v2 diff embed apply",
    )
    var v2_diff_embed_vector = v2_diff_embed.encode_state_vector()
    expect_vector(v2_diff_embed_vector, "010103", "v2 diff embed vector")
    expect_bytes(
        v2_diff_embed.encode_diff_v2(v2_diff_embed_vector),
        "00000000000001000000000000",
        "v2 diff embed covered",
    )

    expect_bytes(encode_snapshot_v2(empty_snapshot()), "0000", "v2 empty snapshot")
    var snap_v2_hi = Doc(1)
    snap_v2_hi.insert(0, "hi")
    expect_bytes(encode_snapshot_v2(snapshot(snap_v2_hi)), "00010102", "v2 hi snapshot")
    snap_v2_hi.delete(0, 2)
    var snap_v2_gone = snapshot(snap_v2_hi)
    expect_bytes(encode_snapshot_v2(snap_v2_gone), "0101010001010102", "v2 delete both snapshot")
    expect_bytes(encode_snapshot(snap_v2_gone), "0101010002010102", "v1 delete both snapshot")
    if not equal_snapshots(
        decode_snapshot_v2(from_hex("0101010001010102")),
        decode_snapshot(from_hex("0101010002010102")),
    ):
        raise Error("v2 snapshot decode")
    if not equal_snapshots(decode_snapshot_v2(from_hex("0101010001010102")), snap_v2_gone):
        raise Error("v2 snapshot equals doc")
    try:
        _ = decode_snapshot_v2(from_hex("000001"))
    except:
        pass
    else:
        raise Error("trailing v2 snapshot bytes")

    var snap_v2_a = Doc(1)
    snap_v2_a.insert(0, "A")
    var snap_v2_b = Doc(2)
    snap_v2_b.insert(0, "B")
    var snap_v2_ab = Doc(9)
    snap_v2_ab.apply_update(snap_v2_a.encode_update())
    snap_v2_ab.apply_update(snap_v2_b.encode_update())
    var snap_v2_ba = Doc(9)
    snap_v2_ba.apply_update(snap_v2_b.encode_update())
    snap_v2_ba.apply_update(snap_v2_a.encode_update())
    expect_bytes(encode_snapshot_v2(snapshot(snap_v2_ab)), "000202010101", "v2 snapshot AB")
    expect_bytes(encode_snapshot_v2(snapshot(snap_v2_ba)), "000202010101", "v2 snapshot BA")

    var v2_merge_hi = from_hex("0000010100000104090674657874686904020101000001010000")
    var v2_merge_z = from_hex("00000102000001040805746578745a04010101000001010000")
    var v2_merged_hi_z = "000002020100000104100b746578745a7465787468690401040201010000020100010000"
    expect_bytes(
        merge_updates_v2(pack2(v2_merge_hi, v2_merge_z)),
        v2_merged_hi_z,
        "merge v2 hi Z",
    )
    expect_bytes(
        merge_updates_v2(pack2(v2_merge_z, v2_merge_hi)),
        v2_merged_hi_z,
        "merge v2 Z hi",
    )
    var v2_merge_a = Doc(1)
    v2_merge_a.insert(0, "a")
    var v2_merge_a_bytes = String("00000101000001040805746578746104010101000001010000")
    expect_bytes(v2_merge_a.encode_update_v2(), v2_merge_a_bytes, "v2 merge a")
    var v2_merge_embed = Doc(2)
    v2_merge_embed.insert_embed(0, "{\"a\":1}")
    var v2_merge_embed_bytes = String(
        "00000102000001050604746578740401010000010100760101617d0100"
    )
    expect_bytes(v2_merge_embed.encode_update_v2(), v2_merge_embed_bytes, "v2 merge embed")
    var v2_merged_embed = String(
        "00000202010000030500040d0974657874746578746144000101010000020100760101617d01010000"
    )
    expect_bytes(
        merge_updates_v2(pack2(from_hex(v2_merge_a_bytes), from_hex(v2_merge_embed_bytes))),
        v2_merged_embed,
        "merge v2 a embed",
    )
    expect_bytes(
        merge_updates_v2(pack2(from_hex(v2_merge_embed_bytes), from_hex(v2_merge_a_bytes))),
        v2_merged_embed,
        "merge v2 embed a",
    )

    var v2_merged_applied = Doc(3)
    v2_merged_applied.apply_update_v2(from_hex(v2_merged_embed))
    expect_event(
        to_delta(v2_merged_applied),
        "[{\"insert\":\"a\"},{\"insert\":{\"a\":1}}]",
        "merge v2 embed delta",
    )
    expect_bytes(
        v2_merged_applied.encode_update(),
        "0201020005010474657874077b2261223a317d01010004010474657874016100",
        "merge v2 embed applied",
    )
    expect_vector(
        encode_state_vector_from_update_v2(v2_merge_hi),
        "010102",
        "v2 vector from hi",
    )
    var v2_r_diff_bytes = from_hex("000002410001000001840301520100000001010100")
    expect_vector(
        encode_state_vector_from_update_v2(v2_r_diff_bytes),
        "00",
        "v2 vector from R diff",
    )
    var v2_hi_meta = parse_update_meta_v2(v2_merge_hi)
    if len(v2_hi_meta.from_pairs) != 1 or len(v2_hi_meta.to_pairs) != 1:
        raise Error("v2 hi meta count")
    expect_pair(v2_hi_meta.from_pairs[0], 1, 0, "v2 hi meta from")
    expect_pair(v2_hi_meta.to_pairs[0], 1, 2, "v2 hi meta to")
    var v2_r_meta = parse_update_meta_v2(v2_r_diff_bytes)
    if len(v2_r_meta.from_pairs) != 1 or len(v2_r_meta.to_pairs) != 1:
        raise Error("v2 R meta count")
    expect_pair(v2_r_meta.from_pairs[0], 1, 1, "v2 R meta from")
    expect_pair(v2_r_meta.to_pairs[0], 1, 2, "v2 R meta to")
    var v2_merged_meta = parse_update_meta_v2(merge_updates_v2(pack2(v2_merge_hi, v2_merge_z)))
    if len(v2_merged_meta.from_pairs) != 2 or len(v2_merged_meta.to_pairs) != 2:
        raise Error("v2 merge meta count")
    expect_pair(v2_merged_meta.from_pairs[0], 2, 0, "v2 merge meta from 2")
    expect_pair(v2_merged_meta.to_pairs[0], 2, 1, "v2 merge meta to 2")
    expect_pair(v2_merged_meta.from_pairs[1], 1, 0, "v2 merge meta from 1")
    expect_pair(v2_merged_meta.to_pairs[1], 1, 2, "v2 merge meta to 1")


def check_v2_format() raises:
    var v2_bold = Doc(1)
    v2_bold.insert_with_mark(0, "hi", "bold", "true")
    var v2_bold_v1 = String(
        "010301000601047465787404626f6c64047472756584010002686986010204626f6c64046e756c6c00"
    )
    var v2_bold_v2 = String(
        "0002000202410102000400050600840086130e74657874626f6c646869626f6c644400020401010000010300787e00"
    )
    expect(v2_bold, "hi", v2_bold_v1, "v2 bold keeps v1")
    expect_bytes(v2_bold.encode_update_v2(), v2_bold_v2, "v2 bold")
    expect_event(
        to_delta(v2_bold),
        "[{\"insert\":\"hi\",\"attributes\":{\"bold\":true}}]",
        "v2 bold delta",
    )
    var v2_bold_decoded = decode_update_v2(from_hex(v2_bold_v2))
    if len(v2_bold_decoded.structs) != 3 or len(v2_bold_decoded.deletes) != 0:
        raise Error("v2 bold doc decode count")
    expect_decode_struct(v2_bold_decoded.structs[0], 1, 0, 1, 6, "v2 bold doc open")
    expect_decode_struct(v2_bold_decoded.structs[1], 1, 1, 2, 4, "v2 bold doc text")
    expect_decode_struct(v2_bold_decoded.structs[2], 1, 3, 1, 6, "v2 bold doc close")
    expect_bytes(v2_bold_decoded.encode_v2(), v2_bold_v2, "v2 bold doc rewrite")
    var v2_bold_read = Doc(10)
    v2_bold_read.apply_update_v2(from_hex(v2_bold_v2))
    expect(v2_bold_read, "hi", v2_bold_v1, "v2 bold apply")
    expect_event(
        to_delta(v2_bold_read),
        "[{\"insert\":\"hi\",\"attributes\":{\"bold\":true}}]",
        "v2 bold apply delta",
    )
    var v2_bold_again = Doc(11)
    read_update_v2(v2_bold_again, from_hex(v2_bold_v2))
    expect(v2_bold_again, "hi", v2_bold_v1, "read v2 bold")
    expect_vector(
        encode_state_vector_from_update_v2(from_hex(v2_bold_v2)),
        "010104",
        "v2 vector from bold",
    )
    var v2_bold_meta = parse_update_meta_v2(from_hex(v2_bold_v2))
    if len(v2_bold_meta.from_pairs) != 1 or len(v2_bold_meta.to_pairs) != 1:
        raise Error("v2 bold meta count")
    expect_pair(v2_bold_meta.from_pairs[0], 1, 0, "v2 bold meta from")
    expect_pair(v2_bold_meta.to_pairs[0], 1, 4, "v2 bold meta to")
    var v2_obf_bold = Doc(12)
    v2_obf_bold.apply_update_v2(
        from_hex(
            "00020002024101020004000506008400860d0874657874303131300401020101010000010300760101697d007e00"
        )
    )
    if v2_obf_bold.to_string() != "11":
        raise Error("v2 obfuscate bold text " + v2_obf_bold.to_string())
    expect_event(
        to_delta(v2_obf_bold),
        "[{\"insert\":\"11\",\"attributes\":{\"0\":{\"i\":0}}}]",
        "v2 obfuscate bold delta",
    )

    var v2_format_after = Doc(1)
    v2_format_after.insert(0, "hi")
    v2_format_after.format_range(0, 2, "bold", "true")
    var v2_format_after_v1 = String(
        "010301000401047465787402686946010004626f6c64047472756586010104626f6c64046e756c6c00"
    )
    var v2_format_after_v2 = String(
        "0002000202410101020100050400460086130e746578746869626f6c64626f6c640402440001010000010300787e00"
    )
    expect(v2_format_after, "hi", v2_format_after_v1, "v2 format after keeps v1")
    expect_bytes(v2_format_after.encode_update_v2(), v2_format_after_v2, "v2 format after")

    var v2_middle = Doc(1)
    v2_middle.insert(0, "ab")
    v2_middle.format_range(1, 1, "i", "false")
    var v2_middle_v1 = String(
        "010401000401047465787401618401000162c60100010101690566616c73658601010169046e756c6c00"
    )
    var v2_middle_v2 = String(
        "000200020241030301000201020704008400c600860c08746578746162696904410201010000010400797e00"
    )
    expect(v2_middle, "ab", v2_middle_v1, "v2 middle mark keeps v1")
    expect_bytes(v2_middle.encode_update_v2(), v2_middle_v2, "v2 middle mark")
    expect_event(
        to_delta(v2_middle),
        "[{\"insert\":\"a\"},{\"insert\":\"b\",\"attributes\":{\"i\":false}}]",
        "v2 middle mark delta",
    )

    var v2_two = Doc(1)
    apply_delta(v2_two, "[{\"insert\":\"hi\",\"attributes\":{\"bold\":true,\"i\":false}}]")
    var v2_two_v1 = String(
        "010501000601047465787404626f6c64047472756586010001690566616c736584010102686986010304626f6c64046e756c6c8601040169046e756c6c00"
    )
    var v2_two_v2 = String(
        "00030003010241030400020402000706008600840086171074657874626f6c64696869626f6c64694400010204010101000001050078797e7e00"
    )
    expect(v2_two, "hi", v2_two_v1, "v2 two attr keeps v1")
    expect_bytes(v2_two.encode_update_v2(), v2_two_v2, "v2 two attr")

    var v2_cleared = Doc(1)
    v2_cleared.insert_with_mark(0, "hi", "bold", "true")
    v2_cleared.format_range(0, 2, "bold", "null")
    var v2_cleared_v1 = String("0103010001010474657874018401000268698101020101010200010301")
    var v2_cleared_v2 = String(
        "0000024101020004000501008400810906746578746869040201010002410001030001010200000200"
    )
    expect(v2_cleared, "hi", v2_cleared_v1, "v2 cleared keeps v1")
    expect_bytes(v2_cleared.encode_update_v2(), v2_cleared_v2, "v2 cleared")
    var v2_cleared_decoded = decode_update_v2(from_hex(v2_cleared_v2))
    if len(v2_cleared_decoded.structs) != 3 or len(v2_cleared_decoded.deletes) != 2:
        raise Error("v2 cleared doc decode count")
    expect_decode_struct(v2_cleared_decoded.structs[0], 1, 0, 1, 1, "v2 cleared doc open")
    expect_decode_struct(v2_cleared_decoded.structs[1], 1, 1, 2, 4, "v2 cleared doc text")
    expect_decode_struct(v2_cleared_decoded.structs[2], 1, 3, 1, 1, "v2 cleared doc close")

    var bold_v1 = String(
        "010301000601047465787404626f6c64047472756584010002686986010204626f6c64046e756c6c00"
    )
    var bold_v2 = String(
        "0002000202410102000400050600840086130e74657874626f6c646869626f6c644400020401010000010300787e00"
    )
    expect_bytes(
        convert_update_v1_to_v2(from_hex(bold_v1)),
        bold_v2,
        "convert format v1 to v2",
    )
    expect_bytes(
        convert_update_v2_to_v1(from_hex(bold_v2)),
        bold_v1,
        "convert format v2 to v1",
    )
    var two_v1 = String(
        "010501000601047465787404626f6c64047472756586010001690566616c736584010102686986010304626f6c64046e756c6c8601040169046e756c6c00"
    )
    var two_v2 = String(
        "00030003010241030400020402000706008600840086171074657874626f6c64696869626f6c64694400010204010101000001050078797e7e00"
    )
    expect_bytes(
        convert_update_v2_to_v1(from_hex(two_v2)),
        two_v1,
        "convert two attr v2 to v1",
    )

    var v2_diff_bold = Doc(1)
    v2_diff_bold.insert_with_mark(0, "hi", "bold", "true")
    var v2_bold_bytes = String(
        "0002000202410102000400050600840086130e74657874626f6c646869626f6c644400020401010000010300787e00"
    )
    expect_bytes(
        v2_diff_bold.encode_diff_v2(from_hex("00")),
        v2_bold_bytes,
        "v2 diff bold",
    )
    var v2_bold_vector = v2_diff_bold.encode_state_vector()
    expect_vector(v2_bold_vector, "010104", "v2 diff bold vector")
    expect_bytes(
        v2_diff_bold.encode_diff_v2(v2_bold_vector),
        "00000000000001000000000000",
        "v2 diff bold covered",
    )
    var v2_diff_format_after = Doc(1)
    v2_diff_format_after.insert(0, "hi")
    var v2_hi_only_vector = v2_diff_format_after.encode_state_vector()
    v2_diff_format_after.format_range(0, 2, "bold", "true")
    var v2_format_diff = v2_diff_format_after.encode_diff_v2(v2_hi_only_vector)
    expect_bytes(
        v2_format_diff,
        "0002000202410101020100034600860b08626f6c64626f6c644400000000010202787e00",
        "v2 diff format after hi",
    )
    var v2_only_hi = Doc(1)
    v2_only_hi.insert(0, "hi")
    v2_only_hi.apply_update_v2(v2_format_diff)
    expect_event(
        to_delta(v2_only_hi),
        "[{\"insert\":\"hi\",\"attributes\":{\"bold\":true}}]",
        "v2 diff format after hi delta",
    )
    expect(
        v2_only_hi,
        "hi",
        "010301000401047465787402686946010004626f6c64047472756586010104626f6c64046e756c6c00",
        "v2 diff format after hi apply",
    )

    var v2_merge_z = from_hex("00000102000001040805746578745a04010101000001010000")
    var v2_merge_bold = from_hex(
        "0002000202410102000400050600840086130e74657874626f6c646869626f6c644400020401010000010300787e00"
    )
    var v2_merged_bold_z = String(
        "00020002030241010200040007040006008400861a13746578745a74657874626f6c646869626f6c64040144000204010100000201000300787e00"
    )
    expect_bytes(
        merge_updates_v2(pack2(v2_merge_bold, v2_merge_z)),
        v2_merged_bold_z,
        "merge v2 bold Z",
    )
    expect_bytes(
        merge_updates_v2(pack2(v2_merge_bold, v2_merge_bold)),
        "0002000202410102000400050600840086130e74657874626f6c646869626f6c644400020401010000010300787e00",
        "merge v2 bold self",
    )
    var v2_merged_bold_applied = Doc(13)
    v2_merged_bold_applied.apply_update_v2(from_hex(v2_merged_bold_z))
    expect_event(
        to_delta(v2_merged_bold_applied),
        "[{\"insert\":\"hi\",\"attributes\":{\"bold\":true}},{\"insert\":\"Z\"}]",
        "merge v2 bold Z delta",
    )
    expect_bytes(
        v2_merged_bold_applied.encode_update(),
        "0201020004010474657874015a0301000601047465787404626f6c64047472756584010002686986010204626f6c64046e756c6c00",
        "merge v2 bold Z applied",
    )


def check_cases_1() raises:
    var empty = Doc(1)
    expect(empty, "", "0000", "empty")

    var hi = Doc(1)
    hi.insert(0, "hi")
    expect(hi, "hi", "010101000401047465787402686900", "insert hi")
    if hi.state(1) != 2:
        raise Error("hi clock")
    hi.delete(0, 1)
    expect(hi, "i", "01020100010104746578740184010001690101010001", "delete h")

    var middle = Doc(1)
    middle.insert(0, "ab")
    middle.insert(1, "X")
    expect(middle, "aXb", "010301000401047465787401618401000162c401000101015800", "middle")

    var emoji = Doc(7)
    emoji.insert(0, "😀x")
    expect(emoji, "😀x", "010107000401047465787405f09f98807800", "emoji")
    if emoji.state(7) != 3:
        raise Error("emoji clock")
    emoji.delete(0, 2)
    expect(emoji, "x", "01020700010104746578740284070101780107010002", "delete emoji")

    var half = Doc(3)
    half.insert(0, "😀")
    half.delete(0, 1)
    expect(half, "�", "01020300010104746578740184030003efbfbd0103010001", "half emoji")

    var tail = Doc(3)
    tail.insert(0, "😀")
    tail.delete(1, 1)
    expect(tail, "�", "010203000401047465787403efbfbd810300010103010101", "emoji tail")

    var merged = Doc(4)
    merged.insert(0, "Q")
    merged.insert(1, "R")
    expect(merged, "QR", "010104000401047465787402515200", "merged inserts")

    var left = Doc(1)
    left.insert(0, "A")
    var right = Doc(2)
    right.insert(0, "B")
    var left_bytes = left.encode_update()
    var right_bytes = right.encode_update()
    var forward = Doc(9)
    forward.apply_update(left_bytes)
    forward.apply_update(right_bytes)
    var backward = Doc(9)
    backward.apply_update(right_bytes)
    backward.apply_update(left_bytes)
    expect(forward, "AB", "0201020004010474657874014201010004010474657874014100", "concurrent")
    if not bytes_equal(forward.encode_update(), backward.encode_update()):
        raise Error("order")
    forward.apply_update(left_bytes)
    if forward.to_string() != "AB":
        raise Error("duplicate")

    var base = Doc(1)
    base.insert(0, "hi")
    base.delete(0, 1)
    var other = Doc(2)
    other.insert(0, "Z")
    base.apply_update(other.encode_update())
    expect(base, "iZ", "0201020004010474657874015a020100010104746578740184010001690101010001", "remote Z")

    var gap = Doc(8)
    gap.apply_update(from_hex("01010401840400015200"))
    if gap.to_string() != "":
        raise Error("gap visible")
    expect(gap, "", "01010401840400015200", "gap holds R")
    var prefix = Doc(4)
    prefix.insert(0, "Q")
    gap.apply_update(prefix.encode_update())
    expect(gap, "QR", "010104000401047465787402515200", "gap filled")

    var quiet = Doc(1)
    quiet.insert(0, "")
    quiet.delete(0, 0)
    quiet.apply_update(from_hex("0000"))
    if quiet.to_string() != "" or quiet.visible_length() != 0:
        raise Error("empty edits")
    quiet.insert(0, "ab")
    quiet.insert(2, "c")
    if quiet.to_string() != "abc" or quiet.visible_length() != 3:
        raise Error("append")
    try:
        quiet.insert(4, "z")
    except:
        pass
    else:
        raise Error("insert past end")
    if quiet.to_string() != "abc":
        raise Error("rejected insert changed text")

    var bare = Doc(1)
    expect_vector(bare.encode_state_vector(), "00", "empty vector")

    var hi_vector = Doc(1)
    hi_vector.insert(0, "hi")
    expect_vector(hi_vector.encode_state_vector(), "010102", "hi vector")
    if hi_vector.state(1) != 2:
        raise Error("hi vector clock")
    var other_vector = Doc(2)
    other_vector.insert(0, "Z")
    hi_vector.apply_update(other_vector.encode_update())
    expect_vector(hi_vector.encode_state_vector(), "0202010102", "two client vector")
    if hi_vector.state(2) != 1 or hi_vector.state(1) != 2:
        raise Error("two client clocks")

    var shuffled = from_hex("0201020201")
    var shuffled_back = encode_state_clocks(decode_state_vector(shuffled))
    if not bytes_equal(shuffled_back, from_hex("0202010102")):
        raise Error("shuffled vector " + to_hex(shuffled_back))
    var repeated = List[StateClock]()
    repeated.append(StateClock(1, 1))
    repeated.append(StateClock(1, 2))
    if not bytes_equal(encode_state_clocks(repeated), from_hex("010102")):
        raise Error("vector map")

    var held = Doc(8)
    held.apply_update(from_hex("01010401840400015200"))
    expect_vector(held.encode_state_vector(), "00", "pending excluded")
    if held.state(4) != 0:
        raise Error("pending state")

    var collected = Doc(1)
    collected.apply_update(from_hex("01010100000300"))
    if collected.to_string() != "" or collected.visible_length() != 0:
        raise Error("gc text")
    if collected.state(1) != 3:
        raise Error("gc clock")
    expect(collected, "", "0101010000030101010003", "gc")
    collected.insert(0, "A")
    if collected.to_string() != "A" or collected.state(1) != 4:
        raise Error("insert after gc")

    var skipped = Doc(1)
    skipped.apply_update(from_hex("010101000a0500"))
    if skipped.to_string() != "" or skipped.state(1) != 0:
        raise Error("skip")
    expect(skipped, "", "0000", "skip")

    var skipped_item = Doc(1)
    skipped_item.apply_update(from_hex("010201000a0504010474657874014100"))
    if skipped_item.to_string() != "" or skipped_item.state(1) != 0:
        raise Error("skip then item")
    var skipped_bytes = skipped_item.encode_update()
    if len(skipped_bytes) < 4 or Int(skipped_bytes[3]) != 5:
        raise Error("skip advanced clock " + to_hex(skipped_bytes))

    var diff_tail = Doc(1)
    diff_tail.insert(0, "Q")
    var q_vector = diff_tail.encode_state_vector()
    expect_vector(q_vector, "010101", "Q vector")
    diff_tail.insert(1, "R")
    expect(diff_tail, "QR", "010101000401047465787402515200", "diff base")
    expect_bytes(diff_tail.encode_diff(q_vector), "01010101840100015200", "diff R")
    var later_clock = from_hex("0201000101")
    expect_bytes(diff_tail.encode_diff(later_clock), "01010101840100015200", "later clock")
    var earlier_clock = from_hex("0201010100")
    expect_bytes(
        diff_tail.encode_diff(earlier_clock),
        "010101000401047465787402515200",
        "earlier clock",
    )

    var hi_source = Doc(1)
    hi_source.insert(0, "hi")
    var hi_only = hi_source.encode_state_vector()
    expect_vector(hi_only, "010102", "hi only vector")
    var z_source = Doc(2)
    z_source.insert(0, "Z")
    var hiz = Doc(9)
    hiz.apply_update(hi_source.encode_update())
    hiz.apply_update(z_source.encode_update())
    if hiz.to_string() != "hiZ":
        raise Error("hiZ text")
    expect_bytes(hiz.encode_diff(hi_only), "0101020004010474657874015a00", "diff Z")

    var deleted_hi = Doc(1)
    deleted_hi.insert(0, "hi")
    var before_delete = deleted_hi.encode_state_vector()
    expect_vector(before_delete, "010102", "before delete vector")
    deleted_hi.delete(0, 1)
    if not bytes_equal(deleted_hi.encode_state_vector(), before_delete):
        raise Error("delete changed vector " + to_hex(deleted_hi.encode_state_vector()))
    expect_bytes(deleted_hi.encode_diff(before_delete), "000101010001", "delete diff")
    expect_bytes(
        deleted_hi.encode_diff(from_hex("00")),
        "01020100010104746578740184010001690101010001",
        "empty vector diff",
    )

    expect_bytes(encode_state_vector_from_update(from_hex("0000")), "00", "vector from empty")
    var vector_hi = Doc(1)
    vector_hi.insert(0, "hi")
    expect_bytes(
        encode_state_vector_from_update(vector_hi.encode_update()),
        "010102",
        "vector from hi",
    )
    expect_bytes(
        encode_state_vector_from_update(from_hex("01010101840100015200")),
        "00",
        "vector from R diff",
    )
    expect_bytes(
        encode_state_vector_from_update(from_hex("01010100000300")),
        "010103",
        "vector from gc",
    )
    expect_bytes(
        encode_state_vector_from_update(from_hex("010101000a0500")),
        "010105",
        "vector from skip",
    )
    expect_bytes(
        encode_state_vector_from_update(from_hex("020101000001010200000100")),
        "0201010201",
        "vector from two clients",
    )

    var merge_hi = Doc(1)
    merge_hi.insert(0, "hi")
    var merge_z = Doc(2)
    merge_z.insert(0, "Z")
    var hi_bytes = merge_hi.encode_update()
    var z_bytes = merge_z.encode_update()
    var merged_hi_z = "0201020004010474657874015a0101000401047465787402686900"
    expect_bytes(merge_updates(pack2(hi_bytes, z_bytes)), merged_hi_z, "merge hi Z")
    expect_bytes(merge_updates(pack2(z_bytes, hi_bytes)), merged_hi_z, "merge Z hi")
    expect_bytes(
        merge_updates(pack2(hi_bytes, hi_bytes)),
        "010101000401047465787402686900",
        "merge hi with itself",
    )

    var q_doc = Doc(1)
    q_doc.insert(0, "Q")
    var q_bytes = q_doc.encode_update()
    var q_state = q_doc.encode_state_vector()
    q_doc.insert(1, "R")
    var r_diff = q_doc.encode_diff(q_state)
    expect_bytes(
        merge_updates(pack2(q_bytes, r_diff)),
        "01020100040104746578740151840100015200",
        "merge Q and R",
    )

    var h_doc = Doc(1)
    h_doc.insert(0, "h")
    var h_bytes = h_doc.encode_update()
    var hi_doc = Doc(1)
    hi_doc.insert(0, "hi")
    var hi_long = hi_doc.encode_update()
    expect_bytes(
        merge_updates(pack2(h_bytes, hi_long)),
        "01020100040104746578740168840100016900",
        "merge h then hi",
    )
    expect_bytes(
        merge_updates(pack2(hi_long, h_bytes)),
        "010101000401047465787402686900",
        "merge hi then h",
    )

    var kept_hi = Doc(1)
    kept_hi.insert(0, "hi")
    var kept_bytes = kept_hi.encode_update()
    var deleted_copy = Doc(1)
    deleted_copy.insert(0, "hi")
    deleted_copy.delete(0, 1)
    expect_bytes(
        merge_updates(pack2(kept_bytes, deleted_copy.encode_update())),
        "01010100040104746578740268690101010001",
        "merge hi with delete",
    )

    var empty_meta = parse_update_meta(from_hex("0000"))
    if len(empty_meta.from_pairs) != 0 or len(empty_meta.to_pairs) != 0:
        raise Error("empty meta")

    var meta_hi = Doc(1)
    meta_hi.insert(0, "hi")
    var hi_meta = parse_update_meta(meta_hi.encode_update())
    if len(hi_meta.from_pairs) != 1 or len(hi_meta.to_pairs) != 1:
        raise Error("hi meta count")
    expect_pair(hi_meta.from_pairs[0], 1, 0, "hi meta from")
    expect_pair(hi_meta.to_pairs[0], 1, 2, "hi meta to")

    var r_meta = parse_update_meta(from_hex("01010101840100015200"))
    if len(r_meta.from_pairs) != 1 or len(r_meta.to_pairs) != 1:
        raise Error("R meta count")
    expect_pair(r_meta.from_pairs[0], 1, 1, "R meta from")
    expect_pair(r_meta.to_pairs[0], 1, 2, "R meta to")

    var gc_meta = parse_update_meta(from_hex("01010100000300"))
    if len(gc_meta.from_pairs) != 1 or len(gc_meta.to_pairs) != 1:
        raise Error("gc meta count")
    expect_pair(gc_meta.from_pairs[0], 1, 0, "gc meta from")
    expect_pair(gc_meta.to_pairs[0], 1, 3, "gc meta to")

    var skip_meta = parse_update_meta(from_hex("010101000a0500"))
    if len(skip_meta.from_pairs) != 1 or len(skip_meta.to_pairs) != 1:
        raise Error("skip meta count")
    expect_pair(skip_meta.from_pairs[0], 1, 0, "skip meta from")
    expect_pair(skip_meta.to_pairs[0], 1, 5, "skip meta to")

    var skip_item_meta = parse_update_meta(from_hex("010201000a0504010474657874014100"))
    if len(skip_item_meta.from_pairs) != 1 or len(skip_item_meta.to_pairs) != 1:
        raise Error("skip item meta count")
    expect_pair(skip_item_meta.from_pairs[0], 1, 0, "skip item meta from")
    expect_pair(skip_item_meta.to_pairs[0], 1, 6, "skip item meta to")

    var two_meta = parse_update_meta(from_hex("020101000001010200000100"))
    if len(two_meta.from_pairs) != 2 or len(two_meta.to_pairs) != 2:
        raise Error("two client meta count")
    expect_pair(two_meta.from_pairs[0], 1, 0, "two client meta from 1")
    expect_pair(two_meta.from_pairs[1], 2, 0, "two client meta from 2")
    expect_pair(two_meta.to_pairs[0], 1, 1, "two client meta to 1")
    expect_pair(two_meta.to_pairs[1], 2, 1, "two client meta to 2")


def check_cases_2() raises:
    var meta_hi = Doc(1)
    meta_hi.insert(0, "hi")
    var meta_z = Doc(2)
    meta_z.insert(0, "Z")
    var merged_meta = parse_update_meta(
        merge_updates(pack2(meta_hi.encode_update(), meta_z.encode_update()))
    )
    if len(merged_meta.from_pairs) != 2 or len(merged_meta.to_pairs) != 2:
        raise Error("merge meta count")
    expect_pair(merged_meta.from_pairs[0], 2, 0, "merge meta from 2")
    expect_pair(merged_meta.from_pairs[1], 1, 0, "merge meta from 1")
    expect_pair(merged_meta.to_pairs[0], 2, 1, "merge meta to 2")
    expect_pair(merged_meta.to_pairs[1], 1, 2, "merge meta to 1")

    var gap_meta = parse_update_meta(from_hex("020101000001010105000200"))
    if len(gap_meta.from_pairs) != 1 or len(gap_meta.to_pairs) != 1:
        raise Error("gap meta count")
    expect_pair(gap_meta.from_pairs[0], 1, 0, "gap meta from")
    expect_pair(gap_meta.to_pairs[0], 1, 7, "gap meta to")

    var split_meta = parse_update_meta(from_hex("030101000001010200000101010a000300"))
    if len(split_meta.from_pairs) != 2 or len(split_meta.to_pairs) != 2:
        raise Error("split gap meta count")
    expect_pair(split_meta.from_pairs[0], 1, 0, "split gap meta from 1")
    expect_pair(split_meta.from_pairs[1], 2, 0, "split gap meta from 2")
    expect_pair(split_meta.to_pairs[0], 1, 13, "split gap meta to 1")
    expect_pair(split_meta.to_pairs[1], 2, 1, "split gap meta to 2")

    var delete_only = parse_update_meta(from_hex("000101010001"))
    if len(delete_only.from_pairs) != 0 or len(delete_only.to_pairs) != 0:
        raise Error("delete set meta")

    var deleted_meta = parse_update_meta(from_hex("01020100010104746578740184010001690101010001"))
    if len(deleted_meta.from_pairs) != 1 or len(deleted_meta.to_pairs) != 1:
        raise Error("deleted meta count")
    expect_pair(deleted_meta.from_pairs[0], 1, 0, "deleted meta from")
    expect_pair(deleted_meta.to_pairs[0], 1, 2, "deleted meta to")

    var named = Doc(1, "array")
    named.insert(0, "Z")
    expect(named, "Z", "010101000401056172726179015a00", "text root named array")
    try:
        var wrong = List[AnyValue]()
        wrong.append(any_int(1))
        named.insert_any(0, wrong)
    except:
        pass
    else:
        raise Error("any insert on text")
    if named.to_string() != "Z":
        raise Error("rejected any insert changed text")

    try:
        var bad_kind = Doc(1, "text", "hook")
        _ = bad_kind.visible_length()
    except:
        pass
    else:
        raise Error("unknown root kind")

    var text_doc = Doc(1)
    try:
        var empty_values = List[AnyValue]()
        text_doc.insert_any(0, empty_values)
    except:
        pass
    else:
        raise Error("empty any on text")

    var blank = array_doc(1)
    var no_values = List[AnyValue]()
    blank.insert_any(0, no_values)
    if blank.any_length() != 0 or blank.visible_length() != 0 or blank.to_string() != "":
        raise Error("empty any insert")
    expect_bytes(blank.encode_update(), "0000", "empty any bytes")
    try:
        blank.insert(0, "")
    except:
        pass
    else:
        raise Error("string insert on array")
    expect_any(any_int(2147483648), 124, 0, "4f000000", "canonical number above int32")
    expect_any(any_int(-2147483648), 124, 0, "cf000000", "canonical INT32_MIN")
    try:
        blank.apply_update(from_hex("0101010008010561727261790173"))
    except e:
        if String(e) != "content any is not implemented":
            raise Error("bad tag message " + String(e))
    else:
        raise Error("bad tag accepted")
    try:
        blank.apply_update(from_hex("0101010008010561727261790174"))
    except e:
        if String(e) != "unexpected end of input":
            raise Error("bad tag message " + String(e))
    else:
        raise Error("bad tag accepted")
    try:
        blank.apply_update(from_hex("010101000801056172726179017f"))
    except e:
        if String(e) != "unexpected end of input":
            raise Error("bad tag message " + String(e))
    else:
        raise Error("bad tag accepted")

    if not any_is_undefined(any_undefined()) or any_is_undefined(any_null()):
        raise Error("recognize undefined")
    var undef_map = map_doc(1)
    undef_map.map_set("a", any_undefined())
    if not undef_map.map_has("a"):
        raise Error("undefined key absent")
    var undef_got = undef_map.map_get("a")
    if not any_is_undefined(undef_got) or undef_got.tag == 126:
        raise Error("map undefined")
    var undef_hex = "010101002801036d61700161017f00"
    expect_bytes(undef_map.encode_update(), undef_hex, "map undefined")
    try:
        _ = undef_map.map_get("missing")
    except e:
        if String(e) != "missing key":
            raise Error("undefined missing key " + String(e))
    else:
        raise Error("undefined missing key accepted")
    var undef_read = map_doc(3)
    undef_read.apply_update(from_hex(undef_hex))
    if not undef_read.map_has("a") or not any_is_undefined(undef_read.map_get("a")):
        raise Error("map undefined decode")
    if undef_read.map_get("a").tag == 126:
        raise Error("map undefined decoded null")
    expect_bytes(undef_read.encode_update(), undef_hex, "map undefined decode bytes")

    var undef_inner = List[AnyValue]()
    undef_inner.append(any_undefined())
    var undef_outer = List[AnyValue]()
    undef_outer.append(any_array(undef_inner))
    var undef_array = array_doc(1)
    undef_array.insert_any(0, undef_outer)
    var undef_array_hex = "0101010008010561727261790175017f00"
    expect(undef_array, "", undef_array_hex, "nested undefined")
    var undef_child = any_child(undef_array.get_any(0), 0)
    if not any_is_undefined(undef_child) or undef_child.tag == 126:
        raise Error("inner undefined")
    var undef_array_read = array_doc(3)
    undef_array_read.apply_update(from_hex(undef_array_hex))
    expect(undef_array_read, "", undef_array_hex, "nested undefined decode")
    var undef_child_read = any_child(undef_array_read.get_any(0), 0)
    if not any_is_undefined(undef_child_read) or undef_child_read.tag == 126:
        raise Error("inner undefined decode")

    var byte_keys = List[String]()
    byte_keys.append("b")
    var byte_vals = List[AnyValue]()
    byte_vals.append(any_bytes(from_hex("0102")))
    var byte_map = map_doc(1)
    byte_map.map_set("a", any_object(byte_keys, byte_vals))
    var byte_obj_hex = "010101002801036d6170016101760101627402010200"
    expect_bytes(byte_map.encode_update(), byte_obj_hex, "any bytes object")
    var byte_child = any_child(byte_map.map_get("a"), 0)
    if any_key(byte_map.map_get("a"), 0) != "b":
        raise Error("any bytes key")
    expect_any(byte_child, 116, 2, "0102", "any bytes value")
    expect_bytes(any_bytes_data(byte_child), "0102", "any bytes read")
    var byte_map_read = map_doc(3)
    byte_map_read.apply_update(from_hex(byte_obj_hex))
    expect_bytes(byte_map_read.encode_update(), byte_obj_hex, "any bytes decode")
    var byte_child_read = any_child(byte_map_read.map_get("a"), 0)
    expect_bytes(any_bytes_data(byte_child_read), "0102", "any bytes decode read")

    var raw_bytes = array_doc(1)
    raw_bytes.insert_bytes(0, from_hex("0102ff"))
    var raw_hex = "010101000301056172726179030102ff00"
    expect_bytes(raw_bytes.encode_update(), raw_hex, "array byte string")
    var raw_decoded = decode_update(raw_bytes.encode_update())
    if len(raw_decoded.structs) != 1:
        raise Error("array byte string count")
    expect_decode_struct(raw_decoded.structs[0], 1, 0, 1, 3, "array byte string ref")
    expect_bytes(raw_bytes.get_bytes(0), "0102ff", "array byte string value")
    try:
        _ = raw_bytes.get_any(0)
    except e:
        if String(e) != "binary value":
            raise Error("array byte string any " + String(e))
    else:
        raise Error("array byte string any accepted")

    var mixed = array_doc(1)
    var mixed_values = List[AnyValue]()
    mixed_values.append(any_int(1))
    mixed_values.append(any_string("a"))
    mixed_values.append(any_bool(True))
    mixed_values.append(any_null())
    mixed_values.append(any_bool(False))
    mixed.insert_any(0, mixed_values)
    var mixed_hex = "010101000801056172726179057d01770161787e7900"
    expect(mixed, "", mixed_hex, "mixed any")
    expect_vector(mixed.encode_state_vector(), "010105", "mixed any vector")
    if mixed.any_length() != 5 or mixed.visible_length() != 0:
        raise Error("mixed any length")
    expect_value(mixed, 0, 125, 1, "", "mixed 1")
    expect_value(mixed, 1, 119, 0, "a", "mixed a")
    expect_value(mixed, 2, 120, 1, "", "mixed true")
    expect_value(mixed, 3, 126, 0, "", "mixed null")
    expect_value(mixed, 4, 121, 0, "", "mixed false")
    var mixed_read = array_doc(3)
    mixed_read.apply_update(from_hex(mixed_hex))
    expect(mixed_read, "", mixed_hex, "mixed any decode")
    if mixed_read.any_length() != 5:
        raise Error("mixed any decode length")
    expect_value(mixed_read, 0, 125, 1, "", "decode 1")
    expect_value(mixed_read, 1, 119, 0, "a", "decode a")
    expect_value(mixed_read, 2, 120, 1, "", "decode true")
    expect_value(mixed_read, 3, 126, 0, "", "decode null")
    expect_value(mixed_read, 4, 121, 0, "", "decode false")
    try:
        _ = mixed.get_any(-1)
    except:
        pass
    else:
        raise Error("any get negative")
    try:
        _ = mixed.get_any(5)
    except:
        pass
    else:
        raise Error("any get past end")
    try:
        mixed.delete(5, 1)
    except:
        pass
    else:
        raise Error("any delete past end")
    expect(mixed, "", mixed_hex, "rejected any index")

    var grown = array_doc(1)
    var just_one = List[AnyValue]()
    just_one.append(any_int(1))
    grown.insert_any(0, just_one)
    var only_one = grown.encode_update()
    expect_bytes(only_one, "010101000801056172726179017d0100", "any one")
    var just_two = List[AnyValue]()
    just_two.append(any_int(2))
    grown.insert_any(1, just_two)
    var merged_one_two = "010101000801056172726179027d017d0200"
    expect(grown, "", merged_one_two, "any merged")
    if grown.any_length() != 2:
        raise Error("merged any length")
    expect_value(grown, 0, 125, 1, "", "merged 1")
    expect_value(grown, 1, 125, 2, "", "merged 2")
    var grown_read = array_doc(3)
    grown_read.apply_update(from_hex(merged_one_two))
    expect(grown_read, "", merged_one_two, "any merged decode")
    expect_value(grown_read, 0, 125, 1, "", "merged decode 1")
    expect_value(grown_read, 1, 125, 2, "", "merged decode 2")

    var chopped = array_doc(1)
    var three = List[AnyValue]()
    three.append(any_int(1))
    three.append(any_int(2))
    three.append(any_int(3))
    chopped.insert_any(0, three)
    var three_hex = "010101000801056172726179037d017d027d0300"
    expect(chopped, "", three_hex, "any 123")
    chopped.delete(1, 1)
    var chopped_hex = "010301000801056172726179017d0181010001880101017d030101010101"
    expect(chopped, "", chopped_hex, "any delete middle")
    if chopped.any_length() != 2:
        raise Error("deleted any length")
    expect_value(chopped, 0, 125, 1, "", "deleted keep 1")
    expect_value(chopped, 1, 125, 3, "", "deleted keep 3")
    var chopped_read = array_doc(3)
    chopped_read.apply_update(from_hex(chopped_hex))
    expect(chopped_read, "", chopped_hex, "any delete decode")
    expect_value(chopped_read, 0, 125, 1, "", "delete decode 1")
    expect_value(chopped_read, 1, 125, 3, "", "delete decode 3")

    var wedge = array_doc(1)
    var tens = List[AnyValue]()
    tens.append(any_int(10))
    tens.append(any_int(20))
    tens.append(any_int(30))
    wedge.insert_any(0, tens)
    var minus = List[AnyValue]()
    minus.append(any_int(-4))
    wedge.insert_any(1, minus)
    var wedge_hex = "010301000801056172726179017d0a880100027d147d1ec801000101017d4400"
    expect(wedge, "", wedge_hex, "any insert middle")
    if wedge.any_length() != 4:
        raise Error("wedge length")
    expect_value(wedge, 0, 125, 10, "", "wedge 10")
    expect_value(wedge, 1, 125, -4, "", "wedge -4")
    expect_value(wedge, 2, 125, 20, "", "wedge 20")
    expect_value(wedge, 3, 125, 30, "", "wedge 30")
    var wedge_read = array_doc(3)
    wedge_read.apply_update(from_hex(wedge_hex))
    expect(wedge_read, "", wedge_hex, "any insert middle decode")
    expect_value(wedge_read, 0, 125, 10, "", "wedge decode 10")
    expect_value(wedge_read, 1, 125, -4, "", "wedge decode -4")
    expect_value(wedge_read, 2, 125, 20, "", "wedge decode 20")
    expect_value(wedge_read, 3, 125, 30, "", "wedge decode 30")

    var signed = array_doc(7)
    var signed_values = List[AnyValue]()
    signed_values.append(any_int(-1))
    signed_values.append(any_int(0))
    signed_values.append(any_int(64))
    signed.insert_any(0, signed_values)
    var signed_hex = "010107000801056172726179037d417d007d800100"
    expect(signed, "", signed_hex, "any signed")
    if signed.any_length() != 3 or signed.state(7) != 3:
        raise Error("signed length")
    expect_value(signed, 0, 125, -1, "", "signed -1")
    expect_value(signed, 1, 125, 0, "", "signed 0")
    expect_value(signed, 2, 125, 64, "", "signed 64")
    var signed_read = array_doc(3)
    signed_read.apply_update(from_hex(signed_hex))
    expect(signed_read, "", signed_hex, "any signed decode")
    expect_value(signed_read, 0, 125, -1, "", "signed decode -1")
    expect_value(signed_read, 1, 125, 0, "", "signed decode 0")
    expect_value(signed_read, 2, 125, 64, "", "signed decode 64")

    var words = array_doc(1)
    var word_values = List[AnyValue]()
    word_values.append(any_string("hi"))
    word_values.append(any_string(""))
    words.insert_any(0, word_values)
    var words_hex = "0101010008010561727261790277026869770000"
    expect(words, "", words_hex, "any strings")
    if words.any_length() != 2:
        raise Error("string any length")
    expect_value(words, 0, 119, 0, "hi", "string hi")
    expect_value(words, 1, 119, 0, "", "string empty")
    var words_read = array_doc(3)
    words_read.apply_update(from_hex(words_hex))
    expect(words_read, "", words_hex, "any strings decode")
    expect_value(words_read, 0, 119, 0, "hi", "string decode hi")
    expect_value(words_read, 1, 119, 0, "", "string decode empty")

    var floats = array_doc(1)
    var f32_values = List[AnyValue]()
    f32_values.append(any_f32("3fc00000"))
    floats.insert_any(0, f32_values)
    var f32_hex = "010101000801056172726179017c3fc0000000"
    expect(floats, "", f32_hex, "any f32")
    expect_value(floats, 0, 124, 0, "3fc00000", "f32 value")
    var f32_read = array_doc(3)
    f32_read.apply_update(from_hex(f32_hex))
    expect(f32_read, "", f32_hex, "any f32 decode")
    expect_value(f32_read, 0, 124, 0, "3fc00000", "f32 decode")

    var wide = array_doc(1)
    var f64_values = List[AnyValue]()
    f64_values.append(any_f64("3fb999999999999a"))
    wide.insert_any(0, f64_values)
    var f64_hex = "010101000801056172726179017b3fb999999999999a00"
    expect(wide, "", f64_hex, "any f64")
    expect_value(wide, 0, 123, 0, "3fb999999999999a", "f64 value")
    var f64_read = array_doc(3)
    f64_read.apply_update(from_hex(f64_hex))
    expect(f64_read, "", f64_hex, "any f64 decode")
    expect_value(f64_read, 0, 123, 0, "3fb999999999999a", "f64 decode")

    var boxed = array_doc(1)
    var boxed_inner = List[AnyValue]()
    boxed_inner.append(any_int(1))
    boxed_inner.append(any_bool(True))
    var boxed_values = List[AnyValue]()
    boxed_values.append(any_array(boxed_inner))
    boxed.insert_any(0, boxed_values)
    var boxed_hex = "0101010008010561727261790175027d017800"
    expect(boxed, "", boxed_hex, "any array")
    expect_value(boxed, 0, 117, 2, "7d0178", "array value")
    var boxed_got = boxed.get_any(0)
    expect_any(any_child(boxed_got, 0), 125, 1, "", "array child 0")
    expect_any(any_child(boxed_got, 1), 120, 1, "", "array child 1")
    var boxed_read = array_doc(3)
    boxed_read.apply_update(from_hex(boxed_hex))
    expect(boxed_read, "", boxed_hex, "any array decode")
    expect_value(boxed_read, 0, 117, 2, "7d0178", "array decode")
    var boxed_back = boxed_read.get_any(0)
    expect_any(any_child(boxed_back, 0), 125, 1, "", "array decode child 0")
    expect_any(any_child(boxed_back, 1), 120, 1, "", "array decode child 1")

    var nest = array_doc(1)
    var nest_inner = List[AnyValue]()
    nest_inner.append(any_int(1))
    nest_inner.append(any_bool(True))
    var nest_first = List[AnyValue]()
    nest_first.append(any_array(nest_inner))
    nest.insert_any(0, nest_first)
    var nest_second = List[AnyValue]()
    nest_second.append(any_int(2))
    nest.insert_any(1, nest_second)
    var nest_hex = "0101010008010561727261790275027d01787d0200"
    expect(nest, "", nest_hex, "nested any merged")
    var nest_left = nest.get_any(0)
    expect_any(any_child(nest_left, 0), 125, 1, "", "merged nested child 0")
    expect_any(any_child(nest_left, 1), 120, 1, "", "merged nested child 1")
    expect_value(nest, 1, 125, 2, "", "merged nested int")
    var nest_mid = List[AnyValue]()
    nest_mid.append(any_int(9))
    nest.insert_any(1, nest_mid)
    if nest.any_length() != 3:
        raise Error("split nested length")
    var split_left = nest.get_any(0)
    expect_any(any_child(split_left, 0), 125, 1, "", "split nested child 0")
    expect_any(any_child(split_left, 1), 120, 1, "", "split nested child 1")
    expect_value(nest, 1, 125, 9, "", "split nested inserted")
    expect_value(nest, 2, 125, 2, "", "split nested right")
    var nest_read = array_doc(3)
    nest_read.apply_update(nest.encode_update())
    if nest_read.any_length() != 3:
        raise Error("split nested decode length")
    var split_back = nest_read.get_any(0)
    expect_any(any_child(split_back, 0), 125, 1, "", "split decode child 0")
    expect_any(any_child(split_back, 1), 120, 1, "", "split decode child 1")
    expect_value(nest_read, 1, 125, 9, "", "split decode inserted")
    expect_value(nest_read, 2, 125, 2, "", "split decode right")

    var obj = map_doc(1)
    var obj_keys = List[String]()
    obj_keys.append("a")
    obj_keys.append("b")
    var obj_values = List[AnyValue]()
    obj_values.append(any_int(1))
    obj_values.append(any_null())
    obj.map_set("k", any_object(obj_keys, obj_values))
    var obj_hex = "010101002801036d6170016b01760201617d0101627e00"
    expect_bytes(obj.encode_update(), obj_hex, "any object")
    var obj_got = obj.map_get("k")
    expect_any(obj_got, 118, 2, "01617d0101627e", "object value")
    if any_key(obj_got, 0) != "a" or any_key(obj_got, 1) != "b":
        raise Error("object keys")
    expect_any(any_child(obj_got, 0), 125, 1, "", "object child 0")
    expect_any(any_child(obj_got, 1), 126, 0, "", "object child 1")
    var obj_read = map_doc(3)
    obj_read.apply_update(from_hex(obj_hex))
    expect_bytes(obj_read.encode_update(), obj_hex, "any object decode")
    var obj_back = obj_read.map_get("k")
    expect_any(obj_back, 118, 2, "01617d0101627e", "object decode")
    if any_key(obj_back, 0) != "a" or any_key(obj_back, 1) != "b":
        raise Error("object decode keys")
    expect_any(any_child(obj_back, 0), 125, 1, "", "object decode child 0")
    expect_any(any_child(obj_back, 1), 126, 0, "", "object decode child 1")

    var left_any = array_doc(1)
    var left_one = List[AnyValue]()
    left_one.append(any_int(1))
    left_any.insert_any(0, left_one)
    var right_any = array_doc(2)
    var right_one = List[AnyValue]()
    right_one.append(any_int(2))
    right_any.insert_any(0, right_one)
    var left_any_bytes = left_any.encode_update()
    var right_any_bytes = right_any.encode_update()
    expect_bytes(left_any_bytes, "010101000801056172726179017d0100", "concurrent any 1")
    expect_bytes(right_any_bytes, "010102000801056172726179017d0200", "concurrent any 2")
    var any_forward = array_doc(9)
    any_forward.apply_update(left_any_bytes)
    any_forward.apply_update(right_any_bytes)
    var any_backward = array_doc(9)
    any_backward.apply_update(right_any_bytes)
    any_backward.apply_update(left_any_bytes)
    var concurrent_hex = "020102000801056172726179017d020101000801056172726179017d0100"
    expect(any_forward, "", concurrent_hex, "any concurrent forward")
    expect(any_backward, "", concurrent_hex, "any concurrent backward")
    if any_forward.any_length() != 2 or any_backward.any_length() != 2:
        raise Error("concurrent any length")
    expect_value(any_forward, 0, 125, 1, "", "concurrent 1")
    expect_value(any_forward, 1, 125, 2, "", "concurrent 2")
    expect_value(any_backward, 0, 125, 1, "", "concurrent back 1")
    expect_value(any_backward, 1, 125, 2, "", "concurrent back 2")
    any_forward.apply_update(left_any_bytes)
    any_forward.apply_update(right_any_bytes)
    expect(any_forward, "", concurrent_hex, "any second apply")
    expect_value(any_forward, 0, 125, 1, "", "second apply 1")
    expect_value(any_forward, 1, 125, 2, "", "second apply 2")

    var diff_any = array_doc(1)
    var diff_values = List[AnyValue]()
    diff_values.append(any_int(1))
    diff_values.append(any_int(2))
    diff_values.append(any_int(3))
    diff_any.insert_any(0, diff_values)
    expect(diff_any, "", three_hex, "diff any base")
    var any_clock = from_hex("010101")
    expect_bytes(diff_any.encode_diff(any_clock), "01010101880100027d027d0300", "any diff")
    var diff_have = array_doc(1)
    var have_one = List[AnyValue]()
    have_one.append(any_int(1))
    diff_have.insert_any(0, have_one)
    diff_have.apply_update(diff_any.encode_diff(any_clock))
    expect(diff_have, "", three_hex, "any diff applied")
    if diff_have.any_length() != 3:
        raise Error("diff applied length")
    expect_value(diff_have, 0, 125, 1, "", "diff applied 1")
    expect_value(diff_have, 1, 125, 2, "", "diff applied 2")
    expect_value(diff_have, 2, 125, 3, "", "diff applied 3")

    var sole = array_doc(1)
    var delete_one = List[AnyValue]()
    delete_one.append(any_int(1))
    sole.insert_any(0, delete_one)
    var before_any_delete = sole.encode_state_vector()
    expect_vector(before_any_delete, "010101", "any one vector")
    sole.delete(0, 1)
    if sole.any_length() != 0 or sole.to_string() != "":
        raise Error("deleted only value")
    if not bytes_equal(sole.encode_state_vector(), before_any_delete):
        raise Error("any delete changed vector")
    expect_bytes(sole.encode_diff(before_any_delete), "000101010001", "any delete diff")

    var integrated = from_hex(merged_one_two)
    expect_bytes(
        merge_updates(pack2(only_one, integrated)),
        "010201000801056172726179017d01880100017d0200",
        "merge any stays two structs",
    )


def check_cases_3() raises:
    var map_missing = map_doc(1)
    try:
        _ = map_missing.map_get("a")
    except e:
        if String(e) != "missing key":
            raise Error("missing key message " + String(e))
    else:
        raise Error("missing key accepted")
    map_missing.map_delete("gone")
    expect_bytes(map_missing.encode_update(), "0000", "map delete missing")
    try:
        map_missing.insert(0, "z")
    except:
        pass
    else:
        raise Error("string insert on map")
    try:
        var map_values = List[AnyValue]()
        map_values.append(any_int(1))
        map_missing.insert_any(0, map_values)
    except:
        pass
    else:
        raise Error("any insert on map")
    try:
        map_missing.delete(0, 1)
    except:
        pass
    else:
        raise Error("index delete on map")
    expect_bytes(map_missing.encode_update(), "0000", "rejected map edits")
    var text_root = Doc(1)
    try:
        text_root.map_set("a", any_int(1))
    except:
        pass
    else:
        raise Error("map set on text")
    expect(text_root, "", "0000", "map set rejected")

    var map_one = map_doc(1)
    map_one.map_set("a", any_int(1))
    if map_one.state(1) != 1 or map_one.any_length() != 0 or map_one.visible_length() != 0:
        raise Error("map one state")
    if map_one.to_string() != "":
        raise Error("map one text")
    expect_any(map_one.map_get("a"), 125, 1, "", "map a is 1")
    expect_bytes(map_one.encode_update(), "010101002801036d61700161017d0100", "map set a")
    map_one.map_set("b", any_string("x"))
    expect_any(map_one.map_get("a"), 125, 1, "", "map a stays 1")
    expect_any(map_one.map_get("b"), 119, 0, "x", "map b is x")
    expect_bytes(
        map_one.encode_update(),
        "010201002801036d61700161017d012801036d617001620177017800",
        "map set b",
    )

    var map_overwrite = map_doc(1)
    map_overwrite.map_set("a", any_int(1))
    map_overwrite.map_set("a", any_int(2))
    if map_overwrite.state(1) != 2:
        raise Error("map overwrite clock")
    expect_any(map_overwrite.map_get("a"), 125, 2, "", "map overwrite is 2")
    expect_bytes(
        map_overwrite.encode_update(),
        "010201002101036d6170016101a80100017d020101010001",
        "map overwrite",
    )

    var map_deleted = map_doc(1)
    map_deleted.map_set("a", any_bool(True))
    expect_any(map_deleted.map_get("a"), 120, 1, "", "map true")
    map_deleted.map_delete("a")
    if map_deleted.map_has("a"):
        raise Error("map deleted has")
    try:
        _ = map_deleted.map_get("a")
    except e:
        if String(e) != "missing key":
            raise Error("deleted key message " + String(e))
    else:
        raise Error("deleted key accepted")
    expect_bytes(map_deleted.encode_update(), "010101002101036d61700161010101010001", "map delete")

    var map_null = map_doc(1)
    map_null.map_set("a", any_null())
    expect_any(map_null.map_get("a"), 126, 0, "", "map null")
    expect_bytes(map_null.encode_update(), "010101002801036d61700161017e00", "map null bytes")

    var map_empty_key = map_doc(1)
    map_empty_key.map_set("", any_int(5))
    expect_any(map_empty_key.map_get(""), 125, 5, "", "map empty key")
    expect_bytes(map_empty_key.encode_update(), "010101002801036d617000017d0500", "map empty key bytes")

    var map_client_one = map_doc(1)
    map_client_one.map_set("a", any_int(1))
    var map_client_two = map_doc(2)
    map_client_two.map_set("a", any_int(2))
    var map_one_bytes = map_client_one.encode_update()
    var map_two_bytes = map_client_two.encode_update()
    expect_bytes(map_one_bytes, "010101002801036d61700161017d0100", "map client 1")
    expect_bytes(map_two_bytes, "010102002801036d61700161017d0200", "map client 2")
    var map_forward = map_doc(9)
    map_forward.apply_update(map_one_bytes)
    map_forward.apply_update(map_two_bytes)
    var map_backward = map_doc(9)
    map_backward.apply_update(map_two_bytes)
    map_backward.apply_update(map_one_bytes)
    var concurrent_map = "020102002801036d61700161017d020101002101036d61700161010101010001"
    expect_bytes(map_forward.encode_update(), concurrent_map, "map concurrent forward")
    expect_bytes(map_backward.encode_update(), concurrent_map, "map concurrent backward")
    expect_any(map_forward.map_get("a"), 125, 2, "", "map concurrent value")
    expect_any(map_backward.map_get("a"), 125, 2, "", "map concurrent back value")
    map_forward.apply_update(map_one_bytes)
    map_backward.apply_update(map_two_bytes)
    expect_bytes(map_forward.encode_update(), concurrent_map, "map second apply forward")
    expect_bytes(map_backward.encode_update(), concurrent_map, "map second apply backward")
    expect_bytes(
        merge_updates(pack2(map_one_bytes, map_two_bytes)),
        "020102002801036d61700161017d020101002801036d61700161017d0100",
        "merge map stays two structs",
    )

    var map_key_a = map_doc(1)
    map_key_a.map_set("a", any_int(1))
    var map_key_b = map_doc(2)
    map_key_b.map_set("b", any_bool(False))
    var map_keys = map_doc(9)
    map_keys.apply_update(map_key_a.encode_update())
    map_keys.apply_update(map_key_b.encode_update())
    expect_bytes(
        map_keys.encode_update(),
        "020102002801036d6170016201790101002801036d61700161017d0100",
        "map two keys",
    )
    expect_any(map_keys.map_get("a"), 125, 1, "", "map two keys a")
    expect_any(map_keys.map_get("b"), 121, 0, "", "map two keys b")

    var map_diff = map_doc(1)
    map_diff.map_set("a", any_int(1))
    map_diff.map_set("a", any_int(9))
    var map_clock = from_hex("010101")
    expect_bytes(map_diff.encode_diff(map_clock), "01010101a80100017d090101010001", "map diff")
    expect_bytes(
        map_diff.encode_update(),
        "010201002101036d6170016101a80100017d090101010001",
        "map diff full",
    )
    var map_have = map_doc(1)
    map_have.map_set("a", any_int(1))
    map_have.apply_update(map_diff.encode_diff(map_clock))
    expect_any(map_have.map_get("a"), 125, 9, "", "map diff applied")
    expect_bytes(
        map_have.encode_update(),
        "010201002101036d6170016101a80100017d090101010001",
        "map diff applied bytes",
    )

    var binary_map = map_doc(1)
    binary_map.map_set_bytes("a", from_hex("0102ff"))
    if binary_map.any_length() != 0 or not binary_map.map_has("a"):
        raise Error("binary map length")
    expect_bytes(binary_map.map_get_bytes("a"), "0102ff", "binary map bytes")
    try:
        _ = binary_map.map_get("a")
    except e:
        if String(e) != "binary value":
            raise Error("binary map get message " + String(e))
    else:
        raise Error("binary map get accepted")
    var binary_map_hex = "010101002301036d61700161030102ff00"
    expect_bytes(binary_map.encode_update(), binary_map_hex, "binary map")
    var binary_map_read = map_doc(4)
    binary_map_read.apply_update(from_hex(binary_map_hex))
    expect_bytes(binary_map_read.map_get_bytes("a"), "0102ff", "binary map decode")
    expect_bytes(binary_map_read.encode_update(), binary_map_hex, "binary map decode bytes")

    var binary_empty = map_doc(1)
    var no_bytes = List[UInt8]()
    binary_empty.map_set_bytes("a", no_bytes)
    if len(binary_empty.map_get_bytes("a")) != 0 or not binary_empty.map_has("a"):
        raise Error("empty binary map")
    expect_bytes(binary_empty.encode_update(), "010101002301036d617001610000", "empty binary map")

    var binary_overwrite = map_doc(1)
    binary_overwrite.map_set_bytes("a", from_hex("01"))
    binary_overwrite.map_set_bytes("a", from_hex("0909"))
    expect_bytes(binary_overwrite.map_get_bytes("a"), "0909", "binary overwrite bytes")
    expect_bytes(
        binary_overwrite.encode_update(),
        "010201002101036d6170016101a301000209090101010001",
        "binary overwrite",
    )

    var binary_deleted = map_doc(1)
    binary_deleted.map_set_bytes("a", from_hex("07"))
    if not binary_deleted.map_has("a"):
        raise Error("binary before delete")
    binary_deleted.map_delete("a")
    if binary_deleted.map_has("a"):
        raise Error("binary deleted has")
    expect_bytes(
        binary_deleted.encode_update(),
        "010101002101036d61700161010101010001",
        "binary delete",
    )

    var primitive_key = map_doc(1)
    primitive_key.map_set("a", any_int(1))
    try:
        _ = primitive_key.map_get_bytes("a")
    except e:
        if String(e) != "not binary":
            raise Error("primitive bytes message " + String(e))
    else:
        raise Error("primitive bytes accepted")

    var binary_array = array_doc(1)
    binary_array.insert_bytes(0, from_hex("0405"))
    if binary_array.any_length() != 1 or binary_array.visible_length() != 0:
        raise Error("binary array length")
    expect_bytes(binary_array.get_bytes(0), "0405", "binary array bytes")
    try:
        _ = binary_array.get_any(0)
    except e:
        if String(e) != "binary value":
            raise Error("binary array get message " + String(e))
    else:
        raise Error("binary array get accepted")
    var binary_array_hex = "01010100030105617272617902040500"
    expect_bytes(binary_array.encode_update(), binary_array_hex, "binary array")
    var binary_array_read = array_doc(4)
    binary_array_read.apply_update(from_hex(binary_array_hex))
    if binary_array_read.any_length() != 1:
        raise Error("binary array decode length")
    expect_bytes(binary_array_read.get_bytes(0), "0405", "binary array decode")
    expect_bytes(binary_array_read.encode_update(), binary_array_hex, "binary array decode bytes")

    var mixed_bin = array_doc(1)
    var mixed_one = List[AnyValue]()
    mixed_one.append(any_int(1))
    mixed_bin.insert_any(0, mixed_one)
    mixed_bin.insert_bytes(1, from_hex("0405"))
    var mixed_letter = List[AnyValue]()
    mixed_letter.append(any_string("a"))
    mixed_bin.insert_any(2, mixed_letter)
    if mixed_bin.any_length() != 3:
        raise Error("mixed binary length")
    expect_value(mixed_bin, 0, 125, 1, "", "mixed binary 1")
    expect_bytes(mixed_bin.get_bytes(1), "0405", "mixed binary bytes")
    expect_value(mixed_bin, 2, 119, 0, "a", "mixed binary a")
    try:
        _ = mixed_bin.get_any(1)
    except e:
        if String(e) != "binary value":
            raise Error("mixed binary get message " + String(e))
    else:
        raise Error("mixed binary get accepted")
    try:
        _ = mixed_bin.get_bytes(0)
    except e:
        if String(e) != "not binary":
            raise Error("mixed not binary message " + String(e))
    else:
        raise Error("mixed not binary accepted")
    var mixed_bin_hex = "010301000801056172726179017d018301000204058801010177016100"
    expect(mixed_bin, "", mixed_bin_hex, "mixed binary")
    var mixed_bin_read = array_doc(4)
    mixed_bin_read.apply_update(from_hex(mixed_bin_hex))
    if mixed_bin_read.any_length() != 3:
        raise Error("mixed binary decode length")
    expect_value(mixed_bin_read, 0, 125, 1, "", "mixed binary decode 1")
    expect_bytes(mixed_bin_read.get_bytes(1), "0405", "mixed binary decode bytes")
    expect_value(mixed_bin_read, 2, 119, 0, "a", "mixed binary decode a")
    mixed_bin.delete(1, 1)
    var mixed_deleted_hex = "010301000801056172726179017d0181010001880101017701610101010101"
    expect(mixed_bin, "", mixed_deleted_hex, "mixed binary delete")
    if mixed_bin.any_length() != 2:
        raise Error("mixed binary deleted length")
    expect_value(mixed_bin, 0, 125, 1, "", "mixed binary kept 1")
    expect_value(mixed_bin, 1, 119, 0, "a", "mixed binary kept a")

    var two_bins = array_doc(1)
    two_bins.insert_bytes(0, from_hex("01"))
    two_bins.insert_bytes(1, from_hex("02"))
    if two_bins.any_length() != 2:
        raise Error("two binary length")
    expect_bytes(two_bins.get_bytes(0), "01", "two binary first")
    expect_bytes(two_bins.get_bytes(1), "02", "two binary second")
    expect_bytes(
        two_bins.encode_update(),
        "0102010003010561727261790101830100010200",
        "two binary structs",
    )

    var bin_client_one = map_doc(1)
    bin_client_one.map_set_bytes("a", from_hex("01"))
    var bin_client_two = map_doc(2)
    bin_client_two.map_set_bytes("a", from_hex("02"))
    var bin_one_bytes = bin_client_one.encode_update()
    var bin_two_bytes = bin_client_two.encode_update()
    expect_bytes(bin_one_bytes, "010101002301036d61700161010100", "binary client 1")
    expect_bytes(bin_two_bytes, "010102002301036d61700161010200", "binary client 2")
    var bin_forward = map_doc(9)
    bin_forward.apply_update(bin_one_bytes)
    bin_forward.apply_update(bin_two_bytes)
    var bin_backward = map_doc(9)
    bin_backward.apply_update(bin_two_bytes)
    bin_backward.apply_update(bin_one_bytes)
    var concurrent_bin = "020102002301036d6170016101020101002101036d61700161010101010001"
    expect_bytes(bin_forward.encode_update(), concurrent_bin, "binary concurrent forward")
    expect_bytes(bin_backward.encode_update(), concurrent_bin, "binary concurrent backward")
    expect_bytes(bin_forward.map_get_bytes("a"), "02", "binary concurrent value")
    expect_bytes(bin_backward.map_get_bytes("a"), "02", "binary concurrent back value")
    expect_bytes(
        merge_updates(pack2(bin_one_bytes, bin_two_bytes)),
        "020102002301036d6170016101020101002301036d61700161010100",
        "merge binary stays two structs",
    )


def check_cases_4() raises:
    var text_bytes = Doc(1)
    try:
        text_bytes.insert_bytes(0, from_hex("01"))
    except:
        pass
    else:
        raise Error("bytes insert on text")
    try:
        _ = text_bytes.get_bytes(0)
    except:
        pass
    else:
        raise Error("bytes get on text")
    try:
        text_bytes.map_set_bytes("a", from_hex("01"))
    except:
        pass
    else:
        raise Error("bytes set on text")
    try:
        _ = text_bytes.map_get_bytes("a")
    except:
        pass
    else:
        raise Error("bytes map get on text")
    var map_bytes_root = map_doc(1)
    try:
        map_bytes_root.insert_bytes(0, from_hex("01"))
    except:
        pass
    else:
        raise Error("bytes insert on map")
    try:
        _ = map_bytes_root.get_bytes(0)
    except:
        pass
    else:
        raise Error("bytes get on map")
    var array_bytes_root = array_doc(1)
    try:
        array_bytes_root.map_set_bytes("a", from_hex("01"))
    except:
        pass
    else:
        raise Error("bytes set on array")

    var nested_map = array_doc(1)
    if nested_map.insert_type(0, "map") != 0:
        raise Error("insert type clock")
    if nested_map.any_length() != 1 or nested_map.state(1) != 1:
        raise Error("insert type length")
    expect_bytes(nested_map.encode_update(), "0101010007010561727261790100", "insert type map")
    try:
        _ = nested_map.get_any(0)
    except e:
        if String(e) != "nested type":
            raise Error("nested get message " + String(e))
    else:
        raise Error("nested get accepted")
    var deleted_nested_map = array_doc(1)
    _ = deleted_nested_map.insert_type(0, "map")
    deleted_nested_map.delete(0, 1)
    expect_bytes(deleted_nested_map.encode_update(), "010101000101056172726179010101010001", "delete nested map")
    nested_map.nested_map_set(1, 0, "k", any_int(1))
    expect_bytes(
        nested_map.encode_update(),
        "0102010007010561727261790128000100016b017d0100",
        "nested map set",
    )
    expect_any(nested_map.nested_map_get(1, 0, "k"), 125, 1, "", "nested map get 1")
    if nested_map.state(1) != 2 or not nested_map.nested_map_has(1, 0, "k"):
        raise Error("nested map state")
    nested_map.nested_map_set(1, 0, "k", any_int(2))
    expect_bytes(
        nested_map.encode_update(),
        "0103010007010561727261790121000100016b01a80101017d020101010101",
        "nested map overwrite",
    )
    expect_any(nested_map.nested_map_get(1, 0, "k"), 125, 2, "", "nested map get 2")
    if nested_map.state(1) != 3:
        raise Error("nested map overwrite state")

    var nested_array = map_doc(1)
    if nested_array.map_set_type("k", "array") != 0:
        raise Error("map set type clock")
    if not nested_array.map_has("k"):
        raise Error("map has nested array")
    try:
        _ = nested_array.map_get("k")
    except e:
        if String(e) != "nested type":
            raise Error("map get type message " + String(e))
    else:
        raise Error("map get type accepted")
    var deleted_nested_array = map_doc(1)
    _ = deleted_nested_array.map_set_type("k", "array")
    deleted_nested_array.map_delete("k")
    expect_bytes(deleted_nested_array.encode_update(), "010101002101036d6170016b010101010001", "delete nested array")
    var nested_letter = List[AnyValue]()
    nested_letter.append(any_string("a"))
    nested_array.nested_insert_any(1, 0, 0, nested_letter)
    expect_bytes(
        nested_array.encode_update(),
        "010201002701036d6170016b00080001000177016100",
        "nested array insert",
    )
    expect_any(nested_array.nested_get_any(1, 0, 0), 119, 0, "a", "nested array get")
    if nested_array.nested_any_length(1, 0) != 1:
        raise Error("nested array length")

    var nested_text = array_doc(1)
    if nested_text.insert_type(0, "text") != 0:
        raise Error("insert text type clock")
    nested_text.nested_insert(1, 0, 0, "hi")
    expect_bytes(
        nested_text.encode_update(),
        "010201000701056172726179020400010002686900",
        "nested text insert",
    )
    if nested_text.nested_to_string(1, 0) != "hi":
        raise Error("nested text")
    if nested_text.to_string() != "":
        raise Error("root text not empty")

    var child_update = from_hex("0101010028000200016b017d0700")
    var parent_update = from_hex("0101020007010561727261790100")
    var combined = "0201020007010561727261790101010028000200016b017d0700"
    var child_first = array_doc(4)
    child_first.apply_update(child_update)
    if child_first.any_length() != 0 or child_first.state(1) != 0:
        raise Error("pending child visible")
    expect_bytes(child_first.encode_update(), "0101010028000200016b017d0700", "pending child")
    child_first.apply_update(parent_update)
    expect_bytes(child_first.encode_update(), combined, "child then parent")
    expect_any(child_first.nested_map_get(2, 0, "k"), 125, 7, "", "child then parent get")
    var parent_first = array_doc(5)
    parent_first.apply_update(parent_update.copy())
    parent_first.apply_update(child_update.copy())
    expect_bytes(parent_first.encode_update(), combined, "parent then child")
    expect_any(parent_first.nested_map_get(2, 0, "k"), 125, 7, "", "parent then child get")
    try:
        parent_first.apply_update(from_hex("0101010007010561727261790700"))
    except e:
        if String(e) != "xml types are not implemented":
            raise Error("xml type message " + String(e))
    else:
        raise Error("xml type accepted")
    try:
        parent_first.apply_update(from_hex("0101010007010561727261790700"))
    except e:
        if String(e) != "xml types are not implemented":
            raise Error("xml hook message " + String(e))
    else:
        raise Error("xml hook accepted")
    var text_type = Doc(1)
    try:
        _ = text_type.insert_type(0, "map")
    except:
        pass
    else:
        raise Error("type insert on text")
    try:
        _ = nested_map.map_set_type("k", "array")
    except:
        pass
    else:
        raise Error("type set on array")
    try:
        nested_text.nested_map_set(1, 0, "k", any_int(1))
    except e:
        if String(e) != "nested type":
            raise Error("wrong nested type message " + String(e))
    else:
        raise Error("wrong nested type accepted")

    var embed = Doc(1)
    embed.insert_embed(0, "{\"a\":1}")
    var embed_hex = "0101010005010474657874077b2261223a317d00"
    expect(embed, "", embed_hex, "embed a")
    if embed.visible_length() != 1 or embed.to_string() != "":
        raise Error("embed length")
    if embed.embed_json(0) != "{\"a\":1}":
        raise Error("embed json")
    if embed.state(1) != 1:
        raise Error("embed clock")
    try:
        embed.insert_embed(2, "{\"b\":2}")
    except:
        pass
    else:
        raise Error("embed past end")
    expect(embed, "", embed_hex, "embed past end unchanged")
    var embed_read = Doc(4)
    embed_read.apply_update(from_hex(embed_hex))
    embed_read.apply_update(from_hex(embed_hex))
    expect(embed_read, "", embed_hex, "embed decode")
    if embed_read.visible_length() != 1 or embed_read.embed_json(0) != "{\"a\":1}":
        raise Error("embed decode value")

    var around = Doc(1)
    around.insert(0, "a")
    around.insert_embed(1, "{\"href\":\"u\"}")
    around.insert(2, "b")
    var around_hex = "010301000401047465787401618501000c7b2268726566223a2275227d840101016200"
    expect(around, "ab", around_hex, "embed between")
    if around.visible_length() != 3:
        raise Error("embed between length")
    if around.embed_json(1) != "{\"href\":\"u\"}":
        raise Error("embed href")
    var around_read = Doc(4)
    around_read.apply_update(from_hex(around_hex))
    expect(around_read, "ab", around_hex, "embed between decode")
    if around_read.visible_length() != 3 or around_read.embed_json(1) != "{\"href\":\"u\"}":
        raise Error("embed between decode value")

    var gone = Doc(1)
    gone.insert_embed(0, "{\"a\":1}")
    gone.delete(0, 1)
    var gone_hex = "0101010001010474657874010101010001"
    expect(gone, "", gone_hex, "delete embed")
    if gone.visible_length() != 0 or gone.to_string() != "":
        raise Error("deleted embed length")
    var gone_read = Doc(4)
    gone_read.apply_update(from_hex(gone_hex))
    expect(gone_read, "", gone_hex, "delete embed decode")
    if gone_read.visible_length() != 0:
        raise Error("delete embed decode length")

    var two = Doc(1)
    two.insert_embed(0, "{\"a\":1}")
    two.insert_embed(1, "{\"b\":2}")
    var two_hex = "0102010005010474657874077b2261223a317d850100077b2262223a327d00"
    expect(two, "", two_hex, "two embeds")
    if two.visible_length() != 2 or two.to_string() != "":
        raise Error("two embed length")
    if two.embed_json(0) != "{\"a\":1}" or two.embed_json(1) != "{\"b\":2}":
        raise Error("two embed json")
    var two_read = Doc(4)
    two_read.apply_update(from_hex(two_hex))
    expect(two_read, "", two_hex, "two embeds decode")
    if two_read.embed_json(0) != "{\"a\":1}" or two_read.embed_json(1) != "{\"b\":2}":
        raise Error("two embeds decode json")
    if two_read.visible_length() != 2:
        raise Error("two embeds decode length")

    var split_embed = Doc(1)
    split_embed.insert(0, "hi")
    split_embed.insert_embed(1, "{\"z\":true}")
    var split_hex = "010301000401047465787401688401000169c5010001010a7b227a223a747275657d00"
    expect(split_embed, "hi", split_hex, "embed in hi")
    if split_embed.visible_length() != 3 or split_embed.to_string() != "hi":
        raise Error("embed in hi length")
    if split_embed.embed_json(1) != "{\"z\":true}":
        raise Error("embed z")
    if split_embed.state(1) != 3:
        raise Error("embed in hi clock")
    try:
        _ = split_embed.embed_json(0)
    except e:
        if String(e) != "not an embed":
            raise Error("embed text message " + String(e))
    else:
        raise Error("embed json on text")
    try:
        _ = split_embed.embed_json(2)
    except e:
        if String(e) != "not an embed":
            raise Error("embed text tail message " + String(e))
    else:
        raise Error("embed json on text tail")
    var split_read = Doc(4)
    split_read.apply_update(from_hex(split_hex))
    expect(split_read, "hi", split_hex, "embed in hi decode")
    if split_read.visible_length() != 3 or split_read.embed_json(1) != "{\"z\":true}":
        raise Error("embed in hi decode value")

    var embed_array = array_doc(1)
    try:
        embed_array.insert_embed(0, "{\"a\":1}")
    except:
        pass
    else:
        raise Error("embed insert on array")
    try:
        _ = embed_array.embed_json(0)
    except:
        pass
    else:
        raise Error("embed json on array")
    expect_bytes(embed_array.encode_update(), "0000", "embed array unchanged")
    var embed_map = map_doc(1)
    try:
        embed_map.insert_embed(0, "{\"a\":1}")
    except:
        pass
    else:
        raise Error("embed insert on map")
    try:
        _ = embed_map.embed_json(0)
    except:
        pass
    else:
        raise Error("embed json on map")
    expect_bytes(embed_map.encode_update(), "0000", "embed map unchanged")

    var bold_hi = Doc(1)
    bold_hi.insert_with_mark(0, "hi", "bold", "true")
    var bold_hi_hex = "010301000601047465787404626f6c64047472756584010002686986010204626f6c64046e756c6c00"
    expect(bold_hi, "hi", bold_hi_hex, "mark hi")
    if bold_hi.visible_length() != 2:
        raise Error("mark hi length")
    if bold_hi.format_json(0, "bold") != "true" or bold_hi.format_json(1, "bold") != "true":
        raise Error("mark hi format")
    var bold_hi_read = Doc(4)
    bold_hi_read.apply_update(from_hex(bold_hi_hex))
    bold_hi_read.apply_update(from_hex(bold_hi_hex))
    expect(bold_hi_read, "hi", bold_hi_hex, "mark hi decode")
    if bold_hi_read.visible_length() != 2:
        raise Error("mark hi decode length")
    if bold_hi_read.format_json(0, "bold") != "true" or bold_hi_read.format_json(1, "bold") != "true":
        raise Error("mark hi decode format")
    bold_hi.insert_with_mark(2, "x", "bold", "true")
    expect(
        bold_hi, "hix",
        "010401000601047465787404626f6c64047472756584010002686986010204626f6c64046e756c6cc401020103017800",
        "insert into marked text",
    )



def check_cases_5() raises:
    var whole = Doc(1)
    whole.insert(0, "hi")
    whole.format_range(0, 0, "bold", "true")
    expect(whole, "hi", "010101000401047465787402686900", "format length zero")
    try:
        whole.format_range(3, 1, "bold", "true")
    except e:
        if String(e) != "delete past end":
            raise Error("format past end " + String(e))
    else:
        raise Error("format past end accepted")
    expect(whole, "hi", "010101000401047465787402686900", "format past end unchanged")
    whole.format_range(0, 2, "bold", "true")
    var whole_hex = "010301000401047465787402686946010004626f6c64047472756586010104626f6c64046e756c6c00"
    expect(whole, "hi", whole_hex, "format hi")
    if whole.format_json(0, "bold") != "true" or whole.format_json(1, "bold") != "true":
        raise Error("format hi json")

    var plain_null = Doc(1)
    plain_null.insert(0, "hi")
    plain_null.format_range(0, 2, "bold", "null")
    expect(plain_null, "hi", "010101000401047465787402686900", "clear unmarked")
    expect_event(to_delta(plain_null), "[{\"insert\":\"hi\"}]", "clear unmarked delta")

    var clear_mark = Doc(1)
    clear_mark.insert_with_mark(0, "hi", "bold", "true")
    clear_mark.format_range(0, 2, "bold", "null")
    var clear_mark_hex = "0103010001010474657874018401000268698101020101010200010301"
    expect(clear_mark, "hi", clear_mark_hex, "clear mark")
    expect_event(to_delta(clear_mark), "[{\"insert\":\"hi\"}]", "clear mark delta")
    try:
        _ = clear_mark.format_json(0, "bold")
    except e:
        if String(e) != "no format":
            raise Error("clear mark format " + String(e))
    else:
        raise Error("clear mark format accepted")
    var clear_mark_decoded = decode_update(clear_mark.encode_update())
    if len(clear_mark_decoded.deletes) != 2:
        raise Error("clear mark delete count")
    expect_decode_delete(clear_mark_decoded.deletes[0], 1, 0, 1, "clear mark delete open")
    expect_decode_delete(clear_mark_decoded.deletes[1], 1, 3, 1, "clear mark delete close")
    if len(clear_mark_decoded.structs) != 3:
        raise Error("clear mark struct count")
    expect_decode_struct(clear_mark_decoded.structs[0], 1, 0, 1, 1, "clear mark open ref")
    expect_decode_struct(clear_mark_decoded.structs[1], 1, 1, 2, 4, "clear mark text ref")
    expect_decode_struct(clear_mark_decoded.structs[2], 1, 3, 1, 1, "clear mark close ref")

    var second_key = Doc(1)
    second_key.insert_with_mark(0, "hi", "bold", "true")
    second_key.format_range(0, 2, "i", "true")
    var second_key_hex = "010501000601047465787404626f6c64047472756584010002686986010204626f6c64046e756c6c460100016904747275658601030169046e756c6c00"
    expect(second_key, "hi", second_key_hex, "second key")
    expect_event(
        to_delta(second_key),
        "[{\"insert\":\"hi\",\"attributes\":{\"i\":true,\"bold\":true}}]",
        "second key delta",
    )
    if second_key.format_json(0, "bold") != "true" or second_key.format_json(0, "i") != "true":
        raise Error("second key format")

    var second_false = Doc(1)
    second_false.insert(0, "hi")
    second_false.format_range(0, 2, "bold", "true")
    second_false.format_range(0, 2, "i", "false")
    var second_false_hex = "010501000401047465787402686946010004626f6c64047472756586010104626f6c64046e756c6c46010201690566616c73658601030169046e756c6c00"
    expect(second_false, "hi", second_false_hex, "second key false")
    expect_event(
        to_delta(second_false),
        "[{\"insert\":\"hi\",\"attributes\":{\"i\":false,\"bold\":true}}]",
        "second key false delta",
    )
    if second_false.format_json(0, "i") != "false":
        raise Error("second key false format")

    var change_one = Doc(1)
    change_one.insert_with_mark(0, "hi", "bold", "true")
    change_one.format_range(0, 2, "i", "true")
    change_one.format_range(0, 2, "bold", "false")
    var change_one_hex = "01070100010104746578740184010002686986010204626f6c64046e756c6c460100016904747275658601030169046e756c6c46010404626f6c640566616c7365c60102010304626f6c6404747275650101010001"
    expect(change_one, "hi", change_one_hex, "change one key")
    expect_event(
        to_delta(change_one),
        "[{\"insert\":\"hi\",\"attributes\":{\"bold\":false,\"i\":true}}]",
        "change one key delta",
    )
    if change_one.format_json(0, "bold") != "false" or change_one.format_json(0, "i") != "true":
        raise Error("change one key format")
    var change_one_decoded = decode_update(change_one.encode_update())
    if len(change_one_decoded.deletes) != 1:
        raise Error("change one key delete count")
    expect_decode_delete(change_one_decoded.deletes[0], 1, 0, 1, "change one key delete")
    expect_decode_struct(change_one_decoded.structs[0], 1, 0, 1, 1, "change one key open ref")

    var clear_one = Doc(1)
    clear_one.insert_with_mark(0, "hi", "bold", "true")
    clear_one.format_range(0, 2, "i", "true")
    clear_one.format_range(0, 2, "bold", "null")
    var clear_one_hex = "01050100010104746578740184010002686981010201460100016904747275658601030169046e756c6c01010200010301"
    expect(clear_one, "hi", clear_one_hex, "clear one key")
    expect_event(
        to_delta(clear_one),
        "[{\"insert\":\"hi\",\"attributes\":{\"i\":true}}]",
        "clear one key delta",
    )
    try:
        _ = clear_one.format_json(0, "bold")
    except e:
        if String(e) != "no format":
            raise Error("clear one key bold " + String(e))
    else:
        raise Error("clear one key bold accepted")
    if clear_one.format_json(0, "i") != "true":
        raise Error("clear one key italic")
    var clear_one_decoded = decode_update(clear_one.encode_update())
    if len(clear_one_decoded.deletes) != 2:
        raise Error("clear one key delete count")
    expect_decode_delete(clear_one_decoded.deletes[0], 1, 0, 1, "clear one key delete open")
    expect_decode_delete(clear_one_decoded.deletes[1], 1, 3, 1, "clear one key delete close")
    expect_decode_struct(clear_one_decoded.structs[0], 1, 0, 1, 1, "clear one key open ref")

    var partial_tail = Doc(1)
    partial_tail.insert(0, "ab")
    partial_tail.format_range(0, 2, "bold", "true")
    partial_tail.format_range(1, 1, "bold", "false")
    var partial_tail_hex = "01060100040104746578740161840100016246010004626f6c64047472756586010104626f6c64046e756c6cc60100010104626f6c640566616c7365c60101010304626f6c64047472756500"
    expect(partial_tail, "ab", partial_tail_hex, "partial bold tail")
    expect_event(
        to_delta(partial_tail),
        "[{\"insert\":\"a\",\"attributes\":{\"bold\":true}},{\"insert\":\"b\",\"attributes\":{\"bold\":false}}]",
        "partial bold tail delta",
    )
    if partial_tail.format_json(0, "bold") != "true" or partial_tail.format_json(1, "bold") != "false":
        raise Error("partial bold tail format")
    var partial_tail_decoded = decode_update(partial_tail.encode_update())
    if len(partial_tail_decoded.deletes) != 0:
        raise Error("partial bold tail delete")

    var partial_head = Doc(1)
    partial_head.insert(0, "ab")
    partial_head.format_range(0, 2, "bold", "true")
    partial_head.format_range(0, 1, "bold", "false")
    var partial_head_hex = "0106010004010474657874016184010001624101000186010104626f6c64046e756c6c46010204626f6c640566616c7365c60100010104626f6c6404747275650101010201"
    expect(partial_head, "ab", partial_head_hex, "partial bold head")
    expect_event(
        to_delta(partial_head),
        "[{\"insert\":\"a\",\"attributes\":{\"bold\":false}},{\"insert\":\"b\",\"attributes\":{\"bold\":true}}]",
        "partial bold head delta",
    )
    if partial_head.format_json(0, "bold") != "false" or partial_head.format_json(1, "bold") != "true":
        raise Error("partial bold head format")
    var partial_head_decoded = decode_update(partial_head.encode_update())
    if len(partial_head_decoded.deletes) != 1:
        raise Error("partial bold head delete count")
    expect_decode_delete(partial_head_decoded.deletes[0], 1, 2, 1, "partial bold head delete")

    var partial_key = Doc(1)
    partial_key.insert(0, "ab")
    partial_key.format_range(0, 2, "bold", "true")
    partial_key.format_range(1, 1, "i", "true")
    var partial_key_hex = "01060100040104746578740161840100016246010004626f6c64047472756586010104626f6c64046e756c6cc601000101016904747275658601030169046e756c6c00"
    expect(partial_key, "ab", partial_key_hex, "partial italic key")
    expect_event(
        to_delta(partial_key),
        "[{\"insert\":\"a\",\"attributes\":{\"bold\":true}},{\"insert\":\"b\",\"attributes\":{\"bold\":true,\"i\":true}}]",
        "partial italic key delta",
    )
    if partial_key.format_json(0, "bold") != "true":
        raise Error("partial italic key bold")
    try:
        _ = partial_key.format_json(0, "i")
    except e:
        if String(e) != "no format":
            raise Error("partial italic key plain " + String(e))
    else:
        raise Error("partial italic key plain accepted")
    if partial_key.format_json(1, "bold") != "true" or partial_key.format_json(1, "i") != "true":
        raise Error("partial italic key format")
    var partial_key_decoded = decode_update(partial_key.encode_update())
    if len(partial_key_decoded.deletes) != 0:
        raise Error("partial italic key delete")

    var partial_null_mid = Doc(1)
    partial_null_mid.insert(0, "abcd")
    partial_null_mid.format_range(0, 4, "bold", "true")
    partial_null_mid.format_range(1, 2, "bold", "null")
    var partial_null_mid_hex = "01070100040104746578740161840100026263840102016446010004626f6c64047472756586010304626f6c64046e756c6cc60100010104626f6c64046e756c6cc60102010304626f6c64047472756500"
    expect(partial_null_mid, "abcd", partial_null_mid_hex, "partial null interior")
    expect_event(
        to_delta(partial_null_mid),
        "[{\"insert\":\"a\",\"attributes\":{\"bold\":true}},{\"insert\":\"bc\"},{\"insert\":\"d\",\"attributes\":{\"bold\":true}}]",
        "partial null interior delta",
    )
    if partial_null_mid.format_json(0, "bold") != "true":
        raise Error("partial null interior head")
    try:
        _ = partial_null_mid.format_json(1, "bold")
    except e:
        if String(e) != "no format":
            raise Error("partial null interior clear " + String(e))
    else:
        raise Error("partial null interior clear accepted")
    if partial_null_mid.format_json(3, "bold") != "true":
        raise Error("partial null interior tail")
    var partial_null_mid_decoded = decode_update(partial_null_mid.encode_update())
    if len(partial_null_mid_decoded.deletes) != 0:
        raise Error("partial null interior delete")

    var partial_null_tail = Doc(1)
    partial_null_tail.insert(0, "ab")
    partial_null_tail.format_range(0, 2, "bold", "true")
    partial_null_tail.format_range(1, 1, "bold", "null")
    var partial_null_tail_hex = "01050100040104746578740161840100016246010004626f6c64047472756581010101c60100010104626f6c64046e756c6c0101010301"
    expect(partial_null_tail, "ab", partial_null_tail_hex, "partial null tail")
    expect_event(
        to_delta(partial_null_tail),
        "[{\"insert\":\"a\",\"attributes\":{\"bold\":true}},{\"insert\":\"b\"}]",
        "partial null tail delta",
    )
    if partial_null_tail.format_json(0, "bold") != "true":
        raise Error("partial null tail head")
    try:
        _ = partial_null_tail.format_json(1, "bold")
    except e:
        if String(e) != "no format":
            raise Error("partial null tail clear " + String(e))
    else:
        raise Error("partial null tail clear accepted")
    var partial_null_tail_decoded = decode_update(partial_null_tail.encode_update())
    if len(partial_null_tail_decoded.deletes) != 1:
        raise Error("partial null tail delete count")
    expect_decode_delete(partial_null_tail_decoded.deletes[0], 1, 3, 1, "partial null tail delete")

    var partial_null_head = Doc(1)
    partial_null_head.insert(0, "ab")
    partial_null_head.format_range(0, 2, "bold", "true")
    partial_null_head.format_range(0, 1, "bold", "null")
    var partial_null_head_hex = "0105010004010474657874016184010001624101000186010104626f6c64046e756c6cc60100010104626f6c6404747275650101010201"
    expect(partial_null_head, "ab", partial_null_head_hex, "partial null head")
    expect_event(
        to_delta(partial_null_head),
        "[{\"insert\":\"a\"},{\"insert\":\"b\",\"attributes\":{\"bold\":true}}]",
        "partial null head delta",
    )
    try:
        _ = partial_null_head.format_json(0, "bold")
    except e:
        if String(e) != "no format":
            raise Error("partial null head clear " + String(e))
    else:
        raise Error("partial null head clear accepted")
    if partial_null_head.format_json(1, "bold") != "true":
        raise Error("partial null head tail")
    var partial_null_head_decoded = decode_update(partial_null_head.encode_update())
    if len(partial_null_head_decoded.deletes) != 1:
        raise Error("partial null head delete count")
    expect_decode_delete(partial_null_head_decoded.deletes[0], 1, 2, 1, "partial null head delete")

    var same_mark = Doc(1)
    same_mark.insert_with_mark(0, "hi", "bold", "true")
    same_mark.format_range(0, 2, "bold", "true")
    expect(
        same_mark,
        "hi",
        "010301000601047465787404626f6c64047472756584010002686986010204626f6c64046e756c6c00",
        "same mark value",
    )

    var same_format = Doc(1)
    same_format.insert(0, "hi")
    same_format.format_range(0, 2, "bold", "true")
    same_format.format_range(0, 2, "bold", "true")
    expect(
        same_format,
        "hi",
        "010301000401047465787402686946010004626f6c64047472756586010104626f6c64046e756c6c00",
        "same format value",
    )

    var replace_format = Doc(1)
    replace_format.insert(0, "hi")
    replace_format.format_range(0, 2, "bold", "true")
    replace_format.format_range(0, 2, "bold", "false")
    var replace_format_hex = "01050100040104746578740268694101000186010104626f6c64046e756c6c46010204626f6c640566616c7365c60101010304626f6c6404747275650101010201"
    expect(replace_format, "hi", replace_format_hex, "replace format false")
    expect_event(
        to_delta(replace_format),
        "[{\"insert\":\"hi\",\"attributes\":{\"bold\":false}}]",
        "replace format false delta",
    )
    if (
        replace_format.format_json(0, "bold") != "false"
        or replace_format.format_json(1, "bold") != "false"
    ):
        raise Error("replace format false json")
    var replace_format_decoded = decode_update(replace_format.encode_update())
    if len(replace_format_decoded.deletes) != 1:
        raise Error("replace format false delete count")
    expect_decode_delete(replace_format_decoded.deletes[0], 1, 2, 1, "replace format false delete")

    var replace_mark = Doc(1)
    replace_mark.insert_with_mark(0, "hi", "bold", "true")
    replace_mark.format_range(0, 2, "bold", "false")
    var replace_mark_hex = "01050100010104746578740184010002686986010204626f6c64046e756c6c46010004626f6c640566616c7365c60102010304626f6c6404747275650101010001"
    expect(replace_mark, "hi", replace_mark_hex, "replace mark false")
    expect_event(
        to_delta(replace_mark),
        "[{\"insert\":\"hi\",\"attributes\":{\"bold\":false}}]",
        "replace mark false delta",
    )
    if replace_mark.format_json(0, "bold") != "false" or replace_mark.format_json(1, "bold") != "false":
        raise Error("replace mark false json")
    var replace_mark_decoded = decode_update(replace_mark.encode_update())
    if len(replace_mark_decoded.deletes) != 1:
        raise Error("replace mark false delete count")
    expect_decode_delete(replace_mark_decoded.deletes[0], 1, 0, 1, "replace mark false delete")

    var replace_string = Doc(1)
    replace_string.insert(0, "hi")
    replace_string.format_range(0, 2, "bold", "true")
    replace_string.format_range(0, 2, "bold", "\"x\"")
    var replace_string_hex = "01050100040104746578740268694101000186010104626f6c64046e756c6c46010204626f6c6403227822c60101010304626f6c6404747275650101010201"
    expect(replace_string, "hi", replace_string_hex, "replace format string")
    expect_event(
        to_delta(replace_string),
        "[{\"insert\":\"hi\",\"attributes\":{\"bold\":\"x\"}}]",
        "replace format string delta",
    )
    if (
        replace_string.format_json(0, "bold") != "\"x\""
        or replace_string.format_json(1, "bold") != "\"x\""
    ):
        raise Error("replace format string json")
    var replace_string_decoded = decode_update(replace_string.encode_update())
    if len(replace_string_decoded.deletes) != 1:
        raise Error("replace format string delete count")
    expect_decode_delete(replace_string_decoded.deletes[0], 1, 2, 1, "replace format string delete")


def check_cases_6() raises:
    var clear_format = Doc(1)
    clear_format.insert(0, "hi")
    clear_format.format_range(0, 2, "bold", "true")
    clear_format.format_range(0, 2, "bold", "null")
    var clear_format_hex = "010301000401047465787402686941010001810101010101010202"
    expect(clear_format, "hi", clear_format_hex, "clear format")
    expect_event(to_delta(clear_format), "[{\"insert\":\"hi\"}]", "clear format delta")
    try:
        _ = clear_format.format_json(0, "bold")
    except e:
        if String(e) != "no format":
            raise Error("clear format json " + String(e))
    else:
        raise Error("clear format json accepted")
    var clear_format_decoded = decode_update(clear_format.encode_update())
    if len(clear_format_decoded.deletes) != 1:
        raise Error("clear format delete count")
    expect_decode_delete(clear_format_decoded.deletes[0], 1, 2, 2, "clear format delete")
    if len(clear_format_decoded.structs) != 3:
        raise Error("clear format struct count")
    expect_decode_struct(clear_format_decoded.structs[0], 1, 0, 2, 4, "clear format text ref")
    expect_decode_struct(clear_format_decoded.structs[1], 1, 2, 1, 1, "clear format open ref")
    expect_decode_struct(clear_format_decoded.structs[2], 1, 3, 1, 1, "clear format close ref")

    var head = Doc(1)
    head.insert(0, "hi")
    head.format_range(0, 1, "bold", "true")
    var head_hex = "01040100040104746578740168840100016946010004626f6c640474727565c60100010104626f6c64046e756c6c00"
    expect(head, "hi", head_hex, "format h")
    if head.format_json(0, "bold") != "true":
        raise Error("format h json")
    try:
        _ = head.format_json(1, "bold")
    except e:
        if String(e) != "no format":
            raise Error("format i message " + String(e))
    else:
        raise Error("format i accepted")
    var head_read = Doc(4)
    head_read.apply_update(from_hex(head_hex))
    expect(head_read, "hi", head_hex, "format h decode")
    if head_read.format_json(0, "bold") != "true":
        raise Error("format h decode json")

    var italic = Doc(1)
    italic.insert(0, "ab")
    italic.format_range(1, 1, "i", "false")
    var italic_hex = "010401000401047465787401618401000162c60100010101690566616c73658601010169046e756c6c00"
    expect(italic, "ab", italic_hex, "format b")
    if italic.format_json(1, "i") != "false":
        raise Error("format b json")

    var number = Doc(1)
    number.insert_with_mark(0, "a", "n", "1")
    var number_hex = "0103010006010474657874016e01318401000161860101016e046e756c6c00"
    expect(number, "a", number_hex, "mark a")
    if number.format_json(0, "n") != "1":
        raise Error("mark a json")
    if number.visible_length() != 1 or number.to_string() != "a":
        raise Error("mark a length")

    var mark_tail = Doc(1)
    mark_tail.insert(0, "a")
    mark_tail.insert_with_mark(1, "b", "bold", "true")
    var mark_tail_hex = "0104010004010474657874016186010004626f6c640474727565840101016286010204626f6c64046e756c6c00"
    expect(mark_tail, "ab", mark_tail_hex, "mark b")
    try:
        _ = mark_tail.format_json(0, "bold")
    except e:
        if String(e) != "no format":
            raise Error("mark a plain " + String(e))
    else:
        raise Error("mark a plain accepted")
    if mark_tail.format_json(1, "bold") != "true":
        raise Error("mark b json")

    var mid = Doc(1)
    mid.insert(0, "ab")
    mid.insert_with_mark(1, "X", "bold", "true")
    var mid_hex = "010501000401047465787401618401000162c60100010104626f6c640474727565c4010201010158c60103010104626f6c64046e756c6c00"
    expect(mid, "aXb", mid_hex, "mark X")
    if mid.format_json(1, "bold") != "true":
        raise Error("mark X json")
    if mid.visible_length() != 3:
        raise Error("mark X length")
    var mid_read = Doc(4)
    mid_read.apply_update(from_hex(mid_hex))
    expect(mid_read, "aXb", mid_hex, "mark X decode")
    if mid_read.format_json(1, "bold") != "true":
        raise Error("mark X decode json")

    var mark_array = array_doc(1)
    try:
        mark_array.insert_with_mark(0, "a", "bold", "true")
    except:
        pass
    else:
        raise Error("mark insert on array")
    try:
        mark_array.format_range(0, 1, "bold", "true")
    except:
        pass
    else:
        raise Error("format range on array")
    try:
        _ = mark_array.format_json(0, "bold")
    except:
        pass
    else:
        raise Error("format json on array")
    expect_bytes(mark_array.encode_update(), "0000", "mark array unchanged")
    var mark_map = map_doc(1)
    try:
        mark_map.insert_with_mark(0, "a", "bold", "true")
    except:
        pass
    else:
        raise Error("mark insert on map")
    try:
        mark_map.format_range(0, 1, "bold", "true")
    except:
        pass
    else:
        raise Error("format range on map")
    try:
        _ = mark_map.format_json(0, "bold")
    except:
        pass
    else:
        raise Error("format json on map")
    expect_bytes(mark_map.encode_update(), "0000", "mark map unchanged")

    var snap_empty = empty_snapshot()
    expect_bytes(encode_snapshot(snap_empty), "0000", "empty snapshot")
    if not equal_snapshots(snap_empty, decode_snapshot(from_hex("0000"))):
        raise Error("empty snapshot decode")

    var snap_hi_doc = Doc(1)
    snap_hi_doc.insert(0, "hi")
    var snap_before = snapshot(snap_hi_doc)
    expect_bytes(encode_snapshot(snap_before), "00010102", "hi snapshot")
    expect_vector(snap_hi_doc.encode_state_vector(), "010102", "hi snapshot vector")
    snap_hi_doc.delete(0, 1)
    var snap_after = snapshot(snap_hi_doc)
    expect_bytes(encode_snapshot(snap_after), "0101010001010102", "delete snapshot")
    if equal_snapshots(snap_before, snap_after):
        raise Error("snapshot unchanged by delete")
    if not equal_snapshots(snap_after, decode_snapshot(from_hex("0101010001010102"))):
        raise Error("delete snapshot decode")

    var snap_doc_a = Doc(1)
    snap_doc_a.insert(0, "A")
    var snap_doc_b = Doc(2)
    snap_doc_b.insert(0, "B")
    var snap_update_a = snap_doc_a.encode_update()
    var snap_update_b = snap_doc_b.encode_update()
    var snap_ab = Doc(9)
    snap_ab.apply_update(snap_update_a)
    snap_ab.apply_update(snap_update_b)
    var snap_ba = Doc(9)
    snap_ba.apply_update(snap_update_b)
    snap_ba.apply_update(snap_update_a)
    expect_bytes(encode_snapshot(snapshot(snap_ab)), "000202010101", "snapshot AB")
    expect_bytes(encode_snapshot(snapshot(snap_ba)), "000202010101", "snapshot BA")

    var snap_clocks_12 = List[StateClock]()
    snap_clocks_12.append(StateClock(1, 1))
    snap_clocks_12.append(StateClock(2, 1))
    var snap_clocks_21 = List[StateClock]()
    snap_clocks_21.append(StateClock(2, 1))
    snap_clocks_21.append(StateClock(1, 1))
    var snap_by_clock_12 = create_snapshot(DeleteSet(), snap_clocks_12^)
    var snap_by_clock_21 = create_snapshot(DeleteSet(), snap_clocks_21^)
    if not equal_snapshots(snap_by_clock_12, snap_by_clock_21):
        raise Error("snapshot clock order")

    var snap_ds_12 = DeleteSet()
    snap_ds_12.add(1, 0, 1)
    snap_ds_12.add(2, 0, 1)
    var snap_ds_21 = DeleteSet()
    snap_ds_21.add(2, 0, 1)
    snap_ds_21.add(1, 0, 1)
    var snap_ds_clocks = List[StateClock]()
    snap_ds_clocks.append(StateClock(1, 1))
    var snap_by_ds_12 = create_snapshot(snap_ds_12^, snap_ds_clocks.copy())
    var snap_by_ds_21 = create_snapshot(snap_ds_21^, snap_ds_clocks^)
    if not equal_snapshots(snap_by_ds_12, snap_by_ds_21):
        raise Error("snapshot delete order")

    try:
        _ = decode_snapshot(from_hex("000001"))
    except:
        pass
    else:
        raise Error("trailing snapshot bytes")

    var snap_gc = Doc(1)
    snap_gc.apply_update(from_hex("01010100000300"))
    expect_bytes(encode_snapshot(snapshot(snap_gc)), "0101010003010103", "gc snapshot")
    expect(snap_gc, "", "0101010000030101010003", "gc snapshot update")

    var snap_pending = Doc(8)
    snap_pending.apply_update(from_hex("01010401840400015200"))
    expect_bytes(encode_snapshot(snapshot(snap_pending)), "0000", "pending snapshot")
    expect(snap_pending, "", "01010401840400015200", "pending snapshot update")

    var hi_update = from_hex("010101000401047465787402686900")
    var empty_update = from_hex("0000")
    var delete_one_update = from_hex("000101010001")
    var delete_two = from_hex("000101010002")
    var full_delete = from_hex("01020100010104746578740184010001690101010001")
    var z_doc = Doc(2)
    z_doc.insert(0, "Z")
    var z_update = z_doc.encode_update()
    expect_bytes(z_update, "0101020004010474657874015a00", "client 2 Z update")
    var hi_z_merge = merge_updates(pack2(hi_update, z_update))
    var snap_hi = decode_snapshot(from_hex("00010102"))
    var snap_delete_first = decode_snapshot(from_hex("0101010001010102"))
    var snap_delete_both = decode_snapshot(from_hex("0101010002010102"))
    var snap_hi_z = decode_snapshot(from_hex("000202010102"))
    expect_contained(snap_hi, hi_update, True, "hi snapshot contains hi")
    expect_contained(snap_hi, empty_update, True, "hi snapshot contains empty")
    expect_contained(snap_hi, delete_one_update, False, "hi snapshot omits delete one")
    expect_contained(snap_hi, full_delete, False, "hi snapshot omits full delete")
    expect_contained(snap_hi, z_update, False, "hi snapshot omits Z")
    expect_contained(snap_hi, hi_z_merge, False, "hi snapshot omits hi Z merge")
    expect_contained(snap_delete_first, hi_update, True, "delete first contains hi")
    expect_contained(snap_delete_first, full_delete, True, "delete first contains full delete")
    expect_contained(snap_delete_first, delete_one_update, True, "delete first contains delete one")
    expect_contained(snap_delete_first, delete_two, False, "delete first omits delete two")
    expect_contained(snap_delete_both, empty_update, True, "delete both contains empty")
    expect_contained(snap_delete_both, hi_update, True, "delete both contains hi")
    expect_contained(snap_delete_both, delete_two, True, "delete both contains delete two")
    expect_contained(snap_hi_z, hi_update, True, "hi Z snapshot contains hi")
    expect_contained(snap_hi_z, z_update, True, "hi Z snapshot contains Z")
    expect_contained(snap_hi_z, hi_z_merge, True, "hi Z snapshot contains merge")

    var contains_q = Doc(1)
    contains_q.insert(0, "Q")
    var q_update = contains_q.encode_update()
    var q_snap = snapshot(contains_q)
    var contains_q_state = contains_q.encode_state_vector()
    contains_q.insert(1, "R")
    var contains_r_diff = contains_q.encode_diff(contains_q_state)
    expect_bytes(contains_r_diff, "01010101840100015200", "R diff fixture")
    var qr_snap = snapshot(contains_q)
    expect_contained(q_snap, q_update, True, "Q snapshot contains Q")
    expect_contained(q_snap, contains_r_diff, False, "Q snapshot omits R")
    expect_contained(qr_snap, q_update, True, "QR snapshot contains Q")
    expect_contained(qr_snap, contains_r_diff, True, "QR snapshot contains R")

    var skip_update = from_hex("010101000a0500")
    var gc_update = from_hex("01010100000300")
    expect_contained(decode_snapshot(from_hex("00010105")), skip_update, True, "clock 5 contains skip")
    expect_contained(decode_snapshot(from_hex("00010104")), skip_update, False, "clock 4 omits skip")
    expect_contained(decode_snapshot(from_hex("00010103")), gc_update, True, "clock 3 contains gc")
    expect_contained(decode_snapshot(from_hex("00010102")), gc_update, False, "clock 2 omits gc")
    expect_contained(empty_snapshot(), empty_update, True, "empty snapshot contains empty")
    expect_contained(empty_snapshot(), hi_update, False, "empty snapshot omits hi")

    var from_snap_hi = Doc(1, gc=False)
    from_snap_hi.insert(0, "hi")
    var from_snap_earlier = snapshot(from_snap_hi)
    from_snap_hi.delete(0, 1)
    var from_snap_later = snapshot(from_snap_hi)
    var from_snap_deleted = from_snap_hi.encode_update()
    var from_snap_early = doc_from_snapshot(from_snap_hi, from_snap_earlier)
    expect(from_snap_early, "hi", "010101000401047465787402686900", "restore earlier hi")
    var from_snap_late = doc_from_snapshot(from_snap_hi, from_snap_later)
    expect(from_snap_late, "i", "01020100010104746578740184010001690101010001", "restore later hi")
    expect_bytes(from_snap_hi.encode_update(), to_hex(from_snap_deleted), "origin keeps delete")
    if from_snap_hi.to_string() != "i":
        raise Error("origin delete text")

    var from_snap_world = Doc(1, gc=False)
    from_snap_world.insert(0, "world!")
    var from_snap_world_before = snapshot(from_snap_world)
    from_snap_world.insert(0, "hello ")
    var from_snap_world_doc = doc_from_snapshot(from_snap_world, from_snap_world_before)
    expect(from_snap_world_doc, "world!", "010101000401047465787406776f726c642100", "restore world")
    expect(
        from_snap_world,
        "hello world!",
        "010201000401047465787406776f726c64214401000668656c6c6f2000",
        "origin hello world",
    )

    var from_snap_q = Doc(1, gc=False)
    from_snap_q.insert(0, "Q")
    var from_snap_q_before = snapshot(from_snap_q)
    from_snap_q.insert(1, "R")
    var from_snap_q_doc = doc_from_snapshot(from_snap_q, from_snap_q_before)
    expect(from_snap_q_doc, "Q", "0101010004010474657874015100", "restore Q")
    expect(from_snap_q, "QR", "010101000401047465787402515200", "origin QR")

    var from_snap_hiz = Doc(1, gc=False)
    from_snap_hiz.insert(0, "hi")
    var from_snap_hiz_before = snapshot(from_snap_hiz)
    var from_snap_z = Doc(2)
    from_snap_z.insert(0, "Z")
    from_snap_hiz.apply_update(from_snap_z.encode_update())
    var from_snap_hiz_doc = doc_from_snapshot(from_snap_hiz, from_snap_hiz_before)
    expect(from_snap_hiz_doc, "hi", "010101000401047465787402686900", "restore hi without Z")
    expect(
        from_snap_hiz,
        "hiZ",
        "0201020004010474657874015a0101000401047465787402686900",
        "origin hiZ",
    )

    var from_snap_h = Doc(1, gc=False)
    from_snap_h.insert(0, "hi")
    var from_snap_h_doc = doc_from_snapshot(from_snap_h, decode_snapshot(from_hex("00010101")))
    expect(from_snap_h_doc, "h", "0101010004010474657874016800", "restore h")
    expect(from_snap_h, "hi", "010101000401047465787402686900", "origin hi unsplit")

    var from_snap_blank = Doc(1, gc=False)
    var from_snap_blank_doc = doc_from_snapshot(from_snap_blank, snapshot(from_snap_blank))
    expect_bytes(from_snap_blank_doc.encode_update(), "0000", "restore empty")
    expect_bytes(from_snap_blank.encode_update(), "0000", "origin empty")


def check_cases_7() raises:
    var text_doc = Doc(1)
    var map_missing = map_doc(1)
    var from_snap_array = Doc(1, "array", "array", gc=False)
    var from_snap_one = List[AnyValue]()
    from_snap_one.append(any_int(1))
    from_snap_array.insert_any(0, from_snap_one)
    var from_snap_array_before = snapshot(from_snap_array)
    expect_bytes(encode_snapshot(from_snap_array_before), "00010101", "array snapshot clock")
    var from_snap_two = List[AnyValue]()
    from_snap_two.append(any_int(2))
    from_snap_array.insert_any(1, from_snap_two)
    var from_snap_array_doc = doc_from_snapshot(from_snap_array, from_snap_array_before)
    expect(from_snap_array_doc, "", "010101000801056172726179017d0100", "restore array one")
    if from_snap_array_doc.any_length() != 1:
        raise Error("restore array length")
    expect_value(from_snap_array_doc, 0, 125, 1, "", "restore array value")
    expect(from_snap_array, "", "010101000801056172726179027d017d0200", "origin array")
    if from_snap_array.any_length() != 2:
        raise Error("origin array length")
    expect_value(from_snap_array, 0, 125, 1, "", "origin array 1")
    expect_value(from_snap_array, 1, 125, 2, "", "origin array 2")

    var from_snap_gc = Doc(1, gc=False)
    from_snap_gc.apply_update(from_hex("01010100000300"))
    var from_snap_gc_full = doc_from_snapshot(from_snap_gc, snapshot(from_snap_gc))
    expect(from_snap_gc_full, "", "0101010000030101010003", "restore gc")
    var from_snap_gc_part = doc_from_snapshot(from_snap_gc, decode_snapshot(from_hex("00010102")))
    expect(from_snap_gc_part, "", "0101010000020101010002", "restore gc prefix")
    expect(from_snap_gc, "", "0101010000030101010003", "origin gc")

    var from_snap_pending = Doc(8, gc=False)
    from_snap_pending.apply_update(from_hex("01010401840400015200"))
    var from_snap_pending_doc = doc_from_snapshot(from_snap_pending, snapshot(from_snap_pending))
    expect_bytes(from_snap_pending_doc.encode_update(), "0000", "restore pending")
    expect(from_snap_pending, "", "01010401840400015200", "origin pending")

    var rel = Doc(1)
    rel.insert(0, "hi")
    var rel0 = relative_from_index(rel, 0, 0)
    expect_bytes(encode_relative(rel0), "00010000", "relative 0")
    if absolute_index(rel, rel0) != 0:
        raise Error("relative 0 absolute")
    var rel1 = relative_from_index(rel, 1, 0)
    expect_bytes(encode_relative(rel1), "00010100", "relative 1")
    if absolute_index(rel, rel1) != 1:
        raise Error("relative 1 absolute")
    var rel_end = relative_from_index(rel, 2, 0)
    expect_bytes(encode_relative(rel_end), "01047465787400", "relative end")
    if absolute_index(rel, rel_end) != 2:
        raise Error("relative end absolute")
    var rel_left = relative_from_index(rel, 1, -1)
    expect_bytes(encode_relative(rel_left), "00010041", "relative left")
    if absolute_index(rel, rel_left) != 1:
        raise Error("relative left absolute")
    var rel_before = relative_from_index(rel, 0, -1)
    expect_bytes(encode_relative(rel_before), "01047465787441", "relative before")
    if absolute_index(rel, rel_before) != 0:
        raise Error("relative before absolute")
    expect_relative_json(
        rel0,
        "{\"tname\":\"text\",\"item\":{\"client\":1,\"clock\":0},\"assoc\":0}",
        "relative 0 json",
    )
    expect_relative_json(
        rel1,
        "{\"tname\":\"text\",\"item\":{\"client\":1,\"clock\":1},\"assoc\":0}",
        "relative 1 json",
    )
    expect_relative_json(rel_end, "{\"tname\":\"text\",\"assoc\":0}", "relative end json")
    expect_relative_json(
        rel_left,
        "{\"tname\":\"text\",\"item\":{\"client\":1,\"clock\":0},\"assoc\":-1}",
        "relative left json",
    )
    expect_relative_json(rel_before, "{\"tname\":\"text\",\"assoc\":-1}", "relative before json")
    var from_tname = relative_from_json("{\"tname\":\"text\"}")
    if from_tname.assoc != 0:
        raise Error("relative tname assoc")
    if not relative_equal(from_tname, rel_end):
        raise Error("relative tname read")
    if absolute_index(rel, from_tname) != 2:
        raise Error("relative tname absolute")
    var from_blank = relative_from_json("{}")
    if relative_to_json(from_blank) != "{\"assoc\":0}":
        raise Error("relative blank json " + relative_to_json(from_blank))
    var blank_rejected = False
    try:
        _ = absolute_index(rel, from_blank)
    except:
        blank_rejected = True
    if not blank_rejected:
        raise Error("relative blank absolute")
    var from_item = relative_from_json("{\"item\":{\"client\":1,\"clock\":0},\"assoc\":0}")
    if absolute_index(rel, from_item) != 0:
        raise Error("relative item json absolute")
    var from_full_text = "{\"type\":{\"client\":2,\"clock\":4},\"tname\":\"text\",\"item\":{\"client\":1,\"clock\":0},\"assoc\":-1}"
    var from_full = relative_from_json(from_full_text)
    if relative_to_json(from_full) != from_full_text:
        raise Error("relative full json " + relative_to_json(from_full))
    var rel_bare = decode_relative(from_hex("00010100"))
    var rel_bare_text = "{\"item\":{\"client\":1,\"clock\":1},\"assoc\":0}"
    if relative_to_json(rel_bare) != rel_bare_text:
        raise Error("relative bare json " + relative_to_json(rel_bare))
    if not relative_equal(rel_bare, relative_from_json(rel_bare_text)):
        raise Error("relative bare round")
    if relative_equal(rel_bare, rel1):
        raise Error("relative bare equals index")
    var from_empty_name = relative_from_json("{\"tname\":\"\"}")
    if from_empty_name.assoc != 0 or not from_empty_name.has_root or from_empty_name.root != "":
        raise Error("relative empty tname")
    if relative_equal(from_empty_name, from_blank):
        raise Error("relative empty tname equals blank")
    if relative_to_json(from_empty_name) != "{\"tname\":\"\",\"assoc\":0}":
        raise Error("relative empty tname json " + relative_to_json(from_empty_name))
    var saved = relative_from_index(rel, 0, 0)
    rel.insert(0, "X")
    expect_bytes(encode_relative(saved), "00010000", "relative saved")
    if absolute_index(rel, saved) != 1:
        raise Error("relative after insert")
    rel.delete(1, 1)
    if rel.to_string() != "Xi":
        raise Error("relative after delete text")
    if absolute_index(rel, saved) != 1:
        raise Error("relative after delete")
    var decoded = decode_relative(from_hex("00010000"))
    var decoded_again = decode_relative(from_hex("00010000"))
    if relative_equal(saved, decoded):
        raise Error("relative created equals decode")
    if not relative_equal(decoded, decoded_again):
        raise Error("relative decodes")
    if relative_equal(rel0, rel1):
        raise Error("relative index equal")

    var rel_array = array_doc(1)
    var rel_values = List[AnyValue]()
    rel_values.append(any_int(1))
    rel_values.append(any_int(2))
    rel_array.insert_any(0, rel_values)
    var rel_array_pos = relative_from_index(rel_array, 1, 0)
    expect_bytes(encode_relative(rel_array_pos), "00010100", "relative array")
    if absolute_index(rel_array, rel_array_pos) != 1:
        raise Error("relative array absolute")
    expect_relative_json(
        rel_array_pos,
        "{\"tname\":\"array\",\"item\":{\"client\":1,\"clock\":1},\"assoc\":0}",
        "relative array json",
    )

    var rel_mark = Doc(1)
    rel_mark.insert_with_mark(0, "hi", "bold", "true")
    var rel_mark_pos = relative_from_index(rel_mark, 1, 0)
    expect_bytes(encode_relative(rel_mark_pos), "00010200", "relative mark")
    if absolute_index(rel_mark, rel_mark_pos) != 1:
        raise Error("relative mark absolute")
    expect_relative_json(
        rel_mark_pos,
        "{\"tname\":\"text\",\"item\":{\"client\":1,\"clock\":2},\"assoc\":0}",
        "relative mark json",
    )

    var json_hi = array_doc(1)
    var json_hi_values = List[String]()
    json_hi_values.append("\"hi\"")
    json_hi.insert_json(0, json_hi_values)
    var json_hi_hex = "01010100020105617272617901042268692200"
    expect(json_hi, "", json_hi_hex, "json hi")
    if json_hi.any_length() != 1:
        raise Error("json hi length")
    expect_json(json_hi, 0, "\"hi\"", "json hi value")
    try:
        _ = json_hi.get_any(0)
    except e:
        if String(e) != "json content":
            raise Error("json content message " + String(e))
    else:
        raise Error("get any on json")
    var json_hi_read = array_doc(3)
    json_hi_read.apply_update(from_hex(json_hi_hex))
    expect(json_hi_read, "", json_hi_hex, "json hi decode")
    expect_json(json_hi_read, 0, "\"hi\"", "json hi decode value")
    if json_hi_read.any_length() != 1:
        raise Error("json hi decode length")

    var json_pair = array_doc(1)
    var json_pair_values = List[String]()
    json_pair_values.append("1")
    json_pair_values.append("2")
    json_pair.insert_json(0, json_pair_values)
    var json_pair_hex = "010101000201056172726179020131013200"
    expect(json_pair, "", json_pair_hex, "json pair")
    if json_pair.any_length() != 2:
        raise Error("json pair length")
    expect_json(json_pair, 0, "1", "json pair 0")
    expect_json(json_pair, 1, "2", "json pair 1")
    var json_pair_read = array_doc(3)
    json_pair_read.apply_update(from_hex(json_pair_hex))
    expect(json_pair_read, "", json_pair_hex, "json pair decode")
    expect_json(json_pair_read, 0, "1", "json pair decode 0")
    expect_json(json_pair_read, 1, "2", "json pair decode 1")
    if json_pair_read.any_length() != 2:
        raise Error("json pair decode length")

    var json_merged = array_doc(1)
    var json_one = List[String]()
    json_one.append("1")
    var json_two = List[String]()
    json_two.append("2")
    json_merged.insert_json(0, json_one)
    json_merged.insert_json(1, json_two)
    expect(json_merged, "", json_pair_hex, "json merge")
    expect_json(json_merged, 0, "1", "json merge 0")
    expect_json(json_merged, 1, "2", "json merge 1")

    var json_undefined = array_doc(1)
    var json_undefined_values = List[String]()
    json_undefined_values.append("undefined")
    json_undefined.insert_json(0, json_undefined_values)
    var json_undefined_hex = "0101010002010561727261790109756e646566696e656400"
    expect(json_undefined, "", json_undefined_hex, "json undefined")
    expect_json(json_undefined, 0, "undefined", "json undefined value")
    var json_undefined_read = array_doc(3)
    json_undefined_read.apply_update(from_hex(json_undefined_hex))
    expect(json_undefined_read, "", json_undefined_hex, "json undefined decode")
    expect_json(json_undefined_read, 0, "undefined", "json undefined decode value")

    var json_object = array_doc(1)
    var json_object_values = List[String]()
    var json_object_text = "{\"a\":1}"
    json_object_values.append(json_object_text)
    json_object.insert_json(0, json_object_values)
    var json_object_hex = "01010100020105617272617901077b2261223a317d00"
    expect(json_object, "", json_object_hex, "json object")
    expect_json(json_object, 0, json_object_text, "json object value")
    var json_object_read = array_doc(3)
    json_object_read.apply_update(from_hex(json_object_hex))
    expect(json_object_read, "", json_object_hex, "json object decode")
    expect_json(json_object_read, 0, json_object_text, "json object decode value")

    var json_deleted = array_doc(1)
    var json_deleted_values = List[String]()
    json_deleted_values.append("1")
    json_deleted_values.append("2")
    json_deleted.insert_json(0, json_deleted_values)
    json_deleted.delete(0, 1)
    var json_deleted_hex = "010201000101056172726179018201000101320101010001"
    expect(json_deleted, "", json_deleted_hex, "json delete")
    if json_deleted.any_length() != 1:
        raise Error("json delete length")
    expect_json(json_deleted, 0, "2", "json delete value")
    var json_deleted_read = array_doc(3)
    json_deleted_read.apply_update(from_hex(json_deleted_hex))
    expect(json_deleted_read, "", json_deleted_hex, "json delete decode")
    if json_deleted_read.any_length() != 1:
        raise Error("json delete decode length")
    expect_json(json_deleted_read, 0, "2", "json delete decode value")

    var json_mixed = array_doc(1)
    var json_mixed_values = List[String]()
    json_mixed_values.append("1")
    json_mixed_values.append("2")
    json_mixed.insert_json(0, json_mixed_values)
    var json_letter = List[AnyValue]()
    json_letter.append(any_string("X"))
    json_mixed.insert_any(1, json_letter)
    var json_mixed_hex = "010301000201056172726179010131820100010132c8010001010177015800"
    expect(json_mixed, "", json_mixed_hex, "json then any")
    if json_mixed.any_length() != 3:
        raise Error("json then any length")
    expect_json(json_mixed, 0, "1", "json then any 0")
    expect_value(json_mixed, 1, 119, 0, "X", "json then any string")
    expect_json(json_mixed, 2, "2", "json then any 2")
    var json_mixed_read = array_doc(3)
    json_mixed_read.apply_update(from_hex(json_mixed_hex))
    expect(json_mixed_read, "", json_mixed_hex, "json then any decode")
    if json_mixed_read.any_length() != 3:
        raise Error("json then any decode length")
    expect_json(json_mixed_read, 0, "1", "json then any decode 0")
    expect_value(json_mixed_read, 1, 119, 0, "X", "json then any decode string")
    expect_json(json_mixed_read, 2, "2", "json then any decode 2")

    var json_empty = array_doc(1)
    var json_none = List[String]()
    json_empty.insert_json(0, json_none)
    if json_empty.any_length() != 0:
        raise Error("empty json insert")
    expect_bytes(json_empty.encode_update(), "0000", "empty json bytes")
    try:
        var json_on_text = List[String]()
        json_on_text.append("1")
        text_doc.insert_json(0, json_on_text)
    except:
        pass
    else:
        raise Error("json insert on text")
    try:
        var json_on_map = List[String]()
        json_on_map.append("1")
        map_missing.insert_json(0, json_on_map)
    except:
        pass
    else:
        raise Error("json insert on map")

    var subdoc_keys = List[String]()
    var subdoc_values = List[AnyValue]()
    var subdoc_opts = any_object(subdoc_keys, subdoc_values)
    var subdoc_doc = array_doc(1)
    subdoc_doc.insert_subdoc(0, "abc", subdoc_opts)
    var subdoc_hex = "01010100090105617272617903616263760000"
    expect(subdoc_doc, "", subdoc_hex, "subdoc")
    if subdoc_doc.any_length() != 1:
        raise Error("subdoc length")
    if subdoc_doc.subdoc_guid(0) != "abc":
        raise Error("subdoc guid")
    var subdoc_got = subdoc_doc.subdoc_opts(0)
    if subdoc_got.tag != 118 or subdoc_got.number != 0:
        raise Error("subdoc opts")
    try:
        _ = subdoc_doc.get_any(0)
    except e:
        if String(e) != "subdoc":
            raise Error("subdoc get message " + String(e))
    else:
        raise Error("subdoc get accepted")
    var subdoc_read = array_doc(4)
    subdoc_read.apply_update(from_hex(subdoc_hex))
    if subdoc_read.any_length() != 1 or subdoc_read.subdoc_guid(0) != "abc":
        raise Error("subdoc decode")
    var subdoc_back = subdoc_read.subdoc_opts(0)
    if subdoc_back.tag != 118 or subdoc_back.number != 0:
        raise Error("subdoc decode opts")
    expect(subdoc_read, "", subdoc_hex, "subdoc decode bytes")
    subdoc_doc.delete(0, 1)
    var subdoc_deleted_hex = "010101000101056172726179010101010001"
    expect(subdoc_doc, "", subdoc_deleted_hex, "subdoc delete")
    if subdoc_doc.any_length() != 0:
        raise Error("subdoc deleted length")


def check_cases_8() raises:
    var subdoc_pair_keys = List[String]()
    var subdoc_pair_values = List[AnyValue]()
    var subdoc_pair_opts = any_object(subdoc_pair_keys, subdoc_pair_values)
    var subdoc_pair = array_doc(1)
    subdoc_pair.insert_subdoc(0, "a", subdoc_pair_opts)
    subdoc_pair.insert_subdoc(1, "b", subdoc_pair_opts)
    var subdoc_pair_hex = "010201000901056172726179016176008901000162760000"
    expect(subdoc_pair, "", subdoc_pair_hex, "two subdocs")
    if subdoc_pair.any_length() != 2:
        raise Error("two subdoc length")
    if subdoc_pair.subdoc_guid(0) != "a" or subdoc_pair.subdoc_guid(1) != "b":
        raise Error("two subdoc guids")

    var subdoc_gc_keys = List[String]()
    subdoc_gc_keys.append("gc")
    var subdoc_gc_values = List[AnyValue]()
    subdoc_gc_values.append(any_bool(False))
    var subdoc_gc = array_doc(1)
    subdoc_gc.insert_subdoc(0, "abc", any_object(subdoc_gc_keys, subdoc_gc_values))
    var subdoc_gc_hex = "0101010009010561727261790361626376010267637900"
    expect(subdoc_gc, "", subdoc_gc_hex, "subdoc gc false")
    var subdoc_gc_got = subdoc_gc.subdoc_opts(0)
    if any_key(subdoc_gc_got, 0) != "gc":
        raise Error("subdoc gc key")
    var subdoc_gc_child = any_child(subdoc_gc_got, 0)
    if subdoc_gc_child.tag != 121 or subdoc_gc_child.number != 0:
        raise Error("subdoc gc value")

    var subdoc_named_keys = List[String]()
    var subdoc_named_values = List[AnyValue]()
    var subdoc_named = array_doc(1)
    subdoc_named.insert_subdoc(0, "sub", any_object(subdoc_named_keys, subdoc_named_values))
    expect(subdoc_named, "", "01010100090105617272617903737562760000", "subdoc named sub")
    if subdoc_named.subdoc_guid(0) != "sub":
        raise Error("subdoc named guid")

    var subdoc_map_keys = List[String]()
    var subdoc_map_values = List[AnyValue]()
    var subdoc_map = map_doc(1)
    subdoc_map.map_set_subdoc("k", "abc", any_object(subdoc_map_keys, subdoc_map_values))
    var subdoc_map_hex = "010101002901036d6170016b03616263760000"
    expect_bytes(subdoc_map.encode_update(), subdoc_map_hex, "map subdoc")
    if subdoc_map.map_subdoc_guid("k") != "abc":
        raise Error("map subdoc guid")
    var subdoc_map_opts = subdoc_map.map_subdoc_opts("k")
    if subdoc_map_opts.tag != 118 or subdoc_map_opts.number != 0:
        raise Error("map subdoc opts")
    try:
        _ = subdoc_map.map_get("k")
    except e:
        if String(e) != "subdoc":
            raise Error("map subdoc get message " + String(e))
    else:
        raise Error("map subdoc get accepted")
    var subdoc_map_read = map_doc(4)
    subdoc_map_read.apply_update(from_hex(subdoc_map_hex))
    if subdoc_map_read.map_subdoc_guid("k") != "abc":
        raise Error("map subdoc decode guid")
    expect_bytes(subdoc_map_read.encode_update(), subdoc_map_hex, "map subdoc decode")

    var subdoc_text = Doc(1)
    try:
        var subdoc_text_keys = List[String]()
        var subdoc_text_values = List[AnyValue]()
        subdoc_text.insert_subdoc(0, "abc", any_object(subdoc_text_keys, subdoc_text_values))
    except:
        pass
    else:
        raise Error("subdoc insert on text")
    var subdoc_on_map = map_doc(1)
    try:
        var subdoc_on_map_keys = List[String]()
        var subdoc_on_map_values = List[AnyValue]()
        subdoc_on_map.insert_subdoc(0, "abc", any_object(subdoc_on_map_keys, subdoc_on_map_values))
    except:
        pass
    else:
        raise Error("subdoc insert on map")
    var subdoc_on_array = array_doc(1)
    try:
        var subdoc_on_array_keys = List[String]()
        var subdoc_on_array_values = List[AnyValue]()
        subdoc_on_array.map_set_subdoc("k", "abc", any_object(subdoc_on_array_keys, subdoc_on_array_values))
    except:
        pass
    else:
        raise Error("subdoc set on array")

    var xml_empty = Doc(1, "xml", "xml")
    expect_bytes(xml_empty.encode_update(), "0000", "empty xml")
    var xml_doc = Doc(1, "xml", "xml")
    if xml_doc.insert_xml_element(0, "p") != 0:
        raise Error("xml element clock")
    expect_bytes(xml_doc.encode_update(), "01010100070103786d6c03017000", "xml element")
    if xml_doc.any_length() != 1 or xml_doc.xml_name(0) != "p":
        raise Error("xml element name")
    try:
        _ = xml_doc.get_any(0)
    except e:
        if String(e) != "nested type":
            raise Error("xml get message " + String(e))
    else:
        raise Error("xml get accepted")
    if xml_doc.insert_xml_text(1, 0, 0, "hi") != 1:
        raise Error("xml text clock")
    expect_bytes(
        xml_doc.encode_update(),
        "01030100070103786d6c03017007000100060400010102686900",
        "xml text",
    )
    if xml_doc.nested_to_string(1, 1) != "hi":
        raise Error("xml text string")
    if xml_doc.any_length() != 1:
        raise Error("xml text root length")
    try:
        xml_doc.nested_insert(1, 0, 0, "no")
    except e:
        if String(e) != "nested type":
            raise Error("element string message " + String(e))
    else:
        raise Error("element string accepted")
    var xml_read = Doc(2, "xml", "xml")
    xml_read.apply_update(from_hex("01030100070103786d6c03017007000100060400010102686900"))
    if xml_read.xml_name(0) != "p" or xml_read.nested_to_string(1, 1) != "hi":
        raise Error("xml text decode")
    if xml_read.any_length() != 1:
        raise Error("xml text decode length")
    var xml_attr = Doc(1, "xml", "xml")
    if xml_attr.insert_xml_element(0, "p") != 0:
        raise Error("xml attr element clock")
    xml_attr.nested_map_set(1, 0, "id", any_string("a"))
    expect_bytes(
        xml_attr.encode_update(),
        "01020100070103786d6c030170280001000269640177016100",
        "xml attr",
    )
    expect_any(xml_attr.nested_map_get(1, 0, "id"), 119, 0, "a", "xml attr get")
    var xml_attr_read = Doc(2, "xml", "xml")
    xml_attr_read.apply_update(from_hex("01020100070103786d6c030170280001000269640177016100"))
    expect_any(xml_attr_read.nested_map_get(1, 0, "id"), 119, 0, "a", "xml attr decode")
    var xml_hook = Doc(1, "xml", "xml")
    if xml_hook.insert_xml_hook(0, "img") != 0:
        raise Error("xml hook clock")
    expect_bytes(xml_hook.encode_update(), "01010100070103786d6c0503696d6700", "xml hook")
    if xml_hook.any_length() != 1 or xml_hook.xml_name(0) != "img":
        raise Error("xml hook name")
    var deleted_xml_hook = Doc(1, "xml", "xml")
    _ = deleted_xml_hook.insert_xml_hook(0, "img")
    deleted_xml_hook.delete(0, 1)
    expect_bytes(deleted_xml_hook.encode_update(), "01010100010103786d6c010101010001", "delete xml hook")
    xml_hook.nested_map_set(1, 0, "src", any_string("a"))
    expect_bytes(
        xml_hook.encode_update(),
        "01020100070103786d6c0503696d6728000100037372630177016100",
        "xml hook attr",
    )
    expect_any(xml_hook.nested_map_get(1, 0, "src"), 119, 0, "a", "xml hook attr get")
    var xml_hook_read = Doc(2, "xml", "xml")
    xml_hook_read.apply_update(from_hex("01020100070103786d6c0503696d6728000100037372630177016100"))
    if xml_hook_read.any_length() != 1 or xml_hook_read.xml_name(0) != "img":
        raise Error("xml hook decode")
    expect_any(xml_hook_read.nested_map_get(1, 0, "src"), 119, 0, "a", "xml hook decode")
    var xml_nested = Doc(1, "xml", "xml")
    if xml_nested.insert_xml_fragment(0) != 0:
        raise Error("xml fragment clock")
    if xml_nested.nested_insert_xml_element(1, 0, 0, "p") != 1:
        raise Error("nested xml element clock")
    expect_bytes(
        xml_nested.encode_update(),
        "01020100070103786d6c040700010003017000",
        "nested xml fragment",
    )
    if xml_nested.xml_name(1, 1) != "p":
        raise Error("nested xml element name")
    if xml_nested.any_length() != 1:
        raise Error("nested xml fragment length")
    var xml_nested_read = Doc(2, "xml", "xml")
    xml_nested_read.apply_update(from_hex("01020100070103786d6c040700010003017000"))
    if xml_nested_read.xml_name(1, 1) != "p" or xml_nested_read.any_length() != 1:
        raise Error("nested xml fragment decode")


    var xml_string_empty = Doc(1, "xml", "xml")
    expect(xml_string_empty, "", "0000", "xml string empty")
    var xml_string_p = Doc(1, "xml", "xml")
    if xml_string_p.insert_xml_element(0, "p") != 0:
        raise Error("xml string p clock")
    expect(xml_string_p, "<p></p>", "01010100070103786d6c03017000", "xml string p")
    var xml_string_upper = Doc(1, "xml", "xml")
    if xml_string_upper.insert_xml_element(0, "P") != 0:
        raise Error("xml string upper clock")
    if xml_string_upper.xml_name(0) != "P":
        raise Error("xml string upper name")
    expect(xml_string_upper, "<p></p>", "01010100070103786d6c03015000", "xml string upper")
    var xml_string_id = Doc(1, "xml", "xml")
    if xml_string_id.insert_xml_element(0, "p") != 0:
        raise Error("xml string id clock")
    xml_string_id.nested_map_set(1, 0, "id", any_string("a"))
    expect(
        xml_string_id,
        "<p id=\"a\"></p>",
        "01020100070103786d6c030170280001000269640177016100",
        "xml string id",
    )

    var xml_string_order = Doc(1, "xml", "xml")
    if xml_string_order.insert_xml_element(0, "p") != 0:
        raise Error("xml string order clock")
    xml_string_order.nested_map_set(1, 0, "b", any_string("2"))
    xml_string_order.nested_map_set(1, 0, "a", any_string("1"))
    expect(
        xml_string_order,
        "<p a=\"1\" b=\"2\"></p>",
        "01030100070103786d6c030170280001000162017701322800010001610177013100",
        "xml string order",
    )

    var xml_string_quote = Doc(1, "xml", "xml")
    if xml_string_quote.insert_xml_element(0, "p") != 0:
        raise Error("xml string quote clock")
    xml_string_quote.nested_map_set(1, 0, "id", any_string("a\"b"))
    expect(
        xml_string_quote,
        "<p id=\"a\"b\"></p>",
        "01020100070103786d6c0301702800010002696401770361226200",
        "xml string quote",
    )

    var xml_string_hi = Doc(1, "xml", "xml")
    if xml_string_hi.insert_xml_element(0, "p") != 0:
        raise Error("xml string hi clock")
    if xml_string_hi.insert_xml_text(1, 0, 0, "hi") != 1:
        raise Error("xml string hi text clock")
    expect(
        xml_string_hi,
        "<p>hi</p>",
        "01030100070103786d6c03017007000100060400010102686900",
        "xml string hi",
    )
    var xml_string_id_hi = Doc(1, "xml", "xml")
    if xml_string_id_hi.insert_xml_element(0, "p") != 0:
        raise Error("xml string id hi clock")
    xml_string_id_hi.nested_map_set(1, 0, "id", any_string("a"))

    if xml_string_id_hi.insert_xml_text(1, 0, 0, "hi") != 2:
        raise Error("xml string id hi text clock")
    expect(
        xml_string_id_hi,
        "<p id=\"a\">hi</p>",
        "01040100070103786d6c030170280001000269640177016107000100060400010202686900",
        "xml string id hi",
    )

    var xml_string_raw = Doc(1, "xml", "xml")
    if xml_string_raw.insert_xml_element(0, "p") != 0:
        raise Error("xml string raw clock")
    if xml_string_raw.insert_xml_text(1, 0, 0, "a<b") != 1:
        raise Error("xml string raw text clock")
    expect(
        xml_string_raw,
        "<p>a<b</p>",
        "01030100070103786d6c03017007000100060400010103613c6200",
        "xml string raw",
    )
    var xml_string_root_text = Doc(1, "xml", "xml")
    if xml_string_root_text.insert_xml_text(0, "hi") != 0:
        raise Error("xml string root text clock")
    expect(
        xml_string_root_text,
        "hi",
        "01020100070103786d6c060400010002686900",
        "xml string root text",
    )
    var xml_string_hook = Doc(1, "xml", "xml")
    if xml_string_hook.insert_xml_hook(0, "img") != 0:
        raise Error("xml string hook clock")
    expect(
        xml_string_hook,
        "[object Object]",
        "01010100070103786d6c0503696d6700",
        "xml string hook",
    )
    var xml_string_pq = Doc(1, "xml", "xml")
    if xml_string_pq.insert_xml_element(0, "p") != 0:
        raise Error("xml string pq clock")
    if xml_string_pq.insert_xml_element(1, "q") != 1:
        raise Error("xml string q clock")
    expect(
        xml_string_pq,
        "<p></p><q></q>",
        "01020100070103786d6c03017087010003017100",
        "xml string pq",
    )
    var xml_string_nested = Doc(1, "xml", "xml")
    if xml_string_nested.insert_xml_element(0, "p") != 0:
        raise Error("xml string nested clock")
    if xml_string_nested.nested_insert_xml_fragment(1, 0, 0) != 1:
        raise Error("xml string nested fragment clock")
    if xml_string_nested.nested_insert_xml_element(1, 1, 0, "b") != 2:
        raise Error("xml string nested b clock")
    expect(
        xml_string_nested,
        "<p><b></b></p>",
        "01030100070103786d6c03017007000100040700010103016200",
        "xml string nested",
    )
    var xml_string_delete = Doc(1, "xml", "xml")
    if xml_string_delete.insert_xml_element(0, "p") != 0:
        raise Error("xml string delete p clock")
    if xml_string_delete.insert_xml_element(1, "q") != 1:
        raise Error("xml string delete q clock")
    xml_string_delete.delete(0, 1)
    expect(
        xml_string_delete,
        "<q></q>",
        "01020100010103786d6c018701000301710101010001",
        "xml string delete",
    )


def check_cases_9() raises:
    var read_hi = Doc(1)
    var read_hi_bytes = from_hex("010101000401047465787402686900")
    read_update(read_hi, read_hi_bytes)
    expect(read_hi, "hi", "010101000401047465787402686900", "read update hi")
    read_update(read_hi, read_hi_bytes)
    expect(read_hi, "hi", "010101000401047465787402686900", "read update hi again")

    var read_gc = Doc(1)
    read_update(read_gc, from_hex("01010100000300"))
    if read_gc.to_string() != "" or read_gc.state(1) != 3:
        raise Error("read gc")
    expect(read_gc, "", "0101010000030101010003", "read gc")

    var read_skip = Doc(1)
    read_update(read_skip, from_hex("010101000a0500"))
    expect(read_skip, "", "0000", "read skip")

    var snap_read_hi = Doc(1, gc=False)
    snap_read_hi.insert(0, "hi")
    var snap_read_early = snapshot(snap_read_hi)
    snap_read_hi.delete(0, 1)
    var snap_read_late = snapshot(snap_read_hi)
    if snapshot_text(snap_read_hi, snap_read_early) != "hi":
        raise Error("snapshot text before delete " + snapshot_text(snap_read_hi, snap_read_early))
    if snapshot_text(snap_read_hi, snap_read_late) != "i":
        raise Error("snapshot text after delete " + snapshot_text(snap_read_hi, snap_read_late))

    var snap_read_merge = Doc(1)
    snap_read_merge.insert(0, "h")
    var snap_read_h = snapshot(snap_read_merge)
    snap_read_merge.insert(1, "i")
    if snapshot_text(snap_read_merge, snap_read_h) != "hi":
        raise Error("merged snapshot text " + snapshot_text(snap_read_merge, snap_read_h))

    var snap_read_unsplit = Doc(1)
    snap_read_unsplit.insert(0, "hi")
    var snap_read_clock = decode_snapshot(from_hex("00010101"))
    if snapshot_text(snap_read_unsplit, snap_read_clock) != "hi":
        raise Error("unsplit snapshot text " + snapshot_text(snap_read_unsplit, snap_read_clock))

    var snap_arr = Doc(1, "array", "array", gc=False)
    var snap_arr_values = List[AnyValue]()
    snap_arr_values.append(any_int(1))
    snap_arr_values.append(any_int(2))
    snap_arr_values.append(any_int(3))
    snap_arr.insert_any(0, snap_arr_values)
    var snap_arr_early = snapshot(snap_arr)
    expect_bytes(encode_snapshot(snap_arr_early), "00010103", "array 123 snapshot")
    snap_arr.delete(1, 1)
    var snap_arr_late = snapshot(snap_arr)
    expect_bytes(encode_snapshot(snap_arr_late), "0101010101010103", "array delete snapshot")
    var snap_arr_want = List[Int]()
    snap_arr_want.append(1)
    snap_arr_want.append(2)
    snap_arr_want.append(3)
    expect_ints(array_snapshot(snap_arr, snap_arr_early), snap_arr_want, "array snapshot before delete")
    var snap_arr_later = List[Int]()
    snap_arr_later.append(1)
    snap_arr_later.append(3)
    expect_ints(
        array_snapshot(snap_arr, decode_snapshot(from_hex("0101010101010103"))),
        snap_arr_later,
        "array snapshot after delete",
    )

    var snap_arr_merge = array_doc(1)
    var snap_arr_one = List[AnyValue]()
    snap_arr_one.append(any_int(1))
    snap_arr_merge.insert_any(0, snap_arr_one)
    var snap_arr_one_shot = snapshot(snap_arr_merge)
    expect_bytes(encode_snapshot(snap_arr_one_shot), "00010101", "array one snapshot")
    var snap_arr_two = List[AnyValue]()
    snap_arr_two.append(any_int(2))
    snap_arr_merge.insert_any(1, snap_arr_two)
    var snap_arr_merged = List[Int]()
    snap_arr_merged.append(1)
    snap_arr_merged.append(2)
    expect_ints(array_snapshot(snap_arr_merge, snap_arr_one_shot), snap_arr_merged, "merged array snapshot")

    var snap_map = Doc(1, "map", "map", gc=False)
    snap_map.map_set("a", any_int(1))
    var snap_map_first = snapshot(snap_map)
    expect_bytes(encode_snapshot(snap_map_first), "00010101", "map a snapshot")
    snap_map.map_set("a", any_int(2))
    var snap_map_second = snapshot(snap_map)
    expect_bytes(encode_snapshot(snap_map_second), "0101010001010102", "map overwrite snapshot")
    expect_any(map_get_snapshot(snap_map, "a", snap_map_first), 125, 1, "", "map snapshot first")
    expect_any(map_get_snapshot(snap_map, "a", snap_map_second), 125, 2, "", "map snapshot second")
    var snap_map_only_a = List[String]()
    snap_map_only_a.append("a")
    expect_keys(map_get_all_snapshot(snap_map, snap_map_first), snap_map_only_a, "map snapshot first keys")
    expect_keys(map_get_all_snapshot(snap_map, snap_map_second), snap_map_only_a, "map snapshot second keys")
    snap_map.map_set("a", any_null())
    expect_any(map_get_snapshot(snap_map, "a", snap_map_first), 125, 2, "", "map snapshot merged delete")
    try:
        _ = map_get_snapshot(snap_map, "a", snap_map_second)
    except e:
        if String(e) != "missing key":
            raise Error("map snapshot missing message " + String(e))
    else:
        raise Error("map snapshot missing accepted")
    var snap_map_none = List[String]()
    expect_keys(map_get_all_snapshot(snap_map, snap_map_second), snap_map_none, "map snapshot missing keys")
    var snap_map_latest = snapshot(snap_map)
    expect_bytes(encode_snapshot(snap_map_latest), "0101010002010103", "map null snapshot")
    expect_any(map_get_snapshot(snap_map, "a", snap_map_latest), 126, 0, "", "map snapshot null")
    expect_keys(map_get_all_snapshot(snap_map, snap_map_latest), snap_map_only_a, "map snapshot null keys")

    var snap_map_pair = Doc(1, "map", "map", gc=False)
    snap_map_pair.map_set("a", any_int(1))
    snap_map_pair.map_set("b", any_bool(False))
    var snap_map_pair_early = snapshot(snap_map_pair)
    expect_bytes(encode_snapshot(snap_map_pair_early), "00010102", "map pair snapshot")
    snap_map_pair.map_set("a", any_int(9))
    expect_any(map_get_snapshot(snap_map_pair, "a", snap_map_pair_early), 125, 1, "", "map pair a")
    expect_any(map_get_snapshot(snap_map_pair, "b", snap_map_pair_early), 121, 0, "", "map pair b")
    var snap_map_pair_keys = List[String]()
    snap_map_pair_keys.append("a")
    snap_map_pair_keys.append("b")
    expect_keys(map_get_all_snapshot(snap_map_pair, snap_map_pair_early), snap_map_pair_keys, "map pair keys")

    try:
        _ = map_get_snapshot(snap_map_pair, "missing", snap_map_pair_early)
    except e:
        if String(e) != "missing key":
            raise Error("unset key message " + String(e))
    else:
        raise Error("unset key accepted")

    var snap_map_left = Doc(1, "map", "map", gc=False)
    snap_map_left.map_set("a", any_int(1))
    var snap_map_right = map_doc(2)
    snap_map_right.map_set("a", any_int(2))
    snap_map_left.apply_update(snap_map_right.encode_update())
    expect_any(
        map_get_snapshot(snap_map_left, "a", decode_snapshot(from_hex("00010101"))),
        125,
        1,
        "",
        "concurrent snapshot client 1",
    )
    expect_any(
        map_get_snapshot(snap_map_left, "a", decode_snapshot(from_hex("01010100010202010101"))),
        125,
        2,
        "",
        "concurrent snapshot client 2",
    )

    var child_hi = Doc(1)
    child_hi.insert(0, "hi")
    var hi_children = type_children(child_hi)
    if len(hi_children) != 1:
        raise Error("hi children")
    expect_child(hi_children[0], 1, 0, 2, False, "hi child")
    if not root_is_parent_of(child_hi, 1, 0):
        raise Error("hi root parent")
    if root_is_parent_of(child_hi, 1, 9):
        raise Error("missing hi child")
    child_hi.delete(0, 1)
    var hi_split = type_children(child_hi)
    if len(hi_split) != 2:
        raise Error("deleted hi children")
    expect_child(hi_split[0], 1, 0, 1, True, "deleted h")
    expect_child(hi_split[1], 1, 1, 1, False, "kept i")
    if not root_is_parent_of(child_hi, 1, 0) or not root_is_parent_of(child_hi, 1, 1):
        raise Error("split hi root parent")

    var marked = Doc(1)
    marked.insert_with_mark(0, "hi", "bold", "true")
    var mark_children = type_children(marked)
    if len(mark_children) != 3:
        raise Error("mark children")
    expect_child(mark_children[0], 1, 0, 1, False, "open mark")
    expect_child(mark_children[1], 1, 1, 2, False, "marked hi")
    expect_child(mark_children[2], 1, 3, 1, False, "close mark")

    var only_key = map_doc(1)
    only_key.map_set("a", any_int(1))
    if len(type_children(only_key)) != 0:
        raise Error("map key children")
    if not root_is_parent_of(only_key, 1, 0):
        raise Error("map key parent")
    if root_is_parent_of(only_key, 1, 1):
        raise Error("missing map child")

    var nested_kids = array_doc(1)
    if nested_kids.insert_type(0, "map") != 0:
        raise Error("parent map clock")
    nested_kids.nested_map_set(1, 0, "k", any_int(1))
    var sibling_letter = List[AnyValue]()
    sibling_letter.append(any_string("a"))
    nested_kids.insert_any(1, sibling_letter)
    var array_children = type_children(nested_kids)
    if len(array_children) != 2:
        raise Error("array children")
    expect_child(array_children[0], 1, 0, 1, False, "array map")
    expect_child(array_children[1], 1, 2, 1, False, "array string")
    if len(nested_type_children(nested_kids, 1, 0)) != 0:
        raise Error("map only keys")
    if (
        not root_is_parent_of(nested_kids, 1, 0)
        or not root_is_parent_of(nested_kids, 1, 1)
        or not root_is_parent_of(nested_kids, 1, 2)
    ):
        raise Error("array root parent")
    if not is_parent_of(nested_kids, 1, 0, 1, 1):
        raise Error("map parent of key")
    if is_parent_of(nested_kids, 1, 0, 1, 2):
        raise Error("map parent of sibling")
    if is_parent_of(nested_kids, 1, 0, 1, 0):
        raise Error("map parent of itself")
    if is_parent_of(nested_kids, 1, 0, 1, 9):
        raise Error("missing nested child")
    try:
        _ = nested_type_children(nested_kids, 1, 2)
    except e:
        if String(e) != "nested parent is not a type":
            raise Error("non-type parent message " + String(e))
    else:
        raise Error("non-type parent accepted")

    var xml_kids = Doc(1, "xml", "xml")
    if xml_kids.insert_xml_element(0, "p") != 0:
        raise Error("parent element clock")
    if xml_kids.insert_xml_text(1, 0, 0, "hi") != 1:
        raise Error("parent xml text clock")
    var fragment_children = type_children(xml_kids)
    if len(fragment_children) != 1:
        raise Error("fragment children")
    expect_child(fragment_children[0], 1, 0, 1, False, "fragment element")
    var element_children = nested_type_children(xml_kids, 1, 0)
    if len(element_children) != 1:
        raise Error("element children")
    expect_child(element_children[0], 1, 1, 1, False, "element xml text")
    var xml_text_children = nested_type_children(xml_kids, 1, 1)
    if len(xml_text_children) != 1:
        raise Error("xml text children")
    expect_child(xml_text_children[0], 1, 2, 2, False, "xml text string")
    if (
        not root_is_parent_of(xml_kids, 1, 0)
        or not root_is_parent_of(xml_kids, 1, 1)
        or not root_is_parent_of(xml_kids, 1, 2)
    ):
        raise Error("xml root parent")
    if not is_parent_of(xml_kids, 1, 0, 1, 1) or not is_parent_of(xml_kids, 1, 0, 1, 2):
        raise Error("element parent")
    if not is_parent_of(xml_kids, 1, 1, 1, 2):
        raise Error("xml text parent of string")
    if is_parent_of(xml_kids, 1, 1, 1, 0):
        raise Error("xml text parent of element")

    var gc_h = Doc(1, gc=False)
    gc_h.apply_update(from_hex("0102010004010474657874016884010001690101010001"))
    expect(gc_h, "i", "0102010004010474657874016884010001690101010001", "gc disabled delete h")
    gc_h.try_gc()
    expect(gc_h, "i", "01020100010104746578740184010001690101010001", "try_gc delete h")

    var gc_hi = Doc(1, gc=False)
    gc_hi.apply_update(from_hex("01010100040104746578740268690101010002"))
    expect(gc_hi, "", "01010100040104746578740268690101010002", "gc disabled delete hi")
    gc_hi.try_gc()
    expect(gc_hi, "", "0101010001010474657874020101010002", "try_gc delete hi")

    var local_h = Doc(1)
    local_h.insert(0, "hi")
    local_h.delete(0, 1)
    expect(local_h, "i", "01020100010104746578740184010001690101010001", "local delete h")
    local_h.try_gc()
    expect(local_h, "i", "01020100010104746578740184010001690101010001", "try_gc local delete h")

    var gc_struct = Doc(1)
    gc_struct.apply_update(from_hex("01010100000300"))
    expect(gc_struct, "", "0101010000030101010003", "gc struct before try_gc")
    gc_struct.try_gc()
    expect(gc_struct, "", "0101010000030101010003", "try_gc gc struct")
    if gc_struct.state(1) != 3 or gc_struct.visible_length() != 0:
        raise Error("try_gc gc state")

    var gc_array = Doc(1, "array", "array", gc=False)
    gc_array.apply_update(
        from_hex("010301000801056172726179017d01880100017d02880101017d030101010101")
    )
    expect(
        gc_array,
        "",
        "010301000801056172726179017d01880100017d02880101017d030101010101",
        "gc disabled array",
    )
    if gc_array.any_length() != 2:
        raise Error("gc disabled array length")
    expect_any(gc_array.get_any(0), 125, 1, "", "gc disabled array 1")
    expect_any(gc_array.get_any(1), 125, 3, "", "gc disabled array 3")
    gc_array.try_gc()
    expect(
        gc_array,
        "",
        "010301000801056172726179017d0181010001880101017d030101010101",
        "try_gc array",
    )
    if gc_array.any_length() != 2:
        raise Error("try_gc array length")
    expect_any(gc_array.get_any(0), 125, 1, "", "try_gc array 1")
    expect_any(gc_array.get_any(1), 125, 3, "", "try_gc array 3")

    var gc_embed = Doc(1, gc=False)
    gc_embed.apply_update(
        from_hex("010201000401047465787401618501000a7b227a223a747275657d0101010101")
    )
    expect(
        gc_embed,
        "a",
        "010201000401047465787401618501000a7b227a223a747275657d0101010101",
        "gc disabled embed",
    )
    gc_embed.try_gc()
    expect(
        gc_embed,
        "a",
        "01020100040104746578740161810100010101010101",
        "try_gc embed",
    )


def check_cases_10() raises:
    var split_hi = Doc(1)
    split_hi.insert(0, "hi")
    split_hi.delete(0, 1)
    var split_one = deleted_structs(split_hi, from_hex("000101010001"))
    if len(split_one) != 1:
        raise Error("deleted h count")
    expect_child(split_one[0], 1, 0, 1, True, "deleted h")
    expect(split_hi, "i", "01020100010104746578740184010001690101010001", "deleted h stays")
    var split_both = deleted_structs(split_hi, from_hex("000101010002"))
    if len(split_both) != 2:
        raise Error("deleted span count")
    expect_child(split_both[0], 1, 0, 1, True, "deleted span head")
    expect_child(split_both[1], 1, 1, 1, False, "deleted span tail")
    expect(split_hi, "i", "01020100010104746578740184010001690101010001", "deleted span stays")

    var gone_hi = Doc(1)
    gone_hi.insert(0, "hi")
    gone_hi.delete(0, 2)
    var gone_span = deleted_structs(gone_hi, from_hex("000101010002"))
    if len(gone_span) != 1:
        raise Error("deleted hi count")
    expect_child(gone_span[0], 1, 0, 2, True, "deleted hi")
    expect(gone_hi, "", "0101010001010474657874020101010002", "deleted hi stays")

    var plain_hi = Doc(1)
    plain_hi.insert(0, "hi")
    var plain_left = deleted_structs(plain_hi, from_hex("000101010001"))
    if len(plain_left) != 1:
        raise Error("unsplit left count")
    expect_child(plain_left[0], 1, 0, 1, False, "unsplit left")
    var plain_right = deleted_structs(plain_hi, from_hex("000101010101"))
    if len(plain_right) != 1:
        raise Error("unsplit right count")
    expect_child(plain_right[0], 1, 1, 1, False, "unsplit right")
    expect(plain_hi, "hi", "010101000401047465787402686900", "unsplit stays")
    var miss_client = deleted_structs(plain_hi, from_hex("000102010001"))
    var miss_clock = deleted_structs(plain_hi, from_hex("000101010501"))
    var miss_empty = deleted_structs(plain_hi, from_hex("0000"))
    if len(miss_client) != 0 or len(miss_clock) != 0 or len(miss_empty) != 0:
        raise Error("unsplit misses")
    expect(plain_hi, "hi", "010101000401047465787402686900", "unsplit misses stay")

    var gc_walk = Doc(1)
    gc_walk.apply_update(from_hex("01010100000300"))
    var gc_hit = deleted_structs(gc_walk, from_hex("000101010001"))
    if len(gc_hit) != 1:
        raise Error("gc deleted count")
    expect_child(gc_hit[0], 1, 0, 3, True, "gc deleted")
    expect(gc_walk, "", "0101010000030101010003", "gc deleted stays")

    var deleted_values = array_doc(1)
    var three_values = List[AnyValue]()
    three_values.append(any_int(1))
    three_values.append(any_int(2))
    three_values.append(any_int(3))
    deleted_values.insert_any(0, three_values)
    deleted_values.delete(1, 1)
    var deleted_mid = deleted_structs(deleted_values, from_hex("000101010101"))
    if len(deleted_mid) != 1:
        raise Error("array deleted count")
    expect_child(deleted_mid[0], 1, 1, 1, True, "array deleted")
    if deleted_values.any_length() != 2:
        raise Error("array deleted length")
    expect_any(deleted_values.get_any(0), 125, 1, "", "array deleted 1")
    expect_any(deleted_values.get_any(1), 125, 3, "", "array deleted 3")
    expect(
        deleted_values,
        "",
        "010301000801056172726179017d0181010001880101017d030101010101",
        "array deleted stays",
    )



def check_v2_array() raises:
    var empty_array = array_doc(1)
    expect_bytes(empty_array.encode_update(), "0000", "v2 empty array v1")
    expect_bytes(empty_array.encode_update_v2(), "00000000000001000000000000", "v2 empty array")
    var empty_array_read = array_doc(2)
    empty_array_read.apply_update_v2(from_hex("00000000000001000000000000"))
    expect(empty_array_read, "", "0000", "v2 empty array apply")

    var one = array_doc(1)
    var one_values = List[AnyValue]()
    one_values.append(any_int(1))
    one.insert_any(0, one_values)
    var one_v1 = String("010101000801056172726179017d0100")
    var one_v2 = String("0000010100000108070561727261790501010001010101007d0100")
    expect(one, "", one_v1, "v2 array one keeps v1")
    expect_bytes(one.encode_update_v2(), one_v2, "v2 array one")
    var one_decoded = decode_update_v2(from_hex(one_v2))
    if len(one_decoded.structs) != 1 or len(one_decoded.deletes) != 0:
        raise Error("v2 array one decode count")
    expect_decode_struct(one_decoded.structs[0], 1, 0, 1, 8, "v2 array one decode")
    expect_bytes(one_decoded.encode_v2(), one_v2, "v2 array one rewrite")
    var one_read = array_doc(3)
    one_read.apply_update_v2(from_hex(one_v2))
    expect(one_read, "", one_v1, "v2 array one apply")
    if one_read.any_length() != 1:
        raise Error("v2 array one apply length")
    expect_value(one_read, 0, 125, 1, "", "v2 array one apply value")
    var one_again = array_doc(4)
    read_update_v2(one_again, from_hex(one_v2))
    expect(one_again, "", one_v1, "read v2 array one")
    expect_vector(
        encode_state_vector_from_update_v2(from_hex(one_v2)),
        "010101",
        "v2 array one vector",
    )
    var one_meta = parse_update_meta_v2(from_hex(one_v2))
    if len(one_meta.from_pairs) != 1 or len(one_meta.to_pairs) != 1:
        raise Error("v2 array one meta count")
    expect_pair(one_meta.from_pairs[0], 1, 0, "v2 array one meta from")
    expect_pair(one_meta.to_pairs[0], 1, 1, "v2 array one meta to")
    expect_event(log_update_v2(from_hex(one_v2)), "struct 1 0 1 8", "log v2 array one")
    expect_bytes(
        one.encode_diff_v2(from_hex("00")),
        one_v2,
        "v2 array one diff empty",
    )
    expect_bytes(
        one.encode_diff_v2(from_hex("010101")),
        "00000000000001000000000000",
        "v2 array one diff covered",
    )
    expect_bytes(
        obfuscate_update_v2(from_hex(one_v2)),
        "0000010100000108070561727261790501010001010101007d0000",
        "obfuscate v2 array one",
    )

    var mixed = array_doc(1)
    var mixed_values = List[AnyValue]()
    mixed_values.append(any_int(1))
    mixed_values.append(any_string("a"))
    mixed_values.append(any_bool(True))
    mixed_values.append(any_null())
    mixed.insert_any(0, mixed_values)
    var mixed_v1 = String("010101000801056172726179047d01770161787e00")
    var mixed_v2 = String("0000010100000108070561727261790501010001040101007d01770161787e00")
    expect(mixed, "", mixed_v1, "v2 array mixed keeps v1")
    expect_bytes(mixed.encode_update_v2(), mixed_v2, "v2 array mixed")
    var mixed_decoded = decode_update_v2(from_hex(mixed_v2))
    if len(mixed_decoded.structs) != 1 or len(mixed_decoded.deletes) != 0:
        raise Error("v2 array mixed decode count")
    expect_decode_struct(mixed_decoded.structs[0], 1, 0, 4, 8, "v2 array mixed decode")
    expect_bytes(mixed_decoded.encode_v2(), mixed_v2, "v2 array mixed rewrite")
    expect_bytes(convert_update_v2_to_v1(from_hex(mixed_v2)), mixed_v1, "convert mixed v2 to v1")
    expect_bytes(convert_update_v1_to_v2(from_hex(mixed_v1)), mixed_v2, "convert mixed v1 to v2")
    var mixed_read = array_doc(5)
    mixed_read.apply_update_v2(from_hex(mixed_v2))
    expect(mixed_read, "", mixed_v1, "v2 array mixed apply")
    if mixed_read.to_json() != "[1,\"a\",true,null]":
        raise Error("v2 array mixed json " + mixed_read.to_json())


def check_v2_array_delete_diff() raises:
    var gone = array_doc(1)
    var gone_values = List[AnyValue]()
    gone_values.append(any_int(1))
    gone_values.append(any_int(2))
    gone_values.append(any_int(3))
    gone.insert_any(0, gone_values)
    gone.delete(1, 1)
    var gone_v1 = String("010301000801056172726179017d0181010001880101017d030101010101")
    var gone_v2 = String(
        "00000241010200020005080081008807056172726179050101000241010103007d017d030101010100"
    )
    expect(gone, "", gone_v1, "v2 array deleted middle keeps v1")
    expect_bytes(gone.encode_update_v2(), gone_v2, "v2 array deleted middle")
    if gone.to_json() != "[1,3]":
        raise Error("v2 array deleted middle json " + gone.to_json())
    var gone_decoded = decode_update_v2(from_hex(gone_v2))
    if len(gone_decoded.structs) != 3 or len(gone_decoded.deletes) != 1:
        raise Error("v2 array deleted middle decode count")
    expect_decode_struct(gone_decoded.structs[0], 1, 0, 1, 8, "v2 array deleted head")
    expect_decode_struct(gone_decoded.structs[1], 1, 1, 1, 1, "v2 array deleted mid")
    expect_decode_struct(gone_decoded.structs[2], 1, 2, 1, 8, "v2 array deleted tail")
    expect_decode_delete(gone_decoded.deletes[0], 1, 1, 1, "v2 array deleted range")
    expect_bytes(gone_decoded.encode_v2(), gone_v2, "v2 array deleted middle rewrite")
    var gone_read = array_doc(6)
    gone_read.apply_update_v2(from_hex(gone_v2))
    expect(gone_read, "", gone_v1, "v2 array deleted middle apply")
    if gone_read.to_json() != "[1,3]":
        raise Error("v2 array deleted middle apply json " + gone_read.to_json())

    var local_delete = array_doc(1)
    var local_values = List[AnyValue]()
    local_values.append(any_int(1))
    local_delete.insert_any(0, local_values)
    local_delete.delete(0, 1)
    expect_bytes(
        local_delete.encode_update(),
        "010101000101056172726179010101010001",
        "v2 array local delete v1",
    )

    var tail = array_doc(1)
    var first = List[AnyValue]()
    first.append(any_int(1))
    tail.insert_any(0, first)
    var tail_vector = tail.encode_state_vector()
    expect_vector(tail_vector, "010101", "v2 array tail vector")
    var second = List[AnyValue]()
    second.append(any_int(2))
    tail.insert_any(1, second)
    var tail_diff = tail.encode_diff_v2(tail_vector)
    expect_bytes(tail_diff, "000002410001000001880100000001010101017d0200", "v2 array tail diff")
    var have_one = array_doc(1)
    have_one.insert_any(0, first)
    have_one.apply_update_v2(tail_diff)
    expect(have_one, "", "010101000801056172726179027d017d0200", "v2 array tail apply")
    expect_bytes(
        have_one.encode_update_v2(),
        "0000010100000108070561727261790501010001020101007d017d0200",
        "v2 array tail full",
    )
    if have_one.to_json() != "[1,2]":
        raise Error("v2 array tail json " + have_one.to_json())


def check_v2_array_merge_convert() raises:
    var left = array_doc(1)
    var left_values = List[AnyValue]()
    left_values.append(any_int(1))
    left.insert_any(0, left_values)
    var right = array_doc(2)
    var right_values = List[AnyValue]()
    right_values.append(any_int(2))
    right.insert_any(0, right_values)
    var merged = merge_updates_v2(pack2(left.encode_update_v2(), right.encode_update_v2()))
    expect_bytes(
        merged,
        "0000020201000001080d0a6172726179617272617945000101000241000201007d0201007d0100",
        "merge v2 array",
    )
    var merged_doc = array_doc(9)
    merged_doc.apply_update_v2(merged)
    if merged_doc.to_json() != "[1,2]":
        raise Error("merge v2 array json " + merged_doc.to_json())
    expect_bytes(
        merged_doc.encode_update(),
        "020102000801056172726179017d020101000801056172726179017d0100",
        "merge v2 array applied",
    )

    expect_bytes(
        convert_update_v1_to_v2(from_hex("0000")),
        "00000000000001000000000000",
        "convert empty array v1 to v2",
    )
    expect_bytes(
        convert_update_v2_to_v1(from_hex("00000000000001000000000000")),
        "0000",
        "convert empty array v2 to v1",
    )
    expect_bytes(
        convert_update_v1_to_v2(from_hex("010101000801056172726179017d0100")),
        "0000010100000108070561727261790501010001010101007d0100",
        "convert array one v1 to v2",
    )
    expect_bytes(
        convert_update_v2_to_v1(from_hex("0000010100000108070561727261790501010001010101007d0100")),
        "010101000801056172726179017d0100",
        "convert array one v2 to v1",
    )
    var hi_v1 = String("010101000401047465787402686900")
    var hi_v2 = String("0000010100000104090674657874686904020101000001010000")
    expect_bytes(convert_update_v1_to_v2(from_hex(hi_v1)), hi_v2, "convert hi stays v2")
    expect_bytes(convert_update_v2_to_v1(from_hex(hi_v2)), hi_v1, "convert hi stays v1")
    var bold_v2 = String(
        "0002000202410102000400050600840086130e74657874626f6c646869626f6c644400020401010000010300787e00"
    )
    expect_bytes(
        convert_update_v2_to_v1(from_hex(bold_v2)),
        "010301000601047465787404626f6c64047472756584010002686986010204626f6c64046e756c6c00",
        "convert bold stays v1",
    )


def check_v2_map() raises:
    var empty_map = map_doc(1)
    expect_bytes(empty_map.encode_update(), "0000", "v2 empty map v1")
    expect_bytes(empty_map.encode_update_v2(), "00000000000001000000000000", "v2 empty map")
    var empty_map_read = map_doc(2)
    empty_map_read.apply_update_v2(from_hex("00000000000001000000000000"))
    expect(empty_map_read, "", "0000", "v2 empty map apply")

    var one = map_doc(1)
    one.map_set("a", any_int(1))
    var one_v1 = String("010101002801036d61700161017d0100")
    var one_v2 = String("000001010000012807046d617061030101010001010101007d0100")
    expect(one, "", one_v1, "v2 map one keeps v1")
    expect_bytes(one.encode_update_v2(), one_v2, "v2 map one")
    expect_any(one.map_get("a"), 125, 1, "", "v2 map one value")
    var one_decoded = decode_update_v2(from_hex(one_v2))
    if len(one_decoded.structs) != 1 or len(one_decoded.deletes) != 0:
        raise Error("v2 map one decode count")
    expect_decode_struct(one_decoded.structs[0], 1, 0, 1, 8, "v2 map one decode")
    expect_bytes(one_decoded.encode_v2(), one_v2, "v2 map one rewrite")
    var one_read = map_doc(3)
    one_read.apply_update_v2(from_hex(one_v2))
    expect(one_read, "", one_v1, "v2 map one apply")
    expect_any(one_read.map_get("a"), 125, 1, "", "v2 map one apply value")
    var one_again = map_doc(4)
    read_update_v2(one_again, from_hex(one_v2))
    expect(one_again, "", one_v1, "read v2 map one")
    expect_any(one_again.map_get("a"), 125, 1, "", "read v2 map one value")
    expect_vector(
        encode_state_vector_from_update_v2(from_hex(one_v2)),
        "010101",
        "v2 map one vector",
    )
    var one_meta = parse_update_meta_v2(from_hex(one_v2))
    if len(one_meta.from_pairs) != 1 or len(one_meta.to_pairs) != 1:
        raise Error("v2 map one meta count")
    expect_pair(one_meta.from_pairs[0], 1, 0, "v2 map one meta from")
    expect_pair(one_meta.to_pairs[0], 1, 1, "v2 map one meta to")
    expect_event(log_update_v2(from_hex(one_v2)), "struct 1 0 1 8", "log v2 map one")
    expect_bytes(
        one.encode_diff_v2(from_hex("00")),
        one_v2,
        "v2 map one diff empty",
    )
    expect_bytes(
        one.encode_diff_v2(from_hex("010101")),
        "00000000000001000000000000",
        "v2 map one diff covered",
    )
    expect_bytes(
        obfuscate_update_v2(from_hex(one_v2)),
        "000001010000012807046d617030030101010001010101007d0000",
        "obfuscate v2 map one",
    )

    var pair = map_doc(1)
    pair.map_set("a", any_int(1))
    pair.map_set("b", any_string("z"))
    var pair_v1 = String("010201002801036d61700161017d012801036d617001620177017a00")
    var pair_v2 = String("00000101000001280d086d6170616d617062030103010101000241000102007d0177017a00")
    expect(pair, "", pair_v1, "v2 map pair keeps v1")
    expect_bytes(pair.encode_update_v2(), pair_v2, "v2 map pair")
    expect_any(pair.map_get("a"), 125, 1, "", "v2 map pair a")
    expect_any(pair.map_get("b"), 119, 0, "z", "v2 map pair b")
    expect_bytes(convert_update_v1_to_v2(from_hex(pair_v1)), pair_v2, "convert map pair v1 to v2")
    expect_bytes(convert_update_v2_to_v1(from_hex(pair_v2)), pair_v1, "convert map pair v2 to v1")
    var pair_read = map_doc(5)
    pair_read.apply_update_v2(from_hex(pair_v2))
    expect(pair_read, "", pair_v1, "v2 map pair apply")
    expect_any(pair_read.map_get("a"), 125, 1, "", "v2 map pair apply a")
    expect_any(pair_read.map_get("b"), 119, 0, "z", "v2 map pair apply b")

    var flag = map_doc(1)
    flag.map_set("a", any_bool(True))
    var flag_v1 = String("010101002801036d61700161017800")
    var flag_v2 = String("000001010000012807046d617061030101010001010101007800")
    expect(flag, "", flag_v1, "v2 map true keeps v1")
    expect_bytes(flag.encode_update_v2(), flag_v2, "v2 map true")
    expect_any(flag.map_get("a"), 120, 1, "", "v2 map true value")
    var flag_read = map_doc(6)
    flag_read.apply_update_v2(from_hex(flag_v2))
    expect(flag_read, "", flag_v1, "v2 map true apply")
    expect_any(flag_read.map_get("a"), 120, 1, "", "v2 map true apply value")


def check_v2_map_delete_diff() raises:
    var overwritten = map_doc(1)
    overwritten.map_set("a", any_int(1))
    overwritten.map_set("a", any_int(2))
    var overwritten_v1 = String("010201002101036d6170016101a80100017d020101010001")
    var overwritten_v2 = String("0000024100010000032100a807046d61706103010101000241000102007d020101010000")
    expect(overwritten, "", overwritten_v1, "v2 map overwrite keeps v1")
    expect_bytes(overwritten.encode_update_v2(), overwritten_v2, "v2 map overwrite")
    expect_any(overwritten.map_get("a"), 125, 2, "", "v2 map overwrite value")
    var overwritten_decoded = decode_update_v2(from_hex(overwritten_v2))
    if len(overwritten_decoded.structs) != 2 or len(overwritten_decoded.deletes) != 1:
        raise Error("v2 map overwrite decode count")
    expect_decode_struct(overwritten_decoded.structs[0], 1, 0, 1, 1, "v2 map overwrite old")
    expect_decode_struct(overwritten_decoded.structs[1], 1, 1, 1, 8, "v2 map overwrite new")
    expect_decode_delete(overwritten_decoded.deletes[0], 1, 0, 1, "v2 map overwrite range")
    expect_bytes(overwritten_decoded.encode_v2(), overwritten_v2, "v2 map overwrite rewrite")
    var overwritten_read = map_doc(7)
    overwritten_read.apply_update_v2(from_hex(overwritten_v2))
    expect(overwritten_read, "", overwritten_v1, "v2 map overwrite apply")
    expect_any(overwritten_read.map_get("a"), 125, 2, "", "v2 map overwrite apply value")

    var gone = map_doc(1)
    gone.map_set("a", any_int(1))
    gone.map_delete("a")
    var gone_v1 = String("010101002101036d61700161010101010001")
    var gone_v2 = String("000001010000012107046d617061030101010001010101000101010000")
    expect(gone, "", gone_v1, "v2 map delete keeps v1")
    expect_bytes(gone.encode_update_v2(), gone_v2, "v2 map delete")
    if gone.map_has("a"):
        raise Error("v2 map delete has")
    var gone_decoded = decode_update_v2(from_hex(gone_v2))
    if len(gone_decoded.structs) != 1 or len(gone_decoded.deletes) != 1:
        raise Error("v2 map delete decode count")
    expect_decode_struct(gone_decoded.structs[0], 1, 0, 1, 1, "v2 map delete struct")
    expect_decode_delete(gone_decoded.deletes[0], 1, 0, 1, "v2 map delete range")
    expect_bytes(gone_decoded.encode_v2(), gone_v2, "v2 map delete rewrite")
    var gone_read = map_doc(8)
    gone_read.apply_update_v2(from_hex(gone_v2))
    expect(gone_read, "", gone_v1, "v2 map delete apply")
    if gone_read.map_has("a"):
        raise Error("v2 map delete apply has")

    var tail = map_doc(1)
    tail.map_set("a", any_int(1))
    var tail_vector = tail.encode_state_vector()
    expect_vector(tail_vector, "010101", "v2 map tail vector")
    tail.map_set("b", any_int(2))
    var tail_diff = tail.encode_diff_v2(tail_vector)
    expect_bytes(tail_diff, "000001010000012807046d617062030101010001010101017d0200", "v2 map tail diff")
    var have_one = map_doc(1)
    have_one.map_set("a", any_int(1))
    have_one.apply_update_v2(tail_diff)
    expect(
        have_one,
        "",
        "010201002801036d61700161017d012801036d61700162017d0200",
        "v2 map tail apply",
    )
    expect_bytes(
        have_one.encode_update_v2(),
        "00000101000001280d086d6170616d617062030103010101000241000102007d017d0200",
        "v2 map tail full",
    )
    expect_any(have_one.map_get("a"), 125, 1, "", "v2 map tail a")
    expect_any(have_one.map_get("b"), 125, 2, "", "v2 map tail b")


def check_v2_map_merge_convert() raises:
    var left = map_doc(1)
    left.map_set("a", any_int(1))
    var right = map_doc(2)
    right.map_set("b", any_int(2))
    var merged = merge_updates_v2(pack2(left.encode_update_v2(), right.encode_update_v2()))
    expect_bytes(
        merged,
        "0000020201000001280d086d6170626d617061030103010101000241000201007d0201007d0100",
        "merge v2 map",
    )
    var merged_doc = map_doc(9)
    merged_doc.apply_update_v2(merged)
    expect_any(merged_doc.map_get("a"), 125, 1, "", "merge v2 map a")
    expect_any(merged_doc.map_get("b"), 125, 2, "", "merge v2 map b")
    expect_bytes(
        merged_doc.encode_update(),
        "020102002801036d61700162017d020101002801036d61700161017d0100",
        "merge v2 map applied",
    )

    expect_bytes(
        convert_update_v1_to_v2(from_hex("0000")),
        "00000000000001000000000000",
        "convert empty map v1 to v2",
    )
    expect_bytes(
        convert_update_v2_to_v1(from_hex("00000000000001000000000000")),
        "0000",
        "convert empty map v2 to v1",
    )
    expect_bytes(
        convert_update_v1_to_v2(from_hex("010101002801036d61700161017d0100")),
        "000001010000012807046d617061030101010001010101007d0100",
        "convert map one v1 to v2",
    )
    expect_bytes(
        convert_update_v2_to_v1(from_hex("000001010000012807046d617061030101010001010101007d0100")),
        "010101002801036d61700161017d0100",
        "convert map one v2 to v1",
    )
    var hi_v1 = String("010101000401047465787402686900")
    var hi_v2 = String("0000010100000104090674657874686904020101000001010000")
    expect_bytes(convert_update_v1_to_v2(from_hex(hi_v1)), hi_v2, "convert hi stays v2 after map")
    expect_bytes(convert_update_v2_to_v1(from_hex(hi_v2)), hi_v1, "convert hi stays v1 after map")
    var array_v1 = String("010101000801056172726179017d0100")
    var array_v2 = String("0000010100000108070561727261790501010001010101007d0100")
    expect_bytes(convert_update_v1_to_v2(from_hex(array_v1)), array_v2, "convert array stays v2 after map")
    expect_bytes(convert_update_v2_to_v1(from_hex(array_v2)), array_v1, "convert array stays v1 after map")
    var gc = decode_update(from_hex("01010100000300"))
    if len(gc.structs) != 1 or len(gc.deletes) != 0:
        raise Error("gc stays after map")
    expect_bytes(gc.encode(), "01010100000300", "gc round trip after map")


def check_v2_binary() raises:
    var one = array_doc(1)
    one.insert_bytes(0, from_hex("0405"))
    var one_v1 = String("01010100030105617272617902040500")
    var one_v2 = String("000001010000010307056172726179050101000001010002040500")
    expect(one, "", one_v1, "v2 array binary keeps v1")
    expect_bytes(one.encode_update_v2(), one_v2, "v2 array binary")
    expect_bytes(one.get_bytes(0), "0405", "v2 array binary bytes")
    var one_decoded = decode_update_v2(from_hex(one_v2))
    if len(one_decoded.structs) != 1 or len(one_decoded.deletes) != 0:
        raise Error("v2 array binary decode count")
    expect_decode_struct(one_decoded.structs[0], 1, 0, 1, 3, "v2 array binary decode")
    expect_bytes(one_decoded.encode_v2(), one_v2, "v2 array binary rewrite")
    var one_read = array_doc(3)
    one_read.apply_update_v2(from_hex(one_v2))
    expect(one_read, "", one_v1, "v2 array binary apply")
    expect_bytes(one_read.get_bytes(0), "0405", "v2 array binary apply bytes")
    var one_again = array_doc(4)
    read_update_v2(one_again, from_hex(one_v2))
    expect(one_again, "", one_v1, "read v2 array binary")
    expect_bytes(one_again.get_bytes(0), "0405", "read v2 array binary bytes")
    expect_vector(
        encode_state_vector_from_update_v2(from_hex(one_v2)),
        "010101",
        "v2 array binary vector",
    )
    var one_meta = parse_update_meta_v2(from_hex(one_v2))
    if len(one_meta.from_pairs) != 1 or len(one_meta.to_pairs) != 1:
        raise Error("v2 array binary meta count")
    expect_pair(one_meta.from_pairs[0], 1, 0, "v2 array binary meta from")
    expect_pair(one_meta.to_pairs[0], 1, 1, "v2 array binary meta to")
    expect_event(log_update_v2(from_hex(one_v2)), "struct 1 0 1 3", "log v2 array binary")
    expect_bytes(
        one.encode_diff_v2(from_hex("00")),
        one_v2,
        "v2 array binary diff empty",
    )
    expect_bytes(
        one.encode_diff_v2(from_hex("010101")),
        "00000000000001000000000000",
        "v2 array binary diff covered",
    )
    expect_bytes(
        obfuscate_update_v2(from_hex(one_v2)),
        "0000010100000103070561727261790501010000010100010000",
        "obfuscate v2 array binary",
    )
    expect_bytes(convert_update_v1_to_v2(from_hex(one_v1)), one_v2, "convert array binary v1 to v2")
    expect_bytes(convert_update_v2_to_v1(from_hex(one_v2)), one_v1, "convert array binary v2 to v1")


def check_v2_binary_map() raises:
    var one = map_doc(1)
    one.map_set_bytes("a", from_hex("0405"))
    var one_v1 = String("010101002301036d6170016102040500")
    var one_v2 = String("000001010000012307046d61706103010101000001010002040500")
    expect(one, "", one_v1, "v2 map binary keeps v1")
    expect_bytes(one.encode_update_v2(), one_v2, "v2 map binary")
    expect_bytes(one.map_get_bytes("a"), "0405", "v2 map binary bytes")
    var one_decoded = decode_update_v2(from_hex(one_v2))
    if len(one_decoded.structs) != 1 or len(one_decoded.deletes) != 0:
        raise Error("v2 map binary decode count")
    expect_decode_struct(one_decoded.structs[0], 1, 0, 1, 3, "v2 map binary decode")
    expect_bytes(one_decoded.encode_v2(), one_v2, "v2 map binary rewrite")
    var one_read = map_doc(3)
    one_read.apply_update_v2(from_hex(one_v2))
    expect(one_read, "", one_v1, "v2 map binary apply")
    expect_bytes(one_read.map_get_bytes("a"), "0405", "v2 map binary apply bytes")
    var one_again = map_doc(4)
    read_update_v2(one_again, from_hex(one_v2))
    expect(one_again, "", one_v1, "read v2 map binary")
    expect_bytes(one_again.map_get_bytes("a"), "0405", "read v2 map binary bytes")
    expect_vector(
        encode_state_vector_from_update_v2(from_hex(one_v2)),
        "010101",
        "v2 map binary vector",
    )
    var one_meta = parse_update_meta_v2(from_hex(one_v2))
    if len(one_meta.from_pairs) != 1 or len(one_meta.to_pairs) != 1:
        raise Error("v2 map binary meta count")
    expect_pair(one_meta.from_pairs[0], 1, 0, "v2 map binary meta from")
    expect_pair(one_meta.to_pairs[0], 1, 1, "v2 map binary meta to")
    expect_event(log_update_v2(from_hex(one_v2)), "struct 1 0 1 3", "log v2 map binary")
    expect_bytes(
        one.encode_diff_v2(from_hex("00")),
        one_v2,
        "v2 map binary diff empty",
    )
    expect_bytes(
        one.encode_diff_v2(from_hex("010101")),
        "00000000000001000000000000",
        "v2 map binary diff covered",
    )
    expect_bytes(
        obfuscate_update_v2(from_hex(one_v2)),
        "000001010000012307046d617030030101010000010100010000",
        "obfuscate v2 map binary",
    )
    expect_bytes(convert_update_v1_to_v2(from_hex(one_v1)), one_v2, "convert map binary v1 to v2")
    expect_bytes(convert_update_v2_to_v1(from_hex(one_v2)), one_v1, "convert map binary v2 to v1")


def check_v2_binary_mixed_diff() raises:
    var mixed = array_doc(1)
    mixed.insert_bytes(0, from_hex("0405"))
    var one_int = List[AnyValue]()
    one_int.append(any_int(1))
    mixed.insert_any(1, one_int)
    var mixed_v1 = String("010201000301056172726179020405880100017d0100")
    var mixed_v2 = String("000002410001000003030088070561727261790501010001010102000204057d0100")
    expect(mixed, "", mixed_v1, "v2 array binary mixed keeps v1")
    expect_bytes(mixed.encode_update_v2(), mixed_v2, "v2 array binary mixed")
    expect_bytes(mixed.get_bytes(0), "0405", "v2 array binary mixed bytes")
    expect_value(mixed, 1, 125, 1, "", "v2 array binary mixed int")
    var mixed_decoded = decode_update_v2(from_hex(mixed_v2))
    if len(mixed_decoded.structs) != 2 or len(mixed_decoded.deletes) != 0:
        raise Error("v2 array binary mixed decode count")
    expect_decode_struct(mixed_decoded.structs[0], 1, 0, 1, 3, "v2 array binary mixed first")
    expect_decode_struct(mixed_decoded.structs[1], 1, 1, 1, 8, "v2 array binary mixed second")
    expect_bytes(mixed_decoded.encode_v2(), mixed_v2, "v2 array binary mixed rewrite")
    var mixed_read = array_doc(5)
    mixed_read.apply_update_v2(from_hex(mixed_v2))
    expect(mixed_read, "", mixed_v1, "v2 array binary mixed apply")
    expect_bytes(mixed_read.get_bytes(0), "0405", "v2 array binary mixed apply bytes")
    expect_value(mixed_read, 1, 125, 1, "", "v2 array binary mixed apply int")
    expect_bytes(convert_update_v1_to_v2(from_hex(mixed_v1)), mixed_v2, "convert mixed binary v1 to v2")
    expect_bytes(convert_update_v2_to_v1(from_hex(mixed_v2)), mixed_v1, "convert mixed binary v2 to v1")

    var gone = array_doc(1)
    gone.insert_bytes(0, from_hex("0102"))
    gone.delete(0, 1)
    var gone_v1 = String("010101000101056172726179010101010001")
    var gone_v2 = String("0000010100000101070561727261790501010001010101000101010000")
    expect(gone, "", gone_v1, "v2 array binary delete keeps v1")
    expect_bytes(gone.encode_update_v2(), gone_v2, "v2 array binary delete")
    if gone.any_length() != 0:
        raise Error("v2 array binary delete length")
    var gone_decoded = decode_update_v2(from_hex(gone_v2))
    if len(gone_decoded.structs) != 1 or len(gone_decoded.deletes) != 1:
        raise Error("v2 array binary delete decode count")
    expect_decode_struct(gone_decoded.structs[0], 1, 0, 1, 1, "v2 array binary delete struct")
    expect_decode_delete(gone_decoded.deletes[0], 1, 0, 1, "v2 array binary delete range")
    expect_bytes(gone_decoded.encode_v2(), gone_v2, "v2 array binary delete rewrite")
    var gone_read = array_doc(6)
    gone_read.apply_update_v2(from_hex(gone_v2))
    expect(gone_read, "", gone_v1, "v2 array binary delete apply")
    if gone_read.any_length() != 0:
        raise Error("v2 array binary delete apply length")

    var tail = array_doc(1)
    tail.insert_bytes(0, from_hex("0405"))
    var tail_vector = tail.encode_state_vector()
    expect_vector(tail_vector, "010101", "v2 array binary tail vector")
    tail.insert_any(1, one_int)
    var tail_diff = tail.encode_diff_v2(tail_vector)
    expect_bytes(tail_diff, "000002410001000001880100000001010101017d0100", "v2 array binary tail diff")
    var have_bytes = array_doc(1)
    have_bytes.insert_bytes(0, from_hex("0405"))
    have_bytes.apply_update_v2(tail_diff)
    expect(have_bytes, "", mixed_v1, "v2 array binary tail apply")
    expect_bytes(have_bytes.encode_update_v2(), mixed_v2, "v2 array binary tail full")
    expect_bytes(have_bytes.get_bytes(0), "0405", "v2 array binary tail bytes")
    expect_value(have_bytes, 1, 125, 1, "", "v2 array binary tail int")


def check_v2_binary_merge() raises:
    var left = array_doc(1)
    left.insert_bytes(0, from_hex("0405"))
    var right = array_doc(2)
    right.insert_bytes(0, from_hex("06"))
    var merged = merge_updates_v2(pack2(left.encode_update_v2(), right.encode_update_v2()))
    expect_bytes(
        merged,
        "0000020201000001030d0a617272617961727261794500010100000201000106010002040500",
        "merge v2 array binary",
    )
    var merged_doc = array_doc(9)
    merged_doc.apply_update_v2(merged)
    expect_bytes(merged_doc.get_bytes(0), "0405", "merge v2 array binary first")
    expect_bytes(merged_doc.get_bytes(1), "06", "merge v2 array binary second")
    expect_bytes(
        merged_doc.encode_update(),
        "0201020003010561727261790106010100030105617272617902040500",
        "merge v2 array binary applied",
    )
    var hi_v1 = String("010101000401047465787402686900")
    var hi_v2 = String("0000010100000104090674657874686904020101000001010000")
    expect_bytes(convert_update_v1_to_v2(from_hex(hi_v1)), hi_v2, "convert hi stays v2 after binary")
    expect_bytes(convert_update_v2_to_v1(from_hex(hi_v2)), hi_v1, "convert hi stays v1 after binary")
    var array_v1 = String("010101000801056172726179017d0100")
    var array_v2 = String("0000010100000108070561727261790501010001010101007d0100")
    expect_bytes(convert_update_v1_to_v2(from_hex(array_v1)), array_v2, "convert array stays v2 after binary")
    expect_bytes(convert_update_v2_to_v1(from_hex(array_v2)), array_v1, "convert array stays v1 after binary")
    var map_v1 = String("010101002801036d61700161017d0100")
    var map_v2 = String("000001010000012807046d617061030101010001010101007d0100")
    expect_bytes(convert_update_v1_to_v2(from_hex(map_v1)), map_v2, "convert map stays v2 after binary")
    expect_bytes(convert_update_v2_to_v1(from_hex(map_v2)), map_v1, "convert map stays v1 after binary")
    var gc = decode_update(from_hex("01010100000300"))
    if len(gc.structs) != 1 or len(gc.deletes) != 0:
        raise Error("gc stays after binary")
    expect_bytes(gc.encode(), "01010100000300", "gc round trip after binary")



def check_v2_json() raises:
    var hi = array_doc(1)
    var hi_values = List[String]()
    hi_values.append("\"hi\"")
    hi.insert_json(0, hi_values)
    var hi_v1 = String("01010100020105617272617901042268692200")
    var hi_v2 = String("00000101000001020c096172726179226869220504010100010101010000")
    expect(hi, "", hi_v1, "v2 json hi keeps v1")
    expect_bytes(hi.encode_update_v2(), hi_v2, "v2 json hi")
    var hi_decoded = decode_update_v2(from_hex(hi_v2))
    if len(hi_decoded.structs) != 1 or len(hi_decoded.deletes) != 0:
        raise Error("v2 json hi decode count")
    expect_decode_struct(hi_decoded.structs[0], 1, 0, 1, 2, "v2 json hi decode")
    expect_bytes(hi_decoded.encode_v2(), hi_v2, "v2 json hi rewrite")
    var hi_read = array_doc(3)
    hi_read.apply_update_v2(from_hex(hi_v2))
    expect(hi_read, "", hi_v1, "v2 json hi apply")
    if hi_read.any_length() != 1:
        raise Error("v2 json hi apply length")
    expect_json(hi_read, 0, "\"hi\"", "v2 json hi apply value")
    var hi_again = array_doc(4)
    read_update_v2(hi_again, from_hex(hi_v2))
    expect(hi_again, "", hi_v1, "read v2 json hi")
    expect_json(hi_again, 0, "\"hi\"", "read v2 json hi value")
    expect_vector(
        encode_state_vector_from_update_v2(from_hex(hi_v2)),
        "010101",
        "v2 json hi vector",
    )
    var hi_meta = parse_update_meta_v2(from_hex(hi_v2))
    if len(hi_meta.from_pairs) != 1 or len(hi_meta.to_pairs) != 1:
        raise Error("v2 json hi meta count")
    expect_pair(hi_meta.from_pairs[0], 1, 0, "v2 json hi meta from")
    expect_pair(hi_meta.to_pairs[0], 1, 1, "v2 json hi meta to")
    expect_event(log_update_v2(from_hex(hi_v2)), "struct 1 0 1 2", "log v2 json hi")
    expect_bytes(
        hi.encode_diff_v2(from_hex("00")),
        hi_v2,
        "v2 json hi diff empty",
    )
    expect_bytes(
        hi.encode_diff_v2(from_hex("010101")),
        "00000000000001000000000000",
        "v2 json hi diff covered",
    )
    expect_bytes(
        obfuscate_update_v2(from_hex(hi_v2)),
        "000001010000010209066172726179300501010100010101010000",
        "obfuscate v2 json hi",
    )
    expect_bytes(convert_update_v1_to_v2(from_hex(hi_v1)), hi_v2, "convert json hi v1 to v2")
    expect_bytes(convert_update_v2_to_v1(from_hex(hi_v2)), hi_v1, "convert json hi v2 to v1")

    var pair = array_doc(1)
    var pair_values = List[String]()
    pair_values.append("1")
    pair_values.append("2")
    pair.insert_json(0, pair_values)
    var pair_v1 = String("010101000201056172726179020131013200")
    var pair_v2 = String("00000101000001020b0761727261793132054100010100010201010000")
    expect(pair, "", pair_v1, "v2 json pair keeps v1")
    expect_bytes(pair.encode_update_v2(), pair_v2, "v2 json pair")
    var pair_decoded = decode_update_v2(from_hex(pair_v2))
    if len(pair_decoded.structs) != 1 or len(pair_decoded.deletes) != 0:
        raise Error("v2 json pair decode count")
    expect_decode_struct(pair_decoded.structs[0], 1, 0, 2, 2, "v2 json pair decode")
    expect_bytes(pair_decoded.encode_v2(), pair_v2, "v2 json pair rewrite")
    var pair_read = array_doc(5)
    pair_read.apply_update_v2(from_hex(pair_v2))
    expect(pair_read, "", pair_v1, "v2 json pair apply")
    if pair_read.any_length() != 2:
        raise Error("v2 json pair apply length")
    expect_json(pair_read, 0, "1", "v2 json pair apply 0")
    expect_json(pair_read, 1, "2", "v2 json pair apply 1")
    expect_vector(
        encode_state_vector_from_update_v2(from_hex(pair_v2)),
        "010102",
        "v2 json pair vector",
    )
    var pair_meta = parse_update_meta_v2(from_hex(pair_v2))
    if len(pair_meta.from_pairs) != 1 or len(pair_meta.to_pairs) != 1:
        raise Error("v2 json pair meta count")
    expect_pair(pair_meta.from_pairs[0], 1, 0, "v2 json pair meta from")
    expect_pair(pair_meta.to_pairs[0], 1, 2, "v2 json pair meta to")
    expect_event(log_update_v2(from_hex(pair_v2)), "struct 1 0 2 2", "log v2 json pair")
    expect_bytes(
        obfuscate_update_v2(from_hex(pair_v2)),
        "00000101000001020b0761727261793030054100010100010201010000",
        "obfuscate v2 json pair",
    )
    expect_bytes(convert_update_v1_to_v2(from_hex(pair_v1)), pair_v2, "convert json pair v1 to v2")
    expect_bytes(convert_update_v2_to_v1(from_hex(pair_v2)), pair_v1, "convert json pair v2 to v1")

    var merged = array_doc(1)
    var json_one = List[String]()
    json_one.append("1")
    var json_two = List[String]()
    json_two.append("2")
    merged.insert_json(0, json_one)
    merged.insert_json(1, json_two)
    expect(merged, "", pair_v1, "v2 json merge keeps v1")
    expect_bytes(merged.encode_update_v2(), pair_v2, "v2 json merge")
    expect_json(merged, 0, "1", "v2 json merge 0")
    expect_json(merged, 1, "2", "v2 json merge 1")


def check_v2_json_values() raises:
    var undef = array_doc(1)
    var undef_values = List[String]()
    undef_values.append("undefined")
    undef.insert_json(0, undef_values)
    var undef_v1 = String("0101010002010561727261790109756e646566696e656400")
    var undef_v2 = String("0000010100000102110e6172726179756e646566696e65640509010100010101010000")
    expect(undef, "", undef_v1, "v2 json undefined keeps v1")
    expect_bytes(undef.encode_update_v2(), undef_v2, "v2 json undefined")
    var undef_decoded = decode_update_v2(from_hex(undef_v2))
    if len(undef_decoded.structs) != 1 or len(undef_decoded.deletes) != 0:
        raise Error("v2 json undefined decode count")
    expect_decode_struct(undef_decoded.structs[0], 1, 0, 1, 2, "v2 json undefined decode")
    expect_bytes(undef_decoded.encode_v2(), undef_v2, "v2 json undefined rewrite")
    var undef_read = array_doc(3)
    undef_read.apply_update_v2(from_hex(undef_v2))
    expect(undef_read, "", undef_v1, "v2 json undefined apply")
    expect_json(undef_read, 0, "undefined", "v2 json undefined apply value")
    expect_bytes(convert_update_v1_to_v2(from_hex(undef_v1)), undef_v2, "convert json undefined v1 to v2")
    expect_bytes(convert_update_v2_to_v1(from_hex(undef_v2)), undef_v1, "convert json undefined v2 to v1")

    var obj = array_doc(1)
    var obj_values = List[String]()
    var obj_text = String("{\"a\":1}")
    obj_values.append(obj_text)
    obj.insert_json(0, obj_values)
    var obj_v1 = String("01010100020105617272617901077b2261223a317d00")
    var obj_v2 = String("00000101000001020f0c61727261797b2261223a317d0507010100010101010000")
    expect(obj, "", obj_v1, "v2 json object keeps v1")
    expect_bytes(obj.encode_update_v2(), obj_v2, "v2 json object")
    var obj_decoded = decode_update_v2(from_hex(obj_v2))
    if len(obj_decoded.structs) != 1 or len(obj_decoded.deletes) != 0:
        raise Error("v2 json object decode count")
    expect_decode_struct(obj_decoded.structs[0], 1, 0, 1, 2, "v2 json object decode")
    expect_bytes(obj_decoded.encode_v2(), obj_v2, "v2 json object rewrite")
    var obj_read = array_doc(4)
    obj_read.apply_update_v2(from_hex(obj_v2))
    expect(obj_read, "", obj_v1, "v2 json object apply")
    expect_json(obj_read, 0, obj_text, "v2 json object apply value")
    expect_bytes(convert_update_v1_to_v2(from_hex(obj_v1)), obj_v2, "convert json object v1 to v2")
    expect_bytes(convert_update_v2_to_v1(from_hex(obj_v2)), obj_v1, "convert json object v2 to v1")

    var one = array_doc(1)
    var one_values = List[String]()
    one_values.append("1")
    one.insert_json(0, one_values)
    var one_v1 = String("01010100020105617272617901013100")
    var one_v2 = String("000001010000010209066172726179310501010100010101010000")
    expect(one, "", one_v1, "v2 json one keeps v1")
    expect_bytes(one.encode_update_v2(), one_v2, "v2 json one")
    var one_decoded = decode_update_v2(from_hex(one_v2))
    expect_decode_struct(one_decoded.structs[0], 1, 0, 1, 2, "v2 json one decode")
    expect_bytes(one_decoded.encode_v2(), one_v2, "v2 json one rewrite")
    expect_bytes(convert_update_v1_to_v2(from_hex(one_v1)), one_v2, "convert json one v1 to v2")
    expect_bytes(convert_update_v2_to_v1(from_hex(one_v2)), one_v1, "convert json one v2 to v1")


def check_v2_json_delete_diff() raises:
    var gone = array_doc(1)
    var gone_values = List[String]()
    gone_values.append("1")
    gone_values.append("2")
    gone.insert_json(0, gone_values)
    gone.delete(0, 1)
    var gone_v1 = String("010201000101056172726179018201000101320101010001")
    var gone_v2 = String("000002410001000003010082090661727261793205010101000241000102000101010000")
    expect(gone, "", gone_v1, "v2 json delete keeps v1")
    expect_bytes(gone.encode_update_v2(), gone_v2, "v2 json delete")
    if gone.any_length() != 1:
        raise Error("v2 json delete length")
    expect_json(gone, 0, "2", "v2 json delete value")
    var gone_decoded = decode_update_v2(from_hex(gone_v2))
    if len(gone_decoded.structs) != 2 or len(gone_decoded.deletes) != 1:
        raise Error("v2 json delete decode count")
    expect_decode_struct(gone_decoded.structs[0], 1, 0, 1, 1, "v2 json delete head")
    expect_decode_struct(gone_decoded.structs[1], 1, 1, 1, 2, "v2 json delete tail")
    expect_decode_delete(gone_decoded.deletes[0], 1, 0, 1, "v2 json delete range")
    expect_bytes(gone_decoded.encode_v2(), gone_v2, "v2 json delete rewrite")
    var gone_read = array_doc(6)
    gone_read.apply_update_v2(from_hex(gone_v2))
    expect(gone_read, "", gone_v1, "v2 json delete apply")
    if gone_read.any_length() != 1:
        raise Error("v2 json delete apply length")
    expect_json(gone_read, 0, "2", "v2 json delete apply value")
    expect_event(
        log_update_v2(from_hex(gone_v2)),
        "struct 1 0 1 1\nstruct 1 1 1 2\ndelete 1 0 1",
        "log v2 json delete",
    )
    expect_bytes(convert_update_v1_to_v2(from_hex(gone_v1)), gone_v2, "convert json delete v1 to v2")
    expect_bytes(convert_update_v2_to_v1(from_hex(gone_v2)), gone_v1, "convert json delete v2 to v1")

    var local_delete = array_doc(1)
    var local_values = List[String]()
    local_values.append("1")
    local_values.append("2")
    local_delete.insert_json(0, local_values)
    local_delete.delete(0, 1)
    expect_bytes(
        local_delete.encode_update(),
        gone_v1,
        "v2 json local delete v1",
    )

    var mixed = array_doc(1)
    var mixed_values = List[String]()
    mixed_values.append("1")
    mixed_values.append("2")
    mixed.insert_json(0, mixed_values)
    var letter = List[AnyValue]()
    letter.append(any_string("X"))
    mixed.insert_any(1, letter)
    var mixed_v1 = String("010301000201056172726179010131820100010132c8010001010177015800")
    var mixed_v2 = String("000002410202010001020502008200c80b076172726179313205410001010002410101030077015800")
    expect(mixed, "", mixed_v1, "v2 json then any keeps v1")
    expect_bytes(mixed.encode_update_v2(), mixed_v2, "v2 json then any")
    if mixed.any_length() != 3:
        raise Error("v2 json then any length")
    expect_json(mixed, 0, "1", "v2 json then any 0")
    expect_value(mixed, 1, 119, 0, "X", "v2 json then any string")
    expect_json(mixed, 2, "2", "v2 json then any 2")
    var mixed_decoded = decode_update_v2(from_hex(mixed_v2))
    if len(mixed_decoded.structs) != 3 or len(mixed_decoded.deletes) != 0:
        raise Error("v2 json then any decode count")
    expect_decode_struct(mixed_decoded.structs[0], 1, 0, 1, 2, "v2 json then any first")
    expect_decode_struct(mixed_decoded.structs[1], 1, 1, 1, 2, "v2 json then any mid")
    expect_decode_struct(mixed_decoded.structs[2], 1, 2, 1, 8, "v2 json then any last")
    expect_bytes(mixed_decoded.encode_v2(), mixed_v2, "v2 json then any rewrite")
    var mixed_read = array_doc(7)
    mixed_read.apply_update_v2(from_hex(mixed_v2))
    expect(mixed_read, "", mixed_v1, "v2 json then any apply")
    expect_json(mixed_read, 0, "1", "v2 json then any apply 0")
    expect_value(mixed_read, 1, 119, 0, "X", "v2 json then any apply string")
    expect_json(mixed_read, 2, "2", "v2 json then any apply 2")
    expect_bytes(convert_update_v1_to_v2(from_hex(mixed_v1)), mixed_v2, "convert json then any v1 to v2")
    expect_bytes(convert_update_v2_to_v1(from_hex(mixed_v2)), mixed_v1, "convert json then any v2 to v1")

    var tail = array_doc(1)
    var first = List[String]()
    first.append("1")
    tail.insert_json(0, first)
    var tail_vector = tail.encode_state_vector()
    expect_vector(tail_vector, "010101", "v2 json tail vector")
    var second = List[String]()
    second.append("2")
    tail.insert_json(1, second)
    var pair_v1 = String("010101000201056172726179020131013200")
    var pair_v2 = String("00000101000001020b0761727261793132054100010100010201010000")
    var tail_diff = tail.encode_diff_v2(tail_vector)
    expect_bytes(tail_diff, "00000241000100000182030132010000010101010100", "v2 json tail diff")
    var have_one = array_doc(1)
    have_one.insert_json(0, first)
    have_one.apply_update_v2(tail_diff)
    expect(have_one, "", pair_v1, "v2 json tail apply")
    expect_bytes(have_one.encode_update_v2(), pair_v2, "v2 json tail full")
    expect_json(have_one, 0, "1", "v2 json tail apply 0")
    expect_json(have_one, 1, "2", "v2 json tail apply 1")
    var pair_doc = array_doc(1)
    var pair_values = List[String]()
    pair_values.append("1")
    pair_values.append("2")
    pair_doc.insert_json(0, pair_values)
    expect_bytes(
        pair_doc.encode_diff_v2(from_hex("010101")),
        "00000241000100000182030132010000010101010100",
        "v2 json pair tail from clock 1",
    )


def check_v2_json_merge_convert() raises:
    var left = array_doc(1)
    var left_values = List[String]()
    left_values.append("1")
    left.insert_json(0, left_values)
    var right = array_doc(2)
    var right_values = List[String]()
    right_values.append("2")
    right.insert_json(0, right_values)
    var right_v1 = String("01010200020105617272617901013200")
    var right_v2 = String("000001020000010209066172726179320501010100010101010000")
    expect(right, "", right_v1, "v2 json client 2 keeps v1")
    expect_bytes(right.encode_update_v2(), right_v2, "v2 json client 2")
    var merged = merge_updates_v2(pack2(left.encode_update_v2(), right.encode_update_v2()))
    expect_bytes(
        merged,
        "000002020100000102110c61727261793261727261793105010501010100024100020100010000",
        "merge v2 json",
    )
    var merged_doc = array_doc(9)
    merged_doc.apply_update_v2(merged)
    expect_json(merged_doc, 0, "1", "merge v2 json 0")
    expect_json(merged_doc, 1, "2", "merge v2 json 1")
    expect_bytes(
        merged_doc.encode_update(),
        "020102000201056172726179010132010100020105617272617901013100",
        "merge v2 json applied",
    )

    var hi_v1 = String("010101000401047465787402686900")
    var hi_v2 = String("0000010100000104090674657874686904020101000001010000")
    expect_bytes(convert_update_v1_to_v2(from_hex(hi_v1)), hi_v2, "convert hi stays v2 after json")
    expect_bytes(convert_update_v2_to_v1(from_hex(hi_v2)), hi_v1, "convert hi stays v1 after json")
    var array_v1 = String("010101000801056172726179017d0100")
    var array_v2 = String("0000010100000108070561727261790501010001010101007d0100")
    expect_bytes(convert_update_v1_to_v2(from_hex(array_v1)), array_v2, "convert array stays v2 after json")
    expect_bytes(convert_update_v2_to_v1(from_hex(array_v2)), array_v1, "convert array stays v1 after json")
    var map_v1 = String("010101002801036d61700161017d0100")
    var map_v2 = String("000001010000012807046d617061030101010001010101007d0100")
    expect_bytes(convert_update_v1_to_v2(from_hex(map_v1)), map_v2, "convert map stays v2 after json")
    expect_bytes(convert_update_v2_to_v1(from_hex(map_v2)), map_v1, "convert map stays v1 after json")
    var binary_v1 = String("01010100030105617272617902040500")
    var binary_v2 = String("000001010000010307056172726179050101000001010002040500")
    expect_bytes(convert_update_v1_to_v2(from_hex(binary_v1)), binary_v2, "convert binary stays v2 after json")
    expect_bytes(convert_update_v2_to_v1(from_hex(binary_v2)), binary_v1, "convert binary stays v1 after json")
    var gc = decode_update(from_hex("01010100000300"))
    if len(gc.structs) != 1 or len(gc.deletes) != 0:
        raise Error("gc stays after json")
    expect_bytes(gc.encode(), "01010100000300", "gc round trip after json")



def check_v2_xml() raises:
    var empty_xml = Doc(1, "xml", "xml")
    expect_bytes(empty_xml.encode_update(), "0000", "v2 empty xml v1")
    expect_bytes(empty_xml.encode_update_v2(), "00000000000001000000000000", "v2 empty xml")
    var empty_xml_read = Doc(2, "xml", "xml")
    empty_xml_read.apply_update_v2(from_hex("00000000000001000000000000"))
    expect(empty_xml_read, "", "0000", "v2 empty xml apply")

    var one = Doc(1, "xml", "xml")
    _ = one.insert_xml_element(0, "p")
    var one_v1 = String("01010100070103786d6c03017000")
    var one_v2 = String("0001000101000001070704786d6c700301010101030001010000")
    expect(one, "<p></p>", one_v1, "v2 xml p keeps v1")
    expect_bytes(one.encode_update_v2(), one_v2, "v2 xml p")
    if one.xml_name(0) != "p":
        raise Error("v2 xml p name")
    var one_decoded = decode_update_v2(from_hex(one_v2))
    if len(one_decoded.structs) != 1 or len(one_decoded.deletes) != 0:
        raise Error("v2 xml p decode count")
    expect_decode_struct(one_decoded.structs[0], 1, 0, 1, 7, "v2 xml p decode")
    expect_bytes(one_decoded.encode_v2(), one_v2, "v2 xml p rewrite")
    var one_read = Doc(3, "xml", "xml")
    one_read.apply_update_v2(from_hex(one_v2))
    expect(one_read, "<p></p>", one_v1, "v2 xml p apply")
    if one_read.xml_name(0) != "p":
        raise Error("v2 xml p apply name")
    var one_again = Doc(4, "xml", "xml")
    read_update_v2(one_again, from_hex(one_v2))
    expect(one_again, "<p></p>", one_v1, "read v2 xml p")
    if one_again.xml_name(0) != "p":
        raise Error("read v2 xml p name")
    expect_vector(
        encode_state_vector_from_update_v2(from_hex(one_v2)),
        "010101",
        "v2 xml p vector",
    )
    var one_meta = parse_update_meta_v2(from_hex(one_v2))
    if len(one_meta.from_pairs) != 1 or len(one_meta.to_pairs) != 1:
        raise Error("v2 xml p meta count")
    expect_pair(one_meta.from_pairs[0], 1, 0, "v2 xml p meta from")
    expect_pair(one_meta.to_pairs[0], 1, 1, "v2 xml p meta to")
    expect_event(log_update_v2(from_hex(one_v2)), "struct 1 0 1 7", "log v2 xml p")
    expect_bytes(one.encode_diff_v2(from_hex("00")), one_v2, "v2 xml p diff empty")
    expect_bytes(
        one.encode_diff_v2(from_hex("010101")),
        "00000000000001000000000000",
        "v2 xml p diff covered",
    )
    expect_bytes(
        obfuscate_update_v2(from_hex(one_v2)),
        "0001000101000001070c09786d6c6e6f64652d300306010101030001010000",
        "obfuscate v2 xml p",
    )
    expect_bytes(convert_update_v1_to_v2(from_hex(one_v1)), one_v2, "convert xml p v1 to v2")
    expect_bytes(convert_update_v2_to_v1(from_hex(one_v2)), one_v1, "convert xml p v2 to v1")


def check_v2_xml_children() raises:
    var texted = Doc(1, "xml", "xml")
    _ = texted.insert_xml_element(0, "p")
    _ = texted.insert_xml_text(1, 0, 0, "hi")
    var texted_v1 = String("01030100070103786d6c03017007000100060400010102686900")
    var texted_v2 = String("00010002410102000200030701040a06786d6c706869030102030100000203060001030000")
    expect(texted, "<p>hi</p>", texted_v1, "v2 xml text keeps v1")
    expect_bytes(texted.encode_update_v2(), texted_v2, "v2 xml text")
    if texted.nested_to_string(1, 1) != "hi":
        raise Error("v2 xml text string")
    var texted_decoded = decode_update_v2(from_hex(texted_v2))
    if len(texted_decoded.structs) != 3 or len(texted_decoded.deletes) != 0:
        raise Error("v2 xml text decode count")
    expect_decode_struct(texted_decoded.structs[0], 1, 0, 1, 7, "v2 xml text element")
    expect_decode_struct(texted_decoded.structs[1], 1, 1, 1, 7, "v2 xml text node")
    expect_decode_struct(texted_decoded.structs[2], 1, 2, 2, 4, "v2 xml text string")
    expect_bytes(texted_decoded.encode_v2(), texted_v2, "v2 xml text rewrite")
    var texted_read = Doc(3, "xml", "xml")
    texted_read.apply_update_v2(from_hex(texted_v2))
    expect(texted_read, "<p>hi</p>", texted_v1, "v2 xml text apply")
    if texted_read.xml_name(0) != "p" or texted_read.nested_to_string(1, 1) != "hi":
        raise Error("v2 xml text apply name")
    var texted_meta = parse_update_meta_v2(from_hex(texted_v2))
    if len(texted_meta.from_pairs) != 1 or len(texted_meta.to_pairs) != 1:
        raise Error("v2 xml text meta count")
    expect_pair(texted_meta.from_pairs[0], 1, 0, "v2 xml text meta from")
    expect_pair(texted_meta.to_pairs[0], 1, 4, "v2 xml text meta to")
    expect_vector(
        encode_state_vector_from_update_v2(from_hex(texted_v2)),
        "010104",
        "v2 xml text vector",
    )

    var attr = Doc(1, "xml", "xml")
    _ = attr.insert_xml_element(0, "p")
    attr.nested_map_set(1, 0, "id", any_string("a"))
    var attr_v1 = String("01020100070103786d6c030170280001000269640177016100")
    var attr_v2 = String("000100024100010000030700280a06786d6c706964030102030100000103010101020077016100")
    expect(attr, "<p id=\"a\"></p>", attr_v1, "v2 xml attr keeps v1")
    expect_bytes(attr.encode_update_v2(), attr_v2, "v2 xml attr")
    expect_any(attr.nested_map_get(1, 0, "id"), 119, 0, "a", "v2 xml attr get")
    var attr_decoded = decode_update_v2(from_hex(attr_v2))
    if len(attr_decoded.structs) != 2 or len(attr_decoded.deletes) != 0:
        raise Error("v2 xml attr decode count")
    expect_decode_struct(attr_decoded.structs[0], 1, 0, 1, 7, "v2 xml attr element")
    expect_decode_struct(attr_decoded.structs[1], 1, 1, 1, 8, "v2 xml attr value")
    expect_bytes(attr_decoded.encode_v2(), attr_v2, "v2 xml attr rewrite")
    var attr_read = Doc(4, "xml", "xml")
    attr_read.apply_update_v2(from_hex(attr_v2))
    expect(attr_read, "<p id=\"a\"></p>", attr_v1, "v2 xml attr apply")
    expect_any(attr_read.nested_map_get(1, 0, "id"), 119, 0, "a", "v2 xml attr apply get")


def check_v2_xml_hook_fragment() raises:
    var hook = Doc(1, "xml", "xml")
    _ = hook.insert_xml_hook(0, "img")
    var hook_v1 = String("01010100070103786d6c0503696d6700")
    var hook_v2 = String("0001000101000001070906786d6c696d674300010101050001010000")
    expect(hook, "[object Object]", hook_v1, "v2 xml hook keeps v1")
    expect_bytes(hook.encode_update_v2(), hook_v2, "v2 xml hook")
    if hook.xml_name(0) != "img":
        raise Error("v2 xml hook name")
    var hook_decoded = decode_update_v2(from_hex(hook_v2))
    if len(hook_decoded.structs) != 1 or len(hook_decoded.deletes) != 0:
        raise Error("v2 xml hook decode count")
    expect_decode_struct(hook_decoded.structs[0], 1, 0, 1, 7, "v2 xml hook decode")
    expect_bytes(hook_decoded.encode_v2(), hook_v2, "v2 xml hook rewrite")
    var hook_read = Doc(3, "xml", "xml")
    hook_read.apply_update_v2(from_hex(hook_v2))
    expect(hook_read, "[object Object]", hook_v1, "v2 xml hook apply")
    if hook_read.xml_name(0) != "img":
        raise Error("v2 xml hook apply name")
    expect_bytes(
        obfuscate_update_v2(from_hex(hook_v2)),
        "0001000101000001070c09786d6c686f6f6b2d300306010101050001010000",
        "obfuscate v2 xml hook",
    )

    var hook_attr = Doc(1, "xml", "xml")
    _ = hook_attr.insert_xml_hook(0, "img")
    hook_attr.nested_map_set(1, 0, "src", any_string("a"))
    var hook_attr_v1 = String("01020100070103786d6c0503696d6728000100037372630177016100")
    var hook_attr_v2 = String(
        "000100024100010000030700280c09786d6c696d677372634301030100000105010101020077016100"
    )
    expect(hook_attr, "[object Object]", hook_attr_v1, "v2 xml hook attr keeps v1")
    expect_bytes(hook_attr.encode_update_v2(), hook_attr_v2, "v2 xml hook attr")
    expect_any(hook_attr.nested_map_get(1, 0, "src"), 119, 0, "a", "v2 xml hook attr get")
    var hook_attr_read = Doc(4, "xml", "xml")
    hook_attr_read.apply_update_v2(from_hex(hook_attr_v2))
    expect(hook_attr_read, "[object Object]", hook_attr_v1, "v2 xml hook attr apply")
    expect_any(hook_attr_read.nested_map_get(1, 0, "src"), 119, 0, "a", "v2 xml hook attr apply get")

    var nested = Doc(1, "xml", "xml")
    _ = nested.insert_xml_fragment(0)
    _ = nested.nested_insert_xml_element(1, 0, 0, "p")
    var nested_v1 = String("01020100070103786d6c040700010003017000")
    var nested_v2 = String("00010002410001000001070704786d6c700301030100000204030001020000")
    expect_bytes(nested.encode_update(), nested_v1, "v2 xml fragment keeps v1")
    expect_bytes(nested.encode_update_v2(), nested_v2, "v2 xml fragment")
    if nested.xml_name(1, 1) != "p":
        raise Error("v2 xml fragment name")
    var nested_decoded = decode_update_v2(from_hex(nested_v2))
    if len(nested_decoded.structs) != 2 or len(nested_decoded.deletes) != 0:
        raise Error("v2 xml fragment decode count")
    expect_decode_struct(nested_decoded.structs[0], 1, 0, 1, 7, "v2 xml fragment decode")
    expect_decode_struct(nested_decoded.structs[1], 1, 1, 1, 7, "v2 xml fragment child")
    expect_bytes(nested_decoded.encode_v2(), nested_v2, "v2 xml fragment rewrite")
    var nested_read = Doc(5, "xml", "xml")
    nested_read.apply_update_v2(from_hex(nested_v2))
    expect_bytes(nested_read.encode_update(), nested_v1, "v2 xml fragment apply")
    if nested_read.xml_name(1, 1) != "p" or nested_read.any_length() != 1:
        raise Error("v2 xml fragment apply name")


def check_v2_xml_delete_diff() raises:
    var gone = Doc(1, "xml", "xml")
    _ = gone.insert_xml_element(0, "p")
    gone.delete(0, 1)
    var gone_v1 = String("01010100010103786d6c010101010001")
    var gone_v2 = String("00000101000001010503786d6c0301010001010101000101010000")
    expect(gone, "", gone_v1, "v2 xml delete keeps v1")
    expect_bytes(gone.encode_update_v2(), gone_v2, "v2 xml delete")
    var gone_decoded = decode_update_v2(from_hex(gone_v2))
    if len(gone_decoded.structs) != 1 or len(gone_decoded.deletes) != 1:
        raise Error("v2 xml delete decode count")
    expect_decode_struct(gone_decoded.structs[0], 1, 0, 1, 1, "v2 xml delete struct")
    expect_decode_delete(gone_decoded.deletes[0], 1, 0, 1, "v2 xml delete range")
    expect_bytes(gone_decoded.encode_v2(), gone_v2, "v2 xml delete rewrite")
    var gone_read = Doc(3, "xml", "xml")
    gone_read.apply_update_v2(from_hex(gone_v2))
    expect(gone_read, "", gone_v1, "v2 xml delete apply")

    var pair = Doc(1, "xml", "xml")
    _ = pair.insert_xml_element(0, "p")
    _ = pair.insert_xml_element(1, "q")
    var pair_v1 = String("01020100070103786d6c03017087010003017100")
    var pair_v2 = String("00020002024100010000030700870905786d6c707103410001010243000001020000")
    expect(pair, "<p></p><q></q>", pair_v1, "v2 xml pair keeps v1")
    expect_bytes(pair.encode_update_v2(), pair_v2, "v2 xml pair")
    var pair_read = Doc(4, "xml", "xml")
    pair_read.apply_update_v2(from_hex(pair_v2))
    expect(pair_read, "<p></p><q></q>", pair_v1, "v2 xml pair apply")

    var tail = Doc(1, "xml", "xml")
    _ = tail.insert_xml_element(0, "p")
    var tail_vector = tail.encode_state_vector()
    expect_vector(tail_vector, "010101", "v2 xml tail vector")
    _ = tail.insert_xml_element(1, "q")
    var tail_diff = tail.encode_diff_v2(tail_vector)
    expect_bytes(tail_diff, "0001000241000100000187030171010001030001010100", "v2 xml tail diff")
    var have_p = Doc(1, "xml", "xml")
    _ = have_p.insert_xml_element(0, "p")
    have_p.apply_update_v2(tail_diff)
    expect(have_p, "<p></p><q></q>", pair_v1, "v2 xml tail apply")
    expect_bytes(have_p.encode_update_v2(), pair_v2, "v2 xml tail full")


def check_v2_xml_merge_convert() raises:
    var left = Doc(1, "xml", "xml")
    _ = left.insert_xml_element(0, "p")
    var right = Doc(2, "xml", "xml")
    _ = right.insert_xml_element(0, "q")
    var merged = merge_updates_v2(pack2(left.encode_update_v2(), right.encode_update_v2()))
    expect_bytes(
        merged,
        "00020002020201000001070d08786d6c71786d6c7003010301010102430000020100010000",
        "merge v2 xml",
    )
    var merged_doc = Doc(9, "xml", "xml")
    merged_doc.apply_update_v2(merged)
    expect(
        merged_doc,
        "<p></p><q></q>",
        "02010200070103786d6c030171010100070103786d6c03017000",
        "merge v2 xml applied",
    )

    expect_bytes(
        convert_update_v1_to_v2(from_hex("0000")),
        "00000000000001000000000000",
        "convert empty xml v1 to v2",
    )
    expect_bytes(
        convert_update_v2_to_v1(from_hex("00000000000001000000000000")),
        "0000",
        "convert empty xml v2 to v1",
    )
    var hi_v1 = String("010101000401047465787402686900")
    var hi_v2 = String("0000010100000104090674657874686904020101000001010000")
    expect_bytes(convert_update_v1_to_v2(from_hex(hi_v1)), hi_v2, "convert hi stays v2 after xml")
    expect_bytes(convert_update_v2_to_v1(from_hex(hi_v2)), hi_v1, "convert hi stays v1 after xml")
    var array_v1 = String("010101000801056172726179017d0100")
    var array_v2 = String("0000010100000108070561727261790501010001010101007d0100")
    expect_bytes(convert_update_v1_to_v2(from_hex(array_v1)), array_v2, "convert array stays v2 after xml")
    expect_bytes(convert_update_v2_to_v1(from_hex(array_v2)), array_v1, "convert array stays v1 after xml")
    var map_v1 = String("010101002801036d61700161017d0100")
    var map_v2 = String("000001010000012807046d617061030101010001010101007d0100")
    expect_bytes(convert_update_v1_to_v2(from_hex(map_v1)), map_v2, "convert map stays v2 after xml")
    expect_bytes(convert_update_v2_to_v1(from_hex(map_v2)), map_v1, "convert map stays v1 after xml")
    var binary_v1 = String("01010100030105617272617902040500")
    var binary_v2 = String("000001010000010307056172726179050101000001010002040500")
    expect_bytes(convert_update_v1_to_v2(from_hex(binary_v1)), binary_v2, "convert binary stays v2 after xml")
    expect_bytes(convert_update_v2_to_v1(from_hex(binary_v2)), binary_v1, "convert binary stays v1 after xml")
    var json_v1 = String("01010100020105617272617901042268692200")
    var json_v2 = String("00000101000001020c096172726179226869220504010100010101010000")
    expect_bytes(convert_update_v1_to_v2(from_hex(json_v1)), json_v2, "convert json stays v2 after xml")
    expect_bytes(convert_update_v2_to_v1(from_hex(json_v2)), json_v1, "convert json stays v1 after xml")
    var gc = decode_update(from_hex("01010100000300"))
    if len(gc.structs) != 1 or len(gc.deletes) != 0:
        raise Error("gc stays after xml")
    expect_bytes(gc.encode(), "01010100000300", "gc round trip after xml")



def check_v2_nested() raises:
    var nested = array_doc(1)
    if nested.insert_type(0, "map") != 0:
        raise Error("v2 nested map clock")
    var nested_v1 = String("0101010007010561727261790100")
    var nested_v2 = String("00000101000001070705617272617905010101010001010000")
    expect(nested, "", nested_v1, "v2 nested map keeps v1")
    expect_bytes(nested.encode_update_v2(), nested_v2, "v2 nested map")
    var deleted_nested = array_doc(1)
    deleted_nested.apply_update_v2(from_hex(nested_v2))
    deleted_nested.delete(0, 1)
    expect_bytes(deleted_nested.encode_update(), "010101000101056172726179010101010001", "v2 nested map delete")
    var nested_decoded = decode_update_v2(from_hex(nested_v2))
    if len(nested_decoded.structs) != 1 or len(nested_decoded.deletes) != 0:
        raise Error("v2 nested map decode count")
    expect_decode_struct(nested_decoded.structs[0], 1, 0, 1, 7, "v2 nested map decode")
    expect_bytes(nested_decoded.encode_v2(), nested_v2, "v2 nested map rewrite")
    var nested_read = array_doc(3)
    nested_read.apply_update_v2(from_hex(nested_v2))
    expect(nested_read, "", nested_v1, "v2 nested map apply")
    if nested_read.any_length() != 1:
        raise Error("v2 nested map apply length")
    var nested_again = array_doc(4)
    read_update_v2(nested_again, from_hex(nested_v2))
    expect(nested_again, "", nested_v1, "read v2 nested map")
    expect_vector(
        encode_state_vector_from_update_v2(from_hex(nested_v2)),
        "010101",
        "v2 nested map vector",
    )
    var nested_meta = parse_update_meta_v2(from_hex(nested_v2))
    if len(nested_meta.from_pairs) != 1 or len(nested_meta.to_pairs) != 1:
        raise Error("v2 nested map meta count")
    expect_pair(nested_meta.from_pairs[0], 1, 0, "v2 nested map meta from")
    expect_pair(nested_meta.to_pairs[0], 1, 1, "v2 nested map meta to")
    expect_event(log_update_v2(from_hex(nested_v2)), "struct 1 0 1 7", "log v2 nested map")
    expect_bytes(nested.encode_diff_v2(from_hex("00")), nested_v2, "v2 nested map diff empty")
    expect_bytes(
        nested.encode_diff_v2(from_hex("010101")),
        "00000000000001000000000000",
        "v2 nested map diff covered",
    )
    expect_bytes(obfuscate_update_v2(from_hex(nested_v2)), nested_v2, "obfuscate v2 nested map")
    expect_bytes(convert_update_v1_to_v2(from_hex(nested_v1)), nested_v2, "convert nested map v1 to v2")
    expect_bytes(convert_update_v2_to_v1(from_hex(nested_v2)), nested_v1, "convert nested map v2 to v1")


def check_v2_nested_map_set() raises:
    var nested = array_doc(1)
    if nested.insert_type(0, "map") != 0:
        raise Error("v2 nested map set clock")
    var empty_vector = nested.encode_state_vector()
    expect_vector(empty_vector, "010101", "v2 nested map set vector before")
    nested.nested_map_set(1, 0, "k", any_int(1))
    var nested_v1 = String("0102010007010561727261790128000100016b017d0100")
    var nested_v2 = String("000002410001000003070028090661727261796b050103010000010101010102007d0100")
    expect(nested, "", nested_v1, "v2 nested map set keeps v1")
    expect_bytes(nested.encode_update_v2(), nested_v2, "v2 nested map set")
    expect_any(nested.nested_map_get(1, 0, "k"), 125, 1, "", "v2 nested map set get")
    var nested_decoded = decode_update_v2(from_hex(nested_v2))
    if len(nested_decoded.structs) != 2 or len(nested_decoded.deletes) != 0:
        raise Error("v2 nested map set decode count")
    expect_decode_struct(nested_decoded.structs[0], 1, 0, 1, 7, "v2 nested map set type")
    expect_decode_struct(nested_decoded.structs[1], 1, 1, 1, 8, "v2 nested map set value")
    expect_bytes(nested_decoded.encode_v2(), nested_v2, "v2 nested map set rewrite")
    var nested_read = array_doc(5)
    nested_read.apply_update_v2(from_hex(nested_v2))
    expect(nested_read, "", nested_v1, "v2 nested map set apply")
    expect_any(nested_read.nested_map_get(1, 0, "k"), 125, 1, "", "v2 nested map set apply get")
    var nested_again = array_doc(6)
    read_update_v2(nested_again, from_hex(nested_v2))
    expect(nested_again, "", nested_v1, "read v2 nested map set")
    expect_any(nested_again.nested_map_get(1, 0, "k"), 125, 1, "", "read v2 nested map set get")
    expect_vector(
        encode_state_vector_from_update_v2(from_hex(nested_v2)),
        "010102",
        "v2 nested map set vector",
    )
    var nested_meta = parse_update_meta_v2(from_hex(nested_v2))
    if len(nested_meta.from_pairs) != 1 or len(nested_meta.to_pairs) != 1:
        raise Error("v2 nested map set meta count")
    expect_pair(nested_meta.from_pairs[0], 1, 0, "v2 nested map set meta from")
    expect_pair(nested_meta.to_pairs[0], 1, 2, "v2 nested map set meta to")
    expect_event(
        log_update_v2(from_hex(nested_v2)),
        "struct 1 0 1 7\nstruct 1 1 1 8",
        "log v2 nested map set",
    )
    expect_bytes(
        obfuscate_update_v2(from_hex(nested_v2)),
        "0000024100010000030700280906617272617931050103010000010101010102007d0100",
        "obfuscate v2 nested map set",
    )
    expect_bytes(convert_update_v1_to_v2(from_hex(nested_v1)), nested_v2, "convert nested map set v1 to v2")
    expect_bytes(convert_update_v2_to_v1(from_hex(nested_v2)), nested_v1, "convert nested map set v2 to v1")
    var tail_diff = nested.encode_diff_v2(empty_vector)
    expect_bytes(
        tail_diff,
        "0000024100010000012803016b0101000001010101017d0100",
        "v2 nested map set diff tail",
    )
    var have_empty = array_doc(1)
    if have_empty.insert_type(0, "map") != 0:
        raise Error("v2 nested map tail clock")
    have_empty.apply_update_v2(tail_diff)
    expect(have_empty, "", nested_v1, "v2 nested map tail apply")
    expect_bytes(have_empty.encode_update_v2(), nested_v2, "v2 nested map tail full")
    expect_any(have_empty.nested_map_get(1, 0, "k"), 125, 1, "", "v2 nested map tail get")


def check_v2_nested_text() raises:
    var empty_text = array_doc(1)
    if empty_text.insert_type(0, "text") != 0:
        raise Error("v2 nested text clock")
    var empty_v1 = String("0101010007010561727261790200")
    var empty_v2 = String("00000101000001070705617272617905010101020001010000")
    expect(empty_text, "", empty_v1, "v2 nested text empty keeps v1")
    expect_bytes(empty_text.encode_update_v2(), empty_v2, "v2 nested text empty")
    var empty_decoded = decode_update_v2(from_hex(empty_v2))
    if len(empty_decoded.structs) != 1 or len(empty_decoded.deletes) != 0:
        raise Error("v2 nested text empty decode count")
    expect_decode_struct(empty_decoded.structs[0], 1, 0, 1, 7, "v2 nested text empty decode")
    expect_bytes(empty_decoded.encode_v2(), empty_v2, "v2 nested text empty rewrite")
    var empty_read = array_doc(3)
    empty_read.apply_update_v2(from_hex(empty_v2))
    expect(empty_read, "", empty_v1, "v2 nested text empty apply")
    expect_bytes(convert_update_v1_to_v2(from_hex(empty_v1)), empty_v2, "convert nested text empty v1 to v2")
    expect_bytes(convert_update_v2_to_v1(from_hex(empty_v2)), empty_v1, "convert nested text empty v2 to v1")

    var nested = array_doc(1)
    if nested.insert_type(0, "text") != 0:
        raise Error("v2 nested text hi clock")
    nested.nested_insert(1, 0, 0, "hi")
    var nested_v1 = String("010201000701056172726179020400010002686900")
    var nested_v2 = String("0000024100010000030700040a076172726179686905020301000001020001020000")
    expect(nested, "", nested_v1, "v2 nested text hi keeps v1")
    expect_bytes(nested.encode_update_v2(), nested_v2, "v2 nested text hi")
    if nested.nested_to_string(1, 0) != "hi":
        raise Error("v2 nested text hi string")
    var nested_decoded = decode_update_v2(from_hex(nested_v2))
    if len(nested_decoded.structs) != 2 or len(nested_decoded.deletes) != 0:
        raise Error("v2 nested text hi decode count")
    expect_decode_struct(nested_decoded.structs[0], 1, 0, 1, 7, "v2 nested text hi type")
    expect_decode_struct(nested_decoded.structs[1], 1, 1, 2, 4, "v2 nested text hi string")
    expect_bytes(nested_decoded.encode_v2(), nested_v2, "v2 nested text hi rewrite")
    var nested_read = array_doc(5)
    nested_read.apply_update_v2(from_hex(nested_v2))
    expect(nested_read, "", nested_v1, "v2 nested text hi apply")
    if nested_read.nested_to_string(1, 0) != "hi":
        raise Error("v2 nested text hi apply string")
    var nested_again = array_doc(6)
    read_update_v2(nested_again, from_hex(nested_v2))
    expect(nested_again, "", nested_v1, "read v2 nested text hi")
    if nested_again.nested_to_string(1, 0) != "hi":
        raise Error("read v2 nested text hi string")
    expect_vector(
        encode_state_vector_from_update_v2(from_hex(nested_v2)),
        "010103",
        "v2 nested text hi vector",
    )
    var nested_meta = parse_update_meta_v2(from_hex(nested_v2))
    if len(nested_meta.from_pairs) != 1 or len(nested_meta.to_pairs) != 1:
        raise Error("v2 nested text hi meta count")
    expect_pair(nested_meta.from_pairs[0], 1, 0, "v2 nested text hi meta from")
    expect_pair(nested_meta.to_pairs[0], 1, 3, "v2 nested text hi meta to")
    expect_event(
        log_update_v2(from_hex(nested_v2)),
        "struct 1 0 1 7\nstruct 1 1 2 4",
        "log v2 nested text hi",
    )
    expect_bytes(
        obfuscate_update_v2(from_hex(nested_v2)),
        "0000024100010000030700040a076172726179313105020301000001020001020000",
        "obfuscate v2 nested text hi",
    )
    expect_bytes(convert_update_v1_to_v2(from_hex(nested_v1)), nested_v2, "convert nested text hi v1 to v2")
    expect_bytes(convert_update_v2_to_v1(from_hex(nested_v2)), nested_v1, "convert nested text hi v2 to v1")
    expect_bytes(nested.encode_diff_v2(from_hex("00")), nested_v2, "v2 nested text hi diff empty")
    expect_bytes(
        nested.encode_diff_v2(from_hex("010103")),
        "00000000000001000000000000",
        "v2 nested text hi diff covered",
    )


def check_v2_nested_array() raises:
    var empty_array = array_doc(1)
    if empty_array.insert_type(0, "array") != 0:
        raise Error("v2 nested array clock")
    var empty_v1 = String("0101010007010561727261790000")
    var empty_v2 = String("00000101000001070705617272617905010101000001010000")
    expect(empty_array, "", empty_v1, "v2 nested array empty keeps v1")
    expect_bytes(empty_array.encode_update_v2(), empty_v2, "v2 nested array empty")
    var empty_decoded = decode_update_v2(from_hex(empty_v2))
    if len(empty_decoded.structs) != 1 or len(empty_decoded.deletes) != 0:
        raise Error("v2 nested array empty decode count")
    expect_decode_struct(empty_decoded.structs[0], 1, 0, 1, 7, "v2 nested array empty decode")
    expect_bytes(empty_decoded.encode_v2(), empty_v2, "v2 nested array empty rewrite")
    var empty_read = array_doc(3)
    empty_read.apply_update_v2(from_hex(empty_v2))
    expect(empty_read, "", empty_v1, "v2 nested array empty apply")
    expect_bytes(convert_update_v1_to_v2(from_hex(empty_v1)), empty_v2, "convert nested array empty v1 to v2")
    expect_bytes(convert_update_v2_to_v1(from_hex(empty_v2)), empty_v1, "convert nested array empty v2 to v1")

    var nested = array_doc(1)
    if nested.insert_type(0, "array") != 0:
        raise Error("v2 nested array one clock")
    var one_values = List[AnyValue]()
    one_values.append(any_int(1))
    nested.nested_insert_any(1, 0, 0, one_values)
    var nested_v1 = String("0102010007010561727261790008000100017d0100")
    var nested_v2 = String("000002410001000003070008070561727261790503010000010001010102007d0100")
    expect(nested, "", nested_v1, "v2 nested array one keeps v1")
    expect_bytes(nested.encode_update_v2(), nested_v2, "v2 nested array one")
    expect_any(nested.nested_get_any(1, 0, 0), 125, 1, "", "v2 nested array one get")
    if nested.nested_any_length(1, 0) != 1:
        raise Error("v2 nested array one length")
    var nested_decoded = decode_update_v2(from_hex(nested_v2))
    if len(nested_decoded.structs) != 2 or len(nested_decoded.deletes) != 0:
        raise Error("v2 nested array one decode count")
    expect_decode_struct(nested_decoded.structs[0], 1, 0, 1, 7, "v2 nested array one type")
    expect_decode_struct(nested_decoded.structs[1], 1, 1, 1, 8, "v2 nested array one value")
    expect_bytes(nested_decoded.encode_v2(), nested_v2, "v2 nested array one rewrite")
    var nested_read = array_doc(5)
    nested_read.apply_update_v2(from_hex(nested_v2))
    expect(nested_read, "", nested_v1, "v2 nested array one apply")
    expect_any(nested_read.nested_get_any(1, 0, 0), 125, 1, "", "v2 nested array one apply get")
    var nested_again = array_doc(6)
    read_update_v2(nested_again, from_hex(nested_v2))
    expect(nested_again, "", nested_v1, "read v2 nested array one")
    expect_any(nested_again.nested_get_any(1, 0, 0), 125, 1, "", "read v2 nested array one get")
    expect_vector(
        encode_state_vector_from_update_v2(from_hex(nested_v2)),
        "010102",
        "v2 nested array one vector",
    )
    var nested_meta = parse_update_meta_v2(from_hex(nested_v2))
    if len(nested_meta.from_pairs) != 1 or len(nested_meta.to_pairs) != 1:
        raise Error("v2 nested array one meta count")
    expect_pair(nested_meta.from_pairs[0], 1, 0, "v2 nested array one meta from")
    expect_pair(nested_meta.to_pairs[0], 1, 2, "v2 nested array one meta to")
    expect_event(
        log_update_v2(from_hex(nested_v2)),
        "struct 1 0 1 7\nstruct 1 1 1 8",
        "log v2 nested array one",
    )
    expect_bytes(convert_update_v1_to_v2(from_hex(nested_v1)), nested_v2, "convert nested array one v1 to v2")
    expect_bytes(convert_update_v2_to_v1(from_hex(nested_v2)), nested_v1, "convert nested array one v2 to v1")
    expect_bytes(nested.encode_diff_v2(from_hex("00")), nested_v2, "v2 nested array one diff empty")
    expect_bytes(
        nested.encode_diff_v2(from_hex("010102")),
        "00000000000001000000000000",
        "v2 nested array one diff covered",
    )


def check_v2_nested_map_root() raises:
    var empty_map = map_doc(1)
    if empty_map.map_set_type("k", "array") != 0:
        raise Error("v2 map nested array clock")
    var empty_v1 = String("010101002701036d6170016b0000")
    var empty_v2 = String("000001010000012707046d61706b0301010101000001010000")
    expect(empty_map, "", empty_v1, "v2 map nested array keeps v1")
    expect_bytes(empty_map.encode_update_v2(), empty_v2, "v2 map nested array")
    var deleted_empty_map = map_doc(1)
    deleted_empty_map.apply_update_v2(from_hex(empty_v2))
    deleted_empty_map.map_delete("k")
    expect_bytes(deleted_empty_map.encode_update(), "010101002101036d6170016b010101010001", "v2 nested array delete")
    var empty_decoded = decode_update_v2(from_hex(empty_v2))
    if len(empty_decoded.structs) != 1 or len(empty_decoded.deletes) != 0:
        raise Error("v2 map nested array decode count")
    expect_decode_struct(empty_decoded.structs[0], 1, 0, 1, 7, "v2 map nested array decode")
    expect_bytes(empty_decoded.encode_v2(), empty_v2, "v2 map nested array rewrite")
    var empty_read = map_doc(3)
    empty_read.apply_update_v2(from_hex(empty_v2))
    expect(empty_read, "", empty_v1, "v2 map nested array apply")
    var empty_again = map_doc(4)
    read_update_v2(empty_again, from_hex(empty_v2))
    expect(empty_again, "", empty_v1, "read v2 map nested array")
    expect_vector(
        encode_state_vector_from_update_v2(from_hex(empty_v2)),
        "010101",
        "v2 map nested array vector",
    )
    var empty_meta = parse_update_meta_v2(from_hex(empty_v2))
    if len(empty_meta.from_pairs) != 1 or len(empty_meta.to_pairs) != 1:
        raise Error("v2 map nested array meta count")
    expect_pair(empty_meta.from_pairs[0], 1, 0, "v2 map nested array meta from")
    expect_pair(empty_meta.to_pairs[0], 1, 1, "v2 map nested array meta to")
    expect_event(log_update_v2(from_hex(empty_v2)), "struct 1 0 1 7", "log v2 map nested array")
    expect_bytes(
        obfuscate_update_v2(from_hex(empty_v2)),
        "000001010000012707046d6170300301010101000001010000",
        "obfuscate v2 map nested array",
    )
    expect_bytes(convert_update_v1_to_v2(from_hex(empty_v1)), empty_v2, "convert map nested array v1 to v2")
    expect_bytes(convert_update_v2_to_v1(from_hex(empty_v2)), empty_v1, "convert map nested array v2 to v1")
    expect_bytes(empty_map.encode_diff_v2(from_hex("00")), empty_v2, "v2 map nested array diff empty")
    expect_bytes(
        empty_map.encode_diff_v2(from_hex("010101")),
        "00000000000001000000000000",
        "v2 map nested array diff covered",
    )

    var nested = map_doc(1)
    if nested.map_set_type("k", "array") != 0:
        raise Error("v2 map nested array one clock")
    var one_values = List[AnyValue]()
    one_values.append(any_int(1))
    nested.nested_insert_any(1, 0, 0, one_values)
    var nested_v1 = String("010201002701036d6170016b0008000100017d0100")
    var nested_v2 = String("00000241000100000327000807046d61706b030103010000010001010102007d0100")
    expect(nested, "", nested_v1, "v2 map nested array one keeps v1")
    expect_bytes(nested.encode_update_v2(), nested_v2, "v2 map nested array one")
    expect_any(nested.nested_get_any(1, 0, 0), 125, 1, "", "v2 map nested array one get")
    if nested.nested_any_length(1, 0) != 1:
        raise Error("v2 map nested array one length")
    var nested_decoded = decode_update_v2(from_hex(nested_v2))
    if len(nested_decoded.structs) != 2 or len(nested_decoded.deletes) != 0:
        raise Error("v2 map nested array one decode count")
    expect_decode_struct(nested_decoded.structs[0], 1, 0, 1, 7, "v2 map nested array one type")
    expect_decode_struct(nested_decoded.structs[1], 1, 1, 1, 8, "v2 map nested array one value")
    expect_bytes(nested_decoded.encode_v2(), nested_v2, "v2 map nested array one rewrite")
    var nested_read = map_doc(5)
    nested_read.apply_update_v2(from_hex(nested_v2))
    expect(nested_read, "", nested_v1, "v2 map nested array one apply")
    expect_any(nested_read.nested_get_any(1, 0, 0), 125, 1, "", "v2 map nested array one apply get")
    var nested_again = map_doc(6)
    read_update_v2(nested_again, from_hex(nested_v2))
    expect(nested_again, "", nested_v1, "read v2 map nested array one")
    expect_any(nested_again.nested_get_any(1, 0, 0), 125, 1, "", "read v2 map nested array one get")
    expect_vector(
        encode_state_vector_from_update_v2(from_hex(nested_v2)),
        "010102",
        "v2 map nested array one vector",
    )
    var nested_meta = parse_update_meta_v2(from_hex(nested_v2))
    if len(nested_meta.from_pairs) != 1 or len(nested_meta.to_pairs) != 1:
        raise Error("v2 map nested array one meta count")
    expect_pair(nested_meta.from_pairs[0], 1, 0, "v2 map nested array one meta from")
    expect_pair(nested_meta.to_pairs[0], 1, 2, "v2 map nested array one meta to")
    expect_event(
        log_update_v2(from_hex(nested_v2)),
        "struct 1 0 1 7\nstruct 1 1 1 8",
        "log v2 map nested array one",
    )
    expect_bytes(convert_update_v1_to_v2(from_hex(nested_v1)), nested_v2, "convert map nested array one v1 to v2")
    expect_bytes(convert_update_v2_to_v1(from_hex(nested_v2)), nested_v1, "convert map nested array one v2 to v1")


def check_v2_nested_merge() raises:
    var left = array_doc(1)
    if left.insert_type(0, "map") != 0:
        raise Error("v2 nested merge left clock")
    var right = array_doc(2)
    if right.insert_type(0, "text") != 0:
        raise Error("v2 nested merge right clock")
    var merged = merge_updates_v2(pack2(left.encode_update_v2(), right.encode_update_v2()))
    expect_bytes(
        merged,
        "0000020201000001070d0a617272617961727261794500010102020100020100010000",
        "merge v2 nested",
    )
    var merged_doc = array_doc(9)
    merged_doc.apply_update_v2(merged)
    expect(
        merged_doc,
        "",
        "0201020007010561727261790201010007010561727261790100",
        "merge v2 nested applied",
    )
    if merged_doc.any_length() != 2:
        raise Error("merge v2 nested length")
    var hi_v1 = String("010101000401047465787402686900")
    var hi_v2 = String("0000010100000104090674657874686904020101000001010000")
    expect_bytes(convert_update_v1_to_v2(from_hex(hi_v1)), hi_v2, "convert hi stays v2 after nested")
    expect_bytes(convert_update_v2_to_v1(from_hex(hi_v2)), hi_v1, "convert hi stays v1 after nested")
    var array_v1 = String("010101000801056172726179017d0100")
    var array_v2 = String("0000010100000108070561727261790501010001010101007d0100")
    expect_bytes(convert_update_v1_to_v2(from_hex(array_v1)), array_v2, "convert array stays v2 after nested")
    expect_bytes(convert_update_v2_to_v1(from_hex(array_v2)), array_v1, "convert array stays v1 after nested")
    var map_v1 = String("010101002801036d61700161017d0100")
    var map_v2 = String("000001010000012807046d617061030101010001010101007d0100")
    expect_bytes(convert_update_v1_to_v2(from_hex(map_v1)), map_v2, "convert map stays v2 after nested")
    expect_bytes(convert_update_v2_to_v1(from_hex(map_v2)), map_v1, "convert map stays v1 after nested")
    var binary_v1 = String("01010100030105617272617902040500")
    var binary_v2 = String("000001010000010307056172726179050101000001010002040500")
    expect_bytes(convert_update_v1_to_v2(from_hex(binary_v1)), binary_v2, "convert binary stays v2 after nested")
    expect_bytes(convert_update_v2_to_v1(from_hex(binary_v2)), binary_v1, "convert binary stays v1 after nested")
    var json_v1 = String("01010100020105617272617901042268692200")
    var json_v2 = String("00000101000001020c096172726179226869220504010100010101010000")
    expect_bytes(convert_update_v1_to_v2(from_hex(json_v1)), json_v2, "convert json stays v2 after nested")
    expect_bytes(convert_update_v2_to_v1(from_hex(json_v2)), json_v1, "convert json stays v1 after nested")
    var xml_v1 = String("01010100070103786d6c03017000")
    var xml_v2 = String("0001000101000001070704786d6c700301010101030001010000")
    expect_bytes(convert_update_v1_to_v2(from_hex(xml_v1)), xml_v2, "convert xml stays v2 after nested")
    expect_bytes(convert_update_v2_to_v1(from_hex(xml_v2)), xml_v1, "convert xml stays v1 after nested")
    var gc = decode_update(from_hex("01010100000300"))
    if len(gc.structs) != 1 or len(gc.deletes) != 0:
        raise Error("gc stays after nested")
    expect_bytes(gc.encode(), "01010100000300", "gc round trip after nested")


def check_v2_subdoc() raises:
    var one = array_doc(1)
    var one_keys = List[String]()
    var one_values = List[AnyValue]()
    one.insert_subdoc(0, "abc", any_object(one_keys, one_values))
    var one_v1 = String("01010100090105617272617903616263760000")
    var one_v2 = String("00000101000001090b086172726179616263050301010000010100760000")
    expect(one, "", one_v1, "v2 subdoc keeps v1")
    expect_bytes(one.encode_update_v2(), one_v2, "v2 subdoc")
    if one.any_length() != 1 or one.subdoc_guid(0) != "abc":
        raise Error("v2 subdoc value")
    var one_opts = one.subdoc_opts(0)
    if one_opts.tag != 118 or one_opts.number != 0:
        raise Error("v2 subdoc opts")
    var one_decoded = decode_update_v2(from_hex(one_v2))
    if len(one_decoded.structs) != 1 or len(one_decoded.deletes) != 0:
        raise Error("v2 subdoc decode count")
    expect_decode_struct(one_decoded.structs[0], 1, 0, 1, 9, "v2 subdoc decode")
    expect_bytes(one_decoded.encode_v2(), one_v2, "v2 subdoc rewrite")
    var one_read = array_doc(3)
    one_read.apply_update_v2(from_hex(one_v2))
    expect(one_read, "", one_v1, "v2 subdoc apply")
    if one_read.any_length() != 1 or one_read.subdoc_guid(0) != "abc":
        raise Error("v2 subdoc apply guid")
    var one_again = array_doc(4)
    read_update_v2(one_again, from_hex(one_v2))
    expect(one_again, "", one_v1, "read v2 subdoc")
    if one_again.subdoc_guid(0) != "abc":
        raise Error("read v2 subdoc guid")
    expect_vector(
        encode_state_vector_from_update_v2(from_hex(one_v2)),
        "010101",
        "v2 subdoc vector",
    )
    var one_meta = parse_update_meta_v2(from_hex(one_v2))
    if len(one_meta.from_pairs) != 1 or len(one_meta.to_pairs) != 1:
        raise Error("v2 subdoc meta count")
    expect_pair(one_meta.from_pairs[0], 1, 0, "v2 subdoc meta from")
    expect_pair(one_meta.to_pairs[0], 1, 1, "v2 subdoc meta to")
    expect_event(log_update_v2(from_hex(one_v2)), "struct 1 0 1 9", "log v2 subdoc")
    expect_bytes(one.encode_diff_v2(from_hex("00")), one_v2, "v2 subdoc diff empty")
    expect_bytes(
        one.encode_diff_v2(from_hex("010101")),
        "00000000000001000000000000",
        "v2 subdoc diff covered",
    )
    expect_bytes(
        obfuscate_update_v2(from_hex(one_v2)),
        "00000101000001090906617272617930050101010000010100760000",
        "obfuscate v2 subdoc",
    )
    expect_bytes(convert_update_v1_to_v2(from_hex(one_v1)), one_v2, "convert subdoc v1 to v2")
    expect_bytes(convert_update_v2_to_v1(from_hex(one_v2)), one_v1, "convert subdoc v2 to v1")


def check_v2_subdoc_pair() raises:
    var pair = array_doc(1)
    var pair_keys = List[String]()
    var pair_values = List[AnyValue]()
    var pair_opts = any_object(pair_keys, pair_values)
    pair.insert_subdoc(0, "a", pair_opts)
    pair.insert_subdoc(1, "b", pair_opts)
    var pair_v1 = String("010201000901056172726179016176008901000162760000")
    var pair_v2 = String("0000024100010000030900890b0761727261796162054100010100000102007600760000")
    expect(pair, "", pair_v1, "v2 two subdocs keep v1")
    expect_bytes(pair.encode_update_v2(), pair_v2, "v2 two subdocs")
    if pair.any_length() != 2 or pair.subdoc_guid(0) != "a" or pair.subdoc_guid(1) != "b":
        raise Error("v2 two subdoc guids")
    var pair_decoded = decode_update_v2(from_hex(pair_v2))
    if len(pair_decoded.structs) != 2 or len(pair_decoded.deletes) != 0:
        raise Error("v2 two subdoc decode count")
    expect_decode_struct(pair_decoded.structs[0], 1, 0, 1, 9, "v2 two subdoc first")
    expect_decode_struct(pair_decoded.structs[1], 1, 1, 1, 9, "v2 two subdoc second")
    expect_bytes(pair_decoded.encode_v2(), pair_v2, "v2 two subdoc rewrite")
    var pair_read = array_doc(5)
    pair_read.apply_update_v2(from_hex(pair_v2))
    expect(pair_read, "", pair_v1, "v2 two subdoc apply")
    if pair_read.subdoc_guid(0) != "a" or pair_read.subdoc_guid(1) != "b":
        raise Error("v2 two subdoc apply guids")
    expect_bytes(
        obfuscate_update_v2(from_hex(pair_v2)),
        "0000024100010000030900890b0761727261793031054100010100000102007600760000",
        "obfuscate v2 two subdocs",
    )
    var pair_meta = parse_update_meta_v2(from_hex(pair_v2))
    if len(pair_meta.from_pairs) != 1 or len(pair_meta.to_pairs) != 1:
        raise Error("v2 two subdoc meta count")
    expect_pair(pair_meta.from_pairs[0], 1, 0, "v2 two subdoc meta from")
    expect_pair(pair_meta.to_pairs[0], 1, 2, "v2 two subdoc meta to")
    expect_vector(
        encode_state_vector_from_update_v2(from_hex(pair_v2)),
        "010102",
        "v2 two subdoc vector",
    )

    var first = array_doc(1)
    var first_keys = List[String]()
    var first_values = List[AnyValue]()
    first.insert_subdoc(0, "a", any_object(first_keys, first_values))
    var first_v1 = String("0101010009010561727261790161760000")
    var first_v2 = String("00000101000001090906617272617961050101010000010100760000")
    expect(first, "", first_v1, "v2 first subdoc keeps v1")
    expect_bytes(first.encode_update_v2(), first_v2, "v2 first subdoc")

    var tail = array_doc(1)
    var tail_keys = List[String]()
    var tail_values = List[AnyValue]()
    var tail_opts = any_object(tail_keys, tail_values)
    tail.insert_subdoc(0, "a", tail_opts)
    var tail_vector = tail.encode_state_vector()
    expect_vector(tail_vector, "010101", "v2 subdoc tail vector")
    tail.insert_subdoc(1, "b", tail_opts)
    var tail_diff = tail.encode_diff_v2(tail_vector)
    expect_bytes(tail_diff, "0000024100010000018903016201000000010101760000", "v2 subdoc tail diff")
    var have_one = array_doc(1)
    have_one.insert_subdoc(0, "a", tail_opts)
    have_one.apply_update_v2(tail_diff)
    expect(have_one, "", pair_v1, "v2 subdoc tail apply")
    expect_bytes(have_one.encode_update_v2(), pair_v2, "v2 subdoc tail full")
    if have_one.subdoc_guid(0) != "a" or have_one.subdoc_guid(1) != "b":
        raise Error("v2 subdoc tail guids")


def check_v2_subdoc_opts() raises:
    var gc_doc = array_doc(1)
    var gc_keys = List[String]()
    gc_keys.append("gc")
    var gc_values = List[AnyValue]()
    gc_values.append(any_bool(False))
    gc_doc.insert_subdoc(0, "abc", any_object(gc_keys, gc_values))
    var gc_v1 = String("0101010009010561727261790361626376010267637900")
    var gc_v2 = String("00000101000001090b08617272617961626305030101000001010076010267637900")
    expect(gc_doc, "", gc_v1, "v2 subdoc gc false keeps v1")
    expect_bytes(gc_doc.encode_update_v2(), gc_v2, "v2 subdoc gc false")
    var gc_got = gc_doc.subdoc_opts(0)
    if any_key(gc_got, 0) != "gc":
        raise Error("v2 subdoc gc key")
    var gc_child = any_child(gc_got, 0)
    if gc_child.tag != 121 or gc_child.number != 0:
        raise Error("v2 subdoc gc value")
    var gc_decoded = decode_update_v2(from_hex(gc_v2))
    if len(gc_decoded.structs) != 1 or len(gc_decoded.deletes) != 0:
        raise Error("v2 subdoc gc decode count")
    expect_decode_struct(gc_decoded.structs[0], 1, 0, 1, 9, "v2 subdoc gc decode")
    expect_bytes(gc_decoded.encode_v2(), gc_v2, "v2 subdoc gc rewrite")
    var gc_read = array_doc(6)
    gc_read.apply_update_v2(from_hex(gc_v2))
    expect(gc_read, "", gc_v1, "v2 subdoc gc apply")
    expect_bytes(
        obfuscate_update_v2(from_hex(gc_v2)),
        "00000101000001090906617272617930050101010000010100760000",
        "obfuscate v2 subdoc gc false",
    )
    expect_bytes(convert_update_v1_to_v2(from_hex(gc_v1)), gc_v2, "convert subdoc gc v1 to v2")
    expect_bytes(convert_update_v2_to_v1(from_hex(gc_v2)), gc_v1, "convert subdoc gc v2 to v1")

    var named = array_doc(1)
    var named_keys = List[String]()
    var named_values = List[AnyValue]()
    named.insert_subdoc(0, "sub", any_object(named_keys, named_values))
    var named_v1 = String("01010100090105617272617903737562760000")
    var named_v2 = String("00000101000001090b086172726179737562050301010000010100760000")
    expect(named, "", named_v1, "v2 subdoc named keeps v1")
    expect_bytes(named.encode_update_v2(), named_v2, "v2 subdoc named")
    if named.subdoc_guid(0) != "sub":
        raise Error("v2 subdoc named guid")

    var gone = array_doc(1)
    var gone_keys = List[String]()
    var gone_values = List[AnyValue]()
    gone.insert_subdoc(0, "abc", any_object(gone_keys, gone_values))
    gone.delete(0, 1)
    var gone_v1 = String("010101000101056172726179010101010001")
    var gone_v2 = String("0000010100000101070561727261790501010001010101000101010000")
    expect(gone, "", gone_v1, "v2 subdoc delete keeps v1")
    expect_bytes(gone.encode_update_v2(), gone_v2, "v2 subdoc delete")
    if gone.any_length() != 0:
        raise Error("v2 subdoc delete length")
    var gone_decoded = decode_update_v2(from_hex(gone_v2))
    if len(gone_decoded.structs) != 1 or len(gone_decoded.deletes) != 1:
        raise Error("v2 subdoc delete decode count")
    expect_decode_struct(gone_decoded.structs[0], 1, 0, 1, 1, "v2 subdoc delete struct")
    expect_decode_delete(gone_decoded.deletes[0], 1, 0, 1, "v2 subdoc delete range")
    expect_bytes(gone_decoded.encode_v2(), gone_v2, "v2 subdoc delete rewrite")
    var gone_read = array_doc(7)
    gone_read.apply_update_v2(from_hex(gone_v2))
    expect(gone_read, "", gone_v1, "v2 subdoc delete apply")
    if gone_read.any_length() != 0:
        raise Error("v2 subdoc delete apply length")


def check_v2_subdoc_map() raises:
    var one = map_doc(1)
    var one_keys = List[String]()
    var one_values = List[AnyValue]()
    one.map_set_subdoc("k", "abc", any_object(one_keys, one_values))
    var one_v1 = String("010101002901036d6170016b03616263760000")
    var one_v2 = String("00000101000001290b076d61706b61626303010301010000010100760000")
    expect_bytes(one.encode_update(), one_v1, "v2 map subdoc keeps v1")
    expect_bytes(one.encode_update_v2(), one_v2, "v2 map subdoc")
    if one.map_subdoc_guid("k") != "abc":
        raise Error("v2 map subdoc guid")
    var one_opts = one.map_subdoc_opts("k")
    if one_opts.tag != 118 or one_opts.number != 0:
        raise Error("v2 map subdoc opts")
    var one_decoded = decode_update_v2(from_hex(one_v2))
    if len(one_decoded.structs) != 1 or len(one_decoded.deletes) != 0:
        raise Error("v2 map subdoc decode count")
    expect_decode_struct(one_decoded.structs[0], 1, 0, 1, 9, "v2 map subdoc decode")
    expect_bytes(one_decoded.encode_v2(), one_v2, "v2 map subdoc rewrite")
    var one_read = map_doc(3)
    one_read.apply_update_v2(from_hex(one_v2))
    expect_bytes(one_read.encode_update(), one_v1, "v2 map subdoc apply")
    if one_read.map_subdoc_guid("k") != "abc":
        raise Error("v2 map subdoc apply guid")
    var one_again = map_doc(4)
    read_update_v2(one_again, from_hex(one_v2))
    expect_bytes(one_again.encode_update(), one_v1, "read v2 map subdoc")
    if one_again.map_subdoc_guid("k") != "abc":
        raise Error("read v2 map subdoc guid")
    expect_vector(
        encode_state_vector_from_update_v2(from_hex(one_v2)),
        "010101",
        "v2 map subdoc vector",
    )
    var one_meta = parse_update_meta_v2(from_hex(one_v2))
    if len(one_meta.from_pairs) != 1 or len(one_meta.to_pairs) != 1:
        raise Error("v2 map subdoc meta count")
    expect_pair(one_meta.from_pairs[0], 1, 0, "v2 map subdoc meta from")
    expect_pair(one_meta.to_pairs[0], 1, 1, "v2 map subdoc meta to")
    expect_event(log_update_v2(from_hex(one_v2)), "struct 1 0 1 9", "log v2 map subdoc")
    expect_bytes(one.encode_diff_v2(from_hex("00")), one_v2, "v2 map subdoc diff empty")
    expect_bytes(
        one.encode_diff_v2(from_hex("010101")),
        "00000000000001000000000000",
        "v2 map subdoc diff covered",
    )
    expect_bytes(
        obfuscate_update_v2(from_hex(one_v2)),
        "000001010000012909056d6170303003410001010000010100760000",
        "obfuscate v2 map subdoc",
    )
    expect_bytes(convert_update_v1_to_v2(from_hex(one_v1)), one_v2, "convert map subdoc v1 to v2")
    expect_bytes(convert_update_v2_to_v1(from_hex(one_v2)), one_v1, "convert map subdoc v2 to v1")


def check_v2_subdoc_merge() raises:
    var left = array_doc(1)
    var left_keys = List[String]()
    var left_values = List[AnyValue]()
    left.insert_subdoc(0, "a", any_object(left_keys, left_values))
    var right = array_doc(2)
    var right_keys = List[String]()
    var right_values = List[AnyValue]()
    right.insert_subdoc(0, "b", any_object(right_keys, right_values))
    var right_v1 = String("0101020009010561727261790162760000")
    var right_v2 = String("00000102000001090906617272617962050101010000010100760000")
    expect(right, "", right_v1, "v2 client 2 subdoc keeps v1")
    expect_bytes(right.encode_update_v2(), right_v2, "v2 client 2 subdoc")
    var merged = merge_updates_v2(pack2(left.encode_update_v2(), right.encode_update_v2()))
    expect_bytes(
        merged,
        "000002020100000109110c617272617962617272617961050105010101000002010076000100760000",
        "merge v2 subdoc",
    )
    var merged_doc = array_doc(9)
    merged_doc.apply_update_v2(merged)
    if merged_doc.any_length() != 2 or merged_doc.subdoc_guid(0) != "a" or merged_doc.subdoc_guid(1) != "b":
        raise Error("merge v2 subdoc guids")
    expect_bytes(
        merged_doc.encode_update(),
        "0201020009010561727261790162760001010009010561727261790161760000",
        "merge v2 subdoc applied",
    )
    expect_vector(
        encode_state_vector_from_update_v2(
            from_hex("00000101000001090b086172726179616263050301010000010100760000")
        ),
        "010101",
        "v2 subdoc vector after merge",
    )
    var abc_meta = parse_update_meta_v2(
        from_hex("00000101000001090b086172726179616263050301010000010100760000")
    )
    if len(abc_meta.from_pairs) != 1 or len(abc_meta.to_pairs) != 1:
        raise Error("v2 subdoc meta after merge count")
    expect_pair(abc_meta.from_pairs[0], 1, 0, "v2 subdoc meta after merge from")
    expect_pair(abc_meta.to_pairs[0], 1, 1, "v2 subdoc meta after merge to")

    var hi_v1 = String("010101000401047465787402686900")
    var hi_v2 = String("0000010100000104090674657874686904020101000001010000")
    expect_bytes(convert_update_v1_to_v2(from_hex(hi_v1)), hi_v2, "convert hi stays v2 after subdoc")
    expect_bytes(convert_update_v2_to_v1(from_hex(hi_v2)), hi_v1, "convert hi stays v1 after subdoc")
    var array_v1 = String("010101000801056172726179017d0100")
    var array_v2 = String("0000010100000108070561727261790501010001010101007d0100")
    expect_bytes(convert_update_v1_to_v2(from_hex(array_v1)), array_v2, "convert array stays v2 after subdoc")
    expect_bytes(convert_update_v2_to_v1(from_hex(array_v2)), array_v1, "convert array stays v1 after subdoc")
    var map_v1 = String("010101002801036d61700161017d0100")
    var map_v2 = String("000001010000012807046d617061030101010001010101007d0100")
    expect_bytes(convert_update_v1_to_v2(from_hex(map_v1)), map_v2, "convert map stays v2 after subdoc")
    expect_bytes(convert_update_v2_to_v1(from_hex(map_v2)), map_v1, "convert map stays v1 after subdoc")
    var xml_v2 = String("0001000101000001070704786d6c700301010101030001010000")
    var nested_v2 = String("00000101000001070705617272617905010101010001010000")
    var binary_v2 = String("000001010000010307056172726179050101000001010002040500")
    var json_v2 = String("00000101000001020c096172726179226869220504010100010101010000")
    expect_bytes(
        decode_update_v2(from_hex(xml_v2)).encode_v2(),
        xml_v2,
        "xml v2 stays after subdoc",
    )
    expect_bytes(
        decode_update_v2(from_hex(nested_v2)).encode_v2(),
        nested_v2,
        "nested v2 stays after subdoc",
    )
    expect_bytes(
        decode_update_v2(from_hex(binary_v2)).encode_v2(),
        binary_v2,
        "binary v2 stays after subdoc",
    )
    expect_bytes(
        decode_update_v2(from_hex(json_v2)).encode_v2(),
        json_v2,
        "json v2 stays after subdoc",
    )
    var gc = decode_update(from_hex("01010100000300"))
    if len(gc.structs) != 1 or len(gc.deletes) != 0:
        raise Error("gc stays after subdoc")
    expect_bytes(gc.encode(), "01010100000300", "gc round trip after subdoc")



def check_apply_events() raises:
    var fresh_text = Doc(2)
    if text_event(fresh_text) != "":
        raise Error("text event before apply")
    fresh_text.apply_update(from_hex("010101000401047465787402686900"))
    expect_event(text_event(fresh_text), "[{\"insert\":\"hi\"}]", "apply hi")
    if last_transaction(fresh_text).has_origin:
        raise Error("apply hi origin")
    if last_transaction(fresh_text).local or len(last_transaction(fresh_text).after_clients) != 1:
        raise Error("apply hi stored transaction")
    fresh_text.apply_update(from_hex("010101000401047465787402686900"))
    expect_event(text_event(fresh_text), "[{\"insert\":\"hi\"}]", "duplicate apply hi")

    var v2_text = Doc(3)
    if text_event(v2_text) != "":
        raise Error("text event before v2 apply")
    v2_text.apply_update_v2(from_hex("0000010100000104090674657874686904020101000001010000"))
    expect_event(text_event(v2_text), "[{\"insert\":\"hi\"}]", "apply v2 hi")
    v2_text.apply_update_v2(from_hex("0000010100000104090674657874686904020101000001010000"))
    expect_event(text_event(v2_text), "[{\"insert\":\"hi\"}]", "duplicate apply v2 hi")

    var read_text = Doc(4)
    read_update(read_text, from_hex("010101000401047465787402686900"))
    expect_event(text_event(read_text), "[{\"insert\":\"hi\"}]", "read hi")
    var read_v2_text = Doc(5)
    read_update_v2(
        read_v2_text, from_hex("0000010100000104090674657874686904020101000001010000")
    )
    expect_event(text_event(read_v2_text), "[{\"insert\":\"hi\"}]", "read v2 hi")

    var fresh_array = array_doc(2)
    if array_event(fresh_array) != "":
        raise Error("array event before apply")
    fresh_array.apply_update(from_hex("010101000801056172726179017d0100"))
    expect_event(array_event(fresh_array), "[{\"insert\":[1]}]", "apply array 1")
    var v2_array = array_doc(3)
    v2_array.apply_update_v2(from_hex("0000010100000108070561727261790501010001010101007d0100"))
    expect_event(array_event(v2_array), "[{\"insert\":[1]}]", "apply v2 array 1")
    var read_array = array_doc(4)
    read_update(read_array, from_hex("010101000801056172726179017d0100"))
    expect_event(array_event(read_array), "[{\"insert\":[1]}]", "read array 1")
    var read_v2_array = array_doc(5)
    read_update_v2(
        read_v2_array, from_hex("0000010100000108070561727261790501010001010101007d0100")
    )
    expect_event(array_event(read_v2_array), "[{\"insert\":[1]}]", "read v2 array 1")

    var fresh_map = map_doc(2)
    if map_event(fresh_map) != "":
        raise Error("map event before apply")
    fresh_map.apply_update(from_hex("010101002801036d61700161017d0100"))
    expect_event(map_event(fresh_map), "{\"a\":{\"action\":\"add\"}}", "apply map a")
    var v2_map = map_doc(3)
    v2_map.apply_update_v2(from_hex("000001010000012807046d617061030101010001010101007d0100"))
    expect_event(map_event(v2_map), "{\"a\":{\"action\":\"add\"}}", "apply v2 map a")
    var read_map = map_doc(4)
    read_update(read_map, from_hex("010101002801036d61700161017d0100"))
    expect_event(map_event(read_map), "{\"a\":{\"action\":\"add\"}}", "read map a")
    var read_v2_map = map_doc(5)
    read_update_v2(
        read_v2_map, from_hex("000001010000012807046d617061030101010001010101007d0100")
    )
    expect_event(map_event(read_v2_map), "{\"a\":{\"action\":\"add\"}}", "read v2 map a")

    var fresh_xml = Doc(2, "xml", "xml")
    if xml_event(fresh_xml) != "":
        raise Error("xml event before apply")
    fresh_xml.apply_update(from_hex("01010100070103786d6c03017000"))
    expect_event(
        xml_event(fresh_xml),
        "{\"childListChanged\":true,\"attributesChanged\":[],\"delta\":[{\"insert\":[\"<p></p>\"]}],\"keys\":{}}",
        "apply xml p",
    )
    var v2_xml = Doc(3, "xml", "xml")
    v2_xml.apply_update_v2(from_hex("0001000101000001070704786d6c700301010101030001010000"))
    expect_event(
        xml_event(v2_xml),
        "{\"childListChanged\":true,\"attributesChanged\":[],\"delta\":[{\"insert\":[\"<p></p>\"]}],\"keys\":{}}",
        "apply v2 xml p",
    )
    var read_xml = Doc(4, "xml", "xml")
    read_update(read_xml, from_hex("01010100070103786d6c03017000"))
    expect_event(
        xml_event(read_xml),
        "{\"childListChanged\":true,\"attributesChanged\":[],\"delta\":[{\"insert\":[\"<p></p>\"]}],\"keys\":{}}",
        "read xml p",
    )
    var read_v2_xml = Doc(5, "xml", "xml")
    read_update_v2(
        read_v2_xml, from_hex("0001000101000001070704786d6c700301010101030001010000")
    )
    expect_event(
        xml_event(read_v2_xml),
        "{\"childListChanged\":true,\"attributesChanged\":[],\"delta\":[{\"insert\":[\"<p></p>\"]}],\"keys\":{}}",
        "read v2 xml p",
    )

    var bold = Doc(2)
    bold.apply_update(
        from_hex(
            "010301000401047465787402686946010004626f6c64047472756586010104626f6c64046e756c6c00"
        )
    )
    expect_event(
        text_event(bold),
        "[{\"insert\":\"hi\",\"attributes\":{\"bold\":true}}]",
        "apply bold hi",
    )

    var x_source = Doc(1)
    x_source.insert(0, "hi")
    var x_before = x_source.encode_state_vector()
    x_source.insert(1, "X")
    var x_update = x_source.encode_diff(x_before)
    var marked = Doc(2)
    marked.apply_update(from_hex("010101000401047465787402686900"))
    marked.apply_update(x_update)
    if marked.to_string() != "hXi":
        raise Error("apply X text")
    expect_event(text_event(marked), "[{\"retain\":1},{\"insert\":\"X\"}]", "apply X")

    var cut_source = Doc(1)
    cut_source.insert(0, "hi")
    var cut_before = cut_source.encode_state_vector()
    cut_source.delete(0, 1)
    var cut_update = cut_source.encode_diff(cut_before)
    var cut_event = Doc(2)
    cut_event.apply_update(from_hex("010101000401047465787402686900"))
    cut_event.apply_update(cut_update)
    if cut_event.to_string() != "i":
        raise Error("apply delete text")
    expect_event(text_event(cut_event), "[{\"delete\":1}]", "apply delete start")

    var array_source = array_doc(1)
    var three = List[AnyValue]()
    three.append(any_int(1))
    three.append(any_int(2))
    three.append(any_int(3))
    array_source.insert_any(0, three)
    var array_prefix = array_source.encode_update()
    var array_before = array_source.encode_state_vector()
    array_source.delete(1, 1)
    var array_cut = array_source.encode_diff(array_before)
    var cut_array = array_doc(2)
    cut_array.apply_update(array_prefix)
    cut_array.apply_update(array_cut)
    if cut_array.any_length() != 2:
        raise Error("apply array delete length")
    expect_event(
        array_event(cut_array),
        "[{\"retain\":1},{\"delete\":1}]",
        "apply array delete mid",
    )

    var map_source = map_doc(1)
    map_source.map_set("a", any_int(1))
    var map_prefix = map_source.encode_update()
    var map_before = map_source.encode_state_vector()
    map_source.map_set("a", any_int(2))
    var map_update = map_source.encode_diff(map_before)
    var updated_map = map_doc(2)
    updated_map.apply_update(map_prefix)
    updated_map.apply_update(map_update)
    expect_any(updated_map.map_get("a"), 125, 2, "", "apply map update value")
    expect_event(
        map_event(updated_map),
        "{\"a\":{\"action\":\"update\",\"oldValue\":1}}",
        "apply map update",
    )

    var gone_source = map_doc(1)
    gone_source.map_set("a", any_int(1))
    var gone_prefix = gone_source.encode_update()
    var gone_before = gone_source.encode_state_vector()
    gone_source.map_delete("a")
    var gone_update = gone_source.encode_diff(gone_before)
    var gone_map = map_doc(2)
    gone_map.apply_update(gone_prefix)
    gone_map.apply_update(gone_update)
    if gone_map.map_has("a"):
        raise Error("apply map delete still has a")
    expect_event(
        map_event(gone_map),
        "{\"a\":{\"action\":\"delete\",\"oldValue\":1}}",
        "apply map delete",
    )

    var mixed = Doc(2)
    mixed.insert(0, "Z")
    expect_event(text_event(mixed), "[{\"insert\":\"Z\"}]", "local Z")
    mixed.apply_update(from_hex("010101000401047465787402686900"))
    if mixed.to_string() != "hiZ":
        raise Error("local Z then apply hi")
    expect_event(text_event(mixed), "[{\"insert\":\"hi\"}]", "apply hi after Z")

    var nested = array_doc(1)
    if nested.insert_type(0, "map") != 0:
        raise Error("nested type clock")
    var nested_before = array_event(nested)
    nested.nested_map_set(1, 0, "k", any_int(1))
    if array_event(nested) != nested_before:
        raise Error("nested map set recorded " + array_event(nested))

    var undone = Doc(1)
    manager(undone)
    undone.insert(0, "hi")
    undo(undone)
    if text_event(undone) != '[{"delete":2}]':
        raise Error("undo event " + text_event(undone))

    var gc = Doc(2)
    gc.apply_update(from_hex("01010100000300"))
    expect(gc, "", "0101010000030101010003", "apply gc round trip")


def main() raises:
    check_cases_1()
    check_cases_2()
    check_cases_3()
    check_cases_4()
    check_cases_5()
    check_cases_6()
    check_cases_7()
    check_cases_8()
    check_cases_9()
    check_cases_10()
    check_to_json()
    check_decode_updates()
    check_decode_updates_v2()
    check_log_type()
    check_log_updates()
    check_obfuscate_updates()
    check_transact()
    check_last_transaction()
    check_undo()
    check_events()
    check_apply_events()
    check_users()
    check_cleanup_ytext()
    check_struct_root_connector()
    check_delta()
    check_v2_updates()
    check_v2_format()
    check_v2_array()
    check_v2_array_delete_diff()
    check_v2_array_merge_convert()
    check_v2_map()
    check_v2_map_delete_diff()
    check_v2_map_merge_convert()
    check_v2_binary()
    check_v2_binary_map()
    check_v2_binary_mixed_diff()
    check_v2_binary_merge()
    check_v2_json()
    check_v2_json_values()
    check_v2_json_delete_diff()
    check_v2_json_merge_convert()
    check_v2_xml()
    check_v2_xml_children()
    check_v2_xml_hook_fragment()
    check_v2_xml_delete_diff()
    check_v2_xml_merge_convert()
    check_v2_nested()
    check_v2_nested_map_set()
    check_v2_nested_text()
    check_v2_nested_array()
    check_v2_nested_map_root()
    check_v2_nested_merge()
    check_v2_subdoc()
    check_v2_subdoc_pair()
    check_v2_subdoc_opts()
    check_v2_subdoc_map()
    check_v2_subdoc_merge()
