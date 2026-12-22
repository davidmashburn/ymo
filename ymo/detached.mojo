"""Native preliminary shared types and detached clones.

Cloning follows Yjs 13.6.33: arrays/maps recursively clone shared children,
XML elements retain their name and attributes, and Text/XmlText copy their
delta without whole-text attributes. Attached shared text embeds and shared
XML attributes/hooks are rejected: upstream reuses those objects and can
corrupt their parent identity on integration. Subdocuments and attribute
prototype reflection through __proto__ are not cloned.

The preliminary representation owns its values and contains no source-document
references. Integration creates fresh item identities in one transaction.
"""

from std.collections import Dict, List, Optional
from ymo.any import AnyValue, _object_key_order, any_bytes_data, any_child, any_key, any_object
from ymo.any import any_undefined, bytes_payload, encode_any_payload
from ymo.doc import DELTA_INSERT, SNAP_TYPE, SNAP_VALUE, Doc, Snapshot, SnapshotValue, Target, TextChange
from ymo.doc import _array_range, _position_head, _position_length, _require_target, _snapshot_value
from ymo.doc import doc_from_snapshot
from ymo.delta import text_delta
from ymo.store import Block, IdKey, _type_ref_for
from ymo.utf16 import utf16_length


comptime _ARRAY = 0
comptime _MAP = 1
comptime _TEXT = 2
comptime _XML_ELEMENT = 3
comptime _XML_FRAGMENT = 4
comptime _XML_HOOK = 5
comptime _XML_TEXT = 6
comptime _VALUE = 0
comptime _SHARED = 1
comptime _CONTENT_BINARY = 3
comptime _CONTENT_STRING = 4
comptime _CONTENT_EMBED = 5
comptime _CONTENT_TYPE = 7
comptime _CONTENT_ANY = 8
comptime _ANY_BYTES = 116
comptime _ANY_OBJECT = 118
comptime _ANY_STRING = 119
comptime _ANY_NULL = 126
comptime _ANY_UNDEFINED = 127
comptime _MAX_DEPTH = 128
comptime _PROTO_KEY = "__proto__"


def _type_name(type_ref: Int) raises -> String:
    if type_ref == _ARRAY:
        return "array"
    if type_ref == _MAP:
        return "map"
    if type_ref == _TEXT:
        return "text"
    if type_ref == _XML_ELEMENT:
        return "xml-element"
    if type_ref == _XML_FRAGMENT:
        return "xml-fragment"
    if type_ref == _XML_HOOK:
        return "xml-hook"
    if type_ref == _XML_TEXT:
        return "xml-text"
    raise Error("unsupported detached type")


def _is_text(type_ref: Int) -> Bool:
    return type_ref == _TEXT or type_ref == _XML_TEXT


def _is_list(type_ref: Int) -> Bool:
    return type_ref == _ARRAY or type_ref == _XML_ELEMENT or type_ref == _XML_FRAGMENT


def _is_keyed(type_ref: Int) -> Bool:
    return type_ref == _MAP or type_ref == _XML_HOOK or type_ref == _XML_ELEMENT or _is_text(type_ref)


def _target_ref(doc: Doc, target: Target) raises -> Int:
    var kind = _require_target(doc, target)
    if not target.is_root():
        return doc.store._get(doc.store._must_start(target.client, target.clock)).type_ref
    if kind == "xml":
        return _XML_FRAGMENT
    return _type_ref_for(kind)


def _attributes(value: Optional[AnyValue]) raises -> Dict[String, AnyValue]:
    var result = Dict[String, AnyValue]()
    if value:
        if value.value().tag != _ANY_OBJECT:
            raise Error("expected an attribute object")
        for index in range(value.value().number):
            result[any_key(value.value(), index)] = any_child(value.value(), index)
    return result^


def _attribute_value(values: Dict[String, AnyValue]) raises -> AnyValue:
    var keys = List[String]()
    var entries = List[AnyValue]()
    for key in values:
        keys.append(key)
        entries.append(values[key])
    return any_object(keys, entries)


struct _DetachedValue(ImplicitlyCopyable):
    var kind: Int
    var value: AnyValue
    var node: Int

    def __init__(out self, value: AnyValue):
        self.kind = _VALUE
        self.value = value
        self.node = -1


def _shared_value(node: Int) -> _DetachedValue:
    var result = _DetachedValue(any_undefined())
    result.kind = _SHARED
    result.node = node
    return result


struct _DetachedInsert(ImplicitlyCopyable):
    var op: TextChange
    var node: Int

    def __init__(out self, op: TextChange, node: Int = -1):
        self.op = op
        self.node = node


