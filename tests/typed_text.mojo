"""Local equivalent of insert, insertEmbed and format on Yjs 13.6.33."""
from ymo.any import ANY_BIGINT, any_undefined, any_object, any_bigint, any_bytes, any_bytes_data
from ymo.any import any_child, any_f64, any_string, any_bool, any_null, _to_hex
from ymo.doc import Doc, Target


def verify(doc: Doc) raises:
    var a = doc.text_attributes(0)
    var mid = doc.text_attributes(1)
    var b = doc.text_attributes(2)
    if a["flag"].tag != any_bool(False).tag or _to_hex(any_bytes_data(a["photo"])) != "0507":
        raise Error("first character attributes")
    if len(mid) != 2 or mid["t"].tag != any_bool(True).tag or mid["flag"].tag != any_bool(False).tag:
        raise Error("embed marks")
    if b["flag"].tag != ANY_BIGINT or b["flag"].number != 1 or any_child(b["obj"], 1).tag != any_undefined().tag:
        raise Error("restored raw value")
    var id = any_child(doc.embed_value(1), 0)
    if id.tag != ANY_BIGINT or id.number != 42 or doc.to_string() != "ab":
        raise Error("embed content")


def main() raises:
    var doc = Doc(29, "text")
    var obj = any_object(["n", "m"], [any_f64("7ff8000000000000"), any_undefined()])
    var photo = any_bytes([UInt8(5), UInt8(7)])
    var attrs = any_object(["flag", "photo", "obj"], [any_bigint(1), photo, obj])
    doc.insert_with_attributes(0, "ab", attrs)
    var data = any_object(["id"], [any_bigint(42)])
    doc.insert_embed_value(1, data, any_object(["t"], [any_bool(True)]))
    doc.format_attributes(0, 2, any_object(["flag"], [any_bool(False)]))
    verify(doc)
    var state = doc.encode_update_v2()
    if _to_hex(state) != "000300030b025d1b08000304460a03054405080106481c150100860184018602c600c100c601c500c6034600c64a387465787470686f746f6f626a6162666c616770686f746f6f626a7470686f746f6f626a74666c616770686f746f6f626a666c6167666c61670405034100040503010503010405034400010100024100011300740205077602016e7b7ff8000000000000016d7f7e7e7e787e7e76010269647a000000000000002a7e7a0000000000000001740205077602016e7b7ff8000000000000016d7f797e011d0200000800":
        raise Error("typed Yjs bytes " + _to_hex(state))
    var peer = Doc(31, "text")
    peer.apply_update_v2(state)
    verify(peer)
    try:
        _ = peer.encode_update()
    except:
        pass
    else:
        raise Error("v1 JSON cannot encode bigint")
    var parent = Doc(32, "a", "array")
    var nested = Target("a", 32, parent.insert_type(0, "text"))
    parent.insert_with_attributes(0, "x", attrs, nested)
    parent.insert_embed_value(1, photo, target=nested)
    parent.format_attributes(0, 1, any_object(["flag"], [any_null()]), nested)
    if "flag" in parent.text_attributes(0, nested) or _to_hex(any_bytes_data(parent.embed_value(1, nested))) != "0507":
        raise Error("nested text")
    parent.select_root("other", "text")
    parent.insert_embed_value(0, any_string("word"))
    if parent.to_string() != "word":
        raise Error("string embed")
    for invalid in [any_null(), any_undefined()]:
        try:
            parent.insert_embed_value(0, invalid)
        except:
            continue
        raise Error("invalid embed accepted")
