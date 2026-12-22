from std.collections import Dict, List, Optional
from std.time import perf_counter_ns
from ymo.any import _JsonAny, AnyValue, any_array, any_at, any_bool, any_bytes, any_bytes_data, any_child
from ymo.any import any_bigint, any_f32, any_f64, any_int, any_is_undefined, any_key, any_null, any_object, any_string
from ymo.any import any_number, any_to_number, any_to_json, any_undefined, json_string_at, payload_bytes
from ymo.any import _object_key_order, _from_hex, bytes_payload, encode_any_payload, _read_any
from ymo.binary import MAX_SAFE_INTEGER, Buf, Reader
from ymo.delete_set import DeleteSet, delete_sets_equal, merge_delete_sets
from ymo.id import ID
from ymo.origin import OriginToken
from ymo.update_codec import UpdateDecoderV1, UpdateDecoderV2
from ymo.users import PermanentUserData, USERS_ROOT
from ymo.lifecycle import DESTROY, LOAD, SUBDOCS, SYNC, DocEvent, DocObserver, DocSubscription
from ymo.lifecycle import Subdoc, new_client_id, new_guid, subdoc_options
from ymo.store import _type_ref_for, _element_width, GCFilter, collect_all, _format_projection_value, _format_json_value, _format_values_equal
from ymo.store import _log_block_detail, _log_content_detail
from ymo.store import _format_json_omitted, _format_current_value
from ymo.conversion import convert_v2_to_v1 as _convert_v2_to_v1
from ymo.store import Block, DecodedDelete, DecodedStruct, DecodedUpdate, StateClock, Store, TypeChild, UpdateMeta
from ymo.utf16 import split_utf16, utf16_length
from ymo.store import diff_update, diff_update_v2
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


comptime DEFAULT_CAPTURE_TIMEOUT_MS = 500
comptime UNDO_STACK_ITEM_ADDED = "stack-item-added"
comptime UNDO_STACK_ITEM_UPDATED = "stack-item-updated"
comptime UNDO_STACK_ITEM_POPPED = "stack-item-popped"
comptime UNDO_STACK_CLEARED = "stack-cleared"
comptime UNDO_STACK = "undo"
comptime REDO_STACK = "redo"
comptime _NANOSECONDS_PER_MILLISECOND = 1_000_000


struct _UndoItem:
    var deletions: DeleteSet
    var insertions: DeleteSet
    var retained: DeleteSet
    var meta: Dict[String, String]

    def __init__(out self, var deletions: DeleteSet, var insertions: DeleteSet):
        self.deletions = deletions^
        self.insertions = insertions^
        self.retained = DeleteSet()
        self.meta = Dict[String, String]()


struct _Span(ImplicitlyCopyable):
    var client: Int
    var clock: Int
    var length: Int

    def __init__(out self, client: Int, clock: Int, length: Int):
        self.client = client
        self.clock = clock
        self.length = length


comptime UndoCaptureFilter = def(Transaction) thin -> Bool
comptime UndoDeleteFilter = def(Block) thin -> Bool


def _capture_all(txn: Transaction) -> Bool:
    return True


def _delete_all(block: Block) -> Bool:
    return True


struct _UndoStack:
    var name: String
    var all_roots: Bool
    var track_remote: Bool
    var attached: Bool
    var capturing: Bool
    var capture_timeout_ms: Int
    var capture_transaction: UndoCaptureFilter
    var delete_filter: UndoDeleteFilter
    var ignore_remote_map_changes: Bool
    var last_capture_ms: Int
    var use_manual_clock: Bool
    var manual_time_ms: Int
    var performing: Bool
    var scopes: List[Target]
    var track_no_origin: Bool
    var tracked_origins: List[String]
    var tracked_tokens: List[OriginToken]
    var undo_stack: List[_UndoItem]
    var redo_stack: List[_UndoItem]
    var retained: DeleteSet
    var observers: List[_UndoSubscription]
    var next_token: Int
    var notifications: List[_UndoNotification]

    def __init__(out self):
        self.name = String()
        self.all_roots = False
        self.track_remote = False
        self.attached = False
        self.capturing = False
        self.capture_timeout_ms = DEFAULT_CAPTURE_TIMEOUT_MS
        self.capture_transaction = _capture_all
        self.delete_filter = _delete_all
        self.ignore_remote_map_changes = False
        self.last_capture_ms = 0
        self.use_manual_clock = False
        self.manual_time_ms = 0
        self.performing = False
        self.scopes = List[Target]()
        self.track_no_origin = True
        self.tracked_origins = List[String]()
        self.tracked_tokens = List[OriginToken]()
        self.undo_stack = List[_UndoItem]()
        self.redo_stack = List[_UndoItem]()
        self.retained = DeleteSet()
        self.observers = List[_UndoSubscription]()
        self.next_token = 0
        self.notifications = List[_UndoNotification]()


def _exchange_history(mut active: _UndoStack, mut slot: _UndoStack):
    var temp = active^
    active = slot^
    slot = temp^


struct Target(ImplicitlyCopyable, Equatable):
    """A named root, or a nested type identified by its containing item."""
    var root: String
    var client: Int
    var clock: Int

    def __init__(out self, root: String, client: Int = -1, clock: Int = 0):
        self.root = root
        self.client = client
        self.clock = clock

    def __eq__(self, other: Self) -> Bool:
        return self.client == other.client and self.clock == other.clock and self.root == other.root

    def __ne__(self, other: Self) -> Bool:
        return not (self == other)

    def is_root(self) -> Bool:
        return self.client < 0


struct _FormatCleanupTask(ImplicitlyCopyable):
    var target: Target
    var full: Bool
    var client: Int
    var clock: Int

    def __init__(out self, target: Target, full: Bool, client: Int = -1, clock: Int = 0):
        self.target = target
        self.full = full
        self.client = client
        self.clock = clock


struct UndoEvent:
    """Undo notification. The callback's mutable dictionary is stack-item metadata."""
    var kind: String
    var stack: String
    var has_origin: Bool
    var origin: String
    var origin_token: Optional[OriginToken]
    var manager_origin: Bool
    var manager_name: String
    var changed: List[Target]
    var undo_stack_cleared: Bool
    var redo_stack_cleared: Bool

    def __init__(out self, kind: String, stack: String = "", manager_origin: Bool = False):
        self.kind = kind
        self.stack = stack
        self.has_origin = False
        self.origin = String()
        self.origin_token = None
        self.manager_origin = manager_origin
        self.manager_name = String()
        self.changed = List[Target]()
        self.undo_stack_cleared = False
        self.redo_stack_cleared = False


comptime UndoObserver = def(UndoEvent, mut Dict[String, String]) raises thin -> None


struct _UndoSubscription(ImplicitlyCopyable):
    var token: Int
    var callback: UndoObserver

    def __init__(out self, token: Int, callback: UndoObserver):
        self.token = token
        self.callback = callback


struct _UndoNotification:
    var event: UndoEvent
    var stack_index: Int
    var meta: Dict[String, String]

    def __init__(out self, var event: UndoEvent, stack_index: Int, var meta: Dict[String, String]):
        self.event = event^
        self.stack_index = stack_index
        self.meta = meta^


struct _ChangedFields(ImplicitlyCopyable):
    var keys: List[String]
    var child_list: Bool

    def __init__(out self):
        self.keys = List[String]()
        self.child_list = False

    def __init__(out self, *, copy: Self):
        self.keys = copy.keys.copy()
        self.child_list = copy.child_list


struct Transaction(Copyable):
    var before_clients: List[StateClock]
    var after_clients: List[StateClock]
    var deletes: List[DecodedDelete]
    var local: Bool
    var manager_origin: Bool
    var manager_name: String
    var has_origin: Bool
    var origin: String
    var origin_token: Optional[OriginToken]
    var meta: Dict[String, String]
    var changed: List[Target]
    var changed_parents: List[Target]
    var _fields: List[_ChangedFields]

    def __init__(out self):
        self.before_clients = List[StateClock]()
        self.after_clients = List[StateClock]()
        self.deletes = List[DecodedDelete]()
        self.local = True
        self.manager_origin = False
        self.manager_name = String()
        self.has_origin = False
        self.origin = String()
        self.origin_token = None
        self.meta = Dict[String, String]()
        self.changed = List[Target]()
        self.changed_parents = List[Target]()
        self._fields = List[_ChangedFields]()

    def __init__(out self, *, copy: Self):
        self.before_clients = copy.before_clients.copy()
        self.after_clients = copy.after_clients.copy()
        self.deletes = copy.deletes.copy()
        self.local = copy.local
        self.manager_origin = copy.manager_origin
        self.manager_name = copy.manager_name
        self.has_origin = copy.has_origin
        self.origin = copy.origin
        self.origin_token = copy.origin_token
        self.meta = copy.meta.copy()
        self.changed = copy.changed.copy()
        self.changed_parents = copy.changed_parents.copy()
        self._fields = copy._fields.copy()

    def adds(self, id: ID) -> Bool:
        for entry in self.before_clients:
            if entry.client == id.client:
                return id.clock >= entry.clock
        return True

    def deletes_id(self, id: ID) -> Bool:
        for span in self.deletes:
            if span.client == id.client and span.clock <= id.clock < span.clock + span.length:
                return True
        return False

    def _add_target(mut self, target: Target, key: Optional[String] = None):
        var at = 0
        while at < len(self.changed) and self.changed[at] != target:
            at += 1
        if at == len(self.changed):
            self.changed.append(target)
            self._fields.append(_ChangedFields())
        if not key:
            self._fields[at].child_list = True
        elif key.value() not in self._fields[at].keys:
            self._fields[at].keys.append(key.value())

    def keys_changed(self, target: Target) -> List[String]:
        """Keys touched in first-change order, including transient writes."""
        for at in range(len(self.changed)):
            if self.changed[at] == target:
                return self._fields[at].keys.copy()
        return List[String]()

    def child_list_changed(self, target: Target) -> Bool:
        for at in range(len(self.changed)):
            if self.changed[at] == target:
                return self._fields[at].child_list
        return False


comptime BEFORE_TRANSACTION = "beforeTransaction"
comptime BEFORE_OBSERVER_CALLS = "beforeObserverCalls"
comptime AFTER_TRANSACTION = "afterTransaction"
comptime AFTER_TRANSACTION_CLEANUP = "afterTransactionCleanup"
comptime TransactionObserver = def(String, Transaction, mut Dict[String, String]) raises thin -> None


struct _TransactionSubscription(ImplicitlyCopyable):
    var token: Int
    var callback: TransactionObserver

    def __init__(out self, token: Int, callback: TransactionObserver):
        self.token = token
        self.callback = callback


comptime UserDeleteFilter = def(Transaction, DeleteSet) thin -> Bool


def _all_user_deletes(txn: Transaction, deletes: DeleteSet) -> Bool:
    return True


comptime KEY_ADD = "add"
comptime KEY_UPDATE = "update"
comptime KEY_DELETE = "delete"


struct KeyChange(ImplicitlyCopyable):
    var action: String
    var old_value: Optional[SnapshotValue]

    def __init__(out self, action: String, old_value: Optional[SnapshotValue] = None):
        self.action = action
        self.old_value = old_value


comptime DELTA_INSERT = "insert"
comptime DELTA_DELETE = "delete"
comptime DELTA_RETAIN = "retain"


struct SequenceChange(ImplicitlyCopyable):
    """One array or XML child-list operation. Values retain their wire types."""
    var action: String
    var length: Int
    var values: List[SnapshotValue]

    def __init__(out self, action: String):
        self.action = action
        self.length = 0
        self.values = List[SnapshotValue]()

    def __init__(out self, *, copy: Self):
        self.action = copy.action
        self.length = copy.length
        self.values = copy.values.copy()


struct TextChange(ImplicitlyCopyable):
    """A UTF-16 edit with original mark values and optional embedded content."""
    var action: String
    var length: Int
    var text: String
    var embed: Optional[SnapshotValue]
    var attributes: Dict[String, AnyValue]

    def __init__(out self, action: String, length: Int):
        self.action = action
        self.length = length
        self.text = String()
        self.embed = None
        self.attributes = Dict[String, AnyValue]()

    def __init__(out self, *, copy: Self):
        self.action = copy.action
        self.length = copy.length
        self.text = copy.text
        self.embed = copy.embed
        self.attributes = copy.attributes.copy()


struct Event(ImplicitlyCopyable):
    var target: Target
    var current_target: Target
    var path: String
    var payload: String
    var depth: Int
    var keys: Dict[String, KeyChange]
    var keys_changed: List[String]
    var child_list_changed: Bool
    var sequence_delta: List[SequenceChange]
    var text_delta: List[TextChange]
    var _redundant_marks: List[ID]
    var _delta_read: Bool
    var added: List[Block]
    var deleted: List[Block]

    def __init__(out self, target: Target, current_target: Target, path: String, payload: String, depth: Int = 0):
        self.target = target
        self.current_target = current_target
        self.path = path
        self.payload = payload
        self.depth = depth
        self.keys = Dict[String, KeyChange]()
        self.keys_changed = List[String]()
        self.child_list_changed = False
        self.sequence_delta = List[SequenceChange]()
        self.text_delta = List[TextChange]()
        self._redundant_marks = List[ID]()
        self._delta_read = False
        self.added = List[Block]()
        self.deleted = List[Block]()

    def __init__(out self, *, copy: Self):
        self.target = copy.target
        self.current_target = copy.current_target
        self.path = copy.path
        self.payload = copy.payload
        self.depth = copy.depth
        self.keys = copy.keys.copy()
        self.keys_changed = copy.keys_changed.copy()
        self.child_list_changed = copy.child_list_changed
        self.sequence_delta = copy.sequence_delta.copy()
        self.text_delta = copy.text_delta.copy()
        self._redundant_marks = copy._redundant_marks.copy()
        self._delta_read = copy._delta_read
        self.added = copy.added.copy()
        self.deleted = copy.deleted.copy()


comptime DeepObserver = def(List[Event], Transaction, mut Dict[String, String]) raises thin -> None


struct _DeepSubscription(ImplicitlyCopyable):
    var token: Int
    var callback: DeepObserver
    var read_delta: Bool
    var target: Target

    def __init__(out self, token: Int, callback: DeepObserver, target: Target, read_delta: Bool):
        self.read_delta = read_delta
        self.token = token
        self.callback = callback
        self.target = target


comptime Observer = def(Event, Transaction, mut Dict[String, String]) raises thin -> None


comptime UpdateObserver = def(List[UInt8], Transaction, mut Dict[String, String]) raises thin -> None


struct _UpdateSubscription(ImplicitlyCopyable):
    var token: Int
    var callback: UpdateObserver
    var v2: Bool

    def __init__(out self, token: Int, callback: UpdateObserver, v2: Bool):
        self.token = token
        self.callback = callback
        self.v2 = v2


comptime EditingObserver = def(mut Doc, Event, Transaction, mut Dict[String, String]) raises thin -> None


def _no_observer(event: Event, txn: Transaction, mut meta: Dict[String, String]) raises:
    pass


struct _Subscription(ImplicitlyCopyable):
    var token: Int
    var callback: Observer
    var edit: Optional[EditingObserver]
    var read_delta: Bool
    var deep: Bool
    var target: Target

    def __init__(out self, token: Int, callback: Observer, deep: Bool, target: Target, read_delta: Bool):
        self.read_delta = read_delta
        self.token = token
        self.callback = callback
        self.edit = None
        self.deep = deep
        self.target = target


struct _EventFrame:
    """Save one transaction's bookkeeping while a listener edits the live store."""
    var clients: List[Int]
    var clocks: List[Int]
    var before: DeleteSet
    var added: DeleteSet
    var items: List[ID]
    var local: Bool
    var origin: Optional[String]
    var token: Optional[OriginToken]
    var meta: Dict[String, String]
    var lazy: List[ID]
    var children: DocEvent
    var explicit: Bool
    var manager: Optional[String]

    def __init__(out self, mut doc: Doc, explicit: Bool):
        self.clients = doc.event_clients^
        doc.event_clients = List[Int]()
        self.clocks = doc.event_clocks^
        doc.event_clocks = List[Int]()
        self.before = doc.event_deletes^
        doc.event_deletes = DeleteSet()
        self.added = DeleteSet()
        self.items = doc.store._transaction_items^
        doc.store._transaction_items = List[ID]()
        self.local = doc._event_local
        self.origin = doc._event_origin
        self.token = doc._event_token
        self.meta = doc._event_meta^
        doc._event_meta = Dict[String, String]()
        self.lazy = doc._lazy_children^
        doc._lazy_children = List[ID]()
        self.children = doc._child_events^
        doc._child_events = DocEvent(SUBDOCS, doc.guid)
        self.explicit = explicit
        self.manager = doc._event_manager

    def restore(deinit self, mut doc: Doc):
        doc.event_clients = self.clients^
        doc.event_clocks = self.clocks^
        doc.event_deletes = self.before^
        doc.store._transaction_items = self.items^
        doc._event_local = self.local
        doc._event_origin = self.origin
        doc._event_token = self.token
        doc._event_manager = self.manager
        doc._event_meta = self.meta^
        doc._lazy_children = self.lazy^
        doc._child_events = self.children^


