from std.collections import List
from ymo.any import AnyValue, any_array, any_at, any_bool, any_bytes, any_bytes_data, any_child
from ymo.any import any_f32, any_f64, any_int, any_is_undefined, any_key, any_null, any_object, any_string
from ymo.any import any_undefined, json_string_at, payload_bytes
from ymo.binary import Buf, Reader
from ymo.delete_set import DeleteSet, delete_sets_equal, merge_delete_sets
from ymo.id import ID
from ymo.store import Block, DecodedDelete, DecodedStruct, DecodedUpdate, StateClock, Store, TypeChild, UpdateMeta
from ymo.utf16 import split_utf16, utf16_length
from ymo.store import decode_state_vector as _decode_state_vector
from ymo.store import decode_update as _decode_update
from ymo.store import decode_update_v2 as _decode_update_v2
from ymo.store import log_update as _log_update
from ymo.store import log_update_v2 as _log_update_v2
from ymo.store import encode_state_clocks as _encode_state_clocks
from ymo.store import encode_state_vector_from_update as _encode_state_vector_from_update
from ymo.store import encode_state_vector_from_update_v2 as _encode_state_vector_from_update_v2
from ymo.store import merge_updates as _merge_updates
from ymo.store import merge_updates_v2 as _merge_updates_v2
from ymo.store import clocks_contain_update as _clocks_contain_update
from ymo.store import parse_update_meta as _parse_update_meta
from ymo.store import parse_update_meta_v2 as _parse_update_meta_v2
from ymo.store import obfuscate_update as _obfuscate_update
from ymo.store import obfuscate_update_v2 as _obfuscate_update_v2


struct _UndoItem:
    var deletions: DeleteSet
    var insertions: DeleteSet

    def __init__(out self, var deletions: DeleteSet, var insertions: DeleteSet):
        self.deletions = deletions^
        self.insertions = insertions^


struct _Span(ImplicitlyCopyable):
    var client: Int
    var clock: Int
    var length: Int

    def __init__(out self, client: Int, clock: Int, length: Int):
        self.client = client
        self.clock = clock
        self.length = length


struct _UndoStack:
    var attached: Bool
    var capturing: Bool
    var undo_stack: List[_UndoItem]
    var redo_stack: List[_UndoItem]

    def __init__(out self):
        self.attached = False
        self.capturing = False
        self.undo_stack = List[_UndoItem]()
        self.redo_stack = List[_UndoItem]()


struct Transaction:
    var before_clients: List[StateClock]
    var after_clients: List[StateClock]
    var deletes: List[DecodedDelete]
    var local: Bool
    var has_origin: Bool

    def __init__(out self):
        self.before_clients = List[StateClock]()
        self.after_clients = List[StateClock]()
        self.deletes = List[DecodedDelete]()
        self.local = True
        self.has_origin = False


