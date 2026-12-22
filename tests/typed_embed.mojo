# Differential checkpoints generated with local Yjs 13.6.33, gc:false.
from std.collections import Dict, List
from ymo.any import _from_hex as from_hex, _to_hex as to_hex, _json_quote
from ymo.binary import bytes_equal
from ymo.doc import AnyValue, Doc, Event, Transaction, RelativePosition, any_int, any_string
from ymo.doc import absolute_position, encode_relative, last_transaction, manager, nested_relative_from_index
from ymo.doc import nested_to_delta, redo, relative_from_index, to_delta, undo


def check(ok: Bool, label: String) raises:
    if not ok:
        raise Error(label)


def record(event: Event, txn: Transaction, mut meta: Dict[String, String]) raises:
    var prefix = meta.get("events", "")
    if len(prefix.as_bytes()) > 0:
        prefix += "\n"
    meta["events"] = prefix + event.path + "|" + event.payload


def checkpoint(
    mut doc: Doc, label: String, expected: String, text: String, length: Int,
    events: String, wire: String, compare_wire: Bool, nested: String, xml: String,
) raises:
    check(to_delta(doc) == expected, label + " delta: " + to_delta(doc))
    check(doc.to_string() == text and doc.to_json() == text, label + " text")
    check(doc.visible_length() == length, label + " length: " + String(doc.visible_length()))
    var txn = last_transaction(doc)
    check(txn.meta.get("events", "") == events, label + " events: " + txn.meta.get("events", "missing"))
    if compare_wire:
        check(bytes_equal(doc.encode_update(), from_hex(wire)), label + " wire: " + to_hex(doc.encode_update()))
    if len(nested.as_bytes()) > 0:
        check(nested_to_delta(doc, 750, 15) == nested, label + " nested delta: " + nested_to_delta(doc, 750, 15))
    if len(xml.as_bytes()) > 0:
        check(nested_to_delta(doc, 750, 42) == xml, label + " XML text delta: " + nested_to_delta(doc, 750, 42))
    for version in range(1, 3):
        var peer = Doc(760 + version, "root", "text", gc=False)
        if version == 1:
            peer.apply_update(doc.encode_update())
        else:
            peer.apply_update_v2(doc.encode_update_v2())
        check(to_delta(peer) == expected and peer.to_string() == text, label + " remote projection")
        if len(nested.as_bytes()) > 0:
            check(nested_to_delta(peer, 750, 15) == nested, label + " remote nested delta")
        if len(xml.as_bytes()) > 0:
            check(nested_to_delta(peer, 750, 42) == xml, label + " remote XML text delta")
        var bytes = doc.encode_update() if version == 1 else doc.encode_update_v2()
        print("typed-wire\t" + label + "\t" + String(version) + "\t" + to_hex(bytes) + "\t" + expected)


def position(doc: Doc, pos: RelativePosition, clock: Int, index: Int, assoc: Int, label: String) raises:
    var actual = absolute_position(doc, pos)
    check((actual.target.clock == clock or clock < 0) and actual.index == index and actual.assoc == assoc, label + " relative position")
    check(actual.target.client == (-1 if clock < 0 else 750), label + " relative target")