struct Doc:
    var _automatic_id: Bool
    var guid: String
    var collection_id: String
    var meta: AnyValue
    var auto_load: Bool
    var should_load: Bool
    var is_loaded: Bool
    var is_synced: Bool
    var is_destroyed: Bool
    var _subdocs: List[Subdoc]
    var _lazy_children: List[ID]
    var _child_events: DocEvent
    var _doc_observers: List[DocSubscription]
    var store: Store
    var kind: String
    var undo: _UndoStack
    var _undo_slots: List[_UndoStack]
    var _undo_index: Int
    var _baseline_kept: DeleteSet
    var event_depth: Int
    var _in_observer: Bool
    var _pending_events: List[_EventFrame]
    var event_clients: List[Int]
    var event_clocks: List[Int]
    var event_deletes: DeleteSet
    var _root_kinds: Dict[String, String]
    var _root_events: Dict[String, String]
    var _transaction: Transaction
    var _observers: List[_Subscription]
    var _deep_observers: List[_DeepSubscription]
    var _event_local: Bool
    var _event_origin: Optional[String]
    var _event_token: Optional[OriginToken]
    var _event_manager: Optional[String]
    var _event_meta: Dict[String, String]
    var _transaction_observers: List[_TransactionSubscription]
    var _update_observers: List[_UpdateSubscription]
    var _next_token: Int
    var _permanent_users: PermanentUserData
    var _user_filter: UserDeleteFilter
    var _defer_deletes: Bool
    var _pending_deletes: List[Transaction]
    var _user_epoch: Int
    var user_clients: List[Int]
    var user_names: List[String]
    var user_delete_clients: List[Int]
    var user_delete_clocks: List[Int]
    var user_delete_lengths: List[Int]
    var user_delete_names: List[String]

    def __init__(
        out self, client_id: Optional[Int] = None, root: String = "text", kind: String = "text",
        gc: Bool = True, gc_filter: GCFilter = collect_all,
        guid: Optional[String] = None, collection_id: String = "",
        meta: Optional[AnyValue] = None, auto_load: Bool = False, should_load: Bool = True,
    ) raises:
        if kind != "text" and kind != "array" and kind != "map" and kind != "xml":
            raise Error("root kind is not implemented")
        self.guid = guid.value() if guid else new_guid()
        self.collection_id = collection_id
        self.meta = meta.value() if meta else any_null()
        self.auto_load = auto_load
        self.should_load = should_load
        self.is_loaded = False
        self.is_synced = False
        self.is_destroyed = False
        self._subdocs = List[Subdoc]()
        self._lazy_children = List[ID]()
        self._child_events = DocEvent(SUBDOCS, self.guid)
        self._doc_observers = List[DocSubscription]()
        self._automatic_id = not client_id
        var actor = client_id.value() if client_id else new_client_id()
        if actor > MAX_SAFE_INTEGER:
            raise Error("client id exceeds maximum safe integer")
        self.store = Store(actor, root)
        self.store.gc = gc
        self.store.gc_filter = gc_filter
        self.kind = kind
        self.undo = _UndoStack()
        self._undo_slots = List[_UndoStack]()
        self._undo_index = 0
        self._baseline_kept = DeleteSet()
        self.event_depth = 0
        self._in_observer = False
        self._pending_events = List[_EventFrame]()
        self.event_clients = List[Int]()
        self.event_clocks = List[Int]()
        self.event_deletes = DeleteSet()
        self._root_kinds = Dict[String, String]()
        self._root_kinds[root] = kind
        self._root_events = Dict[String, String]()
        self._transaction = Transaction()
        self._observers = List[_Subscription]()
        self._deep_observers = List[_DeepSubscription]()
        self._event_local = True
        self._event_origin = None
        self._event_token = None
        self._event_manager = None
        self._event_meta = Dict[String, String]()
        self._transaction_observers = List[_TransactionSubscription]()
        self._update_observers = List[_UpdateSubscription]()
        self._next_token = 0
        self._permanent_users = PermanentUserData()
        self._user_filter = _all_user_deletes
        self._defer_deletes = False
        self._pending_deletes = List[Transaction]()
        self._user_epoch = 0
        self.user_clients = List[Int]()
        self.user_names = List[String]()
        self.user_delete_clients = List[Int]()
        self.user_delete_clocks = List[Int]()
        self.user_delete_lengths = List[Int]()
        self.user_delete_names = List[String]()

    def _renew_id(mut self) raises:
        var candidate = new_client_id()
        while candidate == self.store.client_id or self.store.state(candidate) > 0:
            candidate = new_client_id()
        self.store.client_id = candidate

    def select_root(mut self, name: String, kind: String) raises:
        """Bind a named shared type and select it for subsequent root operations.

        Yjs updates carry root names but omit their types. Bind each name to the
        same kind on all peers. Unbound remote roots still replicate and relay.
        """
        if kind != "text" and kind != "array" and kind != "map" and kind != "xml":
            raise Error("root kind is not implemented")
        if name in self._root_kinds and self._root_kinds[name] != kind:
            raise Error("root already bound to another kind")
        self.store.select_root(name)
        self._root_kinds[name] = kind
        self.kind = kind

    def root_names(self) -> List[String]:
        return self.store.root_names()

    def _root_of(self, block: Block) raises -> String:
        if block.parent_client < 0:
            return block.parent
        var parent = self.store._get(self.store._must_start(block.parent_client, block.parent_clock))
        var depth = 0
        while parent.parent_client >= 0:
            parent = self.store._get(self.store._must_start(parent.parent_client, parent.parent_clock))
            depth += 1
            if depth > 1000000:
                raise Error("cyclic parent chain")
        return parent.parent

    def _last_event(self, kind: String) -> String:
        if self.kind == kind and self.store.root in self._root_events:
            return self._root_events.get(self.store.root, String())
        return String()

    def observe_doc(mut self, callback: DocObserver) -> Int:
        self._next_token += 1
        self._doc_observers.append(DocSubscription(self._next_token, callback))
        return self._next_token

    def _emit_doc(self, event: DocEvent) raises:
        for sub in self._doc_observers:
            sub.callback(event)

    def mark_loaded(mut self) raises:
        if not self.is_loaded:
            self.is_loaded = True
            self._emit_doc(DocEvent(LOAD, self.guid, self.is_synced))

    def mark_synced(mut self, synced: Bool = True) raises:
        self.is_synced = synced
        if synced:
            self.mark_loaded()
        self._emit_doc(DocEvent(SYNC, self.guid, synced))

    def load(mut self):
        self.should_load = True

    def destroy(mut self) raises:
        if self.is_destroyed:
            return
        self.is_destroyed = True
        try:
            try:
                self._emit_doc(DocEvent(DESTROY, self.guid))
            finally:
                self._finish_managers(True)
        finally:
            self._doc_observers.clear()
            self._observers.clear()
            self._deep_observers.clear()
            self._transaction_observers.clear()
            self._update_observers.clear()
            self._subdocs.clear()
            self._pending_deletes.clear()

    def get_subdocs(self) -> List[Subdoc]:
        return self._subdocs.copy()

    def get_subdoc_guids(self) -> List[String]:
        var result = List[String]()
        for child in self._subdocs:
            if child.guid not in result:
                result.append(child.guid)
        return result^

    def load_subdoc(mut self, client: Int, clock: Int) raises:
        for index in range(len(self._subdocs)):
            if self._subdocs[index].client == client and self._subdocs[index].clock == clock:
                if not self._subdocs[index].should_load:
                    var owner = self._open_event()
                    try:
                        self._subdocs[index].should_load = True
                        self._child_events.loaded.append(self._subdocs[index])
                    finally:
                        self._close_event(owner, explicit=True)
                return
        raise Error("missing subdocument")

    def destroy_subdoc(mut self, client: Int, clock: Int) raises:
        """Replace the parent's child handle with a lazy one, preserving its wire identity."""
        for index in range(len(self._subdocs)):
            if self._subdocs[index].client == client and self._subdocs[index].clock == clock:
                var owner = self._open_event()
                try:
                    var child = self._subdocs.pop(index)
                    self._child_events.removed.append(child)
                    child.generation += 1
                    child.should_load = False
                    self._child_events.added.append(child)
                    self._subdocs.append(child)
                finally:
                    self._close_event(owner, explicit=True)
                return
        raise Error("missing subdocument")

    def _sync_subdocs(mut self, local: Bool) raises -> DocEvent:
        var event = self._child_events^
        self._child_events = DocEvent(SUBDOCS, self.guid)
        var previous_count = len(self._subdocs)
        for offset in range(previous_count):
            var index = previous_count - 1 - offset
            var child = self._subdocs[index]
            if self.store.clock_is_deleted(child.client, child.clock):
                event.removed.append(self._subdocs.pop(index))
        for blocks in self.store.blocks:
            for block in blocks:
                if block.kind == 9 and not block.deleted and _item_added(self, block):
                    if ID(block.client, block.clock) not in self.store._transaction_items:
                        continue
                    var child = Subdoc(block, self.collection_id, local and not self._transaction.manager_origin)
                    if ID(block.client, block.clock) in self._lazy_children:
                        child.should_load = False
                    self._subdocs.append(child)
                    event.added.append(child)
                    if child.should_load:
                        event.loaded.append(child)
        return event^

    def observe(mut self, callback: Observer, deep: Bool = False, *, read_delta: Bool = False) -> Int:
        return self.observe_target(Target(self.store.root), callback, deep, read_delta=read_delta)

    def observe_edit(
        mut self, callback: EditingObserver, target: Optional[Target] = None, *, deep: Bool = False, read_delta: Bool = False,
    ) -> Int:
        """An edit takes effect immediately. Its notifications follow this transaction."""
        var scope = target.value() if target else Target(self.store.root)
        self._next_token += 1
        var sub = _Subscription(self._next_token, _no_observer, deep, scope, read_delta)
        sub.edit = callback
        self._observers.append(sub)
        return self._next_token

    def observe_target(mut self, target: Target, callback: Observer, deep: Bool = False, *, read_delta: Bool = False) -> Int:
        """Subscribe to one named or nested type. Deep callbacks receive one event at a time."""
        self._next_token += 1
        self._observers.append(_Subscription(self._next_token, callback, deep, target, read_delta))
        return self._next_token

    def observe_deep(mut self, callback: DeepObserver, target: Optional[Target] = None, *, read_delta: Bool = False) -> Int:
        """Receive a single batch per transaction, ordered by increasing relative depth."""
        var scope = target.value() if target else Target(self.store.root)
        self._next_token += 1
        self._deep_observers.append(_DeepSubscription(self._next_token, callback, scope, read_delta))
        return self._next_token

    def observe_transaction(mut self, callback: TransactionObserver) -> Int:
        """Observe the four transaction phases, even for empty outer transactions."""
        self._next_token += 1
        self._transaction_observers.append(_TransactionSubscription(self._next_token, callback))
        return self._next_token

    def _emit_phase(mut self, phase: String) raises:
        for sub in self._transaction_observers:
            var meta = self._transaction.meta.copy()
            sub.callback(phase, self._transaction, meta)
            self._transaction.meta = meta^

    def observe_update(mut self, callback: UpdateObserver, v2: Bool = False) -> Int:
        """Receive each nonempty transaction as independently applicable wire bytes."""
        self._next_token += 1
        self._update_observers.append(_UpdateSubscription(self._next_token, callback, v2))
        return self._next_token

    def _emit_update(mut self) raises:
        var before = encode_state_clocks(self._transaction.before_clients)
        # Yjs emits v1 before v2 regardless of subscription order.
        for v2 in [False, True]:
            var data = List[UInt8]()
            for sub in self._update_observers:
                if sub.v2 != v2:
                    continue
                if len(data) == 0:
                    # Later observer edits can already have appended structs.
                    # The delete set, however, is specific to this transaction.
                    var deletes = DeleteSet()
                    for span in self._transaction.deletes:
                        deletes.add(span.client, span.clock, span.length)
                    data = self.store.encode_transaction(before, DeleteSet(), deletes^, v2)
                    if len(data) == 0:
                        return
                var meta = self._transaction.meta.copy()
                sub.callback(data, self._transaction, meta)
                self._transaction.meta = meta^

    def unobserve(mut self, token: Int):
        for index in range(len(self._transaction_observers)):
            if self._transaction_observers[index].token == token:
                _ = self._transaction_observers.pop(index)
                return
        for index in range(len(self._deep_observers)):
            if self._deep_observers[index].token == token:
                _ = self._deep_observers.pop(index)
                return
        for index in range(len(self._update_observers)):
            if self._update_observers[index].token == token:
                _ = self._update_observers.pop(index)
                return
        for index in range(len(self._doc_observers)):
            if self._doc_observers[index].token == token:
                _ = self._doc_observers.pop(index)
                return
        for index in range(len(self._observers)):
            if self._observers[index].token == token:
                _ = self._observers.pop(index)
                return

    def insert(mut self, index: Int, text: String) raises:
        if self.kind == "map":
            raise Error("string insert on a map root")
        if self.kind != "text":
            raise Error("string insert on an array root")
        var owner = self._open_event()
        try:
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

    def insert_embed_value(
        mut self, index: Int, value: AnyValue, attributes: Optional[AnyValue] = None,
        target: Optional[Target] = None,
    ) raises:
        """Insert a lib0 Any embed. Y.Text treats strings as ordinary text."""
        if value.tag == 126 or value.tag == 127:
            raise Error("null or undefined text embed")
        if value.tag == 119:
            self._typed_text_edit(index, value.text, None, attributes, -1, target)
        else:
            self._typed_text_edit(index, String(), value, attributes, -1, target)

    def insert_with_attributes(
        mut self, index: Int, text: String, attributes: AnyValue, target: Optional[Target] = None,
    ) raises:
        self._typed_text_edit(index, text, None, attributes, -1, target)

    def format_attributes(
        mut self, index: Int, length: Int, attributes: AnyValue, target: Optional[Target] = None,
    ) raises:
        if length < 0:
            raise Error("negative format length")
        self._typed_text_edit(index, String(), None, attributes, length, target)

    def _typed_text_edit(
        mut self, index: Int, text: String, embed: Optional[AnyValue],
        attributes: Optional[AnyValue], length: Int, target: Optional[Target],
    ) raises:
        var scope = _collection_target(self, "text", target)
        if attributes and attributes.value().tag != 118:
            raise Error("expected an attribute object")
        if index < 0 or (length >= 0 and length > _position_length(self, scope) - index):
            raise Error("text edit outside target")
        if length == 0:
            return
        var previous = self.store.root
        var owner = self._open_event()
        try:
            self.store.select_root(scope.root)
            var keys = List[String]()
            var values = List[String]()
            _ = self.store._edit_text_attributes(
                index, text, keys, values, False, 5 if embed else 4, length,
                parent_client=scope.client, parent_clock=scope.clock,
                typed_embed=embed, typed_marks=attributes,
            )
        finally:
            self.store.select_root(previous)
            self._close_event(owner)

    def embed_value(self, index: Int, target: Optional[Target] = None) raises -> AnyValue:
        var marks = Dict[String, AnyValue]()
        var item = self._text_item(index, target, marks, False)
        if item.kind != 5:
            raise Error("not a value embed")
        return _text_value(item)

    def text_attributes(
        self, index: Int, target: Optional[Target] = None,
    ) raises -> Dict[String, AnyValue]:
        var marks = Dict[String, AnyValue]()
        _ = self._text_item(index, target, marks, True)
        return marks^

    def _text_item(
        self, index: Int, target: Optional[Target], mut marks: Dict[String, AnyValue], collect: Bool,
    ) raises -> Block:
        var scope = _collection_target(self, "text", target)
        var head = _position_head(self, scope)
        var seen = 0
        while index >= 0 and head.client >= 0:
            var item = self.store._get(self.store._must_start(head.client, head.clock))
            if collect and item.kind == 6 and not item.deleted:
                var value = _text_value(item)
                if value.tag == 126:
                    if item.payload in marks:
                        _ = marks.pop(item.payload)
                else:
                    marks[item.payload] = value
            seen += _position_width(item)
            if index < seen:
                return item
            head = StateClock(item.right_client, item.right_clock)
        raise Error("text index out of range")

    def insert_embed_type(
        mut self, index: Int, type_name: String, attributes: String = "{}", name: String = "",
    ) raises -> Int:
        """Insert a new shared type into root text as one countable embed."""
        if self.kind != "text":
            raise Error("typed embed insert on a non-text root")
        return self._insert_embed_type(index, type_name, attributes, name)

    def nested_insert_embed_type(
        mut self, parent_client: Int, parent_clock: Int, index: Int,
        type_name: String, attributes: String = "{}", name: String = "",
    ) raises -> Int:
        _ = self.store._require_string_parent(parent_client, parent_clock)
        return self._insert_embed_type(index, type_name, attributes, name, parent_client, parent_clock)

    def _insert_embed_type(
        mut self, index: Int, type_name: String, attributes: String, name: String,
        parent_client: Int = -1, parent_clock: Int = 0,
    ) raises -> Int:
        var type_ref = _type_ref_for(type_name)
        var parser = _JsonAny(attributes)
        var attrs = parser.read()
        if attrs.tag != 118:
            raise Error("embed attributes must be an object")
        var keys = List[String]()
        var values = List[String]()
        for at in range(attrs.number):
            keys.append(any_key(attrs, at))
            values.append(any_to_json(any_child(attrs, at)))
        var owner = self._open_event()
        try:
            return self.store.local_insert_embed_type(
                index, type_ref, name, keys, values, parent_client, parent_clock,
            )
        finally:
            self._close_event(owner)

    def embed_type(self, index: Int) raises -> Target:
        if self.kind != "text":
            raise Error("typed embed get on a non-text root")
        var item = self.store.text_embed_id(index)
        return Target(self.store.root, item.client, item.clock)

    def nested_embed_type(self, parent_client: Int, parent_clock: Int, index: Int) raises -> Target:
        var item = self.store.text_embed_id(index, parent_client, parent_clock)
        var block = self.store._get(self.store._must_start(item.client, item.clock))
        return Target(self._root_of(block), item.client, item.clock)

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
            self.store.local_delete(index, length, text=self.kind == "text")
        finally:
            self._close_event(owner)

    def try_gc(mut self) raises:
        self.store.try_gc()
        self.store._merge_pass()

    def try_gc(mut self, deletes: DeleteSet, gc_filter: GCFilter) raises:
        self.store.try_gc(deletes, gc_filter)
        self.store._merge_pass()

    def map_set(mut self, key: String, value: AnyValue) raises:
        if self.kind != "map":
            raise Error("map set on a non-map root")
        var owner = self._open_event()
        try:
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
        return self.store.xml_name(parent_client, parent_clock)

    def insert_xml_text(
        mut self, parent_client: Int, parent_clock: Int, index: Int, text: String
    ) raises -> Int:
        var owner = self._open_event()
        var created: Int
        try:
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
        var owner = self._open_event()
        var created: Int
        try:
            created = self.store.nested_insert_xml_fragment(parent_client, parent_clock, index)
        finally:
            self._close_event(owner)
        return created

    def nested_insert_xml_hook(
        mut self, parent_client: Int, parent_clock: Int, index: Int, name: String
    ) raises -> Int:
        var owner = self._open_event()
        var created: Int
        try:
            created = self.store.nested_insert_xml_hook(parent_client, parent_clock, index, name)
        finally:
            self._close_event(owner)
        return created

    def insert_type(mut self, index: Int, type_name: String, name: String = "") raises -> Int:
        if self.kind == "map":
            raise Error("type insert on a map root")
        if self.kind != "array":
            raise Error("type insert on a text root")
        var owner = self._open_event()
        var created: Int
        try:
            created = self.store.local_insert_type(index, type_name, name=name)
        finally:
            self._close_event(owner)
        return created

    def map_set_type(mut self, key: String, type_name: String, name: String = "") raises -> Int:
        if self.kind != "map":
            raise Error("type set on a non-map root")
        var owner = self._open_event()
        var created: Int
        try:
            created = self.store.local_map_set_type(key, type_name, name=name)
        finally:
            self._close_event(owner)
        return created

    def nested_insert_type(
        mut self, parent_client: Int, parent_clock: Int, index: Int, type_name: String, name: String = "",
    ) raises -> Int:
        var owner = self._open_event()
        var created: Int
        try:
            created = self.store.nested_insert_type(parent_client, parent_clock, index, type_name, name=name)
        finally:
            self._close_event(owner)
        return created

    def nested_map_set_type(
        mut self, parent_client: Int, parent_clock: Int, key: String, type_name: String, name: String = "",
    ) raises -> Int:
        var owner = self._open_event()
        var created: Int
        try:
            created = self.store.nested_map_set_type(parent_client, parent_clock, key, type_name, name=name)
        finally:
            self._close_event(owner)
        return created

    def nested_map_set(mut self, parent_client: Int, parent_clock: Int, key: String, value: AnyValue) raises:
        var owner = self._open_event()
        try:
            self.store.nested_map_set(parent_client, parent_clock, key, value)
        finally:
            self._close_event(owner)

    def nested_map_get(self, parent_client: Int, parent_clock: Int, key: String) raises -> AnyValue:
        return self.store.nested_map_get(parent_client, parent_clock, key)

    def nested_map_has(self, parent_client: Int, parent_clock: Int, key: String) raises -> Bool:
        return self.store.nested_map_has(parent_client, parent_clock, key)

    def nested_map_delete(mut self, parent_client: Int, parent_clock: Int, key: String) raises:
        var owner = self._open_event()
        try:
            self.store.nested_map_delete(parent_client, parent_clock, key)
        finally:
            self._close_event(owner)

    def nested_insert_any(
        mut self,
        parent_client: Int,
        parent_clock: Int,
        index: Int,
        values: List[AnyValue],
    ) raises:
        var owner = self._open_event()
        try:
            self.store.nested_insert_any(parent_client, parent_clock, index, values)
        finally:
            self._close_event(owner)

    def nested_insert_bytes(
        mut self, parent_client: Int, parent_clock: Int, index: Int, data: List[UInt8],
    ) raises:
        var owner = self._open_event()
        try:
            self.store.nested_insert_bytes(parent_client, parent_clock, index, data)
        finally:
            self._close_event(owner)

    def nested_get_any(self, parent_client: Int, parent_clock: Int, index: Int) raises -> AnyValue:
        return self.store.nested_get_any(parent_client, parent_clock, index)

    def nested_any_length(self, parent_client: Int, parent_clock: Int) raises -> Int:
        return self.store.nested_any_length(parent_client, parent_clock)

    def nested_insert(mut self, parent_client: Int, parent_clock: Int, index: Int, text: String) raises:
        var owner = self._open_event()
        try:
            self.store.nested_insert(parent_client, parent_clock, index, text)
        finally:
            self._close_event(owner)

    def nested_delete(
        mut self, parent_client: Int, parent_clock: Int, index: Int, length: Int,
    ) raises:
        var owner = self._open_event()
        try:
            self.store.nested_delete(parent_client, parent_clock, index, length)
        finally:
            self._close_event(owner)

    def nested_text_length(self, parent_client: Int, parent_clock: Int) raises -> Int:
        return self.store.nested_text_length(parent_client, parent_clock)

    def nested_format_range(
        mut self, parent_client: Int, parent_clock: Int,
        index: Int, length: Int, key: String, json: String,
    ) raises:
        var owner = self._open_event()
        try:
            self.store.nested_format_range(parent_client, parent_clock, index, length, key, json)
        finally:
            self._close_event(owner)

    def nested_to_string(self, parent_client: Int, parent_clock: Int) raises -> String:
        return self.store.nested_to_string(parent_client, parent_clock)

    def map_delete(mut self, key: String) raises:
        if self.kind != "map":
            raise Error("map delete on a non-map root")
        var owner = self._open_event()
        try:
            self.store.local_map_delete(key)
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
        if self.kind == "xml":
            return self.store.xml_to_string()
        raise Error("unsupported root kind")

    def to_json_all(mut self) raises -> String:
        """Project all bound roots. Wire updates alone do not specify root kinds."""
        var selected = self.store.root
        var kind = self.kind
        var names = List[String]()
        for name in self._root_kinds:
            names.append(name)
        var order = _object_key_order(names)
        var result = String("{")
        try:
            for index in range(len(order)):
                var key = names[order[index]]
                var value_kind = self._root_kinds.get(key, String())
                self.select_root(key, value_kind)
                if index > 0:
                    result += ","
                result += _json_string(key) + ":"
                var value = self.to_json()
                if value_kind == "text" or value_kind == "xml":
                    value = _json_string(value)
                result += value
        finally:
            self.select_root(selected, kind)
        return result + "}"

    def array_get(self, index: Int, target: Optional[Target] = None) raises -> SnapshotValue:
        var scope = _collection_target(self, "array", target)
        if index >= 0:
            var values = _array_range(self, scope, index, 1)
            if len(values) > 0:
                return values[0]
        return SnapshotValue(any_undefined())

    def array_slice(
        self, start: Int = 0, end: Optional[Int] = None, target: Optional[Target] = None,
    ) raises -> List[SnapshotValue]:
        """Detached array values with references to nested types and child documents."""
        var scope = _collection_target(self, "array", target)
        var size = _position_length(self, scope)
        var first = max(0, size + start) if start < 0 else min(size, start)
        var stop = end.value() if end else size
        stop = max(0, size + stop) if stop < 0 else min(size, stop)
        return _array_range(self, scope, first, max(0, stop - first))

    def array_splice(
        mut self, index: Int, count: Int, values: List[AnyValue], target: Optional[Target] = None,
    ) raises -> List[SnapshotValue]:
        """Replace a validated range in one transaction. Return the removed values."""
        var scope = _collection_target(self, "array", target)
        var size = _position_length(self, scope)
        if index < 0 or index > size or count < 0 or count > size - index:
            raise Error("array splice range")
        var removed = _array_range(self, scope, index, count)
        self._array_edit(scope, index, count, values, False)
        return removed^

    def array_push(mut self, values: List[AnyValue], target: Optional[Target] = None) raises:
        var scope = _collection_target(self, "array", target)
        self._array_edit(scope, 0, 0, values, True)

    def array_unshift(mut self, values: List[AnyValue], target: Optional[Target] = None) raises:
        var scope = _collection_target(self, "array", target)
        self._array_edit(scope, 0, 0, values, False)

    def _array_edit(mut self, scope: Target, index: Int, count: Int, values: List[AnyValue], append: Bool) raises:
        # Encode before deleting. Each top-level Uint8Array is ContentBinary.
        var chunks = List[String]()
        var widths = List[Int]()
        var run = List[AnyValue]()
        for i in range(len(values) + 1):
            if i < len(values) and values[i].tag != 116:
                run.append(values[i])
                continue
            if len(run) > 0:
                chunks.append(encode_any_payload(run))
                widths.append(len(run))
                run.clear()
            if i < len(values):
                chunks.append(bytes_payload(any_bytes_data(values[i])))
                widths.append(0)
        var previous = self.store.root
        var owner = self._open_event()
        try:
            self.store.select_root(scope.root)
            if count > 0:
                self.store.local_delete(index, count, parent_client=scope.client, parent_clock=scope.clock)
            var at = index
            for i in range(len(chunks)):
                var width = max(1, widths[i])
                self.store._insert_payload(scope.client, scope.clock, at, 3 if widths[i] == 0 else 8, width, chunks[i], append)
                at += width
        finally:
            self.store.select_root(previous)
            self._close_event(owner)

    def map_put(mut self, key: String, value: AnyValue, target: Optional[Target] = None) raises:
        """Set a Y.Map value, using ContentBinary for a top-level byte buffer."""
        var scope = _collection_target(self, "map", target)
        self._put_key(scope, key, value)

    def set_attribute(mut self, key: String, value: AnyValue, target: Optional[Target] = None) raises:
        """Set a whole-text or XML element property, independent of inline marks."""
        var scope = _attribute_target(self, target)
        self._put_key(scope, key, value)

    def remove_attribute(mut self, key: String, target: Optional[Target] = None) raises:
        var scope = _attribute_target(self, target)
        var owner = self._open_event()
        try:
            var loc = self.store._map_rightmost(scope.root, key, scope.client, scope.clock)
            if loc.client_index >= 0 and not self.store._get(loc).deleted:
                self.store._mark_deleted(loc)
                self.store._merge_pass()
        finally:
            self._close_event(owner)

    def get_attribute(self, key: String, target: Optional[Target] = None) raises -> SnapshotValue:
        return self._key_value(_attribute_target(self, target), key)

    def get_attributes(self, target: Optional[Target] = None) raises -> Dict[String, SnapshotValue]:
        return type_map_get_all_snapshot(self, snapshot(self), _attribute_target(self, target))

    def _put_key(mut self, scope: Target, key: String, value: AnyValue) raises:
        var previous = self.store.root
        var owner = self._open_event()
        try:
            self.store.select_root(scope.root)
            if value.tag == 116:
                self.store._set_key_payload(scope.client, scope.clock, key, 3, bytes_payload(any_bytes_data(value)))
            else:
                self.store._set_key_payload(scope.client, scope.clock, key, 8, encode_any_payload([value]))
        finally:
            self.store.select_root(previous)
            self._close_event(owner)

    def map_entries(self, target: Optional[Target] = None) raises -> Dict[String, SnapshotValue]:
        var scope = _collection_target(self, "map", target)
        return type_map_get_all_snapshot(self, snapshot(self), scope)

    def map_value(self, key: String, target: Optional[Target] = None) raises -> SnapshotValue:
        var scope = _collection_target(self, "map", target)
        return self._key_value(scope, key)

    def _key_value(self, scope: Target, key: String) raises -> SnapshotValue:
        var loc = self.store._map_rightmost(scope.root, key, scope.client, scope.clock)
        if loc.client_index >= 0:
            var item = self.store._get(loc)
            if not item.deleted:
                return _snapshot_value(self, item, item.length - 1)
        return SnapshotValue(any_undefined())

    def map_keys(self, target: Optional[Target] = None) raises -> List[String]:
        var scope = _collection_target(self, "map", target)
        var result = List[String]()
        for key in self.store._root_map_keys(scope.client, scope.clock, scope.root):
            var loc = self.store._map_rightmost(scope.root, key, scope.client, scope.clock)
            if loc.client_index >= 0 and not self.store._get(loc).deleted:
                result.append(key)
        return result^

    def map_size(self, target: Optional[Target] = None) raises -> Int:
        return len(self.map_keys(target))

    def map_clear(mut self, target: Optional[Target] = None) raises:
        var scope = _collection_target(self, "map", target)
        var keys = self.map_keys(scope)
        var previous = self.store.root
        var owner = self._open_event()
        try:
            self.store.select_root(scope.root)
            for key in keys:
                if scope.is_root():
                    self.store.local_map_delete(key)
                else:
                    self.store.nested_map_delete(scope.client, scope.clock, key)
        finally:
            self.store.select_root(previous)
            self._close_event(owner)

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

    def encode_update(self) raises -> List[UInt8]:
        return self.store.encode_update()

    def encode_update_v2(self) raises -> List[UInt8]:
        if self.kind != "text" and self.kind != "array" and self.kind != "map" and self.kind != "xml":
            raise Error("update v2 is not implemented")
        return self.store.encode_update_v2()

    def encode_diff(self, state_vector: List[UInt8]) raises -> List[UInt8]:
        return self.store.encode_diff(state_vector)

    def encode_diff_v2(self, state_vector: List[UInt8]) raises -> List[UInt8]:
        if self.kind != "text" and self.kind != "array" and self.kind != "map" and self.kind != "xml":
            raise Error("update v2 is not implemented")
        return self.store.encode_diff_v2(state_vector)

    def encode_state_vector(self) raises -> List[UInt8]:
        return self.store.encode_state_vector()

    def apply_update(mut self, data: List[UInt8], origin: Optional[String] = None, *, origin_token: Optional[OriginToken] = None) raises:
        var owner = self._open_event(False, origin, origin_token=origin_token)
        try:
            self.store.apply_update(data)
        finally:
            self._close_event(owner)

    def apply_update_v2(mut self, data: List[UInt8], origin: Optional[String] = None, *, origin_token: Optional[OriginToken] = None) raises:
        var owner = self._open_event(False, origin, origin_token=origin_token)
        try:
            self.store.apply_update_v2(data)
        finally:
            self._close_event(owner)

    def _repair_user_mapping(mut self) raises:
        if not self._permanent_users.replacement(self.store):
            return
        var owner = self._open_event()
        try:
            self._permanent_users.repair(self.store)
        finally:
            self._close_event(owner)

    def _activate_manager(mut self, index: Int):
        # The selected history lives in doc.undo for the legacy single-manager
        # API. Its slot is empty. Moving the two owners never copies history.
        if index != self._undo_index:
            _exchange_history(self.undo, self._undo_slots[self._undo_index])
            _exchange_history(self.undo, self._undo_slots[index])
            self._undo_index = index

    def _manager_slot(self, name: String) -> Int:
        if self.undo.name == name:
            return self._undo_index
        for index in range(len(self._undo_slots)):
            if index != self._undo_index and self._undo_slots[index].name == name:
                return index
        return -1

    def _finish_managers(mut self, destroy: Bool) raises:
        # Keep notification order stable across changes of the selected manager.
        # A failed callback must not skip another manager's capture before GC.
        var selected = self._undo_index
        var failure: Optional[String] = None
        for index in range(max(1, len(self._undo_slots))):
            self._activate_manager(index)
            try:
                if destroy:
                    destroy_undo(self)
                else:
                    self._capture_transaction()
                    self._flush_undo_events()
            except e:
                failure = String(e)
        # Each fallible call above is caught inside the loop. Restore the
        # caller's selection before propagating any saved callback failure.
        self._activate_manager(selected)
        if failure:
            raise Error(failure.value())

    def _history_retention(self, deletions: DeleteSet) raises -> DeleteSet:
        var retained = DeleteSet()
        var spans = self._deletion_spans(deletions)
        for span in spans:
            var block = self.store._get(self.store._must_contain(span.client, span.clock))
            if block.kind < 2 or not self._in_undo_scope(block):
                continue
            retained.add(span.client, span.clock, span.length)
            var client = block.parent_client
            var clock = block.parent_clock
            var walk_count = 0
            while client >= 0:
                var parent = self.store._get(self.store._must_start(client, clock))
                retained.add(client, clock, 1)
                client = parent.parent_client
                clock = parent.parent_clock
                walk_count += 1
                if walk_count > 1000000:
                    raise Error("cyclic undo retention")
        retained.sort_and_merge()
        return retained^

    def _set_undo_descendants(mut self, parent_client: Int, parent_clock: Int, keep: Bool, depth: Int = 0) raises:
        if depth > 1000:
            raise Error("undo retention depth")
        for client_index in range(len(self.store.blocks)):
            for block_index in range(len(self.store.blocks[client_index])):
                var block = self.store.blocks[client_index][block_index]
                if block.parent_client != parent_client or block.parent_clock != parent_clock:
                    continue
                if block.kind == 7:
                    self._set_undo_descendants(block.client, block.clock, keep, depth + 1)
                block.keep = keep
                self.store.blocks[client_index][block_index] = block

    def _set_undo_keep(mut self, retained: DeleteSet, keep: Bool) raises:
        var spans = self._deletion_spans(retained)
        for span in spans:
            var loc = self.store._must_contain(span.client, span.clock)
            var block = self.store._get(loc)
            if block.kind < 2:
                continue
            if block.clock < span.clock:
                loc = self.store._split(loc, span.clock - block.clock)
                block = self.store._get(loc)
            if block.length > span.length:
                _ = self.store._split(loc, span.length)
                block = self.store._get(loc)
            if block.kind == 7 and (not keep or block.deleted):
                self._set_undo_descendants(block.client, block.clock, keep)
            block.keep = keep
            self.store._set(loc, block)

    def _refresh_undo_retention(mut self) raises:
        var previous = _copy_delete_set(self.undo.retained)
        var baseline = _copy_delete_set(self._baseline_kept)
        self._set_undo_keep(previous, False)
        var retained = DeleteSet()
        for index in range(len(self.undo.undo_stack)):
            retained = merge_delete_sets(retained, self.undo.undo_stack[index].retained)
        for index in range(len(self.undo.redo_stack)):
            retained = merge_delete_sets(retained, self.undo.redo_stack[index].retained)
        self._set_undo_keep(retained, True)
        # Removing a retained ancestor clears descendant flags. Reinstate
        # overlapping claims from every other history before allowing GC.
        for i in range(len(self._undo_slots)):
            if self._undo_slots[i].attached:
                baseline = merge_delete_sets(baseline, self._undo_slots[i].retained)
        self._set_undo_keep(baseline, True)
        self.undo.retained = retained^

    def _queue_undo_item(mut self, kind: String, stack: String, index: Int, meta: Dict[String, String], manager_origin: Bool = False):
        var event = UndoEvent(kind, stack, manager_origin)
        if not manager_origin:
            event.has_origin = self._transaction.has_origin
            event.origin = self._transaction.origin
            event.origin_token = self._transaction.origin_token
        self.undo.notifications.append(_UndoNotification(event^, index, meta.copy()))

    def _record_parents(mut self, target: Target) raises:
        # Yjs populates changedParentTypes as each direct event is dispatched.
        var scope = target
        while scope not in self._transaction.changed_parents:
            self._transaction.changed_parents.append(scope)
            if scope.is_root():
                break
            var item = self.store._get(self.store._must_start(scope.client, scope.clock))
            scope = Target(scope.root, item.parent_client, item.parent_clock)

    def _flush_undo_events(mut self) raises:
        try:
            while len(self.undo.notifications) > 0:
                var notification = self.undo.notifications.pop(0)
                notification.event.manager_name = self.undo.name
                if notification.event.kind == UNDO_STACK_ITEM_ADDED or notification.event.kind == UNDO_STACK_ITEM_UPDATED or notification.event.kind == UNDO_STACK_ITEM_POPPED:
                    notification.event.changed = self._transaction.changed_parents.copy()
                var meta = notification.meta.copy()
                try:
                    for sub in self.undo.observers:
                        sub.callback(notification.event, meta)
                finally:
                    if notification.stack_index >= 0:
                        if notification.event.stack == UNDO_STACK and notification.stack_index < len(self.undo.undo_stack):
                            self.undo.undo_stack[notification.stack_index].meta = meta^
                        elif notification.event.stack == REDO_STACK and notification.stack_index < len(self.undo.redo_stack):
                            self.undo.redo_stack[notification.stack_index].meta = meta^
        finally:
            # A failed callback must not replay another transaction's notices.
            self.undo.notifications.clear()

    def _clear_undo_history(mut self, clear_undo_stack: Bool, clear_redo_stack: Bool) raises:
        if not ((clear_undo_stack and len(self.undo.undo_stack) > 0) or (clear_redo_stack and len(self.undo.redo_stack) > 0)):
            return
        if clear_undo_stack:
            self.undo.undo_stack = List[_UndoItem]()
        if clear_redo_stack:
            self.undo.redo_stack = List[_UndoItem]()
        self._refresh_undo_retention()
        var event = UndoEvent(UNDO_STACK_CLEARED)
        event.undo_stack_cleared = clear_undo_stack
        event.redo_stack_cleared = clear_redo_stack
        self.undo.notifications.append(_UndoNotification(event^, -1, Dict[String, String]()))

    def _parent_in_undo_scope(self, root: String, parent_client: Int, parent_clock: Int) raises -> Bool:
        if self.undo.all_roots:
            return True
        for scope in self.undo.scopes:
            if scope.is_root():
                if root == scope.root:
                    return True
                continue
            var wanted = _follow_position_item(self, scope.client, scope.clock, True)
            var client = parent_client
            var clock = parent_clock
            var walk_count = 0
            while client >= 0:
                var parent = self.store._get(self.store._must_start(client, clock))
                var followed = _follow_position_item(self, client, clock, True)
                if followed.client == wanted.client and followed.clock == wanted.clock:
                    return True
                client = parent.parent_client
                clock = parent.parent_clock
                walk_count += 1
                if walk_count > 1000000:
                    raise Error("cyclic undo scope")
        return False

    def _in_undo_scope(self, block: Block) raises -> Bool:
        return self._parent_in_undo_scope(self._root_of(block), block.parent_client, block.parent_clock)

    def _capture_transaction(mut self) raises:
        if not self.undo.attached:
            return
        if not self.undo.capture_transaction(self._transaction):
            # _invert staged the inverse to protect its items until we had
            # the complete transaction. Keep the pop, discard only the new
            # inverse and its pending added notification.
            if self._transaction.manager_origin and self._transaction.manager_name == self.undo.name:
                for index in range(len(self.undo.notifications)):
                    if self.undo.notifications[index].event.manager_origin and self.undo.notifications[index].event.kind == UNDO_STACK_ITEM_ADDED:
                        if self.undo.notifications[index].event.stack == REDO_STACK:
                            _ = self._take_redo()
                        else:
                            _ = self._take_undo()
                        _ = self.undo.notifications.pop(index)
                        self._refresh_undo_retention()
                        break
            return
        if self._transaction.manager_origin:
            # The active manager staged its inverse in _invert. Other
            # histories do not track a manager as an originless local edit.
            return
        if self._transaction.origin_token:
            var tracked = False
            for token in self.undo.tracked_tokens:
                if self._transaction.origin_token.value().matches(token):
                    tracked = True
                    break
            if not tracked:
                return
        elif self._transaction.has_origin:
            var tracked = False
            for origin in self.undo.tracked_origins:
                if origin == self._transaction.origin:
                    tracked = True
                    break
            if not tracked:
                return
        elif not self.undo.track_no_origin or (not self._transaction.local and not self.undo.track_remote):
            return
        var relevant = self.undo.all_roots
        for target in self._transaction.changed:
            if self._parent_in_undo_scope(target.root, target.client, target.clock):
                relevant = True
                break
        if not relevant:
            return
        # Retain complete transactions. Scope additions also apply to history.
        var insertions = DeleteSet()
        var deletions = DeleteSet()
        for entry in self._transaction.after_clients:
            var before = self._before_clock(entry.client)
            if entry.clock > before:
                insertions.add(entry.client, before, entry.clock - before)
        for span in self._transaction.deletes:
            deletions.add(span.client, span.clock, span.length)
        self._capture(insertions^, deletions^)

    def _capture(mut self, var insertions: DeleteSet, var deletions: DeleteSet) raises:
        insertions.sort_and_merge()
        deletions.sort_and_merge()
        if insertions.client_count() == 0 and deletions.client_count() == 0:
            return
        var retained = self._history_retention(deletions)
        var now_ms = self.undo.manual_time_ms
        if not self.undo.use_manual_clock:
            now_ms = perf_counter_ns() // _NANOSECONDS_PER_MILLISECOND
        var elapsed_ms = now_ms - self.undo.last_capture_ms
        self._clear_undo_history(False, True)
        var event_kind = String(UNDO_STACK_ITEM_ADDED)
        if len(self.undo.undo_stack) > 0 and self.undo.capturing and elapsed_ms >= 0 and elapsed_ms < self.undo.capture_timeout_ms:
            var last = self._take_undo()
            last.insertions = merge_delete_sets(last.insertions, insertions)
            last.deletions = merge_delete_sets(last.deletions, deletions)
            last.retained = merge_delete_sets(last.retained, retained)
            self.undo.undo_stack.append(last^)
            event_kind = UNDO_STACK_ITEM_UPDATED
        else:
            var item = _UndoItem(deletions^, insertions^)
            item.retained = retained^
            self.undo.undo_stack.append(item^)
        self._refresh_undo_retention()
        self.undo.capturing = True
        self.undo.last_capture_ms = now_ms
        var index = len(self.undo.undo_stack) - 1
        var meta = self.undo.undo_stack[index].meta.copy()
        self._queue_undo_item(event_kind, UNDO_STACK, index, meta)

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
                var walk_count = 0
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
                    walk_count += 1
                    if walk_count > 1000000:
                        raise Error("undo span")
        return spans^

    def _redo_spans(mut self, insertions: DeleteSet, spans: List[_Span]) raises:
        var replaceable = DeleteSet()
        var prepared = False
        for index in range(len(spans)):
            var span = spans[index]
            if insertions.is_deleted(ID(span.client, span.clock)):
                continue
            var block = self.store._get(self.store._must_contain(span.client, span.clock))
            if block.kind == 0 or not self._in_undo_scope(block):
                continue
            if block.has_parent_sub and not prepared:
                # Map entries shadowed by other undo/redo history can be
                # traversed. An unrelated peer write still blocks replay.
                replaceable = _copy_delete_set(insertions)
                for i in range(len(self.undo.undo_stack)):
                    replaceable = merge_delete_sets(replaceable, self.undo.undo_stack[i].deletions)
                for i in range(len(self.undo.redo_stack)):
                    replaceable = merge_delete_sets(replaceable, self.undo.redo_stack[i].deletions)
                prepared = True
            _ = self.store.redo_text(span.client, span.clock, span.length, replaceable, self.undo.ignore_remote_map_changes)

    def _delete_spans(mut self, spans: List[_Span]) raises:
        var index = len(spans)
        while index > 0:
            index -= 1
            var span = spans[index]
            var followed = self.store.follow_redone(span.client, span.clock)
            var loc = self.store._clean_start(followed.client, followed.clock)
            var block = self.store._get(loc)
            if block.deleted or block.kind < 2 or not self._in_undo_scope(block):
                continue
            if block.length > span.length:
                _ = self.store._split(loc, span.length)
                block = self.store._get(loc)
            if self.undo.delete_filter(block):
                self.store.delete_kept(followed.client, followed.clock, block.length)

    def _invert(mut self, var item: _UndoItem, to_redo: Bool) raises -> Bool:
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
            return False
        var retained = merge_delete_sets(item.retained, self._history_retention(deletions))
        retained = merge_delete_sets(retained, self._history_retention(insertions))
        var inverse = _UndoItem(deletions^, insertions^)
        inverse.retained = retained^
        var added_stack = String(UNDO_STACK)
        var popped_stack = String(REDO_STACK)
        var index = len(self.undo.undo_stack)
        if to_redo:
            added_stack = REDO_STACK
            popped_stack = UNDO_STACK
            index = len(self.undo.redo_stack)
            self.undo.redo_stack.append(inverse^)
        else:
            self.undo.undo_stack.append(inverse^)
        self._refresh_undo_retention()
        self._queue_undo_item(UNDO_STACK_ITEM_ADDED, added_stack, index, Dict[String, String](), True)
        self._queue_undo_item(UNDO_STACK_ITEM_POPPED, popped_stack, -1, item.meta, True)
        return True

    def _pop_undo(mut self, from_redo: Bool) raises:
        self.undo.capturing = False
        while True:
            if from_redo:
                if len(self.undo.redo_stack) == 0:
                    return
                var item = self._take_redo()
                if self._invert(item^, False):
                    return
                self._refresh_undo_retention()
            else:
                if len(self.undo.undo_stack) == 0:
                    return
                var item = self._take_undo()
                if self._invert(item^, True):
                    return
                self._refresh_undo_retention()

    def _before_clock(self, client: Int) -> Int:
        for index in range(len(self.event_clients)):
            if self.event_clients[index] == client:
                return self.event_clocks[index]
        return 0

    def _open_event(mut self, local: Bool = True, origin: Optional[String] = None, *, origin_token: Optional[OriginToken] = None) raises -> Bool:
        if origin and origin_token:
            raise Error("specify a string origin or an identity token")
        if self.event_depth > 0:
            # readUpdate forces the enclosing transaction remote while
            # retaining its origin, even inside a local transact callback.
            self._event_local = self._event_local and local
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
        self._event_local = local
        self._event_origin = origin
        self._event_token = origin_token
        self._event_manager = None
        if self.undo.performing:
            self._event_manager = self.undo.name
        self._event_meta.clear()
        self._lazy_children.clear()
        self._child_events = DocEvent(SUBDOCS, self.guid)
        if len(self._transaction_observers) > 0:
            var txn = Transaction()
            txn.local = local
            txn.manager_origin = Bool(self._event_manager)
            if self._event_manager:
                txn.manager_name = self._event_manager.value()
            if self._event_token:
                txn.has_origin = True
                txn.origin_token = self._event_token
                txn.origin = self._event_token.value().label
            elif origin:
                txn.has_origin = True
                txn.origin = origin.value()
            txn.before_clients = decode_state_vector(self.encode_state_vector())
            for sub in self._transaction_observers:
                var meta = txn.meta.copy()
                sub.callback(BEFORE_TRANSACTION, txn, meta)
                txn.meta = meta^
            self._event_meta = txn.meta.copy()
        self.store._transaction_items.clear()
        self.store.defer_merge = True
        self.event_depth = 1
        return True

    def _read_event_delta(mut self, mut event: Event) raises:
        # YTextEvent.delta is lazy in JS. Reading it runs a transaction once,
        # even if it found no redundant formatting to delete.
        if event._delta_read or _target_kind(self, event.target) != "text":
            return
        event._delta_read = True
        var outer = _EventFrame(self, False)
        self._in_observer = True
        try:
            var owner = self._open_event()
            try:
                for marker in event._redundant_marks:
                    var loc = self.store._must_start(marker.client, marker.clock)
                    self.store._mark_deleted(loc)
            finally:
                self._close_event(owner, explicit=True)
        finally:
            self._in_observer = False
            outer^.restore(self)

    def _format_cleanup_tasks(self) raises -> List[_FormatCleanupTask]:
        var tasks = List[_FormatCleanupTask]()
        for at in range(len(self._transaction.changed)):
            var target = self._transaction.changed[at]
            if target.root not in self._root_kinds or _target_kind(self, target) != "text":
                continue
            var has_format = False
            var full = False
            var gaps = List[StateClock]()
            var next = _position_head(self, target)
            while next.client >= 0:
                var block = self.store._get(self.store._must_start(next.client, next.clock))
                if block.kind == 6:
                    has_format = True
                    if (not block.deleted and _item_added(self, block)) or _item_deleted_now(self, block):
                        full = True
                elif block.kind > 1 and _item_deleted_now(self, block):
                    gaps.append(StateClock(block.client, block.clock))
                next = StateClock(block.right_client, block.right_clock)
            if full:
                tasks.append(_FormatCleanupTask(target, True))
            elif has_format:
                for gap in gaps:
                    tasks.append(_FormatCleanupTask(target, False, gap.client, gap.clock))
        return tasks^

    def _replay_format_cleanup(mut self, tasks: List[_FormatCleanupTask]) raises:
        if len(tasks) == 0:
            return
        var owner = self._open_event()
        try:
            for task in tasks:
                if task.full:
                    var head = _position_head(self, task.target)
                    _ = self.store.cleanup_ytext_from(head.client, head.clock)
                else:
                    _ = self.store.cleanup_ytext_gap_at(task.client, task.clock)
        finally:
            self._close_event(owner)

    def _close_event(mut self, owner: Bool, explicit: Bool = False) raises:
        if not owner:
            if self.event_depth > 0:
                self.event_depth -= 1
            return
        if self._in_observer:
            var queued = _EventFrame(self, explicit)
            self.event_depth = 0
            queued.added = self.store.delete_delta(_copy_delete_set(queued.before))
            self._pending_events.append(queued^)
            return
        var added = self.store.delete_delta(_copy_delete_set(self.event_deletes))
        var failure: Optional[String] = None
        try:
            self._deliver_event(explicit, added^)
        except e:
            failure = String(e)
        # Iterative FIFO delivery also drains edits made by later observers.
        while len(self._pending_events) > 0:
            var frame = self._pending_events.pop(0)
            var is_explicit = frame.explicit
            var delta = frame.added^
            frame.added = DeleteSet()
            frame^.restore(self)
            self.event_depth = 1
            try:
                self._deliver_event(is_explicit, delta^)
            except e:
                failure = String(e)
        if failure:
            raise Error(failure.value())

    def _deliver_event(mut self, explicit: Bool, var added: DeleteSet) raises:
        var local = self._event_local
        var origin = self._event_origin
        var subdocs = DocEvent(SUBDOCS, self.guid)
        var observer_error: Optional[String] = None
        var notify_cleanup = False
        var notify_updates = False
        var format_cleanup = List[_FormatCleanupTask]()
        var user_epoch = self._user_epoch
        var should_record = self.event_depth > 0
        self.event_depth = 0
        try:
            if not should_record:
                return
            var txn = Transaction()
            txn.meta = self._event_meta.copy()
            txn.manager_origin = Bool(self._event_manager)
            if self._event_manager:
                txn.manager_name = self._event_manager.value()
            txn.local = local
            if self._event_token:
                txn.has_origin = True
                txn.origin_token = self._event_token
                txn.origin = self._event_token.value().label
            elif origin:
                txn.has_origin = True
                txn.origin = origin.value()
            var before = List[StateClock]()
            for index in range(len(self.event_clients)):
                if self.event_clocks[index] > 0:
                    before.append(StateClock(self.event_clients[index], self.event_clocks[index]))
            txn.before_clients = decode_state_vector(encode_state_clocks(before))
            if local and len(added.clients) > 0:
                self._note_mapped_delete(added)
            txn.after_clients = decode_state_vector(self.encode_state_vector())
            txn.deletes = _delete_ranges(added)
            for id in self.store._transaction_items:
                var block = self.store._get(self.store._must_contain(id.client, id.clock))
                if block.kind == 0:
                    continue
                if block.parent_client >= 0:
                    # New descendants are already included in the parent's insertion.
                    if block.parent_clock >= self._before_clock(block.parent_client):
                        continue
                    if self.store.clock_is_deleted(block.parent_client, block.parent_clock):
                        continue
                var target = Target(self._root_of(block), block.parent_client, block.parent_clock)
                if block.has_parent_sub:
                    txn._add_target(target, block.parent_sub)
                else:
                    txn._add_target(target)
            if local and not self._defer_deletes and len(txn.deletes) > 0 and self._permanent_users.writer != "" and self._user_filter(txn, added):
                var recorded = self._permanent_users.record(self.store, added)
                if recorded:
                    var child = recorded.value()
                    if child.clock < self._before_clock(child.client):
                        txn._add_target(Target(self._permanent_users.root, child.client, child.clock))
                    txn.after_clients = decode_state_vector(self.encode_state_vector())
            if not explicit and len(self._transaction_observers) == 0 and len(txn.deletes) == 0 and len(txn.changed) == 0:
                var advanced = False
                for entry in txn.after_clients:
                    if entry.clock != self._before_clock(entry.client):
                        advanced = True
                        break
                if not advanced:
                    return
            if self._automatic_id and not local and self.store.state(self.store.client_id) > self._before_clock(self.store.client_id):
                # A peer wrote a previously unseen clock in our namespace.
                # Never allocate the next local clock under that ID.
                self._renew_id()
            self._transaction = txn^
            notify_updates = len(self._update_observers) > 0
            subdocs = self._sync_subdocs(local)
            notify_cleanup = len(self._transaction_observers) > 0
            self._emit_phase(BEFORE_OBSERVER_CALLS)
            var events = List[Event]()
            for at in range(len(self._transaction.changed)):
                var target = self._transaction.changed[at]
                self._record_parents(target)
                if target.root not in self._root_kinds:
                    continue
                var keys = Dict[String, KeyChange]()
                var text_ops = List[TextChange]()
                var redundant = List[ID]()
                var payload = _event_payload(self, target, keys, text_ops, redundant)
                if target.is_root() or self._root_kinds[target.root] == "xml":
                    self._root_events[target.root] = payload
                if len(self._observers) + len(self._deep_observers) == 0:
                    continue
                var event = Event(target, target, "[]", payload)
                event.keys = keys^
                event.text_delta = text_ops^
                event._redundant_marks = redundant^
                event.keys_changed = self._transaction.keys_changed(target)
                event.child_list_changed = self._transaction.child_list_changed(target)
                _sequence_changes(self, event)
                # A listener may unsubscribe or subscribe during dispatch.
                var listeners = self._observers.copy()
                for sub in listeners:
                    if _retarget(self, event, sub.target, sub.deep):
                        var meta = self._transaction.meta.copy()
                        try:
                            if sub.read_delta:
                                self._read_event_delta(event)
                            if sub.edit:
                                var snapshot = last_transaction(self)
                                var outer = _EventFrame(self, False)
                                self._in_observer = True
                                try:
                                    sub.edit.value()(self, event, snapshot, meta)
                                finally:
                                    self._in_observer = False
                                    outer^.restore(self)
                            else:
                                sub.callback(event, self._transaction, meta)
                        except e:
                            observer_error = String(e)
                        finally:
                            self._transaction.meta = meta^
                if len(self._deep_observers) > 0:
                    events.append(event^)
            if len(self._deep_observers) > 0:
                var scopes = self._transaction.changed_parents.copy()
                var subscribers = self._deep_observers.copy()
                for scope in scopes:
                    for sub in subscribers:
                        if sub.target != scope:
                            continue
                        var batch = List[Event]()
                        for index in range(len(events)):
                            if _retarget(self, events[index], sub.target, True):
                                if sub.read_delta:
                                    self._read_event_delta(events[index])
                                var pos = len(batch)
                                while pos > 0 and batch[pos - 1].depth > events[index].depth:
                                    pos -= 1
                                batch.insert(pos, events[index])
                        if len(batch) > 0:
                            var meta = self._transaction.meta.copy()
                            try:
                                sub.callback(batch, self._transaction, meta)
                            except e:
                                observer_error = String(e)
                            finally:
                                self._transaction.meta = meta^
            # Like Yjs's afterTransaction listener, the capture filter can
            # inspect changed parents and metadata left by observers.
            try:
                self._finish_managers(False)
            except e:
                observer_error = String(e)
            self._emit_phase(AFTER_TRANSACTION)
            if local and self._defer_deletes and self._permanent_users.writer != "" and user_epoch == self._user_epoch and len(self._transaction.deletes) > 0:
                self._pending_deletes.append(self._transaction.copy())
            if not local:
                format_cleanup = self._format_cleanup_tasks()
        finally:
            # A queued event still needs its source blocks, including deleted
            # content. The last cleanup releases the entire batch.
            self.store.defer_merge = len(self._pending_events) > 0
            self.store._transaction_items.clear()
            if self._permanent_users.enabled:
                for changed in self._transaction.changed:
                    if changed.root == self._permanent_users.root:
                        self._permanent_users.observe(self.store, local)
                        if self._permanent_users.writer == "" and len(self._pending_deletes) > 0:
                            self._pending_deletes.clear()
                            self._user_epoch += 1
                        break
            if self.store.gc and should_record and not self.store.defer_merge:
                self.store.try_gc()
            self.store._merge_pass()
            if notify_cleanup:
                self._emit_phase(AFTER_TRANSACTION_CLEANUP)
            if notify_updates:
                self._emit_update()
            if len(subdocs.added) + len(subdocs.removed) + len(subdocs.loaded) > 0:
                self._emit_doc(subdocs)

        # Automatic maintenance is ordered behind edits already submitted
        # by observers, with no recursive delivery of pending callbacks.
        self._in_observer = len(self._pending_events) > 0
        try:
            self._replay_format_cleanup(format_cleanup)
            if not local:
                self._repair_user_mapping()
        finally:
            self._in_observer = False
        if observer_error:
            raise Error(observer_error.value())


