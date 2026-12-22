"""Build the golden Any test with a temporary payload-union codec on nightly."""

from pathlib import Path
import os
import shutil
import subprocess
import tempfile


ROOT = Path(__file__).resolve().parents[2]
SCALAR = """
union _Scalar:
    case missing()
    case nothing()
    case boolean(Bool)


def _wire_tag(value: _Scalar) -> Int:
    match value:
        case .missing():
            return ANY_UNDEFINED
        case .nothing():
            return ANY_NULL
        case .boolean(flag):
            return ANY_TRUE if flag else ANY_FALSE


def _scalar(tag: Int) raises -> _Scalar:
    if tag == ANY_UNDEFINED:
        return .missing()
    if tag == ANY_NULL:
        return .nothing()
    if tag == ANY_TRUE or tag == ANY_FALSE:
        return .boolean(tag == ANY_TRUE)
    raise Error("not a scalar tag")


def _legacy(value: _Scalar) -> AnyValue:
    match value:
        case .missing():
            return any_undefined()
        case .nothing():
            return any_null()
        case .boolean(flag):
            return any_bool(flag)


"""


def trial(source: str) -> str:
    changes = {
        "def _write_any(": SCALAR + "def _write_any(",
        "        buf.write_byte(value.tag)\n        return":
            "        buf.write_byte(_wire_tag(_scalar(value.tag)))\n        return",
        "    if tag == ANY_UNDEFINED:\n        return any_undefined()\n"
        "    if tag == ANY_NULL:\n        return any_null()":
            "    if tag == ANY_UNDEFINED or tag == ANY_NULL or tag == ANY_TRUE or tag == ANY_FALSE:\n"
            "        return _legacy(_scalar(tag))",
        "    if tag == ANY_FALSE:\n        return any_bool(False)\n"
        "    if tag == ANY_TRUE:\n        return any_bool(True)\n": "",
    }
    for old, new in changes.items():
        if source.count(old) != 1:
            raise RuntimeError(f"codec changed, check trial replacement for {old!r}")
        source = source.replace(old, new)
    return source


with tempfile.TemporaryDirectory() as tmp:
    work = Path(tmp)
    shutil.copytree(ROOT / "ymo", work / "ymo")
    codec = work / "ymo/any.mojo"
    codec.write_text(trial(codec.read_text()))
    suites = ("any_contract", "any_numeric", "binary", "delete_set", "text")
    # Isolate imports from the stable package. The export checker separately
    # expects XML and typed-embed streams absent from this targeted build.
    subprocess.run(
        ["sh", str(ROOT / "tests/run.sh"), *(str(ROOT / f"tests/{s}.mojo") for s in suites)],
        cwd=work, check=True, env={**os.environ, "YMO_CHECK_EXPORTS": "0"},
    )
    print("PASS scalar union codec with legacy AnyValue and golden v1/v2 updates")
