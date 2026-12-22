from std.collections import List, Optional
from ymo.any import _parse_json_parts, _json_quote
from ymo.any import AnyParts, AnyValue, any_at, any_int, any_to_json, bytes_payload, encode_any_payload, payload_bytes
from ymo.any import any_bytes_data, any_child, any_key, any_to_number
from ymo.any import encode_json_payload, json_string_at, read_json_payload, split_json_payload
from ymo.any import read_any_payload, read_any_value, read_bytes_payload, split_any_payload
from ymo.any import read_embed_json, write_any_payload, write_any_value, write_any_values
from ymo.any import write_bytes_payload
from ymo.any import write_embed_json, write_json_payload
from ymo.js_value import _js_normalize
from ymo.binary import MAX_SAFE_INTEGER, Buf, Reader
from ymo.delete_set import DeleteSet, delete_sets_equal, merge_delete_sets
from ymo.id import ID
from ymo.utf16 import split_utf16, utf16_length
from ymo.rle import V2Decoder, V2Encoder
from ymo.xml import xml_any_string, xml_before, xml_render_text


# Yjs struct references with no Item header or parent.
comptime GC_REF = 0
comptime SKIP_REF = 10

# Unlike Yjs's 80 markers per type, cap the whole Store at 80 entries. Markers
# hold IDs, never Locs: per-client insertion/compaction can move every Loc.
# Format-aware text positioning must reconstruct marks and stays uncached.
comptime MAX_SEARCH_MARKERS = 80


def _check_struct_range(clock: Int, length: Int) raises:
    if length <= 0:
        raise Error("struct length must be > 0")
    if length > MAX_SAFE_INTEGER - clock:
        raise Error("struct range exceeds safe integer range")


struct Loc:
    var client_index: Int
    var block_index: Int

    def __init__(out self, client_index: Int, block_index: Int):
        self.client_index = client_index
        self.block_index = block_index


struct IdKey:
    var client: Int
    var clock: Int

    def __init__(out self, client: Int, clock: Int):
        self.client = client
        self.clock = clock


struct TextPosition:
    var left_client: Int
    var left_clock: Int
    var right_client: Int
    var right_clock: Int
    var keys: List[String]
    var values: List[String]
    var raw_keys: List[String]
    var raw_values: List[String]

    def __init__(out self, head_client: Int, head_clock: Int):
        self.left_client = -1
        self.left_clock = 0
        self.right_client = head_client
        self.right_clock = head_clock
        self.keys = List[String]()
        self.values = List[String]()
        self.raw_keys = List[String]()
        self.raw_values = List[String]()


# Content operations never inspect deletion state, links or clock identity.
# Keep the flat Block fields available to existing filters and observers.
comptime _DELETED = 1
comptime _JSON = 2
comptime _BINARY = 3
comptime _STRING = 4
comptime _EMBED = 5
comptime _FORMAT = 6
comptime _TYPE = 7
comptime _ANY = 8
comptime _DOC = 9


def _can_slice(kind: Int) -> Bool:
    return kind == GC_REF or kind == _DELETED or kind == _JSON or kind == _STRING or kind == _ANY


def _check_split_kind(kind: Int) raises:
    if _can_slice(kind):
        return
    if kind == _BINARY:
        raise Error("content binary cannot be split")
    if kind == _TYPE:
        raise Error("content type cannot be split")
    if kind == _EMBED:
        raise Error("content embed cannot be split")
    if kind == _FORMAT:
        raise Error("content format cannot be split")
    if kind == _DOC:
        raise Error("content doc cannot be split")
    raise Error("unknown content kind")


def _split_content(kind: Int, mut text: String, mut payload: String,
                   mut tail_text: String, mut tail_payload: String, diff: Int) raises:
    if kind == _STRING:
        var parts = split_utf16(text, diff)
        text = parts.left
        tail_text = parts.right
    elif kind == _ANY:
        var parts = split_any_payload(payload, diff)
        payload = parts.left
        tail_payload = parts.right
    elif kind == _JSON:
        var parts = split_json_payload(payload, diff)
        payload = parts.left
        tail_payload = parts.right
    else:
        # GC and deleted content carry only a length.
        tail_text = String()
        tail_payload = String()


def _merge_content(kind: Int, mut text: String, mut payload: String,
                   tail_text: String, tail_payload: String):
    if kind == _STRING:
        text += tail_text
    elif kind == _ANY or kind == _JSON:
        payload += tail_payload


struct Block(ImplicitlyCopyable):
    var client: Int
    var clock: Int
    var length: Int
    var origin_client: Int
    var origin_clock: Int
    var right_origin_client: Int
    var right_origin_clock: Int
    var left_client: Int
    var left_clock: Int
    var right_client: Int
    var right_clock: Int
    var parent: String
    var has_parent_sub: Bool
    var parent_sub: String
    var kind: Int
    var deleted: Bool
    var text: String
    var payload: String
    var json_any: String
    # ContentFormat values are shared by restoration and undo, but not by decoding.
    var format_identity: String
    var type_ref: Int
    var parent_client: Int
    var parent_clock: Int
    var redone_client: Int
    var redone_clock: Int
    var keep: Bool
    var map_order: Int

    def __init__(
        out self,
        client: Int,
        clock: Int,
        length: Int,
        origin_client: Int,
        origin_clock: Int,
        right_origin_client: Int,
        right_origin_clock: Int,
        parent: String,
        kind: Int,
        deleted: Bool,
        text: String,
        payload: String,
        has_parent_sub: Bool,
        parent_sub: String,
        type_ref: Int = -1,
        parent_client: Int = -1,
        parent_clock: Int = 0,
        redone_client: Int = -1,
        redone_clock: Int = 0,
        keep: Bool = False,
    ):
        self.client = client
        self.clock = clock
        self.length = length
        self.origin_client = origin_client
        self.origin_clock = origin_clock
        self.right_origin_client = right_origin_client
        self.right_origin_clock = right_origin_clock
        self.left_client = -1
        self.left_clock = 0
        self.right_client = -1
        self.right_clock = 0
        self.parent = parent
        self.has_parent_sub = has_parent_sub
        self.parent_sub = parent_sub
        self.kind = kind
        self.deleted = deleted
        self.text = text
        self.payload = payload
        self.json_any = String()
        self.format_identity = String()
        self.type_ref = type_ref
        self.parent_client = parent_client
        self.parent_clock = parent_clock
        self.redone_client = redone_client
        self.redone_clock = redone_clock
        self.keep = keep
        self.map_order = -1


struct StateClock(ImplicitlyCopyable):
    var client: Int
    var clock: Int

    def __init__(out self, client: Int, clock: Int):
        self.client = client
        self.clock = clock


struct SearchMarker(ImplicitlyCopyable):
    var parent: String
    var parent_client: Int
    var parent_clock: Int
    var client: Int
    var clock: Int
    # Visible element index at the start of this live, countable block.
    var index: Int

    def __init__(out self, block: Block, index: Int):
        self.parent = block.parent
        self.parent_client = block.parent_client
        self.parent_clock = block.parent_clock
        self.client = block.client
        self.clock = block.clock
        self.index = index

    def belongs_to(self, parent: String, client: Int, clock: Int) -> Bool:
        if self.parent_client >= 0 or client >= 0:
            return self.parent_client == client and self.parent_clock == clock
        return self.parent == parent


struct TypeChild(ImplicitlyCopyable):
    var client: Int
    var clock: Int
    var length: Int
    var deleted: Bool

    def __init__(out self, client: Int, clock: Int, length: Int, deleted: Bool):
        self.client = client
        self.clock = clock
        self.length = length
        self.deleted = deleted


struct UpdateMeta:
    var from_pairs: List[StateClock]
    var to_pairs: List[StateClock]

    def __init__(out self):
        self.from_pairs = List[StateClock]()
        self.to_pairs = List[StateClock]()


def decode_state_vector(data: List[UInt8]) raises -> List[StateClock]:
    var reader = Reader(data)
    var count = reader.read_varuint()
    var entries = List[StateClock]()
    for _ in range(count):
        var client = reader.read_varuint()
        var clock = reader.read_varuint()
        entries.append(StateClock(client, clock))
    if reader.remaining() != 0:
        raise Error("trailing state vector bytes")
    return entries^


def encode_state_clocks(entries: List[StateClock]) raises -> List[UInt8]:
    var clients = List[Int]()
    var clocks = List[Int]()
    for index in range(len(entries)):
        var client = entries[index].client
        var clock = entries[index].clock
        var found = -1
        for have in range(len(clients)):
            if clients[have] == client:
                found = have
                break
        if found < 0:
            clients.append(client)
            clocks.append(clock)
        else:
            clocks[found] = clock
    var count = len(clients)
    for left in range(count):
        for right in range(left + 1, count):
            if clients[right] > clients[left]:
                var swap_client = clients[left]
                clients[left] = clients[right]
                clients[right] = swap_client
                var swap_clock = clocks[left]
                clocks[left] = clocks[right]
                clocks[right] = swap_clock
    var buf = Buf()
    buf.write_varuint(count)
    for index in range(count):
        buf.write_varuint(clients[index])
        buf.write_varuint(clocks[index])
    return buf.as_list()


def _ids_equal(left_client: Int, left_clock: Int, right_client: Int, right_clock: Int) -> Bool:
    if left_client < 0 and right_client < 0:
        return True
    return left_client == right_client and left_clock == right_clock


def _element_width(block: Block) -> Int:
    if block.deleted:
        return 0
    if block.kind == 8 or block.kind == 2:
        return block.length
    if block.kind == 3 or block.kind == 7 or block.kind == 9:
        return 1
    return 0


def _text_index_width(block: Block) -> Int:
    if block.deleted:
        return 0
    if block.kind == 4:
        return block.length
    if block.kind == 5 or block.kind == 7:
        return 1
    return 0


def _content_countable(block: Block) -> Bool:
    if block.deleted:
        return False
    var kind = block.kind
    return (
        kind == 2
        or kind == 3
        or kind == 4
        or kind == 5
        or kind == 7
        or kind == 8
        or kind == 9
    )


# This prefix is not valid JSON. Attribute maps retain the Any identity while
# exposing the JSON.stringify projection of a nonfinite number as null.
comptime _NONFINITE_NULL_ATTRIBUTE_PREFIX = "~ymo:any:null:"
comptime _POSITIVE_INFINITY_ATTRIBUTE = "~ymo:any:null:infinity"
comptime _NEGATIVE_INFINITY_ATTRIBUTE = "~ymo:any:null:-infinity"
comptime _RAW_NULL_ATTRIBUTE_PREFIX = "~ymo:any:raw:null:"
comptime _UNDEFINED_ATTRIBUTE = "~ymo:any:undefined"
comptime _CONTAINER_ATTRIBUTE_PREFIX = "~ymo:any:container:"


def _format_token_prefix(value: String, prefix: String) -> Bool:
    var data = value.as_bytes()
    var expected = prefix.as_bytes()
    if len(data) < len(expected):
        return False
    for index in range(len(expected)):
        if data[index] != expected[index]:
            return False
    return True


struct _FormatContainer:
    var reference: String
    var raw: String
    var json: String

    def __init__(out self, value: String):
        var data = value.as_bytes()
        var start = len(String(_CONTAINER_ATTRIBUTE_PREFIX).as_bytes())
        var first = start
        while first < len(data) and data[first] != 58:
            first += 1
        var second = first + 1
        while second < len(data) and data[second] != 58:
            second += 1
        self.reference = String(value[byte=start:first])
        self.raw = String(value[byte=first + 1:second])
        self.json = String(value[byte=second + 1:])


def _format_container_tag(tag: Int) -> Bool:
    return tag == 116 or tag == 117 or tag == 118


def _format_value_identity(
    json: String, json_any: String, reference: String = String(),
) -> String:
    if (
        _format_token_prefix(json_any, "74")
        or _format_token_prefix(json_any, "75")
        or _format_token_prefix(json_any, "76")
    ):
        return String(_CONTAINER_ATTRIBUTE_PREFIX) + reference + ":" + json_any + ":" + json
    if json_any == "7f":
        return _UNDEFINED_ATTRIBUTE
    if json == "null" and len(json_any.as_bytes()) > 0 and json_any != "7e":
        if json_any == "7c7f800000" or json_any == "7b7ff0000000000000":
            return _POSITIVE_INFINITY_ATTRIBUTE
        if json_any == "7cff800000" or json_any == "7bfff0000000000000":
            return _NEGATIVE_INFINITY_ATTRIBUTE
        if _format_token_prefix(json_any, "7b") or _format_token_prefix(json_any, "7c"):
            return String(_NONFINITE_NULL_ATTRIBUTE_PREFIX) + json_any
        return String(_RAW_NULL_ATTRIBUTE_PREFIX) + json_any
    return json


def _format_projection_value(block: Block) -> String:
    if len(block.format_identity.as_bytes()) > 0:
        return block.format_identity
    return _format_value_identity(
        block.text, block.json_any, String(block.client) + "/" + String(block.clock),
    )


def _format_json_value(value: String) -> String:
    if _format_token_prefix(value, _CONTAINER_ATTRIBUTE_PREFIX):
        return _FormatContainer(value).json
    if value == _UNDEFINED_ATTRIBUTE:
        return "null"
    if _format_token_prefix(value, _NONFINITE_NULL_ATTRIBUTE_PREFIX) or _format_token_prefix(value, _RAW_NULL_ATTRIBUTE_PREFIX):
        return "null"
    return value


def _format_json_omitted(value: String) -> Bool:
    return value == _UNDEFINED_ATTRIBUTE


def _format_current_value(value: String) -> String:
    # Y.Text reads current attributes with Map.get(key) ?? null.
    return "null" if _format_json_omitted(value) else value


struct _FormatProperties:
    var keys: List[String]
    var values: List[AnyValue]

    def __init__(out self, value: AnyValue) raises:
        self.keys = List[String]()
        self.values = List[AnyValue]()
        if value.tag == 116:
            var data = any_bytes_data(value)
            for index in range(len(data)):
                self.keys.append(String(index))
                self.values.append(any_int(Int(data[index])))
        else:
            for index in range(value.number):
                self.keys.append(any_key(value, index) if value.tag == 118 else String(index))
                self.values.append(any_child(value, index))


def _format_primitive_equal(left: AnyValue, right: AnyValue) raises -> Bool:
    var left_number = 123 <= left.tag <= 125
    var right_number = 123 <= right.tag <= 125
    if left_number and right_number:
        return any_to_number(left) == any_to_number(right)
    if left.tag != right.tag or _format_container_tag(left.tag):
        return False
    if left.tag == 119:
        return left.text == right.text
    if left.tag == 122:
        return left.number == right.number
    return left.tag == 120 or left.tag == 121 or left.tag == 126 or left.tag == 127


def _format_shallow_equal(left: String, right: String) raises -> Bool:
    var a = _FormatProperties(any_at(left, 0))
    var b = _FormatProperties(any_at(right, 0))
    if len(a.keys) != len(b.keys):
        return False
    for at in range(len(a.keys)):
        var found = False
        for other in range(len(b.keys)):
            if a.keys[at] == b.keys[other]:
                if not _format_primitive_equal(a.values[at], b.values[other]):
                    return False
                found = True
                break
        if not found:
            return False
    return True


def _format_values_equal(left: String, right: String) -> Bool:
    var left_container = _format_token_prefix(left, _CONTAINER_ATTRIBUTE_PREFIX)
    var right_container = _format_token_prefix(right, _CONTAINER_ATTRIBUTE_PREFIX)
    if left_container or right_container:
        if not left_container or not right_container:
            return False
        var a = _FormatContainer(left)
        var b = _FormatContainer(right)
        # Same value object wins even when it contains NaN or nested objects.
        if len(a.reference.as_bytes()) > 0 and a.reference == b.reference:
            return True
        try:
            return _format_shallow_equal(a.raw, b.raw)
        except:
            return False
    if left != right:
        return False
    if left == _UNDEFINED_ATTRIBUTE or _format_token_prefix(left, _RAW_NULL_ATTRIBUTE_PREFIX):
        return True
    if left == "null" or _format_json_value(left) != "null":
        return True
    # JavaScript number equality equates infinities, while NaN differs even
    # from itself. The identity normalizes Infinity across both wire widths.
    return left == _POSITIVE_INFINITY_ATTRIBUTE or left == _NEGATIVE_INFINITY_ATTRIBUTE


def _format_index(keys: List[String], key: String) -> Int:
    for index in range(len(keys)):
        if keys[index] == key:
            return index
    return -1


def _format_active_index(keys: List[String], active: List[Bool], key: String) -> Int:
    for index in range(len(keys)):
        if active[index] and keys[index] == key:
            return index
    return -1


def _format_value(keys: List[String], values: List[String], key: String) -> String:
    var index = _format_index(keys, key)
    if index < 0:
        return "null"
    return values[index]


def _format_apply(mut keys: List[String], mut values: List[String], key: String, value: String):
    var index = _format_index(keys, key)
    if value == "null":
        if index < 0:
            return
        var kept_keys = List[String]()
        var kept_values = List[String]()
        for at in range(len(keys)):
            if at != index:
                kept_keys.append(keys[at])
                kept_values.append(values[at])
        keys = kept_keys^
        values = kept_values^
        return
    if index < 0:
        keys.append(key)
        values.append(value)
        return
    values[index] = value


def _discard_content(mut block: Block):
    """Retain the linked Item and its range, never the collected value."""
    block.kind = 1
    block.type_ref = -1
    block.text = String()
    block.payload = String()
    block.json_any = String()
    block.format_identity = String()


def _gc_content(kind: Int) -> Bool:
    return 2 <= kind <= 9 and kind != 7


def _v2_embed_tag(tag: Int) -> Bool:
    if tag == 117 or tag == 118 or tag == 119 or tag == 120 or tag == 121:
        return True
    if tag == 123 or tag == 124 or tag == 125 or tag == 126:
        return True
    return False


def _typed_json_parts(value: AnyValue) raises -> AnyParts:
    # JSON is a display projection. BigInt, bytes and undefined need the
    # original Any payload for subsequent reads, restores and v2 updates.
    var raw = encode_any_payload([value])
    var text = String("null")
    try:
        text = any_to_json(value)
    except:
        pass
    return AnyParts(text, raw)


def _read_v2_json(mut dec: V2Decoder, project: Bool = True) raises -> AnyParts:
    var payload = read_any_value(dec.rest)
    var text = String("null")
    if project:
        try:
            text = any_to_json(_js_normalize(any_at(payload, 0)))
        except:
            pass
    return AnyParts(text, payload)


def _read_v2_embed(mut dec: V2Decoder, project: Bool = True) raises -> AnyParts:
    return _read_v2_json(dec, project)


def _snapshot_limit(clocks: List[StateClock], client: Int) -> Int:
    var found = False
    var limit = 0
    for index in range(len(clocks)):
        if clocks[index].client == client:
            found = True
            limit = clocks[index].clock
    if not found:
        return -1
    return limit


def _type_ref_for(name: String) raises -> Int:
    if name == "array":
        return 0
    if name == "map":
        return 1
    if name == "text":
        return 2
    if name == "xml-element":
        return 3
    if name == "xml-fragment":
        return 4
    if name == "xml-hook":
        return 5
    if name == "xml-text":
        return 6
    raise Error("type name is not implemented")


def _xml_lower(name: String) -> String:
    var out = String()
    for point in name.codepoints():
        var code = Int(point)
        if code >= 65 and code <= 90:
            out += chr(code + 32)
        else:
            out.write(point)
    return out^


def _xml_before(left: String, right: String) -> Bool:
    return xml_before(left, right)


struct Spot(ImplicitlyCopyable):
    var origin_client: Int
    var origin_clock: Int
    var right_origin_client: Int
    var right_origin_clock: Int

    def __init__(
        out self,
        origin_client: Int,
        origin_clock: Int,
        right_origin_client: Int,
        right_origin_clock: Int,
    ):
        self.origin_client = origin_client
        self.origin_clock = origin_clock
        self.right_origin_client = right_origin_client
        self.right_origin_clock = right_origin_clock


def _write_string(mut buf: Buf, value: String) raises:
    var raw = value.as_bytes()
    buf.write_varuint(len(raw))
    for index in range(len(raw)):
        buf.write_byte(Int(raw[index]))


def _read_string(mut reader: Reader) raises -> String:
    var count = reader.read_varuint()
    var raw = reader.read_bytes(count)
    return String(from_utf8=raw[:])


def _subtract_delete_sets(var before: DeleteSet, var after: DeleteSet) raises -> DeleteSet:
    before.sort_and_merge()
    after.sort_and_merge()
    var result = DeleteSet()
    for after_index in range(len(after.clients)):
        var client = after.clients[after_index]
        var before_index = before._client_index(client)
        var prior_count = 0
        if before_index >= 0:
            prior_count = len(before.ranges_by_client[before_index])
        for range_index in range(len(after.ranges_by_client[after_index])):
            var span = after.ranges_by_client[after_index][range_index]
            var cursor = span.clock
            var end = span.clock + span.length
            for prior_index in range(prior_count):
                var old = before.ranges_by_client[before_index][prior_index]
                var old_end = old.clock + old.length
                if old_end <= cursor or old.clock >= end:
                    continue
                if old.clock > cursor:
                    result.add(client, cursor, old.clock - cursor)
                if old_end > cursor:
                    cursor = old_end
                if cursor >= end:
                    break
            if cursor < end:
                result.add(client, cursor, end - cursor)
    result.sort_and_merge()
    return result^


comptime GCFilter = def(Block) thin -> Bool


def collect_all(block: Block) -> Bool:
    return True