struct Doc:
    var store: Store
    var kind: String
    var undo: _UndoStack
    var event_depth: Int
    var event_clients: List[Int]
    var event_clocks: List[Int]
    var event_deletes: DeleteSet
    var _text_event: String
    var _array_event: String
    var _map_event: String
    var _xml_event: String
    var _transaction: Transaction
    var user_clients: List[Int]
    var user_names: List[String]
    var user_delete_clients: List[Int]
    var user_delete_clocks: List[Int]
    var user_delete_lengths: List[Int]
    var user_delete_names: List[String]

    def __init__(out self, client_id: Int, root: String = "text", kind: String = "text") raises:
        if kind != "text" and kind != "array" and kind != "map" and kind != "xml":
            raise Error("root kind is not implemented")
        self.store = Store(client_id, root)
        self.kind = kind
        self.undo = _UndoStack()
        self.event_depth = 0
        self.event_clients = List[Int]()
        self.event_clocks = List[Int]()
        self.event_deletes = DeleteSet()
        self._text_event = String()
        self._array_event = String()
        self._map_event = String()
        self._xml_event = String()
        self._transaction = Transaction()
        self.user_clients = List[Int]()
        self.user_names = List[String]()
        self.user_delete_clients = List[Int]()
        self.user_delete_clocks = List[Int]()
        self.user_delete_lengths = List[Int]()
        self.user_delete_names = List[String]()

    def insert(mut self, index: Int, text: String) raises:
        if self.kind == "map":
            raise Error("string insert on a map root")
        if self.kind != "text":
            raise Error("string insert on an array root")
        var owner = self._open_event()
        try:
            if self.undo.attached:
                var client = self.store.client_id
                var before = self.store.state(client)
                self.store.local_insert(index, text)
                var after = self.store.state(client)
                if after > before:
                    var insertions = DeleteSet()
                    insertions.add(client, before, after - before)
                    self._capture(insertions^, DeleteSet())
            else:
                self.store.local_insert(index, text)
        finally:
            self._close_event(owner)

    def insert_embed(mut self, index: Int, json: String) raises:
        if self.kind == "map":
            raise Error("embed insert on a map root")
        if self.kind != "text":
            raise Error("embed insert on an array root")
        var owner = self._open_event()
        try:
            self.store.local_insert_embed(index, json)
        finally:
            self._close_event(owner)

    def embed_json(self, index: Int) raises -> String:
        if self.kind == "map":
            raise Error("embed get on a map root")
        if self.kind != "text":
            raise Error("embed get on an array root")
        return self.store.embed_json(index)

    def insert_with_mark(mut self, index: Int, text: String, key: String, json: String) raises:
        if self.kind == "map":
            raise Error("mark insert on a map root")
        if self.kind != "text":
            raise Error("mark insert on an array root")
        var owner = self._open_event()
        try:
            if self.undo.attached:
                var client = self.store.client_id
                var before = self.store.state(client)
                self.store.local_insert_with_mark(index, text, key, json)
                var after = self.store.state(client)
                if after > before:
                    var insertions = DeleteSet()
                    insertions.add(client, before, after - before)
                    self._capture(insertions^, DeleteSet())
            else:
                self.store.local_insert_with_mark(index, text, key, json)
        finally:
            self._close_event(owner)

    def insert_with_two_marks(
        mut self,
        index: Int,
        text: String,
        key0: String,
        json0: String,
        key1: String,
        json1: String,
    ) raises:
        if self.kind == "map":
            raise Error("mark insert on a map root")
        if self.kind != "text":
            raise Error("mark insert on an array root")
        var owner = self._open_event()
        try:
            if self.undo.attached:
                var client = self.store.client_id
                var before = self.store.state(client)
                self.store.local_insert_with_two_marks(index, text, key0, json0, key1, json1)
                var after = self.store.state(client)
                if after > before:
                    var insertions = DeleteSet()
                    insertions.add(client, before, after - before)
                    self._capture(insertions^, DeleteSet())
            else:
                self.store.local_insert_with_two_marks(index, text, key0, json0, key1, json1)
        finally:
            self._close_event(owner)

    def format_range(mut self, index: Int, length: Int, key: String, json: String) raises:
        if self.kind == "map":
            raise Error("format range on a map root")
        if self.kind != "text":
            raise Error("format range on an array root")
        var owner = self._open_event()
        try:
            if self.undo.attached:
                var client = self.store.client_id
                var before = self.store.state(client)
                self.store.local_format_range(index, length, key, json)
                var after = self.store.state(client)
                if after > before:
                    var insertions = DeleteSet()
                    insertions.add(client, before, after - before)
                    self._capture(insertions^, DeleteSet())
            else:
                self.store.local_format_range(index, length, key, json)
        finally:
            self._close_event(owner)

    def format_json(self, index: Int, key: String) raises -> String:
        if self.kind == "map":
            raise Error("format get on a map root")
        if self.kind != "text":
            raise Error("format get on an array root")
        return self.store.format_json(index, key)

    def insert_any(mut self, index: Int, values: List[AnyValue]) raises:
        if self.kind == "map":
            raise Error("any insert on a map root")
        if self.kind != "array":
            raise Error("any insert on a text root")
        var owner = self._open_event()
        try:
            if self.undo.attached:
                var client = self.store.client_id
                var before = self.store.state(client)
                self.store.local_insert_any(index, values)
                var after = self.store.state(client)
                if after > before:
                    var insertions = DeleteSet()
                    insertions.add(client, before, after - before)
                    self._capture(insertions^, DeleteSet())
            else:
                self.store.local_insert_any(index, values)
        finally:
            self._close_event(owner)

    def insert_json(mut self, index: Int, values: List[String]) raises:
        if self.kind == "map":
            raise Error("json insert on a map root")
        if self.kind != "array":
            raise Error("json insert on a text root")
        var owner = self._open_event()
        try:
            self.store.local_insert_json(index, values)
        finally:
            self._close_event(owner)

    def insert_bytes(mut self, index: Int, value: List[UInt8]) raises:
        if self.kind == "map":
            raise Error("bytes insert on a map root")
        if self.kind != "array":
            raise Error("bytes insert on a text root")
        var owner = self._open_event()
        try:
            self.store.local_insert_bytes(index, value)
        finally:
            self._close_event(owner)

    def insert_subdoc(mut self, index: Int, guid: String, opts: AnyValue) raises:
        if self.kind == "map":
            raise Error("subdoc insert on a map root")
        if self.kind != "array":
            raise Error("subdoc insert on a text root")
        var owner = self._open_event()
        try:
            self.store.local_insert_subdoc(index, guid, opts)
        finally:
            self._close_event(owner)

    def _note_mapped_delete(mut self, added: DeleteSet):
        var name = _mapped_user(self, self.store.client_id)
        if name == "":
            return
        for index in range(len(added.clients)):
            var client = added.clients[index]
            for range_index in range(len(added.ranges_by_client[index])):
                var span = added.ranges_by_client[index][range_index]
                self.user_delete_clients.append(client)
                self.user_delete_clocks.append(span.clock)
                self.user_delete_lengths.append(span.length)
                self.user_delete_names.append(name)

    def delete(mut self, index: Int, length: Int) raises:
        if self.kind == "map":
            raise Error("index delete on a map root")
        var owner = self._open_event()
        try:
            var before = self.store.integrated_delete_set()
            if (
                self.kind == "text" or self.kind == "array" or self.kind == "xml"
            ) and self.undo.attached:
                self.store.local_delete(index, length, False, True)
                var deletions = self.store.delete_delta(before^)
                self._note_mapped_delete(deletions)
                self._capture(DeleteSet(), deletions^)
            else:
                self.store.local_delete(index, length)
                var added = self.store.delete_delta(before^)
                self._note_mapped_delete(added)
        finally:
            self._close_event(owner)

    def try_gc(mut self) raises:
        self.store.try_gc()

    def map_set(mut self, key: String, value: AnyValue) raises:
        if self.kind != "map":
            raise Error("map set on a non-map root")
        var owner = self._open_event()
        try:
            if self.undo.attached:
                var before_deletes = self.store.integrated_delete_set()
                var client = self.store.client_id
                var before = self.store.state(client)
                self.store.local_map_set(key, value)
                var after = self.store.state(client)
                var insertions = DeleteSet()
                if after > before:
                    insertions.add(client, before, after - before)
                var deletions = self.store.delete_delta(before_deletes^)
                self._capture(insertions^, deletions^)
            else:
                self.store.local_map_set(key, value)
        finally:
            self._close_event(owner)

    def map_set_bytes(mut self, key: String, value: List[UInt8]) raises:
        if self.kind != "map":
            raise Error("map set on a non-map root")
        var owner = self._open_event()
        try:
            self.store.local_map_set_bytes(key, value)
        finally:
            self._close_event(owner)

    def map_set_subdoc(mut self, key: String, guid: String, opts: AnyValue) raises:
        if self.kind != "map":
            raise Error("subdoc set on a non-map root")
        var owner = self._open_event()
        try:
            self.store.local_map_set_subdoc(key, guid, opts)
        finally:
            self._close_event(owner)

    def insert_xml_element(mut self, index: Int, name: String) raises -> Int:
        if self.kind != "xml":
            raise Error("element insert on a non-xml root")
        var owner = self._open_event()
        var created: Int
        try:
            if self.undo.attached:
                var client = self.store.client_id
                var before = self.store.state(client)
                created = self.store.local_insert_xml_element(index, name)
                var after = self.store.state(client)
                if after > before:
                    var insertions = DeleteSet()
                    insertions.add(client, before, after - before)
                    self._capture(insertions^, DeleteSet())
            else:
                created = self.store.local_insert_xml_element(index, name)
        finally:
            self._close_event(owner)
        return created

    def insert_xml_hook(mut self, index: Int, name: String) raises -> Int:
        if self.kind != "xml":
            raise Error("hook insert on a non-xml root")
        var owner = self._open_event()
        var created: Int
        try:
            created = self.store.local_insert_xml_hook(index, name)
        finally:
            self._close_event(owner)
        return created

    def insert_xml_fragment(mut self, index: Int) raises -> Int:
        if self.kind != "xml":
            raise Error("fragment insert on a non-xml root")
        var owner = self._open_event()
        var created: Int
        try:
            created = self.store.local_insert_xml_fragment(index)
        finally:
            self._close_event(owner)
        return created

    def xml_name(self, index: Int) raises -> String:
        if self.kind != "xml":
            raise Error("xml name on a non-xml root")
        return self.store.xml_name(index)

    def xml_name(self, parent_client: Int, parent_clock: Int) raises -> String:
        if self.kind != "xml":
            raise Error("xml name on a non-xml root")
        return self.store.xml_name(parent_client, parent_clock)

    def insert_xml_text(
        mut self, parent_client: Int, parent_clock: Int, index: Int, text: String
    ) raises -> Int:
        if self.kind != "xml":
            return self.store.local_insert_xml_text(parent_client, parent_clock, index, text)
        var owner = self._open_event()
        var created: Int
        try:
            if self.undo.attached:
                var client = self.store.client_id
                var before = self.store.state(client)
                created = self.store.local_insert_xml_text(parent_client, parent_clock, index, text)
                var after = self.store.state(client)
                if after > before:
                    var insertions = DeleteSet()
                    insertions.add(client, before, after - before)
                    self._capture(insertions^, DeleteSet())
            else:
                created = self.store.local_insert_xml_text(parent_client, parent_clock, index, text)
        finally:
            self._close_event(owner)
        return created

    def insert_xml_text(mut self, index: Int, text: String) raises -> Int:
        if self.kind != "xml":
            raise Error("xml text insert on a non-xml root")
        var owner = self._open_event()
        var created: Int
        try:
            created = self.store.local_insert_root_xml_text(index, text)
        finally:
            self._close_event(owner)
        return created

    def nested_insert_xml_element(
        mut self, parent_client: Int, parent_clock: Int, index: Int, name: String
    ) raises -> Int:
        if self.kind != "xml":
            return self.store.nested_insert_xml_element(parent_client, parent_clock, index, name)
        var owner = self._open_event()
        var created: Int
        try:
            created = self.store.nested_insert_xml_element(parent_client, parent_clock, index, name)
        finally:
            self._close_event(owner)
        return created

    def nested_insert_xml_fragment(
        mut self, parent_client: Int, parent_clock: Int, index: Int
    ) raises -> Int:
        if self.kind != "xml":
            return self.store.nested_insert_xml_fragment(parent_client, parent_clock, index)
        var owner = self._open_event()
        var created: Int
        try:
            created = self.store.nested_insert_xml_fragment(parent_client, parent_clock, index)
        finally:
            self._close_event(owner)
        return created

    def insert_type(mut self, index: Int, type_name: String) raises -> Int:
        if self.kind == "map":
            raise Error("type insert on a map root")
        if self.kind != "array":
            raise Error("type insert on a text root")
        var owner = self._open_event()
        var created: Int
        try:
            created = self.store.local_insert_type(index, type_name)
        finally:
            self._close_event(owner)
        return created

    def map_set_type(mut self, key: String, type_name: String) raises -> Int:
        if self.kind != "map":
            raise Error("type set on a non-map root")
        var owner = self._open_event()
        var created: Int
        try:
            created = self.store.local_map_set_type(key, type_name)
        finally:
            self._close_event(owner)
        return created

    def nested_map_set(mut self, parent_client: Int, parent_clock: Int, key: String, value: AnyValue) raises:
        if self.kind != "xml":
            self.store.nested_map_set(parent_client, parent_clock, key, value)
            return
        var owner = self._open_event()
        try:
            if self.undo.attached:
                var before_deletes = self.store.integrated_delete_set()
                var client = self.store.client_id
                var before = self.store.state(client)
                self.store.nested_map_set(parent_client, parent_clock, key, value)
                var after = self.store.state(client)
                var insertions = DeleteSet()
                if after > before:
                    insertions.add(client, before, after - before)
                var deletions = self.store.delete_delta(before_deletes^)
                self._capture(insertions^, deletions^)
            else:
                self.store.nested_map_set(parent_client, parent_clock, key, value)
        finally:
            self._close_event(owner)

    def nested_map_get(self, parent_client: Int, parent_clock: Int, key: String) raises -> AnyValue:
        return self.store.nested_map_get(parent_client, parent_clock, key)

    def nested_map_has(self, parent_client: Int, parent_clock: Int, key: String) raises -> Bool:
        return self.store.nested_map_has(parent_client, parent_clock, key)

    def nested_map_delete(mut self, parent_client: Int, parent_clock: Int, key: String) raises:
        if self.kind != "xml":
            self.store.nested_map_delete(parent_client, parent_clock, key)
            return
        var owner = self._open_event()
        try:
            var before = self.store.integrated_delete_set()
            self.store.nested_map_delete(parent_client, parent_clock, key)
            var added = self.store.delete_delta(before^)
            self._note_mapped_delete(added)
            if self.undo.attached:
                self._capture(DeleteSet(), added^)
        finally:
            self._close_event(owner)

    def nested_insert_any(
        mut self,
        parent_client: Int,
        parent_clock: Int,
        index: Int,
        values: List[AnyValue],
    ) raises:
        self.store.nested_insert_any(parent_client, parent_clock, index, values)

    def nested_get_any(self, parent_client: Int, parent_clock: Int, index: Int) raises -> AnyValue:
        return self.store.nested_get_any(parent_client, parent_clock, index)

    def nested_any_length(self, parent_client: Int, parent_clock: Int) raises -> Int:
        return self.store.nested_any_length(parent_client, parent_clock)

    def nested_insert(mut self, parent_client: Int, parent_clock: Int, index: Int, text: String) raises:
        self.store.nested_insert(parent_client, parent_clock, index, text)

    def nested_to_string(self, parent_client: Int, parent_clock: Int) raises -> String:
        return self.store.nested_to_string(parent_client, parent_clock)

    def map_delete(mut self, key: String) raises:
        if self.kind != "map":
            raise Error("map delete on a non-map root")
        var owner = self._open_event()
        try:
            var before = self.store.integrated_delete_set()
            self.store.local_map_delete(key)
            var added = self.store.delete_delta(before^)
            self._note_mapped_delete(added)
            if self.undo.attached:
                self._capture(DeleteSet(), added^)
        finally:
            self._close_event(owner)

    def map_has(self, key: String) raises -> Bool:
        if self.kind != "map":
            raise Error("map has on a non-map root")
        return self.store.map_has(key)

    def map_get(self, key: String) raises -> AnyValue:
        if self.kind != "map":
            raise Error("map get on a non-map root")
        return self.store.map_get(key)

    def map_get_bytes(self, key: String) raises -> List[UInt8]:
        if self.kind != "map":
            raise Error("map get on a non-map root")
        return self.store.map_get_bytes(key)

    def map_subdoc_guid(self, key: String) raises -> String:
        if self.kind != "map":
            raise Error("subdoc get on a non-map root")
        return self.store.map_subdoc_guid(key)

    def map_subdoc_opts(self, key: String) raises -> AnyValue:
        if self.kind != "map":
            raise Error("subdoc get on a non-map root")
        return self.store.map_subdoc_opts(key)

    def to_string(self) raises -> String:
        if self.kind == "xml":
            return self.store.xml_to_string()
        return self.store.to_string()

    def to_json(self) raises -> String:
        if self.kind == "text":
            return self.store.to_string()
        if self.kind == "array":
            return _json_array(self)
        if self.kind == "map":
            return _json_map(self)
        raise Error("to_json is not implemented")

    def visible_length(self) -> Int:
        return self.store.visible_length()

    def any_length(self) -> Int:
        return self.store.any_length()

    def get_any(self, index: Int) raises -> AnyValue:
        return self.store.get_any(index)

    def json_at(self, index: Int) raises -> String:
        if self.kind == "map":
            raise Error("json get on a map root")
        if self.kind != "array":
            raise Error("json get on a text root")
        return self.store.json_at(index)

    def get_bytes(self, index: Int) raises -> List[UInt8]:
        if self.kind == "map":
            raise Error("bytes get on a map root")
        if self.kind != "array":
            raise Error("bytes get on a text root")
        return self.store.get_bytes(index)

    def subdoc_guid(self, index: Int) raises -> String:
        if self.kind == "map":
            raise Error("subdoc get on a map root")
        if self.kind != "array":
            raise Error("subdoc get on a text root")
        return self.store.subdoc_guid(index)

    def subdoc_opts(self, index: Int) raises -> AnyValue:
        if self.kind == "map":
            raise Error("subdoc get on a map root")
        if self.kind != "array":
            raise Error("subdoc get on a text root")
        return self.store.subdoc_opts(index)

    def state(self, client: Int) -> Int:
        return self.store.state(client)

    def encode_update(mut self) raises -> List[UInt8]:
        return self.store.encode_update()

    def encode_update_v2(mut self) raises -> List[UInt8]:
        if self.kind != "text":
            raise Error("update v2 is not implemented")
        return self.store.encode_update_v2()

    def encode_diff(mut self, state_vector: List[UInt8]) raises -> List[UInt8]:
        return self.store.encode_diff(state_vector)

    def encode_diff_v2(mut self, state_vector: List[UInt8]) raises -> List[UInt8]:
        if self.kind != "text":
            raise Error("update v2 is not implemented")
        return self.store.encode_diff_v2(state_vector)

    def encode_state_vector(self) raises -> List[UInt8]:
        return self.store.encode_state_vector()

    def apply_update(mut self, data: List[UInt8]) raises:
        self.store.apply_update(data)

    def apply_update_v2(mut self, data: List[UInt8]) raises:
        self.store.apply_update_v2(data)

    def _capture(mut self, var insertions: DeleteSet, var deletions: DeleteSet) raises:
        insertions.sort_and_merge()
        deletions.sort_and_merge()
        if insertions.client_count() == 0 and deletions.client_count() == 0:
            return
        self.undo.redo_stack = List[_UndoItem]()
        if self.undo.capturing and len(self.undo.undo_stack) > 0:
            var last = self._take_undo()
            var merged_ins = merge_delete_sets(last.insertions, insertions)
            var merged_del = merge_delete_sets(last.deletions, deletions)
            self.undo.undo_stack.append(_UndoItem(merged_del^, merged_ins^))
        else:
            self.undo.undo_stack.append(_UndoItem(deletions^, insertions^))
        self.undo.capturing = True

    def _take_undo(mut self) -> _UndoItem:
        return self.undo.undo_stack.pop()

    def _take_redo(mut self) -> _UndoItem:
        return self.undo.redo_stack.pop()

    def _deletion_spans(self, ds: DeleteSet) raises -> List[_Span]:
        var spans = List[_Span]()
        for index in range(len(ds.clients)):
            var client = ds.clients[index]
            for range_index in range(len(ds.ranges_by_client[index])):
                var span = ds.ranges_by_client[index][range_index]
                var cursor = span.clock
                var end = span.clock + span.length
                var guard = 0
                while cursor < end:
                    var loc = self.store._must_contain(client, cursor)
                    var block = self.store._get(loc)
                    var piece_end = block.clock + block.length
                    if piece_end > end:
                        piece_end = end
                    var piece = piece_end - cursor
                    if piece <= 0:
                        raise Error("undo span")
                    spans.append(_Span(client, cursor, piece))
                    cursor = piece_end
                    guard += 1
                    if guard > 1000000:
                        raise Error("undo span")
        return spans^

    def _redo_spans(mut self, insertions: DeleteSet, spans: List[_Span]) raises:
        for index in range(len(spans)):
            var span = spans[index]
            if insertions.is_deleted(ID(span.client, span.clock)):
                continue
            _ = self.store.redo_text(span.client, span.clock, span.length, insertions)

    def _delete_spans(mut self, spans: List[_Span]) raises:
        var index = len(spans)
        while index > 0:
            index -= 1
            var span = spans[index]
            var followed = self.store.follow_redone(span.client, span.clock)
            if not self.store.clock_is_deleted(followed.client, followed.clock):
                self.store.delete_kept(followed.client, followed.clock, span.length)

    def _invert(mut self, var item: _UndoItem, to_redo: Bool) raises:
        var before_deletes = self.store.integrated_delete_set()
        var client = self.store.client_id
        var before_clock = self.store.state(client)
        var redo_spans = self._deletion_spans(item.deletions)
        self._redo_spans(item.insertions, redo_spans)
        var delete_spans = self._deletion_spans(item.insertions)
        self._delete_spans(delete_spans)
        var insertions = DeleteSet()
        var after_clock = self.store.state(client)
        if after_clock > before_clock:
            insertions.add(client, before_clock, after_clock - before_clock)
        var deletions = self.store.delete_delta(before_deletes^)
        insertions.sort_and_merge()
        deletions.sort_and_merge()
        if insertions.client_count() == 0 and deletions.client_count() == 0:
            return
        if to_redo:
            self.undo.redo_stack.append(_UndoItem(deletions^, insertions^))
        else:
            self.undo.undo_stack.append(_UndoItem(deletions^, insertions^))

    def _pop_undo(mut self, from_redo: Bool) raises:
        if from_redo:
            if len(self.undo.redo_stack) == 0:
                return
        elif len(self.undo.undo_stack) == 0:
            return
        self.undo.capturing = False
        if from_redo:
            var item = self._take_redo()
            self._invert(item^, False)
        else:
            var item = self._take_undo()
            self._invert(item^, True)

    def _before_clock(self, client: Int) -> Int:
        for index in range(len(self.event_clients)):
            if self.event_clients[index] == client:
                return self.event_clocks[index]
        return 0

    def _was_deleted(self, client: Int, clock: Int) raises -> Bool:
        if client < 0 or clock < 0:
            return False
        return self.event_deletes.is_deleted(ID(client, clock))

    def _event_changed(self) raises -> Bool:
        for index in range(len(self.store.client_ids)):
            var client = self.store.client_ids[index]
            if self.store.state(client) != self._before_clock(client):
                return True
        for index in range(len(self.store.client_ids)):
            var client = self.store.client_ids[index]
            for block_index in range(len(self.store.blocks[index])):
                var block = self.store.blocks[index][block_index]
                if block.deleted and block.kind != 0:
                    var cursor = block.clock
                    var end = block.clock + block.length
                    while cursor < end:
                        if not self._was_deleted(client, cursor):
                            return True
                        cursor += 1
        return False

    def _open_event(mut self) raises -> Bool:
        if self.event_depth > 0:
            self.event_depth += 1
            return False
        var clients = List[Int]()
        var clocks = List[Int]()
        for index in range(len(self.store.client_ids)):
            var client = self.store.client_ids[index]
            clients.append(client)
            clocks.append(self.store.state(client))
        var deletes = self.store.integrated_delete_set()
        self.event_clients = clients^
        self.event_clocks = clocks^
        self.event_deletes = deletes^
        self.store.defer_merge = True
        self.event_depth = 1
        return True

    def _close_event(mut self, owner: Bool) raises:
        if not owner:
            if self.event_depth > 0:
                self.event_depth -= 1
            return
        var should_record = self.event_depth > 0
        self.event_depth = 0
        if should_record and self._event_changed():
            if self.kind == "text":
                var text_written = _make_text_event(self)
                self._text_event = text_written
            elif self.kind == "array":
                var array_written = _make_array_event(self)
                self._array_event = array_written
            elif self.kind == "map":
                var map_written = _make_map_event(self)
                self._map_event = map_written
            elif self.kind == "xml":
                var xml_written = _make_xml_event(self)
                if len(xml_written.as_bytes()) > 0:
                    self._xml_event = xml_written
        if self.store.defer_merge:
            self.store.defer_merge = False
            self.store._merge_pass()


