#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
work_dir="$(mktemp -d)"
trap 'rm -rf "$work_dir"' EXIT
swiftc -module-cache-path "$work_dir/modules" \
    Sources/Vigil/Core/SleepPolicy.swift Sources/Vigil/Core/Preferences.swift \
    Sources/Vigil/Core/ClamshellDisplayController.swift Sources/Vigil/Core/BatteryPolicy.swift \
    Tests/VigilTests/BatteryPolicyTests.swift \
    Tests/VigilTests/ClamshellDisplayTests.swift Tests/VigilTests/SleepPolicyTests.swift -o "$work_dir/sleep-policy-tests"
"$work_dir/sleep-policy-tests"
