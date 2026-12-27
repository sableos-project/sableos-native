#!/bin/sh
# CI's build, tests and code check on this machine. Packages stay in the image
# lint.sh makes; compiled code and downloads stay in two volumes.
#   sh scripts/ci/local.sh
set -eu
root=$(cd "$(dirname "$0")/../.." && pwd)
engine=${CONTAINER_ENGINE:-docker}
"$engine" image inspect sable-lint >/dev/null 2>&1 || sh "$root/scripts/ci/lint.sh" --image
exec "$engine" run --rm -v "$root:/src:ro" -v sable-ci-cache:/cache -v sable-ci-keel:/keel \
	sable-lint /src/scripts/ci/build-and-test.sh
