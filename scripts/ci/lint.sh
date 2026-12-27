#!/bin/sh
# CI's code check (cargo clippy) on its own, in an image that keeps the
# packages and a volume that keeps the compiled crates.
#   sh scripts/ci/lint.sh            check
#   sh scripts/ci/lint.sh --update   fetch alpine:edge and the packages again
#   sh scripts/ci/lint.sh --image    only make the image, for local.sh
set -eu
root=$(cd "$(dirname "$0")/../.." && pwd)
engine=${CONTAINER_ENGINE:-docker}
if [ "${1:-}" = --update ] || ! "$engine" image inspect sable-lint >/dev/null 2>&1; then
	packages=$(sed -n '/^apk add --no-cache \\$/,/^$/p' "$root/scripts/ci/build-and-test.sh" |
		sed 1d | tr -d '\\' | tr '\n\t' '  ')
	printf 'FROM docker.io/library/alpine:edge\nRUN apk add --no-cache %s\n' "$packages" |
		"$engine" build --pull -t sable-lint -
fi
[ "${1:-}" != --image ] || exit 0
exec "$engine" run --rm -v "$root:/src:ro" -v sable-lint-cache:/cache -w /src \
	-e CARGO_HOME=/cache/cargo -e CARGO_TARGET_DIR=/cache/target sable-lint \
	cargo clippy --manifest-path crates/Cargo.toml --workspace --all-targets --locked --keep-going -- -D warnings
