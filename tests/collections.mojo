from std.collections import List
from ymo.any import AnyValue, _from_hex, _to_hex, any_int, any_bytes, any_bytes_data, any_null, any_undefined, any_is_undefined
from ymo.doc import Doc, Target, SNAP_TYPE, last_transaction, any_string


def tail() raises -> Doc:
    var doc = Doc(91, "a", "array")
    doc.array_push([any_int(1), any_int(2), any_int(3)])
    doc.delete(1, 2)
    return doc^


def main() raises:
    var values: List[AnyValue] = [any_int(4), any_bytes(_from_hex("00fb")), any_int(5), any_null()]
    var pushed = tail()
    pushed.array_push(values)
    if _to_hex(pushed.encode_update()) != "01055b0008010161017d01815b0002885b02017d04835b030200fb885b04027d057e015b010102":
        raise Error("push " + _to_hex(pushed.encode_update()))
    var inserted = tail()
    _ = inserted.array_splice(1, 0, values)
    if _to_hex(inserted.encode_update()) != "01055b0008010161017d01815b0002c85b005b01017d04c35b035b010200fbc85b045b01027d057e015b010102":
        raise Error("insert " + _to_hex(inserted.encode_update()))
    var first = tail()
    first.array_unshift(values)
    if _to_hex(first.encode_update()) != "01055b0008010161017d01815b0002485b00017d04c35b035b000200fbc85b045b00027d057e015b010102":
        raise Error("unshift")
    if pushed.to_json() != inserted.to_json() or first.to_json() != '[4,{"0":0,"1":251},5,null,1]':
        raise Error("mixed values")
    var slice = first.array_slice(-4, -1)
    if len(slice) != 3 or _to_hex(any_bytes_data(slice[0].value)) != "00fb" or slice[1].value.number != 5:
        raise Error("slice")
    if len(first.array_slice(2, 0)) != 0 or len(first.array_slice(3)) != 2:
        raise Error("slice limits")
    if not any_is_undefined(first.array_get(-1).value) or not any_is_undefined(first.array_get(5).value):
        raise Error("get limits")
    var removed = first.array_splice(1, 3, [any_int(8)])
    if len(removed) != 3 or _to_hex(any_bytes_data(removed[0].value)) != "00fb" or first.to_json() != "[4,8,1]":
        raise Error("splice")
    var wire = _to_hex(first.encode_update())
    try:
        _ = first.array_splice(2, 2, values)
    except e:
        if String(e) != "array splice range":
            raise e
    else:
        raise Error("invalid splice")
    if _to_hex(first.encode_update()) != wire:
        raise Error("invalid splice mutated array")
    var clock = first.insert_type(0, "map")
    var m = Target("a", 91, clock)
    var nested = first.nested_map_set_type(91, clock, "inner", "array")
    first.nested_map_set(91, clock, "n", any_int(7))
    first.select_root("title", "text")
    first.insert(0, "Hello")
    var a = Target("a", 91, nested)
    first.array_push(values, a)
    _ = first.array_splice(1, 2, [any_int(2)], a)
    if first.array_get(1, a).value.number != 2 or first.map_size(m) != 2:
        raise Error("nested edits")
    if first.map_entries(m)["inner"].kind != SNAP_TYPE or first.map_value("n", m).value.number != 7:
        raise Error("nested map")
    if first.array_get(0, Target("a")).target.value().clock != clock:
        raise Error("nested type identity")
    first.select_root("settings", "map")
    first.map_set("z", any_undefined())
    first.map_set("2", any_string("two"))
    first.map_set("1", any_string("one"))
    if first.map_size() != 3 or first.map_keys()[0] != "z" or not any_is_undefined(first.map_value("missing").value):
        raise Error("key iteration")
    var all = first.to_json_all()
    if all != '{"a":[{"inner":[4,2,null],"n":7},4,8,1],"title":"Hello","settings":{"1":"one","2":"two"}}':
        raise Error("all roots " + all)
    if first.store.root != "settings" or first.kind != "map":
        raise Error("lost selection")
    first.map_clear(m)
    if first.map_size(m) != 0 or first.map_size() != 3 or len(last_transaction(first).changed) != 1:
        raise Error("nested clear")
    first.map_clear()
    if first.map_size() != 0 or len(last_transaction(first).changed) != 1:
        raise Error("clear")
    var peer = Doc(92, "a", "array")
    peer.apply_update_v2(first.encode_update_v2())
    if peer.to_json() != "[{},4,8,1]":
        raise Error("remote " + peer.to_json())

    # Yjs iterates keys by the order each peer first integrated them. A
    # concurrent lower-ID writer becomes the head of the "first" chain.
    for gc in [True, False]:
        var left = Doc(50, "m", "map", gc=gc)
        var right = Doc(10, "m", "map", gc=gc)
        left.map_set("first", any_int(1))
        left.map_set("keep", any_int(2))
        right.map_set("second", any_int(3))
        right.map_set("first", any_int(4))
        left.apply_update_v2(right.encode_update_v2())
        left.map_set("third", any_int(5))
        left.map_delete("keep")
        left.map_set("keep", any_int(6))
        right.apply_update(left.encode_update())
        if left.to_json() != '{"first":1,"keep":6,"second":3,"third":5}':
            raise Error("left key order " + left.to_json())
        if right.to_json() != '{"second":3,"first":1,"keep":6,"third":5}':
            raise Error("right key order " + right.to_json())
