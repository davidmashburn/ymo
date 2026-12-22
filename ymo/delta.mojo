"""Typed current and historical Y.Text / Y.XmlText deltas.

Unlike the JSON convenience API, these operations keep lib0 Any values in
embeds and marks, including bytes, undefined, BigInt and nonfinite numbers.
Shared-type embeds are returned as SnapshotValue references. Replaying those
references requires cloning the shared type and is deliberately rejected here.
Historical reads virtually split snapshot boundaries without changing the source
document. They require retained history (normally gc=False). Attribute maps use
native own keys; JavaScript prototype setters/inherited ychange fields are not
emulated.
"""
from std.collections import Dict, List, Optional
from ymo.any import AnyValue, any_child, any_key, any_object, any_string, any_to_number
from ymo.any import any_undefined, encode_any_payload
from ymo.doc import DELTA_DELETE, DELTA_INSERT, DELTA_RETAIN, SNAP_VALUE
from ymo.doc import Doc, Snapshot, Target, TextChange, empty_snapshot
from ymo.doc import _collection_target, _position_head, _snapshot_value, _text_value
from ymo.id import ID
from ymo.store import Block, IdKey, StateClock, _snapshot_limit
from ymo.utf16 import split_utf16, utf16_length


comptime _CONTENT_STRING = 4
comptime _CONTENT_EMBED = 5
comptime _CONTENT_FORMAT = 6
comptime _CONTENT_TYPE = 7
comptime _ANY_STRING = 119
comptime _ANY_OBJECT = 118
comptime _ANY_INT = 125
comptime _ANY_F32 = 124
comptime _ANY_F64 = 123
comptime _ANY_NULL = 126
comptime _ANY_UNDEFINED = 127
comptime _WALK_LIMIT = 1000000
comptime _YCHANGE_KEY = "ychange"


def _flush_text(
    mut result: List[TextChange], mut text: String, marks: Dict[String, AnyValue],
):
    if text.byte_length() == 0:
        return
    var op = TextChange(DELTA_INSERT, utf16_length(text))
    op.text = text
    op.attributes = marks.copy()
    result.append(op)
    text = String()


def text_delta(doc: Doc, target: Optional[Target] = None) raises -> List[TextChange]:
    """Read the current text delta; lengths count JavaScript UTF-16 units.

    Every live format boundary flushes a string, matching Yjs toDelta rather
    than merging equal-looking object marks. Returned dictionaries are copies.
    XML text accepts its nested Target, exactly like the typed text edit API.
    """
    var scope = _collection_target(doc, "text", target)
    var cursor = _position_head(doc, scope)
    var result = List[TextChange]()
    var text = String()
    var marks = Dict[String, AnyValue]()
    var walk_count = 0
    while cursor.client >= 0:
        var loc = doc.store._loc_start(cursor.client, cursor.clock)
        if loc.client_index < 0:
            raise Error("missing text delta neighbor")
        var item = doc.store._get(loc)
        if not item.deleted:
            if item.kind == _CONTENT_STRING:
                if _YCHANGE_KEY in marks and marks[_YCHANGE_KEY].tag != _ANY_UNDEFINED:
                    _flush_text(result, text, marks)
                    _ = marks.pop(_YCHANGE_KEY)
                text += item.text
            elif item.kind == _CONTENT_EMBED or item.kind == _CONTENT_TYPE:
                _flush_text(result, text, marks)
                var op = TextChange(DELTA_INSERT, 1)
                op.embed = _snapshot_value(doc, item, 0)
                op.attributes = marks.copy()
                result.append(op)
            elif item.kind == _CONTENT_FORMAT:
                _flush_text(result, text, marks)
                var value = _text_value(item)
                if value.tag == _ANY_NULL:
                    if item.payload in marks:
                        _ = marks.pop(item.payload)
                else:
                    marks[item.payload] = value
        cursor = StateClock(item.right_client, item.right_clock)
        walk_count += 1
        if walk_count > _WALK_LIMIT:
            raise Error("text delta walk did not settle")
    _flush_text(result, text, marks)
    return result^


