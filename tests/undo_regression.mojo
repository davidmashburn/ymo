from std.collections import Dict, List
from ymo.binary import bytes_equal
from ymo.doc import Doc, manager, redo, stop_capturing, to_delta, undo
from ymo.doc import Edit, Event, Transaction, apply_delta, insert_edit, last_transaction, transact


def set_clock(mut doc: Doc, now_ms: Int):
    doc.undo.use_manual_clock = True
    doc.undo.manual_time_ms = now_ms


def expect_text(doc: Doc, expected: String, label: String) raises:
    if doc.to_string() != expected:
        raise Error(label + ": " + doc.to_string())


def expect_delta(doc: Doc, expected: String, label: String) raises:
    var actual = to_delta(doc)
    if actual != expected:
        raise Error(label + ": " + actual)


def check_clear_undo_redo() raises:
    var doc = Doc(1)
    doc.insert_with_mark(0, "abc", "bold", "true")
    manager(doc)
    doc.format_range(0, 3, "bold", "null")
    expect_delta(doc, "[{\"insert\":\"abc\"}]", "clear")
    undo(doc)
    expect_delta(doc, "[{\"insert\":\"abc\",\"attributes\":{\"bold\":true}}]", "undo clear")
    redo(doc)
    expect_delta(doc, "[{\"insert\":\"abc\"}]", "redo clear")
    undo(doc)
    expect_delta(doc, "[{\"insert\":\"abc\",\"attributes\":{\"bold\":true}}]", "second undo clear")


def check_replace_undo_redo() raises:
    var doc = Doc(2)
    doc.insert_with_mark(0, "abc", "bold", "true")
    manager(doc)
    doc.format_range(0, 3, "bold", "false")
    expect_delta(doc, "[{\"insert\":\"abc\",\"attributes\":{\"bold\":false}}]", "replace")
    undo(doc)
    expect_delta(doc, "[{\"insert\":\"abc\",\"attributes\":{\"bold\":true}}]", "undo replace")
    redo(doc)
    expect_delta(doc, "[{\"insert\":\"abc\",\"attributes\":{\"bold\":false}}]", "redo replace")
    undo(doc)
    expect_delta(doc, "[{\"insert\":\"abc\",\"attributes\":{\"bold\":true}}]", "second undo replace")


def check_clear_preserves_prior_history() raises:
    var doc = Doc(3)
    manager(doc)
    doc.insert_with_mark(0, "abc", "bold", "true")
    stop_capturing(doc)
    doc.format_range(0, 3, "bold", "null")
    undo(doc)
    expect_delta(doc, "[{\"insert\":\"abc\",\"attributes\":{\"bold\":true}}]", "clear keeps text")
    undo(doc)
    expect_delta(doc, "[]", "undo prior insert")


def check_embed_undo_redo() raises:
    var doc = Doc(4)
    manager(doc)
    doc.insert_embed(0, "{\"image\":\"sample\"}")
    undo(doc)
    if doc.visible_length() != 0:
        raise Error("undo embed insert")
    redo(doc)
    if doc.visible_length() != 1 or doc.embed_json(0) != "{\"image\":\"sample\"}":
        raise Error("redo embed insert")
    stop_capturing(doc)
    doc.delete(0, 1)
    undo(doc)
    if doc.embed_json(0) != "{\"image\":\"sample\"}":
        raise Error("undo embed delete")
    redo(doc)
    if doc.visible_length() != 0:
        raise Error("redo embed delete")


def check_json_undo_redo() raises:
    var doc = Doc(5, "array", "array")
    var values = List[String]()
    values.append("{\"v\":1}")
    values.append("true")
    manager(doc)
    doc.insert_json(0, values)
    undo(doc)
    if doc.any_length() != 0:
        raise Error("undo json insert")
    redo(doc)
    if doc.any_length() != 2 or doc.json_at(0) != "{\"v\":1}" or doc.json_at(1) != "true":
        raise Error("redo json insert")
    stop_capturing(doc)
    doc.delete(0, 1)
    undo(doc)
    if doc.any_length() != 2 or doc.json_at(0) != "{\"v\":1}" or doc.json_at(1) != "true":
        raise Error("undo json delete")
    redo(doc)
    if doc.any_length() != 1 or doc.json_at(0) != "true":
        raise Error("redo json delete")


