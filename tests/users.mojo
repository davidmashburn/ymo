from ymo.doc import Doc, attach_user_data, set_user_mapping, user_of, user_of_deleted, set_user
from ymo.any import _from_hex, _to_hex
from ymo.doc import Transaction, transact, delete_edit, any_int
from ymo.delete_set import DeleteSet


def editor_only(txn: Transaction, deletes: DeleteSet) -> Bool:
    return txn.has_origin and txn.origin == "editor" and len(txn.changed) == 1 and len(deletes.clients) > 0


def concurrent_history() raises:
    var seed = Doc(5)
    set_user_mapping(seed, 5, "shared")
    seed.insert(0, "abc")
    seed.delete(1, 1)
    var a = Doc(10)
    a.apply_update(seed.encode_update())
    set_user_mapping(a, 10, "shared")
    var late = Doc(15)
    late.apply_update_v2(seed.encode_update_v2())
    set_user_mapping(late, 15, "shared")
    late.delete(0, 1)
    a.apply_update_v2(late.encode_update_v2())
    var b = Doc(20)
    set_user_mapping(b, 20, "shared")
    b.insert(0, "b2")
    b.delete(1, 1)
    var left = a.encode_update()
    var right = b.encode_update_v2()
    b.apply_update(left)
    a.apply_update_v2(right)
    b.apply_update(a.encode_diff(b.encode_state_vector()))
    a.apply_update_v2(b.encode_diff_v2(a.encode_state_vector()))
    var before = _to_hex(a.encode_update())
    a.apply_update_v2(right)
    if _to_hex(a.encode_update()) != before:
        raise Error("historical repair repeated")
    var reader = Doc(30)
    reader.apply_update_v2(a.encode_update_v2())
    attach_user_data(reader)
    for client in [5, 10, 15, 20]:
        if user_of(reader, client) != "shared":
            raise Error("lost imported client " + String(client))
    # Yjs 13.6.33 ports the IDs but loses the losing entry's delete sets.
    # Native Ymo deliberately preserves both imported and local history.
    for clock in [4, 5]:
        if user_of_deleted(reader, 5, clock) != "shared":
            raise Error("lost imported delete " + String(clock))
    if user_of_deleted(reader, 20, 5) != "shared" or user_of_deleted(reader, 5, 6) != "":
        raise Error("wrong winning delete history")

    # A newer mapping to another name must not be copied back to shared.
    set_user_mapping(a, 15, "other")
    b.apply_update(a.encode_diff(b.encode_state_vector()))
    var c = Doc(40)
    set_user_mapping(c, 40, "shared")
    var replacement = c.encode_update_v2()
    c.apply_update(b.encode_update())
    b.apply_update_v2(replacement)
    c.apply_update_v2(b.encode_diff_v2(c.encode_state_vector()))
    b.apply_update(c.encode_diff(b.encode_state_vector()))
    a.apply_update_v2(b.encode_diff_v2(a.encode_state_vector()))
    var next_reader = Doc(50)
    next_reader.apply_update(b.encode_update())
    attach_user_data(next_reader)
    for client in [5, 10, 20, 40]:
        if user_of(next_reader, client) != "shared":
            raise Error("lost client on second overwrite " + String(client))
    if user_of(next_reader, 15) != "other":
        raise Error("reassigned client resurrected")
    if user_of_deleted(next_reader, 5, 4) != "shared" or user_of_deleted(next_reader, 5, 5) != "shared":
        raise Error("lost historical deletes on second overwrite")

    # An explicit removal ends recording for every writer that sees it.
    # The third writer receives removal and causal recreation in one update.
    b.select_root("users", "map")
    b.map_delete("shared")
    b.select_root("text", "text")
    c.apply_update_v2(b.encode_diff_v2(c.encode_state_vector()))
    set_user_mapping(b, 60, "shared")
    var recreated = b.encode_update()
    a.apply_update(recreated)
    c.apply_update(recreated)
    b.apply_update_v2(a.encode_diff_v2(b.encode_state_vector()))
    b.apply_update(c.encode_diff(b.encode_state_vector()))
    var cleared = Doc(70)
    cleared.apply_update_v2(b.encode_update_v2())
    attach_user_data(cleared)
    for client in [5, 10, 20, 40]:
        if user_of(cleared, client) != "":
            raise Error("cleared mapping resurrected " + String(client))
    if user_of(cleared, 60) != "shared" or user_of(cleared, 15) != "other":
        raise Error("removal affected another mapping")
    if user_of_deleted(cleared, 5, 4) != "" or user_of_deleted(cleared, 5, 5) != "":
        raise Error("cleared delete history resurrected")


