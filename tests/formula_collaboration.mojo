from std.collections import List
from ymo.any import any_int, any_string
from ymo.doc import Doc, Target, manager, undo


comptime FORMULA = "formula"
comptime DATASET = "dataset"
comptime SETTINGS = "settings"
comptime TEXT = "text"
comptime MAP = "map"
comptime DATASET_ID = "synthetic-sample"
comptime MERGED_FORMULA = "-x+2"
comptime UNDONE_FORMULA = "x+2"


struct LocalState:
    var cursor: Int
    var intermediate: Int
    var result: Int

    def __init__(out self, cursor: Int, intermediate: Int, result: Int):
        self.cursor = cursor
        self.intermediate = intermediate
        self.result = result


def require(condition: Bool, message: String) raises:
    if not condition:
        raise Error(message)


def same_bytes(a: List[UInt8], b: List[UInt8]) -> Bool:
    if len(a) != len(b):
        return False
    for i in range(len(a)):
        if a[i] != b[i]:
            return False
    return True


def expect_shared(mut doc: Doc, formula: String) raises:
    require(len(doc.root_names()) == 3, "only three shared roots")
    doc.select_root(FORMULA, TEXT)
    require(doc.to_string() == formula, "formula convergence")
    doc.select_root(DATASET, MAP)
    require(doc.map_size() == 2, "dataset contains only identity/version")
    require(doc.map_get("id").text == DATASET_ID, "dataset identity")
    require(doc.map_get("version").number == 2, "dataset version")
    doc.select_root(SETTINGS, MAP)
    require(doc.map_size() == 2, "only agreed evaluation settings")
    require(doc.map_get("scale").number == 3, "scale setting")
    require(doc.map_get("bias").number == -1, "bias setting")


def evaluate_locally(mut doc: Doc, mut local: LocalState) raises:
    # Deliberately tiny synthetic evaluator, not a general expression parser.
    # Both dataset versions contain x=10; version 2 models a metadata refresh.
    var before_update = doc.encode_update()
    var before_vector = doc.encode_state_vector()
    doc.select_root(DATASET, MAP)
    require(doc.map_get("id").text == DATASET_ID, "known synthetic dataset")
    require(doc.map_get("version").number == 2, "known synthetic version")
    doc.select_root(FORMULA, TEXT)
    var formula = doc.to_string()
    if formula == MERGED_FORMULA:
        local.intermediate = -10 + 2
    elif formula == UNDONE_FORMULA:
        local.intermediate = 10 + 2
    else:
        raise Error("unsupported synthetic expression")
    doc.select_root(SETTINGS, MAP)
    local.result = local.intermediate * doc.map_get("scale").number + doc.map_get("bias").number
    require(same_bytes(before_vector, doc.encode_state_vector()), "evaluation must not create CRDT clocks")
    require(same_bytes(before_update, doc.encode_update()), "evaluation must not change replicated bytes")


def main() raises:
    var a = Doc(101, FORMULA, gc=False)
    a.insert(0, "x")
    a.select_root(DATASET, MAP)
    a.map_set("id", any_string(DATASET_ID))
    a.map_set("version", any_int(1))
    a.select_root(SETTINGS, MAP)
    a.map_set("scale", any_int(1))
    a.map_set("bias", any_int(0))
    var b = Doc(202, FORMULA, gc=False)
    b.apply_update(a.encode_update())
    # Attach after bootstrap, scoped to formula and default local origins.
    a.select_root(FORMULA, TEXT)
    manager(a, 0, Target(FORMULA))
    var local_a = LocalState(1, 111, 999)
    var local_b = LocalState(9, 222, 888)

    # Disconnected peers edit the same formula and distinct metadata/settings.
    a.insert(0, "-")
    a.select_root(DATASET, MAP)
    a.map_set("version", any_int(2))
    a.select_root(SETTINGS, MAP)
    a.map_set("scale", any_int(3))
    b.insert(1, "+2")
    b.select_root(SETTINGS, MAP)
    b.map_set("bias", any_int(-1))
    a.select_root(FORMULA, TEXT)
    b.select_root(FORMULA, TEXT)
    require(a.to_string() == "-x", "A retains offline edit")
    require(b.to_string() == "x+2", "B retains offline edit")
    b.select_root(DATASET, MAP)
    require(b.map_get("version").number == 1, "offline metadata remains isolated")
    a.select_root(SETTINGS, MAP)
    require(a.map_get("bias").number == 0, "offline setting remains isolated")

    # Capture both diffs before delivery; duplicate updates are harmless.
    var from_a = a.encode_diff(b.encode_state_vector())
    var from_b = b.encode_diff(a.encode_state_vector())
    a.apply_update(from_b)
    b.apply_update(from_a)
    a.apply_update(from_b)
    b.apply_update(from_a)
    expect_shared(a, MERGED_FORMULA)
    expect_shared(b, MERGED_FORMULA)
    require(len(a.undo.undo_stack) == 1, "remote edit excluded from local undo")

    evaluate_locally(a, local_a)
    require(local_a.result == -25, "A evaluates merged state")
    require(local_b.result == 888 and local_b.intermediate == 222, "A evaluation leaves B state independent")
    local_a.cursor = 4
    require(local_b.cursor == 9, "cursor awareness stays independent")
    evaluate_locally(b, local_b)
    require(local_b.result == -25, "B evaluates same shared state")

    a.select_root(FORMULA, TEXT)
    undo(a)
    expect_shared(a, UNDONE_FORMULA)
    b.select_root(FORMULA, TEXT)
    require(b.to_string() == MERGED_FORMULA, "undo is local until synchronization")
    var undone = a.encode_diff(b.encode_state_vector())
    b.apply_update(undone)
    b.apply_update(undone)
    expect_shared(b, UNDONE_FORMULA)
    evaluate_locally(a, local_a)
    require(local_a.result == 35, "undo result preserves remote +2")
    require(local_b.result == -25, "remote result remains local and stale until evaluation")
    evaluate_locally(b, local_b)
    require(local_b.result == 35, "both evaluators reflect selective undo")

    # A new receiver sees exactly the shared schema, never local derived values.
    var fresh = Doc(303, FORMULA, gc=False)
    fresh.apply_update(b.encode_update())
    expect_shared(fresh, UNDONE_FORMULA)
    require(local_a.cursor == 4 and local_b.cursor == 9, "synchronization never transports cursors")
    print("PASS formula collaboration: offline edits, multi-root convergence, duplicate delivery, selective undo, local-only evaluation and ephemeral state")
