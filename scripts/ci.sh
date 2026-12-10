#!/usr/bin/env bash
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
source "${REPO_ROOT}/scripts/setup-env.sh"
cd "${REPO_ROOT}"

./scripts/check-fmt.sh

echo "==> [check] native"
moon check --deny-warn --target native

echo "==> [test] native"
moon test --target native

echo "caps-hermes ci: PASS"