def open_subdoc(child: Subdoc, client_id: Int, root: String = "text", kind: String = "text") raises -> Doc:
    return Doc(client_id, root, kind, gc=child.gc, guid=child.guid, collection_id=child.collection_id,
               meta=child.meta, auto_load=child.auto_load, should_load=child.should_load)


def _attach_child(
    mut parent: Doc, child: Doc, scope: Target, index: Int, key: Optional[String],
) raises:
    var opts = subdoc_options(child.store.gc, child.auto_load, child.meta)
    var payload = encode_any_payload([opts])
    var previous = parent.store.root
    var owner = parent._open_event()
    try:
        parent.store.select_root(scope.root)
        var clock = parent.store.state(parent.store.client_id)
        if key:
            parent.store._map_payload(scope.client, scope.clock, key.value(), 9, payload, child.guid)
        else:
            parent.store._insert_payload(scope.client, scope.clock, index, 9, 1, payload, text=child.guid)
        if not child.should_load:
            parent._lazy_children.append(ID(parent.store.client_id, clock))
    finally:
        parent.store.select_root(previous)
        parent._close_event(owner)


def insert_doc(mut parent: Doc, index: Int, child: Doc, target: Optional[Target] = None) raises:
    var scope = _collection_target(parent, "array", target)
    _attach_child(parent, child, scope, index, None)


