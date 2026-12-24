#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .build
dir=$(mktemp -d /private/tmp/channel.XXXXXXXX)
trap 'rm -rf -- "$dir"' EXIT
clang -Wall -Werror Tests/Channel.c Sources/Prompt.c -o .build/channel
.build/channel "${1:-$PWD/dist/FUTSU 发布台.app}/Contents/MacOS/AskPass" "$dir/test.sock"