def sample_bytes() -> List[UInt8]:
    var value = List[UInt8]()
    value.append(1)
    value.append(2)
    value.append(255)
    return value^


def check_binary_undo_redo() raises:
    var doc = Doc(6, "array", "array")
    var value = sample_bytes()
    manager(doc)
    doc.insert_bytes(0, value)
    undo(doc)
    if doc.any_length() != 0:
        raise Error("undo binary insert")
    redo(doc)
    if doc.any_length() != 1 or not bytes_equal(doc.get_bytes(0), value):
        raise Error("redo binary insert")
    stop_capturing(doc)
    doc.delete(0, 1)
    undo(doc)
    if doc.any_length() != 1 or not bytes_equal(doc.get_bytes(0), value):
        raise Error("undo binary delete")
    redo(doc)
    if doc.any_length() != 0:
        raise Error("redo binary delete")


def check_binary_map_undo_redo() raises:
    var doc = Doc(7, "map", "map")
    var original = sample_bytes()
    var replacement = List[UInt8]()
    replacement.append(42)
    doc.map_set_bytes("data", original)
    manager(doc)
    doc.map_set_bytes("data", replacement)
    undo(doc)
    if not bytes_equal(doc.map_get_bytes("data"), original):
        raise Error("undo binary map overwrite")
    redo(doc)
    if not bytes_equal(doc.map_get_bytes("data"), replacement):
        raise Error("redo binary map overwrite")
    stop_capturing(doc)
    doc.map_delete("data")
    undo(doc)
    if not bytes_equal(doc.map_get_bytes("data"), replacement):
        raise Error("undo binary map delete")
    redo(doc)
    if doc.map_has("data"):
        raise Error("redo binary map delete")


def check_default_capture_timeout() raises:
    var grouped = Doc(8)
    manager(grouped)
    set_clock(grouped, 1000)
    grouped.insert(0, "a")
    set_clock(grouped, 1499)
    grouped.insert(1, "b")
    undo(grouped)
    expect_text(grouped, "", "group below 500ms")

    var separate = Doc(9)
    manager(separate)
    set_clock(separate, 1000)
    separate.insert(0, "a")
    set_clock(separate, 1500)
    separate.insert(1, "b")
    undo(separate)
    expect_text(separate, "a", "split at 500ms")
    undo(separate)
    expect_text(separate, "", "undo earlier timeout group")


def check_capture_sliding_window() raises:
    var doc = Doc(10)
    manager(doc)
    set_clock(doc, 1000)
    doc.insert(0, "a")
    set_clock(doc, 1400)
    doc.insert(1, "b")
    set_clock(doc, 1800)
    doc.insert(2, "c")
    undo(doc)
    expect_text(doc, "", "timeout follows latest edit")


def check_custom_and_zero_timeout() raises:
    var custom = Doc(11)
    manager(custom, capture_timeout_ms=50)
    set_clock(custom, 1000)
    custom.insert(0, "a")
    set_clock(custom, 1049)
    custom.insert(1, "b")
    set_clock(custom, 1099)
    custom.insert(2, "c")
    undo(custom)
    expect_text(custom, "ab", "custom timeout boundary")
    undo(custom)
    expect_text(custom, "", "custom timeout prior group")

    var zero = Doc(12)
    manager(zero, capture_timeout_ms=0)
    set_clock(zero, 1000)
    zero.insert(0, "a")
    zero.insert(1, "b")
    undo(zero)
    expect_text(zero, "a", "zero timeout splits equal times")


