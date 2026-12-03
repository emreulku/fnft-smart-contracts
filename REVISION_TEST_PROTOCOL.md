# Revision verification protocol

This file writes down the ground rules we're using for the JSSSE revision,
so the experimental setup doesn't drift partway through. The original ZIP is
kept separately as an untouched baseline we can always diff against.

## Baseline

- Solidity: 0.8.20
- Hardhat: 2.28.0
- OpenZeppelin contracts and contracts-upgradeable: 4.9.6
- Optimizer: enabled, 200 runs
- Baseline deterministic suite: 54 passing tests

Production contracts remain unchanged unless a new test demonstrates a
requirements violation or exploitable defect.

## Canonical scalability run

The manuscript's final tables and figures have to come from a single clean
run, done once the production code is frozen -- no mixing numbers from
different runs. That run has to use:

- the committed scalability script without local edits;
- deterministic holder addresses generated from a documented fixed rule;
- fixed token identifiers, allocation amounts, symbol, and rent value;
- the exact Node.js, Hardhat, Solidity, OpenZeppelin, and EVM-hardfork versions
  recorded with the results;
- the compiler target explicitly verified as `evmVersion = "paris"`; Hardhat
  2.28.0 resolves this target in the evaluated project even though it is not
  written in `hardhat.config.js`, while any standalone `solc` pipeline must set
  `settings.evmVersion` explicitly rather than inherit solc 0.8.20's native
  `shanghai` default;
- the resolved block gas limit and per-transaction gas cap recorded from the
  active Hardhat network configuration;
- raw JSON or CSV output retained alongside the generated table and figure.

Configurations that succeed report the gas we actually measured. Ones that
don't finish are marked `not completed` -- we never substitute an
extrapolated number and call it a measurement. If we fit a regression to the
successful points, it gets labelled as descriptive/extrapolative, never as
evidence of what a failed transaction would actually have cost.

Any gas numbers that came out of a pipeline targeting something other than
`paris` are diagnostic only -- they don't go in the canonical tables or
figures. If two runs disagree, opcode-generation differences are a plausible
explanation, but we won't claim that's the cause without a controlled,
same-input comparison to back it up.

## Revision verification layers

1. Existing deterministic functional and regression tests.
2. New deterministic tests for delegation, holdout, post-redemption
   liabilities, proposal persistence, lifecycle isolation, and rounding dust.
3. Fuzz and stateful-invariant tests for custody, supply conservation,
   redemption authorization, income/tax liabilities, and governance snapshots.
4. Gas/scalability characterization after code freeze.
5. Slither analysis and manual triage after code freeze.

## Where things stand right now

The deterministic suite is at 59 tests (54 from baseline, 5 added for this
revision), and all 59 pass against the existing compiled artifacts.

The first real `forge test` run (via the GitHub Actions workflow below, forge
1.10.1, `evm_version = "paris"`) found a genuine defect that static compilation
could never have caught: every `setUp()` mints the test NFT to `address(this)`,
and `Asset.mint()` uses OpenZeppelin's `_safeMint`, which requires a contract
recipient to implement `IERC721Receiver`. The dependency-free test contracts
didn't, so all five invariant suites (and the smoke test) failed immediately
with `ERC721: transfer to non ERC721Receiver implementer`, before any fuzzing
even began. This never showed up under Hardhat because the baseline suite
mints to EOA signers, and OpenZeppelin only runs the receiver check against
contract recipients. It is a test-harness gap, not a production-contract
issue: `AssetManager.fractionalize()` moves the NFT with a plain
`transferFrom`, not a safe transfer, so the manager was never implicated.
Fixed by giving each test contract a minimal `onERC721Received` that returns
the correct selector.

That fix let the actual invariant campaigns run (forge 1.10.1, 256 runs x 50
depth, seed `0x20261203`, `evm_version = "paris"`). I1, I3, I4, I5, and the
smoke test all came back clean -- every invariant in those files held across
12,800 calls each, with zero property violations. I2 turned up one failure,
but it's another test-code defect, not a DR3 violation: the real properties
(`invariant_supplyIsConservedOrFullyBurned`,
`invariant_redemptionIsACompleteBurn`) both passed. The one that failed,
`invariant_handlerIsExercised`, checked `handler.handlerCalls() > 0` as a
regular invariant -- which Forge also evaluates once right after `setUp()`,
before the first handler call of each run, where that count is always zero
by construction. It was redundant anyway: `afterInvariant()` already enforces
the strictly stronger `successfulActions > 0`, which guarantees
`handlerCalls() > 0` as a side effect. Removed the redundant check rather than
rewrite it.