struct Store:
    var client_id: Int
    var root: String
    var gc: Bool
    var gc_filter: GCFilter
    var client_ids: List[Int]
    var blocks: List[List[Block]]
    var pending: List[Block]
    var pending_deletes: DeleteSet
    var start_client: Int
    var start_clock: Int
    var roots: List[String]
    var root_start_clients: List[Int]
    var root_start_clocks: List[Int]
    var defer_merge: Bool
    # First-touch order is observable. Client clocks alone cannot recover it.
    var _transaction_items: List[ID]
    var retain_deleted: Bool
    var _next_map_order: Int
    var _search_markers: List[SearchMarker]
    # Internal switch and last walk count support differential/performance checks.
    var _search_markers_enabled: Bool
    var _search_marker_steps: Int

    def __init__(out self, client_id: Int, root: String) raises:
        if client_id < 0:
            raise Error("client id must be >= 0")
        self.client_id = client_id
        self.root = root
        self.gc = True
        self.gc_filter = collect_all
        self.client_ids = List[Int]()
        self.blocks = List[List[Block]]()
        self.pending = List[Block]()
        self.pending_deletes = DeleteSet()
        self.start_client = -1
        self.start_clock = 0
        self.roots = List[String]()
        self.roots.append(root)
        self.root_start_clients = List[Int]()
        self.root_start_clients.append(-1)
        self.root_start_clocks = List[Int]()
        self.root_start_clocks.append(0)
        self.defer_merge = False
        self._transaction_items = List[ID]()
        self.retain_deleted = False
        self._next_map_order = 0
        self._search_markers = List[SearchMarker]()
        self._search_markers_enabled = True
        self._search_marker_steps = 0

    def _root_index(self, name: String) -> Int:
        for index in range(len(self.roots)):
            if self.roots[index] == name:
                return index
        return -1

    def _ensure_root(mut self, name: String) -> Int:
        var index = self._root_index(name)
        if index >= 0:
            return index
        self.roots.append(name)
        self.root_start_clients.append(-1)
        self.root_start_clocks.append(0)
        return len(self.roots) - 1

    def root_names(self) -> List[String]:
        var names = List[String]()
        for name in self.roots:
            names.append(name)
        return names^

    def _root_head(self, name: String) -> StateClock:
        var index = self._root_index(name)
        if index < 0:
            return StateClock(-1, 0)
        return StateClock(self.root_start_clients[index], self.root_start_clocks[index])

    def _set_root_head(mut self, name: String, client: Int, clock: Int):
        var index = self._ensure_root(name)
        self.root_start_clients[index] = client
        self.root_start_clocks[index] = clock
        if self.root == name:
            self.start_client = client
            self.start_clock = clock

    def select_root(mut self, name: String) raises:
        var index = self._ensure_root(name)
        self.root = name
        self.start_client = self.root_start_clients[index]
        self.start_clock = self.root_start_clocks[index]

    def state(self, client: Int) -> Int:
        var index = self._client_index(client)
        if index < 0 or len(self.blocks[index]) == 0:
            return 0
        var last = self.blocks[index][len(self.blocks[index]) - 1]
        return last.clock + last.length

    def encode_state_vector(self) raises -> List[UInt8]:
        var entries = List[StateClock]()
        for index in range(len(self.client_ids)):
            if len(self.blocks[index]) == 0:
                continue
            var client = self.client_ids[index]
            entries.append(StateClock(client, self.state(client)))
        return encode_state_clocks(entries)

    def visible_length(self) -> Int:
        var total = 0
        var client = self.start_client
        var clock = self.start_clock
        var walk_count = 0
        while client >= 0:
            var loc = self._loc_start(client, clock)
            if loc.client_index < 0:
                break
            var block = self._get(loc)
            total += _text_index_width(block)
            client = block.right_client
            clock = block.right_clock
            walk_count += 1
            if walk_count > 1000000:
                break
        return total

    def to_string(self) -> String:
        var out = String()
        var client = self.start_client
        var clock = self.start_clock
        var walk_count = 0
        while client >= 0:
            var loc = self._loc_start(client, clock)
            if loc.client_index < 0:
                break
            var block = self._get(loc)
            if not block.deleted and block.kind == 4:
                out += block.text
            client = block.right_client
            clock = block.right_clock
            walk_count += 1
            if walk_count > 1000000:
                break
        return out^

    def xml_to_string(self) raises -> String:
        return self._xml_from(self.start_client, self.start_clock)

    def any_length(self) -> Int:
        var total = 0
        var client = self.start_client
        var clock = self.start_clock
        var walk_count = 0
        while client >= 0:
            var loc = self._loc_start(client, clock)
            if loc.client_index < 0:
                break
            var block = self._get(loc)
            total += _element_width(block)
            client = block.right_client
            clock = block.right_clock
            walk_count += 1
            if walk_count > 1000000:
                break
        return total

    def xml_name(self, index: Int) raises -> String:
        if index < 0:
            raise Error("insert index out of range")
        var seen = 0
        var client = self.start_client
        var clock = self.start_clock
        var walk_count = 0
        while client >= 0:
            var loc = self._loc_start(client, clock)
            if loc.client_index < 0:
                break
            var block = self._get(loc)
            var width = _element_width(block)
            if width > 0:
                if index < seen + width:
                    if block.kind == 7 and (block.type_ref == 3 or block.type_ref == 5):
                        return block.text
                    raise Error("not an xml element")
                seen += width
            client = block.right_client
            clock = block.right_clock
            walk_count += 1
            if walk_count > 1000000:
                break
        raise Error("insert index out of range")

    def xml_name(self, parent_client: Int, parent_clock: Int) raises -> String:
        var loc = self._loc_start(parent_client, parent_clock)
        if loc.client_index < 0:
            raise Error("missing parent")
        var block = self._get(loc)
        if block.kind == 7 and (block.type_ref == 3 or block.type_ref == 5):
            return block.text
        raise Error("not an xml element")

    def get_any(self, index: Int) raises -> AnyValue:
        if index < 0:
            raise Error("insert index out of range")
        var seen = 0
        var client = self.start_client
        var clock = self.start_clock
        var walk_count = 0
        while client >= 0:
            var loc = self._loc_start(client, clock)
            if loc.client_index < 0:
                break
            var block = self._get(loc)
            var width = _element_width(block)
            if width > 0:
                if index < seen + width:
                    if block.kind == 7:
                        raise Error("nested type")
                    if block.kind == 3:
                        raise Error("binary value")
                    if block.kind == 2:
                        raise Error("json content")
                    if block.kind == 9:
                        raise Error("subdoc")
                    return any_at(block.payload, index - seen)
                seen += width
            client = block.right_client
            clock = block.right_clock
            walk_count += 1
            if walk_count > 1000000:
                break
        raise Error("insert index out of range")

    def json_at(self, index: Int) raises -> String:
        if index < 0:
            raise Error("insert index out of range")
        var seen = 0
        var client = self.start_client
        var clock = self.start_clock
        var walk_count = 0
        while client >= 0:
            var loc = self._loc_start(client, clock)
            if loc.client_index < 0:
                break
            var block = self._get(loc)
            var width = _element_width(block)
            if width > 0:
                if index < seen + width:
                    if block.kind != 2:
                        raise Error("not json")
                    return json_string_at(block.payload, index - seen)
                seen += width
            client = block.right_client
            clock = block.right_clock
            walk_count += 1
            if walk_count > 1000000:
                break
        raise Error("insert index out of range")

    def get_bytes(self, index: Int) raises -> List[UInt8]:
        if index < 0:
            raise Error("insert index out of range")
        var seen = 0
        var client = self.start_client
        var clock = self.start_clock
        var walk_count = 0
        while client >= 0:
            var loc = self._loc_start(client, clock)
            if loc.client_index < 0:
                break
            var block = self._get(loc)
            var width = _element_width(block)
            if width > 0:
                if index < seen + width:
                    if block.kind == 3:
                        var raw = payload_bytes(block.payload)
                        return raw^
                    raise Error("not binary")
                seen += width
            client = block.right_client
            clock = block.right_clock
            walk_count += 1
            if walk_count > 1000000:
                break
        raise Error("insert index out of range")

    def local_insert(mut self, index: Int, text: String) raises:
        var keys = List[String]()
        var values = List[String]()
        _ = self._edit_text_attributes(index, text, keys, values, True)

    def local_insert_embed(mut self, index: Int, json: String) raises:
        var keys = List[String]()
        var values = List[String]()
        _ = self._edit_text_attributes(index, json, keys, values, False, 5)

    def local_insert_embed_type(
        mut self, index: Int, type_ref: Int, name: String,
        mut keys: List[String], mut values: List[String],
        parent_client: Int = -1, parent_clock: Int = 0,
    ) raises -> Int:
        if type_ref < 0 or type_ref > 6:
            raise Error("type name is not implemented")
        var before = self.state(self.client_id)
        _ = self._edit_text_attributes(
            index, name, keys, values, False, 7,
            parent_client=parent_client, parent_clock=parent_clock, type_ref=type_ref,
        )
        for clock in range(before, self.state(self.client_id)):
            var loc = self._loc_start(self.client_id, clock)
            if loc.client_index >= 0 and self._get(loc).kind == 7:
                return clock
        raise Error("missing inserted text type")

    def text_embed_id(
        self, index: Int, parent_client: Int = -1, parent_clock: Int = 0,
    ) raises -> IdKey:
        if index < 0:
            raise Error("insert index out of range")
        var client = self.start_client
        var clock = self.start_clock
        if parent_client >= 0:
            _ = self._require_string_parent(parent_client, parent_clock)
            var head = self._type_head(parent_client, parent_clock)
            client = -1
            if head.client_index >= 0:
                var first = self._get(head)
                client = first.client
                clock = first.clock
        var seen = 0
        while client >= 0:
            var loc = self._must_start(client, clock)
            var block = self._get(loc)
            var width = _text_index_width(block)
            if index < seen + width:
                if block.kind != 7:
                    raise Error("not a shared-type embed")
                return IdKey(block.client, block.clock)
            seen += width
            client = block.right_client
            clock = block.right_clock
        raise Error("insert index out of range")

    def embed_json(self, index: Int) raises -> String:
        if index < 0:
            raise Error("insert index out of range")
        var seen = 0
        var client = self.start_client
        var clock = self.start_clock
        var walk_count = 0
        while client >= 0:
            var loc = self._loc_start(client, clock)
            if loc.client_index < 0:
                break
            var block = self._get(loc)
            var width = _text_index_width(block)
            if width > 0:
                if index < seen + width:
                    if block.kind == 5:
                        return block.text
                    raise Error("not an embed")
                seen += width
            client = block.right_client
            clock = block.right_clock
            walk_count += 1
            if walk_count > 1000000:
                break
        raise Error("insert index out of range")

    def _push_format(
        mut self,
        origin_client: Int,
        origin_clock: Int,
        right_origin_client: Int,
        right_origin_clock: Int,
        key: String,
        json: String,
        parent_client: Int = -1,
        parent_clock: Int = 0,
    ) raises:
        var value = _parse_json_parts(json)
        var item = Block(
            self.client_id,
            self.state(self.client_id),
            1,
            origin_client,
            origin_clock,
            right_origin_client,
            right_origin_clock,
            self.root if parent_client < 0 else String(),
            6,
            False,
            value.left,
            key,
            False,
            String(),
            -1,
            parent_client,
            parent_clock,
        )
        item.json_any = value.right
        self._integrate(item, 0)

    def _text_position(
        mut self, index: Int, resume_client: Int = -2, resume_clock: Int = 0,
        parent_client: Int = -1, parent_clock: Int = 0,
    ) raises -> TextPosition:
        var position = TextPosition(self.start_client, self.start_clock)
        if parent_client >= 0:
            var head = self._type_head(parent_client, parent_clock)
            position.right_client = -1
            position.right_clock = 0
            if head.client_index >= 0:
                var first = self._get(head)
                position.right_client = first.client
                position.right_clock = first.clock
        var remaining = index
        var found = resume_client < 0
        while position.right_client >= 0 and (
            (resume_client == -2 and remaining > 0) or (resume_client >= 0 and not found)
        ):
            var loc = self._must_start(position.right_client, position.right_clock)
            var block = self._get(loc)
            if not block.deleted and block.kind == 6:
                _format_apply(position.keys, position.values, block.payload, _format_projection_value(block))
                _format_apply(position.raw_keys, position.raw_values, block.payload, block.json_any if len(block.json_any.as_bytes()) > 0 else "null")
            var count = _text_index_width(block)
            var target = resume_client == block.client and block.clock <= resume_clock and resume_clock < block.clock + block.length
            var split = -1
            if target and resume_clock + 1 < block.clock + block.length:
                split = resume_clock - block.clock + 1
            elif resume_client == -2 and count > 0 and remaining < count:
                split = remaining
            if split > 0:
                var right_loc = self._split(loc, split)
                var right = self._get(right_loc)
                position.left_client = block.client
                position.left_clock = block.clock
                position.right_client = right.client
                position.right_clock = right.clock
                found = True
                break
            if count > 0:
                remaining -= count
            position.left_client = block.client
            position.left_clock = block.clock
            position.right_client = block.right_client
            position.right_clock = block.right_clock
            if target:
                found = True
        if not found:
            raise Error("missing text cursor")
        return position^

    def _text_cursor(self, left_client: Int, left_clock: Int) raises -> IdKey:
        if left_client < 0:
            return IdKey(-1, 0)
        var left = self._get(self._must_start(left_client, left_clock))
        return IdKey(left.client, left.clock + left.length - 1)

    def _edit_text_attributes(
        mut self,
        index: Int,
        text: String,
        mut keys: List[String],
        mut values: List[String],
        inherit: Bool = False,
        kind: Int = 4,
        format_length: Int = -1,
        resume_client: Int = -2,
        resume_clock: Int = 0,
        parent_client: Int = -1,
        parent_clock: Int = 0,
        type_ref: Int = -1,
        typed_embed: Optional[AnyValue] = None,
        typed_marks: Optional[AnyValue] = None,
    ) raises -> IdKey:
        """Insert content, or format a span when format_length is nonnegative."""
        var width = utf16_length(text) if kind == 4 else 1
        if width == 0 and format_length < 0:
            return IdKey(resume_client, resume_clock)
        var extent = self.visible_length()
        if parent_client >= 0:
            _ = self._require_string_parent(parent_client, parent_clock)
            extent = self.nested_text_length(parent_client, parent_clock)
        if index < 0 or index > extent:
            raise Error("insert index out of range")
        var content = text
        var content_raw = String()
        if kind == 5:
            var parsed = _typed_json_parts(typed_embed.value()) if typed_embed else _parse_json_parts(text)
            content = parsed.left
            content_raw = parsed.right
        var identities = List[String]()
        var desired_raw = List[String]()
        var count = len(values)
        if typed_marks:
            if typed_marks.value().tag != 118 or count != 0:
                raise Error("expected an attribute object")
            count = typed_marks.value().number
        for at in range(count):
            var parsed: AnyParts
            if typed_marks:
                keys.append(any_key(typed_marks.value(), at))
                parsed = _typed_json_parts(any_child(typed_marks.value(), at))
                values.append(parsed.left)
            else:
                parsed = _parse_json_parts(values[at])
            identities.append(_format_value_identity(
                parsed.left, parsed.right,
                "input/" + String(self.client_id) + "/" + String(self.state(self.client_id)) + "/" + String(at),
            ))
            desired_raw.append(parsed.right)
        var position = self._text_position(index, resume_client, resume_clock, parent_client, parent_clock)
        var current_keys = position.keys.copy()
        var current_values = position.values.copy()
        var raw_keys = position.raw_keys.copy()
        var raw_values = position.raw_values.copy()
        var left_client = position.left_client
        var left_clock = position.left_clock
        var right_client = position.right_client
        var right_clock = position.right_clock
        # Without explicit attributes, string insertion inherits the map at
        # the position before any following format nodes are advanced.
        for at in range(len(current_keys)):
            if format_length < 0 and _format_index(keys, current_keys[at]) < 0:
                keys.append(current_keys[at])
                var inherited = _format_current_value(current_values[at]) if inherit else "null"
                values.append(_format_json_value(inherited))
                identities.append(inherited)
                var raw = _format_value(raw_keys, raw_values, current_keys[at])
                desired_raw.append(raw if inherited != "null" and raw != "null" else String())
        while right_client >= 0:
            var block = self._get(self._must_start(right_client, right_clock))
            var skip = block.deleted
            if not skip and block.kind == 6:
                skip = _format_values_equal(
                    _format_current_value(_format_value(keys, identities, block.payload)), _format_projection_value(block)
                )
            if not skip:
                break
            if not block.deleted and block.kind == 6:
                _format_apply(current_keys, current_values, block.payload, _format_projection_value(block))
                _format_apply(raw_keys, raw_values, block.payload, block.json_any if len(block.json_any.as_bytes()) > 0 else "null")
            left_client = block.client
            left_clock = block.clock
            right_client = block.right_client
            right_clock = block.right_clock
        var negated_keys = List[String]()
        var negated_values = List[String]()
        var negated_raw = List[String]()
        var negated_active = List[Bool]()
        for at in range(len(keys)):
            var previous = _format_current_value(_format_value(current_keys, current_values, keys[at]))
            if not _format_values_equal(previous, identities[at]):
                negated_keys.append(keys[at])
                negated_values.append(previous)
                var raw = _format_value(raw_keys, raw_values, keys[at])
                negated_raw.append(String() if previous == "null" or raw == "null" else raw)
                negated_active.append(True)
                var placed_loc = self._splice_format(
                    left_client, left_clock, right_client, right_clock, keys[at], values[at],
                    parent_client, parent_clock,
                )
                var placed = self._get(placed_loc)
                if len(desired_raw[at].as_bytes()) > 0:
                    placed.json_any = desired_raw[at]
                placed.format_identity = identities[at]
                self._set(placed_loc, placed)
                left_client = placed.client
                left_clock = placed.clock
                right_client = placed.right_client
                right_clock = placed.right_clock
        if format_length < 0:
            var origin_client = -1
            var origin_clock = 0
            if left_client >= 0:
                var left = self._get(self._must_start(left_client, left_clock))
                origin_client = left.client
                origin_clock = left.clock + left.length - 1
            var string_clock = self.state(self.client_id)
            var item = Block(
                self.client_id, string_clock, width, origin_client, origin_clock,
                right_client, right_clock, self.root if parent_client < 0 else String(), kind, False, content,
                String(), False, String(), type_ref, parent_client, parent_clock,
            )
            item.json_any = content_raw
            self._integrate(item, 0)
            var inserted = self._get(self._must_start(self.client_id, string_clock))
            left_client = inserted.client
            left_clock = inserted.clock
            right_client = inserted.right_client
            right_clock = inserted.right_clock
        else:
            var span = format_length
            while right_client >= 0:
                var loc = self._must_start(right_client, right_clock)
                var block = self._get(loc)
                var active = False
                for at in range(len(negated_active)):
                    active = active or negated_active[at]
                if span == 0 and not (active and (block.deleted or block.kind == 6)):
                    break
                if not block.deleted:
                    if block.kind == 6:
                        var desired = _format_index(keys, block.payload)
                        if desired >= 0:
                            var previous = _format_active_index(negated_keys, negated_active, block.payload)
                            if _format_values_equal(identities[desired], _format_projection_value(block)):
                                if previous >= 0:
                                    negated_active[previous] = False
                            elif span == 0:
                                break
                            elif previous >= 0:
                                negated_values[previous] = _format_projection_value(block)
                                negated_raw[previous] = block.json_any
                                negated_active[previous] = True
                            else:
                                negated_keys.append(block.payload)
                                negated_values.append(_format_projection_value(block))
                                negated_raw.append(block.json_any)
                                negated_active.append(True)
                            self._mark_deleted(loc)
                    else:
                        var count = _text_index_width(block)
                        if count > span:
                            _ = self._split(loc, span)
                            count = span
                        span -= count
                var stepped = self._get(self._must_start(right_client, right_clock))
                left_client = stepped.client
                left_clock = stepped.clock
                right_client = stepped.right_client
                right_clock = stepped.right_clock
            if span > 0:
                var origin_client = -1
                var origin_clock = 0
                if left_client >= 0:
                    var left = self._get(self._must_start(left_client, left_clock))
                    origin_client = left.client
                    origin_clock = left.clock + left.length - 1
                var newlines = String()
                for _ in range(span):
                    newlines += "\n"
                var newline_clock = self.state(self.client_id)
                var newline = Block(
                    self.client_id, newline_clock, span, origin_client, origin_clock,
                    right_client, right_clock, self.root if parent_client < 0 else String(), 4, False, newlines,
                    String(), False, String(), -1, parent_client, parent_clock,
                )
                self._integrate(newline, 0)
                var inserted = self._get(self._must_start(self.client_id, newline_clock))
                left_client = inserted.client
                left_clock = inserted.clock
                right_client = inserted.right_client
                right_clock = inserted.right_clock
        while right_client >= 0:
            var block = self._get(self._must_start(right_client, right_clock))
            var skip = block.deleted
            var negated_index = -1
            if not skip and block.kind == 6:
                negated_index = _format_active_index(negated_keys, negated_active, block.payload)
                if negated_index >= 0 and negated_active[negated_index]:
                    skip = _format_values_equal(
                        negated_values[negated_index], _format_projection_value(block)
                    )
            if not skip:
                break
            if not block.deleted and negated_index >= 0:
                negated_active[negated_index] = False
            left_client = block.client
            left_clock = block.clock
            right_client = block.right_client
            right_clock = block.right_clock
        for at in range(len(negated_keys)):
            if negated_active[at]:
                var restored_loc = self._splice_format(
                    left_client, left_clock, right_client, right_clock,
                    negated_keys[at], _format_json_value(negated_values[at]),
                    parent_client, parent_clock,
                )
                var restored = self._get(restored_loc)
                restored.json_any = negated_raw[at]
                restored.format_identity = negated_values[at]
                self._set(restored_loc, restored)
                left_client = restored.client
                left_clock = restored.clock
                right_client = restored.right_client
                right_clock = restored.right_clock
        var cursor = self._text_cursor(left_client, left_clock)
        self._merge_pass()
        return cursor^

    def local_insert_with_mark(
        mut self,
        index: Int,
        text: String,
        key: String,
        json: String,
    ) raises:
        var keys = List[String]()
        var values = List[String]()
        keys.append(key)
        values.append(json)
        _ = self._edit_text_attributes(index, text, keys, values)

    def local_insert_with_two_marks(
        mut self,
        index: Int,
        text: String,
        key0: String,
        json0: String,
        key1: String,
        json1: String,
    ) raises:
        var keys = List[String]()
        var values = List[String]()
        keys.append(key0)
        values.append(json0)
        if key0 == key1:
            values[0] = json1
        else:
            keys.append(key1)
            values.append(json1)
        _ = self._edit_text_attributes(index, text, keys, values)

    def _splice_format(
        mut self,
        left_client: Int,
        left_clock: Int,
        right_client: Int,
        right_clock: Int,
        key: String,
        json: String,
        parent_client: Int = -1,
        parent_clock: Int = 0,
    ) raises -> Loc:
        var origin_client = -1
        var origin_clock = 0
        if left_client >= 0:
            var left_block = self._get(self._must_start(left_client, left_clock))
            origin_client = left_block.client
            origin_clock = left_block.clock + left_block.length - 1
        var right_origin_client = -1
        var right_origin_clock = 0
        if right_client >= 0:
            right_origin_client = right_client
            right_origin_clock = right_clock
        var new_client = self.client_id
        var new_clock = self.state(self.client_id)
        self._push_format(
            origin_client,
            origin_clock,
            right_origin_client,
            right_origin_clock,
            key,
            json,
            parent_client,
            parent_clock,
        )
        return self._must_start(new_client, new_clock)

    def _cleanup_text_delete_gap(
        mut self, start_client: Int, start_clock: Int,
        keys: List[String], values: List[String],
    ) raises -> Int:
        var removed = 0
        var end_client = start_client
        var end_clock = start_clock
        var last_keys = List[String]()
        var last_clients = List[Int]()
        var last_clocks = List[Int]()
        while end_client >= 0:
            var block = self._get(self._must_start(end_client, end_clock))
            if _content_countable(block):
                break
            if not block.deleted and block.kind == 6:
                var at = _format_index(last_keys, block.payload)
                if at < 0:
                    last_keys.append(block.payload)
                    last_clients.append(block.client)
                    last_clocks.append(block.clock)
                else:
                    last_clients[at] = block.client
                    last_clocks[at] = block.clock
            end_client = block.right_client
            end_clock = block.right_clock
        var client = start_client
        var clock = start_clock
        while client >= 0 and (client != end_client or clock != end_clock):
            var loc = self._must_start(client, clock)
            var block = self._get(loc)
            if not block.deleted and block.kind == 6:
                var at = _format_index(last_keys, block.payload)
                if (
                    last_clients[at] != block.client or last_clocks[at] != block.clock
                    or _format_values_equal(_format_current_value(_format_value(keys, values, block.payload)), _format_projection_value(block))
                ):
                    self._mark_deleted(loc)
                    removed += 1
            client = block.right_client
            clock = block.right_clock

        return removed

    def _delete_delta_text(
        mut self, index: Int, length: Int, resume_client: Int, resume_clock: Int,
        parent_client: Int = -1, parent_clock: Int = 0,
    ) raises -> IdKey:
        var position = self._text_position(index, resume_client, resume_clock, parent_client, parent_clock)
        var start_client = position.right_client
        var start_clock = position.right_clock
        var remaining = length
        while remaining > 0 and position.right_client >= 0:
            var loc = self._must_start(position.right_client, position.right_clock)
            var block = self._get(loc)
            var count = _text_index_width(block)
            if count > 0:
                if count > remaining:
                    _ = self._split(loc, remaining)
                    block = self._get(loc)
                    count = remaining
                self._mark_deleted(loc)
                remaining -= count
            position.left_client = block.client
            position.left_clock = block.clock
            position.right_client = block.right_client
            position.right_clock = block.right_clock
        if start_client >= 0:
            _ = self._cleanup_text_delete_gap(start_client, start_clock, position.keys, position.values)
        var cursor = self._text_cursor(position.left_client, position.left_clock)
        self._merge_pass()
        return cursor^

    def _format_partial(mut self, index: Int, length: Int, key: String, json: String) raises:
        var keys = List[String]()
        var values = List[String]()
        keys.append(key)
        values.append(json)
        _ = self._edit_text_attributes(index, String(), keys, values, False, 4, length)

    def local_format_attributes(
        mut self, index: Int, length: Int, mut keys: List[String], mut values: List[String]
    ) raises:
        if len(keys) != len(values):
            raise Error("attribute count")
        if length < 0 or index < 0:
            raise Error("delete range")
        if length == 0:
            return
        if index > self.visible_length() or index + length > self.visible_length():
            raise Error("delete past end")
        _ = self._edit_text_attributes(index, String(), keys, values, False, 4, length)

    def local_format_range(mut self, index: Int, length: Int, key: String, json: String) raises:
        if length < 0 or index < 0:
            raise Error("delete range")
        if length == 0:
            return
        if index > self.visible_length() or index + length > self.visible_length():
            raise Error("delete past end")
        self._format_partial(index, length, key, json)

    def format_json(self, index: Int, key: String) raises -> String:
        if index < 0:
            raise Error("insert index out of range")
        var seen = 0
        var client = self.start_client
        var clock = self.start_clock
        var walk_count = 0
        var active = False
        var current = String()
        while client >= 0:
            var loc = self._loc_start(client, clock)
            if loc.client_index < 0:
                break
            var block = self._get(loc)
            if not block.deleted and block.kind == 6 and block.payload == key:
                if _format_projection_value(block) == "null":
                    active = False
                    current = String()
                else:
                    active = True
                    current = block.text
            var width = _text_index_width(block)
            if width > 0 and index < seen + width:
                if not active:
                    raise Error("no format")
                return current^
            seen += width
            client = block.right_client
            clock = block.right_clock
            walk_count += 1
            if walk_count > 1000000:
                break
        raise Error("insert index out of range")

    def _format_overwritten(
        self,
        client: Int,
        clock: Int,
        key: String,
        value: String,
    ) -> Bool:
        var cursor_client = client
        var cursor_clock = clock
        var found = False
        var last = String()
        var walk_count = 0
        while cursor_client >= 0:
            var loc = self._loc_start(cursor_client, cursor_clock)
            if loc.client_index < 0:
                break
            var block = self._get(loc)
            if _content_countable(block):
                break
            if not block.deleted and block.kind == 6 and block.payload == key:
                found = True
                last = _format_projection_value(block)
            cursor_client = block.right_client
            cursor_clock = block.right_clock
            walk_count += 1
            if walk_count > 1000000:
                break
        if not found:
            return False
        return not _format_values_equal(last, value)

    def cleanup_ytext_from(mut self, head_client: Int, head_clock: Int) raises -> Int:
        # Yjs 13.6.33 full cleanup processes the initial formatting gap. Its
        # later gap starts are countable items and therefore need no cleanup.
        var client = head_client
        var clock = head_clock
        while client >= 0:
            var block = self._get(self._must_start(client, clock))
            if _content_countable(block):
                var keys = List[String]()
                var values = List[String]()
                return self._cleanup_text_delete_gap(head_client, head_clock, keys, values)
            client = block.right_client
            clock = block.right_clock
        return 0

    def cleanup_ytext(mut self) raises -> Int:
        return self.cleanup_ytext_from(self.start_client, self.start_clock)

    def cleanup_ytext_gap_at(mut self, client: Int, clock: Int) raises -> Int:
        var loc = self._find_containing(client, clock)
        if loc.client_index < 0:
            return 0
        var item = self._get(loc)
        if item.kind == 0:
            return 0
        while item.right_client >= 0:
            var right = self._get(self._must_start(item.right_client, item.right_clock))
            if _content_countable(right):
                break
            item = right
        var seen = List[String]()
        var removed = 0
        while True:
            if _content_countable(item):
                break
            if not item.deleted and item.kind == 6:
                if _format_index(seen, item.payload) >= 0:
                    self._mark_deleted(self._must_start(item.client, item.clock))
                    removed += 1
                else:
                    seen.append(item.payload)
            if item.left_client < 0:
                break
            item = self._get(self._must_start(item.left_client, item.left_clock))
        return removed

    def local_insert_any(mut self, index: Int, values: List[AnyValue]) raises:
        if len(values) == 0:
            return
        self._insert_payload(-1, 0, index, 8, len(values), encode_any_payload(values))

    def local_insert_json(mut self, index: Int, values: List[String]) raises:
        if len(values) == 0:
            return
        self._insert_payload(-1, 0, index, 2, len(values), encode_json_payload(values))

    def local_insert_bytes(mut self, index: Int, value: List[UInt8]) raises:
        self._insert_payload(-1, 0, index, 3, 1, bytes_payload(value))

    def local_insert_subdoc(mut self, index: Int, guid: String, opts: AnyValue) raises:
        self._insert_payload(-1, 0, index, 9, 1, encode_any_payload([opts]), text=guid)

    def local_map_set(mut self, key: String, value: AnyValue) raises:
        self._map_payload(-1, 0, key, 8, encode_any_payload([value]))

    def local_map_set_bytes(mut self, key: String, value: List[UInt8]) raises:
        self._map_payload(-1, 0, key, 3, bytes_payload(value))

    def local_map_set_subdoc(mut self, key: String, guid: String, opts: AnyValue) raises:
        self._map_payload(-1, 0, key, 9, encode_any_payload([opts]), guid)

    def _map_payload(
        mut self, parent_client: Int, parent_clock: Int, key: String, kind: Int,
        payload: String, text: String = "",
    ) raises:
        if parent_client >= 0:
            _ = self._require_keyed(parent_client, parent_clock)
        self._set_key_payload(parent_client, parent_clock, key, kind, payload, text)

    def _set_key_payload(
        mut self, parent_client: Int, parent_clock: Int, key: String, kind: Int,
        payload: String, text: String = "",
    ) raises:
        """Write a keyed item after the caller has validated the target kind."""
        var parent = self.root if parent_client < 0 else String()
        var origin_client = -1
        var origin_clock = 0
        var current = self._map_rightmost(parent, key, parent_client, parent_clock)
        if current.client_index >= 0:
            var prev = self._get(current)
            origin_client = prev.client
            origin_clock = prev.clock + prev.length - 1
        var item = Block(
            self.client_id, self.state(self.client_id), 1, origin_client, origin_clock,
            -1, 0, parent, kind, False, text, payload, True, key, -1, parent_client, parent_clock,
        )
        self._integrate(item, 0)
        self._merge_pass()

    def local_map_delete(mut self, key: String) raises:
        var current = self._map_rightmost(self.root, key)
        if current.client_index < 0:
            return
        if self._get(current).deleted:
            return
        self._mark_deleted(current)
        self._merge_pass()

    def map_has(self, key: String) raises -> Bool:
        var current = self._map_rightmost(self.root, key)
        if current.client_index < 0:
            return False
        var block = self._get(current)
        if block.deleted:
            return False
        if block.kind == 8 or block.kind == 3 or block.kind == 7 or block.kind == 9:
            return True
        return False

    def map_get(self, key: String) raises -> AnyValue:
        var current = self._map_rightmost(self.root, key)
        if current.client_index < 0:
            raise Error("missing key")
        var block = self._get(current)
        if block.deleted:
            raise Error("missing key")
        if block.kind == 7:
            raise Error("nested type")
        if block.kind == 3:
            raise Error("binary value")
        if block.kind == 9:
            raise Error("subdoc")
        if block.kind != 8:
            raise Error("missing key")
        return any_at(block.payload, 0)

    def _snapshot_visible(
        self, block: Block, clocks: List[StateClock], deletes: DeleteSet
    ) raises -> Bool:
        var limit = _snapshot_limit(clocks, block.client)
        if limit < 0 or block.clock >= limit:
            return False
        if deletes.is_deleted(ID(block.client, block.clock)):
            return False
        return True

    def snapshot_text(self, clocks: List[StateClock], deletes: DeleteSet) raises -> String:
        var out = String()
        var client = self.start_client
        var clock = self.start_clock
        var walk_count = 0
        while client >= 0:
            var loc = self._loc_start(client, clock)
            if loc.client_index < 0:
                break
            var block = self._get(loc)
            if self._snapshot_visible(block, clocks, deletes) and block.kind == 4:
                out += block.text
            client = block.right_client
            clock = block.right_clock
            walk_count += 1
            if walk_count > 1000000:
                break
        return out^

    def array_snapshot(
        self, clocks: List[StateClock], deletes: DeleteSet
    ) raises -> List[AnyValue]:
        var out = List[AnyValue]()
        var client = self.start_client
        var clock = self.start_clock
        var walk_count = 0
        while client >= 0:
            var loc = self._loc_start(client, clock)
            if loc.client_index < 0:
                break
            var block = self._get(loc)
            if self._snapshot_visible(block, clocks, deletes) and block.kind == 8:
                for offset in range(block.length):
                    out.append(any_at(block.payload, offset))
            client = block.right_client
            clock = block.right_clock
            walk_count += 1
            if walk_count > 1000000:
                break
        return out^

    def _map_snapshot_loc(
        self, key: String, clocks: List[StateClock], deletes: DeleteSet,
        root: String, parent_client: Int = -1, parent_clock: Int = 0,
    ) raises -> Loc:
        var loc = self._map_rightmost(root, key, parent_client, parent_clock)
        var walk_count = 0
        while loc.client_index >= 0:
            var block = self._get(loc)
            var limit = _snapshot_limit(clocks, block.client)
            if limit < 0 or block.clock >= limit:
                if block.left_client < 0:
                    return Loc(-1, -1)
                loc = self._must_start(block.left_client, block.left_clock)
                walk_count += 1
                if walk_count > 1000000:
                    raise Error("map chain did not settle")
                continue
            if self._snapshot_visible(block, clocks, deletes):
                return loc^
            return Loc(-1, -1)
        return Loc(-1, -1)

    def _root_map_keys(self, parent_client: Int = -1, parent_clock: Int = 0, root: Optional[String] = None) -> List[String]:
        var name = root.value() if root else self.root
        var keys = List[String]()
        var order = List[Int]()
        for client_index in range(len(self.client_ids)):
            for block_index in range(len(self.blocks[client_index])):
                var block = self.blocks[client_index][block_index]
                if not block.has_parent_sub or block.left_client >= 0:
                    continue
                if block.parent_client != parent_client:
                    continue
                if parent_client >= 0 and block.parent_clock != parent_clock:
                    continue
                if parent_client < 0 and block.parent != name:
                    continue
                # Each key has exactly one chain head. JS Map iteration is
                # by first integration here, independent of client or clock.
                var at = len(order)
                while at > 0 and order[at - 1] > block.map_order:
                    at -= 1
                order.insert(at, block.map_order)
                keys.insert(at, block.parent_sub)
        return keys^

    def map_get_snapshot(
        self, key: String, clocks: List[StateClock], deletes: DeleteSet
    ) raises -> AnyValue:
        var loc = self._map_snapshot_loc(key, clocks, deletes, self.root)
        if loc.client_index < 0:
            raise Error("missing key")
        var block = self._get(loc)
        if block.kind != 8 or block.length <= 0:
            raise Error("missing key")
        return any_at(block.payload, block.length - 1)

    def map_get_all_snapshot(
        self, clocks: List[StateClock], deletes: DeleteSet
    ) raises -> List[String]:
        var keys = self._root_map_keys()
        var found = List[String]()
        for index in range(len(keys)):
            var loc = self._map_snapshot_loc(keys[index], clocks, deletes, self.root)
            if loc.client_index >= 0 and self._get(loc).kind == 8:
                found.append(keys[index])
        return found^

    def map_get_bytes(self, key: String) raises -> List[UInt8]:
        var current = self._map_rightmost(self.root, key)
        if current.client_index < 0:
            raise Error("missing key")
        var block = self._get(current)
        if block.deleted:
            raise Error("missing key")
        if block.kind == 3:
            var raw = payload_bytes(block.payload)
            return raw^
        if block.kind == 8:
            raise Error("not binary")
        raise Error("missing key")

    def _subdoc_at(self, index: Int) raises -> Block:
        if index < 0:
            raise Error("insert index out of range")
        var seen = 0
        var client = self.start_client
        var clock = self.start_clock
        var walk_count = 0
        while client >= 0:
            var loc = self._loc_start(client, clock)
            if loc.client_index < 0:
                break
            var block = self._get(loc)
            var width = _element_width(block)
            if width > 0:
                if index < seen + width:
                    if block.kind == 9:
                        return block
                    raise Error("not a subdoc")
                seen += width
            client = block.right_client
            clock = block.right_clock
            walk_count += 1
            if walk_count > 1000000:
                break
        raise Error("insert index out of range")

    def subdoc_guid(self, index: Int) raises -> String:
        var block = self._subdoc_at(index)
        return block.text

    def subdoc_opts(self, index: Int) raises -> AnyValue:
        var block = self._subdoc_at(index)
        return any_at(block.payload, 0)

    def _map_subdoc(self, key: String) raises -> Block:
        var current = self._map_rightmost(self.root, key)
        if current.client_index < 0:
            raise Error("missing key")
        var block = self._get(current)
        if block.deleted:
            raise Error("missing key")
        if block.kind != 9:
            raise Error("not a subdoc")
        return block

    def map_subdoc_guid(self, key: String) raises -> String:
        var block = self._map_subdoc(key)
        return block.text

    def map_subdoc_opts(self, key: String) raises -> AnyValue:
        var block = self._map_subdoc(key)
        return any_at(block.payload, 0)

    def local_insert_type(
        mut self, index: Int, type_name: String, parent_client: Int = -1, parent_clock: Int = 0, name: String = "",
    ) raises -> Int:
        var type_ref = _type_ref_for(type_name)
        var head_client = self.start_client
        var head_clock = self.start_clock
        var parent = self.root
        if parent_client >= 0:
            _ = self._require_type(parent_client, parent_clock, 0)
            parent = String()
            head_client = -1
            head_clock = 0
            var head = self._type_head(parent_client, parent_clock)
            if head.client_index >= 0:
                var first = self._get(head)
                head_client = first.client
                head_clock = first.clock
        var spot = self._find_spot(head_client, head_clock, index, True)
        var clock = self.state(self.client_id)
        var item = Block(
            self.client_id,
            clock,
            1,
            spot.origin_client,
            spot.origin_clock,
            spot.right_origin_client,
            spot.right_origin_clock,
            parent,
            7,
            False,
            name if type_ref == 3 or type_ref == 5 else String(),
            String(),
            False,
            String(),
            type_ref,
            parent_client,
            parent_clock,
        )
        self._integrate(item, 0)
        self._merge_pass()
        return clock

    def nested_insert_type(
        mut self, parent_client: Int, parent_clock: Int, index: Int, type_name: String, name: String = "",
    ) raises -> Int:
        _ = self._require_type(parent_client, parent_clock, 0)
        return self.local_insert_type(index, type_name, parent_client, parent_clock, name)

    def local_insert_xml_element(mut self, index: Int, name: String) raises -> Int:
        var spot = self._find_spot(self.start_client, self.start_clock, index, True)
        var clock = self.state(self.client_id)
        var item = Block(
            self.client_id,
            clock,
            1,
            spot.origin_client,
            spot.origin_clock,
            spot.right_origin_client,
            spot.right_origin_clock,
            self.root,
            7,
            False,
            name,
            String(),
            False,
            String(),
            3,
            -1,
            0,
        )
        self._integrate(item, 0)
        self._merge_pass()
        return clock

    def local_insert_xml_hook(mut self, index: Int, name: String) raises -> Int:
        var spot = self._find_spot(self.start_client, self.start_clock, index, True)
        var clock = self.state(self.client_id)
        var item = Block(
            self.client_id,
            clock,
            1,
            spot.origin_client,
            spot.origin_clock,
            spot.right_origin_client,
            spot.right_origin_clock,
            self.root,
            7,
            False,
            name,
            String(),
            False,
            String(),
            5,
            -1,
            0,
        )
        self._integrate(item, 0)
        self._merge_pass()
        return clock

    def local_insert_xml_fragment(mut self, index: Int) raises -> Int:
        var spot = self._find_spot(self.start_client, self.start_clock, index, True)
        var clock = self.state(self.client_id)
        var item = Block(
            self.client_id,
            clock,
            1,
            spot.origin_client,
            spot.origin_clock,
            spot.right_origin_client,
            spot.right_origin_clock,
            self.root,
            7,
            False,
            String(),
            String(),
            False,
            String(),
            4,
            -1,
            0,
        )
        self._integrate(item, 0)
        self._merge_pass()
        return clock

    def local_insert_xml_text(
        mut self,
        parent_client: Int,
        parent_clock: Int,
        index: Int,
        text: String,
    ) raises -> Int:
        self._require_xml_parent(parent_client, parent_clock)
        var head_client = -1
        var head_clock = 0
        var head = self._type_head(parent_client, parent_clock)
        if head.client_index >= 0:
            var head_block = self._get(head)
            head_client = head_block.client
            head_clock = head_block.clock
        var spot = self._find_spot(head_client, head_clock, index, True)
        var clock = self.state(self.client_id)
        var node = Block(
            self.client_id,
            clock,
            1,
            spot.origin_client,
            spot.origin_clock,
            spot.right_origin_client,
            spot.right_origin_clock,
            String(),
            7,
            False,
            String(),
            String(),
            False,
            String(),
            6,
            parent_client,
            parent_clock,
        )
        self._integrate(node, 0)
        var width = utf16_length(text)
        if width > 0:
            var child = Block(
                self.client_id,
                self.state(self.client_id),
                width,
                -1,
                0,
                -1,
                0,
                String(),
                4,
                False,
                text,
                String(),
                False,
                String(),
                -1,
                self.client_id,
                clock,
            )
            self._integrate(child, 0)
        self._merge_pass()
        return clock

    def local_insert_root_xml_text(mut self, index: Int, text: String) raises -> Int:
        var spot = self._find_spot(self.start_client, self.start_clock, index, True)
        var clock = self.state(self.client_id)
        var node = Block(
            self.client_id,
            clock,
            1,
            spot.origin_client,
            spot.origin_clock,
            spot.right_origin_client,
            spot.right_origin_clock,
            self.root,
            7,
            False,
            String(),
            String(),
            False,
            String(),
            6,
            -1,
            0,
        )
        self._integrate(node, 0)
        var width = utf16_length(text)
        if width > 0:
            var child = Block(
                self.client_id,
                self.state(self.client_id),
                width,
                -1,
                0,
                -1,
                0,
                String(),
                4,
                False,
                text,
                String(),
                False,
                String(),
                -1,
                self.client_id,
                clock,
            )
            self._integrate(child, 0)
        self._merge_pass()
        return clock

    def _require_xml_parent(self, parent_client: Int, parent_clock: Int) raises:
        var loc = self._loc_start(parent_client, parent_clock)
        if loc.client_index < 0:
            raise Error("missing parent")
        var block = self._get(loc)
        if block.kind != 7 or block.deleted or (block.type_ref != 3 and block.type_ref != 4):
            raise Error("nested XML parent is not an element or fragment")

    def _nested_insert_xml_node(
        mut self, parent_client: Int, parent_clock: Int, index: Int, type_ref: Int, name: String,
    ) raises -> Int:
        self._require_xml_parent(parent_client, parent_clock)
        var head_client = -1
        var head_clock = 0
        var head = self._type_head(parent_client, parent_clock)
        if head.client_index >= 0:
            var first = self._get(head)
            head_client = first.client
            head_clock = first.clock
        var spot = self._find_spot(head_client, head_clock, index, True)
        var clock = self.state(self.client_id)
        var item = Block(
            self.client_id, clock, 1, spot.origin_client, spot.origin_clock,
            spot.right_origin_client, spot.right_origin_clock, String(), 7, False,
            name, String(), False, String(), type_ref, parent_client, parent_clock,
        )
        self._integrate(item, 0)
        self._merge_pass()
        return clock

    def nested_insert_xml_element(
        mut self, parent_client: Int, parent_clock: Int, index: Int, name: String,
    ) raises -> Int:
        return self._nested_insert_xml_node(parent_client, parent_clock, index, 3, name)

    def nested_insert_xml_fragment(
        mut self, parent_client: Int, parent_clock: Int, index: Int,
    ) raises -> Int:
        return self._nested_insert_xml_node(parent_client, parent_clock, index, 4, String())

    def nested_insert_xml_hook(
        mut self, parent_client: Int, parent_clock: Int, index: Int, name: String,
    ) raises -> Int:
        return self._nested_insert_xml_node(parent_client, parent_clock, index, 5, name)

    def local_map_set_type(
        mut self, key: String, type_name: String, parent_client: Int = -1, parent_clock: Int = 0, name: String = "",
    ) raises -> Int:
        var type_ref = _type_ref_for(type_name)
        var parent = self.root
        if parent_client >= 0:
            _ = self._require_keyed(parent_client, parent_clock)
            parent = String()
        var origin_client = -1
        var origin_clock = 0
        var current = self._map_rightmost(parent, key, parent_client, parent_clock)
        if current.client_index >= 0:
            var prev = self._get(current)
            origin_client = prev.client
            origin_clock = prev.clock + prev.length - 1
        var clock = self.state(self.client_id)
        var item = Block(
            self.client_id,
            clock,
            1,
            origin_client,
            origin_clock,
            -1,
            0,
            parent,
            7,
            False,
            name if type_ref == 3 or type_ref == 5 else String(),
            String(),
            True,
            key,
            type_ref,
            parent_client,
            parent_clock,
        )
        self._integrate(item, 0)
        self._merge_pass()
        return clock

    def nested_map_set_type(
        mut self, parent_client: Int, parent_clock: Int, key: String, type_name: String, name: String = "",
    ) raises -> Int:
        _ = self._require_keyed(parent_client, parent_clock)
        return self.local_map_set_type(key, type_name, parent_client, parent_clock, name)

    def nested_map_set(
        mut self, parent_client: Int, parent_clock: Int, key: String, value: AnyValue,
    ) raises:
        self._map_payload(parent_client, parent_clock, key, 8, encode_any_payload([value]))

    def nested_map_delete(
        mut self, parent_client: Int, parent_clock: Int, key: String
    ) raises:
        _ = self._require_keyed(parent_client, parent_clock)
        var current = self._map_rightmost("", key, parent_client, parent_clock)
        if current.client_index < 0:
            return
        if self._get(current).deleted:
            return
        self._mark_deleted(current)
        self._merge_pass()

    def nested_map_get(self, parent_client: Int, parent_clock: Int, key: String) raises -> AnyValue:
        _ = self._require_keyed(parent_client, parent_clock)
        var current = self._map_rightmost("", key, parent_client, parent_clock)
        if current.client_index < 0:
            raise Error("missing key")
        var block = self._get(current)
        if block.deleted:
            raise Error("missing key")
        if block.kind == 7:
            raise Error("nested type")
        if block.kind == 3:
            raise Error("binary value")
        if block.kind == 9:
            raise Error("subdoc")
        if block.kind != 8:
            raise Error("missing key")
        return any_at(block.payload, 0)

    def nested_map_has(self, parent_client: Int, parent_clock: Int, key: String) raises -> Bool:
        _ = self._require_keyed(parent_client, parent_clock)
        var current = self._map_rightmost("", key, parent_client, parent_clock)
        if current.client_index < 0:
            return False
        var block = self._get(current)
        if block.deleted:
            return False
        if block.kind == 8 or block.kind == 3 or block.kind == 7 or block.kind == 9:
            return True
        return False

    def nested_insert_any(
        mut self,
        parent_client: Int,
        parent_clock: Int,
        index: Int,
        values: List[AnyValue],
    ) raises:
        if len(values) == 0:
            _ = self._require_type(parent_client, parent_clock, 0)
            if index < 0 or index > self.nested_any_length(parent_client, parent_clock):
                raise Error("insert index out of range")
            return
        self._insert_payload(parent_client, parent_clock, index, 8, len(values), encode_any_payload(values))

    def nested_insert_bytes(
        mut self, parent_client: Int, parent_clock: Int, index: Int, data: List[UInt8],
    ) raises:
        self._insert_payload(parent_client, parent_clock, index, 3, 1, bytes_payload(data))

    def _insert_payload(
        mut self, parent_client: Int, parent_clock: Int, index: Int, kind: Int, width: Int, payload: String,
        append: Bool = False, text: String = "",
    ) raises:
        var head_client = self.start_client
        var head_clock = self.start_clock
        if parent_client >= 0:
            _ = self._require_type(parent_client, parent_clock, 0)
            var head = self._type_head(parent_client, parent_clock)
            head_client = -1
            head_clock = 0
            if head.client_index >= 0:
                var head_block = self._get(head)
                head_client = head_block.client
                head_clock = head_block.clock
        var spot: Spot
        if append:
            # Y.Array.push uses the structural tail, including tombstones.
            # Inserting at length instead stops before trailing tombstones.
            spot = Spot(-1, 0, -1, 0)
            while head_client >= 0:
                var tail = self._get(self._must_start(head_client, head_clock))
                spot.origin_client = tail.client
                spot.origin_clock = tail.clock + tail.length - 1
                head_client = tail.right_client
                head_clock = tail.right_clock
        else:
            spot = self._find_spot(head_client, head_clock, index, True)
        var item = Block(
            self.client_id,
            self.state(self.client_id),
            width,
            spot.origin_client,
            spot.origin_clock,
            spot.right_origin_client,
            spot.right_origin_clock,
            self.root if parent_client < 0 else String(),
            kind,
            False,
            text,
            payload,
            False,
            String(),
            -1,
            parent_client,
            parent_clock,
        )
        self._integrate(item, 0)
        self._merge_pass()

    def nested_get_any(self, parent_client: Int, parent_clock: Int, index: Int) raises -> AnyValue:
        _ = self._require_type(parent_client, parent_clock, 0)
        var head_client = -1
        var head_clock = 0
        var head = self._type_head(parent_client, parent_clock)
        if head.client_index >= 0:
            var head_block = self._get(head)
            head_client = head_block.client
            head_clock = head_block.clock
        return self._get_any_from(head_client, head_clock, index)

    def nested_any_length(self, parent_client: Int, parent_clock: Int) raises -> Int:
        _ = self._require_type(parent_client, parent_clock, 0)
        var head = self._type_head(parent_client, parent_clock)
        if head.client_index < 0:
            return 0
        var head_block = self._get(head)
        return self._any_from(head_block.client, head_block.clock)

    def nested_insert(mut self, parent_client: Int, parent_clock: Int, index: Int, text: String) raises:
        _ = self._require_string_parent(parent_client, parent_clock)
        var keys = List[String]()
        var values = List[String]()
        _ = self._edit_text_attributes(
            index, text, keys, values, True,
            parent_client=parent_client, parent_clock=parent_clock,
        )

    def nested_text_length(self, parent_client: Int, parent_clock: Int) raises -> Int:
        _ = self._require_string_parent(parent_client, parent_clock)
        var head = self._type_head(parent_client, parent_clock)
        if head.client_index < 0:
            return 0
        var first = self._get(head)
        return self._visible_from(first.client, first.clock)

    def nested_format_range(
        mut self, parent_client: Int, parent_clock: Int,
        index: Int, length: Int, key: String, json: String,
    ) raises:
        var extent = self.nested_text_length(parent_client, parent_clock)
        if index < 0 or length < 0 or index + length > extent:
            raise Error("delete past end")
        if length == 0:
            return
        var keys = List[String]()
        var values = List[String]()
        keys.append(key)
        values.append(json)
        _ = self._edit_text_attributes(
            index, String(), keys, values, False, 4, length,
            parent_client=parent_client, parent_clock=parent_clock,
        )

    def nested_to_string(self, parent_client: Int, parent_clock: Int) raises -> String:
        _ = self._require_string_parent(parent_client, parent_clock)
        var head = self._type_head(parent_client, parent_clock)
        if head.client_index < 0:
            return String()
        var head_block = self._get(head)
        return self._string_from(head_block.client, head_block.clock)

    def _xml_content_string(self, block: Block, offset: Int = 0) raises -> String:
        if block.kind == 8:
            return xml_any_string(any_at(block.payload, offset))
        if block.kind == 4:
            return block.text
        if block.kind == 5:
            var raw = block.json_any
            if len(raw.as_bytes()) == 0:
                raw = _parse_json_parts(block.text).right
            return xml_any_string(any_at(raw, 0))
        if block.kind == 3:
            return xml_any_string(AnyValue(116, 0, block.payload))
        if block.kind == 7:
            if block.type_ref == 2:
                var head = self._type_head(block.client, block.clock)
                if head.client_index < 0:
                    return String()
                var first = self._get(head)
                return self._string_from(first.client, first.clock)
            if block.type_ref == 0 or block.type_ref == 1:
                return "[object Object]"
            return self._xml_node(block)
        if block.kind == 9:
            return "[object Object]"
        raise Error("unsupported XML content")

    def _xml_attrs(self, parent_client: Int, parent_clock: Int) raises -> String:
        var keys = List[String]()
        for client_index in range(len(self.client_ids)):
            for block_index in range(len(self.blocks[client_index])):
                var block = self.blocks[client_index][block_index]
                if not block.has_parent_sub:
                    continue
                if block.parent_client != parent_client or block.parent_clock != parent_clock:
                    continue
                var seen = False
                for have in range(len(keys)):
                    if keys[have] == block.parent_sub:
                        seen = True
                        break
                if not seen:
                    keys.append(block.parent_sub)
        var count = len(keys)
        for left in range(count):
            for right in range(left + 1, count):
                if _xml_before(keys[right], keys[left]):
                    var swap = keys[left]
                    keys[left] = keys[right]
                    keys[right] = swap
        var out = String()
        for index in range(count):
            var key = keys[index]
            var current = self._map_rightmost("", key, parent_client, parent_clock)
            if current.client_index < 0:
                continue
            var live = self._get(current)
            if live.deleted or live.length < 1:
                continue
            out += " " + key + "=\"" + self._xml_content_string(live, live.length - 1) + "\""
        return out^

    def _xml_text_from(self, head_client: Int, head_clock: Int) raises -> String:
        var keys = List[String]()
        var values = List[String]()
        var out = String()
        var pending = String()
        var client = head_client
        var clock = head_clock
        var walk_count = 0
        while client >= 0:
            var loc = self._loc_start(client, clock)
            if loc.client_index < 0:
                break
            var block = self._get(loc)
            if not block.deleted and not block.has_parent_sub:
                if block.kind == 4:
                    pending += block.text
                elif block.kind == 6:
                    # Y.Text.toDelta flushes at every visible format marker.
                    if len(pending.as_bytes()) > 0:
                        out += xml_render_text(pending, keys, values)
                        pending = String()
                    var raw = block.json_any
                    if len(raw.as_bytes()) == 0:
                        raw = _parse_json_parts(block.text).right
                    var value = any_at(raw, 0)
                    var at = _format_index(keys, block.payload)
                    if value.tag == 126:
                        if at >= 0:
                            var kept_keys = List[String]()
                            var kept_values = List[String]()
                            for index in range(len(keys)):
                                if index != at:
                                    kept_keys.append(keys[index])
                                    kept_values.append(values[index])
                            keys = kept_keys^
                            values = kept_values^
                    elif at < 0:
                        keys.append(block.payload)
                        values.append(raw)
                    else:
                        values[at] = raw
                elif block.kind == 5 or block.kind == 7:
                    if len(pending.as_bytes()) > 0:
                        out += xml_render_text(pending, keys, values)
                        pending = String()
                    out += xml_render_text(self._xml_content_string(block), keys, values)
            client = block.right_client
            clock = block.right_clock
            walk_count += 1
            if walk_count > 1000000:
                raise Error("XML text walk")
        if len(pending.as_bytes()) > 0:
            out += xml_render_text(pending, keys, values)
        return out^

    def _xml_node(self, block: Block) raises -> String:
        if block.kind != 7:
            return String()
        if block.type_ref == 5:
            return "[object Object]"
        if block.type_ref == 6:
            var text_head = self._type_head(block.client, block.clock)
            if text_head.client_index < 0:
                return String()
            var text_block = self._get(text_head)
            return self._xml_text_from(text_block.client, text_block.clock)
        if block.type_ref == 4:
            var fragment_head = self._type_head(block.client, block.clock)
            if fragment_head.client_index < 0:
                return String()
            var fragment_block = self._get(fragment_head)
            return self._xml_from(fragment_block.client, fragment_block.clock)
        if block.type_ref != 3:
            return String()
        var name = _xml_lower(block.text)
        var attrs = self._xml_attrs(block.client, block.clock)
        var inner = String()
        var head = self._type_head(block.client, block.clock)
        if head.client_index >= 0:
            var head_block = self._get(head)
            inner = self._xml_from(head_block.client, head_block.clock)
        return "<" + name + attrs + ">" + inner + "</" + name + ">"

    def _xml_from(self, head_client: Int, head_clock: Int) raises -> String:
        var out = String()
        var client = head_client
        var clock = head_clock
        var walk_count = 0
        while client >= 0:
            var loc = self._loc_start(client, clock)
            if loc.client_index < 0:
                break
            var block = self._get(loc)
            if not block.deleted and not block.has_parent_sub:
                out += self._xml_node(block)
            client = block.right_client
            clock = block.right_clock
            walk_count += 1
            if walk_count > 1000000:
                break
        return out^


    def type_children(self) raises -> List[TypeChild]:
        return self._children_from(self.start_client, self.start_clock)

    def nested_type_children(self, parent_client: Int, parent_clock: Int) raises -> List[TypeChild]:
        var loc = self._loc_start(parent_client, parent_clock)
        if loc.client_index < 0:
            raise Error("missing parent")
        if self._get(loc).kind != 7:
            raise Error("nested parent is not a type")
        var head = self._type_head(parent_client, parent_clock)
        if head.client_index < 0:
            var children = List[TypeChild]()
            return children^
        var head_block = self._get(head)
        return self._children_from(head_block.client, head_block.clock)

    def root_is_parent_of(self, client: Int, clock: Int) -> Bool:
        var current_client = client
        var current_clock = clock
        var walk_count = 0
        while True:
            var loc = self._loc_start(current_client, current_clock)
            if loc.client_index < 0:
                return False
            var block = self._get(loc)
            if block.kind == 0:
                return False
            if block.parent_client < 0:
                return block.parent == self.root
            current_client = block.parent_client
            current_clock = block.parent_clock
            walk_count += 1
            if walk_count > 1000000:
                return False

    def is_parent_of(
        self,
        parent_client: Int,
        parent_clock: Int,
        child_client: Int,
        child_clock: Int,
    ) -> Bool:
        var current_client = child_client
        var current_clock = child_clock
        var walk_count = 0
        while True:
            var loc = self._loc_start(current_client, current_clock)
            if loc.client_index < 0:
                return False
            var block = self._get(loc)
            if block.parent_client == parent_client and block.parent_clock == parent_clock:
                return True
            if block.parent_client < 0:
                return False
            current_client = block.parent_client
            current_clock = block.parent_clock
            walk_count += 1
            if walk_count > 1000000:
                return False

    def _children_from(self, head_client: Int, head_clock: Int) raises -> List[TypeChild]:
        var children = List[TypeChild]()
        var client = head_client
        var clock = head_clock
        var walk_count = 0
        while client >= 0:
            var loc = self._loc_start(client, clock)
            if loc.client_index < 0:
                break
            var block = self._get(loc)
            if not block.has_parent_sub:
                children.append(
                    TypeChild(block.client, block.clock, block.length, block.deleted)
                )
            client = block.right_client
            clock = block.right_clock
            walk_count += 1
            if walk_count > 1000000:
                raise Error("type children did not settle")
        return children^

    def local_delete(
        mut self, index: Int, length: Int, collect: Bool = True, keep: Bool = False,
        parent_client: Int = -1, parent_clock: Int = 0, text: Bool = False,
    ) raises:
        if length < 0 or index < 0:
            raise Error("delete range")
        var is_text = text
        var head_client = self.start_client
        var head_clock = self.start_clock
        if parent_client >= 0:
            var parent_loc = self._loc_start(parent_client, parent_clock)
            if parent_loc.client_index < 0:
                raise Error("missing parent")
            var parent = self._get(parent_loc)
            if parent.kind != 7 or parent.deleted or (parent.type_ref != 0 and parent.type_ref != 2 and parent.type_ref != 3 and parent.type_ref != 4 and parent.type_ref != 6):
                raise Error("nested sequence")
            is_text = parent.type_ref == 2 or parent.type_ref == 6
            head_client = -1
            head_clock = 0
            var head = self._type_head(parent_client, parent_clock)
            if head.client_index >= 0:
                var first = self._get(head)
                head_client = first.client
                head_clock = first.clock
            if length > 0:
                var extent = self._any_from(head_client, head_clock)
                if parent.type_ref == 2 or parent.type_ref == 6:
                    extent = self._visible_from(head_client, head_clock)
                if index > extent or length > extent - index:
                    raise Error("delete past end")
        if length == 0:
            return
        var position = TextPosition(-1, 0)
        if is_text:
            position = self._text_position(index, parent_client=parent_client, parent_clock=parent_clock)
        var remaining = length
        var seen = 0
        var client = head_client
        var clock = head_clock
        var started = False
        while client >= 0 and remaining > 0:
            var loc = self._must_start(client, clock)
            var block = self._get(loc)
            var next_client = block.right_client
            var next_clock = block.right_clock
            if not block.deleted and block.kind != 6:
                if not started:
                    if seen + block.length <= index:
                        seen += block.length
                    else:
                        var diff = index - seen
                        if diff > 0:
                            loc = self._split(loc, diff)
                            block = self._get(loc)
                        started = True
                if started:
                    if block.length > remaining:
                        _ = self._split(loc, remaining)
                    self._mark_deleted(loc, collect, keep)
                    block = self._get(loc)
                    remaining -= block.length
                    next_client = block.right_client
                    next_clock = block.right_clock
            client = next_client
            clock = next_clock
        if remaining > 0:
            raise Error("delete past end")
        if is_text and position.right_client >= 0:
            _ = self._cleanup_text_delete_gap(position.right_client, position.right_clock, position.keys, position.values)
        self._merge_pass()

    def nested_delete(
        mut self, parent_client: Int, parent_clock: Int, index: Int, length: Int,
        collect: Bool = True, keep: Bool = False,
    ) raises:
        if parent_client < 0:
            raise Error("missing parent")
        self.local_delete(index, length, collect, keep, parent_client, parent_clock)

    def apply_update(mut self, data: List[UInt8]) raises:
        var reader = Reader(data)
        var incoming = self._read_blocks(reader)
        var deletes = DeleteSet.read(reader)
        if reader.remaining() != 0:
            raise Error("trailing update bytes")
        self._apply_blocks(incoming^, deletes)


    def encode_update(self) raises -> List[UInt8]:
        return self._export(List[StateClock]())

    def encode_update_v2(self) raises -> List[UInt8]:
        return self._export_v2(List[StateClock]())

    def apply_update_v2(mut self, data: List[UInt8]) raises:
        var dec = V2Decoder(data)
        var incoming = self._read_blocks_v2(dec)
        var deletes = dec.read_delete_set()
        if dec.remaining() != 0 or not dec.channels_done():
            raise Error("trailing update bytes")
        self._apply_blocks(incoming^, deletes)

    def _apply_blocks(mut self, var incoming: List[Block], deletes: DeleteSet) raises:
        # Duplicate transport deliveries must not grow the pending queue.
        # Different lengths can cover different suffixes of a split item.
        for waiting in self.pending:
            var duplicate = False
            for block in incoming:
                if block.client == waiting.client and block.clock == waiting.clock and block.length == waiting.length:
                    duplicate = True
                    break
            if not duplicate:
                incoming.append(waiting)
        # Each successful pass removes at least one entry. A dependency chain
        # can require one pass per client when the wire order is reversed.
        while len(incoming) > 0:
            var before = len(incoming)
            incoming = self._take(incoming)
            if len(incoming) == before:
                break
        self.pending = incoming^
        for index in range(len(deletes.clients)):
            var client = deletes.clients[index]
            for range_index in range(len(deletes.ranges_by_client[index])):
                var span = deletes.ranges_by_client[index][range_index]
                self._apply_delete(client, span.clock, span.length)
        self._flush_deletes()
        self.pending_deletes.sort_and_merge()
        self._merge_pass()

    def encode_diff(self, state_vector: List[UInt8]) raises -> List[UInt8]:
        return self._export(decode_state_vector(state_vector))

    def encode_diff_v2(self, state_vector: List[UInt8]) raises -> List[UInt8]:
        return self._export_v2(decode_state_vector(state_vector))

    def _export(self, clocks: List[StateClock], v2: Bool = False) raises -> List[UInt8]:
        var enc = V2Encoder()
        var body = Buf()
        var count = 0
        var merge_pending = len(self.pending) > 0 or len(self.pending_deletes.clients) > 0
        for client in self._encode_clients():
            var target = _state_clock(clocks, client)
            if not merge_pending:
                if self.state(client) > target:
                    if v2:
                        self._write_diff_client_v2(enc, body, client, target)
                    else:
                        self._write_diff_client(body, client, target)
                    count += 1
            elif self._write_coverage(body, enc, v2, self._pieces(client), target, True):
                count += 1
        var deletes = merge_delete_sets(self._delete_set(), self.pending_deletes)
        return _finish_update(count, body, deletes, enc, v2)

    def _export_v2(self, clocks: List[StateClock]) raises -> List[UInt8]:
        return self._export(clocks, True)

    # Blocks are in ascending clock order. A single client run with explicit
    # Skip structs preserves gaps when Yjs reads the run into its client map.
    def _write_coverage(
        self, mut buf: Buf, mut enc: V2Encoder, v2: Bool,
        blocks: List[Block], target: Int, raw_parent_info: Bool = False,
    ) raises -> Bool:
        var cursor = target
        var body = Buf()
        var count = 0
        for block in blocks:
            var end = block.clock + block.length
            if block.kind == SKIP_REF or end <= cursor:
                continue
            if count == 0:
                if v2:
                    enc.write_client(block.client)
                else:
                    body.write_varuint(block.client)
                cursor = max(cursor, block.clock)
                body.write_varuint(cursor)
            elif block.clock > cursor:
                if v2:
                    enc.write_info(SKIP_REF)
                else:
                    body.write_byte(SKIP_REF)
                body.write_varuint(block.clock - cursor)
                count += 1
                cursor = block.clock
            var encoded = block
            if raw_parent_info and (block.origin_client >= 0 or block.right_origin_client >= 0):
                # Yjs merges pending updates through its raw Item reader. An
                # inferred map key is unavailable there, including on the
                # integrated items participating in that merged export.
                encoded.has_parent_sub = False
            if v2:
                self._write_block_v2(enc, body, encoded, cursor - block.clock)
            else:
                self._write_block(body, encoded, cursor - block.clock)
            count += 1
            cursor = end
        if count == 0:
            return False
        buf.write_varuint(count)
        buf.write_bytes(body.data)
        return True

    def encode_transaction(
        self,
        state_vector: List[UInt8],
        var before_deletes: DeleteSet,
        var after_deletes: DeleteSet,
        v2: Bool = False,
    ) raises -> List[UInt8]:
        var deletes = _subtract_delete_sets(before_deletes^, after_deletes^)
        var decoded = decode_state_vector(state_vector)
        var clients = List[Int]()
        var clocks = List[Int]()
        for index in range(len(self.client_ids)):
            if len(self.blocks[index]) == 0:
                continue
            var client = self.client_ids[index]
            var target = 0
            for entry in range(len(decoded)):
                if decoded[entry].client == client:
                    target = decoded[entry].clock
            if self.state(client) > target:
                clients.append(client)
                clocks.append(target)
        var count = len(clients)
        for left in range(count):
            for right in range(left + 1, count):
                if clients[right] > clients[left]:
                    var swap_client = clients[left]
                    clients[left] = clients[right]
                    clients[right] = swap_client
                    var swap_clock = clocks[left]
                    clocks[left] = clocks[right]
                    clocks[right] = swap_clock
        deletes.sort_and_merge()
        if count == 0 and deletes.client_count() == 0:
            var empty = List[UInt8]()
            return empty^
        var body = Buf()
        var enc = V2Encoder()
        for index in range(count):
            if v2:
                self._write_diff_client_v2(enc, body, clients[index], clocks[index])
            else:
                self._write_diff_client(body, clients[index], clocks[index])
        return _finish_update(count, body, deletes, enc, v2)

    def encode_from_snapshot(
        self, clocks: List[StateClock], deletes: DeleteSet, v2: Bool = False
    ) raises -> List[UInt8]:
        var clients = List[Int]()
        var limits = List[Int]()
        for index in range(len(clocks)):
            var client = clocks[index].client
            var clock = clocks[index].clock
            var found = -1
            for have in range(len(clients)):
                if clients[have] == client:
                    found = have
                    break
            if found < 0:
                clients.append(client)
                limits.append(clock)
            else:
                limits[found] = clock
        var kept_clients = List[Int]()
        var kept_limits = List[Int]()
        for index in range(len(clients)):
            if limits[index] <= 0:
                continue
            if limits[index] > self.state(clients[index]):
                raise Error("snapshot exceeds integrated state")
            var probe = self._snapshot_pieces(clients[index], limits[index])
            if len(probe) == 0:
                continue
            kept_clients.append(clients[index])
            kept_limits.append(limits[index])
        var count = len(kept_clients)
        for left in range(count):
            for right in range(left + 1, count):
                if kept_clients[right] > kept_clients[left]:
                    var swap_client = kept_clients[left]
                    kept_clients[left] = kept_clients[right]
                    kept_clients[right] = swap_client
                    var swap_limit = kept_limits[left]
                    kept_limits[left] = kept_limits[right]
                    kept_limits[right] = swap_limit
        var body = Buf()
        var enc = V2Encoder()
        for index in range(count):
            var pieces = self._snapshot_pieces(kept_clients[index], kept_limits[index])
            if not self._write_coverage(body, enc, v2, pieces, 0):
                raise Error("client has no structs")
        return _finish_update(count, body, deletes, enc, v2)

    def _snapshot_pieces(self, client: Int, target: Int) raises -> List[Block]:
        var pieces = List[Block]()
        var index = self._client_index(client)
        if index < 0 or target <= 0:
            return pieces^
        var cursor = 0
        for block_index in range(len(self.blocks[index])):
            var stored = self.blocks[index][block_index]
            var block = stored
            if block.clock >= target:
                break
            if block.clock != cursor:
                raise Error("gapped client clock")
            var end = block.clock + block.length
            if end <= target:
                pieces.append(block)
                cursor = end
                continue
            var offset = target - block.clock
            if offset <= 0 or offset >= block.length:
                raise Error("struct offset")
            var prefix = block
            prefix.length = offset
            if block.kind == 4:
                var text_parts = split_utf16(block.text, offset)
                prefix.text = text_parts.left
            elif block.kind == 8:
                var any_parts = split_any_payload(block.payload, offset)
                prefix.payload = any_parts.left
            elif block.kind == 2:
                var json_parts = split_json_payload(block.payload, offset)
                prefix.payload = json_parts.left
            elif block.kind == 0 or block.kind == 1:
                pass
            elif block.kind == 3:
                raise Error("content binary cannot be split")
            elif block.kind == 5:
                raise Error("content embed cannot be split")
            elif block.kind == 6:
                raise Error("content format cannot be split")
            elif block.kind == 7:
                raise Error("content type cannot be split")
            elif block.kind == 9:
                raise Error("content doc cannot be split")
            else:
                raise Error("content kind is not implemented")
            pieces.append(prefix)
            break
        return pieces^

    def _write_diff_client(self, mut buf: Buf, client: Int, target: Int) raises:
        var index = self._client_index(client)
        if index < 0:
            raise Error("missing client")
        var start = -1
        for block_index in range(len(self.blocks[index])):
            var block = self.blocks[index][block_index]
            if target < block.clock + block.length:
                start = block_index
                break
        if start < 0:
            raise Error("state vector clock is past the client")
        buf.write_varuint(len(self.blocks[index]) - start)
        buf.write_varuint(client)
        buf.write_varuint(target)
        for block_index in range(start, len(self.blocks[index])):
            var block = self.blocks[index][block_index]
            var offset = 0
            if block_index == start:
                offset = target - block.clock
            if offset < 0:
                raise Error("gapped client clock")
            self._write_block(buf, block, offset)

    def _write_diff_client_v2(
        self, mut enc: V2Encoder, mut rest: Buf, client: Int, target: Int
    ) raises:
        var index = self._client_index(client)
        if index < 0:
            raise Error("missing client")
        var start = -1
        for block_index in range(len(self.blocks[index])):
            var block = self.blocks[index][block_index]
            if target < block.clock + block.length:
                start = block_index
                break
        if start < 0:
            raise Error("state vector clock is past the client")
        rest.write_varuint(len(self.blocks[index]) - start)
        enc.write_client(client)
        rest.write_varuint(target)
        for block_index in range(start, len(self.blocks[index])):
            var block = self.blocks[index][block_index]
            var offset = 0
            if block_index == start:
                offset = target - block.clock
            if offset < 0:
                raise Error("gapped client clock")
            self._write_block_v2(enc, rest, block, offset)

    def _client_index(self, client: Int) -> Int:
        for index in range(len(self.client_ids)):
            if self.client_ids[index] == client:
                return index
        return -1

    def _ensure_client(mut self, client: Int) -> Int:
        var index = self._client_index(client)
        if index >= 0:
            return index
        self.client_ids.append(client)
        var empty = List[Block]()
        self.blocks.append(empty^)
        return len(self.client_ids) - 1

    def _get(self, loc: Loc) -> Block:
        return self.blocks[loc.client_index][loc.block_index]

    def _set(mut self, loc: Loc, block: Block):
        self.blocks[loc.client_index][loc.block_index] = block

    def _loc_start(self, client: Int, clock: Int) -> Loc:
        var loc = self._find_containing(client, clock)
        if loc.client_index >= 0 and self.blocks[loc.client_index][loc.block_index].clock == clock:
            return loc^
        return Loc(-1, -1)

    def _must_start(self, client: Int, clock: Int) raises -> Loc:
        var loc = self._loc_start(client, clock)
        if loc.client_index < 0:
            raise Error("missing block")
        return loc^

    def _find_containing(self, client: Int, clock: Int) -> Loc:
        var index = self._client_index(client)
        if index < 0:
            return Loc(-1, -1)
        # Per-client blocks are clock ordered. Gaps wait in pending.
        var lo = 0
        var hi = len(self.blocks[index])
        while lo < hi:
            var mid = lo + (hi - lo) // 2
            var start = self.blocks[index][mid].clock
            if clock < start:
                hi = mid
            elif clock - start >= self.blocks[index][mid].length:
                lo = mid + 1
            else:
                return Loc(index, mid)
        return Loc(-1, -1)

    def _must_contain(self, client: Int, clock: Int) raises -> Loc:
        var loc = self._find_containing(client, clock)
        if loc.client_index < 0:
            raise Error("missing clock")
        return loc^

    def _split(mut self, loc: Loc, diff: Int) raises -> Loc:
        ref left = self.blocks[loc.client_index][loc.block_index]
        _check_split_kind(left.kind)
        if diff <= 0 or diff >= left.length:
            raise Error("split offset")
        var right = left
        if right.redone_client >= 0:
            right.redone_clock += diff
        right.clock = left.clock + diff
        right.length = left.length - diff
        right.origin_client = left.client
        right.origin_clock = left.clock + diff - 1
        right.left_client = left.client
        right.left_clock = left.clock
        _split_content(left.kind, left.text, left.payload, right.text, right.payload, diff)
        left.length = diff
        var far_client = right.right_client
        var far_clock = right.right_clock
        left.right_client = right.client
        left.right_clock = right.clock
        # The insertion can move every block. Retain IDs only across it.
        var client = right.client
        var clock = right.clock
        self.blocks[loc.client_index].insert(loc.block_index + 1, right^)
        self._relink_left(far_client, far_clock, client, clock)
        return Loc(loc.client_index, loc.block_index + 1)

    def _clean_end(mut self, client: Int, clock: Int) raises -> Loc:
        var loc = self._must_contain(client, clock)
        var block = self._get(loc)
        if clock != block.clock + block.length - 1:
            _ = self._split(loc, clock - block.clock + 1)
        return loc^

    def _clean_start(mut self, client: Int, clock: Int) raises -> Loc:
        var loc = self._must_contain(client, clock)
        var block = self._get(loc)
        if clock != block.clock:
            return self._split(loc, clock - block.clock)
        return loc^

    def _missing_origin(self, block: Block) -> Bool:
        if block.origin_client < 0 or block.origin_client == block.client:
            return False
        return block.origin_clock >= self.state(block.origin_client)

    def _missing_right(self, block: Block) -> Bool:
        if block.right_origin_client < 0 or block.right_origin_client == block.client:
            return False
        return block.right_origin_clock >= self.state(block.right_origin_client)

    def _missing_parent(self, block: Block) -> Bool:
        if block.parent_client < 0:
            return False
        return self._find_containing(block.parent_client, block.parent_clock).client_index < 0

    def _set_has_start(self, keys: List[IdKey], client: Int, clock: Int) -> Bool:
        for index in range(len(keys)):
            if keys[index].client == client and keys[index].clock == clock:
                return True
        return False

    def _set_has_item(self, keys: List[IdKey], client: Int, clock: Int) -> Bool:
        var loc = self._find_containing(client, clock)
        if loc.client_index < 0:
            return False
        var block = self._get(loc)
        return self._set_has_start(keys, block.client, block.clock)

    def _require_type(self, parent_client: Int, parent_clock: Int, type_ref: Int) raises -> Loc:
        var loc = self._loc_start(parent_client, parent_clock)
        if loc.client_index < 0:
            raise Error("missing parent")
        var block = self._get(loc)
        if block.kind != 7 or block.type_ref != type_ref or block.deleted:
            raise Error("nested type")
        return loc^

    def _require_keyed(self, parent_client: Int, parent_clock: Int) raises -> Loc:
        var loc = self._loc_start(parent_client, parent_clock)
        if loc.client_index < 0:
            raise Error("missing parent")
        var block = self._get(loc)
        if (
            block.kind != 7
            or block.deleted
            or (block.type_ref != 1 and block.type_ref != 3 and block.type_ref != 5)
        ):
            raise Error("nested type")
        return loc^

    def _require_string_parent(self, parent_client: Int, parent_clock: Int) raises -> Loc:
        var loc = self._loc_start(parent_client, parent_clock)
        if loc.client_index < 0:
            raise Error("missing parent")
        var block = self._get(loc)
        if block.kind != 7 or block.deleted or (block.type_ref != 2 and block.type_ref != 6):
            raise Error("nested type")
        return loc^

    def _type_head(self, parent_client: Int, parent_clock: Int) -> Loc:
        for client_index in range(len(self.client_ids)):
            for block_index in range(len(self.blocks[client_index])):
                var block = self.blocks[client_index][block_index]
                if block.has_parent_sub or block.left_client >= 0:
                    continue
                if block.parent_client == parent_client and block.parent_clock == parent_clock:
                    return Loc(client_index, block_index)
        return Loc(-1, -1)

    def _visible_from(self, head_client: Int, head_clock: Int) -> Int:
        var client = head_client
        var clock = head_clock
        var total = 0
        var walk_count = 0
        while client >= 0:
            var loc = self._loc_start(client, clock)
            if loc.client_index < 0:
                break
            var block = self._get(loc)
            total += _text_index_width(block)
            client = block.right_client
            clock = block.right_clock
            walk_count += 1
            if walk_count > 1000000:
                break
        return total

    def _any_from(self, head_client: Int, head_clock: Int) -> Int:
        var client = head_client
        var clock = head_clock
        var total = 0
        var walk_count = 0
        while client >= 0:
            var loc = self._loc_start(client, clock)
            if loc.client_index < 0:
                break
            var block = self._get(loc)
            total += _element_width(block)
            client = block.right_client
            clock = block.right_clock
            walk_count += 1
            if walk_count > 1000000:
                break
        return total

    def _string_from(self, head_client: Int, head_clock: Int) -> String:
        var client = head_client
        var clock = head_clock
        var out = String()
        var walk_count = 0
        while client >= 0:
            var loc = self._loc_start(client, clock)
            if loc.client_index < 0:
                break
            var block = self._get(loc)
            if not block.deleted and block.kind == 4:
                out += block.text
            client = block.right_client
            clock = block.right_clock
            walk_count += 1
            if walk_count > 1000000:
                break
        return out^

    def _get_any_from(self, head_client: Int, head_clock: Int, index: Int) raises -> AnyValue:
        if index < 0:
            raise Error("insert index out of range")
        var client = head_client
        var clock = head_clock
        var seen = 0
        var walk_count = 0
        while client >= 0:
            var loc = self._loc_start(client, clock)
            if loc.client_index < 0:
                break
            var block = self._get(loc)
            var width = _element_width(block)
            if width > 0:
                if index < seen + width:
                    if block.kind == 7:
                        raise Error("nested type")
                    if block.kind == 3:
                        raise Error("binary value")
                    if block.kind == 2:
                        raise Error("json content")
                    if block.kind == 9:
                        raise Error("subdoc")
                    return any_at(block.payload, index - seen)
                seen += width
            client = block.right_client
            clock = block.right_clock
            walk_count += 1
            if walk_count > 1000000:
                break
        raise Error("insert index out of range")

    def _clear_search_markers(mut self, parent: String, client: Int, clock: Int):
        var index = len(self._search_markers)
        while index > 0:
            index -= 1
            if self._search_markers[index].belongs_to(parent, client, clock):
                _ = self._search_markers.pop(index)

    def _search_markers_before_insert(mut self, item: Block) raises:
        if item.has_parent_sub or len(self._search_markers) == 0:
            return
        # The resolved CRDT predecessor is known to precede the insertion.
        # Only anchors inside that live block are provably unaffected without
        # another list traversal. Remote/undo insertions take this same path.
        var left = Loc(-1, -1)
        if item.left_client >= 0:
            left = self._loc_start(item.left_client, item.left_clock)
        var index = len(self._search_markers)
        while index > 0:
            index -= 1
            var marker = self._search_markers[index]
            if not marker.belongs_to(item.parent, item.parent_client, item.parent_clock):
                continue
            var retain = False
            if left.client_index >= 0:
                var block = self._get(left)
                retain = (
                    _element_width(block) > 0 and marker.client == block.client
                    and block.clock <= marker.clock
                    and marker.clock < block.clock + block.length
                )
            if not retain:
                _ = self._search_markers.pop(index)

    def _remember_search_marker(mut self, block: Block, index: Int):
        # Refresh by moving the entry to the end; discard the oldest at capacity.
        for slot in range(len(self._search_markers)):
            var marker = self._search_markers[slot]
            if marker.client == block.client and marker.clock == block.clock:
                _ = self._search_markers.pop(slot)
                break
        if len(self._search_markers) >= MAX_SEARCH_MARKERS:
            _ = self._search_markers.pop(0)
        self._search_markers.append(SearchMarker(block, index))

    def _find_spot(
        mut self,
        head_client: Int,
        head_clock: Int,
        index: Int,
        by_element: Bool,
    ) raises -> Spot:
        self._search_marker_steps = 0
        if index < 0:
            raise Error("insert index out of range")
        var left_client = -1
        var left_clock = 0
        var right_client = head_client
        var right_clock = head_clock
        var seen = 0
        if by_element and self._search_markers_enabled and head_client >= 0 and index > 0:
            var head = self._get(self._must_start(head_client, head_clock))
            var best = -1
            for slot in range(len(self._search_markers)):
                var marker = self._search_markers[slot]
                # Strictly before the query: jumping to a block at index would
                # skip preceding tombstones and change Y.Array insertion origins.
                if (marker.belongs_to(head.parent, head.parent_client, head.parent_clock)
                    and marker.index < index
                    and (best < 0 or marker.index > self._search_markers[best].index)):
                    best = slot
            if best >= 0:
                var marker = self._search_markers[best]
                var loc = self._find_containing(marker.client, marker.clock)
                if loc.client_index >= 0:
                    var block = self._get(loc)
                    # Merging may have absorbed the marked block into its left
                    # neighbor. Recover the start coordinate using the clock offset.
                    var start_index = marker.index - (marker.clock - block.clock)
                    if (_element_width(block) > 0 and not block.has_parent_sub
                        and marker.belongs_to(block.parent, block.parent_client, block.parent_clock)
                        and start_index >= 0):
                        left_client = block.left_client
                        left_clock = block.left_clock
                        right_client = block.client
                        right_clock = block.clock
                        seen = start_index
                    else:
                        _ = self._search_markers.pop(best)
                else:
                    _ = self._search_markers.pop(best)
        var marker_client = -1
        var marker_clock = 0
        var marker_index = 0
        while right_client >= 0:
            # Y.Array inserts before any tombstones at this boundary. Skipping
            # them changes both origins and concurrent replacement order.
            if by_element and seen >= index:
                break
            var loc = self._must_start(right_client, right_clock)
            var block = self._get(loc)
            self._search_marker_steps += 1
            var countable = False
            var width = 0
            if by_element:
                width = _element_width(block)
                countable = width > 0
            elif not block.deleted and block.kind != 6:
                width = block.length
                countable = True
            if countable:
                if seen >= index:
                    break
                marker_client = block.client
                marker_clock = block.clock
                marker_index = seen
                if seen + width > index:
                    var right_loc = self._split(loc, index - seen)
                    left_client = block.client
                    left_clock = block.clock
                    var right_block = self._get(right_loc)
                    right_client = right_block.client
                    right_clock = right_block.clock
                    break
                seen += width
            left_client = block.client
            left_clock = block.clock
            right_client = block.right_client
            right_clock = block.right_clock
        if right_client < 0 and seen < index:
            raise Error("insert index out of range")
        if by_element and self._search_markers_enabled and marker_client >= 0:
            self._remember_search_marker(
                self._get(self._must_start(marker_client, marker_clock)), marker_index,
            )
        var origin_client = -1
        var origin_clock = 0
        if left_client >= 0:
            var left_block = self._get(self._must_start(left_client, left_clock))
            origin_client = left_block.client
            origin_clock = left_block.clock + left_block.length - 1
        var right_origin_client = -1
        var right_origin_clock = 0
        if right_client >= 0:
            right_origin_client = right_client
            right_origin_clock = right_clock
        return Spot(origin_client, origin_clock, right_origin_client, right_origin_clock)

    def _map_head(
        self,
        parent: String,
        key: String,
        parent_client: Int = -1,
        parent_clock: Int = 0,
    ) -> Loc:
        for client_index in range(len(self.client_ids)):
            for block_index in range(len(self.blocks[client_index])):
                var block = self.blocks[client_index][block_index]
                if not block.has_parent_sub or block.parent_sub != key or block.left_client >= 0:
                    continue
                if parent_client >= 0:
                    if block.parent_client != parent_client or block.parent_clock != parent_clock:
                        continue
                else:
                    if block.parent_client >= 0 or block.parent != parent:
                        continue
                return Loc(client_index, block_index)
        return Loc(-1, -1)

    def _map_rightmost(
        self,
        parent: String,
        key: String,
        parent_client: Int = -1,
        parent_clock: Int = 0,
    ) raises -> Loc:
        var loc = self._map_head(parent, key, parent_client, parent_clock)
        if loc.client_index < 0:
            return Loc(loc.client_index, loc.block_index)
        var walk_count = 0
        while loc.client_index >= 0:
            var block = self._get(loc)
            if block.right_client < 0:
                return Loc(loc.client_index, loc.block_index)
            loc = self._must_start(block.right_client, block.right_clock)
            walk_count += 1
            if walk_count > 1000000:
                raise Error("map chain did not settle")
        raise Error("map chain did not settle")

    def _integrate(mut self, block: Block, offset: Int) raises:
        # Once a containing type is collected, its descendants have no live
        # sequence to join. This also covers origins inside merged GC ranges.
        if block.origin_client >= 0:
            var origin = self._get(self._must_contain(block.origin_client, block.origin_clock))
            if origin.kind == 0:
                self._append_gc(block, offset)
                return
        if block.right_origin_client >= 0:
            var right_origin = self._get(
                self._must_contain(block.right_origin_client, block.right_origin_clock)
            )
            if right_origin.kind == 0:
                self._append_gc(block, offset)
                return
        if block.parent_client >= 0:
            var parent = self._get(self._must_contain(block.parent_client, block.parent_clock))
            if parent.kind == 0 or parent.kind == 1:
                self._append_gc(block, offset)
                return
        if block.kind == 3 and offset > 0:
            raise Error("content binary cannot be split")
        if block.kind == 7 and offset > 0:
            raise Error("content type cannot be split")
        if block.kind == 5 and offset > 0:
            raise Error("content embed cannot be split")
        if block.kind == 6 and offset > 0:
            raise Error("content format cannot be split")
        if block.kind == 9 and offset > 0:
            raise Error("content doc cannot be split")
        var item = block
        if item.right_origin_client >= 0:
            var right_loc = self._clean_start(item.right_origin_client, item.right_origin_clock)
            var right_block = self._get(right_loc)
            item.right_client = right_block.client
            item.right_clock = right_block.clock
            item.right_origin_client = right_block.client
            item.right_origin_clock = right_block.clock
            if len(item.parent.as_bytes()) == 0:
                item.parent = right_block.parent
                item.has_parent_sub = right_block.has_parent_sub
                item.parent_sub = right_block.parent_sub
                item.parent_client = right_block.parent_client
                item.parent_clock = right_block.parent_clock
        if offset > 0:
            if item.kind == 4:
                var parts = split_utf16(item.text, offset)
                item.text = parts.right
            elif item.kind == 8:
                item.payload = split_any_payload(item.payload, offset).right
            elif item.kind == 2:
                item.payload = split_json_payload(item.payload, offset).right
            item.clock += offset
            item.length -= offset
            var left_loc = self._clean_end(item.client, item.clock - 1)
            var left_block = self._get(left_loc)
            item.left_client = left_block.client
            item.left_clock = left_block.clock
            item.origin_client = left_block.client
            item.origin_clock = left_block.clock + left_block.length - 1
            if len(item.parent.as_bytes()) == 0:
                item.parent = left_block.parent
                item.has_parent_sub = left_block.has_parent_sub
                item.parent_sub = left_block.parent_sub
                item.parent_client = left_block.parent_client
                item.parent_clock = left_block.parent_clock
        elif item.origin_client >= 0:
            var left_loc = self._clean_end(item.origin_client, item.origin_clock)
            var left_block = self._get(left_loc)
            item.left_client = left_block.client
            item.left_clock = left_block.clock
            item.origin_client = left_block.client
            item.origin_clock = left_block.clock + left_block.length - 1
            if len(item.parent.as_bytes()) == 0:
                item.parent = left_block.parent
                item.has_parent_sub = left_block.has_parent_sub
                item.parent_sub = left_block.parent_sub
                item.parent_client = left_block.parent_client
                item.parent_clock = left_block.parent_clock
        if item.parent_client < 0:
            _ = self._ensure_root(item.parent)
        if item.parent_client >= 0:
            var parent_loc = self._loc_start(item.parent_client, item.parent_clock)
            if parent_loc.client_index < 0:
                raise Error("missing parent")
            if self._get(parent_loc).kind != 7:
                raise Error("nested parent is not a type")
        var left_client = item.left_client
        var left_clock = item.left_clock
        var right_client = item.right_client
        var right_clock = item.right_clock
        var need = False
        if left_client < 0:
            if right_client < 0:
                need = True
            else:
                var right_block = self._get(self._must_start(right_client, right_clock))
                if right_block.left_client >= 0:
                    need = True
        else:
            var left_block = self._get(self._must_start(left_client, left_clock))
            if not _ids_equal(left_block.right_client, left_block.right_clock, right_client, right_clock):
                need = True
        if need:
            var other_client = -1
            var other_clock = 0
            if left_client >= 0:
                var left_block = self._get(self._must_start(left_client, left_clock))
                other_client = left_block.right_client
                other_clock = left_block.right_clock
            elif item.has_parent_sub:
                var head = self._map_head(
                    item.parent,
                    item.parent_sub,
                    item.parent_client,
                    item.parent_clock,
                )
                if head.client_index >= 0:
                    var head_block = self._get(head)
                    other_client = head_block.client
                    other_clock = head_block.clock
            elif item.parent_client >= 0:
                var type_head = self._type_head(item.parent_client, item.parent_clock)
                if type_head.client_index >= 0:
                    var type_block = self._get(type_head)
                    other_client = type_block.client
                    other_clock = type_block.clock
            else:
                var root_head = self._root_head(item.parent)
                other_client = root_head.client
                other_clock = root_head.clock
            var before = List[IdKey]()
            var conflicting = List[IdKey]()
            var walk_count = 0
            while other_client >= 0:
                if other_client == right_client and other_clock == right_clock:
                    break
                before.append(IdKey(other_client, other_clock))
                conflicting.append(IdKey(other_client, other_clock))
                var other = self._get(self._must_start(other_client, other_clock))
                if _ids_equal(item.origin_client, item.origin_clock, other.origin_client, other.origin_clock):
                    if other.client < item.client:
                        left_client = other.client
                        left_clock = other.clock
                        conflicting = List[IdKey]()
                    elif _ids_equal(
                        item.right_origin_client,
                        item.right_origin_clock,
                        other.right_origin_client,
                        other.right_origin_clock,
                    ):
                        break
                elif other.origin_client >= 0 and self._set_has_item(before, other.origin_client, other.origin_clock):
                    if not self._set_has_item(conflicting, other.origin_client, other.origin_clock):
                        left_client = other.client
                        left_clock = other.clock
                        conflicting = List[IdKey]()
                else:
                    break
                other_client = other.right_client
                other_clock = other.right_clock
                walk_count += 1
                if walk_count > 1000000:
                    raise Error("integrate did not settle")
            item.left_client = left_client
            item.left_clock = left_clock
        self._search_markers_before_insert(item)
        if item.left_client >= 0:
            var left_loc = self._must_start(item.left_client, item.left_clock)
            var left_block = self._get(left_loc)
            item.right_client = left_block.right_client
            item.right_clock = left_block.right_clock
            left_block.right_client = item.client
            left_block.right_clock = item.clock
            self._set(left_loc, left_block)
        elif item.has_parent_sub:
            var chain = self._map_head(
                item.parent,
                item.parent_sub,
                item.parent_client,
                item.parent_clock,
            )
            if chain.client_index >= 0:
                var chain_block = self._get(chain)
                # A competing assignment can become the chain head without
                # changing the original insertion order of this key.
                item.map_order = chain_block.map_order
                item.right_client = chain_block.client
                item.right_clock = chain_block.clock
            else:
                item.map_order = self._next_map_order
                self._next_map_order += 1
                item.right_client = -1
                item.right_clock = 0
        elif item.parent_client >= 0:
            var type_head = self._type_head(item.parent_client, item.parent_clock)
            if type_head.client_index >= 0:
                var type_block = self._get(type_head)
                item.right_client = type_block.client
                item.right_clock = type_block.clock
            else:
                item.right_client = -1
                item.right_clock = 0
        else:
            var root_head = self._root_head(item.parent)
            item.right_client = root_head.client
            item.right_clock = root_head.clock
            self._set_root_head(item.parent, item.client, item.clock)
        if item.right_client >= 0:
            var right_loc = self._must_start(item.right_client, item.right_clock)
            var right_block = self._get(right_loc)
            right_block.left_client = item.client
            right_block.left_clock = item.clock
            self._set(right_loc, right_block)
        var map_entry = item.has_parent_sub
        var placed_left_client = item.left_client
        var placed_left_clock = item.left_clock
        var placed_right_client = item.right_client
        var placed_parent_client = item.parent_client
        var placed_parent_clock = item.parent_clock
        var index = self._ensure_client(item.client)
        if item.clock != self.state(item.client):
            raise Error("integrated clock is not the next clock")
        if self.defer_merge:
            self._transaction_items.append(ID(item.client, item.clock))
        self.blocks[index].append(item^)
        if placed_parent_client >= 0:
            var parent = self._get(self._must_contain(placed_parent_client, placed_parent_clock))
            if parent.deleted:
                self._mark_deleted(Loc(index, len(self.blocks[index]) - 1), False)
        if map_entry:
            if placed_right_client < 0:
                if placed_left_client >= 0:
                    self._mark_deleted(self._must_start(placed_left_client, placed_left_clock))
            else:
                self._mark_deleted(Loc(index, len(self.blocks[index]) - 1))

    def _append_gc(mut self, block: Block, offset: Int) raises:
        var item = block
        if offset > 0:
            item.clock += offset
            item.length -= offset
        if item.length <= 0:
            return
        item.kind = 0
        item.deleted = True
        item.text = String()
        item.payload = String()
        item.json_any = String()
        item.format_identity = String()
        item.origin_client = -1
        item.origin_clock = 0
        item.right_origin_client = -1
        item.right_origin_clock = 0
        item.left_client = -1
        item.left_clock = 0
        item.right_client = -1
        item.right_clock = 0
        item.parent = String()
        item.has_parent_sub = False
        item.parent_sub = String()
        item.type_ref = -1
        item.parent_client = -1
        item.parent_clock = 0
        var index = self._ensure_client(item.client)
        if item.clock != self.state(item.client):
            raise Error("integrated clock is not the next clock")
        self.blocks[index].append(item^)

    def _take(mut self, blocks: List[Block]) raises -> List[Block]:
        var rest = List[Block]()
        for index in range(len(blocks)):
            var block = blocks[index]
            var known = self.state(block.client)
            if block.kind == 10:
                continue
            if block.clock + block.length <= known:
                continue
            if block.clock > known:
                rest.append(block)
                continue
            if block.kind == 0:
                self._append_gc(block, known - block.clock)
                continue
            if (
                self._missing_origin(block)
                or self._missing_right(block)
                or self._missing_parent(block)
            ):
                rest.append(block)
                continue
            self._integrate(block, known - block.clock)
        return rest^

    def _mark_deleted(mut self, loc: Loc, collect: Bool = True, keep: Bool = False) raises:
        var block = self._get(loc)
        if keep or self.retain_deleted:
            block.keep = True
        if block.deleted:
            if block.keep:
                self._set(loc, block)
            return
        if not block.has_parent_sub:
            self._clear_search_markers(block.parent, block.parent_client, block.parent_clock)
        if self.defer_merge:
            self._transaction_items.append(ID(block.client, block.clock))
        block.deleted = True
        self._set(loc, block)
        if block.kind == 7:
            for client_index in range(len(self.client_ids)):
                for block_index in range(len(self.blocks[client_index])):
                    var child = self.blocks[client_index][block_index]
                    if child.parent_client == block.client and child.parent_clock == block.clock:
                        self._mark_deleted(Loc(client_index, block_index), False, block.keep)
            if self._type_has_kept_content(block.client, block.clock):
                block.keep = True
        if (
            collect
            and not self.defer_merge
            and self.gc
            and not block.keep
            and self.gc_filter(block)
            and block.kind != 0
            and block.kind != 1
        ):
            if block.kind == 7:
                self._gc_nested_children(block.client, block.clock)
            _discard_content(block)
        self._set(loc, block)

    def _type_has_kept_content(self, parent_client: Int, parent_clock: Int) -> Bool:
        for client_index in range(len(self.client_ids)):
            for block_index in range(len(self.blocks[client_index])):
                var child = self.blocks[client_index][block_index]
                if child.parent_client == parent_client and child.parent_clock == parent_clock:
                    if child.keep:
                        return True
                    if child.kind == 7 and self._type_has_kept_content(child.client, child.clock):
                        return True
        return False

    def _gc_nested_children(mut self, parent_client: Int, parent_clock: Int) raises:
        self._clear_search_markers("", parent_client, parent_clock)
        for client_index in range(len(self.client_ids)):
            for block_index in range(len(self.blocks[client_index])):
                var child = self.blocks[client_index][block_index]
                if child.parent_client != parent_client or child.parent_clock != parent_clock:
                    continue
                if child.kind == 7:
                    self._gc_nested_children(child.client, child.clock)
                child.kind = 0
                child.deleted = True
                child.text = String()
                child.payload = String()
                child.json_any = String()
                child.format_identity = String()
                child.origin_client = -1
                child.origin_clock = 0
                child.right_origin_client = -1
                child.right_origin_clock = 0
                child.left_client = -1
                child.left_clock = 0
                child.right_client = -1
                child.right_clock = 0
                child.parent = String()
                child.parent_client = -1
                child.parent_clock = 0
                child.has_parent_sub = False
                child.parent_sub = String()
                child.type_ref = -1
                self._set(Loc(client_index, block_index), child)

    def _apply_delete(mut self, client: Int, clock: Int, length: Int) raises:
        if length <= 0:
            return
        var end = clock + length
        var known = self.state(client)
        if clock >= known:
            self.pending_deletes.add(client, clock, length)
            return
        if end > known:
            self.pending_deletes.add(client, known, end - known)
            end = known
        var cursor = clock
        while cursor < end:
            var loc = self._must_contain(client, cursor)
            var block = self._get(loc)
            if block.clock < cursor:
                loc = self._split(loc, cursor - block.clock)
                block = self._get(loc)
            if block.clock + block.length > end:
                _ = self._split(loc, end - block.clock)
            self._mark_deleted(loc, False)
            block = self._get(loc)
            cursor = block.clock + block.length

    def _flush_deletes(mut self) raises:
        # Replaying a range may queue its still-missing suffix. Drain only
        # the original batch and keep newly queued ranges for the next pass.
        var previous = DeleteSet()
        swap(previous, self.pending_deletes)
        for index in range(len(previous.clients)):
            var client = previous.clients[index]
            for span in previous.ranges_by_client[index]:
                self._apply_delete(client, span.clock, span.length)

    def _can_merge(self, left: Block, right: Block) -> Bool:
        if left.kind == 0 and right.kind == 0:
            return left.client == right.client and left.clock + left.length == right.clock
        if not _can_slice(left.kind):
            return False
        if left.client != right.client or left.kind != right.kind or left.deleted != right.deleted:
            return False
        if left.redone_client >= 0 or right.redone_client >= 0:
            return False
        if left.clock + left.length != right.clock:
            return False
        if left.right_client != right.client or left.right_clock != right.clock:
            return False
        if right.origin_client != left.client or right.origin_clock != left.clock + left.length - 1:
            return False
        return _ids_equal(
            left.right_origin_client,
            left.right_origin_clock,
            right.right_origin_client,
            right.right_origin_clock,
        )

    def _relink_left(mut self, client: Int, clock: Int, left_client: Int, left_clock: Int):
        if client >= 0:
            var far = self._loc_start(client, clock)
            if far.client_index >= 0:
                ref neighbor = self.blocks[far.client_index][far.block_index]
                neighbor.left_client = left_client
                neighbor.left_clock = left_clock

    def _merge_pass(mut self) raises:
        if self.defer_merge:
            return
        for ci in range(len(self.client_ids)):
            var bi = 0
            while bi + 1 < len(self.blocks[ci]):
                if not self._can_merge(self.blocks[ci][bi], self.blocks[ci][bi + 1]):
                    bi += 1
                    continue
                # Take ownership before borrowing the survivor. pop can shift
                # both the next item and the distant neighbor we need to fix.
                var right = self.blocks[ci].pop(bi + 1)
                ref left = self.blocks[ci][bi]
                _merge_content(left.kind, left.text, left.payload, right.text, right.payload)
                left.keep = left.keep or right.keep
                left.length += right.length
                left.right_client = right.right_client
                left.right_clock = right.right_clock
                var client = left.client
                var clock = left.clock
                self._relink_left(right.right_client, right.right_clock, client, clock)
                # Retry this pair. The survivor's start, origins and deletion
                # state are unchanged. No earlier pair can become mergeable.

    def try_gc(mut self) raises:
        self.try_gc(self.integrated_delete_set(), self.gc_filter)

    def try_gc(mut self, deletes: DeleteSet, gc_filter: GCFilter) raises:
        for index in range(len(deletes.clients)):
            var client = deletes.clients[index]
            for range_index in range(len(deletes.ranges_by_client[index])):
                var span = deletes.ranges_by_client[index][range_index]
                var cursor = span.clock
                var end = min(self.state(client), span.clock + span.length)
                while cursor < end:
                    var loc = self._must_contain(client, cursor)
                    var block = self._get(loc)
                    if block.deleted and not block.keep and gc_filter(block) and (
                        _gc_content(block.kind) or block.kind == 7
                    ):
                        if block.kind == 7 and self._type_has_kept_content(block.client, block.clock):
                            cursor = block.clock + block.length
                            continue
                        if block.clock < cursor:
                            loc = self._split(loc, cursor - block.clock)
                            block = self._get(loc)
                        if block.clock + block.length > end:
                            _ = self._split(loc, end - block.clock)
                            block = self._get(loc)
                        if block.kind == 7:
                            self._gc_nested_children(block.client, block.clock)
                        _discard_content(block)
                        self._set(loc, block)
                    var next = block.clock + block.length
                    if next <= cursor:
                        raise Error("try_gc did not advance")
                    cursor = next

    def integrated_delete_set(self) raises -> DeleteSet:
        var deletes = self._delete_set()
        deletes.sort_and_merge()
        return deletes^

    def deleted_structs(self, update: List[UInt8]) raises -> List[TypeChild]:
        var reader = Reader(update)
        _ = self._read_blocks(reader)
        var deletes = DeleteSet.read(reader)
        if reader.remaining() != 0:
            raise Error("trailing update bytes")
        var reported = List[TypeChild]()
        for client_index in range(len(deletes.clients)):
            var client = deletes.clients[client_index]
            var store_index = self._client_index(client)
            if store_index < 0 or len(self.blocks[store_index]) == 0:
                continue
            var clock_state = self.state(client)
            var range_count = len(deletes.ranges_by_client[client_index])
            for range_index in range(range_count):
                var span = deletes.ranges_by_client[client_index][range_index]
                if span.clock >= clock_state:
                    break
                self._report_deleted_span(reported, client, span.clock, span.length)
        return reported^

    def _report_deleted_span(
        self,
        mut reported: List[TypeChild],
        client: Int,
        clock_start: Int,
        length: Int,
    ) raises:
        if length <= 0:
            return
        var clock_end = clock_start + length
        var loc = self._find_containing(client, clock_start)
        if loc.client_index < 0:
            raise Error("missing clock")
        var index = loc.block_index
        var count = len(self.blocks[loc.client_index])
        while index < count:
            var block = self._get(Loc(loc.client_index, index))
            var report_clock = block.clock
            var report_length = block.length
            if block.kind != 0 and clock_start > block.clock:
                report_clock = clock_start
                report_length = block.clock + block.length - clock_start
            if block.kind != 0 and clock_end < report_clock + report_length:
                report_length = clock_end - report_clock
            reported.append(TypeChild(block.client, report_clock, report_length, block.deleted))
            index += 1
            if index >= count:
                break
            var next = self._get(Loc(loc.client_index, index))
            if next.clock >= clock_end:
                break

    def _delete_set(self) raises -> DeleteSet:
        var deletes = DeleteSet()
        for client_index in range(len(self.client_ids)):
            var client = self.client_ids[client_index]
            for block_index in range(len(self.blocks[client_index])):
                var block = self.blocks[client_index][block_index]
                if block.deleted:
                    deletes.add(client, block.clock, block.length)
        return deletes^

    def _pending_for(self, client: Int) -> List[Block]:
        var found = List[Block]()
        for index in range(len(self.pending)):
            if self.pending[index].client == client:
                found.append(self.pending[index])
        var count = len(found)
        for left in range(count):
            for right in range(left + 1, count):
                if found[right].clock < found[left].clock:
                    var swap = found[left]
                    found[left] = found[right]
                    found[right] = swap
        return found^

    def _pieces(self, client: Int) -> List[Block]:
        var pieces = List[Block]()
        var index = self._client_index(client)
        if index >= 0:
            for block_index in range(len(self.blocks[index])):
                pieces.append(self.blocks[index][block_index])
        var extra = self._pending_for(client)
        for extra_index in range(len(extra)):
            pieces.append(extra[extra_index])
        return pieces^

    def _encode_clients(self) -> List[Int]:
        var clients = List[Int]()
        for index in range(len(self.client_ids)):
            if len(self.blocks[index]) > 0:
                clients.append(self.client_ids[index])
        for index in range(len(self.pending)):
            var client = self.pending[index].client
            var seen = False
            for have in range(len(clients)):
                if clients[have] == client:
                    seen = True
            if not seen:
                clients.append(client)
        var count = len(clients)
        for left in range(count):
            for right in range(left + 1, count):
                if clients[right] > clients[left]:
                    var swap = clients[left]
                    clients[left] = clients[right]
                    clients[right] = swap
        return clients^

    def _write_block(self, mut buf: Buf, block: Block, offset: Int = 0) raises:
        if offset != 0 and block.kind == 3:
            raise Error("content binary cannot be split")
        if offset != 0 and block.kind == 7:
            raise Error("content type cannot be split")
        if offset != 0 and block.kind == 5:
            raise Error("content embed cannot be split")
        if offset != 0 and block.kind == 6:
            raise Error("content format cannot be split")
        if offset != 0 and block.kind == 9:
            raise Error("content doc cannot be split")
        if offset == 0:
            if block.kind == 0:
                buf.write_byte(0)
                buf.write_varuint(block.length)
                return
            if block.kind == 10:
                buf.write_byte(10)
                buf.write_varuint(block.length)
                return
            var info = block.kind
            if block.origin_client >= 0:
                info += 128
            if block.right_origin_client >= 0:
                info += 64
            if block.has_parent_sub:
                info += 32
            buf.write_byte(info)
            if block.origin_client >= 0:
                buf.write_varuint(block.origin_client)
                buf.write_varuint(block.origin_clock)
            if block.right_origin_client >= 0:
                buf.write_varuint(block.right_origin_client)
                buf.write_varuint(block.right_origin_clock)
            if block.origin_client < 0 and block.right_origin_client < 0:
                if block.parent_client >= 0:
                    buf.write_varuint(0)
                    buf.write_varuint(block.parent_client)
                    buf.write_varuint(block.parent_clock)
                else:
                    buf.write_byte(1)
                    _write_string(buf, block.parent)
                if block.has_parent_sub:
                    _write_string(buf, block.parent_sub)
            if block.kind == 4:
                if utf16_length(block.text) != block.length:
                    raise Error("string length does not match its clock length")
                _write_string(buf, block.text)
            elif block.kind == 1:
                buf.write_varuint(block.length)
            elif block.kind == 8:
                write_any_payload(buf, block.payload, 0, block.length)
            elif block.kind == 2:
                write_json_payload(buf, block.payload, 0, block.length)
            elif block.kind == 3:
                if block.length != 1:
                    raise Error("binary length is not 1")
                write_bytes_payload(buf, block.payload)
            elif block.kind == 7:
                if block.length != 1:
                    raise Error("type length is not 1")
                buf.write_varuint(block.type_ref)
                if block.type_ref == 3 or block.type_ref == 5:
                    _write_string(buf, block.text)
                elif (
                    block.type_ref != 0
                    and block.type_ref != 1
                    and block.type_ref != 2
                    and block.type_ref != 4
                    and block.type_ref != 6
                ):
                    raise Error("xml types are not implemented")
            elif block.kind == 5:
                if block.length != 1:
                    raise Error("embed length is not 1")
                if block.json_any != "":
                    _ = any_to_json(_js_normalize(any_at(block.json_any, 0)))
                _write_string(buf, block.text)
            elif block.kind == 6:
                if block.length != 1:
                    raise Error("format length is not 1")
                if block.json_any != "":
                    _ = any_to_json(_js_normalize(any_at(block.json_any, 0)))
                _write_string(buf, block.payload)
                _write_string(buf, block.text)
            elif block.kind == 9:
                if block.length != 1:
                    raise Error("subdoc length is not 1")
                _write_string(buf, block.text)
                write_any_value(buf, block.payload)
            else:
                raise Error("content kind is not implemented")
            return
        if offset < 0 or offset >= block.length:
            raise Error("struct offset")
        if block.kind == 0:
            buf.write_byte(0)
            buf.write_varuint(block.length - offset)
            return
        var info = block.kind + 128
        if block.right_origin_client >= 0:
            info += 64
        if block.has_parent_sub:
            info += 32
        buf.write_byte(info)
        buf.write_varuint(block.client)
        buf.write_varuint(block.clock + offset - 1)
        if block.right_origin_client >= 0:
            buf.write_varuint(block.right_origin_client)
            buf.write_varuint(block.right_origin_clock)
        if block.kind == 4:
            var text = split_utf16(block.text, offset).right
            if utf16_length(text) != block.length - offset:
                raise Error("string length does not match its clock length")
            _write_string(buf, text)
        elif block.kind == 1:
            buf.write_varuint(block.length - offset)
        elif block.kind == 8:
            write_any_payload(buf, block.payload, offset, block.length - offset)
        elif block.kind == 2:
            write_json_payload(buf, block.payload, offset, block.length - offset)
        else:
            raise Error("content kind is not implemented")

    def _write_json_v2(self, mut enc: V2Encoder, payload: String, offset: Int, count: Int) raises:
        enc.write_len(count)
        for index in range(count):
            enc.write_string(json_string_at(payload, offset + index))

    def _write_block_v2(self, mut enc: V2Encoder, mut rest: Buf, block: Block, offset: Int = 0) raises:
        if block.kind == GC_REF or block.kind == SKIP_REF:
            if offset < 0 or offset >= block.length:
                raise Error("struct offset")
            enc.write_info(block.kind)
            if block.kind == GC_REF:
                enc.write_len(block.length - offset)
            else:
                rest.write_varuint(block.length - offset)
            return
        if block.kind < 1 or block.kind > 9:
            raise Error("unknown content kind")
        if offset != 0:
            if offset < 0 or offset >= block.length:
                raise Error("struct offset")
            if block.kind == 3:
                raise Error("content binary cannot be split")
            if block.kind == 5:
                raise Error("content embed cannot be split")
            if block.kind == 6:
                raise Error("content format cannot be split")
            if block.kind == 7:
                raise Error("content type cannot be split")
            if block.kind == 9:
                raise Error("content doc cannot be split")
            var cut = block.kind + 128
            if block.right_origin_client >= 0:
                cut += 64
            if block.has_parent_sub:
                cut += 32
            enc.write_info(cut)
            enc.write_left_id(block.client, block.clock + offset - 1)
            if block.right_origin_client >= 0:
                enc.write_right_id(block.right_origin_client, block.right_origin_clock)
            if block.kind == 4:
                var text = split_utf16(block.text, offset).right
                if utf16_length(text) != block.length - offset:
                    raise Error("string length does not match its clock length")
                enc.write_string(text)
            elif block.kind == 8:
                enc.write_len(block.length - offset)
                write_any_values(rest, block.payload, offset, block.length - offset)
            elif block.kind == 2:
                self._write_json_v2(enc, block.payload, offset, block.length - offset)
            else:
                enc.write_len(block.length - offset)
            return
        var info = block.kind
        if block.origin_client >= 0:
            info += 128
        if block.right_origin_client >= 0:
            info += 64
        if block.has_parent_sub:
            info += 32
        enc.write_info(info)
        if block.origin_client >= 0:
            enc.write_left_id(block.origin_client, block.origin_clock)
        if block.right_origin_client >= 0:
            enc.write_right_id(block.right_origin_client, block.right_origin_clock)
        if block.origin_client < 0 and block.right_origin_client < 0:
            if block.parent_client >= 0:
                enc.write_parent_info(False)
                enc.write_left_id(block.parent_client, block.parent_clock)
            else:
                enc.write_parent_info(True)
                enc.write_string(block.parent)
            if block.has_parent_sub:
                enc.write_string(block.parent_sub)
        if block.kind == 4:
            if utf16_length(block.text) != block.length:
                raise Error("string length does not match its clock length")
            enc.write_string(block.text)
        elif block.kind == 5:
            if block.length != 1:
                raise Error("embed length is not 1")
            if len(block.json_any.as_bytes()) > 0:
                write_any_value(rest, block.json_any)
            else:
                write_embed_json(rest, block.text)
        elif block.kind == 6:
            if block.length != 1:
                raise Error("format length is not 1")
            enc.write_key(block.payload)
            if len(block.json_any.as_bytes()) > 0:
                write_any_value(rest, block.json_any)
            else:
                write_embed_json(rest, block.text)
        elif block.kind == 8:
            enc.write_len(block.length)
            write_any_values(rest, block.payload, 0, block.length)
        elif block.kind == 2:
            self._write_json_v2(enc, block.payload, 0, block.length)
        elif block.kind == 3:
            if block.length != 1:
                raise Error("binary length is not 1")
            write_bytes_payload(rest, block.payload)
        elif block.kind == 7:
            if block.length != 1:
                raise Error("type length is not 1")
            if (
                block.type_ref != 0
                and block.type_ref != 1
                and block.type_ref != 2
                and block.type_ref != 3
                and block.type_ref != 4
                and block.type_ref != 5
                and block.type_ref != 6
            ):
                raise Error("update v2 is not implemented")
            enc.write_type_ref(block.type_ref)
            if block.type_ref == 3 or block.type_ref == 5:
                enc.write_key(block.text)
        elif block.kind == 9:
            if block.length != 1:
                raise Error("subdoc length is not 1")
            enc.write_string(block.text)
            write_any_value(rest, block.payload)
        else:
            enc.write_len(block.length)

    def _read_blocks(self, mut reader: Reader, keep_skips: Bool = False) raises -> List[Block]:
        var incoming = List[Block]()
        var client_count = reader.read_varuint()
        for _ in range(client_count):
            var struct_count = reader.read_varuint()
            var client = reader.read_varuint()
            var clock = reader.read_varuint()
            for _ in range(struct_count):
                var info = reader.read_byte()
                var kind = info & 31
                if kind == 0 or kind == 10:
                    if kind == SKIP_REF and info != SKIP_REF:
                        raise Error("invalid skip info flags")
                    var length = reader.read_varuint()
                    _check_struct_range(clock, length)
                    if kind == 0 or (keep_skips and kind == 10):
                        var block = Block(
                            client,
                            clock,
                            length,
                            -1,
                            0,
                            -1,
                            0,
                            String(),
                            kind,
                            kind == 0,
                            String(),
                            String(),
                            False,
                            String(),
                        )
                        incoming.append(block^)
                    clock += length
                    continue
                var has_parent_sub = (info & 32) != 0
                var origin_client = -1
                var origin_clock = 0
                var right_origin_client = -1
                var right_origin_clock = 0
                if (info & 128) != 0:
                    origin_client = reader.read_varuint()
                    origin_clock = reader.read_varuint()
                if (info & 64) != 0:
                    right_origin_client = reader.read_varuint()
                    right_origin_clock = reader.read_varuint()
                var parent = String()
                var parent_sub = String()
                var parent_client = -1
                var parent_clock = 0
                if origin_client < 0 and right_origin_client < 0:
                    var parent_info = reader.read_varuint()
                    if parent_info == 1:
                        parent = _read_string(reader)
                    elif parent_info == 0:
                        parent_client = reader.read_varuint()
                        parent_clock = reader.read_varuint()
                    else:
                        raise Error("parent info is not implemented")
                    if has_parent_sub:
                        parent_sub = _read_string(reader)
                var text = String()
                var payload = String()
                var json_any = String()
                var type_ref = -1
                var deleted = False
                var length: Int
                if kind == 4:
                    text = _read_string(reader)
                    length = utf16_length(text)
                elif kind == 1:
                    length = reader.read_varuint()
                    deleted = True
                elif kind == 8:
                    length = reader.read_varuint()
                    if length <= 0:
                        raise Error("struct length must be > 0")
                    payload = read_any_payload(reader, length)
                elif kind == 2:
                    length = reader.read_varuint()
                    if length <= 0:
                        raise Error("struct length must be > 0")
                    payload = read_json_payload(reader, length)
                elif kind == 3:
                    payload = read_bytes_payload(reader)
                    length = 1
                elif kind == 7:
                    type_ref = reader.read_varuint()
                    if type_ref == 3 or type_ref == 5:
                        text = _read_string(reader)
                    elif (
                        type_ref != 0
                        and type_ref != 1
                        and type_ref != 2
                        and type_ref != 4
                        and type_ref != 6
                    ):
                        raise Error("xml types are not implemented")
                    length = 1
                elif kind == 5:
                    var value = _parse_json_parts(_read_string(reader))
                    text = value.left
                    json_any = value.right
                    length = 1
                elif kind == 6:
                    payload = _read_string(reader)
                    var value = _parse_json_parts(_read_string(reader))
                    text = value.left
                    json_any = value.right
                    length = 1
                elif kind == 9:
                    text = _read_string(reader)
                    payload = read_any_value(reader)
                    length = 1
                else:
                    raise Error("content kind is not implemented")
                _check_struct_range(clock, length)
                var block = Block(
                    client,
                    clock,
                    length,
                    origin_client,
                    origin_clock,
                    right_origin_client,
                    right_origin_clock,
                    parent,
                    kind,
                    deleted,
                    text,
                    payload,
                    has_parent_sub,
                    parent_sub,
                    type_ref,
                    parent_client,
                    parent_clock,
                )
                block.json_any = json_any
                incoming.append(block^)
                clock += length
        return incoming^

    def _read_blocks_v2(self, mut dec: V2Decoder, project_json: Bool = True) raises -> List[Block]:
        var incoming = List[Block]()
        var client_count = dec.read_varuint()
        for _ in range(client_count):
            var struct_count = dec.read_varuint()
            var client = dec.read_client()
            var clock = dec.read_varuint()
            for _ in range(struct_count):
                var info = dec.read_info()
                var kind = info & 31
                if kind == GC_REF or kind == SKIP_REF:
                    if kind == SKIP_REF and info != SKIP_REF:
                        raise Error("invalid skip info flags")
                    var length = dec.read_len() if kind == GC_REF else dec.read_varuint()
                    _check_struct_range(clock, length)
                    incoming.append(Block(
                        client, clock, length, -1, 0, -1, 0, String(), kind,
                        kind == GC_REF, String(), String(), False, String(),
                    ))
                    clock += length
                    continue
                if kind < 1 or kind > 9:
                    raise Error("unknown content kind")
                var has_parent_sub = (info & 32) != 0
                var origin_client = -1
                var origin_clock = 0
                var right_origin_client = -1
                var right_origin_clock = 0
                if (info & 128) != 0:
                    origin_client = dec.read_client()
                    origin_clock = dec.read_left_clock()
                if (info & 64) != 0:
                    right_origin_client = dec.read_client()
                    right_origin_clock = dec.read_right_clock()
                var parent = String()
                var parent_sub = String()
                var parent_client = -1
                var parent_clock = 0
                if origin_client < 0 and right_origin_client < 0:
                    var parent_info = dec.read_parent_info()
                    if parent_info == 1:
                        parent = dec.read_string()
                    elif parent_info == 0:
                        parent_client = dec.read_client()
                        parent_clock = dec.read_left_clock()
                    else:
                        raise Error("parent info is not implemented")
                    if has_parent_sub:
                        parent_sub = dec.read_string()
                var text = String()
                var payload = String()
                var json_any = String()
                var type_ref = -1
                var deleted = False
                var length: Int
                if kind == 4:
                    text = dec.read_string()
                    length = utf16_length(text)
                elif kind == 5:
                    var value = _read_v2_embed(dec, project_json)
                    text = value.left
                    json_any = value.right
                    length = 1
                elif kind == 6:
                    payload = dec.read_key()
                    var value = _read_v2_json(dec, project_json)
                    text = value.left
                    json_any = value.right
                    length = 1
                elif kind == 8:
                    length = dec.read_len()
                    if length <= 0:
                        raise Error("struct length must be > 0")
                    payload = read_any_payload(dec.rest, length)
                elif kind == 2:
                    length = dec.read_len()
                    if length <= 0:
                        raise Error("struct length must be > 0")
                    var json_values = List[String]()
                    for _ in range(length):
                        json_values.append(dec.read_string())
                    payload = encode_json_payload(json_values)
                elif kind == 3:
                    payload = read_bytes_payload(dec.rest)
                    length = 1
                elif kind == 7:
                    type_ref = dec.read_type_ref()
                    if type_ref == 3 or type_ref == 5:
                        text = dec.read_key()
                    elif (
                        type_ref != 0
                        and type_ref != 1
                        and type_ref != 2
                        and type_ref != 4
                        and type_ref != 6
                    ):
                        raise Error("update v2 is not implemented")
                    length = 1
                elif kind == 9:
                    text = dec.read_string()
                    payload = read_any_value(dec.rest)
                    length = 1
                else:
                    length = dec.read_len()
                    deleted = True
                _check_struct_range(clock, length)
                var block = Block(
                    client,
                    clock,
                    length,
                    origin_client,
                    origin_clock,
                    right_origin_client,
                    right_origin_clock,
                    parent,
                    kind,
                    deleted,
                    text,
                    payload,
                    has_parent_sub,
                    parent_sub,
                    type_ref,
                    parent_client,
                    parent_clock,
                )
                block.json_any = json_any
                if kind == 6 and project_json:
                    var semantic = List[AnyValue]()
                    semantic.append(_js_normalize(any_at(json_any, 0)))
                    block.format_identity = _format_value_identity(
                        text, encode_any_payload(semantic), String(client) + "/" + String(clock),
                    )
                incoming.append(block^)
                clock += length
        return incoming^


    def delete_delta(self, var before: DeleteSet) raises -> DeleteSet:
        var after = self.integrated_delete_set()
        return _subtract_delete_sets(before^, after^)

    def clock_is_deleted(self, client: Int, clock: Int) -> Bool:
        var loc = self._find_containing(client, clock)
        if loc.client_index < 0:
            return True
        var block = self._get(loc)
        if block.kind == 0:
            return True
        return block.deleted

    def follow_redone(mut self, client: Int, clock: Int) raises -> StateClock:
        var next_client = client
        var next_clock = clock
        var walk_count = 0
        while True:
            var loc = self._must_contain(next_client, next_clock)
            var block = self._get(loc)
            if block.kind != 0 and block.clock < next_clock:
                loc = self._split(loc, next_clock - block.clock)
                block = self._get(loc)
            if block.kind == 0 or block.redone_client < 0:
                return StateClock(block.client, block.clock)
            next_client = block.redone_client
            next_clock = block.redone_clock
            walk_count += 1
            if walk_count > 1000000:
                raise Error("redone did not settle")

    def delete_kept(mut self, client: Int, clock: Int, length: Int) raises:
        self._apply_delete(client, clock, length)
        self._keep_range(client, clock, length)
        self._merge_pass()

    def _keep_range(mut self, client: Int, clock: Int, length: Int) raises:
        if length <= 0:
            return
        var end = clock + length
        var cursor = clock
        var walk_count = 0
        while cursor < end:
            if cursor >= self.state(client):
                return
            var loc = self._must_contain(client, cursor)
            var block = self._get(loc)
            if block.clock < cursor:
                loc = self._split(loc, cursor - block.clock)
                block = self._get(loc)
            if block.clock + block.length > end:
                _ = self._split(loc, end - block.clock)
                block = self._get(loc)
            block.keep = True
            self._set(loc, block)
            var next = block.clock + block.length
            if next <= cursor:
                raise Error("keep did not advance")
            cursor = next
            walk_count += 1
            if walk_count > 1000000:
                raise Error("keep did not settle")


    def _parent_is(self, block: Block, parent_client: Int, parent_clock: Int) -> Bool:
        if parent_client < 0:
            return block.parent_client < 0
        return block.parent_client == parent_client and block.parent_clock == parent_clock

    def _redo_side(
        mut self,
        client: Int,
        clock: Int,
        parent_client: Int,
        parent_clock: Int,
        to_right: Bool,
    ) raises -> StateClock:
        var side_client = client
        var side_clock = clock
        var walk_count = 0
        while side_client >= 0:
            var trace_client = side_client
            var trace_clock = side_clock
            var trace_guard = 0
            while trace_client >= 0:
                var trace = self._get(self._must_start(trace_client, trace_clock))
                if self._parent_is(trace, parent_client, parent_clock):
                    return StateClock(trace.client, trace.clock)
                if trace.redone_client < 0:
                    break
                var followed = self.follow_redone(trace.client, trace.clock)
                trace_client = followed.client
                trace_clock = followed.clock
                trace_guard += 1
                if trace_guard > 1000000:
                    raise Error("redo did not settle")
            var stepped = self._get(self._must_start(side_client, side_clock))
            if to_right:
                side_client = stepped.right_client
                side_clock = stepped.right_clock
            else:
                side_client = stepped.left_client
                side_clock = stepped.left_clock
            walk_count += 1
            if walk_count > 1000000:
                raise Error("redo did not settle")
        return StateClock(-1, 0)

    def _redo_linked(mut self, loc: Loc) raises -> Bool:
        var block = self._get(loc)
        if block.kind < 2 or block.kind > 9:
            return False
        var item_client = block.client
        var item_clock = block.clock
        var parent_client = -1
        var parent_clock = 0
        var parent_name = block.parent
        if block.parent_client >= 0:
            parent_client = block.parent_client
            parent_clock = block.parent_clock
            var parent_block = self._get(self._must_start(parent_client, parent_clock))
            if parent_block.deleted and parent_block.redone_client >= 0:
                var followed = self.follow_redone(parent_block.client, parent_block.clock)
                parent_client = followed.client
                parent_clock = followed.clock
            elif parent_block.deleted:
                return False
            parent_name = String()
        var left_client = -1
        var left_clock = 0
        if block.left_client >= 0:
            var left = self._redo_side(
                block.left_client,
                block.left_clock,
                parent_client,
                parent_clock,
                False,
            )
            left_client = left.client
            left_clock = left.clock
        var right = self._redo_side(item_client, item_clock, parent_client, parent_clock, True)
        var placed = self._must_start(item_client, item_clock)
        block = self._get(placed)
        if block.redone_client >= 0:
            return False
        var origin_client = -1
        var origin_clock = 0
        if left_client >= 0:
            var left_block = self._get(self._must_start(left_client, left_clock))
            origin_client = left_block.client
            origin_clock = left_block.clock + left_block.length - 1
        var right_client = -1
        var right_clock = 0
        if right.client >= 0:
            right_client = right.client
            right_clock = right.clock
        var out_parent = parent_name
        var out_parent_client = -1
        var out_parent_clock = 0
        if parent_client >= 0:
            out_parent = String()
            out_parent_client = parent_client
            out_parent_clock = parent_clock
        var new_clock = self.state(self.client_id)
        block.redone_client = self.client_id
        block.redone_clock = new_clock
        self._set(placed, block)
        var item = Block(
            self.client_id,
            new_clock,
            block.length,
            origin_client,
            origin_clock,
            right_client,
            right_clock,
            out_parent,
            block.kind,
            False,
            block.text,
            block.payload,
            False,
            String(),
            block.type_ref,
            out_parent_client,
            out_parent_clock,
        )
        item.json_any = block.json_any
        item.format_identity = _format_projection_value(block) if block.kind == 6 else block.format_identity
        item.keep = True
        self._integrate(item, 0)
        self._merge_pass()
        return True

    def redo_text(
        mut self, client: Int, clock: Int, length: Int, insertions: DeleteSet,
        ignore_remote_map_changes: Bool = False,
    ) raises -> Bool:
        if length <= 0:
            return False
        var loc = self._must_contain(client, clock)
        var block = self._get(loc)
        if block.kind < 2 or block.kind > 9:
            return False
        if block.clock < clock:
            loc = self._split(loc, clock - block.clock)
            block = self._get(loc)
        if block.length > length:
            _ = self._split(loc, length)
            block = self._get(loc)
        if block.redone_client >= 0:
            return False
        if block.has_parent_sub:
            return self._redo_map(loc, insertions, ignore_remote_map_changes)
        if block.kind != 8 or block.parent_client >= 0:
            return self._redo_linked(loc)
        var payload = block.payload
        var parent = block.parent
        var origin_client = -1
        var origin_clock = 0
        if block.left_client >= 0:
            var left = self._get(self._must_start(block.left_client, block.left_clock))
            origin_client = left.client
            origin_clock = left.clock + left.length - 1
        var right_client = block.client
        var right_clock = block.clock
        var item_length = block.length
        var new_clock = self.state(self.client_id)
        block.redone_client = self.client_id
        block.redone_clock = new_clock
        self._set(loc, block)
        var item = Block(
            self.client_id,
            new_clock,
            item_length,
            origin_client,
            origin_clock,
            right_client,
            right_clock,
            parent,
            8,
            False,
            String(),
            payload,
            False,
            String(),
        )
        item.json_any = block.json_any
        item.format_identity = _format_projection_value(block) if block.kind == 6 else block.format_identity
        item.keep = True
        self._integrate(item, 0)
        self._merge_pass()
        return True

    def _redo_map(mut self, loc: Loc, replaceable: DeleteSet, ignore_remote_map_changes: Bool) raises -> Bool:
        var block = self._get(loc)
        var item_client = block.client
        var item_clock = block.clock
        var item_length = block.length
        var payload = block.payload
        var parent = block.parent
        var parent_sub = block.parent_sub
        var parent_client = block.parent_client
        var parent_clock = block.parent_clock
        if parent_client >= 0:
            var parent_block = self._get(self._must_start(parent_client, parent_clock))
            if parent_block.deleted and parent_block.redone_client >= 0:
                var followed = self.follow_redone(parent_client, parent_clock)
                parent_client = followed.client
                parent_clock = followed.clock
            elif parent_block.deleted:
                return False
        var origin_client = -1
        var origin_clock = 0
        if block.right_client < 0 or ignore_remote_map_changes:
            var current = self._map_rightmost(parent, parent_sub, parent_client, parent_clock)
            if current.client_index >= 0:
                var current_block = self._get(current)
                origin_client = current_block.client
                origin_clock = current_block.clock + current_block.length - 1
        else:
            var left_client = block.client
            var left_clock = block.clock
            var conflict = False
            var walk_count = 0
            while True:
                var left_block = self._get(self._must_start(left_client, left_clock))
                if left_block.right_client < 0:
                    break
                var right_block = self._get(
                    self._must_start(left_block.right_client, left_block.right_clock)
                )
                var right_id = ID(right_block.client, right_block.clock)
                if right_block.redone_client < 0 and not replaceable.is_deleted(right_id):
                    conflict = True
                    break
                left_client = right_block.client
                left_clock = right_block.clock
                var stepped = self._get(self._must_start(left_client, left_clock))
                while stepped.redone_client >= 0:
                    var followed = self.follow_redone(stepped.client, stepped.clock)
                    left_client = followed.client
                    left_clock = followed.clock
                    stepped = self._get(self._must_start(left_client, left_clock))
                walk_count += 1
                if walk_count > 1000000:
                    raise Error("redo did not settle")
            if conflict:
                return False
            var chosen = self._get(self._must_start(left_client, left_clock))
            if (
                chosen.parent != parent
                or chosen.parent_client != parent_client
                or chosen.parent_clock != parent_clock
            ):
                var current = self._map_rightmost(parent, parent_sub, parent_client, parent_clock)
                if current.client_index >= 0:
                    chosen = self._get(current)
                    origin_client = chosen.client
                    origin_clock = chosen.clock + chosen.length - 1
            else:
                origin_client = chosen.client
                origin_clock = chosen.clock + chosen.length - 1
        var placed = self._must_start(item_client, item_clock)
        block = self._get(placed)
        if block.redone_client >= 0:
            return False
        var new_clock = self.state(self.client_id)
        block.redone_client = self.client_id
        block.redone_clock = new_clock
        self._set(placed, block)
        var item = Block(
            self.client_id,
            new_clock,
            item_length,
            origin_client,
            origin_clock,
            -1,
            0,
            parent,
            block.kind,
            False,
            block.text,
            payload,
            True,
            parent_sub,
            block.type_ref,
            parent_client,
            parent_clock,
        )
        item.json_any = block.json_any
        item.format_identity = _format_projection_value(block) if block.kind == 6 else block.format_identity
        item.keep = True
        self._integrate(item, 0)
        self._merge_pass()
        return True



