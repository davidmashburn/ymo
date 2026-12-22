from ymo.any import any_string, _to_hex
from ymo.doc import Doc, DocEvent, DESTROY, SUBDOCS, manager, undo, redo
from ymo.subdocs import SubdocHandle, SubdocSession


def same_handle(a: SubdocHandle, b: SubdocHandle) -> Bool:
    return a.owner == b.owner and a.slot == b.slot and a.generation == b.generation


def retired(mut session: SubdocSession, handle: SubdocHandle) raises:
    var rejected = False
    try:
        _ = session.doc(handle).to_string()
    except:
        rejected = True
    if not rejected:
        raise Error("retired or foreign child handle remained usable")


def reject_destroy(event: DocEvent) raises:
    if event.kind == DESTROY:
        raise Error("child destroy observer")


def reject_attachment(event: DocEvent) raises:
    if event.kind == SUBDOCS and len(event.added) > 0:
        raise Error("parent attachment observer")


def ownership_and_sync() raises:
    var parent = Doc(1, "array", "array", guid=String("parent"), collection_id="library")
    var local = SubdocSession(parent^)
    var first = Doc(101, gc=False, guid=String("same"), auto_load=True, meta=any_string("note"))
    first.insert(0, "initial")
    var a = local.insert(0, first^)
    var second = Doc(102, guid=String("same"))
    second.insert(0, "second")
    var b = local.insert(1, second^)
    local.doc(a).insert(7, "!")
    if same_handle(a, b) or len(local.parent.get_subdoc_guids()) != 1:
        raise Error("same GUID conflated child instances")
    if local.doc(a).to_string() != "initial!" or local.doc(b).to_string() != "second":
        raise Error("adoption copied or lost child state")
    if local.doc(a).store.client_id != 1 or local.doc(b).store.client_id != 1:
        raise Error("parent actor was not assigned to adopted child")
    # Exact fixture from the pinned Yjs 13.6.33 oracle. A parent update carries
    # two references and options, while each child's content syncs separately.
    var wire = "0102010009010561727261790473616d65760302676379086175746f4c6f616478046d65746177046e6f74658901000473616d65760000"
    if _to_hex(local.parent.encode_update()) != wire:
        raise Error("Yjs parent reference fixture " + _to_hex(local.parent.encode_update()))
    var remote_parent = Doc(3, "array", "array", collection_id="remote")
    var remote = SubdocSession(remote_parent^)
    remote.parent.apply_update_v2(local.parent.encode_update_v2())
    var ra = remote.handle(1, 0)
    var rb = remote.handle(1, 1)
    if remote.doc(ra).to_string() != "" or remote.doc(rb).to_string() != "":
        raise Error("parent synchronization leaked child state")
    if remote.doc(ra).collection_id != "remote" or remote.doc(ra).store.gc or remote.doc(ra).meta.text != "note":
        raise Error("remote child options")
    if not remote.doc(ra).auto_load or not remote.doc(ra).should_load or remote.doc(rb).should_load:
        raise Error("remote load policy")
    remote.doc(ra).apply_update(local.doc(a).encode_update())
    remote.doc(rb).apply_update_v2(local.doc(b).encode_update_v2())
    if remote.doc(rb).to_string() != "second":
        raise Error("independent second child synchronization")
    local.doc(a).insert(0, "A")
    remote.doc(ra).insert(8, "B")
    var local_delta = local.doc(a).encode_diff_v2(remote.doc(ra).encode_state_vector())
    remote.doc(ra).apply_update_v2(local_delta)
    var remote_delta = remote.doc(ra).encode_diff(local.doc(a).encode_state_vector())
    local.doc(a).apply_update(remote_delta)
    if local.doc(a).to_string() != "Ainitial!B" or remote.doc(ra).to_string() != "Ainitial!B":
        raise Error("concurrent child convergence")
    var child_wire = "030165000401047465787407696e697469616c01030084010001420201008465060121446500014100"
    if _to_hex(local.doc(a).encode_update()) != child_wire or _to_hex(remote.doc(ra).encode_update()) != child_wire:
        raise Error("Yjs independently converged child fixture")
    if _to_hex(local.parent.encode_update()) != wire or _to_hex(remote.parent.encode_update()) != wire:
        raise Error("child synchronization changed parent wire")
    # Existing tokens survive List growth; they identify a slot, not its address.
    for index in range(12):
        var child = Doc(200 + index, guid=String("same"))
        _ = local.insert(index + 2, child^)
    local.doc(a).insert(10, "!")
    if local.doc(a).to_string() != "Ainitial!B!" or local.doc(b).to_string() != "second":
        raise Error("collection growth changed live child identity")
    retired(remote, a)
    # Loading keeps identity. A direct parent unload replaces even an already
    # lazy instance; generation, not GUID or load flags, detects that boundary.
    remote.doc(rb).load()
    remote.reconcile()
    if not same_handle(remote.handle(1, 1), rb) or not remote.descriptor(rb).should_load:
        raise Error("child load did not reach parent or replaced identity")
    remote.parent.destroy_subdoc(1, 1)
    var replacement = remote.handle(1, 1)
    retired(remote, rb)
    if same_handle(replacement, rb) or remote.doc(replacement).should_load or remote.doc(replacement).to_string() != "":
        raise Error("unload did not open a fresh lazy instance")
    remote.parent.destroy_subdoc(1, 1)
    var lazy_replacement = remote.handle(1, 1)
    retired(remote, replacement)
    if same_handle(lazy_replacement, replacement):
        raise Error("unloading an already lazy child reused identity")
    remote.parent.load_subdoc(1, 1)
    if not remote.doc(lazy_replacement).should_load:
        raise Error("direct parent load did not reach child")
    remote.doc(ra).mark_synced()
    remote.doc(ra).destroy()
    var fresh = remote.handle(1, 0)
    retired(remote, ra)
    if remote.doc(fresh).should_load or remote.doc(fresh).is_loaded or remote.doc(fresh).is_synced:
        raise Error("replacement retained runtime state")
    if not remote.doc(fresh).auto_load or remote.doc(fresh).store.gc or remote.doc(fresh).meta.text != "note":
        raise Error("replacement lost persistent options")
    var again = remote.unload(fresh)
    retired(remote, fresh)
    remote.doc(again).apply_update(local.doc(a).encode_update())
    if remote.doc(again).to_string() != "Ainitial!B!":
        raise Error("replacement could not independently resync")
    for _ in range(32):
        var previous = lazy_replacement
        lazy_replacement = remote.unload(previous)
        retired(remote, previous)
        if not same_handle(remote.handle(1, 0), again):
            raise Error("unloading sibling changed a live handle")
    if len(remote._entries) != 2:
        raise Error("unload churn retained retired storage")
    remote.parent.delete(1, 1)
    remote.reconcile()
    retired(remote, lazy_replacement)
    if len(remote.handles()) != 1:
        raise Error("parent removal did not retire child")
    remote.parent.destroy()
    remote.reconcile()
    retired(remote, again)
    if len(remote.handles()) != 0:
        raise Error("destroyed parent retained live child handles")
    remote.destroy()
    local.destroy()