def map_set_doc(mut parent: Doc, key: String, child: Doc, target: Optional[Target] = None) raises:
    var scope = _collection_target(parent, "map", target)
    _attach_child(parent, child, scope, 0, key)


def _sequence_changes(doc: Doc, mut event: Event) raises:
    # Capture sequence items before GC and merging. Map entries are represented
    # by key changes, and a transient insert followed by a delete cancels out.
    var kind = _target_kind(doc, event.target)
    if kind != "array" and kind != "xml":
        return
    var head = _position_head(doc, event.target)
    var client = head.client
    var clock = head.clock
    while client >= 0:
        var block = doc.store._get(doc.store._must_start(client, clock))
        client = block.right_client
        clock = block.right_clock
        var action = String(DELTA_RETAIN)
        if _item_added(doc, block):
            if block.deleted:
                continue
            event.added.append(block)
            action = DELTA_INSERT
        elif _item_deleted_now(doc, block):
            event.deleted.append(block)
            action = DELTA_DELETE
        elif block.deleted:
            continue
        if len(event.sequence_delta) == 0 or event.sequence_delta[len(event.sequence_delta) - 1].action != action:
            event.sequence_delta.append(SequenceChange(action))
        event.sequence_delta[len(event.sequence_delta) - 1].length += block.length
        if action == DELTA_INSERT:
            _append_snapshot_range(event.sequence_delta[len(event.sequence_delta) - 1].values, doc, block, 0, block.length)
    if len(event.sequence_delta) > 0 and event.sequence_delta[len(event.sequence_delta) - 1].action == DELTA_RETAIN:
        _ = event.sequence_delta.pop()


