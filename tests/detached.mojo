"""Native preliminary construction and clone fixtures from Yjs 13.6.33."""
from ymo.any import ANY_BIGINT, _from_hex, _to_hex, any_bigint, any_bool, any_bytes
from ymo.any import any_bytes_data, any_child, any_int, any_null, any_object, any_string, any_undefined
from ymo.binary import bytes_equal
from ymo.doc import SNAP_TYPE, Doc, Target, snapshot
from ymo.delta import text_delta
from ymo.detached import DetachedType, clone_type, insert_clone, integrate_type, set_clone


def check(value: Bool, label: String) raises:
    if not value:
        raise Error(label)


def xml(doc: Doc, target: Target) raises -> String:
    return doc.store._xml_node(doc.store._get(doc.store._must_start(target.client, target.clock)))


def rich_xml_clone() raises:
    # Source and expected destination generated independently with the pinned
    # Yjs module. Its XmlText clone omits the whole-text "whole" attribute.
    var source = Doc(601, "xml", "xml", gc=False)
    source.apply_update_v2(_from_hex("000300030c03d9091f11000302060301460a030142060301664200061001020e01021507010600860184018602c601c500c603c500c601286155786d6c53454354494f4e626f6c64746f6e65666c616741f09f988042626f6c64746f6e65666c6167746f6e65666c6167746f6e65666c6167746f6e65626f6c64746f6e65626f6c6477686f6c6564617461726f6c6503074401030144090544000301000002030602410101170076010472616e6b7a000000000000000276010372617774020507787e7e7e7e7e76010269647a00000000000000637601037261777402050778760103726177740205077e740203047e76010472616e6b7a00000000000000027a000000000000002a7602016e7a000000000000000701757f77046e6f746500"))
    var original = source.encode_update_v2()
    var element = Target("xml", 601, 0)
    var text = Target("xml", 601, 1)
    var template = clone_type(source, element)
    check(template.type_name() == "xml-element" and template.node_name() == "SECTION", "XML metadata")
    var out = Doc(602, "a", "array", gc=False)
    var copied = insert_clone(out, 0, template)
    var copied_text = Target("a", 602, 1)
    var expected = "<section data=\"[object Object]\" role=\"note\"><bold rank=\"2\"><flag><tone raw=\"5,7\">A😀</tone></flag></bold><bold rank=\"2\">[object Object]</bold><tone raw=\"5,7\">3,4</tone><bold rank=\"2\"><flag><tone raw=\"5,7\">B</tone></flag></bold></section>"
    check(xml(out, copied) == expected, "cloned XML rendering: " + xml(out, copied))
    check(len(out.get_attributes(copied_text)) == 0, "upstream drops whole-text attributes")
    check(source.get_attribute("whole", text).value.tag == ANY_BIGINT, "source whole-text attribute")
    check(bytes_equal(source.encode_update_v2(), original), "source immutable after clone")
    var delta = text_delta(out, copied_text)
    check(len(delta) == 4 and delta[0].text == "A😀" and delta[3].text == "B", "rich clone delta")
    check(any_child(delta[1].embed.value().value, 0).number == 99, "BigInt value embed")
    check(_to_hex(any_bytes_data(delta[2].embed.value().value)) == "0304", "binary value embed")
    check(any_child(delta[0].attributes["bold"], 0).tag == ANY_BIGINT, "typed inline mark")
    var wire = out.encode_update_v2()
    check(_to_hex(wire) == "000300030e03da09160800030206030d6c000017070106008601840086038500860185008603840086022861566153454354494f4e626f6c64746f6e65666c616741f09f9880626f6c64746f6e65666c6167626f6c64626f6c64746f6e65746f6e65626f6c64746f6e65666c616742626f6c64746f6e65666c616764617461726f6c65010744010344080144030301000002030602410001180076010472616e6b7a000000000000000276010372617774020507787e7e7e76010472616e6b7a000000000000000276010269647a00000000000000637e76010372617774020507740203047e76010472616e6b7a000000000000000276010372617774020507787e7e7e7602016e7a000000000000000701757f77046e6f746500", "Yjs clone bytes: " + _to_hex(wire))
    var peer = Doc(603, "a", "array")
    peer.apply_update_v2(wire)
    check(xml(peer, copied) == expected, "peer sees clone")
    var old = snapshot(source)
    source.set_attribute("role", any_string("changed"), element)
    source.nested_delete(text.client, text.clock, 0, 1)
    var historical = clone_type(source, element, old^)
    var historical_doc = Doc(604, "a", "array")
    var historical_copy = insert_clone(historical_doc, 0, historical)
    check(xml(historical_doc, historical_copy) == expected, "snapshot clone")