struct _OrderedBlock(ImplicitlyCopyable):
    var block: Block
    var order: Int

    def __init__(out self, block: Block, order: Int):
        self.block = block
        self.order = order


def _client_seen(clients: List[Int], client: Int) -> Bool:
    for index in range(len(clients)):
        if clients[index] == client:
            return True
    return False


def _prefix_clock(group: List[Block]) -> Int:
    if len(group) == 0:
        return 0
    if group[0].clock != 0:
        return 0
    var end_clock = group[0].clock + group[0].length
    var stopped = group[0].kind == 10
    for index in range(1, len(group)):
        if stopped:
            break
        var block = group[index]
        if block.clock != end_clock:
            break
        if block.kind == 10:
            stopped = True
        else:
            end_clock = block.clock + block.length
    return end_clock


def encode_state_vector_from_update(update: List[UInt8]) raises -> List[UInt8]:
    return _vector_from_blocks(decode_update(update).blocks)


def _vector_from_blocks(blocks: List[Block]) raises -> List[UInt8]:
    var clients = List[Int]()
    for index in range(len(blocks)):
        var client = blocks[index].client
        if not _client_seen(clients, client):
            clients.append(client)
    var out_clients = List[Int]()
    var out_clocks = List[Int]()
    for client_index in range(len(clients)):
        var client = clients[client_index]
        var group = List[Block]()
        for index in range(len(blocks)):
            if blocks[index].client == client:
                group.append(blocks[index])
        var end_clock = _prefix_clock(group)
        if end_clock != 0:
            out_clients.append(client)
            out_clocks.append(end_clock)
    var buf = Buf()
    buf.write_varuint(len(out_clients))
    for index in range(len(out_clients)):
        buf.write_varuint(out_clients[index])
        buf.write_varuint(out_clocks[index])
    return buf.as_list()