def _mark_object(marks: Dict[String, AnyValue]) raises -> AnyValue:
    var keys = List[String]()
    var values = List[AnyValue]()
    for key in marks:
        keys.append(key)
        values.append(marks[key])
    return any_object(keys, values)


def apply_text_delta(
    mut doc: Doc, ops: List[TextChange], target: Optional[Target] = None, *, sanitize: Bool = True,
) raises:
    """Apply insert/retain/delete operations in one transaction.

    Inserts always supply their explicit mark map, so empty maps clear inherited
    marks. Retains extend beyond the end with newlines, as Yjs applyDelta does;
    deletes stop at the end. An insertion's length is derived from its content.
    The default Yjs behavior preserves trailing newlines (sanitize=True).

    Shared-type/subdocument/code-unit embeds and null/undefined embeds are
    rejected before applying any operation. They are not converted to JSON or
    silently dropped. Materialize shared-type clones separately before replay.
    """
    var scope = _collection_target(doc, "text", target)
    # Validate shape and encode every mark map before opening the transaction,
    # preventing a later unsupported embed from leaving a partial replay.
    var attributes = List[AnyValue]()
    for op in ops:
        if op.action == DELTA_INSERT:
            if op.embed:
                var embed = op.embed.value()
                if embed.kind != SNAP_VALUE:
                    raise Error("shared-type or special text embed replay requires materialization")
                if op.text.byte_length() > 0:
                    raise Error("text delta insert has both text and embed")
                if embed.value.tag == _ANY_NULL or embed.value.tag == _ANY_UNDEFINED:
                    raise Error("null or undefined text embed")
                _ = encode_any_payload([embed.value])
        elif op.action == DELTA_RETAIN or op.action == DELTA_DELETE:
            if op.embed or op.text.byte_length() > 0:
                raise Error("non-insert text delta has content")
            if op.length < 0:
                raise Error("negative text delta length")
        else:
            raise Error("unknown text delta action")
        attributes.append(_mark_object(op.attributes))
    var previous = doc.store.root
    var owner = doc._open_event()
    try:
        doc.store.select_root(scope.root)
        var index = 0
        var cursor = IdKey(-1, 0)
        for at in range(len(ops)):
            var op = ops[at]
            if op.action == DELTA_DELETE:
                cursor = doc.store._delete_delta_text(
                    index, op.length, cursor.client, cursor.clock, scope.client, scope.clock,
                )
            else:
                var keys = List[String]()
                var values = List[String]()
                var embed: Optional[AnyValue] = None
                var text = op.text
                if op.embed:
                    var value = op.embed.value().value
                    if value.tag == _ANY_STRING:
                        text = value.text
                    else:
                        embed = value
                if op.action == DELTA_INSERT and not embed:
                    if not sanitize and at + 1 == len(ops) and text.endswith("\n"):
                        var pos = doc.store._text_position(
                            index, cursor.client, cursor.clock, scope.client, scope.clock,
                        )
                        if pos.right_client < 0:
                            var trimmed = String(from_utf8=text.as_bytes()[:text.byte_length() - 1])
                            text = trimmed^
                    if text.byte_length() == 0:
                        continue
                cursor = doc.store._edit_text_attributes(
                    index, text, keys, values, False,
                    _CONTENT_EMBED if embed else _CONTENT_STRING,
                    op.length if op.action == DELTA_RETAIN else -1,
                    cursor.client, cursor.clock, scope.client, scope.clock,
                    typed_embed=embed, typed_marks=attributes[at],
                )
                if op.action == DELTA_RETAIN:
                    index += op.length
                else:
                    index += 1 if embed else utf16_length(text)
    finally:
        doc.store.select_root(previous)
        doc._close_event(owner)


comptime YCHANGE_ADDED = "added"
comptime YCHANGE_REMOVED = "removed"
comptime ComputeYChange = def(String, ID) raises thin -> AnyValue
comptime _TEXT_TYPE_REF = 2
comptime _XML_TEXT_TYPE_REF = 6


def _default_ychange(kind: String, id: ID) raises -> AnyValue:
    return any_object(["type"], [any_string(kind)])


