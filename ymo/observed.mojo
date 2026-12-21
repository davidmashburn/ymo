"""Opt-in observer boundaries for live, remote update-v1 delivery."""

from ymo.doc import Doc, array_event


def apply_observed_array_update(mut doc: Doc, update: List[UInt8]) raises -> String:
    """Apply one remote update and return its array delta, or "" for no event.

    The returned JSON delta may itself be an empty list. A duplicate or a
    pending dependency produces no notification. Use Doc.apply_update for
    silent history replay. Like that method, this does not stage or roll back.
    """
    if doc.kind != "array":
        raise Error("observed array update requires an array root")
    var owner = doc._open_event()
    var changed: Bool
    try:
        if not owner:
            raise Error("remote delivery requires its own event boundary")
        doc.apply_update(update)
        # array_event retains the last delta across no-ops. Detect integration
        # from clocks and deletions while the pre-update snapshot is available.
        changed = doc._event_changed()
    finally:
        doc._close_event(owner)
    return array_event(doc) if changed else String()
