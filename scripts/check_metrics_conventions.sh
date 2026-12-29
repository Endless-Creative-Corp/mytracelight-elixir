#!/usr/bin/env bash

set -euo pipefail

# owner/name of a GitHub repository with the attribute and metric conventions (model/ directory)
repository="${CONVENTIONS_REPOSITORY:?CONVENTIONS_REPOSITORY must be set to owner/name}"
ref="${1:-${CONVENTIONS_REF:-main}}"
checkout="${CONVENTIONS_CHECKOUT:-tmp/conventions}"

cd "$(dirname "$0")/.."

if [ ! -d "$checkout/.git" ]; then
  echo "==> Cloning $repository into $checkout"
  git clone --quiet --filter=blob:none "https://github.com/$repository.git" "$checkout"
fi

echo "==> Checking out $repository@$ref"
git -C "$checkout" fetch --quiet origin "$ref"
git -C "$checkout" checkout --quiet --force --detach FETCH_HEAD
git -C "$checkout" clean --quiet -fd -- model
echo "==> conventions at $(git -C "$checkout" rev-parse --short HEAD)"

echo "==> Checking emitted runtime metrics against $repository@$ref"
MYTRACELIGHT_CONVENTIONS_PATH="$checkout" MIX_ENV=test mix test test/mytracelight/metrics/runtime_conventions_test.exs