def check_local() raises:
    var doc = Doc(750, "root", "text", gc=False)
    manager(doc, 0)
    _ = doc.observe(record, True)

    doc.insert_with_mark(0, "a😀b", "bold", "true")
    checkpoint(doc, "marked-unicode", "[{\"insert\":\"a😀b\",\"attributes\":{\"bold\":true}}]", "a😀b", 4, "[]|[{\"insert\":\"a😀b\",\"attributes\":{\"bold\":true}}]", "0103ee0500060104726f6f7404626f6c64047472756584ee05000661f09f98806286ee050404626f6c64046e756c6c00", True, "", "")

    var mapped = doc.insert_embed_type(1, "map")
    checkpoint(doc, "map-embed-clears-attributes", "[{\"insert\":\"a\",\"attributes\":{\"bold\":true}},{\"insert\":{}},{\"insert\":\"😀b\",\"attributes\":{\"bold\":true}}]", "a😀b", 5, "[]|[{\"retain\":1},{\"insert\":{}}]", "0107ee0500060104726f6f7404626f6c64047472756584ee0500016184ee050105f09f98806286ee050404626f6c64046e756c6cc6ee0501ee050204626f6c64046e756c6cc7ee0506ee050201c6ee0507ee050204626f6c64047472756500", True, "", "")

    doc.nested_map_set(750, mapped, "flag", any_int(1))
    checkpoint(doc, "map-embed-child", "[{\"insert\":\"a\",\"attributes\":{\"bold\":true}},{\"insert\":{\"flag\":1}},{\"insert\":\"😀b\",\"attributes\":{\"bold\":true}}]", "a😀b", 5, "[1]|{\"flag\":{\"action\":\"add\"}}", "0108ee0500060104726f6f7404626f6c64047472756584ee0500016184ee050105f09f98806286ee050404626f6c64046e756c6cc6ee0501ee050204626f6c64046e756c6cc7ee0506ee050201c6ee0507ee050204626f6c6404747275652800ee050704666c6167017d0100", True, "", "")

    var array = doc.insert_embed_type(2, "array", "{\"color\":\"red\"}")
    checkpoint(doc, "array-embed-explicit-attributes", "[{\"insert\":\"a\",\"attributes\":{\"bold\":true}},{\"insert\":{\"flag\":1}},{\"insert\":[],\"attributes\":{\"color\":\"red\"}},{\"insert\":\"😀b\",\"attributes\":{\"bold\":true}}]", "a😀b", 6, "[]|[{\"retain\":2},{\"insert\":[],\"attributes\":{\"color\":\"red\"}}]", "010bee0500060104726f6f7404626f6c64047472756584ee0500016184ee050105f09f98806286ee050404626f6c64046e756c6cc6ee0501ee050204626f6c64046e756c6cc7ee0506ee050201c6ee0507ee050204626f6c6404747275652800ee050704666c6167017d01c6ee0507ee050805636f6c6f72052272656422c7ee050aee050800c6ee050bee050805636f6c6f72046e756c6c00", True, "", "")

    var values = List[AnyValue]()
    values.append(any_int(1))
    values.append(any_string("x"))
    doc.nested_insert_any(750, array, 0, values)
    checkpoint(doc, "array-embed-child", "[{\"insert\":\"a\",\"attributes\":{\"bold\":true}},{\"insert\":{\"flag\":1}},{\"insert\":[1,\"x\"],\"attributes\":{\"color\":\"red\"}},{\"insert\":\"😀b\",\"attributes\":{\"bold\":true}}]", "a😀b", 6, "[2]|[{\"insert\":[1,\"x\"]}]", "010cee0500060104726f6f7404626f6c64047472756584ee0500016184ee050105f09f98806286ee050404626f6c64046e756c6cc6ee0501ee050204626f6c64046e756c6cc7ee0506ee050201c6ee0507ee050204626f6c6404747275652800ee050704666c6167017d01c6ee0507ee050805636f6c6f72052272656422c7ee050aee050800c6ee050bee050805636f6c6f72046e756c6c0800ee050b027d0177017800", True, "", "")

    var text = doc.insert_embed_type(3, "text", "{\"bold\":true}")
    checkpoint(doc, "text-embed", "[{\"insert\":\"a\",\"attributes\":{\"bold\":true}},{\"insert\":{\"flag\":1}},{\"insert\":[1,\"x\"],\"attributes\":{\"color\":\"red\"}},{\"insert\":\"\",\"attributes\":{\"bold\":true}},{\"insert\":\"😀b\",\"attributes\":{\"bold\":true}}]", "a😀b", 7, "[]|[{\"retain\":3},{\"insert\":\"\",\"attributes\":{\"bold\":true}}]", "010dee0500060104726f6f7404626f6c64047472756584ee0500016184ee050105f09f98806286ee050404626f6c64046e756c6cc6ee0501ee050204626f6c64046e756c6cc7ee0506ee050201c6ee0507ee050204626f6c6404747275652800ee050704666c6167017d01c6ee0507ee050805636f6c6f72052272656422c7ee050aee050800c6ee050bee050805636f6c6f72046e756c6c0800ee050b027d01770178c7ee0508ee05020200", True, "[]", "")

    doc.nested_insert(750, text, 0, "uv")
    checkpoint(doc, "text-embed-child", "[{\"insert\":\"a\",\"attributes\":{\"bold\":true}},{\"insert\":{\"flag\":1}},{\"insert\":[1,\"x\"],\"attributes\":{\"color\":\"red\"}},{\"insert\":\"uv\",\"attributes\":{\"bold\":true}},{\"insert\":\"😀b\",\"attributes\":{\"bold\":true}}]", "a😀b", 7, "[3]|[{\"insert\":\"uv\"}]", "010eee0500060104726f6f7404626f6c64047472756584ee0500016184ee050105f09f98806286ee050404626f6c64046e756c6cc6ee0501ee050204626f6c64046e756c6cc7ee0506ee050201c6ee0507ee050204626f6c6404747275652800ee050704666c6167017d01c6ee0507ee050805636f6c6f72052272656422c7ee050aee050800c6ee050bee050805636f6c6f72046e756c6c0800ee050b027d01770178c7ee0508ee0502020400ee050f02757600", True, "[{\"insert\":\"uv\"}]", "")

    var nested = doc.nested_insert_embed_type(750, text, 1, "map", "{\"italic\":true}")
    checkpoint(doc, "nested-map-embed", "[{\"insert\":\"a\",\"attributes\":{\"bold\":true}},{\"insert\":{\"flag\":1}},{\"insert\":[1,\"x\"],\"attributes\":{\"color\":\"red\"}},{\"insert\":\"uv\",\"attributes\":{\"bold\":true}},{\"insert\":\"😀b\",\"attributes\":{\"bold\":true}}]", "a😀b", 7, "[3]|[{\"retain\":1},{\"insert\":{},\"attributes\":{\"italic\":true}}]", "0112ee0500060104726f6f7404626f6c64047472756584ee0500016184ee050105f09f98806286ee050404626f6c64046e756c6cc6ee0501ee050204626f6c64046e756c6cc7ee0506ee050201c6ee0507ee050204626f6c6404747275652800ee050704666c6167017d01c6ee0507ee050805636f6c6f72052272656422c7ee050aee050800c6ee050bee050805636f6c6f72046e756c6c0800ee050b027d01770178c7ee0508ee0502020400ee050f017584ee05100176c6ee0510ee0511066974616c69630474727565c7ee0512ee051101c6ee0513ee0511066974616c6963046e756c6c00", True, "[{\"insert\":\"u\"},{\"insert\":{},\"attributes\":{\"italic\":true}},{\"insert\":\"v\"}]", "")

    doc.nested_map_set(750, nested, "n", any_int(9))
    checkpoint(doc, "nested-map-child", "[{\"insert\":\"a\",\"attributes\":{\"bold\":true}},{\"insert\":{\"flag\":1}},{\"insert\":[1,\"x\"],\"attributes\":{\"color\":\"red\"}},{\"insert\":\"uv\",\"attributes\":{\"bold\":true}},{\"insert\":\"😀b\",\"attributes\":{\"bold\":true}}]", "a😀b", 7, "[3,1]|{\"n\":{\"action\":\"add\"}}", "0113ee0500060104726f6f7404626f6c64047472756584ee0500016184ee050105f09f98806286ee050404626f6c64046e756c6cc6ee0501ee050204626f6c64046e756c6cc7ee0506ee050201c6ee0507ee050204626f6c6404747275652800ee050704666c6167017d01c6ee0507ee050805636f6c6f72052272656422c7ee050aee050800c6ee050bee050805636f6c6f72046e756c6c0800ee050b027d01770178c7ee0508ee0502020400ee050f017584ee05100176c6ee0510ee0511066974616c69630474727565c7ee0512ee051101c6ee0513ee0511066974616c6963046e756c6c2800ee0513016e017d0900", True, "[{\"insert\":\"u\"},{\"insert\":{\"n\":9},\"attributes\":{\"italic\":true}},{\"insert\":\"v\"}]", "")
    var positions = List[RelativePosition]()
    positions.append(relative_from_index(doc, 1, -1))
    positions.append(relative_from_index(doc, 1, 0))
    positions.append(nested_relative_from_index(doc, 750, text, 1, -1))
    positions.append(nested_relative_from_index(doc, 750, text, 1, 0))
    positions.append(relative_from_index(doc, 2, -1))
    positions.append(nested_relative_from_index(doc, 750, text, 2, -1))
    check(bytes_equal(encode_relative(positions[0]), from_hex("00ee050141")), "typed position wire 0")
    check(bytes_equal(encode_relative(positions[1]), from_hex("00ee050700")), "typed position wire 1")
    check(bytes_equal(encode_relative(positions[2]), from_hex("00ee051041")), "typed position wire 2")
    check(bytes_equal(encode_relative(positions[3]), from_hex("00ee051300")), "typed position wire 3")
    check(bytes_equal(encode_relative(positions[4]), from_hex("00ee050741")), "typed position wire 4")
    check(bytes_equal(encode_relative(positions[5]), from_hex("00ee051341")), "typed position wire 5")

    doc.nested_insert(750, text, 2, "z")
    checkpoint(doc, "nested-inherited-string", "[{\"insert\":\"a\",\"attributes\":{\"bold\":true}},{\"insert\":{\"flag\":1}},{\"insert\":[1,\"x\"],\"attributes\":{\"color\":\"red\"}},{\"insert\":\"uzv\",\"attributes\":{\"bold\":true}},{\"insert\":\"😀b\",\"attributes\":{\"bold\":true}}]", "a😀b", 7, "[3]|[{\"retain\":2},{\"insert\":\"z\",\"attributes\":{\"italic\":true}}]", "0114ee0500060104726f6f7404626f6c64047472756584ee0500016184ee050105f09f98806286ee050404626f6c64046e756c6cc6ee0501ee050204626f6c64046e756c6cc7ee0506ee050201c6ee0507ee050204626f6c6404747275652800ee050704666c6167017d01c6ee0507ee050805636f6c6f72052272656422c7ee050aee050800c6ee050bee050805636f6c6f72046e756c6c0800ee050b027d01770178c7ee0508ee0502020400ee050f017584ee05100176c6ee0510ee0511066974616c69630474727565c7ee0512ee051101c6ee0513ee0511066974616c6963046e756c6c2800ee0513016e017d09c4ee0513ee0514017a00", True, "[{\"insert\":\"u\"},{\"insert\":{\"n\":9},\"attributes\":{\"italic\":true}},{\"insert\":\"z\",\"attributes\":{\"italic\":true}},{\"insert\":\"v\"}]", "")
    position(doc, positions[0], -1, 1, -1, "nested-inherited-string0")
    position(doc, positions[1], -1, 1, 0, "nested-inherited-string1")
    position(doc, positions[2], 15, 1, -1, "nested-inherited-string2")
    position(doc, positions[3], 15, 1, 0, "nested-inherited-string3")
    position(doc, positions[4], -1, 2, -1, "nested-inherited-string4")
    position(doc, positions[5], 15, 2, -1, "nested-inherited-string5")

    doc.nested_format_range(750, text, 0, 4, "underline", "true")
    checkpoint(doc, "nested-format-across-type", "[{\"insert\":\"a\",\"attributes\":{\"bold\":true}},{\"insert\":{\"flag\":1}},{\"insert\":[1,\"x\"],\"attributes\":{\"color\":\"red\"}},{\"insert\":\"uzv\",\"attributes\":{\"bold\":true}},{\"insert\":\"😀b\",\"attributes\":{\"bold\":true}}]", "a😀b", 7, "[3]|[{\"retain\":4,\"attributes\":{\"underline\":true}}]", "0116ee0500060104726f6f7404626f6c64047472756584ee0500016184ee050105f09f98806286ee050404626f6c64046e756c6cc6ee0501ee050204626f6c64046e756c6cc7ee0506ee050201c6ee0507ee050204626f6c6404747275652800ee050704666c6167017d01c6ee0507ee050805636f6c6f72052272656422c7ee050aee050800c6ee050bee050805636f6c6f72046e756c6c0800ee050b027d01770178c7ee0508ee0502020400ee050f017584ee05100176c6ee0510ee0511066974616c69630474727565c7ee0512ee051101c6ee0513ee0511066974616c6963046e756c6c2800ee0513016e017d09c4ee0513ee0514017a46ee051009756e6465726c696e65047472756586ee051109756e6465726c696e65046e756c6c00", True, "[{\"insert\":\"u\",\"attributes\":{\"underline\":true}},{\"insert\":{\"n\":9},\"attributes\":{\"underline\":true,\"italic\":true}},{\"insert\":\"z\",\"attributes\":{\"underline\":true,\"italic\":true}},{\"insert\":\"v\",\"attributes\":{\"underline\":true}}]", "")
    position(doc, positions[0], -1, 1, -1, "nested-format-across-type0")
    position(doc, positions[1], -1, 1, 0, "nested-format-across-type1")
    position(doc, positions[2], 15, 1, -1, "nested-format-across-type2")
    position(doc, positions[3], 15, 1, 0, "nested-format-across-type3")
    position(doc, positions[4], -1, 2, -1, "nested-format-across-type4")
    position(doc, positions[5], 15, 2, -1, "nested-format-across-type5")

    doc.format_range(0, 7, "color", "\"blue\"")
    checkpoint(doc, "root-format-across-types", "[{\"insert\":\"a\",\"attributes\":{\"color\":\"blue\",\"bold\":true}},{\"insert\":{\"flag\":1},\"attributes\":{\"color\":\"blue\"}},{\"insert\":[1,\"x\"],\"attributes\":{\"color\":\"blue\"}},{\"insert\":\"uzv\",\"attributes\":{\"color\":\"blue\",\"bold\":true}},{\"insert\":\"😀b\",\"attributes\":{\"color\":\"blue\",\"bold\":true}}]", "a😀b", 7, "[]|[{\"retain\":2,\"attributes\":{\"color\":\"blue\"}},{\"retain\":1,\"attributes\":{\"color\":\"blue\"}},{\"retain\":4,\"attributes\":{\"color\":\"blue\"}}]", "0118ee0500060104726f6f7404626f6c64047472756584ee0500016184ee050105f09f98806286ee050404626f6c64046e756c6cc6ee0501ee050204626f6c64046e756c6cc7ee0506ee050201c6ee0507ee050204626f6c6404747275652800ee050704666c6167017d01c6ee0507ee050805636f6c6f72052272656422c7ee050aee050800c6ee050bee050805636f6c6f72046e756c6c0800ee050b027d01770178c7ee0508ee0502020400ee050f017584ee05100176c6ee0510ee0511066974616c69630474727565c7ee0512ee051101c6ee0513ee0511066974616c6963046e756c6c2800ee0513016e017d09c4ee0513ee0514017a46ee051009756e6465726c696e65047472756586ee051109756e6465726c696e65046e756c6c46ee050005636f6c6f720622626c75652286ee050505636f6c6f72046e756c6c01ee05020a010c01", True, "[{\"insert\":\"u\",\"attributes\":{\"underline\":true}},{\"insert\":{\"n\":9},\"attributes\":{\"underline\":true,\"italic\":true}},{\"insert\":\"z\",\"attributes\":{\"underline\":true,\"italic\":true}},{\"insert\":\"v\",\"attributes\":{\"underline\":true}}]", "")
    position(doc, positions[0], -1, 1, -1, "root-format-across-types0")
    position(doc, positions[1], -1, 1, 0, "root-format-across-types1")
    position(doc, positions[2], 15, 1, -1, "root-format-across-types2")
    position(doc, positions[3], 15, 1, 0, "root-format-across-types3")
    position(doc, positions[4], -1, 2, -1, "root-format-across-types4")
    position(doc, positions[5], 15, 2, -1, "root-format-across-types5")

    var element = doc.insert_embed_type(4, "xml-element", name="Q")
    checkpoint(doc, "xml-element-embed", "[{\"insert\":\"a\",\"attributes\":{\"color\":\"blue\",\"bold\":true}},{\"insert\":{\"flag\":1},\"attributes\":{\"color\":\"blue\"}},{\"insert\":[1,\"x\"],\"attributes\":{\"color\":\"blue\"}},{\"insert\":\"uzv\",\"attributes\":{\"color\":\"blue\",\"bold\":true}},{\"insert\":\"<q></q>\"},{\"insert\":\"😀b\",\"attributes\":{\"color\":\"blue\",\"bold\":true}}]", "a😀b", 8, "[]|[{\"retain\":4},{\"insert\":\"<q></q>\"}]", "011dee0500060104726f6f7404626f6c64047472756584ee0500016184ee050105f09f98806286ee050404626f6c64046e756c6cc6ee0501ee050204626f6c64046e756c6cc7ee0506ee050201c6ee0507ee050204626f6c6404747275652800ee050704666c6167017d01c6ee0507ee050805636f6c6f72052272656422c7ee050aee050800c6ee050bee050805636f6c6f72046e756c6c0800ee050b027d01770178c7ee0508ee0502020400ee050f017584ee05100176c6ee0510ee0511066974616c69630474727565c7ee0512ee051101c6ee0513ee0511066974616c6963046e756c6c2800ee0513016e017d09c4ee0513ee0514017a46ee051009756e6465726c696e65047472756586ee051109756e6465726c696e65046e756c6c46ee050005636f6c6f720622626c75652286ee050505636f6c6f72046e756c6cc6ee050fee050205636f6c6f72046e756c6cc6ee051bee050204626f6c64046e756c6cc7ee051cee0502030151c6ee051dee050205636f6c6f720622626c756522c6ee051eee050204626f6c64047472756501ee05020a010c01", True, "[{\"insert\":\"u\",\"attributes\":{\"underline\":true}},{\"insert\":{\"n\":9},\"attributes\":{\"underline\":true,\"italic\":true}},{\"insert\":\"z\",\"attributes\":{\"underline\":true,\"italic\":true}},{\"insert\":\"v\",\"attributes\":{\"underline\":true}}]", "")
    position(doc, positions[0], -1, 1, -1, "xml-element-embed0")
    position(doc, positions[1], -1, 1, 0, "xml-element-embed1")
    position(doc, positions[2], 15, 1, -1, "xml-element-embed2")
    position(doc, positions[3], 15, 1, 0, "xml-element-embed3")
    position(doc, positions[4], -1, 2, -1, "xml-element-embed4")
    position(doc, positions[5], 15, 2, -1, "xml-element-embed5")

    _ = doc.insert_xml_text(750, element, 0, "body")
    checkpoint(doc, "xml-element-child", "[{\"insert\":\"a\",\"attributes\":{\"color\":\"blue\",\"bold\":true}},{\"insert\":{\"flag\":1},\"attributes\":{\"color\":\"blue\"}},{\"insert\":[1,\"x\"],\"attributes\":{\"color\":\"blue\"}},{\"insert\":\"uzv\",\"attributes\":{\"color\":\"blue\",\"bold\":true}},{\"insert\":\"<q>body</q>\"},{\"insert\":\"😀b\",\"attributes\":{\"color\":\"blue\",\"bold\":true}}]", "a😀b", 8, "[4]|{\"childListChanged\":true,\"attributesChanged\":[],\"delta\":[{\"insert\":[\"body\"]}],\"keys\":{}}", "011fee0500060104726f6f7404626f6c64047472756584ee0500016184ee050105f09f98806286ee050404626f6c64046e756c6cc6ee0501ee050204626f6c64046e756c6cc7ee0506ee050201c6ee0507ee050204626f6c6404747275652800ee050704666c6167017d01c6ee0507ee050805636f6c6f72052272656422c7ee050aee050800c6ee050bee050805636f6c6f72046e756c6c0800ee050b027d01770178c7ee0508ee0502020400ee050f017584ee05100176c6ee0510ee0511066974616c69630474727565c7ee0512ee051101c6ee0513ee0511066974616c6963046e756c6c2800ee0513016e017d09c4ee0513ee0514017a46ee051009756e6465726c696e65047472756586ee051109756e6465726c696e65046e756c6c46ee050005636f6c6f720622626c75652286ee050505636f6c6f72046e756c6cc6ee050fee050205636f6c6f72046e756c6cc6ee051bee050204626f6c64046e756c6cc7ee051cee0502030151c6ee051dee050205636f6c6f720622626c756522c6ee051eee050204626f6c6404747275650700ee051d060400ee052004626f647901ee05020a010c01", True, "[{\"insert\":\"u\",\"attributes\":{\"underline\":true}},{\"insert\":{\"n\":9},\"attributes\":{\"underline\":true,\"italic\":true}},{\"insert\":\"z\",\"attributes\":{\"underline\":true,\"italic\":true}},{\"insert\":\"v\",\"attributes\":{\"underline\":true}}]", "")
    position(doc, positions[0], -1, 1, -1, "xml-element-child0")
    position(doc, positions[1], -1, 1, 0, "xml-element-child1")
    position(doc, positions[2], 15, 1, -1, "xml-element-child2")
    position(doc, positions[3], 15, 1, 0, "xml-element-child3")
    position(doc, positions[4], -1, 2, -1, "xml-element-child4")
    position(doc, positions[5], 15, 2, -1, "xml-element-child5")

    var fragment = doc.insert_embed_type(5, "xml-fragment")
    checkpoint(doc, "xml-fragment-embed", "[{\"insert\":\"a\",\"attributes\":{\"color\":\"blue\",\"bold\":true}},{\"insert\":{\"flag\":1},\"attributes\":{\"color\":\"blue\"}},{\"insert\":[1,\"x\"],\"attributes\":{\"color\":\"blue\"}},{\"insert\":\"uzv\",\"attributes\":{\"color\":\"blue\",\"bold\":true}},{\"insert\":\"<q>body</q>\"},{\"insert\":\"\"},{\"insert\":\"😀b\",\"attributes\":{\"color\":\"blue\",\"bold\":true}}]", "a😀b", 9, "[]|[{\"retain\":5},{\"insert\":\"\"}]", "0120ee0500060104726f6f7404626f6c64047472756584ee0500016184ee050105f09f98806286ee050404626f6c64046e756c6cc6ee0501ee050204626f6c64046e756c6cc7ee0506ee050201c6ee0507ee050204626f6c6404747275652800ee050704666c6167017d01c6ee0507ee050805636f6c6f72052272656422c7ee050aee050800c6ee050bee050805636f6c6f72046e756c6c0800ee050b027d01770178c7ee0508ee0502020400ee050f017584ee05100176c6ee0510ee0511066974616c69630474727565c7ee0512ee051101c6ee0513ee0511066974616c6963046e756c6c2800ee0513016e017d09c4ee0513ee0514017a46ee051009756e6465726c696e65047472756586ee051109756e6465726c696e65046e756c6c46ee050005636f6c6f720622626c75652286ee050505636f6c6f72046e756c6cc6ee050fee050205636f6c6f72046e756c6cc6ee051bee050204626f6c64046e756c6cc7ee051cee0502030151c6ee051dee050205636f6c6f720622626c756522c6ee051eee050204626f6c6404747275650700ee051d060400ee052004626f6479c7ee051dee051e0401ee05020a010c01", True, "[{\"insert\":\"u\",\"attributes\":{\"underline\":true}},{\"insert\":{\"n\":9},\"attributes\":{\"underline\":true,\"italic\":true}},{\"insert\":\"z\",\"attributes\":{\"underline\":true,\"italic\":true}},{\"insert\":\"v\",\"attributes\":{\"underline\":true}}]", "")
    position(doc, positions[0], -1, 1, -1, "xml-fragment-embed0")
    position(doc, positions[1], -1, 1, 0, "xml-fragment-embed1")
    position(doc, positions[2], 15, 1, -1, "xml-fragment-embed2")
    position(doc, positions[3], 15, 1, 0, "xml-fragment-embed3")
    position(doc, positions[4], -1, 2, -1, "xml-fragment-embed4")
    position(doc, positions[5], 15, 2, -1, "xml-fragment-embed5")

    _ = doc.nested_insert_xml_element(750, fragment, 0, "P")
    checkpoint(doc, "xml-fragment-child", "[{\"insert\":\"a\",\"attributes\":{\"color\":\"blue\",\"bold\":true}},{\"insert\":{\"flag\":1},\"attributes\":{\"color\":\"blue\"}},{\"insert\":[1,\"x\"],\"attributes\":{\"color\":\"blue\"}},{\"insert\":\"uzv\",\"attributes\":{\"color\":\"blue\",\"bold\":true}},{\"insert\":\"<q>body</q>\"},{\"insert\":\"<p></p>\"},{\"insert\":\"😀b\",\"attributes\":{\"color\":\"blue\",\"bold\":true}}]", "a😀b", 9, "[5]|{\"childListChanged\":true,\"attributesChanged\":[],\"delta\":[{\"insert\":[\"<p></p>\"]}],\"keys\":{}}", "0121ee0500060104726f6f7404626f6c64047472756584ee0500016184ee050105f09f98806286ee050404626f6c64046e756c6cc6ee0501ee050204626f6c64046e756c6cc7ee0506ee050201c6ee0507ee050204626f6c6404747275652800ee050704666c6167017d01c6ee0507ee050805636f6c6f72052272656422c7ee050aee050800c6ee050bee050805636f6c6f72046e756c6c0800ee050b027d01770178c7ee0508ee0502020400ee050f017584ee05100176c6ee0510ee0511066974616c69630474727565c7ee0512ee051101c6ee0513ee0511066974616c6963046e756c6c2800ee0513016e017d09c4ee0513ee0514017a46ee051009756e6465726c696e65047472756586ee051109756e6465726c696e65046e756c6c46ee050005636f6c6f720622626c75652286ee050505636f6c6f72046e756c6cc6ee050fee050205636f6c6f72046e756c6cc6ee051bee050204626f6c64046e756c6cc7ee051cee0502030151c6ee051dee050205636f6c6f720622626c756522c6ee051eee050204626f6c6404747275650700ee051d060400ee052004626f6479c7ee051dee051e040700ee052503015001ee05020a010c01", True, "[{\"insert\":\"u\",\"attributes\":{\"underline\":true}},{\"insert\":{\"n\":9},\"attributes\":{\"underline\":true,\"italic\":true}},{\"insert\":\"z\",\"attributes\":{\"underline\":true,\"italic\":true}},{\"insert\":\"v\",\"attributes\":{\"underline\":true}}]", "")
    position(doc, positions[0], -1, 1, -1, "xml-fragment-child0")
    position(doc, positions[1], -1, 1, 0, "xml-fragment-child1")
    position(doc, positions[2], 15, 1, -1, "xml-fragment-child2")
    position(doc, positions[3], 15, 1, 0, "xml-fragment-child3")
    position(doc, positions[4], -1, 2, -1, "xml-fragment-child4")
    position(doc, positions[5], 15, 2, -1, "xml-fragment-child5")

    var hook = doc.insert_embed_type(6, "xml-hook", name="chart")
    checkpoint(doc, "xml-hook-embed", "[{\"insert\":\"a\",\"attributes\":{\"color\":\"blue\",\"bold\":true}},{\"insert\":{\"flag\":1},\"attributes\":{\"color\":\"blue\"}},{\"insert\":[1,\"x\"],\"attributes\":{\"color\":\"blue\"}},{\"insert\":\"uzv\",\"attributes\":{\"color\":\"blue\",\"bold\":true}},{\"insert\":\"<q>body</q>\"},{\"insert\":\"<p></p>\"},{\"insert\":{}},{\"insert\":\"😀b\",\"attributes\":{\"color\":\"blue\",\"bold\":true}}]", "a😀b", 10, "[]|[{\"retain\":6},{\"insert\":{}}]", "0122ee0500060104726f6f7404626f6c64047472756584ee0500016184ee050105f09f98806286ee050404626f6c64046e756c6cc6ee0501ee050204626f6c64046e756c6cc7ee0506ee050201c6ee0507ee050204626f6c6404747275652800ee050704666c6167017d01c6ee0507ee050805636f6c6f72052272656422c7ee050aee050800c6ee050bee050805636f6c6f72046e756c6c0800ee050b027d01770178c7ee0508ee0502020400ee050f017584ee05100176c6ee0510ee0511066974616c69630474727565c7ee0512ee051101c6ee0513ee0511066974616c6963046e756c6c2800ee0513016e017d09c4ee0513ee0514017a46ee051009756e6465726c696e65047472756586ee051109756e6465726c696e65046e756c6c46ee050005636f6c6f720622626c75652286ee050505636f6c6f72046e756c6cc6ee050fee050205636f6c6f72046e756c6cc6ee051bee050204626f6c64046e756c6cc7ee051cee0502030151c6ee051dee050205636f6c6f720622626c756522c6ee051eee050204626f6c6404747275650700ee051d060400ee052004626f6479c7ee051dee051e040700ee0525030150c7ee0525ee051e0505636861727401ee05020a010c01", True, "[{\"insert\":\"u\",\"attributes\":{\"underline\":true}},{\"insert\":{\"n\":9},\"attributes\":{\"underline\":true,\"italic\":true}},{\"insert\":\"z\",\"attributes\":{\"underline\":true,\"italic\":true}},{\"insert\":\"v\",\"attributes\":{\"underline\":true}}]", "")
    position(doc, positions[0], -1, 1, -1, "xml-hook-embed0")
    position(doc, positions[1], -1, 1, 0, "xml-hook-embed1")
    position(doc, positions[2], 15, 1, -1, "xml-hook-embed2")
    position(doc, positions[3], 15, 1, 0, "xml-hook-embed3")
    position(doc, positions[4], -1, 2, -1, "xml-hook-embed4")
    position(doc, positions[5], 15, 2, -1, "xml-hook-embed5")

    doc.nested_map_set(750, hook, "count", any_int(2))
    checkpoint(doc, "xml-hook-child", "[{\"insert\":\"a\",\"attributes\":{\"color\":\"blue\",\"bold\":true}},{\"insert\":{\"flag\":1},\"attributes\":{\"color\":\"blue\"}},{\"insert\":[1,\"x\"],\"attributes\":{\"color\":\"blue\"}},{\"insert\":\"uzv\",\"attributes\":{\"color\":\"blue\",\"bold\":true}},{\"insert\":\"<q>body</q>\"},{\"insert\":\"<p></p>\"},{\"insert\":{\"count\":2}},{\"insert\":\"😀b\",\"attributes\":{\"color\":\"blue\",\"bold\":true}}]", "a😀b", 10, "[6]|{\"count\":{\"action\":\"add\"}}", "0123ee0500060104726f6f7404626f6c64047472756584ee0500016184ee050105f09f98806286ee050404626f6c64046e756c6cc6ee0501ee050204626f6c64046e756c6cc7ee0506ee050201c6ee0507ee050204626f6c6404747275652800ee050704666c6167017d01c6ee0507ee050805636f6c6f72052272656422c7ee050aee050800c6ee050bee050805636f6c6f72046e756c6c0800ee050b027d01770178c7ee0508ee0502020400ee050f017584ee05100176c6ee0510ee0511066974616c69630474727565c7ee0512ee051101c6ee0513ee0511066974616c6963046e756c6c2800ee0513016e017d09c4ee0513ee0514017a46ee051009756e6465726c696e65047472756586ee051109756e6465726c696e65046e756c6c46ee050005636f6c6f720622626c75652286ee050505636f6c6f72046e756c6cc6ee050fee050205636f6c6f72046e756c6cc6ee051bee050204626f6c64046e756c6cc7ee051cee0502030151c6ee051dee050205636f6c6f720622626c756522c6ee051eee050204626f6c6404747275650700ee051d060400ee052004626f6479c7ee051dee051e040700ee0525030150c7ee0525ee051e050563686172742800ee052705636f756e74017d0201ee05020a010c01", True, "[{\"insert\":\"u\",\"attributes\":{\"underline\":true}},{\"insert\":{\"n\":9},\"attributes\":{\"underline\":true,\"italic\":true}},{\"insert\":\"z\",\"attributes\":{\"underline\":true,\"italic\":true}},{\"insert\":\"v\",\"attributes\":{\"underline\":true}}]", "")
    position(doc, positions[0], -1, 1, -1, "xml-hook-child0")
    position(doc, positions[1], -1, 1, 0, "xml-hook-child1")
    position(doc, positions[2], 15, 1, -1, "xml-hook-child2")
    position(doc, positions[3], 15, 1, 0, "xml-hook-child3")
    position(doc, positions[4], -1, 2, -1, "xml-hook-child4")
    position(doc, positions[5], 15, 2, -1, "xml-hook-child5")

    var xml = doc.insert_embed_type(7, "xml-text", "{\"mark\":{\"k\":1}}")
    checkpoint(doc, "xml-text-embed", "[{\"insert\":\"a\",\"attributes\":{\"color\":\"blue\",\"bold\":true}},{\"insert\":{\"flag\":1},\"attributes\":{\"color\":\"blue\"}},{\"insert\":[1,\"x\"],\"attributes\":{\"color\":\"blue\"}},{\"insert\":\"uzv\",\"attributes\":{\"color\":\"blue\",\"bold\":true}},{\"insert\":\"<q>body</q>\"},{\"insert\":\"<p></p>\"},{\"insert\":{\"count\":2}},{\"insert\":\"\",\"attributes\":{\"mark\":{\"k\":1}}},{\"insert\":\"😀b\",\"attributes\":{\"color\":\"blue\",\"bold\":true}}]", "a😀b", 11, "[]|[{\"retain\":7},{\"insert\":\"\",\"attributes\":{\"mark\":{\"k\":1}}}]", "0126ee0500060104726f6f7404626f6c64047472756584ee0500016184ee050105f09f98806286ee050404626f6c64046e756c6cc6ee0501ee050204626f6c64046e756c6cc7ee0506ee050201c6ee0507ee050204626f6c6404747275652800ee050704666c6167017d01c6ee0507ee050805636f6c6f72052272656422c7ee050aee050800c6ee050bee050805636f6c6f72046e756c6c0800ee050b027d01770178c7ee0508ee0502020400ee050f017584ee05100176c6ee0510ee0511066974616c69630474727565c7ee0512ee051101c6ee0513ee0511066974616c6963046e756c6c2800ee0513016e017d09c4ee0513ee0514017a46ee051009756e6465726c696e65047472756586ee051109756e6465726c696e65046e756c6c46ee050005636f6c6f720622626c75652286ee050505636f6c6f72046e756c6cc6ee050fee050205636f6c6f72046e756c6cc6ee051bee050204626f6c64046e756c6cc7ee051cee0502030151c6ee051dee050205636f6c6f720622626c756522c6ee051eee050204626f6c6404747275650700ee051d060400ee052004626f6479c7ee051dee051e040700ee0525030150c7ee0525ee051e050563686172742800ee052705636f756e74017d02c6ee0527ee051e046d61726b077b226b223a317dc7ee0529ee051e06c6ee052aee051e046d61726b046e756c6c01ee05020a010c01", True, "[{\"insert\":\"u\",\"attributes\":{\"underline\":true}},{\"insert\":{\"n\":9},\"attributes\":{\"underline\":true,\"italic\":true}},{\"insert\":\"z\",\"attributes\":{\"underline\":true,\"italic\":true}},{\"insert\":\"v\",\"attributes\":{\"underline\":true}}]", "[]")
    position(doc, positions[0], -1, 1, -1, "xml-text-embed0")
    position(doc, positions[1], -1, 1, 0, "xml-text-embed1")
    position(doc, positions[2], 15, 1, -1, "xml-text-embed2")
    position(doc, positions[3], 15, 1, 0, "xml-text-embed3")
    position(doc, positions[4], -1, 2, -1, "xml-text-embed4")
    position(doc, positions[5], 15, 2, -1, "xml-text-embed5")

    doc.nested_insert(750, xml, 0, "xy")
    checkpoint(doc, "xml-text-child", "[{\"insert\":\"a\",\"attributes\":{\"color\":\"blue\",\"bold\":true}},{\"insert\":{\"flag\":1},\"attributes\":{\"color\":\"blue\"}},{\"insert\":[1,\"x\"],\"attributes\":{\"color\":\"blue\"}},{\"insert\":\"uzv\",\"attributes\":{\"color\":\"blue\",\"bold\":true}},{\"insert\":\"<q>body</q>\"},{\"insert\":\"<p></p>\"},{\"insert\":{\"count\":2}},{\"insert\":\"xy\",\"attributes\":{\"mark\":{\"k\":1}}},{\"insert\":\"😀b\",\"attributes\":{\"color\":\"blue\",\"bold\":true}}]", "a😀b", 11, "[7]|[{\"insert\":\"xy\"}]", "0127ee0500060104726f6f7404626f6c64047472756584ee0500016184ee050105f09f98806286ee050404626f6c64046e756c6cc6ee0501ee050204626f6c64046e756c6cc7ee0506ee050201c6ee0507ee050204626f6c6404747275652800ee050704666c6167017d01c6ee0507ee050805636f6c6f72052272656422c7ee050aee050800c6ee050bee050805636f6c6f72046e756c6c0800ee050b027d01770178c7ee0508ee0502020400ee050f017584ee05100176c6ee0510ee0511066974616c69630474727565c7ee0512ee051101c6ee0513ee0511066974616c6963046e756c6c2800ee0513016e017d09c4ee0513ee0514017a46ee051009756e6465726c696e65047472756586ee051109756e6465726c696e65046e756c6c46ee050005636f6c6f720622626c75652286ee050505636f6c6f72046e756c6cc6ee050fee050205636f6c6f72046e756c6cc6ee051bee050204626f6c64046e756c6cc7ee051cee0502030151c6ee051dee050205636f6c6f720622626c756522c6ee051eee050204626f6c6404747275650700ee051d060400ee052004626f6479c7ee051dee051e040700ee0525030150c7ee0525ee051e050563686172742800ee052705636f756e74017d02c6ee0527ee051e046d61726b077b226b223a317dc7ee0529ee051e06c6ee052aee051e046d61726b046e756c6c0400ee052a02787901ee05020a010c01", True, "[{\"insert\":\"u\",\"attributes\":{\"underline\":true}},{\"insert\":{\"n\":9},\"attributes\":{\"underline\":true,\"italic\":true}},{\"insert\":\"z\",\"attributes\":{\"underline\":true,\"italic\":true}},{\"insert\":\"v\",\"attributes\":{\"underline\":true}}]", "[{\"insert\":\"xy\"}]")
    position(doc, positions[0], -1, 1, -1, "xml-text-child0")
    position(doc, positions[1], -1, 1, 0, "xml-text-child1")
    position(doc, positions[2], 15, 1, -1, "xml-text-child2")
    position(doc, positions[3], 15, 1, 0, "xml-text-child3")
    position(doc, positions[4], -1, 2, -1, "xml-text-child4")
    position(doc, positions[5], 15, 2, -1, "xml-text-child5")

    doc.nested_format_range(750, xml, 0, 2, "b", "{\"class\":\"wide\"}")
    checkpoint(doc, "xml-text-format", "[{\"insert\":\"a\",\"attributes\":{\"color\":\"blue\",\"bold\":true}},{\"insert\":{\"flag\":1},\"attributes\":{\"color\":\"blue\"}},{\"insert\":[1,\"x\"],\"attributes\":{\"color\":\"blue\"}},{\"insert\":\"uzv\",\"attributes\":{\"color\":\"blue\",\"bold\":true}},{\"insert\":\"<q>body</q>\"},{\"insert\":\"<p></p>\"},{\"insert\":{\"count\":2}},{\"insert\":\"<b class=\\\"wide\\\">xy</b>\",\"attributes\":{\"mark\":{\"k\":1}}},{\"insert\":\"😀b\",\"attributes\":{\"color\":\"blue\",\"bold\":true}}]", "a😀b", 11, "[7]|[{\"retain\":2,\"attributes\":{\"b\":{\"class\":\"wide\"}}}]", "0129ee0500060104726f6f7404626f6c64047472756584ee0500016184ee050105f09f98806286ee050404626f6c64046e756c6cc6ee0501ee050204626f6c64046e756c6cc7ee0506ee050201c6ee0507ee050204626f6c6404747275652800ee050704666c6167017d01c6ee0507ee050805636f6c6f72052272656422c7ee050aee050800c6ee050bee050805636f6c6f72046e756c6c0800ee050b027d01770178c7ee0508ee0502020400ee050f017584ee05100176c6ee0510ee0511066974616c69630474727565c7ee0512ee051101c6ee0513ee0511066974616c6963046e756c6c2800ee0513016e017d09c4ee0513ee0514017a46ee051009756e6465726c696e65047472756586ee051109756e6465726c696e65046e756c6c46ee050005636f6c6f720622626c75652286ee050505636f6c6f72046e756c6cc6ee050fee050205636f6c6f72046e756c6cc6ee051bee050204626f6c64046e756c6cc7ee051cee0502030151c6ee051dee050205636f6c6f720622626c756522c6ee051eee050204626f6c6404747275650700ee051d060400ee052004626f6479c7ee051dee051e040700ee0525030150c7ee0525ee051e050563686172742800ee052705636f756e74017d02c6ee0527ee051e046d61726b077b226b223a317dc7ee0529ee051e06c6ee052aee051e046d61726b046e756c6c0400ee052a02787946ee052c0162107b22636c617373223a2277696465227d86ee052d0162046e756c6c01ee05020a010c01", True, "[{\"insert\":\"u\",\"attributes\":{\"underline\":true}},{\"insert\":{\"n\":9},\"attributes\":{\"underline\":true,\"italic\":true}},{\"insert\":\"z\",\"attributes\":{\"underline\":true,\"italic\":true}},{\"insert\":\"v\",\"attributes\":{\"underline\":true}}]", "[{\"insert\":\"xy\",\"attributes\":{\"b\":{\"class\":\"wide\"}}}]")
    position(doc, positions[0], -1, 1, -1, "xml-text-format0")
    position(doc, positions[1], -1, 1, 0, "xml-text-format1")
    position(doc, positions[2], 15, 1, -1, "xml-text-format2")
    position(doc, positions[3], 15, 1, 0, "xml-text-format3")
    position(doc, positions[4], -1, 2, -1, "xml-text-format4")
    position(doc, positions[5], 15, 2, -1, "xml-text-format5")

    var inner_xml_text = doc.nested_insert_embed_type(750, xml, 1, "text", "{\"u\":true}")
    checkpoint(doc, "xml-text-typed-embed", "[{\"insert\":\"a\",\"attributes\":{\"color\":\"blue\",\"bold\":true}},{\"insert\":{\"flag\":1},\"attributes\":{\"color\":\"blue\"}},{\"insert\":[1,\"x\"],\"attributes\":{\"color\":\"blue\"}},{\"insert\":\"uzv\",\"attributes\":{\"color\":\"blue\",\"bold\":true}},{\"insert\":\"<q>body</q>\"},{\"insert\":\"<p></p>\"},{\"insert\":{\"count\":2}},{\"insert\":\"<b class=\\\"wide\\\">x</b><u></u><b class=\\\"wide\\\">y</b>\",\"attributes\":{\"mark\":{\"k\":1}}},{\"insert\":\"😀b\",\"attributes\":{\"color\":\"blue\",\"bold\":true}}]", "a😀b", 11, "[7]|[{\"retain\":1},{\"insert\":\"\",\"attributes\":{\"u\":true}}]", "012fee0500060104726f6f7404626f6c64047472756584ee0500016184ee050105f09f98806286ee050404626f6c64046e756c6cc6ee0501ee050204626f6c64046e756c6cc7ee0506ee050201c6ee0507ee050204626f6c6404747275652800ee050704666c6167017d01c6ee0507ee050805636f6c6f72052272656422c7ee050aee050800c6ee050bee050805636f6c6f72046e756c6c0800ee050b027d01770178c7ee0508ee0502020400ee050f017584ee05100176c6ee0510ee0511066974616c69630474727565c7ee0512ee051101c6ee0513ee0511066974616c6963046e756c6c2800ee0513016e017d09c4ee0513ee0514017a46ee051009756e6465726c696e65047472756586ee051109756e6465726c696e65046e756c6c46ee050005636f6c6f720622626c75652286ee050505636f6c6f72046e756c6cc6ee050fee050205636f6c6f72046e756c6cc6ee051bee050204626f6c64046e756c6cc7ee051cee0502030151c6ee051dee050205636f6c6f720622626c756522c6ee051eee050204626f6c6404747275650700ee051d060400ee052004626f6479c7ee051dee051e040700ee0525030150c7ee0525ee051e050563686172742800ee052705636f756e74017d02c6ee0527ee051e046d61726b077b226b223a317dc7ee0529ee051e06c6ee052aee051e046d61726b046e756c6c0400ee052a017884ee052c017946ee052c0162107b22636c617373223a2277696465227d86ee052d0162046e756c6cc6ee052cee052d01750474727565c6ee0530ee052d0162046e756c6cc7ee0531ee052d02c6ee0532ee052d0175046e756c6cc6ee0533ee052d0162107b22636c617373223a2277696465227d01ee05020a010c01", True, "[{\"insert\":\"u\",\"attributes\":{\"underline\":true}},{\"insert\":{\"n\":9},\"attributes\":{\"underline\":true,\"italic\":true}},{\"insert\":\"z\",\"attributes\":{\"underline\":true,\"italic\":true}},{\"insert\":\"v\",\"attributes\":{\"underline\":true}}]", "[{\"insert\":\"x\",\"attributes\":{\"b\":{\"class\":\"wide\"}}},{\"insert\":\"\",\"attributes\":{\"u\":true}},{\"insert\":\"y\",\"attributes\":{\"b\":{\"class\":\"wide\"}}}]")
    position(doc, positions[0], -1, 1, -1, "xml-text-typed-embed0")
    position(doc, positions[1], -1, 1, 0, "xml-text-typed-embed1")
    position(doc, positions[2], 15, 1, -1, "xml-text-typed-embed2")
    position(doc, positions[3], 15, 1, 0, "xml-text-typed-embed3")
    position(doc, positions[4], -1, 2, -1, "xml-text-typed-embed4")
    position(doc, positions[5], 15, 2, -1, "xml-text-typed-embed5")

    doc.nested_insert(750, inner_xml_text, 0, "inside")
    checkpoint(doc, "xml-text-embedded-child", "[{\"insert\":\"a\",\"attributes\":{\"color\":\"blue\",\"bold\":true}},{\"insert\":{\"flag\":1},\"attributes\":{\"color\":\"blue\"}},{\"insert\":[1,\"x\"],\"attributes\":{\"color\":\"blue\"}},{\"insert\":\"uzv\",\"attributes\":{\"color\":\"blue\",\"bold\":true}},{\"insert\":\"<q>body</q>\"},{\"insert\":\"<p></p>\"},{\"insert\":{\"count\":2}},{\"insert\":\"<b class=\\\"wide\\\">x</b><u>inside</u><b class=\\\"wide\\\">y</b>\",\"attributes\":{\"mark\":{\"k\":1}}},{\"insert\":\"😀b\",\"attributes\":{\"color\":\"blue\",\"bold\":true}}]", "a😀b", 11, "[7,1]|[{\"insert\":\"inside\"}]", "0130ee0500060104726f6f7404626f6c64047472756584ee0500016184ee050105f09f98806286ee050404626f6c64046e756c6cc6ee0501ee050204626f6c64046e756c6cc7ee0506ee050201c6ee0507ee050204626f6c6404747275652800ee050704666c6167017d01c6ee0507ee050805636f6c6f72052272656422c7ee050aee050800c6ee050bee050805636f6c6f72046e756c6c0800ee050b027d01770178c7ee0508ee0502020400ee050f017584ee05100176c6ee0510ee0511066974616c69630474727565c7ee0512ee051101c6ee0513ee0511066974616c6963046e756c6c2800ee0513016e017d09c4ee0513ee0514017a46ee051009756e6465726c696e65047472756586ee051109756e6465726c696e65046e756c6c46ee050005636f6c6f720622626c75652286ee050505636f6c6f72046e756c6cc6ee050fee050205636f6c6f72046e756c6cc6ee051bee050204626f6c64046e756c6cc7ee051cee0502030151c6ee051dee050205636f6c6f720622626c756522c6ee051eee050204626f6c6404747275650700ee051d060400ee052004626f6479c7ee051dee051e040700ee0525030150c7ee0525ee051e050563686172742800ee052705636f756e74017d02c6ee0527ee051e046d61726b077b226b223a317dc7ee0529ee051e06c6ee052aee051e046d61726b046e756c6c0400ee052a017884ee052c017946ee052c0162107b22636c617373223a2277696465227d86ee052d0162046e756c6cc6ee052cee052d01750474727565c6ee0530ee052d0162046e756c6cc7ee0531ee052d02c6ee0532ee052d0175046e756c6cc6ee0533ee052d0162107b22636c617373223a2277696465227d0400ee053206696e7369646501ee05020a010c01", True, "[{\"insert\":\"u\",\"attributes\":{\"underline\":true}},{\"insert\":{\"n\":9},\"attributes\":{\"underline\":true,\"italic\":true}},{\"insert\":\"z\",\"attributes\":{\"underline\":true,\"italic\":true}},{\"insert\":\"v\",\"attributes\":{\"underline\":true}}]", "[{\"insert\":\"x\",\"attributes\":{\"b\":{\"class\":\"wide\"}}},{\"insert\":\"inside\",\"attributes\":{\"u\":true}},{\"insert\":\"y\",\"attributes\":{\"b\":{\"class\":\"wide\"}}}]")
    position(doc, positions[0], -1, 1, -1, "xml-text-embedded-child0")
    position(doc, positions[1], -1, 1, 0, "xml-text-embedded-child1")
    position(doc, positions[2], 15, 1, -1, "xml-text-embedded-child2")
    position(doc, positions[3], 15, 1, 0, "xml-text-embedded-child3")
    position(doc, positions[4], -1, 2, -1, "xml-text-embedded-child4")
    position(doc, positions[5], 15, 2, -1, "xml-text-embedded-child5")

    doc.nested_delete(750, text, 1, 1)
    checkpoint(doc, "nested-delete-type", "[{\"insert\":\"a\",\"attributes\":{\"color\":\"blue\",\"bold\":true}},{\"insert\":{\"flag\":1},\"attributes\":{\"color\":\"blue\"}},{\"insert\":[1,\"x\"],\"attributes\":{\"color\":\"blue\"}},{\"insert\":\"uzv\",\"attributes\":{\"color\":\"blue\",\"bold\":true}},{\"insert\":\"<q>body</q>\"},{\"insert\":\"<p></p>\"},{\"insert\":{\"count\":2}},{\"insert\":\"<b class=\\\"wide\\\">x</b><u>inside</u><b class=\\\"wide\\\">y</b>\",\"attributes\":{\"mark\":{\"k\":1}}},{\"insert\":\"😀b\",\"attributes\":{\"color\":\"blue\",\"bold\":true}}]", "a😀b", 11, "[3]|[{\"retain\":1},{\"delete\":1}]", "0130ee0500060104726f6f7404626f6c64047472756584ee0500016184ee050105f09f98806286ee050404626f6c64046e756c6cc6ee0501ee050204626f6c64046e756c6cc7ee0506ee050201c6ee0507ee050204626f6c6404747275652800ee050704666c6167017d01c6ee0507ee050805636f6c6f72052272656422c7ee050aee050800c6ee050bee050805636f6c6f72046e756c6c0800ee050b027d01770178c7ee0508ee0502020400ee050f017584ee05100176c6ee0510ee0511066974616c69630474727565c7ee0512ee051101c6ee0513ee0511066974616c6963046e756c6c2800ee0513016e017d09c4ee0513ee0514017a46ee051009756e6465726c696e65047472756586ee051109756e6465726c696e65046e756c6c46ee050005636f6c6f720622626c75652286ee050505636f6c6f72046e756c6cc6ee050fee050205636f6c6f72046e756c6cc6ee051bee050204626f6c64046e756c6cc7ee051cee0502030151c6ee051dee050205636f6c6f720622626c756522c6ee051eee050204626f6c6404747275650700ee051d060400ee052004626f6479c7ee051dee051e040700ee0525030150c7ee0525ee051e050563686172742800ee052705636f756e74017d02c6ee0527ee051e046d61726b077b226b223a317dc7ee0529ee051e06c6ee052aee051e046d61726b046e756c6c0400ee052a017884ee052c017946ee052c0162107b22636c617373223a2277696465227d86ee052d0162046e756c6cc6ee052cee052d01750474727565c6ee0530ee052d0162046e756c6cc7ee0531ee052d02c6ee0532ee052d0175046e756c6cc6ee0533ee052d0162107b22636c617373223a2277696465227d0400ee053206696e7369646501ee05040a010c0113011501", True, "[{\"insert\":\"u\",\"attributes\":{\"underline\":true}},{\"insert\":\"z\",\"attributes\":{\"underline\":true,\"italic\":true}},{\"insert\":\"v\",\"attributes\":{\"underline\":true}}]", "[{\"insert\":\"x\",\"attributes\":{\"b\":{\"class\":\"wide\"}}},{\"insert\":\"inside\",\"attributes\":{\"u\":true}},{\"insert\":\"y\",\"attributes\":{\"b\":{\"class\":\"wide\"}}}]")
    position(doc, positions[0], -1, 1, -1, "nested-delete-type0")
    position(doc, positions[1], -1, 1, 0, "nested-delete-type1")
    position(doc, positions[2], 15, 1, -1, "nested-delete-type2")
    position(doc, positions[3], 15, 1, 0, "nested-delete-type3")
    position(doc, positions[4], -1, 2, -1, "nested-delete-type4")
    position(doc, positions[5], 15, 1, -1, "nested-delete-type5")

    undo(doc)
    checkpoint(doc, "nested-undo-type", "[{\"insert\":\"a\",\"attributes\":{\"color\":\"blue\",\"bold\":true}},{\"insert\":{\"flag\":1},\"attributes\":{\"color\":\"blue\"}},{\"insert\":[1,\"x\"],\"attributes\":{\"color\":\"blue\"}},{\"insert\":\"uzv\",\"attributes\":{\"color\":\"blue\",\"bold\":true}},{\"insert\":\"<q>body</q>\"},{\"insert\":\"<p></p>\"},{\"insert\":{\"count\":2}},{\"insert\":\"<b class=\\\"wide\\\">x</b><u>inside</u><b class=\\\"wide\\\">y</b>\",\"attributes\":{\"mark\":{\"k\":1}}},{\"insert\":\"😀b\",\"attributes\":{\"color\":\"blue\",\"bold\":true}}]", "a😀b", 11, "[3]|[{\"retain\":1},{\"insert\":{\"n\":9},\"attributes\":{\"underline\":true,\"italic\":true}}]", "0132ee0500060104726f6f7404626f6c64047472756584ee0500016184ee050105f09f98806286ee050404626f6c64046e756c6cc6ee0501ee050204626f6c64046e756c6cc7ee0506ee050201c6ee0507ee050204626f6c6404747275652800ee050704666c6167017d01c6ee0507ee050805636f6c6f72052272656422c7ee050aee050800c6ee050bee050805636f6c6f72046e756c6c0800ee050b027d01770178c7ee0508ee0502020400ee050f017584ee05100176c6ee0510ee0511066974616c69630474727565c7ee0512ee051101c6ee0513ee0511066974616c6963046e756c6c2800ee0513016e017d09c4ee0513ee0514017a46ee051009756e6465726c696e65047472756586ee051109756e6465726c696e65046e756c6c46ee050005636f6c6f720622626c75652286ee050505636f6c6f72046e756c6cc6ee050fee050205636f6c6f72046e756c6cc6ee051bee050204626f6c64046e756c6cc7ee051cee0502030151c6ee051dee050205636f6c6f720622626c756522c6ee051eee050204626f6c6404747275650700ee051d060400ee052004626f6479c7ee051dee051e040700ee0525030150c7ee0525ee051e050563686172742800ee052705636f756e74017d02c6ee0527ee051e046d61726b077b226b223a317dc7ee0529ee051e06c6ee052aee051e046d61726b046e756c6c0400ee052a017884ee052c017946ee052c0162107b22636c617373223a2277696465227d86ee052d0162046e756c6cc6ee052cee052d01750474727565c6ee0530ee052d0162046e756c6cc7ee0531ee052d02c6ee0532ee052d0175046e756c6cc6ee0533ee052d0162107b22636c617373223a2277696465227d0400ee053206696e73696465c7ee0512ee0513012800ee053b016e017d0901ee05040a010c0113011501", False, "[{\"insert\":\"u\",\"attributes\":{\"underline\":true}},{\"insert\":{\"n\":9},\"attributes\":{\"underline\":true,\"italic\":true}},{\"insert\":\"z\",\"attributes\":{\"underline\":true,\"italic\":true}},{\"insert\":\"v\",\"attributes\":{\"underline\":true}}]", "[{\"insert\":\"x\",\"attributes\":{\"b\":{\"class\":\"wide\"}}},{\"insert\":\"inside\",\"attributes\":{\"u\":true}},{\"insert\":\"y\",\"attributes\":{\"b\":{\"class\":\"wide\"}}}]")
    position(doc, positions[0], -1, 1, -1, "nested-undo-type0")
    position(doc, positions[1], -1, 1, 0, "nested-undo-type1")
    position(doc, positions[2], 15, 1, -1, "nested-undo-type2")
    position(doc, positions[3], 15, 1, 0, "nested-undo-type3")
    position(doc, positions[4], -1, 2, -1, "nested-undo-type4")
    position(doc, positions[5], 15, 2, -1, "nested-undo-type5")

    redo(doc)
    checkpoint(doc, "nested-redo-type", "[{\"insert\":\"a\",\"attributes\":{\"color\":\"blue\",\"bold\":true}},{\"insert\":{\"flag\":1},\"attributes\":{\"color\":\"blue\"}},{\"insert\":[1,\"x\"],\"attributes\":{\"color\":\"blue\"}},{\"insert\":\"uzv\",\"attributes\":{\"color\":\"blue\",\"bold\":true}},{\"insert\":\"<q>body</q>\"},{\"insert\":\"<p></p>\"},{\"insert\":{\"count\":2}},{\"insert\":\"<b class=\\\"wide\\\">x</b><u>inside</u><b class=\\\"wide\\\">y</b>\",\"attributes\":{\"mark\":{\"k\":1}}},{\"insert\":\"😀b\",\"attributes\":{\"color\":\"blue\",\"bold\":true}}]", "a😀b", 11, "[3]|[{\"retain\":1},{\"delete\":1}]", "0132ee0500060104726f6f7404626f6c64047472756584ee0500016184ee050105f09f98806286ee050404626f6c64046e756c6cc6ee0501ee050204626f6c64046e756c6cc7ee0506ee050201c6ee0507ee050204626f6c6404747275652800ee050704666c6167017d01c6ee0507ee050805636f6c6f72052272656422c7ee050aee050800c6ee050bee050805636f6c6f72046e756c6c0800ee050b027d01770178c7ee0508ee0502020400ee050f017584ee05100176c6ee0510ee0511066974616c69630474727565c7ee0512ee051101c6ee0513ee0511066974616c6963046e756c6c2800ee0513016e017d09c4ee0513ee0514017a46ee051009756e6465726c696e65047472756586ee051109756e6465726c696e65046e756c6c46ee050005636f6c6f720622626c75652286ee050505636f6c6f72046e756c6cc6ee050fee050205636f6c6f72046e756c6cc6ee051bee050204626f6c64046e756c6cc7ee051cee0502030151c6ee051dee050205636f6c6f720622626c756522c6ee051eee050204626f6c6404747275650700ee051d060400ee052004626f6479c7ee051dee051e040700ee0525030150c7ee0525ee051e050563686172742800ee052705636f756e74017d02c6ee0527ee051e046d61726b077b226b223a317dc7ee0529ee051e06c6ee052aee051e046d61726b046e756c6c0400ee052a017884ee052c017946ee052c0162107b22636c617373223a2277696465227d86ee052d0162046e756c6cc6ee052cee052d01750474727565c6ee0530ee052d0162046e756c6cc7ee0531ee052d02c6ee0532ee052d0175046e756c6cc6ee0533ee052d0162107b22636c617373223a2277696465227d0400ee053206696e73696465c7ee0512ee0513012800ee053b016e017d0901ee05050a010c01130115013b02", False, "[{\"insert\":\"u\",\"attributes\":{\"underline\":true}},{\"insert\":\"z\",\"attributes\":{\"underline\":true,\"italic\":true}},{\"insert\":\"v\",\"attributes\":{\"underline\":true}}]", "[{\"insert\":\"x\",\"attributes\":{\"b\":{\"class\":\"wide\"}}},{\"insert\":\"inside\",\"attributes\":{\"u\":true}},{\"insert\":\"y\",\"attributes\":{\"b\":{\"class\":\"wide\"}}}]")
    position(doc, positions[0], -1, 1, -1, "nested-redo-type0")
    position(doc, positions[1], -1, 1, 0, "nested-redo-type1")
    position(doc, positions[2], 15, 1, -1, "nested-redo-type2")
    position(doc, positions[3], 15, 1, 0, "nested-redo-type3")
    position(doc, positions[4], -1, 2, -1, "nested-redo-type4")
    position(doc, positions[5], 15, 1, -1, "nested-redo-type5")

    undo(doc)
    checkpoint(doc, "nested-undo-again", "[{\"insert\":\"a\",\"attributes\":{\"color\":\"blue\",\"bold\":true}},{\"insert\":{\"flag\":1},\"attributes\":{\"color\":\"blue\"}},{\"insert\":[1,\"x\"],\"attributes\":{\"color\":\"blue\"}},{\"insert\":\"uzv\",\"attributes\":{\"color\":\"blue\",\"bold\":true}},{\"insert\":\"<q>body</q>\"},{\"insert\":\"<p></p>\"},{\"insert\":{\"count\":2}},{\"insert\":\"<b class=\\\"wide\\\">x</b><u>inside</u><b class=\\\"wide\\\">y</b>\",\"attributes\":{\"mark\":{\"k\":1}}},{\"insert\":\"😀b\",\"attributes\":{\"color\":\"blue\",\"bold\":true}}]", "a😀b", 11, "[3]|[{\"retain\":1},{\"insert\":{\"n\":9},\"attributes\":{\"underline\":true,\"italic\":true}}]", "0134ee0500060104726f6f7404626f6c64047472756584ee0500016184ee050105f09f98806286ee050404626f6c64046e756c6cc6ee0501ee050204626f6c64046e756c6cc7ee0506ee050201c6ee0507ee050204626f6c6404747275652800ee050704666c6167017d01c6ee0507ee050805636f6c6f72052272656422c7ee050aee050800c6ee050bee050805636f6c6f72046e756c6c0800ee050b027d01770178c7ee0508ee0502020400ee050f017584ee05100176c6ee0510ee0511066974616c69630474727565c7ee0512ee051101c6ee0513ee0511066974616c6963046e756c6c2800ee0513016e017d09c4ee0513ee0514017a46ee051009756e6465726c696e65047472756586ee051109756e6465726c696e65046e756c6c46ee050005636f6c6f720622626c75652286ee050505636f6c6f72046e756c6cc6ee050fee050205636f6c6f72046e756c6cc6ee051bee050204626f6c64046e756c6cc7ee051cee0502030151c6ee051dee050205636f6c6f720622626c756522c6ee051eee050204626f6c6404747275650700ee051d060400ee052004626f6479c7ee051dee051e040700ee0525030150c7ee0525ee051e050563686172742800ee052705636f756e74017d02c6ee0527ee051e046d61726b077b226b223a317dc7ee0529ee051e06c6ee052aee051e046d61726b046e756c6c0400ee052a017884ee052c017946ee052c0162107b22636c617373223a2277696465227d86ee052d0162046e756c6cc6ee052cee052d01750474727565c6ee0530ee052d0162046e756c6cc7ee0531ee052d02c6ee0532ee052d0175046e756c6cc6ee0533ee052d0162107b22636c617373223a2277696465227d0400ee053206696e73696465c7ee0512ee0513012800ee053b016e017d09c7ee0512ee053b012800ee053d016e017d0901ee05050a010c01130115013b02", False, "[{\"insert\":\"u\",\"attributes\":{\"underline\":true}},{\"insert\":{\"n\":9},\"attributes\":{\"underline\":true,\"italic\":true}},{\"insert\":\"z\",\"attributes\":{\"underline\":true,\"italic\":true}},{\"insert\":\"v\",\"attributes\":{\"underline\":true}}]", "[{\"insert\":\"x\",\"attributes\":{\"b\":{\"class\":\"wide\"}}},{\"insert\":\"inside\",\"attributes\":{\"u\":true}},{\"insert\":\"y\",\"attributes\":{\"b\":{\"class\":\"wide\"}}}]")
    position(doc, positions[0], -1, 1, -1, "nested-undo-again0")
    position(doc, positions[1], -1, 1, 0, "nested-undo-again1")
    position(doc, positions[2], 15, 1, -1, "nested-undo-again2")
    position(doc, positions[3], 15, 1, 0, "nested-undo-again3")
    position(doc, positions[4], -1, 2, -1, "nested-undo-again4")
    position(doc, positions[5], 15, 2, -1, "nested-undo-again5")

    doc.delete(1, 1)
    checkpoint(doc, "delete-root-type", "[{\"insert\":\"a\",\"attributes\":{\"color\":\"blue\",\"bold\":true}},{\"insert\":[1,\"x\"],\"attributes\":{\"color\":\"blue\"}},{\"insert\":\"uzv\",\"attributes\":{\"color\":\"blue\",\"bold\":true}},{\"insert\":\"<q>body</q>\"},{\"insert\":\"<p></p>\"},{\"insert\":{\"count\":2}},{\"insert\":\"<b class=\\\"wide\\\">x</b><u>inside</u><b class=\\\"wide\\\">y</b>\",\"attributes\":{\"mark\":{\"k\":1}}},{\"insert\":\"😀b\",\"attributes\":{\"color\":\"blue\",\"bold\":true}}]", "a😀b", 10, "[]|[{\"retain\":1},{\"delete\":1}]", "0134ee0500060104726f6f7404626f6c64047472756584ee0500016184ee050105f09f98806286ee050404626f6c64046e756c6cc6ee0501ee050204626f6c64046e756c6cc7ee0506ee050201c6ee0507ee050204626f6c6404747275652800ee050704666c6167017d01c6ee0507ee050805636f6c6f72052272656422c7ee050aee050800c6ee050bee050805636f6c6f72046e756c6c0800ee050b027d01770178c7ee0508ee0502020400ee050f017584ee05100176c6ee0510ee0511066974616c69630474727565c7ee0512ee051101c6ee0513ee0511066974616c6963046e756c6c2800ee0513016e017d09c4ee0513ee0514017a46ee051009756e6465726c696e65047472756586ee051109756e6465726c696e65046e756c6c46ee050005636f6c6f720622626c75652286ee050505636f6c6f72046e756c6cc6ee050fee050205636f6c6f72046e756c6cc6ee051bee050204626f6c64046e756c6cc7ee051cee0502030151c6ee051dee050205636f6c6f720622626c756522c6ee051eee050204626f6c6404747275650700ee051d060400ee052004626f6479c7ee051dee051e040700ee0525030150c7ee0525ee051e050563686172742800ee052705636f756e74017d02c6ee0527ee051e046d61726b077b226b223a317dc7ee0529ee051e06c6ee052aee051e046d61726b046e756c6c0400ee052a017884ee052c017946ee052c0162107b22636c617373223a2277696465227d86ee052d0162046e756c6cc6ee052cee052d01750474727565c6ee0530ee052d0162046e756c6cc7ee0531ee052d02c6ee0532ee052d0175046e756c6cc6ee0533ee052d0162107b22636c617373223a2277696465227d0400ee053206696e73696465c7ee0512ee0513012800ee053b016e017d09c7ee0512ee053b012800ee053d016e017d0901ee0506070109020c01130115013b02", False, "[{\"insert\":\"u\",\"attributes\":{\"underline\":true}},{\"insert\":{\"n\":9},\"attributes\":{\"underline\":true,\"italic\":true}},{\"insert\":\"z\",\"attributes\":{\"underline\":true,\"italic\":true}},{\"insert\":\"v\",\"attributes\":{\"underline\":true}}]", "[{\"insert\":\"x\",\"attributes\":{\"b\":{\"class\":\"wide\"}}},{\"insert\":\"inside\",\"attributes\":{\"u\":true}},{\"insert\":\"y\",\"attributes\":{\"b\":{\"class\":\"wide\"}}}]")
    position(doc, positions[0], -1, 1, -1, "delete-root-type0")
    position(doc, positions[1], -1, 1, 0, "delete-root-type1")
    position(doc, positions[2], 15, 1, -1, "delete-root-type2")
    position(doc, positions[3], 15, 1, 0, "delete-root-type3")
    position(doc, positions[4], -1, 1, -1, "delete-root-type4")
    position(doc, positions[5], 15, 2, -1, "delete-root-type5")

    undo(doc)
    checkpoint(doc, "undo-root-type", "[{\"insert\":\"a\",\"attributes\":{\"color\":\"blue\",\"bold\":true}},{\"insert\":{\"flag\":1},\"attributes\":{\"color\":\"blue\"}},{\"insert\":[1,\"x\"],\"attributes\":{\"color\":\"blue\"}},{\"insert\":\"uzv\",\"attributes\":{\"color\":\"blue\",\"bold\":true}},{\"insert\":\"<q>body</q>\"},{\"insert\":\"<p></p>\"},{\"insert\":{\"count\":2}},{\"insert\":\"<b class=\\\"wide\\\">x</b><u>inside</u><b class=\\\"wide\\\">y</b>\",\"attributes\":{\"mark\":{\"k\":1}}},{\"insert\":\"😀b\",\"attributes\":{\"color\":\"blue\",\"bold\":true}}]", "a😀b", 11, "[]|[{\"retain\":1},{\"insert\":{\"flag\":1},\"attributes\":{\"color\":\"blue\"}}]", "0136ee0500060104726f6f7404626f6c64047472756584ee0500016184ee050105f09f98806286ee050404626f6c64046e756c6cc6ee0501ee050204626f6c64046e756c6cc7ee0506ee050201c6ee0507ee050204626f6c6404747275652800ee050704666c6167017d01c6ee0507ee050805636f6c6f72052272656422c7ee050aee050800c6ee050bee050805636f6c6f72046e756c6c0800ee050b027d01770178c7ee0508ee0502020400ee050f017584ee05100176c6ee0510ee0511066974616c69630474727565c7ee0512ee051101c6ee0513ee0511066974616c6963046e756c6c2800ee0513016e017d09c4ee0513ee0514017a46ee051009756e6465726c696e65047472756586ee051109756e6465726c696e65046e756c6c46ee050005636f6c6f720622626c75652286ee050505636f6c6f72046e756c6cc6ee050fee050205636f6c6f72046e756c6cc6ee051bee050204626f6c64046e756c6cc7ee051cee0502030151c6ee051dee050205636f6c6f720622626c756522c6ee051eee050204626f6c6404747275650700ee051d060400ee052004626f6479c7ee051dee051e040700ee0525030150c7ee0525ee051e050563686172742800ee052705636f756e74017d02c6ee0527ee051e046d61726b077b226b223a317dc7ee0529ee051e06c6ee052aee051e046d61726b046e756c6c0400ee052a017884ee052c017946ee052c0162107b22636c617373223a2277696465227d86ee052d0162046e756c6cc6ee052cee052d01750474727565c6ee0530ee052d0162046e756c6cc7ee0531ee052d02c6ee0532ee052d0175046e756c6cc6ee0533ee052d0162107b22636c617373223a2277696465227d0400ee053206696e73696465c7ee0512ee0513012800ee053b016e017d09c7ee0512ee053b012800ee053d016e017d09c7ee0506ee0507012800ee053f04666c6167017d0101ee0506070109020c01130115013b02", False, "[{\"insert\":\"u\",\"attributes\":{\"underline\":true}},{\"insert\":{\"n\":9},\"attributes\":{\"underline\":true,\"italic\":true}},{\"insert\":\"z\",\"attributes\":{\"underline\":true,\"italic\":true}},{\"insert\":\"v\",\"attributes\":{\"underline\":true}}]", "[{\"insert\":\"x\",\"attributes\":{\"b\":{\"class\":\"wide\"}}},{\"insert\":\"inside\",\"attributes\":{\"u\":true}},{\"insert\":\"y\",\"attributes\":{\"b\":{\"class\":\"wide\"}}}]")
    position(doc, positions[0], -1, 1, -1, "undo-root-type0")
    position(doc, positions[1], -1, 1, 0, "undo-root-type1")
    position(doc, positions[2], 15, 1, -1, "undo-root-type2")
    position(doc, positions[3], 15, 1, 0, "undo-root-type3")
    position(doc, positions[4], -1, 2, -1, "undo-root-type4")
    position(doc, positions[5], 15, 2, -1, "undo-root-type5")

    redo(doc)
    checkpoint(doc, "redo-root-type", "[{\"insert\":\"a\",\"attributes\":{\"color\":\"blue\",\"bold\":true}},{\"insert\":[1,\"x\"],\"attributes\":{\"color\":\"blue\"}},{\"insert\":\"uzv\",\"attributes\":{\"color\":\"blue\",\"bold\":true}},{\"insert\":\"<q>body</q>\"},{\"insert\":\"<p></p>\"},{\"insert\":{\"count\":2}},{\"insert\":\"<b class=\\\"wide\\\">x</b><u>inside</u><b class=\\\"wide\\\">y</b>\",\"attributes\":{\"mark\":{\"k\":1}}},{\"insert\":\"😀b\",\"attributes\":{\"color\":\"blue\",\"bold\":true}}]", "a😀b", 10, "[]|[{\"retain\":1},{\"delete\":1}]", "0136ee0500060104726f6f7404626f6c64047472756584ee0500016184ee050105f09f98806286ee050404626f6c64046e756c6cc6ee0501ee050204626f6c64046e756c6cc7ee0506ee050201c6ee0507ee050204626f6c6404747275652800ee050704666c6167017d01c6ee0507ee050805636f6c6f72052272656422c7ee050aee050800c6ee050bee050805636f6c6f72046e756c6c0800ee050b027d01770178c7ee0508ee0502020400ee050f017584ee05100176c6ee0510ee0511066974616c69630474727565c7ee0512ee051101c6ee0513ee0511066974616c6963046e756c6c2800ee0513016e017d09c4ee0513ee0514017a46ee051009756e6465726c696e65047472756586ee051109756e6465726c696e65046e756c6c46ee050005636f6c6f720622626c75652286ee050505636f6c6f72046e756c6cc6ee050fee050205636f6c6f72046e756c6cc6ee051bee050204626f6c64046e756c6cc7ee051cee0502030151c6ee051dee050205636f6c6f720622626c756522c6ee051eee050204626f6c6404747275650700ee051d060400ee052004626f6479c7ee051dee051e040700ee0525030150c7ee0525ee051e050563686172742800ee052705636f756e74017d02c6ee0527ee051e046d61726b077b226b223a317dc7ee0529ee051e06c6ee052aee051e046d61726b046e756c6c0400ee052a017884ee052c017946ee052c0162107b22636c617373223a2277696465227d86ee052d0162046e756c6cc6ee052cee052d01750474727565c6ee0530ee052d0162046e756c6cc7ee0531ee052d02c6ee0532ee052d0175046e756c6cc6ee0533ee052d0162107b22636c617373223a2277696465227d0400ee053206696e73696465c7ee0512ee0513012800ee053b016e017d09c7ee0512ee053b012800ee053d016e017d09c7ee0506ee0507012800ee053f04666c6167017d0101ee0507070109020c01130115013b023f02", False, "[{\"insert\":\"u\",\"attributes\":{\"underline\":true}},{\"insert\":{\"n\":9},\"attributes\":{\"underline\":true,\"italic\":true}},{\"insert\":\"z\",\"attributes\":{\"underline\":true,\"italic\":true}},{\"insert\":\"v\",\"attributes\":{\"underline\":true}}]", "[{\"insert\":\"x\",\"attributes\":{\"b\":{\"class\":\"wide\"}}},{\"insert\":\"inside\",\"attributes\":{\"u\":true}},{\"insert\":\"y\",\"attributes\":{\"b\":{\"class\":\"wide\"}}}]")
    position(doc, positions[0], -1, 1, -1, "redo-root-type0")
    position(doc, positions[1], -1, 1, 0, "redo-root-type1")
    position(doc, positions[2], 15, 1, -1, "redo-root-type2")
    position(doc, positions[3], 15, 1, 0, "redo-root-type3")
    position(doc, positions[4], -1, 1, -1, "redo-root-type4")
    position(doc, positions[5], 15, 2, -1, "redo-root-type5")

    undo(doc)
    checkpoint(doc, "undo-root-again", "[{\"insert\":\"a\",\"attributes\":{\"color\":\"blue\",\"bold\":true}},{\"insert\":{\"flag\":1},\"attributes\":{\"color\":\"blue\"}},{\"insert\":[1,\"x\"],\"attributes\":{\"color\":\"blue\"}},{\"insert\":\"uzv\",\"attributes\":{\"color\":\"blue\",\"bold\":true}},{\"insert\":\"<q>body</q>\"},{\"insert\":\"<p></p>\"},{\"insert\":{\"count\":2}},{\"insert\":\"<b class=\\\"wide\\\">x</b><u>inside</u><b class=\\\"wide\\\">y</b>\",\"attributes\":{\"mark\":{\"k\":1}}},{\"insert\":\"😀b\",\"attributes\":{\"color\":\"blue\",\"bold\":true}}]", "a😀b", 11, "[]|[{\"retain\":1},{\"insert\":{\"flag\":1},\"attributes\":{\"color\":\"blue\"}}]", "0138ee0500060104726f6f7404626f6c64047472756584ee0500016184ee050105f09f98806286ee050404626f6c64046e756c6cc6ee0501ee050204626f6c64046e756c6cc7ee0506ee050201c6ee0507ee050204626f6c6404747275652800ee050704666c6167017d01c6ee0507ee050805636f6c6f72052272656422c7ee050aee050800c6ee050bee050805636f6c6f72046e756c6c0800ee050b027d01770178c7ee0508ee0502020400ee050f017584ee05100176c6ee0510ee0511066974616c69630474727565c7ee0512ee051101c6ee0513ee0511066974616c6963046e756c6c2800ee0513016e017d09c4ee0513ee0514017a46ee051009756e6465726c696e65047472756586ee051109756e6465726c696e65046e756c6c46ee050005636f6c6f720622626c75652286ee050505636f6c6f72046e756c6cc6ee050fee050205636f6c6f72046e756c6cc6ee051bee050204626f6c64046e756c6cc7ee051cee0502030151c6ee051dee050205636f6c6f720622626c756522c6ee051eee050204626f6c6404747275650700ee051d060400ee052004626f6479c7ee051dee051e040700ee0525030150c7ee0525ee051e050563686172742800ee052705636f756e74017d02c6ee0527ee051e046d61726b077b226b223a317dc7ee0529ee051e06c6ee052aee051e046d61726b046e756c6c0400ee052a017884ee052c017946ee052c0162107b22636c617373223a2277696465227d86ee052d0162046e756c6cc6ee052cee052d01750474727565c6ee0530ee052d0162046e756c6cc7ee0531ee052d02c6ee0532ee052d0175046e756c6cc6ee0533ee052d0162107b22636c617373223a2277696465227d0400ee053206696e73696465c7ee0512ee0513012800ee053b016e017d09c7ee0512ee053b012800ee053d016e017d09c7ee0506ee0507012800ee053f04666c6167017d01c7ee0506ee053f012800ee054104666c6167017d0101ee0507070109020c01130115013b023f02", False, "[{\"insert\":\"u\",\"attributes\":{\"underline\":true}},{\"insert\":{\"n\":9},\"attributes\":{\"underline\":true,\"italic\":true}},{\"insert\":\"z\",\"attributes\":{\"underline\":true,\"italic\":true}},{\"insert\":\"v\",\"attributes\":{\"underline\":true}}]", "[{\"insert\":\"x\",\"attributes\":{\"b\":{\"class\":\"wide\"}}},{\"insert\":\"inside\",\"attributes\":{\"u\":true}},{\"insert\":\"y\",\"attributes\":{\"b\":{\"class\":\"wide\"}}}]")
    position(doc, positions[0], -1, 1, -1, "undo-root-again0")
    position(doc, positions[1], -1, 1, 0, "undo-root-again1")
    position(doc, positions[2], 15, 1, -1, "undo-root-again2")
    position(doc, positions[3], 15, 1, 0, "undo-root-again3")
    position(doc, positions[4], -1, 2, -1, "undo-root-again4")
    position(doc, positions[5], 15, 2, -1, "undo-root-again5")

    var nested_array = doc.nested_insert_embed_type(750, text, 4, "array")
    checkpoint(doc, "nested-array-type", "[{\"insert\":\"a\",\"attributes\":{\"color\":\"blue\",\"bold\":true}},{\"insert\":{\"flag\":1},\"attributes\":{\"color\":\"blue\"}},{\"insert\":[1,\"x\"],\"attributes\":{\"color\":\"blue\"}},{\"insert\":\"uzv\",\"attributes\":{\"color\":\"blue\",\"bold\":true}},{\"insert\":\"<q>body</q>\"},{\"insert\":\"<p></p>\"},{\"insert\":{\"count\":2}},{\"insert\":\"<b class=\\\"wide\\\">x</b><u>inside</u><b class=\\\"wide\\\">y</b>\",\"attributes\":{\"mark\":{\"k\":1}}},{\"insert\":\"😀b\",\"attributes\":{\"color\":\"blue\",\"bold\":true}}]", "a😀b", 11, "[3]|[{\"retain\":4},{\"insert\":[]}]", "0139ee0500060104726f6f7404626f6c64047472756584ee0500016184ee050105f09f98806286ee050404626f6c64046e756c6cc6ee0501ee050204626f6c64046e756c6cc7ee0506ee050201c6ee0507ee050204626f6c6404747275652800ee050704666c6167017d01c6ee0507ee050805636f6c6f72052272656422c7ee050aee050800c6ee050bee050805636f6c6f72046e756c6c0800ee050b027d01770178c7ee0508ee0502020400ee050f017584ee05100176c6ee0510ee0511066974616c69630474727565c7ee0512ee051101c6ee0513ee0511066974616c6963046e756c6c2800ee0513016e017d09c4ee0513ee0514017a46ee051009756e6465726c696e65047472756586ee051109756e6465726c696e65046e756c6c46ee050005636f6c6f720622626c75652286ee050505636f6c6f72046e756c6cc6ee050fee050205636f6c6f72046e756c6cc6ee051bee050204626f6c64046e756c6cc7ee051cee0502030151c6ee051dee050205636f6c6f720622626c756522c6ee051eee050204626f6c6404747275650700ee051d060400ee052004626f6479c7ee051dee051e040700ee0525030150c7ee0525ee051e050563686172742800ee052705636f756e74017d02c6ee0527ee051e046d61726b077b226b223a317dc7ee0529ee051e06c6ee052aee051e046d61726b046e756c6c0400ee052a017884ee052c017946ee052c0162107b22636c617373223a2277696465227d86ee052d0162046e756c6cc6ee052cee052d01750474727565c6ee0530ee052d0162046e756c6cc7ee0531ee052d02c6ee0532ee052d0175046e756c6cc6ee0533ee052d0162107b22636c617373223a2277696465227d0400ee053206696e73696465c7ee0512ee0513012800ee053b016e017d09c7ee0512ee053b012800ee053d016e017d09c7ee0506ee0507012800ee053f04666c6167017d01c7ee0506ee053f012800ee054104666c6167017d0187ee05180001ee0507070109020c01130115013b023f02", False, "[{\"insert\":\"u\",\"attributes\":{\"underline\":true}},{\"insert\":{\"n\":9},\"attributes\":{\"underline\":true,\"italic\":true}},{\"insert\":\"z\",\"attributes\":{\"underline\":true,\"italic\":true}},{\"insert\":\"v\",\"attributes\":{\"underline\":true}},{\"insert\":[]}]", "[{\"insert\":\"x\",\"attributes\":{\"b\":{\"class\":\"wide\"}}},{\"insert\":\"inside\",\"attributes\":{\"u\":true}},{\"insert\":\"y\",\"attributes\":{\"b\":{\"class\":\"wide\"}}}]")
    position(doc, positions[0], -1, 1, -1, "nested-array-type0")
    position(doc, positions[1], -1, 1, 0, "nested-array-type1")
    position(doc, positions[2], 15, 1, -1, "nested-array-type2")
    position(doc, positions[3], 15, 1, 0, "nested-array-type3")
    position(doc, positions[4], -1, 2, -1, "nested-array-type4")
    position(doc, positions[5], 15, 2, -1, "nested-array-type5")

    var more = List[AnyValue]()
    more.append(any_int(2))
    doc.nested_insert_any(750, nested_array, 0, more)
    checkpoint(doc, "nested-array-child", "[{\"insert\":\"a\",\"attributes\":{\"color\":\"blue\",\"bold\":true}},{\"insert\":{\"flag\":1},\"attributes\":{\"color\":\"blue\"}},{\"insert\":[1,\"x\"],\"attributes\":{\"color\":\"blue\"}},{\"insert\":\"uzv\",\"attributes\":{\"color\":\"blue\",\"bold\":true}},{\"insert\":\"<q>body</q>\"},{\"insert\":\"<p></p>\"},{\"insert\":{\"count\":2}},{\"insert\":\"<b class=\\\"wide\\\">x</b><u>inside</u><b class=\\\"wide\\\">y</b>\",\"attributes\":{\"mark\":{\"k\":1}}},{\"insert\":\"😀b\",\"attributes\":{\"color\":\"blue\",\"bold\":true}}]", "a😀b", 11, "[3,4]|[{\"insert\":[2]}]", "013aee0500060104726f6f7404626f6c64047472756584ee0500016184ee050105f09f98806286ee050404626f6c64046e756c6cc6ee0501ee050204626f6c64046e756c6cc7ee0506ee050201c6ee0507ee050204626f6c6404747275652800ee050704666c6167017d01c6ee0507ee050805636f6c6f72052272656422c7ee050aee050800c6ee050bee050805636f6c6f72046e756c6c0800ee050b027d01770178c7ee0508ee0502020400ee050f017584ee05100176c6ee0510ee0511066974616c69630474727565c7ee0512ee051101c6ee0513ee0511066974616c6963046e756c6c2800ee0513016e017d09c4ee0513ee0514017a46ee051009756e6465726c696e65047472756586ee051109756e6465726c696e65046e756c6c46ee050005636f6c6f720622626c75652286ee050505636f6c6f72046e756c6cc6ee050fee050205636f6c6f72046e756c6cc6ee051bee050204626f6c64046e756c6cc7ee051cee0502030151c6ee051dee050205636f6c6f720622626c756522c6ee051eee050204626f6c6404747275650700ee051d060400ee052004626f6479c7ee051dee051e040700ee0525030150c7ee0525ee051e050563686172742800ee052705636f756e74017d02c6ee0527ee051e046d61726b077b226b223a317dc7ee0529ee051e06c6ee052aee051e046d61726b046e756c6c0400ee052a017884ee052c017946ee052c0162107b22636c617373223a2277696465227d86ee052d0162046e756c6cc6ee052cee052d01750474727565c6ee0530ee052d0162046e756c6cc7ee0531ee052d02c6ee0532ee052d0175046e756c6cc6ee0533ee052d0162107b22636c617373223a2277696465227d0400ee053206696e73696465c7ee0512ee0513012800ee053b016e017d09c7ee0512ee053b012800ee053d016e017d09c7ee0506ee0507012800ee053f04666c6167017d01c7ee0506ee053f012800ee054104666c6167017d0187ee0518000800ee0543017d0201ee0507070109020c01130115013b023f02", False, "[{\"insert\":\"u\",\"attributes\":{\"underline\":true}},{\"insert\":{\"n\":9},\"attributes\":{\"underline\":true,\"italic\":true}},{\"insert\":\"z\",\"attributes\":{\"underline\":true,\"italic\":true}},{\"insert\":\"v\",\"attributes\":{\"underline\":true}},{\"insert\":[2]}]", "[{\"insert\":\"x\",\"attributes\":{\"b\":{\"class\":\"wide\"}}},{\"insert\":\"inside\",\"attributes\":{\"u\":true}},{\"insert\":\"y\",\"attributes\":{\"b\":{\"class\":\"wide\"}}}]")
    position(doc, positions[0], -1, 1, -1, "nested-array-child0")
    position(doc, positions[1], -1, 1, 0, "nested-array-child1")
    position(doc, positions[2], 15, 1, -1, "nested-array-child2")
    position(doc, positions[3], 15, 1, 0, "nested-array-child3")
    position(doc, positions[4], -1, 2, -1, "nested-array-child4")
    position(doc, positions[5], 15, 2, -1, "nested-array-child5")

    var nested_text = doc.nested_insert_embed_type(750, text, 5, "text")
    checkpoint(doc, "nested-text-type", "[{\"insert\":\"a\",\"attributes\":{\"color\":\"blue\",\"bold\":true}},{\"insert\":{\"flag\":1},\"attributes\":{\"color\":\"blue\"}},{\"insert\":[1,\"x\"],\"attributes\":{\"color\":\"blue\"}},{\"insert\":\"uzv\",\"attributes\":{\"color\":\"blue\",\"bold\":true}},{\"insert\":\"<q>body</q>\"},{\"insert\":\"<p></p>\"},{\"insert\":{\"count\":2}},{\"insert\":\"<b class=\\\"wide\\\">x</b><u>inside</u><b class=\\\"wide\\\">y</b>\",\"attributes\":{\"mark\":{\"k\":1}}},{\"insert\":\"😀b\",\"attributes\":{\"color\":\"blue\",\"bold\":true}}]", "a😀b", 11, "[3]|[{\"retain\":5},{\"insert\":\"\"}]", "013bee0500060104726f6f7404626f6c64047472756584ee0500016184ee050105f09f98806286ee050404626f6c64046e756c6cc6ee0501ee050204626f6c64046e756c6cc7ee0506ee050201c6ee0507ee050204626f6c6404747275652800ee050704666c6167017d01c6ee0507ee050805636f6c6f72052272656422c7ee050aee050800c6ee050bee050805636f6c6f72046e756c6c0800ee050b027d01770178c7ee0508ee0502020400ee050f017584ee05100176c6ee0510ee0511066974616c69630474727565c7ee0512ee051101c6ee0513ee0511066974616c6963046e756c6c2800ee0513016e017d09c4ee0513ee0514017a46ee051009756e6465726c696e65047472756586ee051109756e6465726c696e65046e756c6c46ee050005636f6c6f720622626c75652286ee050505636f6c6f72046e756c6cc6ee050fee050205636f6c6f72046e756c6cc6ee051bee050204626f6c64046e756c6cc7ee051cee0502030151c6ee051dee050205636f6c6f720622626c756522c6ee051eee050204626f6c6404747275650700ee051d060400ee052004626f6479c7ee051dee051e040700ee0525030150c7ee0525ee051e050563686172742800ee052705636f756e74017d02c6ee0527ee051e046d61726b077b226b223a317dc7ee0529ee051e06c6ee052aee051e046d61726b046e756c6c0400ee052a017884ee052c017946ee052c0162107b22636c617373223a2277696465227d86ee052d0162046e756c6cc6ee052cee052d01750474727565c6ee0530ee052d0162046e756c6cc7ee0531ee052d02c6ee0532ee052d0175046e756c6cc6ee0533ee052d0162107b22636c617373223a2277696465227d0400ee053206696e73696465c7ee0512ee0513012800ee053b016e017d09c7ee0512ee053b012800ee053d016e017d09c7ee0506ee0507012800ee053f04666c6167017d01c7ee0506ee053f012800ee054104666c6167017d0187ee0518000800ee0543017d0287ee05430201ee0507070109020c01130115013b023f02", False, "[{\"insert\":\"u\",\"attributes\":{\"underline\":true}},{\"insert\":{\"n\":9},\"attributes\":{\"underline\":true,\"italic\":true}},{\"insert\":\"z\",\"attributes\":{\"underline\":true,\"italic\":true}},{\"insert\":\"v\",\"attributes\":{\"underline\":true}},{\"insert\":[2]},{\"insert\":\"\"}]", "[{\"insert\":\"x\",\"attributes\":{\"b\":{\"class\":\"wide\"}}},{\"insert\":\"inside\",\"attributes\":{\"u\":true}},{\"insert\":\"y\",\"attributes\":{\"b\":{\"class\":\"wide\"}}}]")
    position(doc, positions[0], -1, 1, -1, "nested-text-type0")
    position(doc, positions[1], -1, 1, 0, "nested-text-type1")
    position(doc, positions[2], 15, 1, -1, "nested-text-type2")
    position(doc, positions[3], 15, 1, 0, "nested-text-type3")
    position(doc, positions[4], -1, 2, -1, "nested-text-type4")
    position(doc, positions[5], 15, 2, -1, "nested-text-type5")

    doc.nested_insert(750, nested_text, 0, "rich")
    checkpoint(doc, "nested-text-child", "[{\"insert\":\"a\",\"attributes\":{\"color\":\"blue\",\"bold\":true}},{\"insert\":{\"flag\":1},\"attributes\":{\"color\":\"blue\"}},{\"insert\":[1,\"x\"],\"attributes\":{\"color\":\"blue\"}},{\"insert\":\"uzv\",\"attributes\":{\"color\":\"blue\",\"bold\":true}},{\"insert\":\"<q>body</q>\"},{\"insert\":\"<p></p>\"},{\"insert\":{\"count\":2}},{\"insert\":\"<b class=\\\"wide\\\">x</b><u>inside</u><b class=\\\"wide\\\">y</b>\",\"attributes\":{\"mark\":{\"k\":1}}},{\"insert\":\"😀b\",\"attributes\":{\"color\":\"blue\",\"bold\":true}}]", "a😀b", 11, "[3,5]|[{\"insert\":\"rich\"}]", "013cee0500060104726f6f7404626f6c64047472756584ee0500016184ee050105f09f98806286ee050404626f6c64046e756c6cc6ee0501ee050204626f6c64046e756c6cc7ee0506ee050201c6ee0507ee050204626f6c6404747275652800ee050704666c6167017d01c6ee0507ee050805636f6c6f72052272656422c7ee050aee050800c6ee050bee050805636f6c6f72046e756c6c0800ee050b027d01770178c7ee0508ee0502020400ee050f017584ee05100176c6ee0510ee0511066974616c69630474727565c7ee0512ee051101c6ee0513ee0511066974616c6963046e756c6c2800ee0513016e017d09c4ee0513ee0514017a46ee051009756e6465726c696e65047472756586ee051109756e6465726c696e65046e756c6c46ee050005636f6c6f720622626c75652286ee050505636f6c6f72046e756c6cc6ee050fee050205636f6c6f72046e756c6cc6ee051bee050204626f6c64046e756c6cc7ee051cee0502030151c6ee051dee050205636f6c6f720622626c756522c6ee051eee050204626f6c6404747275650700ee051d060400ee052004626f6479c7ee051dee051e040700ee0525030150c7ee0525ee051e050563686172742800ee052705636f756e74017d02c6ee0527ee051e046d61726b077b226b223a317dc7ee0529ee051e06c6ee052aee051e046d61726b046e756c6c0400ee052a017884ee052c017946ee052c0162107b22636c617373223a2277696465227d86ee052d0162046e756c6cc6ee052cee052d01750474727565c6ee0530ee052d0162046e756c6cc7ee0531ee052d02c6ee0532ee052d0175046e756c6cc6ee0533ee052d0162107b22636c617373223a2277696465227d0400ee053206696e73696465c7ee0512ee0513012800ee053b016e017d09c7ee0512ee053b012800ee053d016e017d09c7ee0506ee0507012800ee053f04666c6167017d01c7ee0506ee053f012800ee054104666c6167017d0187ee0518000800ee0543017d0287ee0543020400ee0545047269636801ee0507070109020c01130115013b023f02", False, "[{\"insert\":\"u\",\"attributes\":{\"underline\":true}},{\"insert\":{\"n\":9},\"attributes\":{\"underline\":true,\"italic\":true}},{\"insert\":\"z\",\"attributes\":{\"underline\":true,\"italic\":true}},{\"insert\":\"v\",\"attributes\":{\"underline\":true}},{\"insert\":[2]},{\"insert\":\"rich\"}]", "[{\"insert\":\"x\",\"attributes\":{\"b\":{\"class\":\"wide\"}}},{\"insert\":\"inside\",\"attributes\":{\"u\":true}},{\"insert\":\"y\",\"attributes\":{\"b\":{\"class\":\"wide\"}}}]")
    position(doc, positions[0], -1, 1, -1, "nested-text-child0")
    position(doc, positions[1], -1, 1, 0, "nested-text-child1")
    position(doc, positions[2], 15, 1, -1, "nested-text-child2")
    position(doc, positions[3], 15, 1, 0, "nested-text-child3")
    position(doc, positions[4], -1, 2, -1, "nested-text-child4")
    position(doc, positions[5], 15, 2, -1, "nested-text-child5")

    var nested_element = doc.nested_insert_embed_type(750, text, 6, "xml-element", name="SPAN")
    checkpoint(doc, "nested-element-type", "[{\"insert\":\"a\",\"attributes\":{\"color\":\"blue\",\"bold\":true}},{\"insert\":{\"flag\":1},\"attributes\":{\"color\":\"blue\"}},{\"insert\":[1,\"x\"],\"attributes\":{\"color\":\"blue\"}},{\"insert\":\"uzv\",\"attributes\":{\"color\":\"blue\",\"bold\":true}},{\"insert\":\"<q>body</q>\"},{\"insert\":\"<p></p>\"},{\"insert\":{\"count\":2}},{\"insert\":\"<b class=\\\"wide\\\">x</b><u>inside</u><b class=\\\"wide\\\">y</b>\",\"attributes\":{\"mark\":{\"k\":1}}},{\"insert\":\"😀b\",\"attributes\":{\"color\":\"blue\",\"bold\":true}}]", "a😀b", 11, "[3]|[{\"retain\":6},{\"insert\":\"<span></span>\"}]", "013dee0500060104726f6f7404626f6c64047472756584ee0500016184ee050105f09f98806286ee050404626f6c64046e756c6cc6ee0501ee050204626f6c64046e756c6cc7ee0506ee050201c6ee0507ee050204626f6c6404747275652800ee050704666c6167017d01c6ee0507ee050805636f6c6f72052272656422c7ee050aee050800c6ee050bee050805636f6c6f72046e756c6c0800ee050b027d01770178c7ee0508ee0502020400ee050f017584ee05100176c6ee0510ee0511066974616c69630474727565c7ee0512ee051101c6ee0513ee0511066974616c6963046e756c6c2800ee0513016e017d09c4ee0513ee0514017a46ee051009756e6465726c696e65047472756586ee051109756e6465726c696e65046e756c6c46ee050005636f6c6f720622626c75652286ee050505636f6c6f72046e756c6cc6ee050fee050205636f6c6f72046e756c6cc6ee051bee050204626f6c64046e756c6cc7ee051cee0502030151c6ee051dee050205636f6c6f720622626c756522c6ee051eee050204626f6c6404747275650700ee051d060400ee052004626f6479c7ee051dee051e040700ee0525030150c7ee0525ee051e050563686172742800ee052705636f756e74017d02c6ee0527ee051e046d61726b077b226b223a317dc7ee0529ee051e06c6ee052aee051e046d61726b046e756c6c0400ee052a017884ee052c017946ee052c0162107b22636c617373223a2277696465227d86ee052d0162046e756c6cc6ee052cee052d01750474727565c6ee0530ee052d0162046e756c6cc7ee0531ee052d02c6ee0532ee052d0175046e756c6cc6ee0533ee052d0162107b22636c617373223a2277696465227d0400ee053206696e73696465c7ee0512ee0513012800ee053b016e017d09c7ee0512ee053b012800ee053d016e017d09c7ee0506ee0507012800ee053f04666c6167017d01c7ee0506ee053f012800ee054104666c6167017d0187ee0518000800ee0543017d0287ee0543020400ee0545047269636887ee054503045350414e01ee0507070109020c01130115013b023f02", False, "[{\"insert\":\"u\",\"attributes\":{\"underline\":true}},{\"insert\":{\"n\":9},\"attributes\":{\"underline\":true,\"italic\":true}},{\"insert\":\"z\",\"attributes\":{\"underline\":true,\"italic\":true}},{\"insert\":\"v\",\"attributes\":{\"underline\":true}},{\"insert\":[2]},{\"insert\":\"rich\"},{\"insert\":\"<span></span>\"}]", "[{\"insert\":\"x\",\"attributes\":{\"b\":{\"class\":\"wide\"}}},{\"insert\":\"inside\",\"attributes\":{\"u\":true}},{\"insert\":\"y\",\"attributes\":{\"b\":{\"class\":\"wide\"}}}]")
    position(doc, positions[0], -1, 1, -1, "nested-element-type0")
    position(doc, positions[1], -1, 1, 0, "nested-element-type1")
    position(doc, positions[2], 15, 1, -1, "nested-element-type2")
    position(doc, positions[3], 15, 1, 0, "nested-element-type3")
    position(doc, positions[4], -1, 2, -1, "nested-element-type4")
    position(doc, positions[5], 15, 2, -1, "nested-element-type5")

    _ = doc.insert_xml_text(750, nested_element, 0, "elem")
    checkpoint(doc, "nested-element-child", "[{\"insert\":\"a\",\"attributes\":{\"color\":\"blue\",\"bold\":true}},{\"insert\":{\"flag\":1},\"attributes\":{\"color\":\"blue\"}},{\"insert\":[1,\"x\"],\"attributes\":{\"color\":\"blue\"}},{\"insert\":\"uzv\",\"attributes\":{\"color\":\"blue\",\"bold\":true}},{\"insert\":\"<q>body</q>\"},{\"insert\":\"<p></p>\"},{\"insert\":{\"count\":2}},{\"insert\":\"<b class=\\\"wide\\\">x</b><u>inside</u><b class=\\\"wide\\\">y</b>\",\"attributes\":{\"mark\":{\"k\":1}}},{\"insert\":\"😀b\",\"attributes\":{\"color\":\"blue\",\"bold\":true}}]", "a😀b", 11, "[3,6]|{\"childListChanged\":true,\"attributesChanged\":[],\"delta\":[{\"insert\":[\"elem\"]}],\"keys\":{}}", "013fee0500060104726f6f7404626f6c64047472756584ee0500016184ee050105f09f98806286ee050404626f6c64046e756c6cc6ee0501ee050204626f6c64046e756c6cc7ee0506ee050201c6ee0507ee050204626f6c6404747275652800ee050704666c6167017d01c6ee0507ee050805636f6c6f72052272656422c7ee050aee050800c6ee050bee050805636f6c6f72046e756c6c0800ee050b027d01770178c7ee0508ee0502020400ee050f017584ee05100176c6ee0510ee0511066974616c69630474727565c7ee0512ee051101c6ee0513ee0511066974616c6963046e756c6c2800ee0513016e017d09c4ee0513ee0514017a46ee051009756e6465726c696e65047472756586ee051109756e6465726c696e65046e756c6c46ee050005636f6c6f720622626c75652286ee050505636f6c6f72046e756c6cc6ee050fee050205636f6c6f72046e756c6cc6ee051bee050204626f6c64046e756c6cc7ee051cee0502030151c6ee051dee050205636f6c6f720622626c756522c6ee051eee050204626f6c6404747275650700ee051d060400ee052004626f6479c7ee051dee051e040700ee0525030150c7ee0525ee051e050563686172742800ee052705636f756e74017d02c6ee0527ee051e046d61726b077b226b223a317dc7ee0529ee051e06c6ee052aee051e046d61726b046e756c6c0400ee052a017884ee052c017946ee052c0162107b22636c617373223a2277696465227d86ee052d0162046e756c6cc6ee052cee052d01750474727565c6ee0530ee052d0162046e756c6cc7ee0531ee052d02c6ee0532ee052d0175046e756c6cc6ee0533ee052d0162107b22636c617373223a2277696465227d0400ee053206696e73696465c7ee0512ee0513012800ee053b016e017d09c7ee0512ee053b012800ee053d016e017d09c7ee0506ee0507012800ee053f04666c6167017d01c7ee0506ee053f012800ee054104666c6167017d0187ee0518000800ee0543017d0287ee0543020400ee0545047269636887ee054503045350414e0700ee054a060400ee054b04656c656d01ee0507070109020c01130115013b023f02", False, "[{\"insert\":\"u\",\"attributes\":{\"underline\":true}},{\"insert\":{\"n\":9},\"attributes\":{\"underline\":true,\"italic\":true}},{\"insert\":\"z\",\"attributes\":{\"underline\":true,\"italic\":true}},{\"insert\":\"v\",\"attributes\":{\"underline\":true}},{\"insert\":[2]},{\"insert\":\"rich\"},{\"insert\":\"<span>elem</span>\"}]", "[{\"insert\":\"x\",\"attributes\":{\"b\":{\"class\":\"wide\"}}},{\"insert\":\"inside\",\"attributes\":{\"u\":true}},{\"insert\":\"y\",\"attributes\":{\"b\":{\"class\":\"wide\"}}}]")
    position(doc, positions[0], -1, 1, -1, "nested-element-child0")
    position(doc, positions[1], -1, 1, 0, "nested-element-child1")
    position(doc, positions[2], 15, 1, -1, "nested-element-child2")
    position(doc, positions[3], 15, 1, 0, "nested-element-child3")
    position(doc, positions[4], -1, 2, -1, "nested-element-child4")
    position(doc, positions[5], 15, 2, -1, "nested-element-child5")

    var nested_fragment = doc.nested_insert_embed_type(750, text, 7, "xml-fragment")
    checkpoint(doc, "nested-fragment-type", "[{\"insert\":\"a\",\"attributes\":{\"color\":\"blue\",\"bold\":true}},{\"insert\":{\"flag\":1},\"attributes\":{\"color\":\"blue\"}},{\"insert\":[1,\"x\"],\"attributes\":{\"color\":\"blue\"}},{\"insert\":\"uzv\",\"attributes\":{\"color\":\"blue\",\"bold\":true}},{\"insert\":\"<q>body</q>\"},{\"insert\":\"<p></p>\"},{\"insert\":{\"count\":2}},{\"insert\":\"<b class=\\\"wide\\\">x</b><u>inside</u><b class=\\\"wide\\\">y</b>\",\"attributes\":{\"mark\":{\"k\":1}}},{\"insert\":\"😀b\",\"attributes\":{\"color\":\"blue\",\"bold\":true}}]", "a😀b", 11, "[3]|[{\"retain\":7},{\"insert\":\"\"}]", "0140ee0500060104726f6f7404626f6c64047472756584ee0500016184ee050105f09f98806286ee050404626f6c64046e756c6cc6ee0501ee050204626f6c64046e756c6cc7ee0506ee050201c6ee0507ee050204626f6c6404747275652800ee050704666c6167017d01c6ee0507ee050805636f6c6f72052272656422c7ee050aee050800c6ee050bee050805636f6c6f72046e756c6c0800ee050b027d01770178c7ee0508ee0502020400ee050f017584ee05100176c6ee0510ee0511066974616c69630474727565c7ee0512ee051101c6ee0513ee0511066974616c6963046e756c6c2800ee0513016e017d09c4ee0513ee0514017a46ee051009756e6465726c696e65047472756586ee051109756e6465726c696e65046e756c6c46ee050005636f6c6f720622626c75652286ee050505636f6c6f72046e756c6cc6ee050fee050205636f6c6f72046e756c6cc6ee051bee050204626f6c64046e756c6cc7ee051cee0502030151c6ee051dee050205636f6c6f720622626c756522c6ee051eee050204626f6c6404747275650700ee051d060400ee052004626f6479c7ee051dee051e040700ee0525030150c7ee0525ee051e050563686172742800ee052705636f756e74017d02c6ee0527ee051e046d61726b077b226b223a317dc7ee0529ee051e06c6ee052aee051e046d61726b046e756c6c0400ee052a017884ee052c017946ee052c0162107b22636c617373223a2277696465227d86ee052d0162046e756c6cc6ee052cee052d01750474727565c6ee0530ee052d0162046e756c6cc7ee0531ee052d02c6ee0532ee052d0175046e756c6cc6ee0533ee052d0162107b22636c617373223a2277696465227d0400ee053206696e73696465c7ee0512ee0513012800ee053b016e017d09c7ee0512ee053b012800ee053d016e017d09c7ee0506ee0507012800ee053f04666c6167017d01c7ee0506ee053f012800ee054104666c6167017d0187ee0518000800ee0543017d0287ee0543020400ee0545047269636887ee054503045350414e0700ee054a060400ee054b04656c656d87ee054a0401ee0507070109020c01130115013b023f02", False, "[{\"insert\":\"u\",\"attributes\":{\"underline\":true}},{\"insert\":{\"n\":9},\"attributes\":{\"underline\":true,\"italic\":true}},{\"insert\":\"z\",\"attributes\":{\"underline\":true,\"italic\":true}},{\"insert\":\"v\",\"attributes\":{\"underline\":true}},{\"insert\":[2]},{\"insert\":\"rich\"},{\"insert\":\"<span>elem</span>\"},{\"insert\":\"\"}]", "[{\"insert\":\"x\",\"attributes\":{\"b\":{\"class\":\"wide\"}}},{\"insert\":\"inside\",\"attributes\":{\"u\":true}},{\"insert\":\"y\",\"attributes\":{\"b\":{\"class\":\"wide\"}}}]")
    position(doc, positions[0], -1, 1, -1, "nested-fragment-type0")
    position(doc, positions[1], -1, 1, 0, "nested-fragment-type1")
    position(doc, positions[2], 15, 1, -1, "nested-fragment-type2")
    position(doc, positions[3], 15, 1, 0, "nested-fragment-type3")
    position(doc, positions[4], -1, 2, -1, "nested-fragment-type4")
    position(doc, positions[5], 15, 2, -1, "nested-fragment-type5")

    _ = doc.nested_insert_xml_element(750, nested_fragment, 0, "B")
    checkpoint(doc, "nested-fragment-child", "[{\"insert\":\"a\",\"attributes\":{\"color\":\"blue\",\"bold\":true}},{\"insert\":{\"flag\":1},\"attributes\":{\"color\":\"blue\"}},{\"insert\":[1,\"x\"],\"attributes\":{\"color\":\"blue\"}},{\"insert\":\"uzv\",\"attributes\":{\"color\":\"blue\",\"bold\":true}},{\"insert\":\"<q>body</q>\"},{\"insert\":\"<p></p>\"},{\"insert\":{\"count\":2}},{\"insert\":\"<b class=\\\"wide\\\">x</b><u>inside</u><b class=\\\"wide\\\">y</b>\",\"attributes\":{\"mark\":{\"k\":1}}},{\"insert\":\"😀b\",\"attributes\":{\"color\":\"blue\",\"bold\":true}}]", "a😀b", 11, "[3,7]|{\"childListChanged\":true,\"attributesChanged\":[],\"delta\":[{\"insert\":[\"<b></b>\"]}],\"keys\":{}}", "0141ee0500060104726f6f7404626f6c64047472756584ee0500016184ee050105f09f98806286ee050404626f6c64046e756c6cc6ee0501ee050204626f6c64046e756c6cc7ee0506ee050201c6ee0507ee050204626f6c6404747275652800ee050704666c6167017d01c6ee0507ee050805636f6c6f72052272656422c7ee050aee050800c6ee050bee050805636f6c6f72046e756c6c0800ee050b027d01770178c7ee0508ee0502020400ee050f017584ee05100176c6ee0510ee0511066974616c69630474727565c7ee0512ee051101c6ee0513ee0511066974616c6963046e756c6c2800ee0513016e017d09c4ee0513ee0514017a46ee051009756e6465726c696e65047472756586ee051109756e6465726c696e65046e756c6c46ee050005636f6c6f720622626c75652286ee050505636f6c6f72046e756c6cc6ee050fee050205636f6c6f72046e756c6cc6ee051bee050204626f6c64046e756c6cc7ee051cee0502030151c6ee051dee050205636f6c6f720622626c756522c6ee051eee050204626f6c6404747275650700ee051d060400ee052004626f6479c7ee051dee051e040700ee0525030150c7ee0525ee051e050563686172742800ee052705636f756e74017d02c6ee0527ee051e046d61726b077b226b223a317dc7ee0529ee051e06c6ee052aee051e046d61726b046e756c6c0400ee052a017884ee052c017946ee052c0162107b22636c617373223a2277696465227d86ee052d0162046e756c6cc6ee052cee052d01750474727565c6ee0530ee052d0162046e756c6cc7ee0531ee052d02c6ee0532ee052d0175046e756c6cc6ee0533ee052d0162107b22636c617373223a2277696465227d0400ee053206696e73696465c7ee0512ee0513012800ee053b016e017d09c7ee0512ee053b012800ee053d016e017d09c7ee0506ee0507012800ee053f04666c6167017d01c7ee0506ee053f012800ee054104666c6167017d0187ee0518000800ee0543017d0287ee0543020400ee0545047269636887ee054503045350414e0700ee054a060400ee054b04656c656d87ee054a040700ee055003014201ee0507070109020c01130115013b023f02", False, "[{\"insert\":\"u\",\"attributes\":{\"underline\":true}},{\"insert\":{\"n\":9},\"attributes\":{\"underline\":true,\"italic\":true}},{\"insert\":\"z\",\"attributes\":{\"underline\":true,\"italic\":true}},{\"insert\":\"v\",\"attributes\":{\"underline\":true}},{\"insert\":[2]},{\"insert\":\"rich\"},{\"insert\":\"<span>elem</span>\"},{\"insert\":\"<b></b>\"}]", "[{\"insert\":\"x\",\"attributes\":{\"b\":{\"class\":\"wide\"}}},{\"insert\":\"inside\",\"attributes\":{\"u\":true}},{\"insert\":\"y\",\"attributes\":{\"b\":{\"class\":\"wide\"}}}]")
    position(doc, positions[0], -1, 1, -1, "nested-fragment-child0")
    position(doc, positions[1], -1, 1, 0, "nested-fragment-child1")
    position(doc, positions[2], 15, 1, -1, "nested-fragment-child2")
    position(doc, positions[3], 15, 1, 0, "nested-fragment-child3")
    position(doc, positions[4], -1, 2, -1, "nested-fragment-child4")
    position(doc, positions[5], 15, 2, -1, "nested-fragment-child5")

    var nested_hook = doc.nested_insert_embed_type(750, text, 8, "xml-hook", name="widget")
    checkpoint(doc, "nested-hook-type", "[{\"insert\":\"a\",\"attributes\":{\"color\":\"blue\",\"bold\":true}},{\"insert\":{\"flag\":1},\"attributes\":{\"color\":\"blue\"}},{\"insert\":[1,\"x\"],\"attributes\":{\"color\":\"blue\"}},{\"insert\":\"uzv\",\"attributes\":{\"color\":\"blue\",\"bold\":true}},{\"insert\":\"<q>body</q>\"},{\"insert\":\"<p></p>\"},{\"insert\":{\"count\":2}},{\"insert\":\"<b class=\\\"wide\\\">x</b><u>inside</u><b class=\\\"wide\\\">y</b>\",\"attributes\":{\"mark\":{\"k\":1}}},{\"insert\":\"😀b\",\"attributes\":{\"color\":\"blue\",\"bold\":true}}]", "a😀b", 11, "[3]|[{\"retain\":8},{\"insert\":{}}]", "0142ee0500060104726f6f7404626f6c64047472756584ee0500016184ee050105f09f98806286ee050404626f6c64046e756c6cc6ee0501ee050204626f6c64046e756c6cc7ee0506ee050201c6ee0507ee050204626f6c6404747275652800ee050704666c6167017d01c6ee0507ee050805636f6c6f72052272656422c7ee050aee050800c6ee050bee050805636f6c6f72046e756c6c0800ee050b027d01770178c7ee0508ee0502020400ee050f017584ee05100176c6ee0510ee0511066974616c69630474727565c7ee0512ee051101c6ee0513ee0511066974616c6963046e756c6c2800ee0513016e017d09c4ee0513ee0514017a46ee051009756e6465726c696e65047472756586ee051109756e6465726c696e65046e756c6c46ee050005636f6c6f720622626c75652286ee050505636f6c6f72046e756c6cc6ee050fee050205636f6c6f72046e756c6cc6ee051bee050204626f6c64046e756c6cc7ee051cee0502030151c6ee051dee050205636f6c6f720622626c756522c6ee051eee050204626f6c6404747275650700ee051d060400ee052004626f6479c7ee051dee051e040700ee0525030150c7ee0525ee051e050563686172742800ee052705636f756e74017d02c6ee0527ee051e046d61726b077b226b223a317dc7ee0529ee051e06c6ee052aee051e046d61726b046e756c6c0400ee052a017884ee052c017946ee052c0162107b22636c617373223a2277696465227d86ee052d0162046e756c6cc6ee052cee052d01750474727565c6ee0530ee052d0162046e756c6cc7ee0531ee052d02c6ee0532ee052d0175046e756c6cc6ee0533ee052d0162107b22636c617373223a2277696465227d0400ee053206696e73696465c7ee0512ee0513012800ee053b016e017d09c7ee0512ee053b012800ee053d016e017d09c7ee0506ee0507012800ee053f04666c6167017d01c7ee0506ee053f012800ee054104666c6167017d0187ee0518000800ee0543017d0287ee0543020400ee0545047269636887ee054503045350414e0700ee054a060400ee054b04656c656d87ee054a040700ee055003014287ee0550050677696467657401ee0507070109020c01130115013b023f02", False, "[{\"insert\":\"u\",\"attributes\":{\"underline\":true}},{\"insert\":{\"n\":9},\"attributes\":{\"underline\":true,\"italic\":true}},{\"insert\":\"z\",\"attributes\":{\"underline\":true,\"italic\":true}},{\"insert\":\"v\",\"attributes\":{\"underline\":true}},{\"insert\":[2]},{\"insert\":\"rich\"},{\"insert\":\"<span>elem</span>\"},{\"insert\":\"<b></b>\"},{\"insert\":{}}]", "[{\"insert\":\"x\",\"attributes\":{\"b\":{\"class\":\"wide\"}}},{\"insert\":\"inside\",\"attributes\":{\"u\":true}},{\"insert\":\"y\",\"attributes\":{\"b\":{\"class\":\"wide\"}}}]")
    position(doc, positions[0], -1, 1, -1, "nested-hook-type0")
    position(doc, positions[1], -1, 1, 0, "nested-hook-type1")
    position(doc, positions[2], 15, 1, -1, "nested-hook-type2")
    position(doc, positions[3], 15, 1, 0, "nested-hook-type3")
    position(doc, positions[4], -1, 2, -1, "nested-hook-type4")
    position(doc, positions[5], 15, 2, -1, "nested-hook-type5")

    doc.nested_map_set(750, nested_hook, "kind", any_string("demo"))
    checkpoint(doc, "nested-hook-child", "[{\"insert\":\"a\",\"attributes\":{\"color\":\"blue\",\"bold\":true}},{\"insert\":{\"flag\":1},\"attributes\":{\"color\":\"blue\"}},{\"insert\":[1,\"x\"],\"attributes\":{\"color\":\"blue\"}},{\"insert\":\"uzv\",\"attributes\":{\"color\":\"blue\",\"bold\":true}},{\"insert\":\"<q>body</q>\"},{\"insert\":\"<p></p>\"},{\"insert\":{\"count\":2}},{\"insert\":\"<b class=\\\"wide\\\">x</b><u>inside</u><b class=\\\"wide\\\">y</b>\",\"attributes\":{\"mark\":{\"k\":1}}},{\"insert\":\"😀b\",\"attributes\":{\"color\":\"blue\",\"bold\":true}}]", "a😀b", 11, "[3,8]|{\"kind\":{\"action\":\"add\"}}", "0143ee0500060104726f6f7404626f6c64047472756584ee0500016184ee050105f09f98806286ee050404626f6c64046e756c6cc6ee0501ee050204626f6c64046e756c6cc7ee0506ee050201c6ee0507ee050204626f6c6404747275652800ee050704666c6167017d01c6ee0507ee050805636f6c6f72052272656422c7ee050aee050800c6ee050bee050805636f6c6f72046e756c6c0800ee050b027d01770178c7ee0508ee0502020400ee050f017584ee05100176c6ee0510ee0511066974616c69630474727565c7ee0512ee051101c6ee0513ee0511066974616c6963046e756c6c2800ee0513016e017d09c4ee0513ee0514017a46ee051009756e6465726c696e65047472756586ee051109756e6465726c696e65046e756c6c46ee050005636f6c6f720622626c75652286ee050505636f6c6f72046e756c6cc6ee050fee050205636f6c6f72046e756c6cc6ee051bee050204626f6c64046e756c6cc7ee051cee0502030151c6ee051dee050205636f6c6f720622626c756522c6ee051eee050204626f6c6404747275650700ee051d060400ee052004626f6479c7ee051dee051e040700ee0525030150c7ee0525ee051e050563686172742800ee052705636f756e74017d02c6ee0527ee051e046d61726b077b226b223a317dc7ee0529ee051e06c6ee052aee051e046d61726b046e756c6c0400ee052a017884ee052c017946ee052c0162107b22636c617373223a2277696465227d86ee052d0162046e756c6cc6ee052cee052d01750474727565c6ee0530ee052d0162046e756c6cc7ee0531ee052d02c6ee0532ee052d0175046e756c6cc6ee0533ee052d0162107b22636c617373223a2277696465227d0400ee053206696e73696465c7ee0512ee0513012800ee053b016e017d09c7ee0512ee053b012800ee053d016e017d09c7ee0506ee0507012800ee053f04666c6167017d01c7ee0506ee053f012800ee054104666c6167017d0187ee0518000800ee0543017d0287ee0543020400ee0545047269636887ee054503045350414e0700ee054a060400ee054b04656c656d87ee054a040700ee055003014287ee055005067769646765742800ee0552046b696e6401770464656d6f01ee0507070109020c01130115013b023f02", False, "[{\"insert\":\"u\",\"attributes\":{\"underline\":true}},{\"insert\":{\"n\":9},\"attributes\":{\"underline\":true,\"italic\":true}},{\"insert\":\"z\",\"attributes\":{\"underline\":true,\"italic\":true}},{\"insert\":\"v\",\"attributes\":{\"underline\":true}},{\"insert\":[2]},{\"insert\":\"rich\"},{\"insert\":\"<span>elem</span>\"},{\"insert\":\"<b></b>\"},{\"insert\":{\"kind\":\"demo\"}}]", "[{\"insert\":\"x\",\"attributes\":{\"b\":{\"class\":\"wide\"}}},{\"insert\":\"inside\",\"attributes\":{\"u\":true}},{\"insert\":\"y\",\"attributes\":{\"b\":{\"class\":\"wide\"}}}]")
    position(doc, positions[0], -1, 1, -1, "nested-hook-child0")
    position(doc, positions[1], -1, 1, 0, "nested-hook-child1")
    position(doc, positions[2], 15, 1, -1, "nested-hook-child2")
    position(doc, positions[3], 15, 1, 0, "nested-hook-child3")
    position(doc, positions[4], -1, 2, -1, "nested-hook-child4")
    position(doc, positions[5], 15, 2, -1, "nested-hook-child5")

    var nested_xml_text = doc.nested_insert_embed_type(750, text, 9, "xml-text")
    checkpoint(doc, "nested-xml-text-type", "[{\"insert\":\"a\",\"attributes\":{\"color\":\"blue\",\"bold\":true}},{\"insert\":{\"flag\":1},\"attributes\":{\"color\":\"blue\"}},{\"insert\":[1,\"x\"],\"attributes\":{\"color\":\"blue\"}},{\"insert\":\"uzv\",\"attributes\":{\"color\":\"blue\",\"bold\":true}},{\"insert\":\"<q>body</q>\"},{\"insert\":\"<p></p>\"},{\"insert\":{\"count\":2}},{\"insert\":\"<b class=\\\"wide\\\">x</b><u>inside</u><b class=\\\"wide\\\">y</b>\",\"attributes\":{\"mark\":{\"k\":1}}},{\"insert\":\"😀b\",\"attributes\":{\"color\":\"blue\",\"bold\":true}}]", "a😀b", 11, "[3]|[{\"retain\":9},{\"insert\":\"\"}]", "0144ee0500060104726f6f7404626f6c64047472756584ee0500016184ee050105f09f98806286ee050404626f6c64046e756c6cc6ee0501ee050204626f6c64046e756c6cc7ee0506ee050201c6ee0507ee050204626f6c6404747275652800ee050704666c6167017d01c6ee0507ee050805636f6c6f72052272656422c7ee050aee050800c6ee050bee050805636f6c6f72046e756c6c0800ee050b027d01770178c7ee0508ee0502020400ee050f017584ee05100176c6ee0510ee0511066974616c69630474727565c7ee0512ee051101c6ee0513ee0511066974616c6963046e756c6c2800ee0513016e017d09c4ee0513ee0514017a46ee051009756e6465726c696e65047472756586ee051109756e6465726c696e65046e756c6c46ee050005636f6c6f720622626c75652286ee050505636f6c6f72046e756c6cc6ee050fee050205636f6c6f72046e756c6cc6ee051bee050204626f6c64046e756c6cc7ee051cee0502030151c6ee051dee050205636f6c6f720622626c756522c6ee051eee050204626f6c6404747275650700ee051d060400ee052004626f6479c7ee051dee051e040700ee0525030150c7ee0525ee051e050563686172742800ee052705636f756e74017d02c6ee0527ee051e046d61726b077b226b223a317dc7ee0529ee051e06c6ee052aee051e046d61726b046e756c6c0400ee052a017884ee052c017946ee052c0162107b22636c617373223a2277696465227d86ee052d0162046e756c6cc6ee052cee052d01750474727565c6ee0530ee052d0162046e756c6cc7ee0531ee052d02c6ee0532ee052d0175046e756c6cc6ee0533ee052d0162107b22636c617373223a2277696465227d0400ee053206696e73696465c7ee0512ee0513012800ee053b016e017d09c7ee0512ee053b012800ee053d016e017d09c7ee0506ee0507012800ee053f04666c6167017d01c7ee0506ee053f012800ee054104666c6167017d0187ee0518000800ee0543017d0287ee0543020400ee0545047269636887ee054503045350414e0700ee054a060400ee054b04656c656d87ee054a040700ee055003014287ee055005067769646765742800ee0552046b696e6401770464656d6f87ee05520601ee0507070109020c01130115013b023f02", False, "[{\"insert\":\"u\",\"attributes\":{\"underline\":true}},{\"insert\":{\"n\":9},\"attributes\":{\"underline\":true,\"italic\":true}},{\"insert\":\"z\",\"attributes\":{\"underline\":true,\"italic\":true}},{\"insert\":\"v\",\"attributes\":{\"underline\":true}},{\"insert\":[2]},{\"insert\":\"rich\"},{\"insert\":\"<span>elem</span>\"},{\"insert\":\"<b></b>\"},{\"insert\":{\"kind\":\"demo\"}},{\"insert\":\"\"}]", "[{\"insert\":\"x\",\"attributes\":{\"b\":{\"class\":\"wide\"}}},{\"insert\":\"inside\",\"attributes\":{\"u\":true}},{\"insert\":\"y\",\"attributes\":{\"b\":{\"class\":\"wide\"}}}]")
    position(doc, positions[0], -1, 1, -1, "nested-xml-text-type0")
    position(doc, positions[1], -1, 1, 0, "nested-xml-text-type1")
    position(doc, positions[2], 15, 1, -1, "nested-xml-text-type2")
    position(doc, positions[3], 15, 1, 0, "nested-xml-text-type3")
    position(doc, positions[4], -1, 2, -1, "nested-xml-text-type4")
    position(doc, positions[5], 15, 2, -1, "nested-xml-text-type5")

    doc.nested_insert(750, nested_xml_text, 0, "bold")
    checkpoint(doc, "nested-xml-text-child", "[{\"insert\":\"a\",\"attributes\":{\"color\":\"blue\",\"bold\":true}},{\"insert\":{\"flag\":1},\"attributes\":{\"color\":\"blue\"}},{\"insert\":[1,\"x\"],\"attributes\":{\"color\":\"blue\"}},{\"insert\":\"uzv\",\"attributes\":{\"color\":\"blue\",\"bold\":true}},{\"insert\":\"<q>body</q>\"},{\"insert\":\"<p></p>\"},{\"insert\":{\"count\":2}},{\"insert\":\"<b class=\\\"wide\\\">x</b><u>inside</u><b class=\\\"wide\\\">y</b>\",\"attributes\":{\"mark\":{\"k\":1}}},{\"insert\":\"😀b\",\"attributes\":{\"color\":\"blue\",\"bold\":true}}]", "a😀b", 11, "[3,9]|[{\"insert\":\"bold\"}]", "0145ee0500060104726f6f7404626f6c64047472756584ee0500016184ee050105f09f98806286ee050404626f6c64046e756c6cc6ee0501ee050204626f6c64046e756c6cc7ee0506ee050201c6ee0507ee050204626f6c6404747275652800ee050704666c6167017d01c6ee0507ee050805636f6c6f72052272656422c7ee050aee050800c6ee050bee050805636f6c6f72046e756c6c0800ee050b027d01770178c7ee0508ee0502020400ee050f017584ee05100176c6ee0510ee0511066974616c69630474727565c7ee0512ee051101c6ee0513ee0511066974616c6963046e756c6c2800ee0513016e017d09c4ee0513ee0514017a46ee051009756e6465726c696e65047472756586ee051109756e6465726c696e65046e756c6c46ee050005636f6c6f720622626c75652286ee050505636f6c6f72046e756c6cc6ee050fee050205636f6c6f72046e756c6cc6ee051bee050204626f6c64046e756c6cc7ee051cee0502030151c6ee051dee050205636f6c6f720622626c756522c6ee051eee050204626f6c6404747275650700ee051d060400ee052004626f6479c7ee051dee051e040700ee0525030150c7ee0525ee051e050563686172742800ee052705636f756e74017d02c6ee0527ee051e046d61726b077b226b223a317dc7ee0529ee051e06c6ee052aee051e046d61726b046e756c6c0400ee052a017884ee052c017946ee052c0162107b22636c617373223a2277696465227d86ee052d0162046e756c6cc6ee052cee052d01750474727565c6ee0530ee052d0162046e756c6cc7ee0531ee052d02c6ee0532ee052d0175046e756c6cc6ee0533ee052d0162107b22636c617373223a2277696465227d0400ee053206696e73696465c7ee0512ee0513012800ee053b016e017d09c7ee0512ee053b012800ee053d016e017d09c7ee0506ee0507012800ee053f04666c6167017d01c7ee0506ee053f012800ee054104666c6167017d0187ee0518000800ee0543017d0287ee0543020400ee0545047269636887ee054503045350414e0700ee054a060400ee054b04656c656d87ee054a040700ee055003014287ee055005067769646765742800ee0552046b696e6401770464656d6f87ee0552060400ee055404626f6c6401ee0507070109020c01130115013b023f02", False, "[{\"insert\":\"u\",\"attributes\":{\"underline\":true}},{\"insert\":{\"n\":9},\"attributes\":{\"underline\":true,\"italic\":true}},{\"insert\":\"z\",\"attributes\":{\"underline\":true,\"italic\":true}},{\"insert\":\"v\",\"attributes\":{\"underline\":true}},{\"insert\":[2]},{\"insert\":\"rich\"},{\"insert\":\"<span>elem</span>\"},{\"insert\":\"<b></b>\"},{\"insert\":{\"kind\":\"demo\"}},{\"insert\":\"bold\"}]", "[{\"insert\":\"x\",\"attributes\":{\"b\":{\"class\":\"wide\"}}},{\"insert\":\"inside\",\"attributes\":{\"u\":true}},{\"insert\":\"y\",\"attributes\":{\"b\":{\"class\":\"wide\"}}}]")
    position(doc, positions[0], -1, 1, -1, "nested-xml-text-child0")
    position(doc, positions[1], -1, 1, 0, "nested-xml-text-child1")
    position(doc, positions[2], 15, 1, -1, "nested-xml-text-child2")
    position(doc, positions[3], 15, 1, 0, "nested-xml-text-child3")
    position(doc, positions[4], -1, 2, -1, "nested-xml-text-child4")
    position(doc, positions[5], 15, 2, -1, "nested-xml-text-child5")

    doc.nested_format_range(750, nested_xml_text, 0, 4, "i", "true")
    checkpoint(doc, "nested-xml-text-format", "[{\"insert\":\"a\",\"attributes\":{\"color\":\"blue\",\"bold\":true}},{\"insert\":{\"flag\":1},\"attributes\":{\"color\":\"blue\"}},{\"insert\":[1,\"x\"],\"attributes\":{\"color\":\"blue\"}},{\"insert\":\"uzv\",\"attributes\":{\"color\":\"blue\",\"bold\":true}},{\"insert\":\"<q>body</q>\"},{\"insert\":\"<p></p>\"},{\"insert\":{\"count\":2}},{\"insert\":\"<b class=\\\"wide\\\">x</b><u>inside</u><b class=\\\"wide\\\">y</b>\",\"attributes\":{\"mark\":{\"k\":1}}},{\"insert\":\"😀b\",\"attributes\":{\"color\":\"blue\",\"bold\":true}}]", "a😀b", 11, "[3,9]|[{\"retain\":4,\"attributes\":{\"i\":true}}]", "0147ee0500060104726f6f7404626f6c64047472756584ee0500016184ee050105f09f98806286ee050404626f6c64046e756c6cc6ee0501ee050204626f6c64046e756c6cc7ee0506ee050201c6ee0507ee050204626f6c6404747275652800ee050704666c6167017d01c6ee0507ee050805636f6c6f72052272656422c7ee050aee050800c6ee050bee050805636f6c6f72046e756c6c0800ee050b027d01770178c7ee0508ee0502020400ee050f017584ee05100176c6ee0510ee0511066974616c69630474727565c7ee0512ee051101c6ee0513ee0511066974616c6963046e756c6c2800ee0513016e017d09c4ee0513ee0514017a46ee051009756e6465726c696e65047472756586ee051109756e6465726c696e65046e756c6c46ee050005636f6c6f720622626c75652286ee050505636f6c6f72046e756c6cc6ee050fee050205636f6c6f72046e756c6cc6ee051bee050204626f6c64046e756c6cc7ee051cee0502030151c6ee051dee050205636f6c6f720622626c756522c6ee051eee050204626f6c6404747275650700ee051d060400ee052004626f6479c7ee051dee051e040700ee0525030150c7ee0525ee051e050563686172742800ee052705636f756e74017d02c6ee0527ee051e046d61726b077b226b223a317dc7ee0529ee051e06c6ee052aee051e046d61726b046e756c6c0400ee052a017884ee052c017946ee052c0162107b22636c617373223a2277696465227d86ee052d0162046e756c6cc6ee052cee052d01750474727565c6ee0530ee052d0162046e756c6cc7ee0531ee052d02c6ee0532ee052d0175046e756c6cc6ee0533ee052d0162107b22636c617373223a2277696465227d0400ee053206696e73696465c7ee0512ee0513012800ee053b016e017d09c7ee0512ee053b012800ee053d016e017d09c7ee0506ee0507012800ee053f04666c6167017d01c7ee0506ee053f012800ee054104666c6167017d0187ee0518000800ee0543017d0287ee0543020400ee0545047269636887ee054503045350414e0700ee054a060400ee054b04656c656d87ee054a040700ee055003014287ee055005067769646765742800ee0552046b696e6401770464656d6f87ee0552060400ee055404626f6c6446ee05550169047472756586ee05580169046e756c6c01ee0507070109020c01130115013b023f02", False, "[{\"insert\":\"u\",\"attributes\":{\"underline\":true}},{\"insert\":{\"n\":9},\"attributes\":{\"underline\":true,\"italic\":true}},{\"insert\":\"z\",\"attributes\":{\"underline\":true,\"italic\":true}},{\"insert\":\"v\",\"attributes\":{\"underline\":true}},{\"insert\":[2]},{\"insert\":\"rich\"},{\"insert\":\"<span>elem</span>\"},{\"insert\":\"<b></b>\"},{\"insert\":{\"kind\":\"demo\"}},{\"insert\":\"<i>bold</i>\"}]", "[{\"insert\":\"x\",\"attributes\":{\"b\":{\"class\":\"wide\"}}},{\"insert\":\"inside\",\"attributes\":{\"u\":true}},{\"insert\":\"y\",\"attributes\":{\"b\":{\"class\":\"wide\"}}}]")
    position(doc, positions[0], -1, 1, -1, "nested-xml-text-format0")
    position(doc, positions[1], -1, 1, 0, "nested-xml-text-format1")
    position(doc, positions[2], 15, 1, -1, "nested-xml-text-format2")
    position(doc, positions[3], 15, 1, 0, "nested-xml-text-format3")
    position(doc, positions[4], -1, 2, -1, "nested-xml-text-format4")
    position(doc, positions[5], 15, 2, -1, "nested-xml-text-format5")

    var mapped_target = doc.embed_type(1)
    var restored = doc.store.follow_redone(750, mapped)
    check(mapped_target.client == restored.client and mapped_target.clock == restored.clock, "read restored root typed embed")
    var nested_target = doc.nested_embed_type(750, text, 1)
    restored = doc.store.follow_redone(750, nested)
    check(nested_target.client == restored.client and nested_target.clock == restored.clock, "read restored nested typed embed")
    check(doc.embed_type(2).clock == array, "read array typed embed")
    check(doc.embed_type(3).clock == text, "read text typed embed")
    check(doc.embed_type(4).clock == element, "read XML element typed embed")
    check(doc.embed_type(5).clock == fragment, "read XML fragment typed embed")
    check(doc.embed_type(6).clock == hook, "read XML hook typed embed")
    check(doc.embed_type(7).clock == xml, "read XML text typed embed")