def parse_update_meta(update: List[UInt8]) raises -> UpdateMeta:
    return _meta_from_blocks(decode_update(update).blocks)


def _meta_from_blocks(blocks: List[Block]) raises -> UpdateMeta:
    var clients = List[Int]()
    var from_clocks = List[Int]()
    var to_clocks = List[Int]()
    for index in range(len(blocks)):
        var client = blocks[index].client
        var start = blocks[index].clock
        var end = start + blocks[index].length
        var found = -1
        for have in range(len(clients)):
            if clients[have] == client:
                found = have
                break
        if found < 0:
            clients.append(client)
            from_clocks.append(start)
            to_clocks.append(end)
        else:
            to_clocks[found] = end
    var meta = UpdateMeta()
    for index in range(len(clients)):
        meta.from_pairs.append(StateClock(clients[index], from_clocks[index]))
        meta.to_pairs.append(StateClock(clients[index], to_clocks[index]))
    return meta^



struct DecodedStruct(ImplicitlyCopyable):
    var client: Int
    var clock: Int
    var length: Int
    var content_ref: Int

    def __init__(out self, client: Int, clock: Int, length: Int, content_ref: Int):
        self.client = client
        self.clock = clock
        self.length = length
        self.content_ref = content_ref


struct DecodedDelete(ImplicitlyCopyable):
    var client: Int
    var clock: Int
    var length: Int

    def __init__(out self, client: Int, clock: Int, length: Int):
        self.client = client
        self.clock = clock
        self.length = length


