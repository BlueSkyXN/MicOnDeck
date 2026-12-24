#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-only
set -eu
cd "$(dirname "$0")/.."
args=(--disable-xctest)
# 部分独立 Command Line Tools 将 Swift Testing 编译器插件放在单独的目录。
plugins="$(dirname "$(xcrun --find swiftc)")/../lib/swift/host/plugins/testing"
if [[ -f "$plugins/libTestingMacros.dylib" ]]; then
    args+=(-Xswiftc -plugin-path -Xswiftc "$plugins")
fi
swift test "${args[@]}" "$@"