def _historical_text_scope(doc: Doc, target: Optional[Target]) raises -> Target:
    var scope = target.value() if target else Target(doc.store.root)
    if scope.is_root():
        return _collection_target(doc, "text", scope)
    if scope.root not in doc._root_kinds:
        raise Error("unknown root")
    var loc = doc.store._loc_start(scope.client, scope.clock)
    if loc.client_index < 0:
        raise Error("unknown historical text target")
    var parent = doc.store._get(loc)
    # A retained, deleted nested type can still be read through its old Yjs
    # reference. Current collection APIs intentionally reject that reference.
    if parent.kind != _CONTENT_TYPE or doc._root_of(parent) != scope.root:
        raise Error("historical text target content is unavailable")
    if parent.type_ref != _TEXT_TYPE_REF and parent.type_ref != _XML_TEXT_TYPE_REF:
        raise Error("expected text target")
    return scope


def _add_cut(mut cuts: List[Int], offset: Int, length: Int):
    if offset <= 0 or offset >= length:
        return
    for existing in cuts:
        if existing == offset:
            return
    cuts.append(offset)


def _add_snapshot_cuts(mut cuts: List[Int], item: Block, snap: Snapshot):
    _add_cut(cuts, _snapshot_limit(snap.clocks, item.client) - item.clock, item.length)
    var client_index = snap.deletes._client_index(item.client)
    if client_index >= 0:
        for span in snap.deletes.ranges_by_client[client_index]:
            _add_cut(cuts, span.clock - item.clock, item.length)
            _add_cut(cuts, span.clock + span.length - item.clock, item.length)


def _slice_visible(item: Block, offset: Int, snap: Snapshot, has_snapshot: Bool) raises -> Bool:
    if not has_snapshot:
        return not item.deleted
    var clock = item.clock + offset
    return (
        clock < _snapshot_limit(snap.clocks, item.client)
        and not snap.deletes.is_deleted(ID(item.client, clock))
    )


def _ychange_property(value: AnyValue, key: String) raises -> AnyValue:
    if value.tag == _ANY_NULL:
        raise Error("cannot read properties of null ychange")
    var result = any_undefined()
    if value.tag == _ANY_OBJECT:
        for at in range(value.number):
            if any_key(value, at) == key:
                result = any_child(value, at)
    return result


def _same_ychange(value: AnyValue, client: Int, kind: String) raises -> Bool:
    if value.tag == _ANY_UNDEFINED:
        return False
    var user = _ychange_property(value, "user")
    if user.tag != _ANY_INT and user.tag != _ANY_F32 and user.tag != _ANY_F64:
        return False
    if any_to_number(user) != Float64(client):
        return False
    var type_value = _ychange_property(value, "type")
    return type_value.tag == _ANY_STRING and type_value.text == kind


def _historical_string(
    mut result: List[TextChange], mut text: String, mut marks: Dict[String, AnyValue],
    piece: String, id: ID, in_snapshot: Bool, in_previous: Bool,
    has_snapshot: Bool, has_previous: Bool, compute_ychange: ComputeYChange,
) raises:
    var current = marks[_YCHANGE_KEY] if _YCHANGE_KEY in marks else any_undefined()
    var kind = String()
    if has_snapshot and not in_snapshot:
        kind = YCHANGE_REMOVED
    elif has_previous and not in_previous:
        kind = YCHANGE_ADDED
    if kind.byte_length() > 0:
        # Yjs groups only when the callback result supplies matching user/type
        # fields. Its default result has no user, so distinct items flush.
        if not _same_ychange(current, id.client, kind):
            _flush_text(result, text, marks)
            marks[_YCHANGE_KEY] = compute_ychange(kind, id)
    elif current.tag != _ANY_UNDEFINED:
        _flush_text(result, text, marks)
        _ = marks.pop(_YCHANGE_KEY)
    text += piece