def check_invalid() raises:
    for scenario in range(7):
        var doc = Doc(780, "root", "text", gc=False)
        doc.insert(0, "ab")
        manager(doc, 0)
        var before = doc.encode_update()
        var rejected = False
        try:
            if scenario == 0:
                _ = doc.insert_embed_type(-1, "map")
            elif scenario == 1:
                _ = doc.insert_embed_type(3, "map")
            elif scenario == 2:
                _ = doc.insert_embed_type(1, "missing")
            elif scenario == 3:
                _ = doc.insert_embed_type(1, "map", "[]")
            elif scenario == 4:
                _ = doc.insert_embed_type(1, "map", "{bad")
            elif scenario == 5:
                _ = doc.embed_type(0)
            else:
                _ = doc.embed_type(2)
        except:
            rejected = True
        check(rejected, "invalid root typed operation " + String(scenario))
        check(bytes_equal(before, doc.encode_update()), "invalid root operation changed state")
        check(len(doc.undo.undo_stack) == 0, "invalid root operation captured undo")
    for scenario in range(9):
        var doc = Doc(781, "root", "array", gc=False)
        var text = doc.insert_type(0, "text")
        var mapped = doc.insert_type(1, "map")
        doc.nested_insert(781, text, 0, "ab")
        if scenario == 8:
            doc.delete(0, 1)
        manager(doc, 0)
        var before = doc.encode_update()
        var rejected = False
        try:
            if scenario == 0:
                _ = doc.insert_embed_type(0, "map")
            elif scenario == 1:
                _ = doc.nested_insert_embed_type(781, mapped, 0, "map")
            elif scenario == 2:
                _ = doc.nested_insert_embed_type(781, 999, 0, "map")
            elif scenario == 3:
                _ = doc.nested_insert_embed_type(781, text, -1, "map")
            elif scenario == 4:
                _ = doc.nested_insert_embed_type(781, text, 3, "map")
            elif scenario == 5:
                _ = doc.nested_embed_type(781, text, 0)
            elif scenario == 6:
                _ = doc.nested_embed_type(781, mapped, 0)
            elif scenario == 7:
                doc.nested_format_range(781, text, 1, 2, "bold", "true")
            else:
                _ = doc.nested_insert_embed_type(781, text, 0, "map")
        except:
            rejected = True
        check(rejected, "invalid nested typed operation " + String(scenario))
        check(bytes_equal(before, doc.encode_update()), "invalid nested operation changed state")
        check(len(doc.undo.undo_stack) == 0, "invalid nested operation captured undo")


