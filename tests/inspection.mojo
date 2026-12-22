from ymo.id import ID
from ymo.any import _from_hex, _to_hex
from ymo.doc import Doc, Target, get_item, find_index_ss, create_delete_set_from_store, find_root_type_key
from ymo.doc import obfuscate_update, obfuscate_update_v2, convert_update_v1_to_v2, convert_update_v2_to_v1


def main() raises:
    var doc = Doc(5, "body")
    doc.insert(0, "abc")
    doc.delete(1, 1)
    var block = get_item(doc, 5, 2)
    block.text = "mutated"
    if doc.to_string() != "ac" or find_index_ss(doc, 5, 2) != 2:
        raise Error("get_item was not detached")
    if not create_delete_set_from_store(doc).is_deleted(ID(5, 1)):
        raise Error("missing deleted clock")
    doc.select_root("meta", "map")
    if find_root_type_key(doc, Target("body")) != "body":
        raise Error("root lookup")
    # Generated with Yjs 13.6.33 from formatted text, a child document, an
    # XML element, and a map whose empty key must survive obfuscation.
    var update = _from_hex("010601000601017404626f6c64047472756584010002686986010204626f6c64046e756c6c09010161056368696c647601086175746f4c6f616478070101780301502801016d00017900")
    var v2 = convert_update_v1_to_v2(update)
    if _to_hex(obfuscate_update(update, formatting=False)) != "010601000601017404626f6c64047472756584010002313186010204626f6c64046e756c6c09010161013376000701017803066e6f64652d342801016d00017d0500":
        raise Error("formatting switch")
    if _to_hex(obfuscate_update(update, subdocs=False)) != "01060100060101740130077b2269223a307d8401000231318601020130046e756c6c09010161056368696c647601086175746f4c6f6164780701017803066e6f64652d342801016d00017d0500":
        raise Error("subdoc switch")
    if _to_hex(obfuscate_update(update, yxml=False)) != "01060100060101740130077b2269223a307d8401000231318601020130046e756c6c0901016101337600070101780301502801016d00017d0500":
        raise Error("XML switch")
    var kept = obfuscate_update_v2(v2, False, False, False)
    if _to_hex(convert_update_v2_to_v1(kept)) != "010601000601017404626f6c64047472756584010002313186010204626f6c64046e756c6c09010161056368696c647601086175746f4c6f616478070101780301502801016d00017d0500":
        raise Error("v2 flags")
