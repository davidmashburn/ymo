"""Owned child documents with explicit reconciliation of parent lifecycle.

Parent updates carry references and options only. Apply child updates separately
through ``session.doc(handle)``. Reconcile after changing ``session.parent`` or
calling a child's ``load``/``destroy`` directly. Accessors reconcile as well.
References borrow the session; handles remain valid across collection growth.
Reconcile and session operations require a closed parent transaction.
Removal, unload, replacement and undo invalidate old handles, even for the same
GUID. Unload and undo create empty children that a provider may sync again.
"""
from std.collections import List, Optional
from ymo.doc import Doc, Target, insert_doc, map_set_doc, open_subdoc
from ymo.lifecycle import Subdoc, new_guid


struct SubdocHandle(ImplicitlyCopyable):
    """Opaque identity belonging to one session, with a generation per slot."""
    var owner: String
    var slot: Int
    var generation: Int

    def __init__(out self, owner: String, slot: Int, generation: Int):
        self.owner = owner
        self.slot = slot
        self.generation = generation


struct _OwnedSubdoc:
    var generation: Int
    var descriptor: Subdoc
    var doc: Optional[Doc]

    def __init__(out self, descriptor: Subdoc, var doc: Doc):
        self.generation = 0
        self.descriptor = descriptor
        self.doc = Optional[Doc](doc^)


def _same_handle(a: Subdoc, b: Subdoc) -> Bool:
    return a.client == b.client and a.clock == b.clock and a.generation == b.generation


def _find(children: List[Subdoc], child: Subdoc) -> Int:
    for index in range(len(children)):
        if _same_handle(children[index], child):
            return index
    return -1