struct _DetachedNode(ImplicitlyCopyable):
    var type_ref: Int
    var name: String
    var values: List[_DetachedValue]
    var keys: List[String]
    var entries: List[_DetachedValue]
    var inserts: List[_DetachedInsert]

    def __init__(out self, type_ref: Int, name: String = ""):
        self.type_ref = type_ref
        self.name = name
        self.values = List[_DetachedValue]()
        self.keys = List[String]()
        self.entries = List[_DetachedValue]()
        self.inserts = List[_DetachedInsert]()

    def __init__(out self, *, copy: Self):
        self.type_ref = copy.type_ref
        self.name = copy.name
        self.values = copy.values.copy()
        self.keys = copy.keys.copy()
        self.entries = copy.entries.copy()
        self.inserts = copy.inserts.copy()


struct DetachedType(ImplicitlyCopyable):
    """An owned preliminary tree, reusable as a template for fresh identities.

    append_text/append_embed, append/append_type and set/set_type build native
    preliminary content. Each integration copies this value, so it may safely
    be used in several documents. Text attribute setters apply to construction;
    clone_type intentionally omits those attributes, as upstream clone does.
    """
    var _nodes: List[_DetachedNode]

    def __init__(out self, type_name: String = "xml-text", name: String = "", text: String = "") raises:
        var type_ref = _type_ref_for(type_name)
        if text != "" and not _is_text(type_ref):
            raise Error("initial text requires Text or XmlText")
        self._nodes = List[_DetachedNode]()
        self._nodes.append(_DetachedNode(type_ref, name if type_ref == _XML_ELEMENT or type_ref == _XML_HOOK else String()))
        if text != "":
            self.append_text(text)

    def __init__(out self, *, copy: Self):
        self._nodes = copy._nodes.copy()

    def type_name(self) raises -> String:
        return _type_name(self._nodes[0].type_ref)

    def node_name(self) -> String:
        return self._nodes[0].name

    def append_text(mut self, text: String, attributes: Optional[AnyValue] = None) raises:
        if not _is_text(self._nodes[0].type_ref):
            raise Error("append_text requires Text or XmlText")
        var op = TextChange(DELTA_INSERT, utf16_length(text))
        op.text = text
        op.attributes = _attributes(attributes)
        if op.length > 0:
            self._nodes[0].inserts.append(_DetachedInsert(op))

    def append_embed(mut self, value: AnyValue, attributes: Optional[AnyValue] = None) raises:
        if value.tag == _ANY_STRING:
            self.append_text(value.text, attributes)
            return
        if not _is_text(self._nodes[0].type_ref) or value.tag == _ANY_NULL or value.tag == _ANY_UNDEFINED:
            raise Error("invalid preliminary text embed")
        var op = TextChange(DELTA_INSERT, 1)
        op.embed = SnapshotValue(value)
        op.attributes = _attributes(attributes)
        self._nodes[0].inserts.append(_DetachedInsert(op))

    def append_embed_type(mut self, value: Self, attributes: Optional[AnyValue] = None) raises:
        if not _is_text(self._nodes[0].type_ref):
            raise Error("append_embed_type requires Text or XmlText")
        var marks = _attributes(attributes)
        var op = TextChange(DELTA_INSERT, 1)
        op.attributes = marks^
        var node = self._append_tree(value)
        self._nodes[0].inserts.append(_DetachedInsert(op, node))

    def append(mut self, value: AnyValue) raises:
        if not _is_list(self._nodes[0].type_ref):
            raise Error("append requires Array or XML children")
        self._nodes[0].values.append(_DetachedValue(value))

    def append_type(mut self, value: Self) raises:
        if not _is_list(self._nodes[0].type_ref):
            raise Error("append_type requires Array or XML children")
        var node = self._append_tree(value)
        self._nodes[0].values.append(_shared_value(node))

    def set(mut self, key: String, value: AnyValue) raises:
        self._set(key, _DetachedValue(value))

    def set_type(mut self, key: String, value: Self) raises:
        if not _is_keyed(self._nodes[0].type_ref):
            raise Error("type has no keyed attributes")
        var node = self._append_tree(value)
        self._set(key, _shared_value(node))

    def _set(mut self, key: String, value: _DetachedValue) raises:
        if not _is_keyed(self._nodes[0].type_ref):
            raise Error("type has no keyed attributes")
        for index in range(len(self._nodes[0].keys)):
            if self._nodes[0].keys[index] == key:
                self._nodes[0].entries[index] = value
                return
        self._nodes[0].keys.append(key)
        self._nodes[0].entries.append(value)

    def _append_tree(mut self, value: Self) -> Int:
        var offset = len(self._nodes)
        for source in value._nodes:
            var node = source
            for index in range(len(node.values)):
                if node.values[index].kind == _SHARED:
                    node.values[index].node += offset
            for index in range(len(node.entries)):
                if node.entries[index].kind == _SHARED:
                    node.entries[index].node += offset
            for index in range(len(node.inserts)):
                if node.inserts[index].node >= 0:
                    node.inserts[index].node += offset
            self._nodes.append(node)
        return offset