def check_capture_boundaries() raises:
    var stopped = Doc(13)
    manager(stopped)
    set_clock(stopped, 1000)
    stopped.insert(0, "a")
    stop_capturing(stopped)
    stopped.insert(1, "b")
    undo(stopped)
    expect_text(stopped, "a", "stop capturing overrides clock")

    var quiet = Doc(14)
    manager(quiet)
    set_clock(quiet, 1000)
    quiet.insert(0, "a")
    set_clock(quiet, 1499)
    quiet.insert(1, "")
    set_clock(quiet, 1500)
    quiet.insert(1, "b")
    undo(quiet)
    expect_text(quiet, "a", "no-op does not renew timeout")

    var history = Doc(15)
    manager(history)
    set_clock(history, 1000)
    history.insert(0, "a")
    set_clock(history, 1500)
    history.insert(1, "b")
    undo(history)
    set_clock(history, 1510)
    history.insert(1, "c")
    undo(history)
    expect_text(history, "a", "edit after undo starts new group")
    redo(history)
    expect_text(history, "ac", "redo newest group")
    set_clock(history, 1520)
    history.insert(2, "d")
    undo(history)
    expect_text(history, "ac", "edit after redo starts new group")


def check_transaction_capture() raises:
    var doc = Doc(16)
    manager(doc, capture_timeout_ms=0)
    set_clock(doc, 1000)
    var edits = List[Edit]()
    edits.append(insert_edit(0, "a"))
    edits.append(insert_edit(1, "b"))
    _ = transact(doc, edits)
    undo(doc)
    expect_text(doc, "", "one undo per transaction with zero timeout")
    redo(doc)
    expect_text(doc, "ab", "redo whole transaction")
    var next_edits = List[Edit]()
    next_edits.append(insert_edit(2, "c"))
    next_edits.append(insert_edit(3, "d"))
    _ = transact(doc, next_edits)
    undo(doc)
    expect_text(doc, "ab", "separate outer transactions")
    undo(doc)
    expect_text(doc, "", "undo earlier outer transaction")


def check_delta_capture() raises:
    var doc = Doc(17)
    doc.insert(0, "abc")
    manager(doc, capture_timeout_ms=0)
    set_clock(doc, 1000)
    apply_delta(doc, "[{\"delete\":1},{\"insert\":\"X\"},{\"retain\":1},{\"insert\":\"Y\"}]")
    expect_text(doc, "XbYc", "apply delta")
    undo(doc)
    expect_text(doc, "abc", "one undo per delta with zero timeout")
    redo(doc)
    expect_text(doc, "XbYc", "redo whole delta")


def record_undo_event(event: Event, txn: Transaction, mut meta: Dict[String, String]) raises:
    if not txn.local:
        raise Error("undo and redo are local")
    meta["observed_payload"] = event.payload


def check_undo_redo_observers() raises:
    var doc = Doc(18)
    manager(doc)
    _ = doc.observe(record_undo_event)
    doc.insert(0, "hi")
    undo(doc)
    var undo_txn = last_transaction(doc)
    if undo_txn.meta["observed_payload"] != "[{\"delete\":2}]":
        raise Error("undo observer delta")
    redo(doc)
    var redo_txn = last_transaction(doc)
    if redo_txn.meta["observed_payload"] != "[{\"insert\":\"hi\"}]":
        raise Error("redo observer delta")


def main() raises:
    check_clear_undo_redo()
    check_replace_undo_redo()
    check_clear_preserves_prior_history()
    check_embed_undo_redo()
    check_json_undo_redo()
    check_binary_undo_redo()
    check_binary_map_undo_redo()
    check_default_capture_timeout()
    check_capture_sliding_window()
    check_custom_and_zero_timeout()
    check_capture_boundaries()
    check_transaction_capture()
    check_delta_capture()
    check_undo_redo_observers()
    print("undo regression tests passed")