def remap() raises:
    # A live reader remembers the most recent assignment, whereas a reader
    # attaching after the fact only has the replicated map iteration order.
    var source = Doc(81)
    var reader = Doc(82)
    attach_user_data(reader)
    for name in ["first", "second", "first"]:
        set_user_mapping(source, 81, name)
        reader.apply_update_v2(source.encode_diff_v2(reader.encode_state_vector()))
        if user_of(source, 81) != name or user_of(reader, 81) != name:
            raise Error("stale user mapping " + name)
    var late = Doc(83)
    late.apply_update(source.encode_update())
    attach_user_data(late)
    if user_of(late, 81) != "second":
        raise Error("missing JS Map insertion order on initial read")


def main() raises:
    remap()
    # Yjs 13.6.33 after its asynchronous PermanentUserData observer has run.
    var oracle = "01080100270105757365727305616c69636501270001000369647300270001000264730008000101017d01040104746578740161810104018401050163030001020501010105010101010501"
    var source = Doc(1)
    set_user_mapping(source, 1, "alice")
    source.insert(0, "abc")
    source.delete(1, 1)
    if source.to_string() != "ac" or _to_hex(source.encode_update()) != oracle:
        raise Error(_to_hex(source.encode_update()))
    var peer = Doc(2)
    peer.apply_update(_from_hex(oracle))
    attach_user_data(peer)
    if user_of(peer, 1) != "alice" or user_of_deleted(peer, 1, 5) != "alice":
        raise Error("missing attribution")
    if user_of_deleted(peer, 1, 4) != "" or user_of(peer, 2) != "":
        raise Error("false attribution")
    set_user_mapping(peer, 2, "bob")
    peer.delete(0, 1)
    source.apply_update_v2(peer.encode_diff_v2(source.encode_state_vector()))
    if user_of_deleted(source, 1, 4) != "bob" or user_of(source, 2) != "bob":
        raise Error("remote attribution")
    if source.to_string() != "c":
        raise Error("selection")
    var local = Doc(3)
    set_user(local, 3, "private")
    if _to_hex(local.encode_update()) != "0000":
        raise Error("local mapping escaped")

    # Both writers independently created the same user before receiving the
    # other map. Their author IDs and deletes must reach an uninvolved peer.
    var a = Doc(10)
    var b = Doc(20)
    set_user_mapping(a, 10, "shared")
    set_user_mapping(b, 20, "shared")
    a.insert(0, "a1")
    b.insert(0, "b2")
    a.delete(1, 1)
    b.delete(1, 1)
    var left = a.encode_update()
    var right = b.encode_update_v2()
    b.apply_update(left)
    a.apply_update_v2(right)
    var after = _to_hex(a.encode_update())
    a.apply_update_v2(right)
    if _to_hex(a.encode_update()) != after:
        raise Error("duplicate user repair")
    b.apply_update(a.encode_diff(b.encode_state_vector()))
    var reader = Doc(30)
    reader.apply_update_v2(b.encode_update_v2())
    attach_user_data(reader)
    for client in [10, 20]:
        if user_of(reader, client) != "shared" or user_of_deleted(reader, client, 5) != "shared":
            raise Error("lost attribution for " + String(client))
    if _to_hex(a.encode_state_vector()) != _to_hex(b.encode_state_vector()):
        raise Error("mapping did not converge")

    concurrent_history()

    var filtered = Doc(40)
    set_user_mapping(filtered, 40, "writer", filter=editor_only)
    filtered.insert(0, "abc")
    filtered.delete(0, 1)
    _ = transact(filtered, [delete_edit(0, 1)], String("editor"))
    if user_of_deleted(filtered, 40, 4) != "" or user_of_deleted(filtered, 40, 5) != "writer":
        raise Error("delete filter")
    filtered.select_root("users", "map")
    filtered.map_delete("writer")
    filtered.select_root("text", "text")
    filtered.delete(0, 1)
    if user_of(filtered, 40) != "" or filtered.to_string() != "":
        raise Error("deleted mapping resurrected")
    filtered.select_root("users", "map")
    filtered.map_set("writer", any_int(1))
    filtered.select_root("text", "text")
    filtered.insert(0, "x")
    filtered.delete(0, 1)
    if filtered.to_string() != "":
        raise Error("malformed metadata blocked unrelated edit")