def _retarget(doc: Doc, mut event: Event, scope: Target, deep: Bool) raises -> Bool:
    if event.target.root != scope.root:
        return False
    var path = List[String]()
    var client = event.target.client
    var clock = event.target.clock
    while client != scope.client or clock != scope.clock:
        if not deep or client < 0:
            return False
        var block = doc.store._get(doc.store._must_start(client, clock))
        if block.has_parent_sub:
            path.append(_json_string(block.parent_sub))
        else:
            var index = 0
            var left = block.left_client
            var at = block.left_clock
            while left >= 0:
                var previous = doc.store._get(doc.store._must_start(left, at))
                if not previous.deleted and previous.kind != 6:
                    index += previous.length
                left = previous.left_client
                at = previous.left_clock
            path.append(_json_int(index))
        client = block.parent_client
        clock = block.parent_clock
    var result = String("[")
    for index in range(len(path)):
        if index > 0:
            result += ","
        result += path[len(path) - 1 - index]
    event.path = result + "]"
    event.current_target = scope
    event.depth = len(path)
    return True


def _require_target(doc: Doc, target: Target) raises -> String:
    if target.root not in doc._root_kinds:
        raise Error("unknown root")
    if target.is_root():
        if target.client != -1 or target.clock != 0:
            raise Error("invalid root target")
    else:
        var loc = doc.store._loc_start(target.client, target.clock)
        if loc.client_index < 0:
            raise Error("unknown nested target")
        var block = doc.store._get(loc)
        if block.kind != 7 or block.deleted or doc._root_of(block) != target.root:
            raise Error("invalid nested target")
    return _target_kind(doc, target)


def _target_kind(doc: Doc, target: Target) raises -> String:
    var kind = doc._root_kinds[target.root]
    if not target.is_root():
        var parent = doc.store._get(doc.store._must_start(target.client, target.clock))
        if parent.type_ref == 0:
            kind = "array"
        elif parent.type_ref == 1 or parent.type_ref == 5:
            kind = "map"
        elif parent.type_ref == 2 or parent.type_ref == 6:
            kind = "text"
        else:
            kind = "xml"
    return kind^


def _event_payload(
    doc: Doc, target: Target, mut changes: Dict[String, KeyChange], mut text_ops: List[TextChange], mut redundant: List[ID],
) raises -> String:
    var kind = _target_kind(doc, target)
    if kind == "text":
        if len(doc._transaction.keys_changed(target)):
            _ = _make_map_event(doc, target, changes)
        return _make_text_event(doc, target, text_ops, redundant)
    if kind == "array":
        return _make_array_event(doc, target)
    if kind == "map":
        return _make_map_event(doc, target, changes)
    return _make_xml_event(doc, target, changes)


def cleanup_ytext(mut doc: Doc) raises -> Int:
    var owner = doc._open_event()
    var count: Int
    try:
        count = doc.store.cleanup_ytext()
    finally:
        doc._close_event(owner)
    return count


def add_to_scope(mut doc: Doc, target: Target) raises:
    """Track this shared type and its descendants in the document's manager."""
    if target.is_root():
        if target.root not in doc._root_kinds:
            raise Error("unknown undo root")
    else:
        var loc = doc.store._loc_start(target.client, target.clock)
        if loc.client_index < 0 or doc.store._get(loc).kind != 7:
            raise Error("missing undo type")
    for scope in doc.undo.scopes:
        if scope.client == target.client and scope.clock == target.clock and (not scope.is_root() or scope.root == target.root):
            return
    doc.undo.scopes.append(target)


def add_tracked_origin(mut doc: Doc, origin: OriginToken):
    if origin not in doc.undo.tracked_tokens:
        doc.undo.tracked_tokens.append(origin)


def remove_tracked_origin(mut doc: Doc, origin: OriginToken):
    for index in range(len(doc.undo.tracked_tokens)):
        if doc.undo.tracked_tokens[index] == origin:
            _ = doc.undo.tracked_tokens.pop(index)
            return


def add_tracked_origin(mut doc: Doc, origin: Optional[String]):
    """Track exact string origins; None enables local transactions without one."""
    if not origin:
        doc.undo.track_no_origin = True
        return
    var value = origin.value()
    for existing in doc.undo.tracked_origins:
        if existing == value:
            return
    doc.undo.tracked_origins.append(value)