def _clone_value(mut result: DetachedType, doc: Doc, value: SnapshotValue, recursive: Bool, depth: Int) raises -> _DetachedValue:
    if value.kind == SNAP_TYPE:
        if not recursive:
            raise Error("Yjs clone reuses an attached shared XML attribute or hook value")
        return _shared_value(_clone_node(result, doc, value.target.value(), depth + 1))
    if value.kind != SNAP_VALUE:
        raise Error("detached cloning does not support subdocuments or raw UTF-16 code units")
    return _DetachedValue(value.value)


def _clone_node(mut result: DetachedType, doc: Doc, target: Target, depth: Int) raises -> Int:
    if depth >= _MAX_DEPTH:
        raise Error("detached tree exceeds depth limit")
    var type_ref = _target_ref(doc, target)
    var name = String()
    if type_ref == _XML_ELEMENT or type_ref == _XML_HOOK:
        name = doc.store._get(doc.store._must_start(target.client, target.clock)).text
    var index = len(result._nodes)
    result._nodes.append(_DetachedNode(type_ref, name))
    if _is_text(type_ref):
        for op in text_delta(doc, target):
            if _PROTO_KEY in op.attributes:
                raise Error("text clone does not support prototype-reflecting inline attributes")
            if op.embed and op.embed.value().kind != SNAP_VALUE:
                raise Error("Yjs Text/XmlText clone reuses attached shared embeds; clone them explicitly")
            result._nodes[index].inserts.append(_DetachedInsert(op))
    else:
        if _is_list(type_ref):
            for value in _array_range(doc, target, 0, _position_length(doc, target)):
                var child = _clone_value(result, doc, value, True, depth)
                result._nodes[index].values.append(child)
        if _is_keyed(type_ref):
            var keys = doc.store._root_map_keys(target.client, target.clock, target.root)
            var order = List[Int]()
            if type_ref == _XML_ELEMENT:
                # clone() enumerates getAttributes() as a JavaScript Object;
                # Y.Map and XmlHook instead enumerate their insertion map.
                order = _object_key_order(keys)
            else:
                for at in range(len(keys)):
                    order.append(at)
            for at in order:
                var key = keys[at]
                var loc = doc.store._map_rightmost(target.root, key, target.client, target.clock)
                if loc.client_index >= 0:
                    var item = doc.store._get(loc)
                    if not item.deleted:
                        if type_ref == _XML_ELEMENT and key == _PROTO_KEY:
                            raise Error("XML clone does not support prototype-reflecting attributes")
                        var child = _clone_value(result, doc, _snapshot_value(doc, item, item.length - 1), type_ref == _MAP, depth)
                        result._nodes[index].keys.append(key)
                        result._nodes[index].entries.append(child)
    return index


def clone_type(doc: Doc, target: Optional[Target] = None, snap: Optional[Snapshot] = None) raises -> DetachedType:
    """Clone an integrated standard type, optionally from a gc=False snapshot."""
    var result = DetachedType()
    result._nodes.clear()
    var scope = target.value() if target else Target(doc.store.root)
    if snap:
        var restored = doc_from_snapshot(doc, snap.value())
        _ = _clone_node(result, restored, scope, 0)
    else:
        _ = _clone_node(result, doc, scope, 0)
    return result^


def _validate_node(value: DetachedType, index: Int, depth: Int) raises:
    if depth >= _MAX_DEPTH or index < 0 or index >= len(value._nodes):
        raise Error("invalid detached tree")
    var node = value._nodes[index]
    _ = _type_name(node.type_ref)
    if len(node.keys) != len(node.entries) or (len(node.values) > 0 and not _is_list(node.type_ref)) or (len(node.inserts) > 0 and not _is_text(node.type_ref)) or (len(node.keys) > 0 and not _is_keyed(node.type_ref)):
        raise Error("invalid detached content")
    for group in range(2):
        var entries = node.values.copy() if group == 0 else node.entries.copy()
        for entry in entries:
            if entry.kind == _SHARED:
                _validate_node(value, entry.node, depth + 1)
            elif entry.kind == _VALUE:
                _ = encode_any_payload([entry.value])
            else:
                raise Error("invalid detached value")
    for insert in node.inserts:
        if insert.op.action != DELTA_INSERT:
            raise Error("preliminary text requires insert operations")
        _ = encode_any_payload([_attribute_value(insert.op.attributes)])
        if insert.node >= 0:
            _validate_node(value, insert.node, depth + 1)
        elif insert.op.embed:
            var embed = insert.op.embed.value()
            if embed.kind != SNAP_VALUE or embed.value.tag == _ANY_NULL or embed.value.tag == _ANY_UNDEFINED:
                raise Error("invalid detached embed")
            _ = encode_any_payload([embed.value])


