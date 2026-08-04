# Research Methodology and Evaluation (v8)
### (Draft section to be inserted into the manuscript, between "3. Proposed System" and "3.8 Traditional vs. Blockchain-Based Real Estate Systems")

---

## 3.X Research Methodology

This study follows a **Design Science Research (DSR)** methodology, consistent with the
guidelines of Peffers et al. (2007)[^peffers]. The DSR process comprises six activities, each
explicitly mapped onto the structure of this paper:

1. **Problem identification and motivation** — Section 1 and Section 2.
2. **Definition of objectives for a solution** — Section 3.1–3.7.
3. **Design and development** — Section 3.7 and Figures 2–9 illustrate the conceptual design
   of the three core smart contracts. These diagrams illustrate the intended design; they do
   not by themselves validate it.
4. **Demonstration** — Section 3.9 presents the E-Emlak web-based prototype interface.
5. **Evaluation** — Section 3.X.2–3.X.5 (below) report functional verification, iterative
   code review with concrete remediation, gas-cost analysis, and a
   scalability experiment on a working implementation.
6. **Communication** — the manuscript, together with the prototype source code referenced in
   the Data Availability statement.

The three smart contracts described in Figures 6–8 were implemented in Solidity, deployed and
evaluated on a local Hardhat EVM development network, subjected to a structured test suite,
and revised through **three** iterative code-review and remediation rounds before the results
below were produced. This
build–review–fix cycle is part of the DSR evaluation activity and is reported transparently
(Section 3.X.3) rather than presenting only the final artifact as if no issues had been found.

### 3.X.1 Implementation

The three core smart contracts were implemented in Solidity (v0.8.20) using the OpenZeppelin
Contracts and OpenZeppelin Contracts-Upgradeable libraries (v4.9.6), developed and tested using
the Hardhat development environment.

- **Asset.sol** implements the ERC-721 standard (Figure 6); minting is restricted to the
  Government actor (Section 3.7.1).
- **AssetManager.sol** acts as a factory and orchestrator (Figure 7). On fractionalization, it
  locks the Asset NFT and deploys a dedicated minimal-proxy clone (EIP-1167[^eip1167]) of a
  FractionalShareToken implementation for that property. EIP-1167 reduces the *bytecode
  deployment* overhead of creating a new per-property token to a small, fixed cost; the
  per-property initialization call (which mints shares to each initial holder) remains a
  material, holder-count-dependent cost, discussed quantitatively in Section 3.X.4.
- **FractionalShareToken.sol** is the per-property ERC-20 share token. Core ERC-20 operations
  (transfer, approve, transferFrom, balanceOf, allowance, totalSupply) were functionally
  tested (Table X, category 3) via OpenZeppelin's audited ERC-20 base implementation. It
  further combines checkpointed voting power (ERC20Votes / EIP-5805[^eip5805]) and a
  pull-payment ("claim-based") rental-income distribution mechanism using the standard
  accumulator-per-share pattern.
- **Election.sol** implements weighted, proposal-based voting (Figures 4 and 8) with a fixed
  option list, a configurable quorum threshold, and explicit finalization (Section 3.X.3,
  issue 2-2). A voter's weight is read via `getPastVotes(voter, snapshotBlock)`, where
  `snapshotBlock` is fixed to the block immediately **preceding** proposal creation (Section
  3.X.3, issue 2-1) — not the voter's live balance, and not the creation block itself.

All contracts compiled successfully with the Solidity 0.8.20 optimizer enabled and its `runs`
configuration parameter set to 200; this is a compiler optimization setting, not the number of
experimental repetitions.

**Scope note.** Election.sol is more accurately described as a *snapshot-based weighted voting
mechanism with quorum and finalization* than a complete decentralized-governance (DAO) system:
finalization determines and records a winning option, but the contract does not itself execute
any on-chain action as a consequence of a proposal's outcome (e.g., triggering a payment or a
policy change). Automated execution of accepted proposals is identified as future work.

### 3.X.2 Test Design and Functional Verification

A suite of **52 automated test cases** was developed using the Hardhat/Mocha/Chai framework,
organized into nine categories (Table X). The suite collectively covers happy-path behavior
and guard conditions (unauthorized access, insufficient balance, expired deadlines, mismatched
inputs, zero-value and zero-total edge cases, quorum boundary conditions); not every individual
category contains both, since some (e.g., the scalability category) are single-purpose
performance experiments rather than correctness checks.