def remove_tracked_origin(mut doc: Doc, origin: Optional[String]):
    if not origin:
        doc.undo.track_no_origin = False
        return
    var value = origin.value()
    for index in range(len(doc.undo.tracked_origins)):
        if doc.undo.tracked_origins[index] == value:
            _ = doc.undo.tracked_origins.pop(index)
            return


def select_undo_manager(mut doc: Doc, name: String) raises:
    """Select an attached history for the undo, redo and configuration APIs."""
    var index = doc._manager_slot(name)
    if index < 0:
        raise Error("unknown undo manager")
    if index == doc._undo_index:
        if not doc.undo.attached:
            raise Error("detached undo manager")
    elif not doc._undo_slots[index].attached:
        raise Error("detached undo manager")
    doc._activate_manager(index)


def manager(
    mut doc: Doc, capture_timeout_ms: Int = DEFAULT_CAPTURE_TIMEOUT_MS,
    scope: Optional[Target] = None,
    *, capture_transaction: UndoCaptureFilter = _capture_all,
    delete_filter: UndoDeleteFilter = _delete_all, ignore_remote_map_changes: Bool = False,
    name: String = "", all_roots: Bool = False, track_remote: Bool = False,
) raises:
    """Attach or reconfigure a named history. All attached histories capture edits."""
    if doc.is_destroyed:
        raise Error("destroyed document")
    var selected = scope.value() if scope else Target(doc.store.root)
    _ = _require_target(doc, selected)
    var index = doc._manager_slot(name)
    if index < 0:
        if len(doc._undo_slots) == 0:
            doc._undo_slots.append(_UndoStack())
        index = len(doc._undo_slots)
        doc._undo_slots.append(_UndoStack())
        doc._undo_slots[index].name = name
    doc._activate_manager(index)
    add_to_scope(doc, selected)
    if not doc.undo.attached:
        var first = True
        for i in range(len(doc._undo_slots)):
            if doc._undo_slots[i].attached:
                first = False
                break
        if first:
            doc._baseline_kept = DeleteSet()
            for blocks in doc.store.blocks:
                for block in blocks:
                    if block.keep:
                        doc._baseline_kept.add(block.client, block.clock, block.length)
    doc.undo.attached = True
    doc.undo.all_roots = all_roots
    doc.undo.track_remote = track_remote
    doc.undo.capture_timeout_ms = capture_timeout_ms
    doc.undo.capture_transaction = capture_transaction
    doc.undo.delete_filter = delete_filter
    doc.undo.ignore_remote_map_changes = ignore_remote_map_changes


def can_undo(doc: Doc) -> Bool:
    return len(doc.undo.undo_stack) > 0


def can_redo(doc: Doc) -> Bool:
    return len(doc.undo.redo_stack) > 0


def observe_undo(mut doc: Doc, callback: UndoObserver) -> Int:
    doc.undo.next_token += 1
    doc.undo.observers.append(_UndoSubscription(doc.undo.next_token, callback))
    return doc.undo.next_token


def unobserve_undo(mut doc: Doc, token: Int):
    for index in range(len(doc.undo.observers)):
        if doc.undo.observers[index].token == token:
            _ = doc.undo.observers.pop(index)
            return


def clear_undo(mut doc: Doc, undo_stack: Bool = True, redo_stack: Bool = True) raises:
    """Release selected history while retaining content needed by the other stack."""
    doc._clear_undo_history(undo_stack, redo_stack)
    if doc.event_depth == 0 and not doc.store.defer_merge:
        doc._flush_undo_events()
        if doc.store.gc:
            doc.try_gc()


def destroy_undo(mut doc: Doc) raises:
    """Clear and detach the manager; destruction releases history in this Mojo API."""
    if not doc.undo.attached and len(doc.undo.observers) == 0 and not can_undo(doc) and not can_redo(doc):
        return
    doc.undo.attached = False
    try:
        doc._clear_undo_history(True, True)
        doc._flush_undo_events()
    finally:
        doc.undo.capturing = False
        doc.undo.scopes = List[Target]()
        doc.undo.tracked_origins = List[String]()
        doc.undo.tracked_tokens.clear()
        doc.undo.track_no_origin = True
        doc.undo.observers.clear()
        doc.undo.notifications.clear()
        if doc.event_depth == 0 and not doc.store.defer_merge and doc.store.gc:
            doc.try_gc()


def stop_capturing(mut doc: Doc):
    doc.undo.capturing = False


def _perform_history(mut doc: Doc, is_redo: Bool) raises:
    var initiating = doc._undo_index
    var performing = doc.undo.performing
    doc.undo.performing = True
    try:
        var owner = doc._open_event()
        try:
            doc._pop_undo(is_redo)
        finally:
            doc._close_event(owner)
    finally:
        if initiating == doc._undo_index:
            doc.undo.performing = performing
        else:
            doc._undo_slots[initiating].performing = performing


def undo(mut doc: Doc) raises:
    _perform_history(doc, False)


def redo(mut doc: Doc) raises:
    _perform_history(doc, True)


def text_event(doc: Doc) -> String:
    return doc._last_event("text")


def array_event(doc: Doc) -> String:
    return doc._last_event("array")


def map_event(doc: Doc) -> String:
    return doc._last_event("map")


def xml_event(doc: Doc) -> String:
    return doc._last_event("xml")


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


def attach_user_data(mut doc: Doc, root: String = USERS_ROOT) raises:
    """Read a shared users map. Merely attaching never writes a mapping."""
    if doc._permanent_users.enabled and doc._permanent_users.root != root:
        raise Error("user data already attached to another root")
    var previous = doc.store.root
    var kind = doc.kind
    doc.select_root(root, "map")
    doc.select_root(previous, kind)
    doc._permanent_users.root = root
    if not doc._permanent_users.enabled:
        doc._permanent_users.enabled = True
        doc._permanent_users.observe(doc.store, initial=True)


def set_user_mapping(
    mut doc: Doc, client: Int, name: String, root: String = USERS_ROOT, filter: UserDeleteFilter = _all_user_deletes,
    *, defer_deletes: Bool = False,
) raises:
    """Publish a name and client ID in the replicated document, unlike local set_user."""
    attach_user_data(doc, root)
    var owner = doc._open_event()
    try:
        doc._permanent_users.set_mapping(doc.store, client, name)
        if client == doc.store.client_id:
            doc._pending_deletes.clear()
            doc._user_epoch += 1
            doc._defer_deletes = defer_deletes
            doc._user_filter = filter
    finally:
        doc._close_event(owner)


def flush_user_data(mut doc: Doc) raises -> Int:
    """Run one turn of deferred attribution. Observer edits wait for the next turn."""
    if doc.event_depth > 0 or doc._in_observer:
        raise Error("flush user data between transactions")
    var epoch = doc._user_epoch
    var written = 0
    for _ in range(len(doc._pending_deletes)):
        if doc._user_epoch != epoch or len(doc._pending_deletes) == 0:
            break
        var deletes = DeleteSet()
        for span in doc._pending_deletes[0].deletes:
            deletes.add(span.client, span.clock, span.length)
        if not doc._user_filter(doc._pending_deletes[0], deletes):
            _ = doc._pending_deletes.pop(0)
            continue
        var owner = doc._open_event()
        try:
            if doc._permanent_users.record(doc.store, deletes):
                written += 1
            _ = doc._pending_deletes.pop(0)
        finally:
            doc._close_event(owner)
    return written


def user_of(doc: Doc, client: Int) raises -> String:
    var local = _mapped_user(doc, client)
    if local != "":
        return local
    return doc._permanent_users.lookup(doc.store, client)


def user_of_deleted(doc: Doc, client: Int, clock: Int) raises -> String:
    var found = ""
    for index in range(len(doc.user_delete_clients)):
        if doc.user_delete_clients[index] != client:
            continue
        var start = doc.user_delete_clocks[index]
        if clock >= start and clock < start + doc.user_delete_lengths[index]:
            found = doc.user_delete_names[index]
    if found != "":
        return found
    return doc._permanent_users.lookup(doc.store, client, clock)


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


def last_transaction(doc: Doc) -> Transaction:
    return doc._transaction.copy()


def transact(
    mut doc: Doc, operation: def(mut Doc) raises thin -> None, origin: Optional[String] = None,
    *, origin_token: Optional[OriginToken] = None,
) raises -> List[UInt8]:
    """Group arbitrary edits. Already applied edits survive an exception, as in Yjs."""
    var before = doc.encode_state_vector()
    var deletes = doc.store.integrated_delete_set()
    var owner = doc._open_event(True, origin, origin_token=origin_token)
    try:
        operation(doc)
    finally:
        doc._close_event(owner, explicit=True)
    return doc.store.encode_transaction(before, deletes^, doc.store.integrated_delete_set())


def transact(mut doc: Doc, edits: List[Edit], origin: Optional[String] = None, *, origin_token: Optional[OriginToken] = None) raises -> List[UInt8]:
    var owner = doc._open_event(True, origin, origin_token=origin_token)
    var result: List[UInt8]
    var closed = False
    try:
        var before_state = doc.encode_state_vector()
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
        closed = True
        doc._close_event(owner, explicit=True)
        var after_deletes = doc.store.integrated_delete_set()
        result = doc.store.encode_transaction(before_state, before_deletes^, after_deletes^)
    finally:
        if not closed:
            doc._close_event(owner, explicit=True)
    return result^


def read_update(mut doc: Doc, data: List[UInt8], origin: Optional[String] = None, *, origin_token: Optional[OriginToken] = None) raises:
    doc.apply_update(data, origin, origin_token=origin_token)


def read_update_v2(mut doc: Doc, data: List[UInt8], origin: Optional[String] = None, *, origin_token: Optional[OriginToken] = None) raises:
    doc.apply_update_v2(data, origin, origin_token=origin_token)


def read_update(mut doc: Doc, mut decoder: UpdateDecoderV1, origin: Optional[String] = None, *, origin_token: Optional[OriginToken] = None) raises:
    """Consume one v1 update, leaving subsequent fields in the caller's cursor."""
    decoder._open()
    var blocks = doc.store._read_blocks(decoder.rest_decoder)
    var deletes = DeleteSet.read(decoder.rest_decoder)
    var owner = doc._open_event(False, origin, origin_token=origin_token)
    try:
        doc.store._apply_blocks(blocks^, deletes)
    finally:
        doc._close_event(owner)


def read_update_v2(mut doc: Doc, mut decoder: UpdateDecoderV2, origin: Optional[String] = None, *, origin_token: Optional[OriginToken] = None) raises:
    """Consume the update from an initialized v2 channel decoder."""
    decoder._open()
    var blocks = doc.store._read_blocks_v2(decoder.channels)
    var deletes = decoder.channels.read_delete_set()
    var owner = doc._open_event(False, origin, origin_token=origin_token)
    try:
        doc.store._apply_blocks(blocks^, deletes)
    finally:
        doc._close_event(owner)


def convert_update_v1_to_v2(data: List[UInt8]) raises -> List[UInt8]:
    return decode_update(data).encode_v2()


def convert_update_v2_to_v1(data: List[UInt8]) raises -> List[UInt8]:
    return _convert_v2_to_v1(data)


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


def log_update(data: List[UInt8], detailed: Bool = False) raises -> String:
    return _log_update(data, detailed)


def log_update_v2(data: List[UInt8], detailed: Bool = False) raises -> String:
    return _log_update_v2(data, detailed)


def encode_state_vector_from_update_v2(update: List[UInt8]) raises -> List[UInt8]:
    return _encode_state_vector_from_update_v2(update)


def merge_updates_v2(updates: List[List[UInt8]]) raises -> List[UInt8]:
    return _merge_updates_v2(updates)


def parse_update_meta_v2(update: List[UInt8]) raises -> UpdateMeta:
    return _parse_update_meta_v2(update)


def obfuscate_update(
    data: List[UInt8], formatting: Bool = True, subdocs: Bool = True, yxml: Bool = True,
) raises -> List[UInt8]:
    return _obfuscate_update(data, formatting, subdocs, yxml)


def obfuscate_update_v2(
    data: List[UInt8], formatting: Bool = True, subdocs: Bool = True, yxml: Bool = True,
) raises -> List[UInt8]:
    return _obfuscate_update_v2(data, formatting, subdocs, yxml)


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
    if origin.store.gc:
        raise Error("snapshot restoration requires gc=False on the source document")
    var update = origin.store.encode_from_snapshot(snap.clocks, snap.deletes, True)
    var restored = Doc(root=origin.store.root, kind=origin.kind)
    if restored.store.client_id == origin.store.client_id:
        restored._renew_id()
    restored._root_kinds = origin._root_kinds.copy()
    restored.apply_update_v2(update)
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


# Yjs exposes heterogeneous list/map values. Preserve shared identity, raw
# buffers, and UTF-16 surrogate halves without inventing JSON stand-ins.
comptime SNAP_VALUE = 0
comptime SNAP_TYPE = 1
comptime SNAP_SUBDOC = 2
comptime SNAP_CODE_UNIT = 3


struct SnapshotValue(ImplicitlyCopyable):
    var kind: Int
    var value: AnyValue
    var target: Optional[Target]
    var subdoc: Optional[Subdoc]
    var code_unit: Int

    def __init__(out self, value: AnyValue):
        self.kind = SNAP_VALUE
        self.value = value
        self.target = None
        self.subdoc = None
        self.code_unit = -1


def _snapshot_value(doc: Doc, block: Block, offset: Int) raises -> SnapshotValue:
    var entry = SnapshotValue(any_undefined())
    if block.kind == 8:
        entry.value = any_at(block.payload, offset)
    elif block.kind == 3:
        entry.value = any_bytes(payload_bytes(block.payload))
    elif block.kind == 2:
        var json = json_string_at(block.payload, offset)
        if json != "undefined":
            var parser = _JsonAny(json)
            entry.value = parser.read()
    elif block.kind == 5:
        if block.json_any != "":
            entry.value = any_at(block.json_any, 0)
        else:
            var parser = _JsonAny(block.text)
            entry.value = parser.read()
    elif block.kind == 7:
        entry.kind = SNAP_TYPE
        entry.target = Target(doc._root_of(block), block.client, block.clock)
    elif block.kind == 9:
        entry.kind = SNAP_SUBDOC
        entry.subdoc = Subdoc(block, doc.collection_id, block.client == doc.store.client_id)
        for child in doc._subdocs:
            if child.client == block.client and child.clock == block.clock:
                entry.subdoc = child
                break
    return entry


def _text_value(item: Block) raises -> AnyValue:
    if item.json_any != "":
        return any_at(item.json_any, 0)
    var parser = _JsonAny(item.text)
    return parser.read()


def _attribute_target(doc: Doc, target: Optional[Target]) raises -> Target:
    var scope = target.value() if target else Target(doc.store.root)
    var kind = _require_target(doc, scope)
    if kind == "text":
        return scope
    if kind == "xml" and not scope.is_root():
        if doc.store._get(doc.store._must_start(scope.client, scope.clock)).type_ref == 3:
            return scope
    raise Error("expected text or XML element target")


def _collection_target(doc: Doc, kind: String, target: Optional[Target]) raises -> Target:
    var scope = target.value() if target else Target(doc.store.root)
    if _require_target(doc, scope) != kind:
        raise Error("expected " + kind + " target")
    return scope


def _append_snapshot_range(
    mut result: List[SnapshotValue], doc: Doc, item: Block, start: Int, stop: Int,
) raises:
    if item.kind == 8:
        var reader = Reader(_from_hex(item.payload))
        for offset in range(stop):
            var value = _read_any(reader)
            if offset >= start:
                result.append(SnapshotValue(value))
    else:
        for offset in range(start, stop):
            result.append(_snapshot_value(doc, item, offset))


def _array_range(doc: Doc, target: Target, start: Int, count: Int) raises -> List[SnapshotValue]:
    var result = List[SnapshotValue]()
    var cursor = _position_head(doc, target)
    var skip = start
    while cursor.client >= 0 and len(result) < count:
        var item = doc.store._get(doc.store._must_start(cursor.client, cursor.clock))
        var width = _element_width(item)
        if skip >= width:
            skip -= width
        else:
            var stop = skip + min(width - skip, count - len(result))
            _append_snapshot_range(result, doc, item, skip, stop)
            skip = 0
        cursor = StateClock(item.right_client, item.right_clock)
    return result^


def _append_units(mut values: List[SnapshotValue], text: String):
    for point in text.codepoints():
        var scalar = Int(point)
        if scalar <= 0xffff:
            var unit = String()
            unit.write(point)
            values.append(SnapshotValue(any_string(unit)))
        else:
            # Mojo strings cannot contain unpaired UTF-16 surrogates.
            var pair = scalar - 0x10000
            var high = SnapshotValue(any_undefined())
            high.kind = SNAP_CODE_UNIT
            high.code_unit = 0xd800 + (pair >> 10)
            values.append(high)
            var low = SnapshotValue(any_undefined())
            low.kind = SNAP_CODE_UNIT
            low.code_unit = 0xdc00 + (pair & 0x3ff)
            values.append(low)


