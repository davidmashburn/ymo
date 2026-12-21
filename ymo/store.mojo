from std.collections import List
from ymo.any import AnyValue, any_at, any_int, bytes_payload, encode_any_payload, payload_bytes
from ymo.any import encode_json_payload, json_string_at, read_json_payload, split_json_payload
from ymo.any import read_any_payload, read_any_value, read_bytes_payload, split_any_payload
from ymo.any import read_embed_json, write_any_payload, write_any_value, write_bytes_payload
from ymo.any import write_embed_json, write_json_payload
from ymo.binary import Buf, Reader
from ymo.delete_set import DeleteSet, delete_sets_equal, merge_delete_sets
from ymo.id import ID
from ymo.utf16 import split_utf16, utf16_length
from ymo.rle import V2Decoder, V2Encoder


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
    var type_ref: Int
    var parent_client: Int
    var parent_clock: Int
    var redone_client: Int
    var redone_clock: Int
    var keep: Bool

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
        self.type_ref = type_ref
        self.parent_client = parent_client
        self.parent_clock = parent_clock
        self.redone_client = redone_client
        self.redone_clock = redone_clock
        self.keep = keep


struct StateClock(ImplicitlyCopyable):
    var client: Int
    var clock: Int

    def __init__(out self, client: Int, clock: Int):
        self.client = client
        self.clock = clock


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
    if block.kind == 5:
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


def _format_index(keys: List[String], key: String) -> Int:
    for index in range(len(keys)):
        if keys[index] == key:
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


def _retained_kind(block: Block) -> Int:
    if block.kind == 1 and block.type_ref >= 0:
        return block.type_ref
    return block.kind


def _gc_content(kind: Int) -> Bool:
    return kind == 2 or kind == 3 or kind == 4 or kind == 5 or kind == 8


def _v2_embed_tag(tag: Int) -> Bool:
    if tag == 117 or tag == 118 or tag == 119 or tag == 120 or tag == 121:
        return True
    if tag == 125 or tag == 126:
        return True
    return False


def _read_v2_embed(mut dec: V2Decoder) raises -> String:
    if dec.rest.remaining() <= 0:
        raise Error("update v2 is not implemented")
    var tag = Int(dec.rest.data[dec.rest.index])
    if not _v2_embed_tag(tag):
        raise Error("update v2 is not implemented")
    return read_embed_json(dec.rest)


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
    raise Error("type name is not implemented")


def _xml_lower(name: String) -> String:
    var raw = name.as_bytes()
    var out = String()
    for index in range(len(raw)):
        var byte = Int(raw[index])
        if byte >= 65 and byte <= 90:
            out += chr(byte + 32)
        else:
            out += chr(byte)
    return out^


def _xml_before(left: String, right: String) -> Bool:
    var a = left.as_bytes()
    var b = right.as_bytes()
    var count = len(a)
    if len(b) < count:
        count = len(b)
    for index in range(count):
        if Int(a[index]) < Int(b[index]):
            return True
        if Int(a[index]) > Int(b[index]):
            return False
    return len(a) < len(b)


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


