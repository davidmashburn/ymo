"""Native typed delta fixtures compared with Yjs 13.6.33.

Fixtures use applyDelta with BigInt, bytes, nested undefined, NaN, infinities,
negative zero, non-BMP text, formatting, deletion and trailing newlines.
"""
from std.collections import Dict, List, Optional
from ymo.any import any_string, AnyValue, any_array, any_bigint, any_bool, any_bytes
from ymo.any import any_f32, any_f64, any_int, any_null, any_number, any_object, any_undefined
from ymo.any import encode_any_payload, _from_hex, _to_hex
from ymo.doc import DELTA_DELETE, DELTA_INSERT, DELTA_RETAIN, SNAP_TYPE
from ymo.doc import Doc, SnapshotValue, Target, TextChange
from ymo.delta import apply_text_delta, text_delta


comptime _BASE = "000300030703d80e0d06000301060307000f0600860284008604850086008501843f32626f64796269676279746573666c6167736f626a61f09f98806269676279746573666c6167736f626a73697a6573697a650a04034500430145000344000101010000010f007a000000000000002a740200ff75077f7b7ff80000000000007c7f8000007cff8000007d407b3fb999999999999a7a0000000000000007760205756e7365747f016e7d037e7e7e7e7a000000000000000d7602066275666665727402050705756e7365747f7e740201027a000000000000000700"
comptime _XML = "000300030703d90e0e060003020603070011070006008602840086048500860085018440336974656d736269676279746573666c6167736f626a61f09f98806269676279746573666c6167736f626a73697a6573697a650a050345004301450003440001030100000106000110007a000000000000002a740200ff75077f7b7ff80000000000007c7f8000007cff8000007d407b3fb999999999999a7a0000000000000007760205756e7365747f016e7d037e7e7e7e7a000000000000000d7602066275666665727402050705756e7365747f7e740201027a000000000000000700"
comptime _EDIT = "000300030103da0e0c08000300420603004804040101020904008402c600c400c6251d626f647961efbfbdefbfbd62626f6c6458626f6c646e6f74656e6f74650441020401440101010000010900787e760105756e7365747f7e019a07010100"
comptime _EXTEND = "000300030303da0e0f0a000300420603004802160504010102460f04008402c600c400c60246008400862f24626f647961efbfbdefbfbd62626f6c6458626f6c646e6f74656e6f7465620a0a0a0a0a620441020401440101050101010000010c00787e760105756e7365747f7e787e019a07010100"


def check(ok: Bool, message: String) raises:
    if not ok:
        raise Error(message)


def check_value(actual: AnyValue, expected: AnyValue, message: String) raises:
    check(encode_any_payload([actual]) == encode_any_payload([expected]), message)


def flags() raises -> AnyValue:
    return any_array([
        any_undefined(), any_f64("7ff8000000000000"), any_f32("7f800000"),
        any_f32("ff800000"), AnyValue(125, 0, "-0"),
        any_number(Float64(0.1)), any_bigint(7),
    ])


def input_delta() raises -> List[TextChange]:
    var ops = List[TextChange]()
    var a = TextChange(DELTA_INSERT, 3)
    a.text = "a😀"
    a.attributes["big"] = any_bigint(42)
    a.attributes["bytes"] = any_bytes([UInt8(0), UInt8(255)])
    a.attributes["flags"] = flags()
    a.attributes["obj"] = any_object(["unset", "n"], [any_undefined(), any_int(3)])
    ops.append(a)
    var b = TextChange(DELTA_INSERT, 1)
    b.embed = SnapshotValue(any_object(
        ["buffer", "unset"], [any_bytes([UInt8(5), UInt8(7)]), any_undefined()],
    ))
    b.attributes["size"] = any_bigint(13)
    ops.append(b)
    var c = TextChange(DELTA_INSERT, 1)
    c.embed = SnapshotValue(any_bytes([UInt8(1), UInt8(2)]))
    ops.append(c)
    var d = TextChange(DELTA_INSERT, 1)
    d.embed = SnapshotValue(any_bigint(7))
    ops.append(d)
    var e = TextChange(DELTA_INSERT, 1)
    e.text = "\n"
    ops.append(e)
    return ops^