def cleanup_ytext(mut doc: Doc) raises -> Int:
    return doc.store.cleanup_ytext()


def manager(mut doc: Doc):
    doc.undo.attached = True
    doc.store.retain_deleted = True


def stop_capturing(mut doc: Doc):
    doc.undo.capturing = False


def undo(mut doc: Doc) raises:
    doc._pop_undo(False)


def redo(mut doc: Doc) raises:
    doc._pop_undo(True)


def text_event(doc: Doc) -> String:
    return doc._text_event


def array_event(doc: Doc) -> String:
    return doc._array_event


def map_event(doc: Doc) -> String:
    return doc._map_event


def xml_event(doc: Doc) -> String:
    return doc._xml_event


def _mapped_user(doc: Doc, client: Int) -> String:
    for index in range(len(doc.user_clients)):
        if doc.user_clients[index] == client:
            return doc.user_names[index]
    return ""


def set_user(mut doc: Doc, client: Int, name: String):
    for index in range(len(doc.user_clients)):
        if doc.user_clients[index] == client:
            doc.user_names[index] = name
            return
    doc.user_clients.append(client)
    doc.user_names.append(name)


def user_of(doc: Doc, client: Int) -> String:
    return _mapped_user(doc, client)


def user_of_deleted(doc: Doc, client: Int, clock: Int) -> String:
    var found = ""
    for index in range(len(doc.user_delete_clients)):
        if doc.user_delete_clients[index] != client:
            continue
        var start = doc.user_delete_clocks[index]
        if clock >= start and clock < start + doc.user_delete_lengths[index]:
            found = doc.user_delete_names[index]
    return found


struct Edit(ImplicitlyCopyable):
    var op: String
    var index: Int
    var text: String
    var length: Int
    var value: AnyValue
    var parent_client: Int
    var parent_clock: Int

    def __init__(
        out self,
        op: String,
        index: Int,
        text: String,
        length: Int,
        value: AnyValue,
        parent_client: Int = -1,
        parent_clock: Int = 0,
    ):
        self.op = op
        self.index = index
        self.text = text
        self.length = length
        self.value = value
        self.parent_client = parent_client
        self.parent_clock = parent_clock


def insert_edit(index: Int, text: String) -> Edit:
    return Edit("insert", index, text, 0, any_null())


def delete_edit(index: Int, length: Int) -> Edit:
    return Edit("delete", index, String(), length, any_null())


def insert_any_edit(index: Int, value: AnyValue) -> Edit:
    return Edit("insert_any", index, String(), 0, value)


def map_set_edit(key: String, value: AnyValue) -> Edit:
    return Edit("map_set", 0, key, 0, value)


def map_delete_edit(key: String) -> Edit:
    return Edit("map_delete", 0, key, 0, any_null())


def xml_element_edit(index: Int, name: String) -> Edit:
    return Edit("xml_element", index, name, 0, any_null())


def attribute_set_edit(
    parent_client: Int, parent_clock: Int, key: String, value: AnyValue
) -> Edit:
    return Edit("attribute_set", 0, key, 0, value, parent_client, parent_clock)


def attribute_delete_edit(parent_client: Int, parent_clock: Int, key: String) -> Edit:
    return Edit("attribute_delete", 0, key, 0, any_null(), parent_client, parent_clock)


def xml_text_edit(parent_client: Int, parent_clock: Int, index: Int, text: String) -> Edit:
    return Edit("xml_text", index, text, 0, any_null(), parent_client, parent_clock)


def _copy_delete_set(source: DeleteSet) raises -> DeleteSet:
    var copied = DeleteSet()
    for index in range(len(source.clients)):
        var client = source.clients[index]
        var range_count = len(source.ranges_by_client[index])
        for range_index in range(range_count):
            var span = source.ranges_by_client[index][range_index]
            copied.add(client, span.clock, span.length)
    return copied^


def _delete_ranges(source: DeleteSet) -> List[DecodedDelete]:
    var count = len(source.clients)
    var order = List[Int]()
    for index in range(count):
        order.append(index)
    for left in range(count):
        for right in range(left + 1, count):
            if source.clients[order[right]] > source.clients[order[left]]:
                var swap = order[left]
                order[left] = order[right]
                order[right] = swap
    var ranges = List[DecodedDelete]()
    for position in range(count):
        var index = order[position]
        var client = source.clients[index]
        var range_count = len(source.ranges_by_client[index])
        for range_index in range(range_count):
            var span = source.ranges_by_client[index][range_index]
            if span.length <= 0:
                continue
            ranges.append(DecodedDelete(client, span.clock, span.length))
    return ranges^


def _stored_transaction(
    var before_clients: List[StateClock],
    var after_clients: List[StateClock],
    var deletes: List[DecodedDelete],
) -> Transaction:
    var txn = Transaction()
    txn.before_clients = before_clients^
    txn.after_clients = after_clients^
    txn.deletes = deletes^
    txn.local = True
    txn.has_origin = False
    return txn^


def last_transaction(doc: Doc) -> Transaction:
    var txn = Transaction()
    for index in range(len(doc._transaction.before_clients)):
        var entry = doc._transaction.before_clients[index]
        txn.before_clients.append(StateClock(entry.client, entry.clock))
    for index in range(len(doc._transaction.after_clients)):
        var entry = doc._transaction.after_clients[index]
        txn.after_clients.append(StateClock(entry.client, entry.clock))
    for index in range(len(doc._transaction.deletes)):
        var entry = doc._transaction.deletes[index]
        txn.deletes.append(DecodedDelete(entry.client, entry.clock, entry.length))
    txn.local = doc._transaction.local
    txn.has_origin = doc._transaction.has_origin
    return txn^


def transact(mut doc: Doc, edits: List[Edit]) raises -> List[UInt8]:
    var owner = doc._open_event()
    var result: List[UInt8]
    var closed = False
    try:
        var before_state = doc.encode_state_vector()
        var before_clients = decode_state_vector(before_state)
        var before_deletes = doc.store.integrated_delete_set()
        for index in range(len(edits)):
            var edit = edits[index]
            if edit.op == "insert":
                doc.insert(edit.index, edit.text)
            elif edit.op == "delete":
                doc.delete(edit.index, edit.length)
            elif edit.op == "insert_any":
                var values = List[AnyValue]()
                values.append(edit.value)
                doc.insert_any(edit.index, values)
            elif edit.op == "map_set":
                doc.map_set(edit.text, edit.value)
            elif edit.op == "map_delete":
                doc.map_delete(edit.text)
            elif edit.op == "xml_element":
                _ = doc.insert_xml_element(edit.index, edit.text)
            elif edit.op == "attribute_set":
                doc.nested_map_set(edit.parent_client, edit.parent_clock, edit.text, edit.value)
            elif edit.op == "attribute_delete":
                doc.nested_map_delete(edit.parent_client, edit.parent_clock, edit.text)
            elif edit.op == "xml_text":
                _ = doc.insert_xml_text(edit.parent_client, edit.parent_clock, edit.index, edit.text)
            else:
                raise Error("unknown edit")
        doc._close_event(owner)
        closed = True
        var after_clients = decode_state_vector(doc.encode_state_vector())
        var before_copy = _copy_delete_set(before_deletes)
        var added = doc.store.delete_delta(before_copy^)
        var ranges = _delete_ranges(added)
        var after_deletes = doc.store.integrated_delete_set()
        result = doc.store.encode_transaction(before_state, before_deletes^, after_deletes^)
        doc._transaction = _stored_transaction(before_clients^, after_clients^, ranges^)
    finally:
        if not closed:
            doc._close_event(owner)
    return result^


def read_update(mut doc: Doc, data: List[UInt8]) raises:
    doc.apply_update(data)


def read_update_v2(mut doc: Doc, data: List[UInt8]) raises:
    doc.apply_update_v2(data)


def convert_update_v1_to_v2(data: List[UInt8]) raises -> List[UInt8]:
    var doc = Doc(0)
    doc.apply_update(data)
    return doc.encode_update_v2()


def convert_update_v2_to_v1(data: List[UInt8]) raises -> List[UInt8]:
    var doc = Doc(0)
    doc.apply_update_v2(data)
    return doc.encode_update()


def decode_state_vector(data: List[UInt8]) raises -> List[StateClock]:
    return _decode_state_vector(data)


def encode_state_clocks(entries: List[StateClock]) raises -> List[UInt8]:
    return _encode_state_clocks(entries)


def encode_state_vector_from_update(update: List[UInt8]) raises -> List[UInt8]:
    return _encode_state_vector_from_update(update)


def merge_updates(updates: List[List[UInt8]]) raises -> List[UInt8]:
    return _merge_updates(updates)


def parse_update_meta(update: List[UInt8]) raises -> UpdateMeta:
    return _parse_update_meta(update)


def decode_update(data: List[UInt8]) raises -> DecodedUpdate:
    return _decode_update(data)


def decode_update_v2(data: List[UInt8]) raises -> DecodedUpdate:
    return _decode_update_v2(data)


def log_update(data: List[UInt8]) raises -> String:
    return _log_update(data)


def log_update_v2(data: List[UInt8]) raises -> String:
    return _log_update_v2(data)


def encode_state_vector_from_update_v2(update: List[UInt8]) raises -> List[UInt8]:
    return _encode_state_vector_from_update_v2(update)


def merge_updates_v2(updates: List[List[UInt8]]) raises -> List[UInt8]:
    return _merge_updates_v2(updates)


def parse_update_meta_v2(update: List[UInt8]) raises -> UpdateMeta:
    return _parse_update_meta_v2(update)


def obfuscate_update(data: List[UInt8]) raises -> List[UInt8]:
    return _obfuscate_update(data)