def type_list_to_array_snapshot(
    doc: Doc, snap: Snapshot, target: Optional[Target] = None,
) raises -> List[SnapshotValue]:
    var selected = target.value() if target else Target(doc.store.root)
    var cursor = _position_head(doc, selected)
    var result = List[SnapshotValue]()
    while cursor.client >= 0:
        var item = doc.store._get(doc.store._must_start(cursor.client, cursor.clock))
        if item.kind > 1 and item.kind != 6 and doc.store._snapshot_visible(item, snap.clocks, snap.deletes):
            if item.kind == 4:
                _append_units(result, item.text)
            else:
                _append_snapshot_range(result, doc, item, 0, item.length)
        cursor = StateClock(item.right_client, item.right_clock)
    return result^


def type_map_get_snapshot(
    doc: Doc, key: String, snap: Snapshot, target: Optional[Target] = None,
) raises -> SnapshotValue:
    var selected = target.value() if target else Target(doc.store.root)
    var loc = doc.store._map_snapshot_loc(key, snap.clocks, snap.deletes, selected.root, selected.client, selected.clock)
    if loc.client_index < 0:
        return SnapshotValue(any_undefined())
    var item = doc.store._get(loc)
    return _snapshot_value(doc, item, item.length - 1)


def type_map_get_all_snapshot(
    doc: Doc, snap: Snapshot, target: Optional[Target] = None,
) raises -> Dict[String, SnapshotValue]:
    var selected = target.value() if target else Target(doc.store.root)
    var result = Dict[String, SnapshotValue]()
    var keys = doc.store._root_map_keys(selected.client, selected.clock, selected.root)
    for key in keys:
        var loc = doc.store._map_snapshot_loc(key, snap.clocks, snap.deletes, selected.root, selected.client, selected.clock)
        if loc.client_index >= 0:
            var item = doc.store._get(loc)
            result[key] = _snapshot_value(doc, item, item.length - 1)
    return result^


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


comptime ConnectorObserver = def(AnyValue) raises thin -> None


struct _ConnectorListener(ImplicitlyCopyable):
    var token: Int
    var name: String
    var listener: ConnectorObserver
    var once: Bool

    def __init__(out self, token: Int, name: String, listener: ConnectorObserver, once: Bool):
        self.token = token
        self.name = name
        self.listener = listener
        self.once = once


struct Connector[origin: Origin]:
    """Borrow a document for the lifetime of a transport adapter."""
    var doc: Pointer[Doc, Self.origin]
    var awareness: AnyValue
    var client_id: Int
    var root: String
    var _next_token: Int
    var _listeners: List[_ConnectorListener]

    def __init__(out self, ref[Self.origin] doc: Doc, awareness: Optional[AnyValue] = None):
        self.client_id = doc.store.client_id
        self.root = doc.store.root
        self.awareness = awareness.value() if awareness else any_null()
        self._next_token = 0
        self._listeners = List[_ConnectorListener]()
        self.doc = Pointer(to=doc)

    def on(mut self, name: String, listener: ConnectorObserver, once: Bool = False) -> Int:
        self._next_token += 1
        self._listeners.append(_ConnectorListener(self._next_token, name, listener, once))
        return self._next_token

    def once(mut self, name: String, listener: ConnectorObserver) -> Int:
        return self.on(name, listener, True)

    def off(mut self, token: Int):
        for i in range(len(self._listeners)):
            if self._listeners[i].token == token:
                _ = self._listeners.pop(i)
                return

    def emit(mut self, name: String, payload: AnyValue) raises:
        var pending = self._listeners.copy()
        for entry in pending:
            if entry.name == name:
                if entry.once:
                    self.off(entry.token)
                entry.listener(payload)

    def destroy(mut self):
        self._listeners.clear()


def get_item(doc: Doc, client: Int, clock: Int) raises -> Block:
    """Return a detached copy of the integrated block containing the clock."""
    return doc.store._get(doc.store._must_contain(client, clock))


def find_index_ss(doc: Doc, client: Int, clock: Int) raises -> Int:
    return doc.store._must_contain(client, clock).block_index


def create_delete_set_from_store(doc: Doc) raises -> DeleteSet:
    return doc.store.integrated_delete_set()


def find_root_type_key(doc: Doc, target: Target) raises -> String:
    if not target.is_root() or doc.store._root_index(target.root) < 0:
        raise Error("unknown root type")
    return target.root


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


def connector[origin: Origin](ref[origin] doc: Doc, awareness: Optional[AnyValue] = None) -> Connector[origin]:
    return Connector[origin](doc, awareness)


def _write_varint(mut buf: Buf, value: Int) raises:
    if value > MAX_SAFE_INTEGER or value < -MAX_SAFE_INTEGER:
        raise Error("relative association out of range")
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
            var byte = reader.read_byte()
            if shift > 48 or (byte & 127) > (MAX_SAFE_INTEGER >> shift):
                raise Error("relative association out of range")
            number |= (byte & 127) << shift
            if byte < 128:
                break
            shift += 7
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
    var walk_count = 0
    while client >= 0:
        var loc = doc.store._loc_start(client, clock)
        if loc.client_index < 0:
            break
        var block = doc.store._get(loc)
        total += _position_width(block)
        client = block.right_client
        clock = block.right_clock
        walk_count += 1
        if walk_count > 1000000:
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


struct AbsolutePosition(ImplicitlyCopyable):
    var target: Target
    var index: Int
    var assoc: Int

    def __init__(out self, target: Target, index: Int, assoc: Int):
        self.target = target
        self.index = index
        self.assoc = assoc


def _relative_position(target: Target, assoc: Int, client: Int = -1, clock: Int = 0) -> RelativePosition:
    return RelativePosition(
        client >= 0, client, clock, target.is_root(), target.root,
        not target.is_root(), target.client, target.clock, assoc,
    )


def _position_head(doc: Doc, target: Target) -> StateClock:
    if target.is_root():
        return doc.store._root_head(target.root)
    var head = doc.store._type_head(target.client, target.clock)
    if head.client_index < 0:
        return StateClock(-1, 0)
    var block = doc.store._get(head)
    return StateClock(block.client, block.clock)


def _position_length(doc: Doc, target: Target) raises -> Int:
    var next = _position_head(doc, target)
    var total = 0
    var walk_count = 0
    while next.client >= 0:
        var loc = doc.store._loc_start(next.client, next.clock)
        if loc.client_index < 0:
            raise Error("missing position neighbor")
        var block = doc.store._get(loc)
        total += _position_width(block)
        next = StateClock(block.right_client, block.right_clock)
        walk_count += 1
        if walk_count > 1000000:
            raise Error("position did not settle")
    return total


def _relative_from_target_index(doc: Doc, target: Target, index: Int, assoc: Int) raises -> RelativePosition:
    if index < 0:
        raise Error("negative position index")
    var search = index
    if assoc < 0:
        if index == 0:
            return _relative_position(target, assoc)
        search -= 1
    var next = _position_head(doc, target)
    var walk_count = 0
    while next.client >= 0:
        var loc = doc.store._loc_start(next.client, next.clock)
        if loc.client_index < 0:
            raise Error("missing position neighbor")
        var block = doc.store._get(loc)
        var width = _position_width(block)
        if search < width:
            return _relative_position(target, assoc, block.client, block.clock + search)
        search -= width
        if block.right_client < 0 and assoc < 0:
            return _relative_position(target, assoc, block.client, block.clock + block.length - 1)
        next = StateClock(block.right_client, block.right_clock)
        walk_count += 1
        if walk_count > 1000000:
            raise Error("position did not settle")
    return _relative_position(target, assoc)


def relative_from_index(doc: Doc, index: Int, assoc: Int = 0) raises -> RelativePosition:
    return _relative_from_target_index(doc, Target(doc.store.root), index, assoc)


def nested_relative_from_index(
    doc: Doc, parent_client: Int, parent_clock: Int, index: Int, assoc: Int = 0,
) raises -> RelativePosition:
    var loc = doc.store._loc_start(parent_client, parent_clock)
    if loc.client_index < 0 or doc.store._get(loc).kind != 7:
        raise Error("missing position type")
    return _relative_from_target_index(doc, Target(doc.store.root, parent_client, parent_clock), index, assoc)


def _follow_position_item(doc: Doc, client: Int, clock: Int, follow: Bool) raises -> StateClock:
    if client < 0 or clock < 0:
        raise Error("invalid position id")
    var next = StateClock(client, clock)
    var walk_count = 0
    while True:
        if doc.store.state(next.client) <= next.clock:
            raise Error("missing position")
        var loc = doc.store._find_containing(next.client, next.clock)
        if loc.client_index < 0:
            raise Error("missing position")
        var block = doc.store._get(loc)
        if block.kind == 0:
            raise Error("garbage collected position")
        if not follow or block.redone_client < 0:
            return next
        next = StateClock(block.redone_client, block.redone_clock + next.clock - block.clock)
        walk_count += 1
        if walk_count > 1000000:
            raise Error("redone position did not settle")


def absolute_position(
    doc: Doc, pos: RelativePosition, follow_undone_deletions: Bool = True,
) raises -> AbsolutePosition:
    if pos.has_item:
        var item = _follow_position_item(doc, pos.item_client, pos.item_clock, follow_undone_deletions)
        var block = doc.store._get(doc.store._find_containing(item.client, item.clock))
        var target = Target(doc._root_of(block), block.parent_client, block.parent_clock)
        if not target.is_root():
            var parent_loc = doc.store._loc_start(target.client, target.clock)
            if parent_loc.client_index < 0:
                raise Error("missing position parent")
            if doc.store._get(parent_loc).deleted:
                return AbsolutePosition(target, 0, pos.assoc)
        var index = 0
        if not block.deleted and _countable(block):
            index = item.clock - block.clock
            if pos.assoc < 0:
                index += 1
        var left_client = block.left_client
        var left_clock = block.left_clock
        var walk_count = 0
        while left_client >= 0:
            var left_loc = doc.store._loc_start(left_client, left_clock)
            if left_loc.client_index < 0:
                raise Error("missing position neighbor")
            var left = doc.store._get(left_loc)
            index += _position_width(left)
            left_client = left.left_client
            left_clock = left.left_clock
            walk_count += 1
            if walk_count > 1000000:
                raise Error("position did not settle")
        return AbsolutePosition(target, index, pos.assoc)
    var target: Target
    if pos.has_root:
        if pos.root not in doc._root_kinds and doc.store._root_index(pos.root) < 0:
            raise Error("unknown position root")
        target = Target(pos.root)
    elif pos.has_type:
        var item = _follow_position_item(doc, pos.type_client, pos.type_clock, follow_undone_deletions)
        var block = doc.store._get(doc.store._find_containing(item.client, item.clock))
        if block.kind != 7:
            raise Error("position does not identify a type")
        target = Target(doc._root_of(block), block.client, block.clock)
    else:
        raise Error("position has no anchor")
    var index = 0
    if pos.assoc >= 0:
        index = _position_length(doc, target)
    return AbsolutePosition(target, index, pos.assoc)


def absolute_index(doc: Doc, pos: RelativePosition, follow_undone_deletions: Bool = True) raises -> Int:
    return absolute_position(doc, pos, follow_undone_deletions).index


def encode_relative(pos: RelativePosition) raises -> List[UInt8]:
    var buf = Buf()
    if pos.has_item:
        buf.write_varuint(0)
        buf.write_varuint(pos.item_client)
        buf.write_varuint(pos.item_clock)
    elif pos.has_root:
        buf.write_byte(1)
        _write_root(buf, pos.root)
    elif pos.has_type:
        buf.write_byte(2)
        buf.write_varuint(pos.type_client)
        buf.write_varuint(pos.type_clock)
    else:
        raise Error("position has no anchor")
    _write_varint(buf, pos.assoc)
    return buf.as_list()


def decode_relative(data: List[UInt8]) raises -> RelativePosition:
    var reader = Reader(data)
    var tag = reader.read_varuint()
    var pos = RelativePosition(False, -1, 0, False, String(), False, -1, 0, 0)
    if tag == 0:
        pos.has_item = True
        pos.item_client = reader.read_varuint()
        pos.item_clock = reader.read_varuint()
    elif tag == 1:
        pos.has_root = True
        pos.root = _read_root(reader)
    elif tag == 2:
        pos.has_type = True
        pos.type_client = reader.read_varuint()
        pos.type_clock = reader.read_varuint()
    else:
        raise Error("relative position case")
    if reader.remaining() > 0:
        pos.assoc = _read_varint(reader)
    return pos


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
    # Wire values such as BigInt have no JSON event representation.
    try:
        return _json_doc_any(value)
    except:
        return "null"


def _json_doc_any(value: AnyValue) raises -> String:
    if value.tag == 127:
        return "null"
    return any_to_json(value)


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


def _json_value(doc: Doc, block: Block, offset: Int, depth: Int = 0) raises -> String:
    if depth >= 128:
        raise Error("nested JSON exceeds depth limit")
    if block.kind == 8:
        return _json_doc_any(any_at(block.payload, offset))
    if block.kind == 3:
        return _json_bytes(block.payload)
    if block.kind == 7:
        if block.type_ref == 0:
            return _json_array(doc, block.client, block.clock, depth + 1)
        if block.type_ref == 1 or block.type_ref == 5:
            return _json_map(doc, block.client, block.clock, depth + 1)
        if block.type_ref == 2:
            if block.deleted:
                return _json_string(String())
            return _json_string(doc.nested_to_string(block.client, block.clock))
        return _json_string(doc.store._xml_node(block))
    if block.kind == 2:
        var text = json_string_at(block.payload, offset)
        return "null" if text == "undefined" else text^
    if block.kind == 9:
        raise Error("subdoc")
    raise Error("content any is not implemented")


def _json_array(
    doc: Doc, parent_client: Int = -1, parent_clock: Int = 0, depth: Int = 0,
) raises -> String:
    var out = String("[")
    var wrote = False
    var client = doc.store.start_client
    var clock = doc.store.start_clock
    if parent_client >= 0:
        var head = doc.store._type_head(parent_client, parent_clock)
        if head.client_index < 0:
            return "[]"
        var first = doc.store._get(head)
        client = first.client
        clock = first.clock
    var walk_count = 0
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
        if block.kind == 8 and width > 0:
            var reader = Reader(_from_hex(block.payload))
            for _ in range(width):
                if wrote:
                    out += ","
                out += _json_doc_any(_read_any(reader))
                wrote = True
        else:
            for offset in range(width):
                if wrote:
                    out += ","
                out += _json_value(doc, block, offset, depth)
                wrote = True
        client = block.right_client
        clock = block.right_clock
        walk_count += 1
        if walk_count > 1000000:
            raise Error("type children did not settle")
    out += "]"
    return out^


def _json_map(
    doc: Doc, parent_client: Int = -1, parent_clock: Int = 0, depth: Int = 0,
) raises -> String:
    var keys = doc.store._root_map_keys(parent_client, parent_clock)
    var out = String("{")
    var wrote = False
    var order = _object_key_order(keys)
    for index in range(len(order)):
        var key = keys[order[index]]
        var loc = doc.store._map_rightmost(doc.store.root, key, parent_client, parent_clock)
        if loc.client_index < 0:
            continue
        var block = doc.store._get(loc)
        if block.deleted:
            continue
        if block.kind == 8 and any_at(block.payload, block.length - 1).tag == 127:
            continue
        if block.kind == 2 and json_string_at(block.payload, block.length - 1) == "undefined":
            continue
        if wrote:
            out += ","
        out += _json_string(key)
        out += ":"
        out += _json_value(doc, block, block.length - 1, depth)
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