struct DecodedUpdate:
    var structs: List[DecodedStruct]
    var deletes: List[DecodedDelete]
    var blocks: List[Block]

    def __init__(out self):
        self.structs = List[DecodedStruct]()
        self.deletes = List[DecodedDelete]()
        self.blocks = List[Block]()

    def encode(self) raises -> List[UInt8]:
        var scratch = Store(0, "text")
        var blocks = List[Block]()
        for index in range(len(self.blocks)):
            blocks.append(self.blocks[index])
        var starts = _run_starts(blocks)
        var buf = Buf()
        buf.write_varuint(len(starts))
        for run in range(len(starts)):
            var start = starts[run]
            var end = len(blocks)
            if run + 1 < len(starts):
                end = starts[run + 1]
            buf.write_varuint(end - start)
            buf.write_varuint(blocks[start].client)
            buf.write_varuint(blocks[start].clock)
            for block_index in range(start, end):
                scratch._write_block(buf, blocks[block_index])
        var deletes = List[DecodedDelete]()
        for index in range(len(self.deletes)):
            deletes.append(self.deletes[index])
        var client_count = 0
        var cursor = 0
        while cursor < len(deletes):
            var client = deletes[cursor].client
            client_count += 1
            cursor += 1
            while cursor < len(deletes) and deletes[cursor].client == client:
                cursor += 1
        buf.write_varuint(client_count)
        cursor = 0
        while cursor < len(deletes):
            var client = deletes[cursor].client
            var range_start = cursor
            cursor += 1
            while cursor < len(deletes) and deletes[cursor].client == client:
                cursor += 1
            buf.write_varuint(client)
            buf.write_varuint(cursor - range_start)
            for range_index in range(range_start, cursor):
                buf.write_varuint(deletes[range_index].clock)
                buf.write_varuint(deletes[range_index].length)
        return buf.as_list()

    def encode_v2(self) raises -> List[UInt8]:
        var scratch = Store(0, "text")
        var blocks = List[Block]()
        for index in range(len(self.blocks)):
            blocks.append(self.blocks[index])
        var starts = _run_starts(blocks)
        var enc = V2Encoder()
        var rest = Buf()
        rest.write_varuint(len(starts))
        for run in range(len(starts)):
            var start = starts[run]
            var end = len(blocks)
            if run + 1 < len(starts):
                end = starts[run + 1]
            rest.write_varuint(end - start)
            enc.write_client(blocks[start].client)
            rest.write_varuint(blocks[start].clock)
            for block_index in range(start, end):
                scratch._write_block_v2(enc, rest, blocks[block_index])
        var delete_set = DeleteSet()
        for index in range(len(self.deletes)):
            delete_set.add(
                self.deletes[index].client,
                self.deletes[index].clock,
                self.deletes[index].length,
            )
        var ds_bytes = delete_set.encode_v2()
        for byte_index in range(len(ds_bytes)):
            rest.write_byte(Int(ds_bytes[byte_index]))
        return enc.finish(rest.as_list())