def _list_block(mut doc: Doc, scope: Target, index: Int, kind: Int, width: Int, payload: String, type_ref: Int = -1, name: String = "") raises -> Int:
    var head = _position_head(doc, scope)
    var spot = doc.store._find_spot(head.client, head.clock, index, True)
    var clock = doc.store.state(doc.store.client_id)
    var item = Block(doc.store.client_id, clock, width, spot.origin_client, spot.origin_clock,
        spot.right_origin_client, spot.right_origin_clock, scope.root if scope.is_root() else String(),
        kind, False, name, payload, False, String(), type_ref, scope.client, scope.clock)
    doc.store._integrate(item, 0)
    doc.store._merge_pass()
    return clock


def _new_type(mut doc: Doc, scope: Target, index: Int, node: _DetachedNode, attributes: Dict[String, AnyValue]) raises -> Target:
    var clock: Int
    if _is_text(_target_ref(doc, scope)):
        var before = doc.store.state(doc.store.client_id)
        var keys = List[String]()
        var values = List[String]()
        _ = doc.store._edit_text_attributes(index, node.name, keys, values, False, _CONTENT_TYPE,
            parent_client=scope.client, parent_clock=scope.clock, type_ref=node.type_ref,
            typed_marks=_attribute_value(attributes))
        clock = -1
        for candidate in range(before, doc.store.state(doc.store.client_id)):
            var loc = doc.store._loc_start(doc.store.client_id, candidate)
            if loc.client_index >= 0 and doc.store._get(loc).kind == _CONTENT_TYPE:
                clock = candidate
                break
        if clock < 0:
            raise Error("missing inserted shared embed")
    else:
        clock = _list_block(doc, scope, index, _CONTENT_TYPE, 1, String(), node.type_ref, node.name)
    return Target(scope.root, doc.store.client_id, clock)


def _new_key_type(mut doc: Doc, scope: Target, key: String, node: _DetachedNode) raises -> Target:
    var origin_client = -1
    var origin_clock = 0
    var current = doc.store._map_rightmost(scope.root, key, scope.client, scope.clock)
    if current.client_index >= 0:
        var previous = doc.store._get(current)
        origin_client = previous.client
        origin_clock = previous.clock + previous.length - 1
    var clock = doc.store.state(doc.store.client_id)
    var item = Block(doc.store.client_id, clock, 1, origin_client, origin_clock, -1, 0,
        scope.root if scope.is_root() else String(), _CONTENT_TYPE, False, node.name, String(),
        True, key, node.type_ref, scope.client, scope.clock)
    doc.store._integrate(item, 0)
    doc.store._merge_pass()
    return Target(scope.root, doc.store.client_id, clock)