def log_type(
    doc: Doc, detailed: Bool = False, target: Optional[Target] = None,
) raises -> String:
    """Inspect a root or nested list. Detailed output includes raw content."""
    var selected = target.value() if target else Target(doc.store.root)
    _ = _require_target(doc, selected)
    var head = _position_head(doc, selected)
    if detailed:
        var children = String("{\"children\":[")
        var content = String("],\"content\":[")
        var child_count = 0
        var content_count = 0
        var next = head
        var walk_count = 0
        while next.client >= 0:
            var loc = doc.store._loc_start(next.client, next.clock)
            if loc.client_index < 0:
                break
            var block = doc.store._get(loc)
            if not block.has_parent_sub:
                if child_count > 0:
                    children += ","
                children += _log_block_detail(block)
                child_count += 1
                if not block.deleted:
                    if content_count > 0:
                        content += ","
                    content += _log_content_detail(block)
                    content_count += 1
            next = StateClock(block.right_client, block.right_clock)
            walk_count += 1
            if walk_count > 1000000:
                raise Error("type children did not settle")
        return children + content + "]}"
    var out = String("children")
    var client = head.client
    var clock = head.clock
    var walk_count = 0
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
        walk_count += 1
        if walk_count > 1000000:
            raise Error("type children did not settle")
    out += "\ncontent"
    client = head.client
    clock = head.clock
    walk_count = 0
    while client >= 0:
        var loc = doc.store._loc_start(client, clock)
        if loc.client_index < 0:
            break
        var block = doc.store._get(loc)
        _append_log_content(out, block)
        client = block.right_client
        clock = block.right_clock
        walk_count += 1
        if walk_count > 1000000:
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
        var order = _object_key_order(self.keys)
        var wrote = False
        for at in range(len(order)):
            var index = order[at]
            if _format_json_omitted(self.values[index]):
                continue
            if wrote:
                out += ","
            wrote = True
            out += _json_string(self.keys[index])
            out += ":"
            out += _format_json_value(self.values[index])
        out += "}"
        return out^

    def json_live(self) raises -> String:
        var out = String("{")
        var wrote = False
        var order = _object_key_order(self.keys)
        for at in range(len(order)):
            var index = order[at]
            if self.values[index] == "null" or _format_json_omitted(self.values[index]):
                continue
            if wrote:
                out += ","
            wrote = True
            out += _json_string(self.keys[index])
            out += ":"
            out += _format_json_value(self.values[index])
        out += "}"
        return out^


struct _TextDelta:
    # Capture observer values during the same walk as the JSON convenience
    # payload. Re-parsing JSON would conflate null, non-finite numbers and
    # BigInt, omit undefined, and erase the identity of shared type embeds.
    var capture: Bool
    var changes: List[TextChange]
    var redundant: List[ID]
    var current_values: Dict[String, AnyValue]
    var pending_values: Dict[String, AnyValue]
    var embed_value: Optional[SnapshotValue]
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

    def __init__(out self, capture: Bool):
        self.capture = capture
        self.changes = List[TextChange]()
        self.redundant = List[ID]()
        self.current_values = Dict[String, AnyValue]()
        self.pending_values = Dict[String, AnyValue]()
        self.embed_value = None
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

    def _clear_pending(mut self, key: String) raises:
        self.pending.remove(key)
        if key in self.pending_values:
            _ = self.pending_values.pop(key)

    def _set_pending(mut self, key: String, value: String, raw: AnyValue):
        self.pending.set(key, value)
        if self.capture:
            self.pending_values[key] = raw

    def add_op(mut self) raises:
        if self.action == 0:
            return
        var wrote = False
        var op = String()
        if self.action == 1:
            if self.delete_len > 0:
                if self.capture:
                    self.changes.append(TextChange(DELTA_DELETE, self.delete_len))
                op = "{\"delete\":" + _json_int(self.delete_len) + "}"
                wrote = True
            self.delete_len = 0
        elif self.action == 2:
            var has_body = self.insert_is_embed or len(self.insert_text.as_bytes()) > 0
            if has_body:
                if self.capture:
                    var size = 1 if self.insert_is_embed else utf16_length(self.insert_text)
                    var change = TextChange(DELTA_INSERT, size)
                    change.text = self.insert_text
                    if self.insert_is_embed:
                        change.embed = self.embed_value
                    change.attributes = self.current_values.copy()
                    self.changes.append(change^)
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
                if self.capture:
                    var change = TextChange(DELTA_RETAIN, self.retain_len)
                    change.attributes = self.pending_values.copy()
                    self.changes.append(change^)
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

    def observe_embed(
        mut self, added: Bool, deleted_now: Bool, deleted: Bool, raw: String, doc: Doc, block: Block,
    ) raises:
        if added:
            if not deleted_now:
                self.add_op()
                self.action = 2
                self.insert_is_embed = True
                self.insert_embed = raw
                if self.capture:
                    self.embed_value = _snapshot_value(doc, block, 0)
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
        block: Block,
    ) raises:
        var raw = any_null()
        if self.capture and not deleted:
            raw = _text_value(block)
        var skip_current = False
        if added:
            if not deleted_now:
                var current_value = _format_current_value(self.current.get(key))
                if not _format_values_equal(current_value, value):
                    if self.action == 3:
                        self.add_op()
                    if _format_values_equal(value, _format_current_value(self.old.get(key))):
                        self._clear_pending(key)
                    else:
                        self._set_pending(key, value, raw)
                elif value != "null":
                    skip_current = True
        elif deleted_now:
            self.old.set(key, value)
            var current_value = _format_current_value(self.current.get(key))
            if not _format_values_equal(current_value, value):
                if self.action == 3:
                    self.add_op()
                var prior = any_null()
                if self.capture and current_value != "null":
                    prior = self.current_values[key]
                self._set_pending(key, current_value, prior)
        elif not deleted:
            self.old.set(key, value)
            if self.pending.has(key) and not _format_json_omitted(self.pending.get(key)):
                var pending_value = self.pending.get(key)
                if not _format_values_equal(pending_value, value):
                    if self.action == 3:
                        self.add_op()
                    if value == "null":
                        self._clear_pending(key)
                    else:
                        self._set_pending(key, value, raw)
                elif pending_value != "null":
                    skip_current = True
        if skip_current and self.capture:
            self.redundant.append(ID(block.client, block.clock))
        if not deleted and not skip_current:
            if self.action == 2:
                self.add_op()
            if value == "null":
                self.current.remove(key)
                if key in self.current_values:
                    _ = self.current_values.pop(key)
            else:
                self.current.set(key, value)
                if self.capture:
                    self.current_values[key] = raw

    def finish(mut self) raises -> String:
        self.add_op()
        while len(self.ops) > 0:
            var last = self.ops[len(self.ops) - 1]
            if not _is_plain_retain(last):
                break
            _ = self.ops.pop()
            if self.capture:
                _ = self.changes.pop()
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
        deleted_now = doc._transaction.deletes_id(ID(block.client, clock))
    if kind == 4:
        var text = String()
        if not block.deleted:
            text = _slice_utf16(block.text, offset, length)
        delta.observe_string(added, deleted_now, block.deleted, text, length)
    elif kind == 5:
        delta.observe_embed(added, deleted_now, block.deleted, block.text, doc, block)
    elif kind == 7:
        delta.observe_embed(added, deleted_now, block.deleted, _nested_event_value(doc, block), doc, block)
    elif kind == 9:
        delta.observe_embed(added, deleted_now, block.deleted, "null", doc, block)
    elif kind == 6:
        delta.observe_format(added, deleted_now, block.deleted, block.payload, _format_projection_value(block), block)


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


def _make_text_event(doc: Doc, target: Target, mut changes: List[TextChange], mut redundant: List[ID]) raises -> String:
    var delta = _TextDelta(len(doc._observers) + len(doc._deep_observers) > 0)
    var head = _position_head(doc, target)
    var client = head.client
    var clock = head.clock
    var walk_count = 0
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
        walk_count += 1
        if walk_count > 1000000:
            raise Error("event walk")
    var payload = delta.finish()
    redundant = delta.redundant^
    delta.redundant = List[ID]()
    changes = delta.changes^
    delta.changes = List[TextChange]()
    return payload^


def _nested_event_value(doc: Doc, block: Block) raises -> String:
    # A valid update can contain a nested BigInt or a child document. Keep
    # JSON observers lossy in this case without rejecting the transaction.
    try:
        return _json_value(doc, block, 0)
    except:
        return "null"


def _append_array_values(
    mut delta: _ArrayDelta,
    doc: Doc,
    block: Block,
    kind: Int,
    offset: Int,
    length: Int,
) raises:
    if kind == 8:
        var reader = Reader(_from_hex(block.payload))
        for index in range(offset + length):
            var value = _read_any(reader)
            if index >= offset:
                delta.add_insert(_json_any(value))
        return
    if kind == 2 or kind == 3:
        for index in range(length):
            delta.add_insert(_json_value(doc, block, offset + index))
        return
    if kind == 7:
        for _ in range(length):
            delta.add_insert(_nested_event_value(doc, block))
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
        deleted_now = doc._transaction.deletes_id(ID(block.client, clock))
    if block.deleted:
        if deleted_now and not added:
            delta.add_delete(length)
        return
    if added:
        _append_array_values(delta, doc, block, kind, offset, length)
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


def _make_array_event(doc: Doc, target: Target) raises -> String:
    var delta = _ArrayDelta()
    var head = _position_head(doc, target)
    var client = head.client
    var clock = head.clock
    var walk_count = 0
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
        walk_count += 1
        if walk_count > 1000000:
            raise Error("event walk")
    return delta.finish()


def _last_json(doc: Doc, block: Block) raises -> String:
    var kind = _event_kind(block)
    if kind == 8 and block.length > 0:
        return _json_any(any_at(block.payload, block.length - 1))
    if block.kind == 2 or block.kind == 3:
        return _json_value(doc, block, block.length - 1)
    if kind == 7 and block.kind == 7:
        return _nested_event_value(doc, block)
    return "null"


def _item_added(doc: Doc, block: Block) -> Bool:
    return block.clock >= doc._before_clock(block.client)


def _item_deleted_now(doc: Doc, block: Block) raises -> Bool:
    if not block.deleted:
        return False
    return doc._transaction.deletes_id(ID(block.client, block.clock))


def _map_change(
    doc: Doc,
    key: String,
    parent: String,
    parent_client: Int,
    parent_clock: Int,
    mut changes: Dict[String, KeyChange],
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
        var walk_count = 0
        while prev_client >= 0:
            var left_loc = doc.store._must_start(prev_client, prev_clock)
            var left_block = doc.store._get(left_loc)
            if not _item_added(doc, left_block):
                break
            prev_client = left_block.left_client
            prev_clock = left_block.left_clock
            walk_count += 1
            if walk_count > 1000000:
                raise Error("event walk")
        if deleted_now:
            if prev_client < 0:
                return String()
            var deleted_prev = doc.store._get(doc.store._must_start(prev_client, prev_clock))
            if not _item_deleted_now(doc, deleted_prev):
                return String()
            changes[key] = KeyChange(KEY_DELETE, _snapshot_value(doc, deleted_prev, deleted_prev.length - 1))
            return name + ":{\"action\":\"delete\",\"oldValue\":" + _last_json(doc, deleted_prev) + "}"
        if prev_client >= 0:
            var updated_prev = doc.store._get(doc.store._must_start(prev_client, prev_clock))
            if _item_deleted_now(doc, updated_prev):
                changes[key] = KeyChange(KEY_UPDATE, _snapshot_value(doc, updated_prev, updated_prev.length - 1))
                return name + ":{\"action\":\"update\",\"oldValue\":" + _last_json(doc, updated_prev) + "}"
        changes[key] = KeyChange(KEY_ADD)
        return name + ":{\"action\":\"add\"}"
    if deleted_now:
        changes[key] = KeyChange(KEY_DELETE, _snapshot_value(doc, item, item.length - 1))
        return name + ":{\"action\":\"delete\",\"oldValue\":" + _last_json(doc, item) + "}"
    return String()


def _make_map_event(doc: Doc, target: Target, mut changes: Dict[String, KeyChange]) raises -> String:
    var root = target.root if target.is_root() else String()
    var keys = doc._transaction.keys_changed(target)
    var parts = List[String]()
    for index in range(len(keys)):
        var piece = _map_change(doc, keys[index], root, target.client, target.clock, changes)
        if len(piece.as_bytes()) > 0:
            parts.append(piece)
    var out = String("{")
    for index in range(len(parts)):
        if index > 0:
            out += ","
        out += parts[index]
    out += "}"
    return out^


def _observe_xml_child(mut delta: _ArrayDelta, doc: Doc, block: Block) raises:
    var added = _item_added(doc, block)
    var deleted_now = _item_deleted_now(doc, block)
    if block.deleted:
        if deleted_now and not added:
            delta.add_delete(block.length)
        return
    if added:
        delta.add_insert(_nested_event_value(doc, block))
        return
    delta.add_retain(block.length)


def _xml_child_delta(
    doc: Doc,
    root: String,
    is_root: Bool,
    parent_client: Int,
    parent_clock: Int,
) raises -> String:
    var delta = _ArrayDelta()
    var client: Int
    var clock: Int
    if is_root:
        var start = doc.store._root_head(root)
        client = start.client
        clock = start.clock
    else:
        var head = doc.store._type_head(parent_client, parent_clock)
        if head.client_index < 0:
            return delta.finish()
        var head_block = doc.store._get(head)
        client = head_block.client
        clock = head_block.clock
    var walk_count = 0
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
        walk_count += 1
        if walk_count > 1000000:
            raise Error("event walk")
    return delta.finish()


def _make_xml_event(doc: Doc, target: Target, mut changes: Dict[String, KeyChange]) raises -> String:
    var is_root = target.is_root()
    var parent_client = target.client
    var parent_clock = target.clock
    var child_list = doc._transaction.child_list_changed(target)
    var keys = doc._transaction.keys_changed(target)
    var attrs = String("[")
    for index in range(len(keys)):
        if index > 0:
            attrs += ","
        attrs += _json_string(keys[index])
    attrs += "]"
    var parts = List[String]()
    for index in range(len(keys)):
        var piece = _map_change(doc, keys[index], String(), parent_client, parent_clock, changes)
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
        delta = _xml_child_delta(doc, target.root, is_root, parent_client, parent_clock)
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
        # Y.Text.toDelta flushes at every live ContentFormat boundary.
        self.flush()
        if value == "null":
            self.attrs.remove(key)
        else:
            self.attrs.set(key, value)

    def finish(mut self) raises -> String:
        self.flush()
        return _join_ops(self.ops)


def _to_delta_from(doc: Doc, head_client: Int, head_clock: Int) raises -> String:
    var out = _DeltaOut()
    var client = head_client
    var clock = head_clock
    var walk_count = 0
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
            elif block.kind == 7:
                out.add_embed(_nested_event_value(doc, block))
            elif block.kind == 6:
                out.add_format(block.payload, _format_projection_value(block))
        client = next_client
        clock = next_clock
        walk_count += 1
        if walk_count > 1000000:
            raise Error("event walk")
    return out.finish()



def to_delta(doc: Doc) raises -> String:
    return _to_delta_from(doc, doc.store.start_client, doc.store.start_clock)


def nested_to_delta(doc: Doc, parent_client: Int, parent_clock: Int) raises -> String:
    _ = doc.store._require_string_parent(parent_client, parent_clock)
    var head = doc.store._type_head(parent_client, parent_clock)
    if head.client_index < 0:
        return "[]"
    var first = doc.store._get(head)
    return _to_delta_from(doc, first.client, first.clock)

struct _DeltaOp:
    var kind: Int
    var text: String
    var length: Int
    var attr_keys: List[String]
    var attr_values: List[String]

    def __init__(out self):
        self.kind = 0
        self.text = String()
        self.length = 0
        self.attr_keys = List[String]()
        self.attr_values = List[String]()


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
            var previous = -1
            for at in range(len(op.attr_keys)):
                if op.attr_keys[at] == key:
                    previous = at
                    break
            if previous < 0:
                op.attr_keys.append(key)
                op.attr_values.append(raw)
            else:
                op.attr_values[previous] = raw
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
                ops.append(op^)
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
    var owner = doc._open_event()
    try:
        _apply_delta_ops(doc, delta)
    finally:
        doc._close_event(owner)


def _apply_delta_ops(mut doc: Doc, delta: String) raises:
    var scan = _DeltaIn(delta)
    var ops = scan.read_ops()
    var index = 0
    var cursor_client = -1
    var cursor_clock = 0
    for at in range(len(ops)):
        var kind = ops[at].kind
        var text = ops[at].text
        var length = ops[at].length
        var keys = List[String]()
        var values = List[String]()
        var order = _object_key_order(ops[at].attr_keys)
        for key_index in range(len(order)):
            keys.append(ops[at].attr_keys[order[key_index]])
            values.append(ops[at].attr_values[order[key_index]])
        if (kind == 3 or kind == 4) and length < 0:
            raise Error("delete range")
        if doc.kind != "text":
            raise Error("delta on a non-text root")
        if kind == 1 or kind == 2:
            # Delta insertion always supplies an explicit attribute object,
            # including when the attributes property is absent.
            var cursor = doc.store._edit_text_attributes(
                index, text, keys, values, False,
                4 if kind == 1 else 5, -1, cursor_client, cursor_clock,
            )
            cursor_client = cursor.client
            cursor_clock = cursor.clock
            index += utf16_length(text) if kind == 1 else 1
        elif kind == 3:
            var cursor = doc.store._edit_text_attributes(
                index, String(), keys, values, False, 4, length, cursor_client, cursor_clock,
            )
            cursor_client = cursor.client
            cursor_clock = cursor.clock
            index += length
        elif kind == 4:
            var cursor = doc.store._delete_delta_text(index, length, cursor_client, cursor_clock)
            cursor_client = cursor.client
            cursor_clock = cursor.clock
        else:
            raise Error("delta")
