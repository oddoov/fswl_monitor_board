#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
swiftc -module-cache-path .build/modules Sources/Site.swift Tests/Vault.swift -o .build/test-vault
codesign --force --sign - --options runtime .build/test-vault
.build/test-vault
