"""XML navigation on integrated documents. Results contain stable item IDs."""
from std.collections import List
from ymo.doc import Doc, Target, _collection_target, _position_head, _require_target
from ymo.store import _xml_lower


def _visible(
    doc: Doc, root: String, mut client: Int, mut clock: Int, forward: Bool,
) raises -> Optional[Target]:
    while client >= 0:
        var item = doc.store._get(doc.store._must_start(client, clock))
        if not item.deleted:
            if item.kind != 7:
                raise Error("expected a shared XML child")
            return Target(root, item.client, item.clock)
        client = item.right_client if forward else item.left_client
        clock = item.right_clock if forward else item.left_clock
    return None


def first_child(doc: Doc, parent: Optional[Target] = None) raises -> Optional[Target]:
    var scope = _collection_target(doc, "xml", parent)
    var head = _position_head(doc, scope)
    return _visible(doc, scope.root, head.client, head.clock, True)


def _sibling(doc: Doc, node: Target, forward: Bool) raises -> Optional[Target]:
    _ = _require_target(doc, node)
    if node.is_root():
        return None
    var item = doc.store._get(doc.store._must_start(node.client, node.clock))
    if item.has_parent_sub or item.type_ref < 3:
        raise Error("expected an XML child")
    if forward:
        return _visible(doc, node.root, item.right_client, item.right_clock, True)
    return _visible(doc, node.root, item.left_client, item.left_clock, False)


def next_sibling(doc: Doc, node: Target) raises -> Optional[Target]:
    return _sibling(doc, node, True)


def prev_sibling(doc: Doc, node: Target) raises -> Optional[Target]:
    return _sibling(doc, node, False)


def _walk(
    doc: Doc, parent: Optional[Target], tag: Optional[String], first: Bool,
) raises -> List[Target]:
    var result = List[Target]()
    var stack = List[Target]()
    var head = first_child(doc, parent)
    if head:
        stack.append(head.value())
    # Preorder traversal. A nonmatching element still has searchable children.
    while len(stack):
        var node = stack.pop()
        var item = doc.store._get(doc.store._must_start(node.client, node.clock))
        if not tag or (item.type_ref == 3 and item.text and _xml_lower(item.text) == tag.value()):
            result.append(node)
            if first:
                break
        var right = _visible(doc, node.root, item.right_client, item.right_clock, True)
        if right:
            stack.append(right.value())
        if item.type_ref == 3 or item.type_ref == 4:
            var child = first_child(doc, node)
            if child:
                stack.append(child.value())
    return result^


def walk_xml(doc: Doc, parent: Optional[Target] = None) raises -> List[Target]:
    """Return visible descendants in document order, excluding the parent."""
    return _walk(doc, parent, None, False)


def query_selector_all(doc: Doc, tag: String, parent: Optional[Target] = None) raises -> List[Target]:
    """Match tag names with ASCII case folding."""
    return _walk(doc, parent, _xml_lower(tag), False)


def query_selector(doc: Doc, tag: String, parent: Optional[Target] = None) raises -> Optional[Target]:
    var matches = _walk(doc, parent, _xml_lower(tag), True)
    if len(matches):
        return matches[0]
    return None