def check_array_behavior() raises:
    var doc = Doc(782, "root", "array", gc=False)
    var mapped = doc.insert_type(0, "map")
    doc.nested_map_set(782, mapped, "n", any_int(1))
    var array = doc.insert_type(1, "array")
    var text = doc.nested_insert_type(782, array, 0, "text")
    doc.nested_insert(782, text, 0, "ab")
    var child = doc.nested_insert_embed_type(782, text, 1, "map")
    doc.nested_map_set(782, child, "n", any_int(2))
    check(doc.to_json() == "[{\"n\":1},[\"ab\"]]", "array API preserves text JSON")
    check(nested_to_delta(doc, 782, text) == "[{\"insert\":\"a\"},{\"insert\":{\"n\":2}},{\"insert\":\"b\"}]", "array-contained text typed embed")
    check(doc.nested_text_length(782, text) == 3, "array-contained text length")
    doc.select_root("other", "text")
    doc.insert(0, "other")
    _ = doc.nested_insert_embed_type(782, text, 3, "array")
    check(doc.to_string() == "other", "nested typed edit preserves selected root")
    check(doc.nested_embed_type(782, text, 3).root == "root", "nested typed target resolves actual root")
    check(doc.nested_text_length(782, text) == 4, "nested typed edit across root selection")
    doc.select_root("root", "array")
    check(doc.to_json() == "[{\"n\":1},[\"ab\"]]", "array API after cross-root nested edit")


