#!/bin/sh
# Invoke in each compiler environment separately. Experimental features are
# advisory. Never run programs with potentially invalid references.
set -eu
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
cd "$work"
mojo --version
printf 'host=%s flags=mojo build -O0\n' "$(uname -sm)"
failed=0
probe() {
    name=$1
    mode=$2
    cat > "$name.mojo"
    rc=0
    mojo build -O0 "$name.mojo" -o "$name.bin" > "$name.log" 2>&1 || rc=$?
    printf '%s build=%s ' "$name" "$rc"
    if [ "$mode" = reject ] || [ "$mode" = incomplete ]; then
        if [ "$rc" -eq 0 ]; then printf 'accepted (compile only) '; fi
        if [ "$mode" = reject ] && { [ "$rc" -eq 0 ] || ! grep -Fq "$3" "$name.log"; }; then
            failed=1
        fi
    elif [ "$rc" -eq 0 ]; then
        run=0
        output=$(./"$name.bin" 2>&1) || run=$?
        printf 'run=%s output=%s ' "$run" "$output"
        if [ "$run" -ne 0 ] || [ "$output" != "$3" ]; then failed=1; fi
    elif [ "$mode" = required ]; then
        failed=1
    fi
    if [ "$rc" -gt 128 ]; then failed=1; fi
    grep -Em1 'error:' "$name.log" || grep -Em1 'warning:' "$name.log" || printf '\n'
}
probe enum advisory 1 <<'MOJO'
enum Mode:
    case enabled
    case disabled

def main():
    var mode: Mode = .enabled
    match mode:
        case .enabled:
            print(1)
        case .disabled:
            print(0)
MOJO
cat > scalar <<'MOJO'
union Scalar:
    case nothing()
    case missing()
    case boolean(Bool)

def encode(value: Scalar) -> Int:
    var tag = -1
    match value:
        case .nothing():
            tag = 126
        case .missing():
            tag = 127
        case .boolean(flag):
            tag = 120 if flag else 121
    return tag

def decode(tag: Int) raises -> Scalar:
    if tag == 126:
        return .nothing()
    if tag == 127:
        return .missing()
    if tag == 120 or tag == 121:
        return .boolean(tag == 120)
    raise Error("unsupported tag")

def main() raises:
    for tag in [126, 127, 120, 121]:
        if encode(decode(tag)) != tag:
            raise Error("wrong wire tag")
    print("roundtrip")
MOJO
probe scalar advisory roundtrip < scalar
sed '/case \.missing():/{N;d;}' scalar > incomplete
probe incomplete incomplete < incomplete
probe scoped required '2 3' <<'MOJO'
def main():
    var xs: List[Int] = [1, 2]
    ref x = xs[0]
    x += 1
    xs.append(3)
    _ = xs.pop(1)
    print(xs[0], xs[1])
MOJO
for action in growth removal; do
    op='xs.append(3)'
    if [ "$action" = removal ]; then op='_ = xs.pop(0)'; fi
    probe "$action" reject "invalidated interior reference" <<MOJO
def main():
    var xs: List[Int] = [1, 2]
    ref x = xs[0]
    $op
    print(x)
MOJO
done
cat > pair <<'MOJO'
def bump(mut a: Int, mut b: Int):
    a += 1
    b += 1

def main():
    var a = 1
    var b = 2
    bump(a, b)
    print(a, b)
MOJO
probe disjoint required '2 3' < pair
sed 's/bump(a, b)/bump(a, a)/' pair > overlap
probe overlap reject "aliasing values" < overlap
probe callback advisory '42
released' <<'MOJO'
struct Handler(Movable):
    var offset: Int
    var callback: def(Int) thin -> Int

    def __init__(out self, f: def(Int) thin -> Int):
        self.callback = f
        self.offset = 2

    def __deinit__(deinit self):
        print("released")

def identity(x: Int) -> Int:
    return x

def consume(var handler: Handler):
    print(handler.callback(40) + handler.offset)
    _ = handler^

def main():
    var handler = Handler(identity)
    consume(handler^)
MOJO
probe async_decl advisory declared <<'MOJO'
async def answer() -> Int:
    return 42

def main():
    print("declared")
MOJO
probe async_main advisory 42 <<'MOJO'
async def answer() -> Int:
    return 42

async def main():
    print(await answer())
MOJO
exit "$failed"