def decode_update(update: List[UInt8]) raises -> DecodedUpdate:
    var scratch = Store(0, "text")
    var reader = Reader(update)
    var blocks = scratch._read_blocks(reader, True)
    var delete_set = DeleteSet.read(reader)
    if reader.remaining() != 0:
        raise Error("trailing update bytes")
    var decoded = DecodedUpdate()
    for index in range(len(blocks)):
        var block = blocks[index]
        decoded.blocks.append(block)
        decoded.structs.append(
            DecodedStruct(block.client, block.clock, block.length, block.kind)
        )
    for client_index in range(len(delete_set.clients)):
        var client = delete_set.clients[client_index]
        for range_index in range(len(delete_set.ranges_by_client[client_index])):
            var span = delete_set.ranges_by_client[client_index][range_index]
            decoded.deletes.append(DecodedDelete(client, span.clock, span.length))
    return decoded^


def decode_update_v2(update: List[UInt8]) raises -> DecodedUpdate:
    var scratch = Store(0, "text")
    var dec = V2Decoder(update)
    var blocks = scratch._read_blocks_v2(dec)
    var delete_set = dec.read_delete_set()
    if dec.remaining() != 0 or not dec.channels_done():
        raise Error("trailing update bytes")
    var decoded = DecodedUpdate()
    for index in range(len(blocks)):
        var block = blocks[index]
        decoded.blocks.append(block)
        decoded.structs.append(
            DecodedStruct(block.client, block.clock, block.length, block.kind)
        )
    for client_index in range(len(delete_set.clients)):
        var client = delete_set.clients[client_index]
        for range_index in range(len(delete_set.ranges_by_client[client_index])):
            var span = delete_set.ranges_by_client[client_index][range_index]
            decoded.deletes.append(DecodedDelete(client, span.clock, span.length))
    return decoded^