def _fill_node(mut doc: Doc, value: DetachedType, index: Int, scope: Target) raises:
    var node = value._nodes[index]
    if _is_text(node.type_ref):
        var at = 0
        var cursor = IdKey(-1, 0)
        for insert in node.inserts:
            var attrs = _attribute_value(insert.op.attributes)
            var keys = List[String]()
            var values = List[String]()
            if insert.node >= 0:
                var before = doc.store.state(doc.store.client_id)
                var child_node = value._nodes[insert.node]
                cursor = doc.store._edit_text_attributes(at, child_node.name, keys, values,
                    False, _CONTENT_TYPE, -1, cursor.client, cursor.clock,
                    scope.client, scope.clock, type_ref=child_node.type_ref, typed_marks=attrs)
                var clock = -1
                for candidate in range(before, doc.store.state(doc.store.client_id)):
                    var loc = doc.store._loc_start(doc.store.client_id, candidate)
                    if loc.client_index >= 0 and doc.store._get(loc).kind == _CONTENT_TYPE:
                        clock = candidate
                        break
                if clock < 0:
                    raise Error("missing preliminary shared embed")
                var child = Target(scope.root, doc.store.client_id, clock)
                _fill_node(doc, value, insert.node, child)
                at += 1
            else:
                var embed: Optional[AnyValue] = None
                if insert.op.embed:
                    embed = insert.op.embed.value().value
                cursor = doc.store._edit_text_attributes(at, insert.op.text, keys, values,
                    False, _CONTENT_EMBED if embed else _CONTENT_STRING, -1,
                    cursor.client, cursor.clock, scope.client, scope.clock,
                    typed_embed=embed, typed_marks=attrs)
                at += 1 if embed else utf16_length(insert.op.text)
    elif _is_list(node.type_ref):
        var at = 0
        var run = List[AnyValue]()
        for pos in range(len(node.values) + 1):
            if pos < len(node.values) and node.values[pos].kind == _VALUE and node.values[pos].value.tag != _ANY_BYTES:
                run.append(node.values[pos].value)
                continue
            if len(run) > 0:
                _ = _list_block(doc, scope, at, _CONTENT_ANY, len(run), encode_any_payload(run))
                at += len(run)
                run.clear()
            if pos < len(node.values):
                var entry = node.values[pos]
                if entry.kind == _SHARED:
                    var child = _new_type(doc, scope, at, value._nodes[entry.node], Dict[String, AnyValue]())
                    _fill_node(doc, value, entry.node, child)
                else:
                    _ = _list_block(doc, scope, at, _CONTENT_BINARY, 1, bytes_payload(any_bytes_data(entry.value)))
                at += 1
    for pos in range(len(node.keys)):
        var entry = node.entries[pos]
        if entry.kind == _SHARED:
            var child = _new_key_type(doc, scope, node.keys[pos], value._nodes[entry.node])
            _fill_node(doc, value, entry.node, child)
        else:
            doc._put_key(scope, node.keys[pos], entry.value)


def insert_clone(mut doc: Doc, index: Int, value: DetachedType, target: Optional[Target] = None, attributes: Optional[AnyValue] = None) raises -> Target:
    """Insert a fresh detached type into Array/XML children or as a text embed."""
    _validate_node(value, 0, 0)
    var scope = target.value() if target else Target(doc.store.root)
    var parent = _target_ref(doc, scope)
    if not _is_list(parent) and not _is_text(parent):
        raise Error("target has no sequence")
    if index < 0 or index > _position_length(doc, scope):
        raise Error("insert index out of range")
    var marks = _attributes(attributes)
    if attributes and not _is_text(parent):
        raise Error("inline attributes require a text parent")
    var previous = doc.store.root
    var owner = doc._open_event()
    try:
        doc.store.select_root(scope.root)
        var created = _new_type(doc, scope, index, value._nodes[0], marks)
        _fill_node(doc, value, 0, created)
        return created
    finally:
        doc.store.select_root(previous)
        doc._close_event(owner)


def set_clone(mut doc: Doc, key: String, value: DetachedType, target: Optional[Target] = None) raises -> Target:
    """Set a fresh detached type as a map value or text/XML attribute."""
    _validate_node(value, 0, 0)
    var scope = target.value() if target else Target(doc.store.root)
    if not _is_keyed(_target_ref(doc, scope)):
        raise Error("target has no keyed attributes")
    var previous = doc.store.root
    var owner = doc._open_event()
    try:
        doc.store.select_root(scope.root)
        var created = _new_key_type(doc, scope, key, value._nodes[0])
        _fill_node(doc, value, 0, created)
        return created
    finally:
        doc.store.select_root(previous)
        doc._close_event(owner)


def integrate_type(mut doc: Doc, value: DetachedType, target: Optional[Target] = None) raises:
    """Populate an empty integrated type with matching concrete metadata."""
    _validate_node(value, 0, 0)
    var scope = target.value() if target else Target(doc.store.root)
    if _target_ref(doc, scope) != value._nodes[0].type_ref:
        raise Error("detached type does not match destination")
    if not scope.is_root() and value._nodes[0].name != doc.store._get(doc.store._must_start(scope.client, scope.clock)).text:
        raise Error("detached XML name does not match destination")
    if _position_length(doc, scope) > 0:
        raise Error("destination is not empty")
    for key in doc.store._root_map_keys(scope.client, scope.clock, scope.root):
        var loc = doc.store._map_rightmost(scope.root, key, scope.client, scope.clock)
        if loc.client_index >= 0 and not doc.store._get(loc).deleted:
            raise Error("destination has attributes or map values")
    var previous = doc.store.root
    var owner = doc._open_event()
    try:
        doc.store.select_root(scope.root)
        _fill_node(doc, value, 0, scope)
    finally:
        doc.store.select_root(previous)
        doc._close_event(owner)