def replacement_and_undo() raises:
    var parent = Doc(20, "map", "map")
    var session = SubdocSession(parent^)
    var old = Doc(21, guid=String("repeat"))
    old.insert(0, "old")
    var a = session.map_set("entry", old^)
    manager(session.parent, 0)
    var next = Doc(22, guid=String("repeat"))
    next.insert(0, "next")
    var b = session.map_set("entry", next^)
    retired(session, a)
    if session.doc(b).to_string() != "next":
        raise Error("replacement discarded adopted child")
    undo(session.parent)
    var restored = session.handles()[0]
    retired(session, b)
    if same_handle(restored, a) or session.doc(restored).guid != "repeat":
        raise Error("undo resurrected the old live handle")
    if session.doc(restored).to_string() != "" or session.doc(restored).should_load:
        raise Error("undo must restore a fresh empty lazy child, like Yjs")
    redo(session.parent)
    var redone = session.handles()[0]
    retired(session, restored)
    if same_handle(redone, b) or session.doc(redone).to_string() != "" or session.doc(redone).should_load:
        raise Error("redo reused an instance or retained content")
    session.parent.map_delete("entry")
    session.reconcile()
    retired(session, redone)
    if len(session.handles()) != 0:
        raise Error("map removal retained child")
    session.destroy()


def destroy_errors() raises:
    var parent = Doc(30, "array", "array")
    var session = SubdocSession(parent^)
    var child = Doc(31)
    _ = child.observe_doc(reject_destroy)
    var a = session.insert(0, child^)
    var second = Doc(32)
    var b = session.insert(1, second^)
    var raised = False
    try:
        session.destroy()
    except:
        raised = True
    if not raised or not session.parent.is_destroyed or len(session.handles()) != 0:
        raise Error("destroy observer lost or prevented complete retirement")
    retired(session, a)
    retired(session, b)
    session.destroy()


def committed_observer_error() raises:
    var parent = Doc(40, "array", "array")
    _ = parent.observe_doc(reject_attachment)
    var session = SubdocSession(parent^)
    var child = Doc(41)
    child.insert(0, "retained")
    var raised = False
    try:
        _ = session.insert(0, child^)
    except:
        raised = True
    if not raised or len(session.handles()) != 1:
        raise Error("attachment observer error or committed membership was lost")
    var handle = session.handle(40, 0)
    if session.doc(handle).to_string() != "retained":
        raise Error("committed observer error discarded the adopted child")
    session.destroy()


def main() raises:
    ownership_and_sync()
    replacement_and_undo()
    destroy_errors()
    committed_observer_error()
