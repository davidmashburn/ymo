"""Return the root array notification for one live update-v1 delivery."""

from ymo.doc import Doc, array_event, equal_snapshots, last_transaction, snapshot


def apply_observed_array_update(mut doc: Doc, update: List[UInt8]) raises -> String:
    """Apply one remote update and return its array delta, or "" for no event.

    A delta may itself be an empty list. A duplicate or pending dependency
    produces no notification. Like Doc.apply_update, this does not roll back.
    """
    if doc.kind != "array":
        raise Error("observed array update requires an array root")
    if doc.event_depth or doc._in_observer:
        raise Error("remote delivery requires its own event boundary")
    # A write from an editing observer can replace the remote transaction
    # before apply_update returns, making its last delta ambiguous.
    for sub in doc._observers:
        if sub.edit:
            raise Error("observed delivery does not support editing observers")
    # A no-op retains the last transaction. Compare integrated clocks and
    # deletions so both duplicates and delete-only changes are unambiguous.
    var before = snapshot(doc)
    doc.apply_update(update)
    if equal_snapshots(before, snapshot(doc)):
        return String()
    var txn = last_transaction(doc)
    for target in txn.changed:
        if target.is_root() and target.root == doc.store.root:
            return array_event(doc)
    return String()
