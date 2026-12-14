#!/usr/bin/env bash
set -euo pipefail

moon fmt --check
python3 -B scripts/check_core_semantic_purity.py --github-output /tmp/packages
python3 -B scripts/check_package_boundaries.py
python3 -B scripts/check_wire_abi_parity.py
read -ra paths <<< "$(sed -n 's/^paths=//p' /tmp/packages)"
read -ra tests <<< "$(sed -n 's/^tests=//p' /tmp/packages)"
moon check --deny-warn --target all "${paths[@]}"
moon info
git diff --exit-code -- '*.mbti'
python3 -B scripts/check_web_preview.py
moon test --release --target all "${tests[@]}"
moon test --target all "${tests[@]}"