**Table X. Test suite coverage.**

| # | Category                                                    | Test cases | Result |
|---|---------------------------------------------------------------|:----------:|:------:|
| 0 | Deployment and initialization guards                           | 4          | 4/4 ✓  |
| 1 | Asset minting                                                   | 3          | 3/3 ✓  |
| 2 | Fractionalization (ERC-20 clone deployment)                     | 5          | 5/5 ✓  |
| 3 | Core ERC-20 operations (transfer, approve, transferFrom)         | 3          | 3/3 ✓  |
| 4 | Governance (snapshot voting, quorum, finalization, ties)         | 20         | 20/20 ✓ |
| 5 | Tax-rate governance and pull-payment tax claims                  | 7          | 7/7 ✓  |
| 6 | Pull-payment rent distribution                                   | 6          | 6/6 ✓  |
| 7 | Redemption and re-fractionalization lifecycle                    | 3          | 3/3 ✓  |
| 8 | Scalability (gas vs. holder count)                               | 1          | 1/1 ✓  |
|   | **Total**                                                        | **52**     | **52/52 ✓** |

All 52 test cases passed on a local Hardhat Network instance. Representative checks included
exact proportional vote tallying, proportional rent allocation net of a governance-controlled
tax withholding (subject to a bounded integer-rounding remainder, quantified in category 6),
correct total-supply invariance across repeated transfers and deposits, and rejection of
unauthorized minting, double voting, post-deadline voting, zero-total fractionalization, and
over-spending of shares.

### 3.X.3 Iterative Code Review and Remediation

Three successive code-review and remediation rounds were conducted during implementation, each
identifying issues that the passing functional test suite from the prior iteration did not by
itself surface. Reporting all three rounds explicitly is intended to demonstrate that a passing
functional test suite is a necessary but not sufficient form of validation for financially
exposed smart contracts.

**Review round 1** (applied to an initial implementation using a shared internal balance
ledger and a synchronous push-payment rent loop):

| # | Issue | Risk | Remediation |
|---|---|---|---|
| 1-1 | Governance weight was read from a voter's live balance at the moment of voting, allowing a holder to vote, transfer shares, and vote again with the same stake. | Double-counted votes | Voting weight now read via checkpointed `getPastVotes` (further hardened in round 2; see 2-1). |
| 1-2 | Rent was distributed via a synchronous loop over an internal, unboundedly growing holder array. | Denial-of-service; poor gas scalability | Replaced with a pull-payment accumulator design; see Section 3.X.4. |
| 1-3 | The tax-withholding rate was a caller-supplied parameter on `distributeRent`, settable by the paying tenant. | Manipulable tax remittance | Tax rate moved to on-chain, owner-only state (`setTaxRate`). |
| 1-4 | The fractional-ownership ledger was a bespoke internal mapping, described in the manuscript as "ERC-20-based" but not implementing the ERC-20 interface. | Terminology/implementation mismatch with Figure 7 | Each property's shares are now a genuine ERC-20 token deployed via minimal-proxy clone. |

**Review round 2** (applied to the round-1-remediated implementation):