def _historical_text_delta(
    doc: Doc, snap: Snapshot, previous: Snapshot, has_snapshot: Bool,
    has_previous: Bool, target: Optional[Target], compute_ychange: ComputeYChange,
) raises -> List[TextChange]:
    var scope = _historical_text_scope(doc, target)
    var cursor = _position_head(doc, scope)
    var result = List[TextChange]()
    var text = String()
    var marks = Dict[String, AnyValue]()
    var walk_count = 0
    while cursor.client >= 0:
        var item = doc.store._get(doc.store._must_start(cursor.client, cursor.clock))
        if item.kind == _CONTENT_STRING:
            var cuts = List[Int]()
            cuts.append(0)
            cuts.append(item.length)
            if has_snapshot:
                _add_snapshot_cuts(cuts, item, snap)
            if has_previous:
                _add_snapshot_cuts(cuts, item, previous)
            for at in range(1, len(cuts)):
                var offset = cuts[at]
                var pos = at
                while pos > 0 and cuts[pos - 1] > offset:
                    cuts[pos] = cuts[pos - 1]
                    pos -= 1
                cuts[pos] = offset
            var remaining = item.text
            for at in range(1, len(cuts)):
                var piece = remaining
                if cuts[at] < item.length:
                    var parts = split_utf16(remaining, cuts[at] - cuts[at - 1])
                    piece = parts.left
                    remaining = parts.right
                var in_snapshot = _slice_visible(item, cuts[at - 1], snap, has_snapshot)
                var in_previous = has_previous and _slice_visible(item, cuts[at - 1], previous, True)
                if in_snapshot or in_previous:
                    _historical_string(
                        result, text, marks, piece, ID(item.client, item.clock + cuts[at - 1]),
                        in_snapshot, in_previous, has_snapshot, has_previous, compute_ychange,
                    )
        else:
            var in_snapshot = _slice_visible(item, 0, snap, has_snapshot)
            var in_previous = has_previous and _slice_visible(item, 0, previous, True)
            if in_snapshot or in_previous:
                if item.kind == _CONTENT_EMBED or item.kind == _CONTENT_TYPE:
                    _flush_text(result, text, marks)
                    var op = TextChange(DELTA_INSERT, 1)
                    op.embed = _snapshot_value(doc, item, 0)
                    op.attributes = marks.copy()
                    result.append(op)
                elif item.kind == _CONTENT_FORMAT and in_snapshot:
                    _flush_text(result, text, marks)
                    var value = _text_value(item)
                    if value.tag == _ANY_NULL:
                        if item.payload in marks:
                            _ = marks.pop(item.payload)
                    else:
                        marks[item.payload] = value
        cursor = StateClock(item.right_client, item.right_clock)
        walk_count += 1
        if walk_count > _WALK_LIMIT:
            raise Error("historical text delta walk did not settle")
    _flush_text(result, text, marks)
    return result^


def text_delta_snapshot(
    doc: Doc, snap: Snapshot, target: Optional[Target] = None,
    *, compute_ychange: ComputeYChange = _default_ychange,
) raises -> List[TextChange]:
    """Yjs toDelta(snapshot), preserving typed values without source mutation."""
    var unused = empty_snapshot()
    return _historical_text_delta(doc, snap, unused, True, False, target, compute_ychange)


def text_delta_snapshot(
    doc: Doc, snap: Snapshot, previous: Snapshot, target: Optional[Target] = None,
    *, compute_ychange: ComputeYChange = _default_ychange,
) raises -> List[TextChange]:
    """Yjs toDelta(snapshot, previous, computeYChange).

    Removed and added strings receive ychange values; formats come from the
    requested snapshot. Embeds retain their typed value/reference and inherit
    the current marks, exactly as in Yjs. Callback IDs identify virtual pieces
    after snapshot cuts. Cutting a surrogate pair emits replacement characters
    in the result while the source text and update bytes remain unchanged.
    """
    return _historical_text_delta(doc, snap, previous, True, True, target, compute_ychange)


def text_delta_previous(
    doc: Doc, previous: Snapshot, target: Optional[Target] = None,
    *, compute_ychange: ComputeYChange = _default_ychange,
) raises -> List[TextChange]:
    """Yjs toDelta(undefined, previous, computeYChange), using current visibility."""
    var unused = empty_snapshot()
    return _historical_text_delta(doc, unused, previous, False, True, target, compute_ychange)
