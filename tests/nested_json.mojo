from ymo.doc import Doc, AnyValue, any_number, any_undefined, any_string


def main() raises:
    var doc = Doc(42, "map", "map")
    var items = doc.map_set_type("items", "array")
    var item = doc.nested_insert_type(42, items, 0, "map")
    var title = doc.nested_map_set_type(42, item, "title", "text")
    doc.nested_insert(42, title, 0, "a\"b")
    doc.nested_map_set(42, item, "cost", any_number(0.125))
    doc.nested_map_set(42, item, "unset", any_undefined())
    var extras = List[AnyValue]()
    extras.append(any_undefined())
    extras.append(any_string("end"))
    doc.nested_insert_any(42, items, 1, extras)
    var expected = "{\"items\":[{\"title\":\"a\\\"b\",\"cost\":0.125},null,\"end\"]}"
    if doc.to_json() != expected:
        raise Error(doc.to_json())
    var peer = Doc(43, "map", "map")
    peer.apply_update_v2(doc.encode_update_v2())
    if peer.to_json() != expected:
        raise Error(peer.to_json())
    peer.nested_delete(42, items, 0, 1)
    doc.apply_update(peer.encode_update())
    if doc.to_json() != "{\"items\":[null,\"end\"]}":
        raise Error(doc.to_json())