def _decimal(value: Int) -> String:
    if value == 0:
        return "0"
    var digits = String("0123456789")
    var raw = digits.as_bytes()
    var magnitude = value
    var parts = List[Int]()
    while magnitude > 0:
        parts.append(magnitude % 10)
        magnitude = magnitude // 10
    var out = String()
    var index = len(parts) - 1
    while index >= 0:
        out += chr(Int(raw[parts[index]]))
        index -= 1
    return out^


def _log_decoded(decoded: DecodedUpdate) -> String:
    var out = String()
    var started = False
    for index in range(len(decoded.structs)):
        if started:
            out += "\n"
        started = True
        var item = decoded.structs[index]
        out += "struct "
        out += _decimal(item.client)
        out += " "
        out += _decimal(item.clock)
        out += " "
        out += _decimal(item.length)
        out += " "
        out += _decimal(item.content_ref)
    for index in range(len(decoded.deletes)):
        if started:
            out += "\n"
        started = True
        var item = decoded.deletes[index]
        out += "delete "
        out += _decimal(item.client)
        out += " "
        out += _decimal(item.clock)
        out += " "
        out += _decimal(item.length)
    return out^


def _log_id(client: Int, clock: Int) -> String:
    if client < 0:
        return "null"
    return "[" + _decimal(client) + "," + _decimal(clock) + "]"