| # | Issue | Risk | Remediation |
|---|---|---|---|
| 2-1 | `snapshotBlock` was set to the *current* block at proposal creation. OpenZeppelin's checkpoint system stores at most one checkpoint per block; a share transfer mined in the **same block**, after the proposal-creation transaction, could overwrite that block's checkpoint before the block closed, shifting the effective snapshot away from the state at proposal-creation time. | Same-block snapshot manipulation | `snapshotBlock` is now fixed to `block.number - 1` — the previous, already-finalized block — which cannot be altered by any transaction submitted at or after proposal creation. Verified by a dedicated test that forces a proposal-creation transaction and a share transfer into the same block (via disabled auto-mining) and confirms the transferred shares still cannot vote (Table X, category 4). |
| 2-2 | `fractionalize` accepted a total initial share amount of zero (e.g., all `amounts[i] == 0`), which would lock the Asset NFT in the contract with no path to redemption (no address could ever hold 100% of a zero total supply). | Permanently locked asset | `fractionalize` now requires the computed total to be strictly positive before any state change (Table X, category 2). |
| 2-3 | The tax portion of rent deposits was still pushed synchronously to `owner()`; a Government address unable to receive ETH would block `distributeRent` for every asset. | Residual denial-of-service surface | Tax is now credited to a `pendingTax` accumulator and pulled via a separate, owner-only `claimTax()`, mirroring the holder-side pull-payment fix. Verified by a test using a Government address that rejects ETH (Table X, category 5). |
| 2-4 | Proposals accepted free-text vote "choices," zero-length durations, and empty descriptions; semantically identical choices (e.g., "yes"/"Yes"/"YES") would silently fragment vote tallies. Governance also lacked quorum and finalization, understating how far the mechanism is from a complete decision-execution system. | Vote fragmentation; input validation gaps; overstated governance-completeness claim | Proposals now define a fixed list of options at creation (voted on by index, not free text), require non-zero duration and non-empty description/options, and specify a quorum threshold (in basis points of total supply at the snapshot). A `finalizeProposal` function, callable by anyone after the deadline, determines quorum attainment and the winning option. |

**Review round 3** (applied to the round-2-remediated implementation):

| # | Issue | Risk | Remediation |
|---|---|---|---|
| 3-1 | A zero quorum threshold allowed a proposal with no votes to satisfy the arithmetic quorum check (`0 >= 0`) and select the first option. | Vote-free successful proposal | Proposal creation now requires `0 < quorumBps <= 10000`. |
| 3-2 | If fractionalization and proposal creation occurred in the same block, the previous-block snapshot could contain zero total supply. | Unusable proposal with no eligible voters | Proposal creation now verifies that `getPastTotalSupply(snapshotBlock) > 0`. |
| 3-3 | Equal highest tallies were resolved implicitly in favor of the lowest option index. | Array-order bias | A separate `Tied` proposal state is now recorded, with no winning option selected. |

Dedicated regression tests cover all three conditions (Table X, category 4).

**Review round 4** (Slither-guided hardening of the round-3 implementation) added explicit
zero-address validation to the `AssetManager` and `Election` constructors and to
`FractionalShareToken.initialize`. It also applied OpenZeppelin's `nonReentrant` modifier to
`fractionalize`, complementing the guards already present on redemption and ETH-withdrawal
paths. Four dedicated deployment/initialization regression tests verify the new address guards
(Table X, category 0). The full Slither triage is reported in Section 3.X.5.

### 3.X.4 Gas-Cost Analysis

Table Y reports measured gas consumption for the final (round-4-remediated) implementation, on
a local Hardhat EVM development network under its configured 30,000,000-gas block limit. This
value is reported solely as a parameter of the local evaluation and is not presented as a
fixed property of a public Ethereum network.

**Table Y. Measured gas costs (Hardhat Network, Solidity 0.8.20, optimizer enabled with the
`runs` configuration parameter set to 200).**

| Contract | Function | Min (gas) | Max (gas) | Avg (gas) | Calls |
|---|---|---:|---:|---:|---:|
| Asset | mint | 124,303 | 164,583 | 125,992 | 49 |
| Asset | approve | 48,756 | 48,792 | 48,779 | 47 |
| AssetManager | fractionalize | 523,432 | 10,717,683* | 761,088 | 80 |
| AssetManager | distributeRent | 58,881 | 93,093 | 85,482 | 18 |
| AssetManager | setTaxRate | – | – | 32,867 | 2 |
| AssetManager | claimTax | – | – | 34,705 | 2 |
| AssetManager | redeemNFT | – | – | 147,894 | 2 |
| Election | createProposal | 43,521 | 298,480 | 278,859 | 13 |
| Election | vote | 78,297 | 114,946 | 104,950 | 11 |
| Election | finalizeProposal | 72,963 | 102,040 | 82,446 | 5 |
| FractionalShareToken (clone) | claimRent | – | – | 69,667 | 4 |
| ERC-20 (clone) | transfer | 114,665 | 199,055 | 162,456 | 5 |
| ERC-20 (clone) | approve | 48,920 | 48,932 | 48,929 | 4 |
| ERC-20 (clone) | transferFrom | – | – | 172,424 | 1 |