## Decision Gate 1 -- Closed

Decision Gate 1 closed after GitHub Actions run 47183425219 (commit
`c0e0eb3bd7e9fec92974b51b8d0af8b0f8096e9b`, branch `jssse-revision-invariants`)
came back clean: `Ran 6 test suites in 32.75s: 6 tests passed, 0 failed, 0
skipped`. Foundry 1.10.1 ran the I1-I5 stateful-invariant campaigns with 256
runs, depth 50, the fixed seed `0x20261203`, and `evm_version = "paris"`. All
five invariant families and the smoke test passed with zero property
violations, failed tests, or skipped tests. Artifact
`foundry-revision-results-47183425219` (sha256
`7bd4e38eb0c2fd8757c12141098b78747cb5afeb59b3471880059bf1bf54ce5a`) holds the
full logs.

The two issues found along the way (missing `IERC721Receiver` support in the
test contracts, and the redundant/misplaced coverage check in I2, both
described above) were confined to the test harness. Neither required a
change to any production contract.

I5 covers the functional side of DR4/DR5 -- snapshot, vote accounting,
quorum, ties, finalization -- through R5-R7. DR10 is a separate
gas/scalability question and isn't touched here.

## Decision Gate 2 -- Canonical Hardhat reproduction

Decision Gate 2 uses `scripts/run-hardhat-revision.sh` and the
`hardhat-revision.yml` workflow to compile the contracts with Solidity 0.8.20,
the optimizer enabled for 200 runs, and `evmVersion = "paris"`; execute the 59
deterministic tests; and regenerate the gas report, holder-scalability results,
and governance results from the same checked-out commit. The workflow retains
the resolved environment, compiler settings, raw logs, generated CSV/JSON/MD
outputs, and contract hashes as one CI artifact.

The gate is not closed by a local diagnostic run. It closes only after the
Node.js 20 GitHub Actions job completes and its artifact has been checked for:

- 59 passing deterministic tests with no skipped or failing tests;
- `evmVersion = "paris"`, optimizer enabled, and 200 optimizer runs in the
  Hardhat build information;
- the resolved Hardhat block gas limit and per-transaction gas setting;
- three measured repetitions for every successful scalability configuration;
- failed configurations reported as `not completed`, without imputed gas;
- all nine governance scenarios and all governance-operation scaling points;
- contract hashes matching the production contracts tested by Foundry.

Each of the dependency-free invariant tests exposes a plain `targetContracts()`
getter that returns just its own handler. That's reproducing the target list
forge-std's `StdInvariant` normally maintains for you -- it's a getter Forge
discovers by name, not a `Vm` cheatcode, and earlier drafts that treated it as
one were wrong and have been fixed.

The seed for these drafts is pinned in `foundry.toml` so runs are reproducible.
The canonical way to run them is `scripts/run-foundry-revision.sh`, which logs
the resolved Forge version and config, the build log, one log per invariant
family, and the combined test log, all under `revision-results/foundry/`. If
one family fails, the script keeps going and runs the rest -- it only exits
nonzero at the very end, once everything scheduled has actually run.

One more thing worth flagging for any future change to these files: the
`afterInvariant()` coverage checks all held in the closing run above, but
that's not a permanent guarantee. Forge calls that hook at the end of each
invariant campaign, so if it ever fails after a contract or handler change,
work out whether that's a genuine property violation or just the fuzzer
never wandering into some branch -- and fix the latter with explicit
targeting or a deterministic reachability test, not by watering down the
invariant itself.

## Running this in CI

`.github/workflows/foundry-revision.yml` runs that same script on GitHub
Actions through the official `foundry-rs/foundry-toolchain` action. You can
trigger it by hand with `workflow_dispatch`, and it also fires on its own
when the contracts, Foundry tests, config, runner script, or the workflow
file itself change. It uploads `revision-results/foundry/` regardless of
whether a family failed, so counterexamples and the resolved config are
there to look at either way -- but a failed invariant still fails the job;
having the logs doesn't turn that into a pass.