struct Store:
    var client_id: Int
    var root: String
    var gc: Bool
    var client_ids: List[Int]
    var blocks: List[List[Block]]
    var pending: List[Block]
    var pending_deletes: DeleteSet
    var start_client: Int
    var start_clock: Int
    var defer_merge: Bool
    var retain_deleted: Bool

    def __init__(out self, client_id: Int, root: String) raises:
        if client_id < 0:
            raise Error("client id must be >= 0")
        if len(root.as_bytes()) == 0:
            raise Error("root name is empty")
        self.client_id = client_id
        self.root = root
        self.gc = True
        self.client_ids = List[Int]()
        self.blocks = List[List[Block]]()
        self.pending = List[Block]()
        self.pending_deletes = DeleteSet()
        self.start_client = -1
        self.start_clock = 0
        self.defer_merge = False
        self.retain_deleted = False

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
        var guard = 0
        while client >= 0:
            var loc = self._loc_start(client, clock)
            if loc.client_index < 0:
                break
            var block = self._get(loc)
            total += _text_index_width(block)
            client = block.right_client
            clock = block.right_clock
            guard += 1
            if guard > 1000000:
                break
        return total

    def to_string(self) -> String:
        var out = String()
        var client = self.start_client
        var clock = self.start_clock
        var guard = 0
        while client >= 0:
            var loc = self._loc_start(client, clock)
            if loc.client_index < 0:
                break
            var block = self._get(loc)
            if not block.deleted and block.kind == 4:
                out += block.text
            client = block.right_client
            clock = block.right_clock
            guard += 1
            if guard > 1000000:
                break
        return out^

    def xml_to_string(self) raises -> String:
        return self._xml_from(self.start_client, self.start_clock)

    def any_length(self) -> Int:
        var total = 0
        var client = self.start_client
        var clock = self.start_clock
        var guard = 0
        while client >= 0:
            var loc = self._loc_start(client, clock)
            if loc.client_index < 0:
                break
            var block = self._get(loc)
            total += _element_width(block)
            client = block.right_client
            clock = block.right_clock
            guard += 1
            if guard > 1000000:
                break
        return total

    def xml_name(self, index: Int) raises -> String:
        if index < 0:
            raise Error("insert index out of range")
        var seen = 0
        var client = self.start_client
        var clock = self.start_clock
        var guard = 0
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
            guard += 1
            if guard > 1000000:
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
        var guard = 0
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
            guard += 1
            if guard > 1000000:
                break
        raise Error("insert index out of range")

    def json_at(self, index: Int) raises -> String:
        if index < 0:
            raise Error("insert index out of range")
        var seen = 0
        var client = self.start_client
        var clock = self.start_clock
        var guard = 0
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
            guard += 1
            if guard > 1000000:
                break
        raise Error("insert index out of range")

    def get_bytes(self, index: Int) raises -> List[UInt8]:
        if index < 0:
            raise Error("insert index out of range")
        var seen = 0
        var client = self.start_client
        var clock = self.start_clock
        var guard = 0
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
            guard += 1
            if guard > 1000000:
                break
        raise Error("insert index out of range")

    def local_insert(mut self, index: Int, text: String) raises:
        var width = utf16_length(text)
        if width == 0:
            return
        if index < 0 or index > self.visible_length():
            raise Error("insert index out of range")
        var left_client = -1
        var left_clock = 0
        var right_client = self.start_client
        var right_clock = self.start_clock
        var seen = 0
        while right_client >= 0:
            var loc = self._must_start(right_client, right_clock)
            var block = self._get(loc)
            if not block.deleted and block.kind != 6:
                if seen >= index:
                    break
                if seen + block.length > index:
                    var right_loc = self._split(loc, index - seen)
                    left_client = block.client
                    left_clock = block.clock
                    var right_block = self._get(right_loc)
                    right_client = right_block.client
                    right_clock = right_block.clock
                    break
                seen += block.length
            left_client = block.client
            left_clock = block.clock
            right_client = block.right_client
            right_clock = block.right_clock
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
        var item = Block(
            self.client_id,
            self.state(self.client_id),
            width,
            origin_client,
            origin_clock,
            right_origin_client,
            right_origin_clock,
            self.root,
            4,
            False,
            text,
            String(),
            False,
            String(),
        )
        self._integrate(item, 0)
        self._merge_pass()

    def local_insert_embed(mut self, index: Int, json: String) raises:
        if index < 0 or index > self.visible_length():
            raise Error("insert index out of range")
        var spot = self._find_spot(self.start_client, self.start_clock, index, False)
        var item = Block(
            self.client_id,
            self.state(self.client_id),
            1,
            spot.origin_client,
            spot.origin_clock,
            spot.right_origin_client,
            spot.right_origin_clock,
            self.root,
            5,
            False,
            json,
            String(),
            False,
            String(),
        )
        self._integrate(item, 0)
        self._merge_pass()

    def embed_json(self, index: Int) raises -> String:
        if index < 0:
            raise Error("insert index out of range")
        var seen = 0
        var client = self.start_client
        var clock = self.start_clock
        var guard = 0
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
            guard += 1
            if guard > 1000000:
                break
        raise Error("insert index out of range")

    def _ensure_unmarked(self) raises:
        for client_index in range(len(self.blocks)):
            for block_index in range(len(self.blocks[client_index])):
                if self.blocks[client_index][block_index].kind == 6:
                    raise Error("formatting marked text is not implemented")
        for index in range(len(self.pending)):
            if self.pending[index].kind == 6:
                raise Error("formatting marked text is not implemented")

    def _push_format(
        mut self,
        origin_client: Int,
        origin_clock: Int,
        right_origin_client: Int,
        right_origin_clock: Int,
        key: String,
        json: String,
    ) raises:
        var item = Block(
            self.client_id,
            self.state(self.client_id),
            1,
            origin_client,
            origin_clock,
            right_origin_client,
            right_origin_clock,
            self.root,
            6,
            False,
            json,
            key,
            False,
            String(),
        )
        self._integrate(item, 0)

    def local_insert_with_mark(
        mut self,
        index: Int,
        text: String,
        key: String,
        json: String,
    ) raises:
        self._ensure_unmarked()
        var width = utf16_length(text)
        if width == 0:
            return
        if index < 0 or index > self.visible_length():
            raise Error("insert index out of range")
        var spot = self._find_spot(self.start_client, self.start_clock, index, False)
        var open_clock = self.state(self.client_id)
        self._push_format(
            spot.origin_client,
            spot.origin_clock,
            spot.right_origin_client,
            spot.right_origin_clock,
            key,
            json,
        )
        var string_clock = self.state(self.client_id)
        var item = Block(
            self.client_id,
            string_clock,
            width,
            self.client_id,
            open_clock,
            spot.right_origin_client,
            spot.right_origin_clock,
            self.root,
            4,
            False,
            text,
            String(),
            False,
            String(),
        )
        self._integrate(item, 0)
        self._push_format(
            self.client_id,
            string_clock + width - 1,
            spot.right_origin_client,
            spot.right_origin_clock,
            key,
            "null",
        )
        self._merge_pass()

    def local_insert_with_two_marks(
        mut self,
        index: Int,
        text: String,
        key0: String,
        json0: String,
        key1: String,
        json1: String,
    ) raises:
        self._ensure_unmarked()
        var width = utf16_length(text)
        if width == 0:
            return
        var visible = self.visible_length()
        if index < 0 or index > visible:
            raise Error("insert index out of range")
        var spot = self._find_spot(self.start_client, self.start_clock, index, False)
        var first_clock = self.state(self.client_id)
        self._push_format(
            spot.origin_client,
            spot.origin_clock,
            spot.right_origin_client,
            spot.right_origin_clock,
            key0,
            json0,
        )
        var second_clock = self.state(self.client_id)
        self._push_format(
            self.client_id,
            first_clock,
            spot.right_origin_client,
            spot.right_origin_clock,
            key1,
            json1,
        )
        var string_clock = self.state(self.client_id)
        var item = Block(
            self.client_id,
            string_clock,
            width,
            self.client_id,
            second_clock,
            spot.right_origin_client,
            spot.right_origin_clock,
            self.root,
            4,
            False,
            text,
            String(),
            False,
            String(),
        )
        self._integrate(item, 0)
        var close_clock = self.state(self.client_id)
        self._push_format(
            self.client_id,
            string_clock + width - 1,
            spot.right_origin_client,
            spot.right_origin_clock,
            key0,
            "null",
        )
        self._push_format(
            self.client_id,
            close_clock,
            spot.right_origin_client,
            spot.right_origin_clock,
            key1,
            "null",
        )
        self._merge_pass()

    def _edit_two_keys(mut self, index: Int, length: Int, key: String, json: String) raises:
        var visible = self.visible_length()
        if index > visible or index + length > visible:
            raise Error("delete past end")
        var whole = index == 0 and length == visible and visible > 0
        var open_clients = List[Int]()
        var open_clocks = List[Int]()
        var open_keys = List[String]()
        var open_values = List[String]()
        var close_clients = List[Int]()
        var close_clocks = List[Int]()
        var close_keys = List[String]()
        var close_left_clients = List[Int]()
        var close_left_clocks = List[Int]()
        var start_client = -1
        var start_clock = 0
        var phase = 0
        var content_between = False
        var invalid = False
        var prev_client = -1
        var prev_clock = 0
        var prev_length = 0
        var prev_set = False
        var client = self.start_client
        var clock = self.start_clock
        var guard = 0
        while client >= 0:
            var loc = self._loc_start(client, clock)
            if loc.client_index < 0:
                break
            var block = self._get(loc)
            var next_client = block.right_client
            var next_clock = block.right_clock
            if start_client < 0:
                start_client = block.client
                start_clock = block.clock
            if not block.deleted and block.kind == 6:
                var mark_key = block.payload
                var mark_value = block.text
                if phase == 0:
                    if mark_value == "null":
                        invalid = True
                    open_clients.append(block.client)
                    open_clocks.append(block.clock)
                    open_keys.append(mark_key)
                    open_values.append(mark_value)
                else:
                    if phase == 1:
                        phase = 2
                    if mark_value != "null":
                        invalid = True
                    close_clients.append(block.client)
                    close_clocks.append(block.clock)
                    close_keys.append(mark_key)
                    if prev_set:
                        close_left_clients.append(prev_client)
                        close_left_clocks.append(prev_clock + prev_length - 1)
                    else:
                        close_left_clients.append(-1)
                        close_left_clocks.append(0)
            elif not block.deleted and _content_countable(block):
                if phase == 0:
                    phase = 1
                elif phase == 2:
                    invalid = True
                content_between = True
            prev_client = block.client
            prev_clock = block.clock
            prev_length = block.length
            prev_set = True
            client = next_client
            clock = next_clock
            guard += 1
            if guard > 1000000:
                raise Error("format range did not settle")
        var paired = False
        if len(open_keys) == 2 and len(close_keys) == 2:
            if open_keys[0] != open_keys[1]:
                paired = True
                for open_index in range(len(open_keys)):
                    var close_count = 0
                    for close_index in range(len(close_keys)):
                        if close_keys[close_index] == open_keys[open_index]:
                            close_count += 1
                    if close_count != 1:
                        paired = False
        if (
            not whole
            or invalid
            or phase != 2
            or not content_between
            or not paired
            or self._format_item_count() != 4
            or start_client < 0
        ):
            raise Error("formatting marked text is not implemented")
        var found = -1
        for open_index in range(len(open_keys)):
            if open_keys[open_index] == key:
                found = open_index
        if found < 0:
            raise Error("formatting marked text is not implemented")
        var current = open_values[found]
        if json == current:
            return
        var close_at = -1
        for close_index in range(len(close_keys)):
            if close_keys[close_index] == key:
                close_at = close_index
        if close_at < 0 or close_left_clients[close_at] < 0:
            raise Error("formatting marked text is not implemented")
        var open_client = open_clients[found]
        var open_clock = open_clocks[found]
        var close_client = close_clients[close_at]
        var close_clock = close_clocks[close_at]
        var left_client = close_left_clients[close_at]
        var left_clock = close_left_clocks[close_at]
        if json == "null":
            self._mark_deleted(self._must_start(open_client, open_clock))
            self._mark_deleted(self._must_start(close_client, close_clock))
            self._merge_pass()
            return
        self._push_format(-1, 0, start_client, start_clock, key, json)
        self._mark_deleted(self._must_start(open_client, open_clock))
        self._push_format(
            left_client,
            left_clock,
            close_client,
            close_clock,
            key,
            current,
        )
        self._merge_pass()

    def _clear_fresh_mark(mut self, index: Int, length: Int, key: String) raises:
        if self._format_item_count() == 4:
            self._edit_two_keys(index, length, key, "null")
            return
        var visible = self.visible_length()
        if index > visible or index + length > visible:
            raise Error("delete past end")
        var open_client = -1
        var open_clock = 0
        var close_client = -1
        var close_clock = 0
        var marks = 0
        var phase = 0
        var content_before = False
        var content_between = False
        var content_after = False
        var client = self.start_client
        var clock = self.start_clock
        var guard = 0
        while client >= 0:
            var loc = self._loc_start(client, clock)
            if loc.client_index < 0:
                break
            var block = self._get(loc)
            var next_client = block.right_client
            var next_clock = block.right_clock
            if not block.deleted and block.kind == 6:
                if phase == 0 and block.payload == key and block.text != "null":
                    open_client = block.client
                    open_clock = block.clock
                    phase = 1
                elif phase == 1 and block.payload == key and block.text == "null":
                    close_client = block.client
                    close_clock = block.clock
                    phase = 2
                else:
                    phase = 3
                marks += 1
            elif _content_countable(block):
                if phase == 0:
                    content_before = True
                elif phase == 1:
                    content_between = True
                else:
                    content_after = True
            client = next_client
            clock = next_clock
            guard += 1
            if guard > 1000000:
                raise Error("format range did not settle")
        if marks == 0:
            return
        if (
            phase != 2
            or marks != 2
            or content_before
            or content_after
            or not content_between
        ):
            raise Error("formatting marked text is not implemented")
        var whole = index == 0 and length == visible
        if not whole:
            self._format_partial(index, length, key, "null")
            return
        self._mark_deleted(self._must_start(open_client, open_clock))
        self._mark_deleted(self._must_start(close_client, close_clock))
        self._merge_pass()

    def _format_item_count(self) -> Int:
        var count = 0
        for client_index in range(len(self.blocks)):
            for block_index in range(len(self.blocks[client_index])):
                if self.blocks[client_index][block_index].kind == 6:
                    count += 1
        for index in range(len(self.pending)):
            if self.pending[index].kind == 6:
                count += 1
        return count

    def _splice_format(
        mut self,
        left_client: Int,
        left_clock: Int,
        right_client: Int,
        right_clock: Int,
        key: String,
        json: String,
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
        )
        return self._must_start(new_client, new_clock)

    def _format_partial(mut self, index: Int, length: Int, key: String, json: String) raises:
        var current = String("null")
        var left_client = -1
        var left_clock = 0
        var right_client = self.start_client
        var right_clock = self.start_clock
        var remaining = index
        var guard = 0
        while right_client >= 0 and remaining > 0:
            var loc = self._must_start(right_client, right_clock)
            var block = self._get(loc)
            if not block.deleted and block.kind == 6 and block.payload == key:
                current = block.text
            var width = _text_index_width(block)
            if width > 0 and remaining < width:
                var right_loc = self._split(loc, remaining)
                var right_block = self._get(right_loc)
                left_client = block.client
                left_clock = block.clock
                right_client = right_block.client
                right_clock = right_block.clock
                remaining = 0
                break
            if width > 0:
                remaining -= width
            left_client = block.client
            left_clock = block.clock
            right_client = block.right_client
            right_clock = block.right_clock
            guard += 1
            if guard > 1000000:
                raise Error("format range did not settle")
        if remaining > 0:
            raise Error("delete past end")
        guard = 0
        while right_client >= 0:
            var loc = self._must_start(right_client, right_clock)
            var block = self._get(loc)
            var skip = block.deleted
            if not skip and block.kind == 6:
                if block.payload == key:
                    skip = block.text == json
                else:
                    skip = block.text == "null"
            if not skip:
                break
            if not block.deleted and block.kind == 6 and block.payload == key:
                current = block.text
            left_client = block.client
            left_clock = block.clock
            right_client = block.right_client
            right_clock = block.right_clock
            guard += 1
            if guard > 1000000:
                raise Error("format range did not settle")
        var has_negated = False
        var negated = String("null")
        if current != json:
            negated = current
            has_negated = True
            var placed_loc = self._splice_format(
                left_client,
                left_clock,
                right_client,
                right_clock,
                key,
                json,
            )
            var placed = self._get(placed_loc)
            left_client = placed.client
            left_clock = placed.clock
            right_client = placed.right_client
            right_clock = placed.right_clock
        var span = length
        guard = 0
        while right_client >= 0:
            var continue_span = span > 0
            if not continue_span and has_negated:
                var peek = self._get(self._must_start(right_client, right_clock))
                continue_span = peek.deleted or peek.kind == 6
            if not continue_span:
                break
            var loc = self._must_start(right_client, right_clock)
            var block = self._get(loc)
            var halt = False
            if not block.deleted:
                if block.kind == 6:
                    if block.payload == key:
                        if block.text == json:
                            has_negated = False
                            self._mark_deleted(loc)
                        elif span == 0:
                            halt = True
                        else:
                            negated = block.text
                            has_negated = True
                            self._mark_deleted(loc)
                else:
                    var width = _text_index_width(block)
                    if width > span:
                        _ = self._split(loc, span)
                        width = span
                    span -= width
            if halt:
                break
            var stepped = self._get(self._must_start(right_client, right_clock))
            left_client = stepped.client
            left_clock = stepped.clock
            right_client = stepped.right_client
            right_clock = stepped.right_clock
            guard += 1
            if guard > 1000000:
                raise Error("format range did not settle")
        guard = 0
        while right_client >= 0:
            var loc = self._must_start(right_client, right_clock)
            var block = self._get(loc)
            var drop = block.deleted
            if (
                not drop
                and has_negated
                and block.kind == 6
                and block.payload == key
                and block.text == negated
            ):
                drop = True
            if not drop:
                break
            if not block.deleted and block.payload == key:
                has_negated = False
            left_client = block.client
            left_clock = block.clock
            right_client = block.right_client
            right_clock = block.right_clock
            guard += 1
            if guard > 1000000:
                raise Error("format range did not settle")
        if has_negated:
            _ = self._splice_format(
                left_client,
                left_clock,
                right_client,
                right_clock,
                key,
                negated,
            )
        self._merge_pass()

    def _format_on_fresh(mut self, index: Int, length: Int, key: String, json: String) raises:
        if self._format_item_count() == 4:
            self._edit_two_keys(index, length, key, json)
            return
        var visible = self.visible_length()
        if index > visible or index + length > visible:
            raise Error("delete past end")
        var open_client = -1
        var open_clock = 0
        var open_key = String()
        var open_value = String()
        var open_origin_client = -1
        var open_origin_clock = 0
        var close_client = -1
        var close_clock = 0
        var close_length = 0
        var close_right_client = -1
        var close_right_clock = 0
        var marks = 0
        var phase = 0
        var content_before = False
        var content_between = False
        var content_after = False
        var prev_client = -1
        var prev_clock = 0
        var client = self.start_client
        var clock = self.start_clock
        var guard = 0
        while client >= 0:
            var loc = self._loc_start(client, clock)
            if loc.client_index < 0:
                break
            var block = self._get(loc)
            var next_client = block.right_client
            var next_clock = block.right_clock
            if not block.deleted and block.kind == 6:
                if phase == 0 and block.text != "null":
                    open_client = block.client
                    open_clock = block.clock
                    open_key = block.payload
                    open_value = block.text
                    if prev_client >= 0:
                        var prev = self._get(self._must_start(prev_client, prev_clock))
                        open_origin_client = prev.client
                        open_origin_clock = prev.clock + prev.length - 1
                    phase = 1
                elif phase == 1 and block.payload == open_key and block.text == "null":
                    close_client = block.client
                    close_clock = block.clock
                    close_length = block.length
                    close_right_client = next_client
                    close_right_clock = next_clock
                    phase = 2
                else:
                    phase = 3
                marks += 1
            elif _content_countable(block):
                if phase == 0:
                    content_before = True
                elif phase == 1:
                    content_between = True
                else:
                    content_after = True
            prev_client = block.client
            prev_clock = block.clock
            client = next_client
            clock = next_clock
            guard += 1
            if guard > 1000000:
                raise Error("format range did not settle")
        var whole = index == 0 and length == visible
        if (
            self._format_item_count() != 2
            or phase != 2
            or marks != 2
            or content_before
            or content_after
            or not content_between
        ):
            raise Error("formatting marked text is not implemented")
        if not whole:
            self._format_partial(index, length, key, json)
            return
        if key == open_key:
            if json == open_value:
                return
            if open_origin_client >= 0:
                raise Error("formatting marked text is not implemented")
            var close_block = self._get(self._must_start(close_client, close_clock))
            var close_origin_client = close_block.origin_client
            var close_origin_clock = close_block.origin_clock
            self._push_format(-1, 0, open_client, open_clock, key, json)
            self._mark_deleted(self._must_start(open_client, open_clock))
            self._push_format(
                close_origin_client,
                close_origin_clock,
                close_client,
                close_clock,
                key,
                open_value,
            )
            self._merge_pass()
            return
        self._push_format(
            open_origin_client,
            open_origin_clock,
            open_client,
            open_clock,
            key,
            json,
        )
        self._push_format(
            close_client,
            close_clock + close_length - 1,
            close_right_client,
            close_right_clock,
            key,
            "null",
        )
        self._merge_pass()

    def local_format_range(mut self, index: Int, length: Int, key: String, json: String) raises:
        if length < 0 or index < 0:
            raise Error("delete range")
        if length == 0:
            return
        if json == "null":
            self._clear_fresh_mark(index, length, key)
            return
        if self._format_item_count() > 0:
            self._format_on_fresh(index, length, key, json)
            return
        self._ensure_unmarked()
        if index > self.visible_length() or index + length > self.visible_length():
            raise Error("delete past end")
        var seen = 0
        var client = self.start_client
        var clock = self.start_clock
        var left_client = -1
        var left_clock = 0
        var found = False
        var guard = 0
        while client >= 0:
            var loc = self._must_start(client, clock)
            var block = self._get(loc)
            var next_client = block.right_client
            var next_clock = block.right_clock
            var width = _text_index_width(block)
            if width > 0:
                if seen >= index:
                    found = True
                    break
                if seen + width > index:
                    var right_loc = self._split(loc, index - seen)
                    var right_block = self._get(right_loc)
                    left_client = block.client
                    left_clock = block.clock
                    client = right_block.client
                    clock = right_block.clock
                    found = True
                    break
                seen += width
            left_client = block.client
            left_clock = block.clock
            client = next_client
            clock = next_clock
            guard += 1
            if guard > 1000000:
                raise Error("format range did not settle")
        if not found:
            raise Error("delete past end")
        var first_client = client
        var first_clock = clock
        var remaining = length
        var last_client = client
        var last_clock = clock
        var after_client = -1
        var after_clock = 0
        var end_found = False
        guard = 0
        while client >= 0:
            var loc = self._must_start(client, clock)
            var block = self._get(loc)
            var next_client = block.right_client
            var next_clock = block.right_clock
            var width = _text_index_width(block)
            if width > 0:
                if width > remaining:
                    var right_loc = self._split(loc, remaining)
                    var right_block = self._get(right_loc)
                    last_client = block.client
                    last_clock = block.clock
                    after_client = right_block.client
                    after_clock = right_block.clock
                    end_found = True
                    break
                remaining -= width
                last_client = block.client
                last_clock = block.clock
                if remaining == 0:
                    after_client = next_client
                    after_clock = next_clock
                    end_found = True
                    break
            client = next_client
            clock = next_clock
            guard += 1
            if guard > 1000000:
                raise Error("format range did not settle")
        if not end_found:
            raise Error("delete past end")
        var open_origin_client = -1
        var open_origin_clock = 0
        if index > 0 and left_client >= 0:
            var left_block = self._get(self._must_start(left_client, left_clock))
            open_origin_client = left_block.client
            open_origin_clock = left_block.clock + left_block.length - 1
        var first_block = self._get(self._must_start(first_client, first_clock))
        var last_block = self._get(self._must_start(last_client, last_clock))
        var close_origin_client = last_block.client
        var close_origin_clock = last_block.clock + last_block.length - 1
        var close_right_client = -1
        var close_right_clock = 0
        if after_client >= 0:
            close_right_client = after_client
            close_right_clock = after_clock
        self._push_format(
            open_origin_client,
            open_origin_clock,
            first_block.client,
            first_block.clock,
            key,
            json,
        )
        self._push_format(
            close_origin_client,
            close_origin_clock,
            close_right_client,
            close_right_clock,
            key,
            "null",
        )
        self._merge_pass()

    def format_json(self, index: Int, key: String) raises -> String:
        if index < 0:
            raise Error("insert index out of range")
        var seen = 0
        var client = self.start_client
        var clock = self.start_clock
        var guard = 0
        var active = False
        var current = String()
        while client >= 0:
            var loc = self._loc_start(client, clock)
            if loc.client_index < 0:
                break
            var block = self._get(loc)
            if not block.deleted and block.kind == 6 and block.payload == key:
                if block.text == "null":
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
            guard += 1
            if guard > 1000000:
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
        var guard = 0
        while cursor_client >= 0:
            var loc = self._loc_start(cursor_client, cursor_clock)
            if loc.client_index < 0:
                break
            var block = self._get(loc)
            if _content_countable(block):
                break
            if not block.deleted and block.kind == 6 and block.payload == key:
                found = True
                last = block.text
            cursor_client = block.right_client
            cursor_clock = block.right_clock
            guard += 1
            if guard > 1000000:
                break
        if not found:
            return False
        return last != value

    def cleanup_ytext(mut self) raises -> Int:
        var removed = 0
        var keys = List[String]()
        var values = List[String]()
        var client = self.start_client
        var clock = self.start_clock
        var guard = 0
        while client >= 0:
            var loc = self._loc_start(client, clock)
            if loc.client_index < 0:
                break
            var block = self._get(loc)
            var next_client = block.right_client
            var next_clock = block.right_clock
            if not block.deleted and block.kind == 6:
                var key = block.payload
                var value = block.text
                var drop = _format_value(keys, values, key) == value
                if not drop and self._format_overwritten(next_client, next_clock, key, value):
                    drop = True
                if drop:
                    self._mark_deleted(loc, False)
                    removed += 1
                else:
                    _format_apply(keys, values, key, value)
            client = next_client
            clock = next_clock
            guard += 1
            if guard > 1000000:
                raise Error("cleanup did not settle")
        return removed

    def local_insert_any(mut self, index: Int, values: List[AnyValue]) raises:
        if len(values) == 0:
            return
        if index < 0 or index > self.any_length():
            raise Error("insert index out of range")
        var left_client = -1
        var left_clock = 0
        var right_client = self.start_client
        var right_clock = self.start_clock
        var seen = 0
        while right_client >= 0:
            var loc = self._must_start(right_client, right_clock)
            var block = self._get(loc)
            var width = _element_width(block)
            if width > 0:
                if seen >= index:
                    break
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
        var width = len(values)
        var payload = encode_any_payload(values)
        var item = Block(
            self.client_id,
            self.state(self.client_id),
            width,
            origin_client,
            origin_clock,
            right_origin_client,
            right_origin_clock,
            self.root,
            8,
            False,
            String(),
            payload,
            False,
            String(),
        )
        self._integrate(item, 0)
        self._merge_pass()

    def local_insert_json(mut self, index: Int, values: List[String]) raises:
        if len(values) == 0:
            return
        if index < 0 or index > self.any_length():
            raise Error("insert index out of range")
        var spot = self._find_spot(self.start_client, self.start_clock, index, True)
        var payload = encode_json_payload(values)
        var item = Block(
            self.client_id,
            self.state(self.client_id),
            len(values),
            spot.origin_client,
            spot.origin_clock,
            spot.right_origin_client,
            spot.right_origin_clock,
            self.root,
            2,
            False,
            String(),
            payload,
            False,
            String(),
        )
        self._integrate(item, 0)
        self._merge_pass()

    def local_insert_bytes(mut self, index: Int, value: List[UInt8]) raises:
        if index < 0 or index > self.any_length():
            raise Error("insert index out of range")
        var left_client = -1
        var left_clock = 0
        var right_client = self.start_client
        var right_clock = self.start_clock
        var seen = 0
        while right_client >= 0:
            var loc = self._must_start(right_client, right_clock)
            var block = self._get(loc)
            var width = _element_width(block)
            if width > 0:
                if seen >= index:
                    break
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
        var payload = bytes_payload(value)
        var item = Block(
            self.client_id,
            self.state(self.client_id),
            1,
            origin_client,
            origin_clock,
            right_origin_client,
            right_origin_clock,
            self.root,
            3,
            False,
            String(),
            payload,
            False,
            String(),
        )
        self._integrate(item, 0)
        self._merge_pass()

    def local_insert_subdoc(mut self, index: Int, guid: String, opts: AnyValue) raises:
        if index < 0 or index > self.any_length():
            raise Error("insert index out of range")
        var spot = self._find_spot(self.start_client, self.start_clock, index, True)
        var values = List[AnyValue]()
        values.append(AnyValue(opts.tag, opts.number, opts.text))
        var payload = encode_any_payload(values)
        var item = Block(
            self.client_id,
            self.state(self.client_id),
            1,
            spot.origin_client,
            spot.origin_clock,
            spot.right_origin_client,
            spot.right_origin_clock,
            self.root,
            9,
            False,
            guid,
            payload,
            False,
            String(),
        )
        self._integrate(item, 0)
        self._merge_pass()

    def local_map_set(mut self, key: String, value: AnyValue) raises:
        var origin_client = -1
        var origin_clock = 0
        var current = self._map_rightmost(self.root, key)
        if current.client_index >= 0:
            var prev = self._get(current)
            origin_client = prev.client
            origin_clock = prev.clock + prev.length - 1
        var values = List[AnyValue]()
        values.append(value)
        var payload = encode_any_payload(values)
        var item = Block(
            self.client_id,
            self.state(self.client_id),
            1,
            origin_client,
            origin_clock,
            -1,
            0,
            self.root,
            8,
            False,
            String(),
            payload,
            True,
            key,
        )
        self._integrate(item, 0)
        self._merge_pass()

    def local_map_set_bytes(mut self, key: String, value: List[UInt8]) raises:
        var origin_client = -1
        var origin_clock = 0
        var current = self._map_rightmost(self.root, key)
        if current.client_index >= 0:
            var prev = self._get(current)
            origin_client = prev.client
            origin_clock = prev.clock + prev.length - 1
        var payload = bytes_payload(value)
        var item = Block(
            self.client_id,
            self.state(self.client_id),
            1,
            origin_client,
            origin_clock,
            -1,
            0,
            self.root,
            3,
            False,
            String(),
            payload,
            True,
            key,
        )
        self._integrate(item, 0)
        self._merge_pass()

    def local_map_set_subdoc(mut self, key: String, guid: String, opts: AnyValue) raises:
        var origin_client = -1
        var origin_clock = 0
        var current = self._map_rightmost(self.root, key)
        if current.client_index >= 0:
            var prev = self._get(current)
            origin_client = prev.client
            origin_clock = prev.clock + prev.length - 1
        var values = List[AnyValue]()
        values.append(AnyValue(opts.tag, opts.number, opts.text))
        var payload = encode_any_payload(values)
        var item = Block(
            self.client_id,
            self.state(self.client_id),
            1,
            origin_client,
            origin_clock,
            -1,
            0,
            self.root,
            9,
            False,
            guid,
            payload,
            True,
            key,
        )
        self._integrate(item, 0)
        self._merge_pass()

    def local_map_delete(mut self, key: String) raises:
        var current = self._map_rightmost(self.root, key)
        if current.client_index < 0:
            return
        if self._get(current).deleted:
            return
        if self._get(current).kind == 7:
            raise Error("deleting a nested type is not implemented")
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
        var guard = 0
        while client >= 0:
            var loc = self._loc_start(client, clock)
            if loc.client_index < 0:
                break
            var block = self._get(loc)
            if self._snapshot_visible(block, clocks, deletes) and _retained_kind(block) == 4:
                out += block.text
            client = block.right_client
            clock = block.right_clock
            guard += 1
            if guard > 1000000:
                break
        return out^

    def array_snapshot(
        self, clocks: List[StateClock], deletes: DeleteSet
    ) raises -> List[AnyValue]:
        var out = List[AnyValue]()
        var client = self.start_client
        var clock = self.start_clock
        var guard = 0
        while client >= 0:
            var loc = self._loc_start(client, clock)
            if loc.client_index < 0:
                break
            var block = self._get(loc)
            if self._snapshot_visible(block, clocks, deletes) and _retained_kind(block) == 8:
                for offset in range(block.length):
                    out.append(any_at(block.payload, offset))
            client = block.right_client
            clock = block.right_clock
            guard += 1
            if guard > 1000000:
                break
        return out^

    def _map_snapshot_loc(
        self, key: String, clocks: List[StateClock], deletes: DeleteSet
    ) raises -> Loc:
        var loc = self._map_rightmost(self.root, key)
        var guard = 0
        while loc.client_index >= 0:
            var block = self._get(loc)
            var limit = _snapshot_limit(clocks, block.client)
            if limit < 0 or block.clock >= limit:
                if block.left_client < 0:
                    return Loc(-1, -1)
                loc = self._must_start(block.left_client, block.left_clock)
                guard += 1
                if guard > 1000000:
                    raise Error("map chain did not settle")
                continue
            if self._snapshot_visible(block, clocks, deletes) and _retained_kind(block) == 8:
                return loc^
            return Loc(-1, -1)
        return Loc(-1, -1)

    def _root_map_keys(self) -> List[String]:
        var keys = List[String]()
        for client_index in range(len(self.client_ids)):
            for block_index in range(len(self.blocks[client_index])):
                var block = self.blocks[client_index][block_index]
                if not block.has_parent_sub or block.left_client >= 0:
                    continue
                if block.parent_client >= 0 or block.parent != self.root:
                    continue
                var seen = False
                for have in range(len(keys)):
                    if keys[have] == block.parent_sub:
                        seen = True
                        break
                if not seen:
                    keys.append(block.parent_sub)
        return keys^

    def map_get_snapshot(
        self, key: String, clocks: List[StateClock], deletes: DeleteSet
    ) raises -> AnyValue:
        var loc = self._map_snapshot_loc(key, clocks, deletes)
        if loc.client_index < 0:
            raise Error("missing key")
        var block = self._get(loc)
        if block.length <= 0:
            raise Error("missing key")
        return any_at(block.payload, block.length - 1)

    def map_get_all_snapshot(
        self, clocks: List[StateClock], deletes: DeleteSet
    ) raises -> List[String]:
        var keys = self._root_map_keys()
        var found = List[String]()
        for index in range(len(keys)):
            var loc = self._map_snapshot_loc(keys[index], clocks, deletes)
            if loc.client_index >= 0:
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
        var guard = 0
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
            guard += 1
            if guard > 1000000:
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

    def local_insert_type(mut self, index: Int, type_name: String) raises -> Int:
        var type_ref = _type_ref_for(type_name)
        if index < 0 or index > self.any_length():
            raise Error("insert index out of range")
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
            type_ref,
            -1,
            0,
        )
        self._integrate(item, 0)
        self._merge_pass()
        return clock

    def local_insert_xml_element(mut self, index: Int, name: String) raises -> Int:
        if index < 0 or index > self.any_length():
            raise Error("insert index out of range")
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
        if index < 0 or index > self.any_length():
            raise Error("insert index out of range")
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
        if index < 0 or index > self.any_length():
            raise Error("insert index out of range")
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
        _ = self._require_type(parent_client, parent_clock, 3)
        var head_client = -1
        var head_clock = 0
        var head = self._type_head(parent_client, parent_clock)
        if head.client_index >= 0:
            var head_block = self._get(head)
            head_client = head_block.client
            head_clock = head_block.clock
        if index < 0 or index > self._any_from(head_client, head_clock):
            raise Error("insert index out of range")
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
        if index < 0 or index > self.any_length():
            raise Error("insert index out of range")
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

    def nested_insert_xml_element(
        mut self,
        parent_client: Int,
        parent_clock: Int,
        index: Int,
        name: String,
    ) raises -> Int:
        _ = self._require_type(parent_client, parent_clock, 4)
        var head_client = -1
        var head_clock = 0
        var head = self._type_head(parent_client, parent_clock)
        if head.client_index >= 0:
            var head_block = self._get(head)
            head_client = head_block.client
            head_clock = head_block.clock
        if index < 0 or index > self._any_from(head_client, head_clock):
            raise Error("insert index out of range")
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
            String(),
            7,
            False,
            name,
            String(),
            False,
            String(),
            3,
            parent_client,
            parent_clock,
        )
        self._integrate(item, 0)
        self._merge_pass()
        return clock

    def nested_insert_xml_fragment(
        mut self,
        parent_client: Int,
        parent_clock: Int,
        index: Int,
    ) raises -> Int:
        _ = self._require_type(parent_client, parent_clock, 3)
        var head_client = -1
        var head_clock = 0
        var head = self._type_head(parent_client, parent_clock)
        if head.client_index >= 0:
            var head_block = self._get(head)
            head_client = head_block.client
            head_clock = head_block.clock
        if index < 0 or index > self._any_from(head_client, head_clock):
            raise Error("insert index out of range")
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
            String(),
            7,
            False,
            String(),
            String(),
            False,
            String(),
            4,
            parent_client,
            parent_clock,
        )
        self._integrate(item, 0)
        self._merge_pass()
        return clock

    def local_map_set_type(mut self, key: String, type_name: String) raises -> Int:
        var type_ref = _type_ref_for(type_name)
        var origin_client = -1
        var origin_clock = 0
        var current = self._map_rightmost(self.root, key)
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
            self.root,
            7,
            False,
            String(),
            String(),
            True,
            key,
            type_ref,
            -1,
            0,
        )
        self._integrate(item, 0)
        self._merge_pass()
        return clock

    def nested_map_set(
        mut self,
        parent_client: Int,
        parent_clock: Int,
        key: String,
        value: AnyValue,
    ) raises:
        _ = self._require_keyed(parent_client, parent_clock)
        var origin_client = -1
        var origin_clock = 0
        var current = self._map_rightmost("", key, parent_client, parent_clock)
        if current.client_index >= 0:
            var prev = self._get(current)
            origin_client = prev.client
            origin_clock = prev.clock + prev.length - 1
        var values = List[AnyValue]()
        values.append(value)
        var payload = encode_any_payload(values)
        var item = Block(
            self.client_id,
            self.state(self.client_id),
            1,
            origin_client,
            origin_clock,
            -1,
            0,
            String(),
            8,
            False,
            String(),
            payload,
            True,
            key,
            -1,
            parent_client,
            parent_clock,
        )
        self._integrate(item, 0)
        self._merge_pass()

    def nested_map_delete(
        mut self, parent_client: Int, parent_clock: Int, key: String
    ) raises:
        _ = self._require_keyed(parent_client, parent_clock)
        var current = self._map_rightmost("", key, parent_client, parent_clock)
        if current.client_index < 0:
            return
        if self._get(current).deleted:
            return
        if self._get(current).kind == 7:
            raise Error("deleting a nested type is not implemented")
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
        _ = self._require_type(parent_client, parent_clock, 0)
        if len(values) == 0:
            return
        var head_client = -1
        var head_clock = 0
        var head = self._type_head(parent_client, parent_clock)
        if head.client_index >= 0:
            var head_block = self._get(head)
            head_client = head_block.client
            head_clock = head_block.clock
        if index < 0 or index > self._any_from(head_client, head_clock):
            raise Error("insert index out of range")
        var spot = self._find_spot(head_client, head_clock, index, True)
        var width = len(values)
        var payload = encode_any_payload(values)
        var item = Block(
            self.client_id,
            self.state(self.client_id),
            width,
            spot.origin_client,
            spot.origin_clock,
            spot.right_origin_client,
            spot.right_origin_clock,
            String(),
            8,
            False,
            String(),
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
        _ = self._require_type(parent_client, parent_clock, 2)
        var width = utf16_length(text)
        if width == 0:
            return
        var head_client = -1
        var head_clock = 0
        var head = self._type_head(parent_client, parent_clock)
        if head.client_index >= 0:
            var head_block = self._get(head)
            head_client = head_block.client
            head_clock = head_block.clock
        if index < 0 or index > self._visible_from(head_client, head_clock):
            raise Error("insert index out of range")
        var spot = self._find_spot(head_client, head_clock, index, False)
        var item = Block(
            self.client_id,
            self.state(self.client_id),
            width,
            spot.origin_client,
            spot.origin_clock,
            spot.right_origin_client,
            spot.right_origin_clock,
            String(),
            4,
            False,
            text,
            String(),
            False,
            String(),
            -1,
            parent_client,
            parent_clock,
        )
        self._integrate(item, 0)
        self._merge_pass()

    def nested_to_string(self, parent_client: Int, parent_clock: Int) raises -> String:
        _ = self._require_string_parent(parent_client, parent_clock)
        var head = self._type_head(parent_client, parent_clock)
        if head.client_index < 0:
            return String()
        var head_block = self._get(head)
        return self._string_from(head_block.client, head_block.clock)

    def _xml_attrs(self, parent_client: Int, parent_clock: Int) raises -> String:
        var keys = List[String]()
        for client_index in range(len(self.client_ids)):
            for block_index in range(len(self.blocks[client_index])):
                var block = self.blocks[client_index][block_index]
                if not block.has_parent_sub or block.left_client >= 0:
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
            if live.deleted or live.kind != 8 or live.length < 1:
                continue
            var value = any_at(live.payload, live.length - 1)
            if value.tag != 119:
                continue
            out += " "
            out += key
            out += "=\""
            out += value.text
            out += "\""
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
            return self._string_from(text_block.client, text_block.clock)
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
        var guard = 0
        while client >= 0:
            var loc = self._loc_start(client, clock)
            if loc.client_index < 0:
                break
            var block = self._get(loc)
            if not block.deleted and not block.has_parent_sub:
                out += self._xml_node(block)
            client = block.right_client
            clock = block.right_clock
            guard += 1
            if guard > 1000000:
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
        var guard = 0
        while True:
            var loc = self._loc_start(current_client, current_clock)
            if loc.client_index < 0:
                return False
            var block = self._get(loc)
            if block.parent_client < 0:
                return True
            current_client = block.parent_client
            current_clock = block.parent_clock
            guard += 1
            if guard > 1000000:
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
        var guard = 0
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
            guard += 1
            if guard > 1000000:
                return False

    def _children_from(self, head_client: Int, head_clock: Int) raises -> List[TypeChild]:
        var children = List[TypeChild]()
        var client = head_client
        var clock = head_clock
        var guard = 0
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
            guard += 1
            if guard > 1000000:
                raise Error("type children did not settle")
        return children^

    def local_delete(mut self, index: Int, length: Int, collect: Bool = True, keep: Bool = False) raises:
        if length < 0 or index < 0:
            raise Error("delete range")
        if length == 0:
            return
        var remaining = length
        var seen = 0
        var client = self.start_client
        var clock = self.start_clock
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
                    if block.kind == 7 and block.type_ref != 3:
                        raise Error("deleting a nested type is not implemented")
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
        self._merge_pass()

    def apply_update(mut self, data: List[UInt8]) raises:
        var reader = Reader(data)
        var incoming = self._read_blocks(reader)
        var deletes = DeleteSet.read(reader)
        if reader.remaining() != 0:
            raise Error("trailing update bytes")
        for index in range(len(self.pending)):
            incoming.append(self.pending[index])
        self.pending = List[Block]()
        var guard = 0
        while True:
            var before = len(incoming)
            incoming = self._take(incoming)
            if len(incoming) == before:
                break
            guard += 1
            if guard > before + 2:
                break
        self.pending = incoming^
        for index in range(len(deletes.clients)):
            var client = deletes.clients[index]
            for range_index in range(len(deletes.ranges_by_client[index])):
                var span = deletes.ranges_by_client[index][range_index]
                self._apply_delete(client, span.clock, span.length)
        self._flush_deletes()
        self._merge_pass()

    def encode_update(mut self) raises -> List[UInt8]:
        self._flush_pending()
        var clients = self._encode_clients()
        var buf = Buf()
        buf.write_varuint(len(clients))
        for index in range(len(clients)):
            var client = clients[index]
            var pieces = self._pieces(client)
            if len(pieces) == 0:
                raise Error("client has no structs")
            buf.write_varuint(len(pieces))
            buf.write_varuint(client)
            buf.write_varuint(pieces[0].clock)
            var cursor = pieces[0].clock
            for piece_index in range(len(pieces)):
                var piece = pieces[piece_index]
                if piece.clock != cursor:
                    raise Error("gapped pending is not encoded yet")
                self._write_block(buf, piece)
                cursor = piece.clock + piece.length
        var deletes = self._delete_set()
        deletes.sort_and_merge()
        deletes.write(buf)
        return buf.as_list()

    def encode_update_v2(mut self) raises -> List[UInt8]:
        self._flush_pending()
        var clients = self._encode_clients()
        for index in range(len(clients)):
            var pieces = self._pieces(clients[index])
            for piece_index in range(len(pieces)):
                var kind = pieces[piece_index].kind
                if kind != 1 and kind != 4 and kind != 5 and kind != 6:
                    raise Error("update v2 is not implemented")
        var enc = V2Encoder()
        var rest = Buf()
        rest.write_varuint(len(clients))
        for index in range(len(clients)):
            var client = clients[index]
            var pieces = self._pieces(client)
            if len(pieces) == 0:
                raise Error("client has no structs")
            rest.write_varuint(len(pieces))
            enc.write_client(client)
            rest.write_varuint(pieces[0].clock)
            var cursor = pieces[0].clock
            for piece_index in range(len(pieces)):
                var piece = pieces[piece_index]
                if piece.clock != cursor:
                    raise Error("gapped pending is not encoded yet")
                self._write_block_v2(enc, rest, piece)
                cursor = piece.clock + piece.length
        var deletes = self._delete_set()
        deletes.sort_and_merge()
        var ds_bytes = deletes.encode_v2()
        for byte_index in range(len(ds_bytes)):
            rest.write_byte(Int(ds_bytes[byte_index]))
        return enc.finish(rest.as_list())

    def apply_update_v2(mut self, data: List[UInt8]) raises:
        var dec = V2Decoder(data)
        var incoming = self._read_blocks_v2(dec)
        var deletes = dec.read_delete_set()
        if dec.remaining() != 0 or not dec.channels_done():
            raise Error("trailing update bytes")
        for index in range(len(self.pending)):
            incoming.append(self.pending[index])
        self.pending = List[Block]()
        var guard = 0
        while True:
            var before = len(incoming)
            incoming = self._take(incoming)
            if len(incoming) == before:
                break
            guard += 1
            if guard > before + 2:
                break
        self.pending = incoming^
        for index in range(len(deletes.clients)):
            var client = deletes.clients[index]
            for range_index in range(len(deletes.ranges_by_client[index])):
                var span = deletes.ranges_by_client[index][range_index]
                self._apply_delete(client, span.clock, span.length)
        self._flush_deletes()
        self._merge_pass()

    def encode_diff(mut self, state_vector: List[UInt8]) raises -> List[UInt8]:
        self._flush_pending()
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
        var buf = Buf()
        buf.write_varuint(count)
        for index in range(count):
            self._write_diff_client(buf, clients[index], clocks[index])
        var deletes = self._delete_set()
        deletes.sort_and_merge()
        deletes.write(buf)
        return buf.as_list()

    def encode_transaction(
        self,
        state_vector: List[UInt8],
        var before_deletes: DeleteSet,
        var after_deletes: DeleteSet,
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
        var buf = Buf()
        buf.write_varuint(count)
        for index in range(count):
            self._write_diff_client(buf, clients[index], clocks[index])
        deletes.write(buf)
        return buf.as_list()

    def encode_from_snapshot(
        self, clocks: List[StateClock], deletes: DeleteSet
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
        var buf = Buf()
        buf.write_varuint(count)
        for index in range(count):
            var pieces = self._snapshot_pieces(kept_clients[index], kept_limits[index])
            if len(pieces) == 0:
                raise Error("client has no structs")
            buf.write_varuint(len(pieces))
            buf.write_varuint(kept_clients[index])
            buf.write_varuint(pieces[0].clock)
            var cursor = pieces[0].clock
            for piece_index in range(len(pieces)):
                var piece = pieces[piece_index]
                if piece.clock != cursor:
                    raise Error("gapped client clock")
                self._write_block(buf, piece)
                cursor = piece.clock + piece.length
        deletes.write(buf)
        return buf.as_list()

    def encode_diff_v2(mut self, state_vector: List[UInt8]) raises -> List[UInt8]:
        self._flush_pending()
        var known = self._encode_clients()
        for index in range(len(known)):
            var pieces = self._pieces(known[index])
            for piece_index in range(len(pieces)):
                var kind = pieces[piece_index].kind
                if kind != 1 and kind != 4 and kind != 5 and kind != 6:
                    raise Error("update v2 is not implemented")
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
        var enc = V2Encoder()
        var rest = Buf()
        rest.write_varuint(count)
        for index in range(count):
            self._write_diff_client_v2(enc, rest, clients[index], clocks[index])
        var deletes = self._delete_set()
        deletes.sort_and_merge()
        var ds_bytes = deletes.encode_v2()
        for byte_index in range(len(ds_bytes)):
            rest.write_byte(Int(ds_bytes[byte_index]))
        return enc.finish(rest.as_list())

    def _flush_pending(mut self) raises:
        var waiting_blocks = List[Block]()
        for index in range(len(self.pending)):
            waiting_blocks.append(self.pending[index])
        self.pending = List[Block]()
        self.pending = self._take(waiting_blocks)

    def _snapshot_pieces(self, client: Int, target: Int) raises -> List[Block]:
        var pieces = List[Block]()
        var index = self._client_index(client)
        if index < 0 or target <= 0:
            return pieces^
        var cursor = 0
        for block_index in range(len(self.blocks[index])):
            var stored = self.blocks[index][block_index]
            var block = stored
            if block.kind == 1 and block.type_ref >= 2:
                block.kind = block.type_ref
                block.deleted = False
                block.type_ref = -1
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
        var index = self._client_index(client)
        if index < 0:
            return Loc(-1, -1)
        for block_index in range(len(self.blocks[index])):
            if self.blocks[index][block_index].clock == clock:
                return Loc(index, block_index)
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
        for block_index in range(len(self.blocks[index])):
            var block = self.blocks[index][block_index]
            if block.clock <= clock and clock < block.clock + block.length:
                return Loc(index, block_index)
        return Loc(-1, -1)

    def _must_contain(self, client: Int, clock: Int) raises -> Loc:
        var loc = self._find_containing(client, clock)
        if loc.client_index < 0:
            raise Error("missing clock")
        return loc^

    def _split(mut self, loc: Loc, diff: Int) raises -> Loc:
        var left = self._get(loc)
        if left.kind == 3:
            raise Error("content binary cannot be split")
        if left.kind == 7:
            raise Error("content type cannot be split")
        if left.kind == 5:
            raise Error("content embed cannot be split")
        if left.kind == 6:
            raise Error("content format cannot be split")
        if left.kind == 9:
            raise Error("content doc cannot be split")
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
        if left.kind == 4:
            var parts = split_utf16(left.text, diff)
            left.text = parts.left
            right.text = parts.right
        elif left.kind == 8:
            var parts = split_any_payload(left.payload, diff)
            left.payload = parts.left
            right.payload = parts.right
        elif left.kind == 2:
            var parts = split_json_payload(left.payload, diff)
            left.payload = parts.left
            right.payload = parts.right
        else:
            right.text = ""
            right.payload = String()
        left.length = diff
        var far_client = right.right_client
        var far_clock = right.right_clock
        left.right_client = right.client
        left.right_clock = right.clock
        self._set(loc, left)
        self.blocks[loc.client_index].insert(loc.block_index + 1, right)
        if far_client >= 0:
            var far = self._loc_start(far_client, far_clock)
            if far.client_index >= 0:
                var far_block = self._get(far)
                far_block.left_client = right.client
                far_block.left_clock = right.clock
                self._set(far, far_block)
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
        return self._loc_start(block.parent_client, block.parent_clock).client_index < 0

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
        var guard = 0
        while client >= 0:
            var loc = self._loc_start(client, clock)
            if loc.client_index < 0:
                break
            var block = self._get(loc)
            total += _text_index_width(block)
            client = block.right_client
            clock = block.right_clock
            guard += 1
            if guard > 1000000:
                break
        return total

    def _any_from(self, head_client: Int, head_clock: Int) -> Int:
        var client = head_client
        var clock = head_clock
        var total = 0
        var guard = 0
        while client >= 0:
            var loc = self._loc_start(client, clock)
            if loc.client_index < 0:
                break
            var block = self._get(loc)
            total += _element_width(block)
            client = block.right_client
            clock = block.right_clock
            guard += 1
            if guard > 1000000:
                break
        return total

    def _string_from(self, head_client: Int, head_clock: Int) -> String:
        var client = head_client
        var clock = head_clock
        var out = String()
        var guard = 0
        while client >= 0:
            var loc = self._loc_start(client, clock)
            if loc.client_index < 0:
                break
            var block = self._get(loc)
            if not block.deleted and block.kind == 4:
                out += block.text
            client = block.right_client
            clock = block.right_clock
            guard += 1
            if guard > 1000000:
                break
        return out^

    def _get_any_from(self, head_client: Int, head_clock: Int, index: Int) raises -> AnyValue:
        if index < 0:
            raise Error("insert index out of range")
        var client = head_client
        var clock = head_clock
        var seen = 0
        var guard = 0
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
            guard += 1
            if guard > 1000000:
                break
        raise Error("insert index out of range")

    def _find_spot(
        mut self,
        head_client: Int,
        head_clock: Int,
        index: Int,
        by_element: Bool,
    ) raises -> Spot:
        var left_client = -1
        var left_clock = 0
        var right_client = head_client
        var right_clock = head_clock
        var seen = 0
        while right_client >= 0:
            var loc = self._must_start(right_client, right_clock)
            var block = self._get(loc)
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
        var guard = 0
        while loc.client_index >= 0:
            var block = self._get(loc)
            if block.right_client < 0:
                return Loc(loc.client_index, loc.block_index)
            loc = self._must_start(block.right_client, block.right_clock)
            guard += 1
            if guard > 1000000:
                raise Error("map chain did not settle")
        raise Error("map chain did not settle")

    def _integrate(mut self, block: Block, offset: Int) raises:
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
        if item.parent_client < 0 and len(item.parent.as_bytes()) == 0:
            raise Error("item has no parent")
        if item.parent_client < 0 and item.parent != self.root:
            raise Error("only one root is implemented")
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
                other_client = self.start_client
                other_clock = self.start_clock
            var before = List[IdKey]()
            var conflicting = List[IdKey]()
            var guard = 0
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
                guard += 1
                if guard > 1000000:
                    raise Error("integrate did not settle")
            item.left_client = left_client
            item.left_clock = left_clock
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
                item.right_client = chain_block.client
                item.right_clock = chain_block.clock
            else:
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
            item.right_client = self.start_client
            item.right_clock = self.start_clock
            self.start_client = item.client
            self.start_clock = item.clock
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
        var index = self._ensure_client(item.client)
        if item.clock != self.state(item.client):
            raise Error("integrated clock is not the next clock")
        self.blocks[index].append(item^)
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
        if block.kind == 7 and block.type_ref != 3 and block.type_ref != 6:
            raise Error("deleting a nested type is not implemented")
        if keep or self.retain_deleted:
            block.keep = True
        if block.deleted:
            if block.keep:
                self._set(loc, block)
            return
        block.deleted = True
        var keep_type = block.kind == 7 and block.type_ref != 3
        if (
            collect
            and self.gc
            and not block.keep
            and block.kind != 0
            and block.kind != 1
            and not keep_type
        ):
            block.type_ref = block.kind
            block.kind = 1
        self._set(loc, block)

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
        var clients = List[Int]()
        var clocks = List[Int]()
        var lengths = List[Int]()
        for index in range(len(self.pending_deletes.clients)):
            var client = self.pending_deletes.clients[index]
            for range_index in range(len(self.pending_deletes.ranges_by_client[index])):
                var span = self.pending_deletes.ranges_by_client[index][range_index]
                clients.append(client)
                clocks.append(span.clock)
                lengths.append(span.length)
        self.pending_deletes = DeleteSet()
        for index in range(len(clients)):
            self._apply_delete(clients[index], clocks[index], lengths[index])

    def _can_merge(self, left: Block, right: Block) -> Bool:
        if (
            left.kind == 3
            or right.kind == 3
            or left.kind == 7
            or right.kind == 7
            or left.kind == 5
            or right.kind == 5
            or left.kind == 6
            or right.kind == 6
            or left.kind == 9
            or right.kind == 9
        ):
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

    def _merge_pass(mut self) raises:
        if self.defer_merge:
            return
        var changed = True
        while changed:
            changed = False
            var client_index = 0
            while client_index < len(self.client_ids):
                var block_index = 0
                while block_index < len(self.blocks[client_index]) - 1:
                    var left = self._get(Loc(client_index, block_index))
                    var right = self._get(Loc(client_index, block_index + 1))
                    if self._can_merge(left, right):
                        if left.kind == 4:
                            left.text += right.text
                        elif left.kind == 8 or left.kind == 2:
                            left.payload += right.payload
                        elif left.kind == 1 and left.type_ref == right.type_ref and left.type_ref == 4:
                            left.text += right.text
                        elif (
                            left.kind == 1
                            and left.type_ref == right.type_ref
                            and (left.type_ref == 8 or left.type_ref == 2)
                        ):
                            left.payload += right.payload
                        elif left.kind == 1:
                            left.type_ref = -1
                            left.text = ""
                            left.payload = ""
                        if right.keep:
                            left.keep = True
                        left.length += right.length
                        left.right_client = right.right_client
                        left.right_clock = right.right_clock
                        self._set(Loc(client_index, block_index), left)
                        if right.right_client >= 0:
                            var far = self._loc_start(right.right_client, right.right_clock)
                            if far.client_index >= 0:
                                var far_block = self._get(far)
                                far_block.left_client = left.client
                                far_block.left_clock = left.clock
                                self._set(far, far_block)
                        var kept = List[Block]()
                        for index in range(len(self.blocks[client_index])):
                            if index != block_index + 1:
                                kept.append(self.blocks[client_index][index])
                        self.blocks[client_index] = kept^
                        changed = True
                        break
                    block_index += 1
                if changed:
                    break
                client_index += 1

    def try_gc(mut self) raises:
        var deletes = self._delete_set()
        deletes.sort_and_merge()
        for index in range(len(deletes.clients)):
            var client = deletes.clients[index]
            for range_index in range(len(deletes.ranges_by_client[index])):
                var span = deletes.ranges_by_client[index][range_index]
                var cursor = span.clock
                var end = span.clock + span.length
                while cursor < end:
                    var loc = self._must_contain(client, cursor)
                    var block = self._get(loc)
                    if block.deleted and not block.keep and _gc_content(block.kind):
                        if block.clock < cursor:
                            loc = self._split(loc, cursor - block.clock)
                            block = self._get(loc)
                        if block.clock + block.length > end:
                            _ = self._split(loc, end - block.clock)
                            block = self._get(loc)
                        block.type_ref = block.kind
                        block.kind = 1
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
                if block.deleted and block.kind != 0:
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
                _write_string(buf, block.text)
            elif block.kind == 6:
                if block.length != 1:
                    raise Error("format length is not 1")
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

    def _write_block_v2(self, mut enc: V2Encoder, mut rest: Buf, block: Block, offset: Int = 0) raises:
        if block.kind != 1 and block.kind != 4 and block.kind != 5 and block.kind != 6:
            raise Error("update v2 is not implemented")
        if offset != 0:
            if offset < 0 or offset >= block.length:
                raise Error("struct offset")
            if block.kind == 5:
                raise Error("content embed cannot be split")
            if block.kind == 6:
                raise Error("content format cannot be split")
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
            write_embed_json(rest, block.text)
        elif block.kind == 6:
            if block.length != 1:
                raise Error("format length is not 1")
            enc.write_key(block.payload)
            write_embed_json(rest, block.text)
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
                    var length = reader.read_varuint()
                    if length <= 0:
                        raise Error("struct length must be > 0")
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
                    text = _read_string(reader)
                    length = 1
                elif kind == 6:
                    payload = _read_string(reader)
                    text = _read_string(reader)
                    length = 1
                elif kind == 9:
                    text = _read_string(reader)
                    payload = read_any_value(reader)
                    length = 1
                else:
                    raise Error("content kind is not implemented")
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
                incoming.append(block^)
                clock += length
        return incoming^

    def _read_blocks_v2(self, mut dec: V2Decoder) raises -> List[Block]:
        var incoming = List[Block]()
        var client_count = dec.read_varuint()
        for _ in range(client_count):
            var struct_count = dec.read_varuint()
            var client = dec.read_client()
            var clock = dec.read_varuint()
            for _ in range(struct_count):
                var info = dec.read_info()
                var kind = info & 31
                if kind != 1 and kind != 4 and kind != 5 and kind != 6:
                    raise Error("update v2 is not implemented")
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
                var deleted = False
                var length: Int
                if kind == 4:
                    text = dec.read_string()
                    length = utf16_length(text)
                elif kind == 5:
                    text = _read_v2_embed(dec)
                    length = 1
                elif kind == 6:
                    payload = dec.read_key()
                    text = read_embed_json(dec.rest)
                    length = 1
                else:
                    length = dec.read_len()
                    deleted = True
                if length <= 0:
                    raise Error("struct length must be > 0")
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
                    -1,
                    parent_client,
                    parent_clock,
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
        var guard = 0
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
            guard += 1
            if guard > 1000000:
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
        var guard = 0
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
            guard += 1
            if guard > 1000000:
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
        var guard = 0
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
            guard += 1
            if guard > 1000000:
                raise Error("redo did not settle")
        return StateClock(-1, 0)

    def _redo_linked(mut self, loc: Loc) raises -> Bool:
        var block = self._get(loc)
        if block.kind != 4 and block.kind != 6 and block.kind != 7:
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
        item.keep = True
        self._integrate(item, 0)
        self._merge_pass()
        return True

    def redo_text(
        mut self, client: Int, clock: Int, length: Int, insertions: DeleteSet
    ) raises -> Bool:
        if length <= 0:
            return False
        var loc = self._must_contain(client, clock)
        var block = self._get(loc)
        if block.kind != 4 and block.kind != 6 and block.kind != 7 and block.kind != 8:
            return False
        if block.clock < clock:
            loc = self._split(loc, clock - block.clock)
            block = self._get(loc)
        if block.length > length:
            _ = self._split(loc, length)
            block = self._get(loc)
        if block.redone_client >= 0:
            return False
        if block.kind == 8 and block.has_parent_sub:
            return self._redo_map(loc, insertions)
        if block.kind == 4 or block.kind == 6 or block.kind == 7:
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
        item.keep = True
        self._integrate(item, 0)
        self._merge_pass()
        return True

    def _redo_map(mut self, loc: Loc, insertions: DeleteSet) raises -> Bool:
        var block = self._get(loc)
        var item_client = block.client
        var item_clock = block.clock
        var item_length = block.length
        var payload = block.payload
        var parent = block.parent
        var parent_sub = block.parent_sub
        var parent_client = block.parent_client
        var parent_clock = block.parent_clock
        var origin_client = -1
        var origin_clock = 0
        if block.right_client < 0:
            var current = self._map_rightmost(parent, parent_sub, parent_client, parent_clock)
            if current.client_index >= 0:
                var current_block = self._get(current)
                origin_client = current_block.client
                origin_clock = current_block.clock + current_block.length - 1
        else:
            var left_client = block.client
            var left_clock = block.clock
            var conflict = False
            var guard = 0
            while True:
                var left_block = self._get(self._must_start(left_client, left_clock))
                if left_block.right_client < 0:
                    break
                var right_block = self._get(
                    self._must_start(left_block.right_client, left_block.right_clock)
                )
                var right_id = ID(right_block.client, right_block.clock)
                if right_block.redone_client < 0 and not insertions.is_deleted(right_id):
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
                guard += 1
                if guard > 1000000:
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
            8,
            False,
            String(),
            payload,
            True,
            parent_sub,
        )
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


struct _Sliced(ImplicitlyCopyable):
    var block: Block
    var offset: Int

    def __init__(out self, block: Block, offset: Int):
        self.block = block
        self.offset = offset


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
    var scratch = Store(0, "text")
    var reader = Reader(update)
    var blocks = scratch._read_blocks(reader, True)
    var deletes = DeleteSet.read(reader)
    if reader.remaining() != 0:
        raise Error("trailing update bytes")
    if deletes.client_count() < 0:
        raise Error("delete set")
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
    var scratch = Store(0, "text")
    var reader = Reader(update)
    var blocks = scratch._read_blocks(reader, True)
    var deletes = DeleteSet.read(reader)
    if reader.remaining() != 0:
        raise Error("trailing update bytes")
    if deletes.client_count() < 0:
        raise Error("delete set")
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
        for index in range(len(self.blocks)):
            var kind = self.blocks[index].kind
            if kind != 1 and kind != 4 and kind != 5 and kind != 6:
                raise Error("update v2 is not implemented")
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


def log_update(update: List[UInt8]) raises -> String:
    var decoded = decode_update(update)
    var text = _log_decoded(decoded)
    return text^


def log_update_v2(update: List[UInt8]) raises -> String:
    var decoded = decode_update_v2(update)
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


def _obfuscate(mut decoded: DecodedUpdate) raises:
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
        elif block.kind == 9:
            block.text = _decimal(mark)
            block.payload = "7600"
        elif block.kind == 7:
            if block.type_ref == 3 or block.type_ref == 5:
                var made = "node-" + _decimal(mark)
                if block.type_ref == 5:
                    made = "hook-" + _decimal(mark)
                var original = block.text
                block.text = _remember(name_keys, name_reps, original, made)
        elif block.kind == 6:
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
        if block.has_parent_sub:
            var key_made = _decimal(mark)
            var original_sub = block.parent_sub
            block.parent_sub = _remember(map_keys, map_reps, original_sub, key_made)
        counter += 1
        decoded.blocks[index] = block


def obfuscate_update(data: List[UInt8]) raises -> List[UInt8]:
    var decoded = decode_update(data)
    _obfuscate(decoded)
    return decoded.encode()


def obfuscate_update_v2(data: List[UInt8]) raises -> List[UInt8]:
    var decoded = decode_update_v2(data)
    _obfuscate(decoded)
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


def merge_updates(updates: List[List[UInt8]]) raises -> List[UInt8]:
    var scratch = Store(0, "text")
    var merged = DeleteSet()
    var flat = List[_OrderedBlock]()
    var next_order = 0
    for update_index in range(len(updates)):
        var reader = Reader(updates[update_index])
        var blocks = scratch._read_blocks(reader)
        var deletes = DeleteSet.read(reader)
        if reader.remaining() != 0:
            raise Error("trailing update bytes")
        for block_index in range(len(blocks)):
            flat.append(_OrderedBlock(blocks[block_index], next_order))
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
    var run_counts = List[Int]()
    var run_payloads = List[List[UInt8]]()
    for client_index in range(len(clients)):
        var client = clients[client_index]
        var bucket = List[_OrderedBlock]()
        for index in range(len(flat)):
            if flat[index].block.client == client:
                bucket.append(flat[index])
        _sort_client_blocks(bucket)
        var pieces = List[_Sliced]()
        var covered = False
        var coverage_end = 0
        for piece_index in range(len(bucket)):
            var block = bucket[piece_index].block
            var end = block.clock + block.length
            if covered and end <= coverage_end:
                continue
            var offset = 0
            if covered and block.clock < coverage_end:
                offset = coverage_end - block.clock
            pieces.append(_Sliced(block, offset))
            coverage_end = end
            covered = True
        var cursor_index = 0
        while cursor_index < len(pieces):
            var run_last = cursor_index
            var cursor_end = pieces[cursor_index].block.clock + pieces[cursor_index].block.length
            var look = cursor_index + 1
            while look < len(pieces):
                var next_start = pieces[look].block.clock + pieces[look].offset
                if next_start != cursor_end:
                    break
                cursor_end = pieces[look].block.clock + pieces[look].block.length
                run_last = look
                look += 1
            var payload = Buf()
            payload.write_varuint(client)
            var start = pieces[cursor_index].block.clock + pieces[cursor_index].offset
            payload.write_varuint(start)
            for write_index in range(cursor_index, run_last + 1):
                scratch._write_block(
                    payload,
                    pieces[write_index].block,
                    pieces[write_index].offset,
                )
            run_counts.append(run_last - cursor_index + 1)
            run_payloads.append(payload.as_list())
            cursor_index = run_last + 1
    var buf = Buf()
    buf.write_varuint(len(run_counts))
    for run_index in range(len(run_counts)):
        buf.write_varuint(run_counts[run_index])
        for byte_index in range(len(run_payloads[run_index])):
            buf.write_byte(Int(run_payloads[run_index][byte_index]))
    merged.write(buf)
    return buf.as_list()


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


def _update_v2_to_v1(data: List[UInt8]) raises -> List[UInt8]:
    var scratch = Store(0, "text")
    var dec = V2Decoder(data)
    var blocks = scratch._read_blocks_v2(dec)
    var deletes = dec.read_delete_set()
    if dec.remaining() != 0 or not dec.channels_done():
        raise Error("trailing update bytes")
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
    deletes.write(buf)
    return buf.as_list()


def _update_v1_to_v2(data: List[UInt8]) raises -> List[UInt8]:
    var scratch = Store(0, "text")
    var reader = Reader(data)
    var blocks = scratch._read_blocks(reader)
    var deletes = DeleteSet.read(reader)
    if reader.remaining() != 0:
        raise Error("trailing update bytes")
    for index in range(len(blocks)):
        var kind = blocks[index].kind
        if kind != 1 and kind != 4 and kind != 5 and kind != 6:
            raise Error("update v2 is not implemented")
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
    var ds_bytes = deletes.encode_v2()
    for byte_index in range(len(ds_bytes)):
        rest.write_byte(Int(ds_bytes[byte_index]))
    return enc.finish(rest.as_list())


def encode_state_vector_from_update_v2(update: List[UInt8]) raises -> List[UInt8]:
    return encode_state_vector_from_update(_update_v2_to_v1(update))


def merge_updates_v2(updates: List[List[UInt8]]) raises -> List[UInt8]:
    var decoded = List[List[UInt8]]()
    for index in range(len(updates)):
        var one = _update_v2_to_v1(updates[index])
        decoded.append(one^)
    var merged = merge_updates(decoded)
    return _update_v1_to_v2(merged)


def parse_update_meta_v2(update: List[UInt8]) raises -> UpdateMeta:
    return parse_update_meta(_update_v2_to_v1(update))