def native_preliminary() raises:
    var title = DetachedType("text", text="done")
    title.set("whole", any_string("preliminary"))
    var record = DetachedType("map")
    record.set("n", any_bigint(7))
    record.set_type("title", title)
    var fragment = DetachedType("xml-fragment")
    fragment.append_type(DetachedType("xml-text", text="raw"))
    var items = DetachedType("array")
    items.append(any_undefined())
    items.append(any_bytes([UInt8(8), UInt8(9)]))
    items.append_type(record)
    items.append_type(fragment)
    var source = Doc(610, "m", "map", gc=False)
    var array = set_clone(source, "items", items)
    var values = source.array_slice(target=array)
    check(len(values) == 4 and values[0].value.tag == any_undefined().tag, "native mixed array")
    check(_to_hex(any_bytes_data(values[1].value)) == "0809", "native binary array value")
    var map = values[2].target.value()
    check(source.map_value("n", map).value.tag == ANY_BIGINT, "native nested map")
    var text = source.map_value("title", map).target.value()
    check(source.nested_to_string(text.client, text.clock) == "done", "native nested text")
    check(source.get_attribute("whole", text).value.text == "preliminary", "preliminary whole-text attribute")
    var clone = clone_type(source)
    var out = Doc(611, "m", "map")
    integrate_type(out, clone)
    var out_array = out.map_value("items").target.value()
    var out_map = out.array_get(2, out_array).target.value()
    var out_text = out.map_value("title", out_map).target.value()
    check(len(out.get_attributes(out_text)) == 0, "nested text clone follows upstream")
    check(out.map_value("n", out_map).value.number == 7, "nested map clone content")
    check(out.array_get(3, out_array).kind == SNAP_TYPE, "nested fragment clone")
    source.map_put("n", any_int(9), map)
    check(out.map_value("n", out_map).value.number == 7, "fresh clone identities")
    var before = out.encode_update_v2()
    try:
        integrate_type(out, clone)
    except:
        pass
    else:
        raise Error("nonempty integration accepted")
    check(bytes_equal(out.encode_update_v2(), before), "nonempty integration has no writes")


def preliminary_embeds_and_rejections() raises:
    var map = DetachedType("map")
    map.set("n", any_int(2))
    var text = DetachedType("xml-text", text="a")
    text.append_embed_type(map, any_object(["mark"], [any_bigint(3)]))
    text.append_text("b")
    var source = Doc(620, "x", "xml", gc=False)
    var target = insert_clone(source, 0, text)
    var delta = text_delta(source, target)
    check(len(delta) == 3 and delta[1].embed.value().kind == SNAP_TYPE, "native shared embed")
    check(delta[1].attributes["mark"].number == 3, "native shared embed marks")
    check(source.map_value("n", delta[1].embed.value().target.value()).value.number == 2, "native shared embed content")
    var before = source.encode_update_v2()
    try:
        _ = clone_type(source, target)
    except:
        pass
    else:
        raise Error("attached text embed clone accepted")
    check(bytes_equal(source.encode_update_v2(), before), "rejected clone keeps source")
    var element = DetachedType("xml-element", "p")
    element.set_type("nested", map)
    var element_target = insert_clone(source, 1, element)
    before = source.encode_update_v2()
    try:
        _ = clone_type(source, element_target)
    except:
        pass
    else:
        raise Error("attached shared XML attribute clone accepted")
    check(bytes_equal(source.encode_update_v2(), before), "rejected XML clone keeps source")
    try:
        _ = insert_clone(source, 2, text, attributes=any_object(["x"], [any_bool(True)]))
    except:
        pass
    else:
        raise Error("inline marks on XML parent accepted")
    check(bytes_equal(source.encode_update_v2(), before), "preflight has no partial insertion")
    try:
        text.append_embed(any_null())
    except:
        pass
    else:
        raise Error("null preliminary embed accepted")
    var empty = Doc(621, "t", "text")
    var ordinary = DetachedType("text", text="ready\n")
    integrate_type(empty, ordinary)
    check(empty.to_string() == "ready\n", "integrated native text")
    var selected = Doc(622, "selected", "text")
    selected.select_root("destination", "array")
    selected.select_root("selected", "text")
    _ = insert_clone(selected, 0, ordinary, Target("destination"))
    check(selected.kind == "text" and selected.store.root == "selected", "root selection restored")


def numeric_xml_attributes() raises:
    var element = DetachedType("xml-element", "P")
    element.set("10", any_string("ten"))
    element.set("2", any_string("two"))
    element.set("x", any_string("ex"))
    var source = Doc(630, "x", "xml", gc=False)
    var original = insert_clone(source, 0, element)
    var cloned = clone_type(source, original)
    var out = Doc(631, "a", "array", gc=False)
    _ = insert_clone(out, 0, cloned)
    check(_to_hex(out.encode_update_v2()) == "00010003f7090202010100030700280b0661503231307841010201030100000103024101010400770374776f770374656e7702657800", "XML clone uses Object attribute order")
    source.set_attribute("__proto__", any_object(["inherited"], [any_string("yes")]), original)
    var before = source.encode_update_v2()
    try:
        _ = clone_type(source, original)
    except:
        pass
    else:
        raise Error("prototype-reflecting XML clone accepted")
    check(bytes_equal(source.encode_update_v2(), before), "prototype clone rejection keeps source")
    var text = DetachedType("xml-text")
    text.append_text("v", any_object(["__proto__"], [any_object(["inherited"], [any_string("yes")])]))
    var text_target = insert_clone(source, 1, text)
    before = source.encode_update_v2()
    try:
        _ = clone_type(source, text_target)
    except:
        pass
    else:
        raise Error("prototype-reflecting inline clone accepted")
    check(bytes_equal(source.encode_update_v2(), before), "prototype inline clone rejection keeps source")


def main() raises:
    rich_xml_clone()
    native_preliminary()
    preliminary_embeds_and_rejections()
    numeric_xml_attributes()
