#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"

swiftc -swift-version 5 -O trackey.swift -o trackey
exec ./trackey "$@"
