#!/usr/bin/env bash
set -euo pipefail

revision_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
result_dir="${revision_root}/revision-results/foundry"
mkdir -p "${result_dir}"
cd "${revision_root}"

forge --version | tee "${result_dir}/forge-version.txt"
forge config --json | tee "${result_dir}/forge-config.json"
forge build 2>&1 | tee "${result_dir}/build.log"

contracts=(
  I1LifecycleCustodyInvariantTest
  I2SupplyConservationInvariantTest
  I3RedemptionAuthorizationInvariantTest
  I4RentTaxSolvencyInvariantTest
  I5GovernanceSnapshotInvariantTest
)

failures=0
for contract_name in "${contracts[@]}"; do
  if ! forge test --match-contract "${contract_name}" -vvv 2>&1 \
    | tee "${result_dir}/${contract_name}.log"; then
    failures=$((failures + 1))
  fi
done

if ! forge test -vvv 2>&1 | tee "${result_dir}/all-foundry-tests.log"; then
  failures=$((failures + 1))
fi

if (( failures > 0 )); then
  echo "Foundry revision run completed with ${failures} failing command(s)." >&2
  exit 1
fi