struct SubdocSession:
    """Own one parent and its immediate child Docs without copying their state.

    Move a Doc into the session and move local children into insert/map_set.
    Remote references open empty children. GUIDs are provider routing metadata,
    so two handles with the same GUID still own separate document instances.
    A provider explicitly decides which child updates to exchange.
    Call destroy() to close the parent and all immediate children and emit their
    lifecycle events. Nested owned sessions and automatic network sync are not
    part of this collection.
    """
    var parent: Doc
    var _owner: String
    var _entries: List[_OwnedSubdoc]
    var _closed: Bool
    var _root: String
    var _kind: String

    def __init__(out self, var parent: Doc, root: String = "text", kind: String = "text") raises:
        self.parent = parent^
        self._owner = new_guid()
        self._entries = List[_OwnedSubdoc]()
        self._closed = False
        self._root = root
        self._kind = kind
        self.reconcile()

    def _check(self, handle: SubdocHandle) raises -> Int:
        if self._closed or handle.owner != self._owner or handle.slot < 0 or handle.slot >= len(self._entries):
            raise Error("invalid subdocument handle")
        if not self._entries[handle.slot].doc or self._entries[handle.slot].generation != handle.generation:
            raise Error("retired subdocument handle")
        return handle.slot

    def _store(mut self, descriptor: Subdoc, var child: Doc) -> SubdocHandle:
        for index in range(len(self._entries)):
            if not self._entries[index].doc:
                self._entries[index].generation += 1
                self._entries[index].descriptor = descriptor
                self._entries[index].doc = Optional[Doc](child^)
                return SubdocHandle(self._owner, index, self._entries[index].generation)
        var slot = len(self._entries)
        self._entries.append(_OwnedSubdoc(descriptor, child^))
        return SubdocHandle(self._owner, slot, 0)

    def _retire(mut self, index: Int) raises:
        if self._entries[index].doc:
            try:
                self._entries[index].doc.value().destroy()
            finally:
                self._entries[index].doc = None

    def _retire_all(mut self) raises:
        var failure: Optional[String] = None
        for index in range(len(self._entries)):
            try:
                self._retire(index)
            except e:
                failure = String(e)
        if failure:
            raise Error(failure.value())

    def reconcile(mut self) raises:
        """Apply canonical membership/generation and forward load/destroy requests."""
        if self._closed:
            return
        if self.parent.event_depth > 0:
            raise Error("subdocument reconciliation requires a closed parent transaction")
        if self.parent.is_destroyed:
            self._closed = True
            self._retire_all()
            return
        var children = self.parent.get_subdocs()
        for index in range(len(self._entries)):
            if not self._entries[index].doc:
                continue
            var descriptor = self._entries[index].descriptor
            var at = _find(children, descriptor)
            if at < 0:
                continue
            if self._entries[index].doc.value().is_destroyed:
                self.parent.destroy_subdoc(descriptor.client, descriptor.clock)
            elif self._entries[index].doc.value().should_load and not children[at].should_load:
                self.parent.load_subdoc(descriptor.client, descriptor.clock)
        children = self.parent.get_subdocs()
        for index in range(len(self._entries)):
            if not self._entries[index].doc:
                continue
            var at = _find(children, self._entries[index].descriptor)
            if at < 0:
                self._retire(index)
            else:
                self._entries[index].descriptor = children[at]
                self._entries[index].doc.value().should_load = children[at].should_load
        for child in children:
            var found = False
            for index in range(len(self._entries)):
                if self._entries[index].doc and _same_handle(self._entries[index].descriptor, child):
                    found = True
                    break
            if not found:
                var opened = open_subdoc(child, self.parent.store.client_id, self._root, self._kind)
                _ = self._store(child, opened^)

    def doc(mut self, handle: SubdocHandle) raises -> ref[self._entries[handle.slot].doc.value()] Doc:
        """Borrow the same mutable child until its handle is retired."""
        self.reconcile()
        return self._entries[self._check(handle)].doc.value()

    def descriptor(mut self, handle: SubdocHandle) raises -> Subdoc:
        self.reconcile()
        return self._entries[self._check(handle)].descriptor

    def handles(mut self) raises -> List[SubdocHandle]:
        self.reconcile()
        var result = List[SubdocHandle]()
        for index in range(len(self._entries)):
            if self._entries[index].doc:
                result.append(SubdocHandle(self._owner, index, self._entries[index].generation))
        return result^

    def handle(mut self, client: Int, clock: Int) raises -> SubdocHandle:
        self.reconcile()
        for index in range(len(self._entries)):
            if self._entries[index].doc:
                var child = self._entries[index].descriptor
                if child.client == client and child.clock == clock:
                    return SubdocHandle(self._owner, index, self._entries[index].generation)
        raise Error("missing subdocument")

    def _adopt(mut self, client: Int, clock: Int, var child: Doc) raises -> SubdocHandle:
        for descriptor in self.parent.get_subdocs():
            if descriptor.client == client and descriptor.clock == clock:
                # Yjs assigns the integrating parent's actor to a local child.
                child.store.client_id = self.parent.store.client_id
                if child.collection_id == "":
                    child.collection_id = descriptor.collection_id
                child.should_load = descriptor.should_load
                return self._store(descriptor, child^)
        raise Error("missing integrated subdocument")

    def insert(mut self, index: Int, var child: Doc, target: Optional[Target] = None) raises -> SubdocHandle:
        self.reconcile()
        if self._closed or child.is_destroyed:
            raise Error("cannot attach a destroyed document")
        var client = self.parent.store.client_id
        var clock = self.parent.store.state(client)
        try:
            insert_doc(self.parent, index, child, target)
        except e:
            for descriptor in self.parent.get_subdocs():
                if descriptor.client == client and descriptor.clock == clock:
                    _ = self._adopt(client, clock, child^)
                    break
            raise Error(String(e))
        var result = self._adopt(client, clock, child^)
        self.reconcile()
        return result

    def map_set(mut self, key: String, var child: Doc, target: Optional[Target] = None) raises -> SubdocHandle:
        self.reconcile()
        if self._closed or child.is_destroyed:
            raise Error("cannot attach a destroyed document")
        var client = self.parent.store.client_id
        var clock = self.parent.store.state(client)
        try:
            map_set_doc(self.parent, key, child, target)
        except e:
            for descriptor in self.parent.get_subdocs():
                if descriptor.client == client and descriptor.clock == clock:
                    _ = self._adopt(client, clock, child^)
                    break
            raise Error(String(e))
        var result = self._adopt(client, clock, child^)
        self.reconcile()
        return result

    def load(mut self, handle: SubdocHandle) raises:
        var child = self.descriptor(handle)
        self.parent.load_subdoc(child.client, child.clock)
        self.reconcile()

    def unload(mut self, handle: SubdocHandle) raises -> SubdocHandle:
        """Destroy this instance and return its fresh, lazy replacement handle."""
        var child = self.descriptor(handle)
        self.parent.destroy_subdoc(child.client, child.clock)
        return self.handle(child.client, child.clock)

    def destroy(mut self) raises:
        if self._closed:
            return
        self._closed = True
        try:
            self.parent.destroy()
        finally:
            self._retire_all()
