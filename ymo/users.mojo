"""Opt-in Yjs PermanentUserData storage, with optional deferred recording."""
from std.collections import Dict, List, Optional
from ymo.any import any_at, any_to_number, any_int, payload_bytes
from ymo.binary import Buf, MAX_SAFE_INTEGER, Reader
from ymo.delete_set import DeleteSet, merge_delete_sets
from ymo.id import ID
from ymo.store import Block, Store

comptime USERS_ROOT = "users"
comptime USER_IDS = "ids"
comptime USER_DELETES = "ds"


def _lookup(store: Store, root: String, key: String, client: Int = -1, clock: Int = 0) raises -> Block:
    var loc = store._map_rightmost(root, key, client, clock)
    if loc.client_index < 0:
        raise Error("missing user data")
    var block = store._get(loc)
    if block.deleted or block.kind != 7 or block.type_ref != (1 if client < 0 else 0):
        raise Error("invalid user data")
    return block^


def _child(store: Store, user: Block, key: String) raises -> Block:
    return _lookup(store, String(), key, user.client, user.clock)


struct PermanentUserData:
    """Metadata belongs to a named YMap. Readers need no local client mapping."""
    var enabled: Bool
    var root: String
    var writer: String
    var writer_id: Int
    var record_client: Int
    var record_clock: Int
    var clients: Dict[Int, String]
    var observed: Dict[Int, Int]
    var recorded: DeleteSet

    def __init__(out self):
        self.enabled = False
        self.root = USERS_ROOT
        self.writer = String()
        self.writer_id = -1
        self.record_client = -1
        self.record_clock = -1
        self.clients = Dict[Int, String]()
        self.observed = Dict[Int, Int]()
        self.recorded = DeleteSet()

    def _forget_writer(mut self):
        self.writer = String()
        self.writer_id = -1
        self.record_client = -1
        self.record_clock = -1
        self.clients.clear()
        self.observed.clear()
        self.recorded = DeleteSet()

    def _causal_replacement(self, store: Store, user: Block) raises -> Bool:
        # Concurrent creations refer to no predecessor or to an earlier common
        # predecessor. A replacement after our current entry is deliberate.
        if user.origin_client < 0:
            return False
        var loc = store._must_start(self.record_client, self.record_clock)
        while loc.client_index >= 0:
            var entry = store._get(loc)
            if entry.client == user.client and entry.clock == user.clock:
                break
            if entry.client == user.origin_client and entry.clock == user.origin_clock:
                return True
            if entry.right_client < 0:
                break
            loc = store._must_start(entry.right_client, entry.right_clock)
        return False

    def observe(mut self, store: Store, local: Bool = False, initial: Bool = False):
        """Cache attribution before transaction cleanup can collect an old user."""
        if not self.enabled:
            return
        if self.writer != "":
            try:
                var user = _lookup(store, self.root, self.writer)
                if user.client != self.record_client or user.clock != self.record_clock:
                    if local or self._causal_replacement(store, user):
                        self._forget_writer()
            except:
                # Explicitly removing or replacing a mapping ends its recorder.
                # A later same-name user must not resurrect that old mapping.
                self._forget_writer()
        # A fresh reader visits users in JS Map insertion order. Thereafter
        # only newly observed ID entries replace an existing association.
        for name in store._root_map_keys(root=self.root):
            var user: Block
            try:
                user = _lookup(store, self.root, name)
            except:
                continue
            try:
                var ids = _child(store, user, USER_IDS)
                var loc = store._type_head(ids.client, ids.clock)
                while loc.client_index >= 0:
                    var entry = store._get(loc)
                    if not entry.deleted and entry.kind == 8:
                        for index in range(entry.length):
                            if entry.clock + index < self.observed.get(entry.client, 0):
                                continue
                            try:
                                var number = any_to_number(any_at(entry.payload, index))
                                if number >= 0 and number <= Float64(MAX_SAFE_INTEGER):
                                    var client = Int(number)
                                    if Float64(client) == number:
                                        self.clients[client] = user.parent_sub
                            except:
                                pass
                    if entry.right_client < 0:
                        break
                    loc = store._must_start(entry.right_client, entry.right_clock)
            except:
                pass
            if user.parent_sub != self.writer:
                continue
            try:
                var ds = _child(store, user, USER_DELETES)
                var loc = store._type_head(ds.client, ds.clock)
                while loc.client_index >= 0:
                    var entry = store._get(loc)
                    if not entry.deleted and entry.kind == 3 and (
                        initial or entry.clock >= self.observed.get(entry.client, 0)
                    ):
                        try:
                            var reader = Reader(payload_bytes(entry.payload))
                            var deletes = DeleteSet.read(reader)
                            if reader.remaining() == 0:
                                # Yjs resets this cache on overwrite. Keep the
                                # native guarantee that historical deletes
                                # survive along with the cached client IDs.
                                self.recorded = merge_delete_sets(self.recorded, deletes)
                        except:
                            pass
                    if entry.right_client < 0:
                        break
                    loc = store._must_start(entry.right_client, entry.right_clock)
            except:
                pass
        for client in store.client_ids:
            self.observed[client] = store.state(client)

    def set_mapping(mut self, mut store: Store, client: Int, name: String) raises:
        if client < 0 or client > MAX_SAFE_INTEGER or name == "":
            raise Error("invalid user mapping")
        var initial = client == store.client_id and self.writer != name
        var previous = store.root
        store.select_root(self.root)
        try:
            if not store.map_has(name):
                var clock = store.local_map_set_type(name, "map")
                _ = store.nested_map_set_type(store.client_id, clock, USER_IDS, "array")
                _ = store.nested_map_set_type(store.client_id, clock, USER_DELETES, "array")
            var user = _lookup(store, self.root, name)
            var ids = _child(store, user, USER_IDS)
            _ = _child(store, user, USER_DELETES)
            var index = store.nested_any_length(ids.client, ids.clock)
            store.nested_insert_any(ids.client, ids.clock, index, [any_int(client)])
            if client == store.client_id:
                if self.writer != name:
                    self.recorded = DeleteSet()
                self.writer = name
                self.writer_id = client
                self.record_client = user.client
                self.record_clock = user.clock
            self.observe(store, initial=initial)
        finally:
            store.select_root(previous)

    def replacement(self, store: Store) -> Bool:
        if self.writer == "":
            return False
        try:
            var user = _lookup(store, self.root, self.writer)
            if user.client == self.record_client and user.clock == self.record_clock:
                return False
            _ = _child(store, user, USER_IDS)
            _ = _child(store, user, USER_DELETES)
            return True
        except:
            # A deleted, incomplete or invalid entry must never prevent
            # ordinary document edits or cause us to recreate a removed key.
            return False

    def repair(mut self, mut store: Store) raises:
        """Carry observed attribution across a concurrent same-name mapping."""
        var user = _lookup(store, self.root, self.writer)
        var ids = _child(store, user, USER_IDS)
        var ds = _child(store, user, USER_DELETES)
        var index = store.nested_any_length(ids.client, ids.clock)
        for client in self.clients:
            if self.clients[client] != self.writer:
                continue
            var found = False
            for at in range(index):
                try:
                    if any_to_number(store.nested_get_any(ids.client, ids.clock, at)) == Float64(client):
                        found = True
                        break
                except:
                    continue
            if not found:
                store.nested_insert_any(ids.client, ids.clock, index, [any_int(client)])
                index += 1
        if len(self.recorded.clients) > 0:
            _append_deletes(store, ds, self.recorded)
        self.record_client = user.client
        self.record_clock = user.clock

    def record(mut self, mut store: Store, deletes: DeleteSet) raises -> Optional[ID]:
        if self.writer == "" or len(deletes.clients) == 0:
            return None
        var ds: Block
        try:
            var user = _lookup(store, self.root, self.writer)
            if user.client != self.record_client or user.clock != self.record_clock:
                return None
            ds = _child(store, user, USER_DELETES)
        except:
            return None
        _append_deletes(store, ds, deletes)
        self.recorded = merge_delete_sets(self.recorded, deletes)
        return ID(ds.client, ds.clock)

    def lookup(self, store: Store, client: Int, clock: Int = -1) raises -> String:
        if not self.enabled:
            return String()
        var preferred = self.clients.get(client, String())
        var fallback = String()
        var order = -1
        for blocks in store.blocks:
            for user in blocks:
                if user.deleted or user.parent_client >= 0 or user.parent != self.root:
                    continue
                if not user.has_parent_sub or user.kind != 7 or user.type_ref != 1:
                    continue
                var key = USER_IDS if clock < 0 else USER_DELETES
                var child: Block
                try:
                    child = _child(store, user, key)
                except:
                    continue
                var loc = store._type_head(child.client, child.clock)
                while loc.client_index >= 0:
                    var entry = store._get(loc)
                    if not entry.deleted:
                        if clock < 0 and entry.kind == 8:
                            for index in range(entry.length):
                                try:
                                    if any_to_number(any_at(entry.payload, index)) == Float64(client):
                                        if user.parent_sub == preferred:
                                            return preferred
                                        if user.map_order > order:
                                            order = user.map_order
                                            fallback = user.parent_sub
                                except:
                                    continue
                        elif clock >= 0 and entry.kind == 3:
                            var reader = Reader(payload_bytes(entry.payload))
                            try:
                                var ds = DeleteSet.read(reader)
                                if reader.remaining() == 0 and ds.is_deleted(ID(client, clock)):
                                    return user.parent_sub
                            except:
                                pass
                    if entry.right_client < 0:
                        break
                    loc = store._must_start(entry.right_client, entry.right_clock)
        return fallback


def _append_deletes(mut store: Store, ds: Block, deletes: DeleteSet) raises:
    var buf = Buf()
    deletes.write(buf)
    var index = store.nested_any_length(ds.client, ds.clock)
    store.nested_insert_bytes(ds.client, ds.clock, index, buf.as_list())