def check_snapshot(ops: List[TextChange]) raises:
    var expected = input_delta()
    check(len(ops) == len(expected), "snapshot operation count")
    for at in range(len(expected)):
        var a = ops[at]
        var b = expected[at]
        check(a.action == DELTA_INSERT and a.length == b.length and a.text == b.text, "snapshot text or UTF16 length")
        check(Bool(a.embed) == Bool(b.embed), "snapshot embed presence")
        if a.embed:
            check_value(a.embed.value().value, b.embed.value().value, "snapshot Any embed")
        check(len(a.attributes) == len(b.attributes), "snapshot attribute count")
        for key in b.attributes:
            check(key in a.attributes, "missing snapshot mark")
            check_value(a.attributes[key], b.attributes[key], "snapshot typed mark")


def check_root() raises:
    var doc = Doc(920, "body", gc=False)
    apply_text_delta(doc, input_delta())
    check(_to_hex(doc.encode_update_v2()) == _BASE, "Yjs typed applyDelta v2 bytes")
    check_snapshot(text_delta(doc))
    var peer = Doc(930, "body", gc=False)
    peer.apply_update_v2(_from_hex(_BASE))
    check_snapshot(text_delta(peer))
    var read = text_delta(peer)
    read[0].attributes["big"] = any_int(0)
    check_value(peer.text_attributes(0)["big"], any_bigint(42), "snapshot marks alias document")
    var replay = Doc(920, "body", gc=False)
    replay.select_root("other", "map")
    apply_text_delta(replay, text_delta(peer), Target("body"))
    check(replay.store.root == "other" and replay.kind == "map", "explicit target changes selection")
    check(_to_hex(replay.encode_update_v2()) == _BASE, "Yjs toDelta replay v2 bytes")
    check_snapshot(text_delta(replay, Target("body")))


def edit_delta() raises -> List[TextChange]:
    var ops = List[TextChange]()
    ops.append(TextChange(DELTA_RETAIN, 1))
    ops.append(TextChange(DELTA_DELETE, 1))
    var insert = TextChange(DELTA_INSERT, 1)
    insert.text = "X"
    insert.attributes["bold"] = any_bool(True)
    ops.append(insert)
    var retain = TextChange(DELTA_RETAIN, 1)
    retain.attributes["note"] = any_object(["unset"], [any_undefined()])
    ops.append(retain)
    return ops^


def check_edit(ops: List[TextChange]) raises:
    check(len(ops) == 4, "edited snapshot count")
    check(ops[0].text == "a" and len(ops[0].attributes) == 0, "initial plain text")
    check(ops[1].text == "X" and ops[1].length == 1, "inserted text")
    check_value(ops[1].attributes["bold"], any_bool(True), "inserted mark")
    check(ops[2].text == "�" and ops[2].length == 1, "split UTF16 replacement")
    check_value(ops[2].attributes["note"], any_object(["unset"], [any_undefined()]), "retained typed mark")
    check(ops[3].text == "b" and len(ops[3].attributes) == 0, "restored plain text")


def check_edits() raises:
    var doc = Doc(922, "body", gc=False)
    doc.insert(0, "a😀b")
    apply_text_delta(doc, edit_delta())
    check(doc.to_string() == "aX�b", "UTF16 deletion")
    check_edit(text_delta(doc))
    check(_to_hex(doc.encode_update_v2()) == _EDIT, "Yjs retain/delete/insert v2 bytes")
    var retain = TextChange(DELTA_RETAIN, 9)
    retain.attributes["b"] = any_bool(True)
    var ops = List[TextChange]()
    ops.append(retain)
    ops.append(TextChange(DELTA_DELETE, 4))
    apply_text_delta(doc, ops)
    check(doc.to_string() == "aX�b\n\n\n\n\n", "retain extends and delete stops at end")
    check(_to_hex(doc.encode_update_v2()) == _EXTEND, "Yjs overlong retain/delete v2 bytes")


