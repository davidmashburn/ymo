from ymo.any import _from_hex
from ymo.doc import Doc, Target
from ymo.tree import first_child, next_sibling, prev_sibling, walk_xml, query_selector, query_selector_all


def verify(doc: Doc) raises:
    var p = Target("x", 91, 0)
    var a = Target("x", 91, 4)
    var c = Target("x", 91, 6)
    var lower = Target("x", 91, 2)
    var hook = Target("x", 91, 3)
    if first_child(doc).value() != p or first_child(doc, p).value() != a:
        raise Error("first child")
    if next_sibling(doc, p).value() != lower or prev_sibling(doc, lower).value() != p:
        raise Error("skip deleted sibling")
    if next_sibling(doc, a).value() != c or prev_sibling(doc, c).value() != a:
        raise Error("nested siblings")
    if prev_sibling(doc, p) or next_sibling(doc, c) or next_sibling(doc, hook):
        raise Error("outside parent")
    if walk_xml(doc) != [p, a, c, lower, hook] or walk_xml(doc, p) != [a, c]:
        raise Error("preorder")
    if query_selector_all(doc, "P") != [p, lower] or query_selector(doc, "p").value() != p:
        raise Error("tag selector")
    if query_selector(doc, "B") or query_selector(doc, "p", p):
        raise Error("deleted or out of scope")


def main() raises:
    var doc = Doc(92, "x", "xml")
    if first_child(doc) or len(walk_xml(doc)):
        raise Error("empty root")
    # Yjs 13.6.33 with a deleted element between P and p, then a hook.
    doc.apply_update(_from_hex("01085b0007010178030150815b0001875b01030170875b020506706c7567696e07005b000604005b040161875b040604005b060163015b010101"))
    verify(doc)
    var peer = Doc(93, "x", "xml")
    peer.apply_update_v2(doc.encode_update_v2())
    verify(peer)
    var nested = doc.nested_insert_xml_fragment(91, 0, 0)
    var tag = Target("x", 92, doc.nested_insert_xml_element(92, nested, 0, "inside"))
    if query_selector(doc, "InSiDe").value() != tag:
        raise Error("filtered descent through fragment")
    doc.delete(0, 1)
    if first_child(doc).value() != Target("x", 91, 2) or query_selector(doc, "inside"):
        raise Error("deleted subtree")
    try:
        _ = next_sibling(doc, Target("other", 91, 2))
    except:
        return
    raise Error("cross-root target")