\* The gas-reporter summary in Table Y and the standalone scalability experiment in Table Z
were generated in separate local runs with different test-specific state and calldata. Table
Y's maximum therefore does not purport to reproduce Table Z's 100-holder maximum. The Table Y
averages aggregate heterogeneous functional and scalability calls and should not be interpreted
as workload-weighted production averages; holder-count scaling is evaluated separately in
Table Z.

| Contract (one-time implementation deployment) | Deployment gas | % of local block limit |
|---|---:|---:|
| Asset | 1,520,881 | 5.1% |
| AssetManager | 1,264,969 | 4.2% |
| Election | 1,391,258 | 4.6% |
| FractionalShareToken (implementation, deployed once, then cloned per property) | 2,808,197 | 9.4% |

**Table Z. Scalability experiment: gas vs. initial holder count. Successful configurations
were measured three times (mean / standard deviation); configurations at and beyond the
observed failure boundary were attempted once. Results were produced by the standalone,
reproducible script `scripts/scalability.js` and archived as `scalability-results.csv`.**

| Holders | Status | Repeats | fractionalize mean (gas) | fractionalize stddev | distributeRent mean (gas) | distributeRent stddev |
|---:|:---:|---:|---:|---:|---:|---:|
| 1 | Success | 3 | 523,432 | 0.0 | 75,981 | 0.0 |
| 3 | Success | 3 | 729,683 | 0.0 | 75,981 | 0.0 |
| 10 | Success | 3 | 1,451,535 | 0.0 | 75,981 | 0.0 |
| 25 | Success | 3 | 2,998,380 | 0.0 | 75,981 | 0.0 |
| 50 | Success | 3 | 5,576,625 | 0.0 | 75,981 | 0.0 |
| 100 | Success | 3 | 10,733,595 | 0.0 | 75,981 | 0.0 |
| 150 | Success | 3 | 15,891,316 | 0.0 | 75,981 | 0.0 |
| 153 | Success | 3 | 16,200,790 | 0.0 | 75,981 | 0.0 |
| 154 | Failed | 1 | — | — | — | — |
| 160 | Failed | 1 | — | — | — | — |
| 200 | Failed | 1 | — | — | — | — |

The zero standard deviations reflect the fact that Hardhat Network executes the EVM
deterministically for a fixed sequence of transactions. Holder addresses are derived from
fixed hash-based private keys rather than generated randomly, preserving an address-like byte
distribution while making calldata identical across repetitions and independent executions.
Repeated local runs are therefore expected to reproduce the same gas measurements; the
scalability claim rests on the trend across holder counts rather than statistical variation at
a fixed holder count.

`fractionalize` cost grows approximately linearly with the number of initial holders (~103,000–
104,000 gas per additional holder), a one-time cost incurred once per property at tokenization
time. `distributeRent` — called on every rent payment, far more frequently than
`fractionalize` — measured **identical mean gas (75,981 gas) across every successful
holder-count configuration from 1 through 153 holders**, confirming the intended O(1) design
(Section 3.X.3, issue 1-2).

Under the tested local configuration, `fractionalize` succeeded in all three measurements at
153 holders (16,200,790 gas in each measurement) and failed when attempted at 154,
160, and 200 holders. The reason string returned for these failed transactions did not identify
a specific contract-level guard. The observed boundary is consistent with Hardhat Network's
16,777,216-gas per-transaction cap because the measured requirement at 153 holders was already
close to that value; it should therefore be interpreted as a configuration-dependent local
execution boundary rather than a universal Ethereum limit. Properties requiring more initial
fractional owners would need a batched, multi-transaction initial-distribution flow. The locally
observed threshold should not be generalized to public Ethereum networks without direct
deployment and measurement.

These measurements demonstrate the computational feasibility of the implemented core
operations in a controlled, local, EVM-compatible environment; they do not by themselves
establish public-network transaction-fee cost or deployment readiness under live mainnet
conditions, which depend on prevailing gas prices outside the scope of this local evaluation.

### 3.X.5 Security Considerations

Beyond the issues already remediated and verified by regression tests (Section 3.X.3), a
**manual code review** — not an automated static-analysis tool — was additionally conducted on
the final implementation against common smart-contract vulnerability classes:

| Vulnerability class | Status in current implementation |
|---|---|
| Reentrancy | `fractionalize`, `redeemNFT`, `claimRent`, and `claimTax` are guarded by OpenZeppelin's `ReentrancyGuard`/`ReentrancyGuardUpgradeable`; ETH-withdrawal paths also follow checks-effects-interactions. |
| Integer overflow/underflow | Solidity ≥0.8.0 performs automatic checks by default; no `unchecked` blocks are used in value-handling paths. |
| Unchecked external calls | Native ETH transfers use `call` with an explicit `require` on the return value. |
| Access control | Privileged operations are restricted via `Ownable`/`OwnableUpgradeable` to the Government actor. |
| Double-voting / vote reuse via transfer | Resolved via checkpointed snapshot voting fixed to the pre-creation block (Section 3.X.3, issues 1-1 and 2-1). |
| Same-block snapshot manipulation and zero-supply snapshot | Resolved (Section 3.X.3, issues 2-1 and 3-2). |
| Zero-quorum success / tie bias | Resolved (Section 3.X.3, issues 3-1 and 3-3). |
| Push-payment denial-of-service (holder side) | Resolved (Section 3.X.3, issue 1-2). |
| Push-payment denial-of-service (tax side) | Resolved (Section 3.X.3, issue 2-3). |
| Zero-total fractionalization / permanently locked asset | Resolved (Section 3.X.3, issue 2-2). |
| Zero-address dependencies | Constructor/initializer guards reject zero addresses for the Asset NFT, share-token implementation, AssetManager dependency, and cloned token owner (Section 3.X.3, review round 4). |
| Unbounded holder-list growth | Not applicable by construction: balances are held in the ERC-20 clone's standard mapping storage, not an on-chain array. |

**Automated static analysis (Slither).** Slither 0.11.6 was run against the Solidity 0.8.20
standard-JSON compilation, using 102 detectors. Third-party dependency paths under
`node_modules` were filtered from the project-level report. The initial zero-address findings
were remediated and disappeared on re-analysis. The final report contains 13 result instances
across eight detector categories; each was manually triaged as shown below. This is not reported
as a Slither "pass" or "clean" result because Slither produces heuristic findings requiring
human interpretation.

| Slither detector | Project location(s) | Triage | Disposition |
|---|---|---|---|
| `arbitrary-send-erc20` | `AssetManager.fractionalize` | Accepted design | The function is `onlyOwner`; it transfers the specifically identified NFT from its current owner, and ERC-721 approval is required. No arbitrary ERC-20 value transfer occurs. |
| `incorrect-equality` | `AssetManager.redeemNFT` | Accepted design | Exact equality is the intended redemption invariant: the caller must own 100% of the outstanding shares. |
| `reentrancy-no-eth` | `fractionalize`, `redeemNFT` | Mitigated / heuristic residual | Both external entry points are protected by `nonReentrant`. The warning is driven by external-call/state-write ordering and remains visible despite the guard. |
| `reentrancy-benign` | `fractionalize` | Mitigated / heuristic residual | `fractionalize` is protected by `nonReentrant`; any revert also rolls back the default-tax assignment atomically. |
| `timestamp` | `Election` deadline checks | Accepted design | Timestamps are used only to delimit voting windows; small proposer/miner timestamp variation cannot change vote weights or bypass quorum. |
| `solc-version` | Project pragma `^0.8.20` | Accepted with constraint | The archived build is compiled and tested with Solidity 0.8.20. The flagged compiler issues do not match the value-handling patterns exercised here; compiler upgrading and revalidation remain advisable before deployment. |
| `low-level-calls` | `claimTax`, `claimRent` | Accepted design | These are pull-payment ETH withdrawals; state is updated before interaction, return values are required to be true, and both functions are reentrancy-guarded. |
| `missing-inheritance` | `FractionalShareToken` / interface | Informational | The implementation is ABI-compatible with the interface used by `AssetManager`; explicit interface inheritance would improve maintainability but does not change runtime authorization or value flow. |

The complete filtered tool output, command context, and version are archived as
`slither-project-report-v8.txt`. Mythril and professional third-party auditing were not part of
the completed evaluation and remain future validation steps before any production deployment.

