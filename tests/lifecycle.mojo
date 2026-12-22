from ymo.doc import Doc, DocEvent, SUBDOCS, LOAD, SYNC, DESTROY, insert_doc, map_set_doc, open_subdoc, any_string
from ymo.any import _to_hex


def check_event(event: DocEvent) raises:
    if event.guid != "parent":
        raise Error("wrong doc")
    if event.kind == SUBDOCS:
        if len(event.added) == 1 and len(event.loaded) != 1:
            raise Error("missing load")
        if len(event.removed) == 1 and event.removed[0].guid != "child":
            raise Error("missing removal")
    elif event.kind != SYNC and event.kind != LOAD and event.kind != DESTROY:
        raise Error("unexpected event")


def reject(event: DocEvent) raises:
    raise Error("detached observer")


def main() raises:
    var parent = Doc(1, "array", "array", guid=String("parent"), collection_id="books")
    _ = parent.observe_doc(check_event)
    parent.unobserve(parent.observe_doc(reject))
    var child = Doc(2, gc=False, guid=String("child"), auto_load=True, meta=any_string("flag"))
    child.insert(0, "separate")
    insert_doc(parent, 0, child)
    var update = parent.encode_update()
    if _to_hex(update) != "010101000901056172726179056368696c64760302676379086175746f4c6f616478046d6574617704666c616700":
        raise Error("Yjs subdoc options")
    insert_doc(parent, 1, child)
    if len(parent.get_subdocs()) != 2 or len(parent.get_subdoc_guids()) != 1:
        raise Error("distinct items with same guid")
    parent.delete(0, 1)
    if len(parent.get_subdocs()) != 1 or parent.get_subdocs()[0].clock != 1:
        raise Error("removed item")
    var peer = Doc(3, "array", "array", collection_id="library")
    peer.apply_update(update)
    peer.apply_update(update)
    if len(peer.get_subdocs()) != 1:
        raise Error("duplicate")
    var opened = open_subdoc(peer.get_subdocs()[0], 4)
    if opened.store.gc or not opened.should_load or opened.guid != "child" or opened.meta.text != "flag":
        raise Error("options")
    if opened.collection_id != "library" or opened.to_string() != "":
        raise Error("parent contents leaked")
    opened.apply_update(child.encode_update())
    if opened.to_string() != "separate":
        raise Error("child sync")
    var dictionary = Doc(5, "map", "map")
    var other = Doc(6)
    map_set_doc(dictionary, "doc", other)
    var remote = Doc(7, "map", "map")
    remote.apply_update_v2(dictionary.encode_update_v2())
    if remote.get_subdocs()[0].should_load or other.guid == dictionary.guid or len(other.guid.as_bytes()) != 36:
        raise Error("lazy or unique guid")
    remote.load_subdoc(5, 0)
    remote.load_subdoc(5, 0)
    if not remote.get_subdocs()[0].should_load:
        raise Error("load")
    parent.mark_synced()
    parent.mark_synced(False)
    if not parent.is_loaded or parent.is_synced:
        raise Error("sync state")
    parent.destroy()
    parent.destroy()
    if not parent.is_destroyed or len(parent.get_subdocs()) > 0:
        raise Error("destroy")