def obfuscate_update_v2(data: List[UInt8]) raises -> List[UInt8]:
    return _obfuscate_update_v2(data)


struct Snapshot:
    var deletes: DeleteSet
    var clocks: List[StateClock]

    def __init__(out self):
        self.deletes = DeleteSet()
        self.clocks = List[StateClock]()


def create_snapshot(var deletes: DeleteSet, var clocks: List[StateClock]) -> Snapshot:
    var snap = Snapshot()
    snap.deletes = deletes^
    snap.clocks = clocks^
    return snap^


def empty_snapshot() -> Snapshot:
    return create_snapshot(DeleteSet(), List[StateClock]())


def snapshot(doc: Doc) raises -> Snapshot:
    var clocks = decode_state_vector(doc.encode_state_vector())
    return create_snapshot(doc.store.integrated_delete_set(), clocks^)


def doc_from_snapshot(origin: Doc, snap: Snapshot) raises -> Doc:
    var update = origin.store.encode_from_snapshot(snap.clocks, snap.deletes)
    var restored = Doc(origin.store.client_id, origin.store.root, origin.kind)
    restored.apply_update(update)
    restored.try_gc()
    return restored^


def encode_snapshot(snap: Snapshot) raises -> List[UInt8]:
    var buf = Buf()
    snap.deletes.write(buf)
    var clocks = encode_state_clocks(snap.clocks)
    for index in range(len(clocks)):
        buf.write_byte(Int(clocks[index]))
    return buf.as_list()


def decode_snapshot(data: List[UInt8]) raises -> Snapshot:
    var reader = Reader(data)
    var deletes = DeleteSet.read(reader)
    var count = reader.read_varuint()
    var clocks = List[StateClock]()
    for _ in range(count):
        var client = reader.read_varuint()
        var clock = reader.read_varuint()
        clocks.append(StateClock(client, clock))
    if reader.remaining() != 0:
        raise Error("trailing snapshot bytes")
    return create_snapshot(deletes^, clocks^)


def encode_snapshot_v2(snap: Snapshot) raises -> List[UInt8]:
    var buf = Buf()
    var ds_bytes = snap.deletes.encode_v2()
    for index in range(len(ds_bytes)):
        buf.write_byte(Int(ds_bytes[index]))
    var clocks = encode_state_clocks(snap.clocks)
    for index in range(len(clocks)):
        buf.write_byte(Int(clocks[index]))
    return buf.as_list()


def decode_snapshot_v2(data: List[UInt8]) raises -> Snapshot:
    var reader = Reader(data)
    var deletes = DeleteSet.read_v2(reader)
    var count = reader.read_varuint()
    var clocks = List[StateClock]()
    for _ in range(count):
        var client = reader.read_varuint()
        var clock = reader.read_varuint()
        clocks.append(StateClock(client, clock))
    if reader.remaining() != 0:
        raise Error("trailing snapshot bytes")
    return create_snapshot(deletes^, clocks^)


def _clock_map(entries: List[StateClock]) -> List[StateClock]:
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
    var mapped = List[StateClock]()
    for index in range(len(clients)):
        mapped.append(StateClock(clients[index], clocks[index]))
    return mapped^


def _clocks_match(left: List[StateClock], right: List[StateClock]) -> Bool:
    var left_map = _clock_map(left)
    var right_map = _clock_map(right)
    if len(left_map) != len(right_map):
        return False
    for index in range(len(left_map)):
        var client = left_map[index].client
        var clock = left_map[index].clock
        var found = False
        for have in range(len(right_map)):
            if right_map[have].client == client and right_map[have].clock == clock:
                found = True
                break
        if not found:
            return False
    return True


def equal_snapshots(left: Snapshot, right: Snapshot) -> Bool:
    if not delete_sets_equal(left.deletes, right.deletes):
        return False
    return _clocks_match(left.clocks, right.clocks)


def snapshot_contains_update(snap: Snapshot, update: List[UInt8]) raises -> Bool:
    return _clocks_contain_update(snap.clocks, snap.deletes, update)


def snapshot_text(doc: Doc, snap: Snapshot) raises -> String:
    return doc.store.snapshot_text(snap.clocks, snap.deletes)


def array_snapshot(doc: Doc, snap: Snapshot) raises -> List[AnyValue]:
    return doc.store.array_snapshot(snap.clocks, snap.deletes)


def map_get_snapshot(doc: Doc, key: String, snap: Snapshot) raises -> AnyValue:
    return doc.store.map_get_snapshot(key, snap.clocks, snap.deletes)


def map_get_all_snapshot(doc: Doc, snap: Snapshot) raises -> List[String]:
    return doc.store.map_get_all_snapshot(snap.clocks, snap.deletes)


def type_children(doc: Doc) raises -> List[TypeChild]:
    return doc.store.type_children()


def deleted_structs(doc: Doc, update: List[UInt8]) raises -> List[TypeChild]:
    return doc.store.deleted_structs(update)


def nested_type_children(doc: Doc, parent_client: Int, parent_clock: Int) raises -> List[TypeChild]:
    return doc.store.nested_type_children(parent_client, parent_clock)


def root_is_parent_of(doc: Doc, client: Int, clock: Int) -> Bool:
    return doc.store.root_is_parent_of(client, clock)


def is_parent_of(
    doc: Doc,
    parent_client: Int,
    parent_clock: Int,
    child_client: Int,
    child_clock: Int,
) -> Bool:
    return doc.store.is_parent_of(parent_client, parent_clock, child_client, child_clock)


struct StoredStruct(ImplicitlyCopyable):
    var client: Int
    var clock: Int
    var length: Int
    var deleted: Bool

    def __init__(out self, client: Int, clock: Int, length: Int, deleted: Bool):
        self.client = client
        self.clock = clock
        self.length = length
        self.deleted = deleted


struct Connector(ImplicitlyCopyable):
    var client_id: Int
    var root: String

    def __init__(out self, client_id: Int, root: String):
        self.client_id = client_id
        self.root = root


def struct_at(doc: Doc, client: Int, clock: Int) raises -> StoredStruct:
    var loc = doc.store._find_containing(client, clock)
    if loc.client_index < 0:
        raise Error("missing struct")
    var block = doc.store._get(loc)
    return StoredStruct(block.client, block.clock, block.length, block.deleted)


def root_name(doc: Doc) -> String:
    return doc.store.root


def root_kind(doc: Doc) -> String:
    return doc.kind


def connector(doc: Doc) -> Connector:
    return Connector(doc.store.client_id, doc.store.root)


def _write_varint(mut buf: Buf, value: Int) raises:
    if value > 2147483647 or value < -2147483647:
        raise Error("content any is not implemented")
    var negative = value < 0
    var magnitude = value
    if negative:
        magnitude = -value
    var rest = magnitude // 64
    var first = magnitude & 63
    if negative:
        first |= 64
    if rest > 0:
        first |= 128
    buf.write_byte(first)
    while rest > 0:
        var more = rest // 128
        var byte = rest & 127
        if more > 0:
            byte |= 128
        buf.write_byte(byte)
        rest = more


def _read_varint(mut reader: Reader) raises -> Int:
    var first = reader.read_byte()
    var negative = (first & 64) != 0
    var number = first & 63
    if (first & 128) != 0:
        var shift = 6
        while True:
            if shift > 30:
                raise Error("content any is not implemented")
            var byte = reader.read_byte()
            number |= (byte & 127) << shift
            if byte < 128:
                break
            shift += 7
    if number > 2147483647:
        raise Error("content any is not implemented")
    if negative:
        number = -number
    return number


def _write_root(mut buf: Buf, value: String) raises:
    var raw = value.as_bytes()
    buf.write_varuint(len(raw))
    for index in range(len(raw)):
        buf.write_byte(Int(raw[index]))


def _read_root(mut reader: Reader) raises -> String:
    var count = reader.read_varuint()
    var raw = reader.read_bytes(count)
    return String(from_utf8=raw[:])


def _countable(block: Block) -> Bool:
    if (
        block.kind == 2
        or block.kind == 3
        or block.kind == 4
        or block.kind == 5
        or block.kind == 7
        or block.kind == 8
        or block.kind == 9
    ):
        return True
    return False


def _position_width(block: Block) -> Int:
    if block.deleted or not _countable(block):
        return 0
    return block.length


def _visible_index_length(doc: Doc) -> Int:
    var total = 0
    var client = doc.store.start_client
    var clock = doc.store.start_clock
    var guard = 0
    while client >= 0:
        var loc = doc.store._loc_start(client, clock)
        if loc.client_index < 0:
            break
        var block = doc.store._get(loc)
        total += _position_width(block)
        client = block.right_client
        clock = block.right_clock
        guard += 1
        if guard > 1000000:
            break
    return total


struct RelativePosition(ImplicitlyCopyable):
    var has_item: Bool
    var item_client: Int
    var item_clock: Int
    var has_root: Bool
    var root: String
    var has_type: Bool
    var type_client: Int
    var type_clock: Int
    var assoc: Int

    def __init__(
        out self,
        has_item: Bool,
        item_client: Int,
        item_clock: Int,
        has_root: Bool,
        root: String,
        has_type: Bool,
        type_client: Int,
        type_clock: Int,
        assoc: Int,
    ):
        self.has_item = has_item
        self.item_client = item_client
        self.item_clock = item_clock
        self.has_root = has_root
        self.root = root
        self.has_type = has_type
        self.type_client = type_client
        self.type_clock = type_clock
        self.assoc = assoc


def _root_position(root: String, assoc: Int) -> RelativePosition:
    return RelativePosition(False, -1, 0, True, root, False, -1, 0, assoc)


def _item_position(client: Int, clock: Int, root: String, assoc: Int) -> RelativePosition:
    return RelativePosition(True, client, clock, True, root, False, -1, 0, assoc)


def relative_from_index(doc: Doc, index: Int, assoc: Int) -> RelativePosition:
    var search = index
    if assoc < 0:
        if index == 0:
            return _root_position(doc.store.root, assoc)
        search -= 1
    var client = doc.store.start_client
    var clock = doc.store.start_clock
    var guard = 0
    while client >= 0:
        var loc = doc.store._loc_start(client, clock)
        if loc.client_index < 0:
            break
        var block = doc.store._get(loc)
        var width = _position_width(block)
        if width > 0 and search >= 0 and search < width:
            return _item_position(block.client, block.clock + search, doc.store.root, assoc)
        if width > 0 and search >= width:
            search -= width
        client = block.right_client
        clock = block.right_clock
        guard += 1
        if guard > 1000000:
            break
    return _root_position(doc.store.root, assoc)


def absolute_index(doc: Doc, pos: RelativePosition) raises -> Int:
    if not pos.has_item:
        if pos.assoc >= 0:
            return _visible_index_length(doc)
        return 0
    if doc.store.state(pos.item_client) <= pos.item_clock:
        raise Error("missing position")
    var loc = doc.store._find_containing(pos.item_client, pos.item_clock)
    if loc.client_index < 0:
        raise Error("missing position")
    var block = doc.store._get(loc)
    var index = 0
    if not block.deleted and _countable(block):
        index = pos.item_clock - block.clock
        if pos.assoc < 0:
            index += 1
    var left_client = block.left_client
    var left_clock = block.left_clock
    var guard = 0
    while left_client >= 0:
        var left_loc = doc.store._loc_start(left_client, left_clock)
        if left_loc.client_index < 0:
            break
        var left = doc.store._get(left_loc)
        index += _position_width(left)
        left_client = left.left_client
        left_clock = left.left_clock
        guard += 1
        if guard > 1000000:
            break
    return index


def encode_relative(pos: RelativePosition) raises -> List[UInt8]:
    var buf = Buf()
    if pos.has_item:
        buf.write_varuint(0)
        buf.write_varuint(pos.item_client)
        buf.write_varuint(pos.item_clock)
    else:
        buf.write_byte(1)
        _write_root(buf, pos.root)
    _write_varint(buf, pos.assoc)
    return buf.as_list()


def decode_relative(data: List[UInt8]) raises -> RelativePosition:
    var reader = Reader(data)
    var tag = reader.read_varuint()
    if tag == 0:
        var client = reader.read_varuint()
        var clock = reader.read_varuint()
        var assoc = _read_varint(reader)
        return RelativePosition(True, client, clock, False, String(), False, -1, 0, assoc)
    if tag == 1:
        var root = _read_root(reader)
        var assoc = _read_varint(reader)
        return RelativePosition(False, -1, 0, True, root, False, -1, 0, assoc)
    raise Error("relative position case")


def _append_ascii(mut raw: List[UInt8], text: String):
    var bytes = text.as_bytes()
    for index in range(len(bytes)):
        raw.append(UInt8(Int(bytes[index])))


