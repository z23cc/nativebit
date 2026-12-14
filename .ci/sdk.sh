#!/usr/bin/env bash
set -euo pipefail

for suite in package_sdk sdk_cli dev_nativebit package_app device_evidence \
  build_windows_host windows_templates_unit windows_acceptance \
  check_ios_admission android_lifecycle build_android_text_spike; do
  python3 -B "scripts/test_$suite.py" -v
done
python3 -B -m unittest bench.test_mac_logviewer bench.test_run_bench