def check_nested() raises:
    var doc = Doc(921, "items", "array", gc=False)
    var xml = Target("items", 921, doc.insert_type(0, "xml-text"))
    apply_text_delta(doc, input_delta(), xml)
    check(_to_hex(doc.encode_update_v2()) == _XML, "Yjs XML text typed applyDelta v2 bytes")
    check_snapshot(text_delta(doc, xml))
    var text = Target("items", 921, doc.insert_type(1, "text"))
    apply_text_delta(doc, text_delta(doc, xml), text)
    check_snapshot(text_delta(doc, text))
    for kind in [String("text"), String("xml-text")]:
        var nested = Doc(931, "items", "array", gc=False)
        var target = Target("items", 931, nested.insert_type(0, kind))
        nested.insert_with_attributes(0, "a😀b", any_object([], []), target)
        nested.select_root("other", "map")
        apply_text_delta(nested, edit_delta(), target)
        check_edit(text_delta(nested, target))
        check(nested.store.root == "other" and nested.kind == "map", "nested replay changes root selection")


def check_unsupported() raises:
    var source = Doc(940, "body", gc=False)
    var clock = source.insert_embed_type(0, "map")
    var reference = text_delta(source)
    check(len(reference) == 1 and reference[0].embed.value().kind == SNAP_TYPE, "shared embed snapshot")
    var target = reference[0].embed.value().target.value()
    check(target.root == "body" and target.client == 940 and target.clock == clock, "shared embed identity")
    var destination = Doc(941, "body", gc=False)
    var prefix = TextChange(DELTA_INSERT, 1)
    prefix.text = "x"
    var mixed = List[TextChange]()
    mixed.append(prefix)
    mixed.append(reference[0])
    try:
        apply_text_delta(destination, mixed)
    except:
        pass
    else:
        raise Error("shared reference replay accepted")
    check(destination.to_string() == "", "unsupported replay partially mutated text")
    for value in [any_null(), any_undefined()]:
        var invalid = TextChange(DELTA_INSERT, 1)
        invalid.embed = SnapshotValue(value)
        var ops = List[TextChange]()
        ops.append(prefix)
        ops.append(invalid)
        try:
            apply_text_delta(destination, ops)
        except:
            pass
        else:
            raise Error("invalid text embed replay accepted")
        check(destination.to_string() == "", "invalid embed partially mutated text")
    destination.select_root("map", "map")
    try:
        _ = text_delta(destination)
    except:
        pass
    else:
        raise Error("non-text snapshot accepted")


def check_sanitize() raises:
    var doc = Doc(947, "t")
    var op = TextChange(DELTA_INSERT, 0)
    op.text = "x😀\n\n"
    var ops = List[TextChange]()
    ops.append(op)
    apply_text_delta(doc, ops, sanitize=False)
    check(doc.to_string() == "x😀\n", "strip only final newline at physical end")
    apply_text_delta(doc, ops, sanitize=False)
    check(doc.to_string() == "x😀\n\nx😀\n", "preserve newline before existing item")
    var string_op = TextChange(DELTA_INSERT, 0)
    string_op.embed = SnapshotValue(any_string("s"))
    ops.append(string_op)
    var other = Doc(948, "t")
    apply_text_delta(other, ops, sanitize=False)
    check(other.to_string() == "x😀\n\ns", "string value follows insert semantics")
    ops.append(TextChange(DELTA_RETAIN, 1))
    ops[2].text = "invalid"
    try:
        apply_text_delta(other, ops)
    except:
        check(other.to_string() == "x😀\n\ns", "invalid operation partially applied")
        return
    raise Error("retain accepted payload")


def main() raises:
    check_sanitize()
    check_root()
    check_edits()
    check_nested()
    check_unsupported()