def _append_json_int(mut raw: List[UInt8], value: Int):
    if value < 0:
        raw.append(UInt8(45))
        _append_json_int(raw, -value)
        return
    if value == 0:
        raw.append(UInt8(48))
        return
    var digits = List[UInt8]()
    var remaining = value
    while remaining > 0:
        digits.append(UInt8(48 + (remaining % 10)))
        remaining = remaining // 10
    var index = len(digits)
    while index > 0:
        index -= 1
        raw.append(digits[index])


def _append_json_string(mut raw: List[UInt8], value: String):
    raw.append(UInt8(34))
    var bytes = value.as_bytes()
    var hexdigits = String("0123456789abcdef")
    var hex_raw = hexdigits.as_bytes()
    for index in range(len(bytes)):
        var byte = Int(bytes[index])
        if byte == 34 or byte == 92:
            raw.append(UInt8(92))
            raw.append(UInt8(byte))
        elif byte == 8:
            _append_ascii(raw, "\\b")
        elif byte == 12:
            _append_ascii(raw, "\\f")
        elif byte == 10:
            _append_ascii(raw, "\\n")
        elif byte == 13:
            _append_ascii(raw, "\\r")
        elif byte == 9:
            _append_ascii(raw, "\\t")
        elif byte < 32:
            raw.append(UInt8(92))
            raw.append(UInt8(117))
            raw.append(UInt8(48))
            raw.append(UInt8(48))
            raw.append(UInt8(Int(hex_raw[byte // 16])))
            raw.append(UInt8(Int(hex_raw[byte % 16])))
        else:
            raw.append(UInt8(byte))
    raw.append(UInt8(34))


def _append_json_id(mut raw: List[UInt8], client: Int, clock: Int):
    _append_ascii(raw, "{\"client\":")
    _append_json_int(raw, client)
    _append_ascii(raw, ",\"clock\":")
    _append_json_int(raw, clock)
    raw.append(UInt8(125))


def relative_to_json(pos: RelativePosition) raises -> String:
    var raw = List[UInt8]()
    raw.append(UInt8(123))
    var wrote = False
    if pos.has_type:
        _append_ascii(raw, "\"type\":")
        _append_json_id(raw, pos.type_client, pos.type_clock)
        wrote = True
    if pos.has_root:
        if wrote:
            raw.append(UInt8(44))
        _append_ascii(raw, "\"tname\":")
        _append_json_string(raw, pos.root)
        wrote = True
    if pos.has_item:
        if wrote:
            raw.append(UInt8(44))
        _append_ascii(raw, "\"item\":")
        _append_json_id(raw, pos.item_client, pos.item_clock)
        wrote = True
    if wrote:
        raw.append(UInt8(44))
    _append_ascii(raw, "\"assoc\":")
    _append_json_int(raw, pos.assoc)
    raw.append(UInt8(125))
    return String(from_utf8=raw[:])


def _json_hex(value: Int) raises -> Int:
    if value >= 48 and value <= 57:
        return value - 48
    if value >= 97 and value <= 102:
        return value - 87
    if value >= 65 and value <= 70:
        return value - 55
    raise Error("relative json")


def _append_utf8(mut raw: List[UInt8], code: Int) raises:
    if code < 0 or code > 1114111 or (code >= 55296 and code <= 57343):
        raise Error("relative json")
    if code < 128:
        raw.append(UInt8(code))
        return
    if code < 2048:
        raw.append(UInt8(192 | (code >> 6)))
        raw.append(UInt8(128 | (code & 63)))
        return
    if code < 65536:
        raw.append(UInt8(224 | (code >> 12)))
        raw.append(UInt8(128 | ((code >> 6) & 63)))
        raw.append(UInt8(128 | (code & 63)))
        return
    raw.append(UInt8(240 | (code >> 18)))
    raw.append(UInt8(128 | ((code >> 12) & 63)))
    raw.append(UInt8(128 | ((code >> 6) & 63)))
    raw.append(UInt8(128 | (code & 63)))


struct _JsonIn:
    var data: List[UInt8]
    var at: Int

    def __init__(out self, text: String):
        self.data = List[UInt8]()
        self.at = 0
        var raw = text.as_bytes()
        for index in range(len(raw)):
            self.data.append(UInt8(Int(raw[index])))

    def _end(self) -> Bool:
        return self.at >= len(self.data)

    def _peek(self) raises -> Int:
        if self._end():
            raise Error("relative json")
        return Int(self.data[self.at])

    def _byte(mut self) raises -> Int:
        var value = self._peek()
        self.at += 1
        return value

    def _skip(mut self):
        while self.at < len(self.data):
            var value = Int(self.data[self.at])
            if value != 32 and value != 9 and value != 10 and value != 13:
                return
            self.at += 1

    def _expect(mut self, value: Int) raises:
        if self._byte() != value:
            raise Error("relative json")

    def _string(mut self) raises -> String:
        self._expect(34)
        var raw = List[UInt8]()
        while True:
            var value = self._byte()
            if value == 34:
                break
            if value == 92:
                var esc = self._byte()
                if esc == 34 or esc == 92 or esc == 47:
                    raw.append(UInt8(esc))
                elif esc == 98:
                    raw.append(UInt8(8))
                elif esc == 102:
                    raw.append(UInt8(12))
                elif esc == 110:
                    raw.append(UInt8(10))
                elif esc == 114:
                    raw.append(UInt8(13))
                elif esc == 116:
                    raw.append(UInt8(9))
                elif esc == 117:
                    var code = 0
                    for _ in range(4):
                        code = code * 16 + _json_hex(self._byte())
                    _append_utf8(raw, code)
                else:
                    raise Error("relative json")
            elif value < 32:
                raise Error("relative json")
            else:
                raw.append(UInt8(value))
        return String(from_utf8=raw[:])

    def _int(mut self) raises -> Int:
        var sign = 1
        var value = self._byte()
        if value == 45:
            sign = -1
            value = self._byte()
        if value < 48 or value > 57:
            raise Error("relative json")
        var number = value - 48
        while not self._end():
            var nxt = Int(self.data[self.at])
            if nxt < 48 or nxt > 57:
                break
            self.at += 1
            number = number * 10 + (nxt - 48)
        return number * sign

    def _id(mut self) raises -> RelativePosition:
        self._skip()
        self._expect(123)
        var has_client = False
        var has_clock = False
        var client = 0
        var clock = 0
        self._skip()
        if self._peek() == 125:
            raise Error("relative json")
        while True:
            var key = self._string()
            self._skip()
            self._expect(58)
            self._skip()
            var number = self._int()
            if key == "client":
                if has_client:
                    raise Error("relative json")
                has_client = True
                client = number
            elif key == "clock":
                if has_clock:
                    raise Error("relative json")
                has_clock = True
                clock = number
            else:
                raise Error("relative json")
            self._skip()
            var sep = self._byte()
            if sep == 125:
                break
            if sep != 44:
                raise Error("relative json")
            self._skip()
        if not has_client or not has_clock:
            raise Error("relative json")
        return RelativePosition(True, client, clock, False, String(), False, -1, 0, 0)

    def read_position(mut self) raises -> RelativePosition:
        self._skip()
        self._expect(123)
        var has_item = False
        var item_client = -1
        var item_clock = 0
        var has_root = False
        var root = String()
        var has_type = False
        var type_client = -1
        var type_clock = 0
        var assoc = 0
        var seen_assoc = False
        self._skip()
        if self._peek() != 125:
            while True:
                var key = self._string()
                self._skip()
                self._expect(58)
                self._skip()
                if key == "type":
                    if has_type:
                        raise Error("relative json")
                    var type_id = self._id()
                    has_type = True
                    type_client = type_id.item_client
                    type_clock = type_id.item_clock
                elif key == "tname":
                    if has_root:
                        raise Error("relative json")
                    root = self._string()
                    has_root = True
                elif key == "item":
                    if has_item:
                        raise Error("relative json")
                    var item_id = self._id()
                    has_item = True
                    item_client = item_id.item_client
                    item_clock = item_id.item_clock
                elif key == "assoc":
                    if seen_assoc:
                        raise Error("relative json")
                    assoc = self._int()
                    seen_assoc = True
                else:
                    raise Error("relative json")
                self._skip()
                var sep = self._byte()
                if sep == 125:
                    break
                if sep != 44:
                    raise Error("relative json")
                self._skip()
        else:
            var end = self._byte()
            if end != 125:
                raise Error("relative json")
        self._skip()
        if not self._end():
            raise Error("relative json")
        return RelativePosition(
            has_item,
            item_client,
            item_clock,
            has_root,
            root,
            has_type,
            type_client,
            type_clock,
            assoc,
        )


def relative_from_json(text: String) raises -> RelativePosition:
    var scan = _JsonIn(text)
    return scan.read_position()


def _ids_match(
    has_left: Bool,
    left_client: Int,
    left_clock: Int,
    has_right: Bool,
    right_client: Int,
    right_clock: Int,
) -> Bool:
    if has_left != has_right:
        return False
    if not has_left:
        return True
    return left_client == right_client and left_clock == right_clock


def relative_equal(left: RelativePosition, right: RelativePosition) -> Bool:
    if left.has_root != right.has_root:
        return False
    if left.has_root and left.root != right.root:
        return False
    if not _ids_match(
        left.has_item,
        left.item_client,
        left.item_clock,
        right.has_item,
        right.item_client,
        right.item_clock,
    ):
        return False
    if not _ids_match(
        left.has_type,
        left.type_client,
        left.type_clock,
        right.has_type,
        right.type_client,
        right.type_clock,
    ):
        return False
    return left.assoc == right.assoc


def _json_int(value: Int) raises -> String:
    var raw = List[UInt8]()
    _append_json_int(raw, value)
    return String(from_utf8=raw[:])


def _json_string(value: String) raises -> String:
    var raw = List[UInt8]()
    _append_json_string(raw, value)
    return String(from_utf8=raw[:])


def _starts_with(text: String, prefix: String) -> Bool:
    var raw = text.as_bytes()
    var pre = prefix.as_bytes()
    if len(raw) < len(pre):
        return False
    for index in range(len(pre)):
        if Int(raw[index]) != Int(pre[index]):
            return False
    return True


def _is_plain_retain(op: String) -> Bool:
    if not _starts_with(op, "{\"retain\":"):
        return False
    var raw = op.as_bytes()
    for index in range(len(raw)):
        if Int(raw[index]) == 44:
            return False
    return True


def _join_ops(ops: List[String]) -> String:
    var out = String("[")
    for index in range(len(ops)):
        if index > 0:
            out += ","
        out += ops[index]
    out += "]"
    return out^


def _event_kind(block: Block) -> Int:
    if block.kind == 1 and block.type_ref >= 0:
        return block.type_ref
    return block.kind


def _slice_utf16(text: String, offset: Int, count: Int) raises -> String:
    if count <= 0:
        return String()
    var rest = text
    if offset > 0:
        var parts = split_utf16(text, offset)
        rest = parts.right
    if utf16_length(rest) == count:
        return rest^
    var tail = split_utf16(rest, count)
    return tail.left


def _json_any(value: AnyValue) raises -> String:
    if value.tag == 126:
        return "null"
    if value.tag == 121:
        return "false"
    if value.tag == 120:
        return "true"
    if value.tag == 125:
        return _json_int(value.number)
    if value.tag == 119:
        return _json_string(value.text)
    if value.tag == 117:
        var array_text = String("[")
        for index in range(value.number):
            if index > 0:
                array_text += ","
            array_text += _json_any(any_child(value, index))
        array_text += "]"
        return array_text^
    if value.tag == 118:
        var object_text = String("{")
        for index in range(value.number):
            if index > 0:
                object_text += ","
            object_text += _json_string(any_key(value, index))
            object_text += ":"
            object_text += _json_any(any_child(value, index))
        object_text += "}"
        return object_text^
    return "null"


def _json_doc_any(value: AnyValue) raises -> String:
    if value.tag == 127 or value.tag == 126:
        return "null"
    if value.tag == 121:
        return "false"
    if value.tag == 120:
        return "true"
    if value.tag == 125:
        return _json_int(value.number)
    if value.tag == 119:
        return _json_string(value.text)
    if value.tag == 117:
        var array_text = String("[")
        for index in range(value.number):
            if index > 0:
                array_text += ","
            array_text += _json_doc_any(any_child(value, index))
        array_text += "]"
        return array_text^
    if value.tag == 118:
        var object_text = String("{")
        for index in range(value.number):
            if index > 0:
                object_text += ","
            object_text += _json_string(any_key(value, index))
            object_text += ":"
            object_text += _json_doc_any(any_child(value, index))
        object_text += "}"
        return object_text^
    raise Error("content any is not implemented")


def _json_bytes(payload: String) raises -> String:
    var raw = payload_bytes(payload)
    var out = String("{")
    for index in range(len(raw)):
        if index > 0:
            out += ","
        out += "\""
        out += _json_int(index)
        out += "\":"
        out += _json_int(Int(raw[index]))
    out += "}"
    return out^


def _json_value(block: Block, offset: Int) raises -> String:
    if block.kind == 8:
        return _json_doc_any(any_at(block.payload, offset))
    if block.kind == 3:
        return _json_bytes(block.payload)
    if block.kind == 7:
        raise Error("nested type")
    if block.kind == 2:
        raise Error("json content")
    if block.kind == 9:
        raise Error("subdoc")
    raise Error("content any is not implemented")


def _json_array(doc: Doc) raises -> String:
    var out = String("[")
    var wrote = False
    var client = doc.store.start_client
    var clock = doc.store.start_clock
    var guard = 0
    while client >= 0:
        var loc = doc.store._loc_start(client, clock)
        if loc.client_index < 0:
            break
        var block = doc.store._get(loc)
        var width = 0
        if not block.deleted:
            if block.kind == 8 or block.kind == 2:
                width = block.length
            elif block.kind == 3 or block.kind == 7 or block.kind == 9:
                width = 1
            elif block.kind != 0 and block.kind != 1 and block.kind != 6 and block.kind != 10:
                raise Error("content any is not implemented")
        for offset in range(width):
            if wrote:
                out += ","
            out += _json_value(block, offset)
            wrote = True
        client = block.right_client
        clock = block.right_clock
        guard += 1
        if guard > 1000000:
            raise Error("type children did not settle")
    out += "]"
    return out^


def _json_map(doc: Doc) raises -> String:
    var keys = doc.store._root_map_keys()
    var out = String("{")
    var wrote = False
    for index in range(len(keys)):
        var key = keys[index]
        var loc = doc.store._map_rightmost(doc.store.root, key)
        if loc.client_index < 0:
            continue
        var block = doc.store._get(loc)
        if block.deleted:
            continue
        if wrote:
            out += ","
        out += _json_string(key)
        out += ":"
        if block.kind == 8:
            out += _json_doc_any(any_at(block.payload, block.length - 1))
        elif block.kind == 3:
            out += _json_bytes(block.payload)
        elif block.kind == 7:
            raise Error("nested type")
        elif block.kind == 9:
            raise Error("subdoc")
        else:
            raise Error("missing key")
        wrote = True
    out += "}"
    return out^


def _log_line(client: Int, clock: Int, length: Int, deleted: Bool) raises -> String:
    var flag = "0"
    if deleted:
        flag = "1"
    return _json_int(client) + " " + _json_int(clock) + " " + _json_int(length) + " " + flag


def _append_log_content(mut out: String, block: Block) raises:
    if block.deleted or block.has_parent_sub or not _countable(block):
        return
    if block.kind == 4:
        out += "\n"
        out += block.text
        return
    if block.kind == 8:
        for index in range(block.length):
            out += "\n"
            out += _json_any(any_at(block.payload, index))
        return
    if block.kind == 2:
        for index in range(block.length):
            out += "\n"
            out += json_string_at(block.payload, index)
        return
    if block.kind == 3:
        out += "\n"
        out += block.payload
        return
    if block.kind == 5 or block.kind == 9 or block.kind == 7:
        out += "\n"
        out += block.text
        return


def log_type(doc: Doc) raises -> String:
    var out = String("children")
    var client = doc.store.start_client
    var clock = doc.store.start_clock
    var guard = 0
    while client >= 0:
        var loc = doc.store._loc_start(client, clock)
        if loc.client_index < 0:
            break
        var block = doc.store._get(loc)
        if not block.has_parent_sub:
            out += "\n"
            out += _log_line(block.client, block.clock, block.length, block.deleted)
        client = block.right_client
        clock = block.right_clock
        guard += 1
        if guard > 1000000:
            raise Error("type children did not settle")
    out += "\ncontent"
    client = doc.store.start_client
    clock = doc.store.start_clock
    guard = 0
    while client >= 0:
        var loc = doc.store._loc_start(client, clock)
        if loc.client_index < 0:
            break
        var block = doc.store._get(loc)
        _append_log_content(out, block)
        client = block.right_client
        clock = block.right_clock
        guard += 1
        if guard > 1000000:
            raise Error("type children did not settle")
    return out^


struct _AttrMap:
    var keys: List[String]
    var values: List[String]

    def __init__(out self):
        self.keys = List[String]()
        self.values = List[String]()

    def find(self, key: String) -> Int:
        for index in range(len(self.keys)):
            if self.keys[index] == key:
                return index
        return -1

    def has(self, key: String) -> Bool:
        return self.find(key) >= 0

    def get(self, key: String) -> String:
        var index = self.find(key)
        if index < 0:
            return "null"
        return self.values[index]

    def set(mut self, key: String, value: String):
        var index = self.find(key)
        if index < 0:
            self.keys.append(key)
            self.values.append(value)
        else:
            self.values[index] = value

    def remove(mut self, key: String):
        var index = self.find(key)
        if index < 0:
            return
        var kept_keys = List[String]()
        var kept_values = List[String]()
        for at in range(len(self.keys)):
            if at != index:
                kept_keys.append(self.keys[at])
                kept_values.append(self.values[at])
        self.keys = kept_keys^
        self.values = kept_values^

    def is_empty(self) -> Bool:
        return len(self.keys) == 0

    def has_live(self) -> Bool:
        for index in range(len(self.values)):
            if self.values[index] != "null":
                return True
        return False

    def json(self) raises -> String:
        var out = String("{")
        for index in range(len(self.keys)):
            if index > 0:
                out += ","
            out += _json_string(self.keys[index])
            out += ":"
            out += self.values[index]
        out += "}"
        return out^

    def json_live(self) raises -> String:
        var out = String("{")
        var wrote = False
        for index in range(len(self.keys)):
            if self.values[index] == "null":
                continue
            if wrote:
                out += ","
            wrote = True
            out += _json_string(self.keys[index])
            out += ":"
            out += self.values[index]
        out += "}"
        return out^


struct _TextDelta:
    var ops: List[String]
    var action: Int
    var delete_len: Int
    var retain_len: Int
    var insert_text: String
    var insert_embed: String
    var insert_is_embed: Bool
    var current: _AttrMap
    var old: _AttrMap
    var pending: _AttrMap

    def __init__(out self):
        self.ops = List[String]()
        self.action = 0
        self.delete_len = 0
        self.retain_len = 0
        self.insert_text = String()
        self.insert_embed = String()
        self.insert_is_embed = False
        self.current = _AttrMap()
        self.old = _AttrMap()
        self.pending = _AttrMap()

    def add_op(mut self) raises:
        if self.action == 0:
            return
        var wrote = False
        var op = String()
        if self.action == 1:
            if self.delete_len > 0:
                op = "{\"delete\":" + _json_int(self.delete_len) + "}"
                wrote = True
            self.delete_len = 0
        elif self.action == 2:
            var has_body = self.insert_is_embed or len(self.insert_text.as_bytes()) > 0
            if has_body:
                op = "{\"insert\":"
                if self.insert_is_embed:
                    op += self.insert_embed
                else:
                    op += _json_string(self.insert_text)
                if self.current.has_live():
                    op += ",\"attributes\":"
                    op += self.current.json_live()
                op += "}"
                wrote = True
            self.insert_text = String()
            self.insert_embed = String()
            self.insert_is_embed = False
        elif self.action == 3:
            if self.retain_len > 0:
                op = "{\"retain\":" + _json_int(self.retain_len)
                if not self.pending.is_empty():
                    op += ",\"attributes\":"
                    op += self.pending.json()
                op += "}"
                wrote = True
            self.retain_len = 0
        if wrote:
            self.ops.append(op)
        self.action = 0

    def observe_string(
        mut self,
        added: Bool,
        deleted_now: Bool,
        deleted: Bool,
        text: String,
        length: Int,
    ) raises:
        if added:
            if not deleted_now:
                if self.action != 2 or self.insert_is_embed:
                    self.add_op()
                    self.action = 2
                    self.insert_is_embed = False
                self.insert_text += text
        elif deleted_now:
            if self.action != 1:
                self.add_op()
                self.action = 1
            self.delete_len += length
        elif not deleted:
            if self.action != 3:
                self.add_op()
                self.action = 3
            self.retain_len += length

    def observe_embed(mut self, added: Bool, deleted_now: Bool, deleted: Bool, raw: String) raises:
        if added:
            if not deleted_now:
                self.add_op()
                self.action = 2
                self.insert_is_embed = True
                self.insert_embed = raw
                self.insert_text = String()
                self.add_op()
        elif deleted_now:
            if self.action != 1:
                self.add_op()
                self.action = 1
            self.delete_len += 1
        elif not deleted:
            if self.action != 3:
                self.add_op()
                self.action = 3
            self.retain_len += 1

    def observe_format(
        mut self,
        added: Bool,
        deleted_now: Bool,
        deleted: Bool,
        key: String,
        value: String,
    ) raises:
        var skip_current = False
        if added:
            if not deleted_now:
                var current_value = self.current.get(key)
                if current_value != value:
                    if self.action == 3:
                        self.add_op()
                    if value == self.old.get(key):
                        self.pending.remove(key)
                    else:
                        self.pending.set(key, value)
                elif value != "null":
                    skip_current = True
        elif deleted_now:
            self.old.set(key, value)
            var current_value = self.current.get(key)
            if current_value != value:
                if self.action == 3:
                    self.add_op()
                self.pending.set(key, current_value)
        elif not deleted:
            self.old.set(key, value)
            if self.pending.has(key):
                var pending_value = self.pending.get(key)
                if pending_value != value:
                    if self.action == 3:
                        self.add_op()
                    if value == "null":
                        self.pending.remove(key)
                    else:
                        self.pending.set(key, value)
                elif pending_value != "null":
                    skip_current = True
        if not deleted and not skip_current:
            if self.action == 2:
                self.add_op()
            if value == "null":
                self.current.remove(key)
            else:
                self.current.set(key, value)

    def finish(mut self) raises -> String:
        self.add_op()
        while len(self.ops) > 0:
            var last = self.ops[len(self.ops) - 1]
            if not _is_plain_retain(last):
                break
            _ = self.ops.pop()
        return _join_ops(self.ops)


struct _ArrayDelta:
    var ops: List[String]
    var mode: Int
    var delete_len: Int
    var retain_len: Int
    var insert_parts: List[String]

    def __init__(out self):
        self.ops = List[String]()
        self.mode = 0
        self.delete_len = 0
        self.retain_len = 0
        self.insert_parts = List[String]()

    def flush(mut self) raises:
        if self.mode == 1 and self.delete_len > 0:
            self.ops.append("{\"delete\":" + _json_int(self.delete_len) + "}")
        elif self.mode == 2 and len(self.insert_parts) > 0:
            var body = String("[")
            for index in range(len(self.insert_parts)):
                if index > 0:
                    body += ","
                body += self.insert_parts[index]
            body += "]"
            self.ops.append("{\"insert\":" + body + "}")
        elif self.mode == 3 and self.retain_len > 0:
            self.ops.append("{\"retain\":" + _json_int(self.retain_len) + "}")
        self.mode = 0
        self.delete_len = 0
        self.retain_len = 0
        self.insert_parts = List[String]()

    def add_delete(mut self, length: Int) raises:
        if length <= 0:
            return
        if self.mode != 1:
            self.flush()
            self.mode = 1
        self.delete_len += length

    def add_retain(mut self, length: Int) raises:
        if length <= 0:
            return
        if self.mode != 3:
            self.flush()
            self.mode = 3
        self.retain_len += length

    def add_insert(mut self, part: String) raises:
        if self.mode != 2:
            self.flush()
            self.mode = 2
        self.insert_parts.append(part)

    def finish(mut self) raises -> String:
        if self.mode == 3:
            self.mode = 0
            self.retain_len = 0
        else:
            self.flush()
        return _join_ops(self.ops)


def _observe_text_span(
    mut delta: _TextDelta,
    doc: Doc,
    block: Block,
    kind: Int,
    clock: Int,
    length: Int,
    added: Bool,
    offset: Int,
) raises:
    if length <= 0:
        return
    var deleted_now = False
    if block.deleted:
        deleted_now = not doc._was_deleted(block.client, clock)
    if kind == 4:
        var text = String()
        if not block.deleted:
            text = _slice_utf16(block.text, offset, length)
        delta.observe_string(added, deleted_now, block.deleted, text, length)
    elif kind == 5:
        delta.observe_embed(added, deleted_now, block.deleted, block.text)
    elif kind == 7 or kind == 9:
        delta.observe_embed(added, deleted_now, block.deleted, "null")
    elif kind == 6:
        delta.observe_format(added, deleted_now, block.deleted, block.payload, block.text)


def _observe_text_block(mut delta: _TextDelta, doc: Doc, block: Block) raises:
    var kind = _event_kind(block)
    var before = doc._before_clock(block.client)
    var start = block.clock
    var end = start + block.length
    if start < before and before < end:
        _observe_text_span(delta, doc, block, kind, start, before - start, False, 0)
        _observe_text_span(delta, doc, block, kind, before, end - before, True, before - start)
    else:
        var added = start >= before
        _observe_text_span(delta, doc, block, kind, start, block.length, added, 0)


def _make_text_event(doc: Doc) raises -> String:
    var delta = _TextDelta()
    var client = doc.store.start_client
    var clock = doc.store.start_clock
    var guard = 0
    while client >= 0:
        var loc = doc.store._loc_start(client, clock)
        if loc.client_index < 0:
            break
        var block = doc.store._get(loc)
        var next_client = block.right_client
        var next_clock = block.right_clock
        _observe_text_block(delta, doc, block)
        client = next_client
        clock = next_clock
        guard += 1
        if guard > 1000000:
            raise Error("event walk")
    return delta.finish()


def _append_array_values(
    mut delta: _ArrayDelta,
    block: Block,
    kind: Int,
    offset: Int,
    length: Int,
) raises:
    if kind == 8:
        for index in range(length):
            delta.add_insert(_json_any(any_at(block.payload, offset + index)))
        return
    if kind == 2:
        for index in range(length):
            delta.add_insert(_json_string(json_string_at(block.payload, offset + index)))
        return
    for _ in range(length):
        delta.add_insert("null")


def _observe_array_span(
    mut delta: _ArrayDelta,
    doc: Doc,
    block: Block,
    kind: Int,
    clock: Int,
    length: Int,
    added: Bool,
    offset: Int,
) raises:
    if length <= 0:
        return
    var deleted_now = False
    if block.deleted:
        deleted_now = not doc._was_deleted(block.client, clock)
    if block.deleted:
        if deleted_now and not added:
            delta.add_delete(length)
        return
    if added:
        _append_array_values(delta, block, kind, offset, length)
    else:
        delta.add_retain(length)


def _observe_array_block(mut delta: _ArrayDelta, doc: Doc, block: Block) raises:
    var kind = _event_kind(block)
    var before = doc._before_clock(block.client)
    var start = block.clock
    var end = start + block.length
    if start < before and before < end:
        _observe_array_span(delta, doc, block, kind, start, before - start, False, 0)
        _observe_array_span(delta, doc, block, kind, before, end - before, True, before - start)
    else:
        var added = start >= before
        _observe_array_span(delta, doc, block, kind, start, block.length, added, 0)


def _make_array_event(doc: Doc) raises -> String:
    var delta = _ArrayDelta()
    var client = doc.store.start_client
    var clock = doc.store.start_clock
    var guard = 0
    while client >= 0:
        var loc = doc.store._loc_start(client, clock)
        if loc.client_index < 0:
            break
        var block = doc.store._get(loc)
        var next_client = block.right_client
        var next_clock = block.right_clock
        _observe_array_block(delta, doc, block)
        client = next_client
        clock = next_clock
        guard += 1
        if guard > 1000000:
            raise Error("event walk")
    return delta.finish()


def _last_json(block: Block) raises -> String:
    var kind = _event_kind(block)
    if kind == 8 and block.length > 0:
        return _json_any(any_at(block.payload, block.length - 1))
    return "null"


def _item_added(doc: Doc, block: Block) -> Bool:
    return block.clock >= doc._before_clock(block.client)


def _item_deleted_now(doc: Doc, block: Block) raises -> Bool:
    if not block.deleted:
        return False
    return not doc._was_deleted(block.client, block.clock)


def _remember_key(mut keys: List[String], mut clocks: List[Int], key: String, clock: Int):
    for index in range(len(keys)):
        if keys[index] == key:
            if clock < clocks[index]:
                clocks[index] = clock
            return
    keys.append(key)
    clocks.append(clock)


def _sort_keys(mut keys: List[String], mut clocks: List[Int]):
    var count = len(keys)
    for left in range(count):
        for right in range(left + 1, count):
            if clocks[right] < clocks[left]:
                var swap_clock = clocks[left]
                clocks[left] = clocks[right]
                clocks[right] = swap_clock
                var swap_key = keys[left]
                keys[left] = keys[right]
                keys[right] = swap_key


def _map_change(
    doc: Doc,
    key: String,
    parent: String,
    parent_client: Int,
    parent_clock: Int,
) raises -> String:
    var loc = doc.store._map_rightmost(parent, key, parent_client, parent_clock)
    if loc.client_index < 0:
        return String()
    var item = doc.store._get(loc)
    var added = _item_added(doc, item)
    var deleted_now = _item_deleted_now(doc, item)
    var name = _json_string(key)
    if added:
        var prev_client = item.left_client
        var prev_clock = item.left_clock
        var guard = 0
        while prev_client >= 0:
            var left_loc = doc.store._must_start(prev_client, prev_clock)
            var left_block = doc.store._get(left_loc)
            if not _item_added(doc, left_block):
                break
            prev_client = left_block.left_client
            prev_clock = left_block.left_clock
            guard += 1
            if guard > 1000000:
                raise Error("event walk")
        if deleted_now:
            if prev_client < 0:
                return String()
            var deleted_prev = doc.store._get(doc.store._must_start(prev_client, prev_clock))
            if not _item_deleted_now(doc, deleted_prev):
                return String()
            return name + ":{\"action\":\"delete\",\"oldValue\":" + _last_json(deleted_prev) + "}"
        if prev_client >= 0:
            var updated_prev = doc.store._get(doc.store._must_start(prev_client, prev_clock))
            if _item_deleted_now(doc, updated_prev):
                return name + ":{\"action\":\"update\",\"oldValue\":" + _last_json(updated_prev) + "}"
        return name + ":{\"action\":\"add\"}"
    if deleted_now:
        return name + ":{\"action\":\"delete\",\"oldValue\":" + _last_json(item) + "}"
    return String()


def _make_map_event(doc: Doc) raises -> String:
    var keys = List[String]()
    var clocks = List[Int]()
    for client_index in range(len(doc.store.client_ids)):
        var client = doc.store.client_ids[client_index]
        for block_index in range(len(doc.store.blocks[client_index])):
            var block = doc.store.blocks[client_index][block_index]
            if not block.has_parent_sub:
                continue
            if block.parent_client >= 0 or block.parent != doc.store.root:
                continue
            var added = block.clock >= doc._before_clock(client)
            var deleted_now = False
            if block.deleted:
                deleted_now = not doc._was_deleted(client, block.clock)
            if added or deleted_now:
                _remember_key(keys, clocks, block.parent_sub, block.clock)
    _sort_keys(keys, clocks)
    var parts = List[String]()
    for index in range(len(keys)):
        var piece = _map_change(doc, keys[index], doc.store.root, -1, 0)
        if len(piece.as_bytes()) > 0:
            parts.append(piece)
    var out = String("{")
    for index in range(len(parts)):
        if index > 0:
            out += ","
        out += parts[index]
    out += "}"
    return out^

struct _XmlHit(ImplicitlyCopyable):
    var ok: Bool
    var is_root: Bool
    var parent_client: Int
    var parent_clock: Int
    var is_child: Bool

    def __init__(out self):
        self.ok = False
        self.is_root = False
        self.parent_client = -1
        self.parent_clock = 0
        self.is_child = False


def _xml_parent_ref(doc: Doc, block: Block) -> Int:
    if block.parent_client < 0:
        return -1
    var loc = doc.store._loc_start(block.parent_client, block.parent_clock)
    if loc.client_index < 0:
        return -1
    var parent = doc.store._get(loc)
    if parent.kind != 7:
        return -1
    return parent.type_ref


def _xml_hit(doc: Doc, block: Block) raises -> _XmlHit:
    var hit = _XmlHit()
    var changed = _item_added(doc, block) or _item_deleted_now(doc, block)
    if not changed:
        return hit^
    if block.has_parent_sub:
        var attr_ref = _xml_parent_ref(doc, block)
        if attr_ref == 3 or attr_ref == 5:
            hit.ok = True
            hit.parent_client = block.parent_client
            hit.parent_clock = block.parent_clock
            hit.is_child = False
        return hit^
    if _event_kind(block) != 7:
        return hit^
    if block.parent_client < 0:
        if block.parent == doc.store.root:
            hit.ok = True
            hit.is_root = True
            hit.is_child = True
        return hit^
    var child_ref = _xml_parent_ref(doc, block)
    if child_ref == 3 or child_ref == 4:
        hit.ok = True
        hit.parent_client = block.parent_client
        hit.parent_clock = block.parent_clock
        hit.is_child = True
    return hit^


def _same_xml_target(
    is_root: Bool,
    parent_client: Int,
    parent_clock: Int,
    hit: _XmlHit,
) -> Bool:
    if not hit.ok:
        return False
    if is_root:
        return hit.is_root
    return not hit.is_root and hit.parent_client == parent_client and hit.parent_clock == parent_clock


def _xml_child_text(doc: Doc, block: Block) -> String:
    if block.kind == 7 and block.type_ref == 3:
        return "<" + block.text + "></" + block.text + ">"
    if block.kind == 7 and block.type_ref == 6:
        var head = doc.store._type_head(block.client, block.clock)
        if head.client_index < 0:
            return String()
        var head_block = doc.store._get(head)
        return doc.store._string_from(head_block.client, head_block.clock)
    if block.kind == 7 and block.type_ref == 5:
        return block.text
    return String()


def _observe_xml_child(mut delta: _ArrayDelta, doc: Doc, block: Block) raises:
    var added = _item_added(doc, block)
    var deleted_now = _item_deleted_now(doc, block)
    if block.deleted:
        if deleted_now and not added:
            delta.add_delete(block.length)
        return
    if added:
        delta.add_insert(_json_string(_xml_child_text(doc, block)))
        return
    delta.add_retain(block.length)


def _xml_child_delta(
    doc: Doc,
    is_root: Bool,
    parent_client: Int,
    parent_clock: Int,
) raises -> String:
    var delta = _ArrayDelta()
    var client: Int
    var clock: Int
    if is_root:
        client = doc.store.start_client
        clock = doc.store.start_clock
    else:
        var head = doc.store._type_head(parent_client, parent_clock)
        if head.client_index < 0:
            return delta.finish()
        var head_block = doc.store._get(head)
        client = head_block.client
        clock = head_block.clock
    var guard = 0
    while client >= 0:
        var loc = doc.store._loc_start(client, clock)
        if loc.client_index < 0:
            break
        var block = doc.store._get(loc)
        var next_client = block.right_client
        var next_clock = block.right_clock
        if not block.has_parent_sub:
            _observe_xml_child(delta, doc, block)
        client = next_client
        clock = next_clock
        guard += 1
        if guard > 1000000:
            raise Error("event walk")
    return delta.finish()


def _make_xml_event(doc: Doc) raises -> String:
    var found = False
    var best_clock = -1
    var is_root = False
    var parent_client = -1
    var parent_clock = 0
    for client_index in range(len(doc.store.client_ids)):
        for block_index in range(len(doc.store.blocks[client_index])):
            var block = doc.store.blocks[client_index][block_index]
            var hit = _xml_hit(doc, block)
            if not hit.ok:
                continue
            if not found or block.clock >= best_clock:
                found = True
                best_clock = block.clock
                is_root = hit.is_root
                parent_client = hit.parent_client
                parent_clock = hit.parent_clock
    if not found:
        return String()
    var child_list = False
    var keys = List[String]()
    var clocks = List[Int]()
    for client_index in range(len(doc.store.client_ids)):
        for block_index in range(len(doc.store.blocks[client_index])):
            var block = doc.store.blocks[client_index][block_index]
            var hit = _xml_hit(doc, block)
            if not _same_xml_target(is_root, parent_client, parent_clock, hit):
                continue
            if hit.is_child:
                child_list = True
            else:
                _remember_key(keys, clocks, block.parent_sub, block.clock)
    _sort_keys(keys, clocks)
    var attrs = String("[")
    for index in range(len(keys)):
        if index > 0:
            attrs += ","
        attrs += _json_string(keys[index])
    attrs += "]"
    var parts = List[String]()
    for index in range(len(keys)):
        var piece = _map_change(doc, keys[index], String(), parent_client, parent_clock)
        if len(piece.as_bytes()) > 0:
            parts.append(piece)
    var key_obj = String("{")
    for index in range(len(parts)):
        if index > 0:
            key_obj += ","
        key_obj += parts[index]
    key_obj += "}"
    var delta = String("[]")
    if child_list:
        delta = _xml_child_delta(doc, is_root, parent_client, parent_clock)
    var flag = String("false")
    if child_list:
        flag = String("true")
    var out = String("{\"childListChanged\":")
    out += flag
    out += ",\"attributesChanged\":"
    out += attrs
    out += ",\"delta\":"
    out += delta
    out += ",\"keys\":"
    out += key_obj
    out += "}"
    return out^


struct _DeltaOut:
    var ops: List[String]
    var buf: String
    var attrs: _AttrMap

    def __init__(out self):
        self.ops = List[String]()
        self.buf = String()
        self.attrs = _AttrMap()

    def flush(mut self) raises:
        if len(self.buf.as_bytes()) == 0:
            return
        var op = String("{\"insert\":")
        op += _json_string(self.buf)
        if self.attrs.has_live():
            op += ",\"attributes\":"
            op += self.attrs.json_live()
        op += "}"
        self.ops.append(op)
        self.buf = String()

    def add_string(mut self, text: String):
        self.buf += text

    def add_embed(mut self, raw: String) raises:
        self.flush()
        var op = String("{\"insert\":")
        op += raw
        if self.attrs.has_live():
            op += ",\"attributes\":"
            op += self.attrs.json_live()
        op += "}"
        self.ops.append(op)

    def add_format(mut self, key: String, value: String) raises:
        if self.attrs.get(key) == value:
            return
        self.flush()
        if value == "null":
            self.attrs.remove(key)
        else:
            self.attrs.set(key, value)

    def finish(mut self) raises -> String:
        self.flush()
        return _join_ops(self.ops)


def to_delta(doc: Doc) raises -> String:
    var out = _DeltaOut()
    var client = doc.store.start_client
    var clock = doc.store.start_clock
    var guard = 0
    while client >= 0:
        var loc = doc.store._loc_start(client, clock)
        if loc.client_index < 0:
            break
        var block = doc.store._get(loc)
        var next_client = block.right_client
        var next_clock = block.right_clock
        if not block.deleted:
            if block.kind == 4:
                out.add_string(block.text)
            elif block.kind == 5:
                out.add_embed(block.text)
            elif block.kind == 6:
                out.add_format(block.payload, block.text)
        client = next_client
        clock = next_clock
        guard += 1
        if guard > 1000000:
            raise Error("event walk")
    return out.finish()


struct _DeltaOp(ImplicitlyCopyable):
    var kind: Int
    var text: String
    var length: Int
    var attr_count: Int
    var attr_key: String
    var attr_json: String
    var attr_key2: String
    var attr_json2: String

    def __init__(out self):
        self.kind = 0
        self.text = String()
        self.length = 0
        self.attr_count = 0
        self.attr_key = String()
        self.attr_json = String()
        self.attr_key2 = String()
        self.attr_json2 = String()


def _delta_hex(value: Int) raises -> Int:
    if value >= 48 and value <= 57:
        return value - 48
    if value >= 97 and value <= 102:
        return value - 87
    if value >= 65 and value <= 70:
        return value - 55
    raise Error("delta")


struct _DeltaIn:
    var data: List[UInt8]
    var at: Int

    def __init__(out self, text: String):
        self.data = List[UInt8]()
        self.at = 0
        var raw = text.as_bytes()
        for index in range(len(raw)):
            self.data.append(UInt8(Int(raw[index])))

    def _end(self) -> Bool:
        return self.at >= len(self.data)

    def _peek(self) raises -> Int:
        if self._end():
            raise Error("delta")
        return Int(self.data[self.at])

    def _byte(mut self) raises -> Int:
        var value = self._peek()
        self.at += 1
        return value

    def _skip(mut self):
        while self.at < len(self.data):
            var value = Int(self.data[self.at])
            if value != 32 and value != 9 and value != 10 and value != 13:
                return
            self.at += 1

    def _expect(mut self, value: Int) raises:
        if self._byte() != value:
            raise Error("delta")

    def _slice(self, start: Int, end: Int) raises -> String:
        var raw = List[UInt8]()
        for index in range(start, end):
            raw.append(self.data[index])
        return String(from_utf8=raw[:])

    def _literal(mut self, text: String) raises:
        var raw = text.as_bytes()
        for index in range(len(raw)):
            if self._byte() != Int(raw[index]):
                raise Error("delta")

    def _string(mut self) raises -> String:
        self._expect(34)
        var raw = List[UInt8]()
        while True:
            var value = self._byte()
            if value == 34:
                break
            if value == 92:
                var esc = self._byte()
                if esc == 34 or esc == 92 or esc == 47:
                    raw.append(UInt8(esc))
                elif esc == 98:
                    raw.append(UInt8(8))
                elif esc == 102:
                    raw.append(UInt8(12))
                elif esc == 110:
                    raw.append(UInt8(10))
                elif esc == 114:
                    raw.append(UInt8(13))
                elif esc == 116:
                    raw.append(UInt8(9))
                elif esc == 117:
                    var code = 0
                    for _ in range(4):
                        code = code * 16 + _delta_hex(self._byte())
                    _append_utf8(raw, code)
                else:
                    raise Error("delta")
            elif value < 32:
                raise Error("delta")
            else:
                raw.append(UInt8(value))
        return String(from_utf8=raw[:])

    def _int(mut self) raises -> Int:
        var sign = 1
        var value = self._byte()
        if value == 45:
            sign = -1
            value = self._byte()
        if value < 48 or value > 57:
            raise Error("delta")
        var number = value - 48
        if value == 48:
            if not self._end():
                var nxt = Int(self.data[self.at])
                if (nxt >= 48 and nxt <= 57) or nxt == 46 or nxt == 101 or nxt == 69:
                    raise Error("delta")
            return number * sign
        while not self._end():
            var nxt = Int(self.data[self.at])
            if nxt == 46 or nxt == 101 or nxt == 69:
                raise Error("delta")
            if nxt < 48 or nxt > 57:
                break
            self.at += 1
            number = number * 10 + (nxt - 48)
        return number * sign

    def _skip_number(mut self) raises:
        var value = self._byte()
        if value == 45:
            value = self._byte()
        if value < 48 or value > 57:
            raise Error("delta")
        if value != 48:
            while not self._end():
                var nxt = Int(self.data[self.at])
                if nxt < 48 or nxt > 57:
                    break
                self.at += 1
        elif not self._end():
            var lead = Int(self.data[self.at])
            if lead >= 48 and lead <= 57:
                raise Error("delta")
        if not self._end() and Int(self.data[self.at]) == 46:
            self.at += 1
            var frac = 0
            while not self._end():
                var nxt = Int(self.data[self.at])
                if nxt < 48 or nxt > 57:
                    break
                self.at += 1
                frac += 1
            if frac == 0:
                raise Error("delta")
        if self._end():
            return
        var exp = Int(self.data[self.at])
        if exp != 101 and exp != 69:
            return
        self.at += 1
        if not self._end():
            var sign = Int(self.data[self.at])
            if sign == 43 or sign == 45:
                self.at += 1
        var digits = 0
        while not self._end():
            var nxt = Int(self.data[self.at])
            if nxt < 48 or nxt > 57:
                break
            self.at += 1
            digits += 1
        if digits == 0:
            raise Error("delta")

    def _skip_value(mut self) raises:
        var kind = self._peek()
        if kind == 34:
            _ = self._string()
        elif kind == 123:
            self._skip_object()
        elif kind == 91:
            self._skip_array()
        elif kind == 116:
            self._literal("true")
        elif kind == 102:
            self._literal("false")
        elif kind == 110:
            self._literal("null")
        elif kind == 45 or (kind >= 48 and kind <= 57):
            self._skip_number()
        else:
            raise Error("delta")

    def _skip_object(mut self) raises:
        self._expect(123)
        self._skip()
        if self._peek() == 125:
            _ = self._byte()
            return
        while True:
            _ = self._string()
            self._skip()
            self._expect(58)
            self._skip()
            self._skip_value()
            self._skip()
            var sep = self._byte()
            if sep == 125:
                return
            if sep != 44:
                raise Error("delta")
            self._skip()

    def _skip_array(mut self) raises:
        self._expect(91)
        self._skip()
        if self._peek() == 93:
            _ = self._byte()
            return
        while True:
            self._skip()
            self._skip_value()
            self._skip()
            var sep = self._byte()
            if sep == 93:
                return
            if sep != 44:
                raise Error("delta")
            self._skip()

    def _raw_value(mut self) raises -> String:
        self._skip()
        var start = self.at
        self._skip_value()
        return self._slice(start, self.at)

    def _read_attributes(mut self, mut op: _DeltaOp) raises:
        self._expect(123)
        self._skip()
        if self._peek() == 125:
            _ = self._byte()
            return
        while True:
            var key = self._string()
            self._skip()
            self._expect(58)
            var raw = self._raw_value()
            op.attr_count += 1
            if op.attr_count == 1:
                op.attr_key = key
                op.attr_json = raw
            elif op.attr_count == 2:
                op.attr_key2 = key
                op.attr_json2 = raw
            self._skip()
            var sep = self._byte()
            if sep == 125:
                return
            if sep != 44:
                raise Error("delta")
            self._skip()

    def _read_op(mut self) raises -> _DeltaOp:
        self._expect(123)
        var op = _DeltaOp()
        var seen_insert = False
        var seen_retain = False
        var seen_delete = False
        var seen_attr = False
        var insert_string = False
        self._skip()
        if self._peek() == 125:
            raise Error("delta")
        while True:
            var key = self._string()
            self._skip()
            self._expect(58)
            self._skip()
            if key == "insert":
                if seen_insert:
                    raise Error("delta")
                seen_insert = True
                if self._peek() == 34:
                    insert_string = True
                    op.text = self._string()
                else:
                    op.text = self._raw_value()
            elif key == "retain":
                if seen_retain:
                    raise Error("delta")
                seen_retain = True
                op.length = self._int()
            elif key == "delete":
                if seen_delete:
                    raise Error("delta")
                seen_delete = True
                op.length = self._int()
            elif key == "attributes":
                if seen_attr:
                    raise Error("delta")
                seen_attr = True
                self._read_attributes(op)
            else:
                raise Error("delta")
            self._skip()
            var sep = self._byte()
            if sep == 125:
                break
            if sep != 44:
                raise Error("delta")
            self._skip()
        var actions = 0
        if seen_insert:
            actions += 1
        if seen_retain:
            actions += 1
        if seen_delete:
            actions += 1
        if actions != 1:
            raise Error("delta")
        if seen_insert:
            if insert_string:
                op.kind = 1
            else:
                op.kind = 2
        elif seen_retain:
            op.kind = 3
        else:
            op.kind = 4
        return op^

    def read_ops(mut self) raises -> List[_DeltaOp]:
        var ops = List[_DeltaOp]()
        self._skip()
        self._expect(91)
        self._skip()
        if self._peek() != 93:
            while True:
                var op = self._read_op()
                ops.append(op)
                self._skip()
                var sep = self._byte()
                if sep == 93:
                    break
                if sep != 44:
                    raise Error("delta")
                self._skip()
        else:
            _ = self._byte()
        self._skip()
        if not self._end():
            raise Error("delta")
        return ops^


def apply_delta(mut doc: Doc, delta: String) raises:
    var scan = _DeltaIn(delta)
    var ops = scan.read_ops()
    var index = 0
    for at in range(len(ops)):
        var op = ops[at]
        if (
            op.attr_count > 2
            or (op.attr_count > 1 and op.kind != 1)
            or (op.kind == 2 and op.attr_count > 0)
        ):
            raise Error("formatting marked text is not implemented")
        if (op.kind == 3 or op.kind == 4) and op.length < 0:
            raise Error("delete range")
        if op.kind == 1:
            if op.attr_count == 2:
                doc.insert_with_two_marks(
                    index,
                    op.text,
                    op.attr_key,
                    op.attr_json,
                    op.attr_key2,
                    op.attr_json2,
                )
            elif op.attr_count == 1:
                doc.insert_with_mark(index, op.text, op.attr_key, op.attr_json)
            else:
                doc.insert(index, op.text)
            index += utf16_length(op.text)
        elif op.kind == 2:
            doc.insert_embed(index, op.text)
            index += 1
        elif op.kind == 3:
            var room = doc.visible_length() - index
            if room < 0:
                room = 0
            var length = op.length
            if length > room:
                length = room
            if op.attr_count == 1 and length > 0:
                doc.format_range(index, length, op.attr_key, op.attr_json)
            index += length
        elif op.kind == 4:
            doc.delete(index, op.length)
        else:
            raise Error("delta")