**Limitations of the current evaluation.** The manual code review, regression-test suite
(Section 3.X.3), and triaged Slither analysis described above are not substitutes for a
professional third-party audit, which remains necessary before any production or mainnet
deployment. Deployment to a public Ethereum
testnet (e.g., Sepolia) for real-network latency and gas-price measurements, a small-sample
usability evaluation of the E-Emlak interface using a standardized instrument such as the System
Usability Scale (SUS), and execution logic for accepted governance proposals are identified as
directions for follow-up work rather than claims made by the present evaluation.

---

## Notes for the authors (not for the manuscript)

1. `[^peffers]`: Peffers K, Tuunanen T, Rothenberger MA, Chatterjee S. A design science research
   methodology for information systems research. J Manag Inf Syst. 2007;24(3):45-77.
2. `[^eip1167]`: Minimal Proxy Contract (EIP-1167). https://eips.ethereum.org/EIPS/eip-1167
3. `[^eip5805]`: Voting with Delegation (EIP-5805 / ERC20Votes). https://eips.ethereum.org/EIPS/eip-5805
4. Language calibration applied throughout this version, per the second review's specific
   wording concerns:
   - "statistically identical gas" → "identical mean gas" / "near-zero standard deviations,"
     with an explicit note that this reflects EVM determinism rather than a repeated-sampling
     statistical claim.
   - "immutable historical snapshot ... fixed at proposal creation" → now accurate, since the
     snapshot block itself was moved to before proposal creation (issue 2-1's fix).
   - "each category exercises both happy path and guard conditions" → softened to "the suite
     collectively covers ..." since the scalability category is a single-purpose experiment.
   - The source is described as available in a public GitHub repository, not at a "permanent
     URL." A tagged release and archival DOI remain preferable for version-specific citation.
   - "a clone deploys for a few thousand gas" → replaced with a statement distinguishing
     bytecode-deployment overhead (small, fixed) from initialization/minting cost (material,
     holder-count-dependent).
   - "full standard interface" → replaced with "core ERC-20 operations were functionally
     tested," naming exactly what was tested (transfer, approve, transferFrom).
   - "exact proportional rent splitting" → replaced with "proportional rent allocation subject
     to integer-rounding remainder" throughout.
   - "at the current Ethereum block gas limit" → replaced with "under the ... block limit
     configured in the local Hardhat environment," with a footnote-style clarification that
     this matches mainnet at time of writing but is reported as a local parameter.
5. **Repository now published.** The source code, test suite, gas reports, and scalability
   experiment described throughout this section are publicly available at
   `https://github.com/emreulku/fnft-smart-contracts`. This replaces the placeholder used in
   earlier drafts. Recommended wording for the manuscript's *Availability of Data and
   Materials* statement: "The source code developed as part of the prototype implementation,
   including the smart contracts, automated test suite, and scalability experiment scripts, is
   publicly available at https://github.com/emreulku/fnft-smart-contracts." If a Zenodo-minted
   DOI is created from a tagged release (recommended for long-term citability, since a bare
   GitHub URL can change or disappear), cite the DOI instead of or alongside the URL.
   `package.json`'s `repository.url` field has been updated to match. `package-lock.json` is
   included for reproducibility; `package.json` has non-empty `author`/`license` fields.
6. All numbers in Tables X, Y, and Z are real, reproducible measurements from the shared
   codebase (`gas-report.txt` and `scalability-results.csv`), produced by
   the scripts included in the archive, not illustrative placeholders.
7. **Static analysis status (update):** Slither 0.11.6 has been rerun after zero-address and
   reentrancy hardening. The 13 remaining project-level result instances across eight detector
   categories are triaged in Section 3.X.5 and the filtered raw report is included in the
   archive. Mythril remains outside the completed evaluation. Also still outstanding: (b)
   deploy to a public testnet for
   real-network measurements; (c) consider whether the manuscript wants to claim full
   DAO/governance-execution capability -- if so, `finalizeProposal` would need to trigger an
   actual on-chain action, which is not yet implemented; if not, the current "snapshot-based
   weighted voting mechanism" framing (already used in Section 3.X.1's scope note) should be
   used consistently in the abstract and conclusion as well, not just in this section.
