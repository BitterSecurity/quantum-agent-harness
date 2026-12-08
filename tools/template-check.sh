#!/usr/bin/env bash
# Builds and tests a template (templates/<id>) as a user's copy would, against this checkout.
# Templates depend on crates.io releases. The check requires those requirements to name this
# workspace's version and its Quantum Agent version, then patches crates.io to this checkout's
# harness and to the Quantum Agent source the workspace uses. The copy is outside this
# repository, so its configuration is isolated.
#   tools/template-check.sh templates/<id> [cargo-command [args...]]   (default: test)
set -euo pipefail
cd "$(dirname "$0")/.."
root=$PWD

dir=${1:?usage: tools/template-check.sh templates/<id> [cargo-command [args...]]}
dir=${dir%/}
shift
[ -f "$dir/Cargo.toml" ] || { echo "$dir/Cargo.toml: not found" >&2; exit 1; }

# One --config argument per line: the crates.io patches for this checkout.
patches=$(python3 - "$dir/Cargo.toml" "$root" <<'PY'
import sys
import tomllib

workspace = tomllib.load(open("Cargo.toml", "rb"))["workspace"]
template_path, root = sys.argv[1:]
deps = tomllib.load(open(template_path, "rb"))["dependencies"]
engine = workspace["dependencies"]["quantum-agent"]
want = {
    "quantum-agent-harness": workspace["package"]["version"],
    "quantum-agent": engine["version"],
}
for name, version in want.items():
    if deps.get(name) != version:
        sys.exit(f'{template_path}: use {name} = "{version}", the version this workspace builds '
                 f'(found {deps.get(name)!r}). Update the templates with workspace.package.version '
                 f'and the quantum-agent dependency.')
print(f'patch.crates-io.quantum-agent-harness.path="{root}/crates/quantum-agent-harness"')
for key in ("git", "rev"):
    print(f'patch.crates-io.quantum-agent.{key}="{engine[key]}"')
PY
)
args=()
while IFS= read -r p; do
  args+=(--config "$p")
done <<<"$patches"

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
# -m: fresh mtimes, so the package is rebuilt and its env!("CARGO_MANIFEST_DIR") names this copy
tar -C "$root" --exclude=./.git --exclude=./.cargo --exclude=./target --exclude='.venv*' --exclude=__pycache__ -cf - . | tar -C "$work" -xmf -
export RUSTUP_TOOLCHAIN=${RUSTUP_TOOLCHAIN:-$(sed -n 's/^channel = "\(.*\)"/\1/p' rust-toolchain.toml)}
[ $# -gt 0 ] || set -- test
cmd=$1
shift
cd "$work/$dir"
echo "-- $dir on this checkout's harness"
CARGO_TARGET_DIR=${CARGO_TARGET_DIR:-$root/target/templates} cargo "$cmd" "${args[@]}" "$@"