def check_gc_undo() raises:
    var doc = Doc(783, "root", "text")
    var mapped = doc.insert_embed_type(0, "map")
    var body = doc.nested_map_set_type(783, mapped, "body", "text")
    doc.nested_insert(783, body, 0, "note")
    doc.nested_format_range(783, body, 0, 4, "b", "true")
    manager(doc, 0)
    doc.delete(0, 1)
    check(doc.visible_length() == 0, "GC typed delete")
    undo(doc)
    check(to_delta(doc) == "[{\"insert\":{\"body\":\"note\"}}]", "GC typed undo content")
    var restored = doc.store.follow_redone(783, body)
    check(nested_to_delta(doc, restored.client, restored.clock) == "[{\"insert\":\"note\",\"attributes\":{\"b\":true}}]", "GC typed undo rich descendant")
    redo(doc)
    check(doc.visible_length() == 0, "GC typed redo")
    undo(doc)
    restored = doc.store.follow_redone(783, body)
    check(nested_to_delta(doc, restored.client, restored.clock) == "[{\"insert\":\"note\",\"attributes\":{\"b\":true}}]", "GC typed undo again rich descendant")


def check_delete_gap() raises:
    for scenario in range(3):
        var client = 784 + scenario
        var doc = Doc(client, "root", "text" if scenario == 0 else "array", gc=False)
        var parent = -1
        if scenario == 0:
            doc.insert(0, "ab")
            _ = doc.insert_embed_type(1, "map", "{\"b\":true}")
        else:
            parent = doc.insert_type(0, "text" if scenario == 1 else "xml-text")
            doc.nested_insert(client, parent, 0, "ab")
            _ = doc.nested_insert_embed_type(client, parent, 1, "map", "{\"b\":true}")
        var before = to_delta(doc) if scenario == 0 else nested_to_delta(doc, client, parent)
        check(before == "[{\"insert\":\"a\"},{\"insert\":{},\"attributes\":{\"b\":true}},{\"insert\":\"b\"}]", "isolated typed format before delete")
        manager(doc, 0)
        if scenario == 0:
            doc.delete(1, 1)
        else:
            doc.nested_delete(client, parent, 1, 1)
        var after = to_delta(doc) if scenario == 0 else nested_to_delta(doc, client, parent)
        check(after == "[{\"insert\":\"ab\"}]", "isolated typed format deletion gap: " + after)
        if scenario == 0:
            check(to_hex(doc.encode_update()) == "0105900600040104726f6f740161849006000162c690060090060101620474727565c790060290060101c69006039006010162046e756c6c019006010203", "isolated typed gap v1 " + String(scenario) + ": " + to_hex(doc.encode_update()))
            check(to_hex(doc.encode_update_v2()) == "0002000203d00c060401000402030201000904008400c600c700c60c08726f6f74616262620441020101010100010500787e019006010202", "isolated typed gap v2 " + String(scenario) + ": " + to_hex(doc.encode_update_v2()))
        elif scenario == 1:
            check(to_hex(doc.encode_update()) == "0106910600070104726f6f740204009106000161849106010162c691060191060201620474727565c791060391060201c69106049106020162046e756c6c019106010303", "isolated typed gap v1 " + String(scenario) + ": " + to_hex(doc.encode_update()))
            check(to_hex(doc.encode_update_v2()) == "0002000203d10c07050002000402030401000b070004008400c600c700c60c08726f6f74616262620441020301000002020100010600787e019106010302", "isolated typed gap v2 " + String(scenario) + ": " + to_hex(doc.encode_update_v2()))
        elif scenario == 2:
            check(to_hex(doc.encode_update()) == "0106920600070104726f6f740604009206000161849206010162c692060192060201620474727565c792060392060201c69206049206020162046e756c6c019206010303", "isolated typed gap v1 " + String(scenario) + ": " + to_hex(doc.encode_update()))
            check(to_hex(doc.encode_update_v2()) == "0002000203d20c07050002000402030401000b070004008400c600c700c60c08726f6f74616262620441020301000002060100010600787e019206010302", "isolated typed gap v2 " + String(scenario) + ": " + to_hex(doc.encode_update_v2()))
        undo(doc)
        after = to_delta(doc) if scenario == 0 else nested_to_delta(doc, client, parent)
        check(after == before, "isolated typed format undo")
        redo(doc)
        after = to_delta(doc) if scenario == 0 else nested_to_delta(doc, client, parent)
        check(after == "[{\"insert\":\"ab\"}]", "isolated typed format redo gap: " + after)


def main() raises:
    check_local()
    check_invalid()
    check_array_behavior()
    check_gc_undo()
    check_delete_gap()
    print("typed embed tests passed")