def _log_content_detail(block: Block) raises -> String:
    # Preserve the representation instead of projecting Any through JSON.
    # BigInts, undefined values, NaN payloads, and byte arrays stay inspectable.
    return (
        "{\"text\":" + _json_quote(block.text)
        + ",\"payload\":" + _json_quote(block.payload)
        + ",\"any\":" + _json_quote(block.json_any)
        + ",\"typeRef\":" + (_decimal(block.type_ref) if block.type_ref >= 0 else "null")
        + "}"
    )


def _log_block_detail(block: Block) raises -> String:
    return (
        "{\"id\":" + _log_id(block.client, block.clock)
        + ",\"length\":" + _decimal(block.length)
        + ",\"contentRef\":" + _decimal(block.kind)
        + ",\"origin\":" + _log_id(block.origin_client, block.origin_clock)
        + ",\"rightOrigin\":" + _log_id(block.right_origin_client, block.right_origin_clock)
        + ",\"left\":" + _log_id(block.left_client, block.left_clock)
        + ",\"right\":" + _log_id(block.right_client, block.right_clock)
        + ",\"parentName\":" + _json_quote(block.parent)
        + ",\"parentId\":" + _log_id(block.parent_client, block.parent_clock)
        + ",\"parentSub\":" + _json_quote(block.parent_sub)
        + ",\"hasParentSub\":" + ("true" if block.has_parent_sub else "false")
        + ",\"deleted\":" + ("true" if block.deleted or block.kind == 10 else "false")
        + ",\"redone\":" + _log_id(block.redone_client, block.redone_clock)
        + ",\"keep\":" + ("true" if block.keep else "false")
        + ",\"content\":" + _log_content_detail(block)
        + "}"
    )


def _log_decoded_detail(decoded: DecodedUpdate) raises -> String:
    var out = String("{\"structs\":[")
    for index in range(len(decoded.blocks)):
        if index > 0:
            out += ","
        out += _log_block_detail(decoded.blocks[index])
    out += "],\"deleteSet\":["
    for index in range(len(decoded.deletes)):
        if index > 0:
            out += ","
        var item = decoded.deletes[index]
        out += "{\"client\":" + _decimal(item.client)
        out += ",\"clock\":" + _decimal(item.clock)
        out += ",\"length\":" + _decimal(item.length) + "}"
    out += "]}"
    return out^


def log_update(update: List[UInt8], detailed: Bool = False) raises -> String:
    """Return compact diagnostics, or raw document content when opted in."""
    var decoded = decode_update(update)
    if detailed:
        return _log_decoded_detail(decoded)
    var text = _log_decoded(decoded)
    return text^


def log_update_v2(update: List[UInt8], detailed: Bool = False) raises -> String:
    """Return compact diagnostics, or raw document content when opted in."""
    var decoded = decode_update_v2(update)
    if detailed:
        return _log_decoded_detail(decoded)
    var text = _log_decoded(decoded)
    return text^


def _repeat_digit(digit: Int, count: Int) -> String:
    var out = String()
    var ch = chr(48 + digit)
    for _ in range(count):
        out += ch
    return out^


def _brace_i(value: Int) -> String:
    return "{\"i\":" + _decimal(value) + "}"


def _remember(
    mut keys: List[String],
    mut values: List[String],
    key: String,
    made: String,
) -> String:
    for index in range(len(keys)):
        if keys[index] == key:
            var found = values[index]
            return found^
    var written = made
    keys.append(key)
    values.append(written)
    return written^


def _json_composite(text: String) -> Bool:
    var raw = text.as_bytes()
    if len(raw) == 0:
        return False
    var first = Int(raw[0])
    return first == 123 or first == 91


def _int_copies(value: Int, count: Int) raises -> String:
    var values = List[AnyValue]()
    var item = any_int(value)
    for _ in range(count):
        values.append(item)
    return encode_any_payload(values)


def _json_copies(value: Int, count: Int) raises -> String:
    var text = _decimal(value)
    var values = List[String]()
    for _ in range(count):
        values.append(text)
    return encode_json_payload(values)


def _one_byte(value: Int) -> String:
    var raw = List[UInt8]()
    raw.append(UInt8(value % 256))
    return bytes_payload(raw)


def _obfuscate(mut decoded: DecodedUpdate, formatting: Bool, subdocs: Bool, yxml: Bool) raises:
    var counter = 0
    var map_keys = List[String]()
    var map_reps = List[String]()
    var name_keys = List[String]()
    var name_reps = List[String]()
    var format_keys = List[String]()
    var format_reps = List[String]()
    var value_keys = List[String]()
    var value_reps = List[String]()
    value_keys.append("null")
    value_reps.append("null")
    for index in range(len(decoded.blocks)):
        var block = decoded.blocks[index]
        if block.kind == 0 or block.kind == 10:
            continue
        var mark = counter
        if block.kind == 4:
            block.text = _repeat_digit(mark % 10, utf16_length(block.text))
        elif block.kind == 8:
            block.payload = _int_copies(mark, block.length)
        elif block.kind == 2:
            block.payload = _json_copies(mark, block.length)
        elif block.kind == 3:
            block.payload = _one_byte(mark)
        elif block.kind == 5:
            block.text = "{}"
            block.json_any = String()
            block.format_identity = String()
        elif block.kind == 9:
            if subdocs:
                block.text = _decimal(mark)
                block.payload = "7600"
        elif block.kind == 7:
            if yxml and (block.type_ref == 3 or block.type_ref == 5):
                var made = "node-" + _decimal(mark)
                if block.type_ref == 5:
                    made = "hook-" + _decimal(mark)
                var original = block.text
                block.text = _remember(name_keys, name_reps, original, made)
        elif block.kind == 6:
            if formatting:
                block.json_any = String()
                block.format_identity = String()
                var key_made = _decimal(mark)
                var original_key = block.payload
                block.payload = _remember(format_keys, format_reps, original_key, key_made)
                var rendered = _brace_i(mark)
                if _json_composite(block.text):
                    block.text = rendered
                else:
                    var original_value = block.text
                    block.text = _remember(value_keys, value_reps, original_value, rendered)
        elif block.kind != 1:
            raise Error("content kind is not implemented")
        if block.has_parent_sub and block.parent_sub != "":
            var key_made = _decimal(mark)
            var original_sub = block.parent_sub
            block.parent_sub = _remember(map_keys, map_reps, original_sub, key_made)
        counter += 1
        decoded.blocks[index] = block


def obfuscate_update(
    data: List[UInt8], formatting: Bool = True, subdocs: Bool = True, yxml: Bool = True,
) raises -> List[UInt8]:
    var decoded = decode_update(data)
    _obfuscate(decoded, formatting, subdocs, yxml)
    return decoded.encode()


def obfuscate_update_v2(
    data: List[UInt8], formatting: Bool = True, subdocs: Bool = True, yxml: Bool = True,
) raises -> List[UInt8]:
    var decoded = decode_update_v2(data)
    _obfuscate(decoded, formatting, subdocs, yxml)
    return decoded.encode_v2()


def _state_clock(clocks: List[StateClock], client: Int) -> Int:
    var state = 0
    for index in range(len(clocks)):
        if clocks[index].client == client:
            state = clocks[index].clock
    return state


def clocks_contain_update(
    clocks: List[StateClock], deletes: DeleteSet, update: List[UInt8]
) raises -> Bool:
    var scratch = Store(0, "text")
    var reader = Reader(update)
    var blocks = scratch._read_blocks(reader, True)
    var update_deletes = DeleteSet.read(reader)
    if reader.remaining() != 0:
        raise Error("trailing update bytes")
    for index in range(len(blocks)):
        var block = blocks[index]
        var state = _state_clock(clocks, block.client)
        if state < block.clock + block.length:
            return False
    var merged = merge_delete_sets(deletes, update_deletes)
    return delete_sets_equal(deletes, merged)


def _sort_client_blocks(mut bucket: List[_OrderedBlock]):
    var count = len(bucket)
    for left in range(count):
        for right in range(left + 1, count):
            var left_block = bucket[left]
            var right_block = bucket[right]
            var move_right = False
            if right_block.block.clock < left_block.block.clock:
                move_right = True
            elif right_block.block.clock == left_block.block.clock and right_block.order < left_block.order:
                move_right = True
            if move_right:
                bucket[left] = right_block
                bucket[right] = left_block


def _finish_update(count: Int, body: Buf, deletes: DeleteSet, mut enc: V2Encoder, v2: Bool) raises -> List[UInt8]:
    var buf = Buf()
    buf.write_varuint(count)
    buf.write_bytes(body.data)
    if v2:
        buf.write_bytes(deletes.encode_v2())
        return enc.finish(buf.as_list())
    deletes.write(buf)
    return buf.as_list()


def merge_updates(updates: List[List[UInt8]], v2: Bool = False) raises -> List[UInt8]:
    if len(updates) == 1:
        if v2:
            _ = decode_update_v2(updates[0])
        else:
            _ = decode_update(updates[0])
        return updates[0].copy()
    var scratch = Store(0, "text")
    var merged = DeleteSet()
    var flat = List[_OrderedBlock]()
    var next_order = 0
    for update_index in range(len(updates)):
        var decoded = decode_update_v2(updates[update_index]) if v2 else decode_update(updates[update_index])
        var deletes = DeleteSet()
        for span in decoded.deletes:
            deletes.add(span.client, span.clock, span.length)
        for block in decoded.blocks:
            if block.kind != SKIP_REF:
                flat.append(_OrderedBlock(block, next_order))
                next_order += 1
        var combined = merge_delete_sets(merged, deletes)
        merged = combined^
    var clients = List[Int]()
    for index in range(len(flat)):
        var client = flat[index].block.client
        if not _client_seen(clients, client):
            clients.append(client)
    var client_count = len(clients)
    for left in range(client_count):
        for right in range(left + 1, client_count):
            if clients[right] > clients[left]:
                var swap = clients[left]
                clients[left] = clients[right]
                clients[right] = swap
    var buf = Buf()
    var enc = V2Encoder()
    for client_index in range(len(clients)):
        var client = clients[client_index]
        var bucket = List[_OrderedBlock]()
        for index in range(len(flat)):
            if flat[index].block.client == client:
                bucket.append(flat[index])
        _sort_client_blocks(bucket)
        var blocks = List[Block]()
        for entry in bucket:
            blocks.append(entry.block)
        _ = scratch._write_coverage(buf, enc, v2, blocks, 0)
    return _finish_update(len(clients), buf, merged, enc, v2)


def _run_starts(blocks: List[Block]) -> List[Int]:
    var starts = List[Int]()
    var index = 0
    while index < len(blocks):
        starts.append(index)
        var client = blocks[index].client
        var cursor = blocks[index].clock + blocks[index].length
        index += 1
        while index < len(blocks):
            if blocks[index].client != client or blocks[index].clock != cursor:
                break
            cursor = blocks[index].clock + blocks[index].length
            index += 1
    return starts^


def encode_state_vector_from_update_v2(update: List[UInt8]) raises -> List[UInt8]:
    return _vector_from_blocks(decode_update_v2(update).blocks)


def merge_updates_v2(updates: List[List[UInt8]]) raises -> List[UInt8]:
    return merge_updates(updates, True)


def parse_update_meta_v2(update: List[UInt8]) raises -> UpdateMeta:
    return _meta_from_blocks(decode_update_v2(update).blocks)


def diff_update(update: List[UInt8], state_vector: List[UInt8]) raises -> List[UInt8]:
    """Trim known clocks directly on the wire, including unintegrated updates."""
    var clocks = decode_state_vector(state_vector)
    var scratch = Store(0, "text")
    var reader = Reader(update)
    var blocks = scratch._read_blocks(reader, True)
    var deletes = DeleteSet.read(reader)
    if reader.remaining() != 0:
        raise Error("trailing update bytes")
    var body = Buf()
    var count = 0
    var index = 0
    while index < len(blocks):
        var client = blocks[index].client
        var target = _state_clock(clocks, client)
        var end = index
        while end < len(blocks) and blocks[end].client == client:
            end += 1
        while index < end and (
            blocks[index].kind == SKIP_REF or blocks[index].clock + blocks[index].length <= target
        ):
            index += 1
        if index == end:
            continue
        var start = max(target, blocks[index].clock)
        count += 1
        body.write_varuint(end - index)
        body.write_varuint(client)
        body.write_varuint(start)
        scratch._write_block(body, blocks[index], start - blocks[index].clock)
        index += 1
        while index < end:
            scratch._write_block(body, blocks[index])
            index += 1
    var buf = Buf()
    buf.write_varuint(count)
    buf.write_bytes(body.data)
    deletes.write(buf)
    return buf.as_list()


def diff_update_v2(update: List[UInt8], state_vector: List[UInt8]) raises -> List[UInt8]:
    var decoded = decode_update_v2(update)
    var clocks = decode_state_vector(state_vector)
    var scratch = Store(0, "text")
    var enc = V2Encoder()
    var body = Buf()
    var count = 0
    var index = 0
    while index < len(decoded.blocks):
        var client = decoded.blocks[index].client
        var group = List[Block]()
        while index < len(decoded.blocks) and decoded.blocks[index].client == client:
            group.append(decoded.blocks[index])
            index += 1
        if scratch._write_coverage(body, enc, True, group, _state_clock(clocks, client)):
            count += 1
    var deletes = DeleteSet()
    for span in decoded.deletes:
        deletes.add(span.client, span.clock, span.length)
    return _finish_update(count, body, deletes, enc, True)
