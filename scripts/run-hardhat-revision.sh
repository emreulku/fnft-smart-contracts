#!/usr/bin/env bash
set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
result_dir="$repo_root/revision-results/hardhat"

mkdir -p "$result_dir"
cd "$repo_root"

node --version | tee "$result_dir/node-version.txt"
npx hardhat --version | tee "$result_dir/hardhat-version.txt"
npm ls --depth=0 > "$result_dir/npm-dependencies.txt"
git rev-parse HEAD > "$result_dir/commit.txt"
printf '%s\n' "${GITHUB_RUN_ID:-local}" > "$result_dir/run-id.txt"

npx hardhat compile --force 2>&1 | tee "$result_dir/compile.log"
npx hardhat run --no-compile scripts/revision-environment.js --network hardhat \
  > "$result_dir/environment.json" 2> "$result_dir/environment-stderr.log"
cat "$result_dir/environment.json"

npx hardhat test 2>&1 | tee "$result_dir/deterministic-tests.log"
cp gas-report.txt "$result_dir/gas-report.txt"

npx hardhat run scripts/scalability.js --network hardhat \
  2>&1 | tee "$result_dir/scalability.log"
cp scalability-results.csv "$result_dir/scalability-results.csv"

npx hardhat run scripts/governance-experiments.js --network hardhat \
  2>&1 | tee "$result_dir/governance.log"
cp governance-results.json "$result_dir/governance-results.json"
cp governance-results.md "$result_dir/governance-results.md"

find contracts -maxdepth 2 -type f -name '*.sol' -print0 \
  | sort -z \
  | xargs -0 sha256sum > "$result_dir/contract-sha256.txt"

node - <<'NODE' > "$result_dir/compiler-settings.json"
const fs = require("fs");
const path = require("path");
const dir = path.join(process.cwd(), "artifacts", "build-info");
const files = fs.readdirSync(dir).filter((name) => name.endsWith(".json")).sort();
if (files.length === 0) throw new Error("No Hardhat build-info file was produced");
const buildInfo = JSON.parse(fs.readFileSync(path.join(dir, files.at(-1)), "utf8"));
console.log(JSON.stringify({
  solcVersion: buildInfo.solcVersion,
  solcLongVersion: buildInfo.solcLongVersion,
  settings: buildInfo.input.settings,
}, null, 2));
NODE

printf 'Decision Gate 2 evidence written to %s\n' "$result_dir"
