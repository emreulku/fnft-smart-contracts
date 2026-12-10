# F-NFT Smart Contracts

This repository holds the prototype and evaluation artifacts for the paper
**"A Systems Engineering Framework for Governance-Aware and Reversible Fractional
Real Estate Ownership Using Smart Contracts"**.

Authors: Ismet Abaci and Eyup Emre Ulku.

The framework is not a new token standard or consensus mechanism. It combines
established Ethereum standards (ERC-721 and ERC-20) with explicit, testable rules
for governance, rent distribution, and reversal of fractional ownership.

## What the prototype does

- Registers a property as an ERC-721 token.
- Issues ERC-20 ownership shares for each property.
- Records votes with snapshot-based weights, quorum checks, and explicit final states.
- Distributes rent and tax through pull-based claims.
- Lets a single holder who owns the complete share supply reassemble the shares
  and redeem the property NFT. The shares are burned during redemption.

Governance only records proposal outcomes. It does not carry out any physical
property-management action.

## Contracts

| File | Purpose |
|---|---|
| `Asset.sol` | Stores the property NFT and its identification data. |
| `AssetManager.sol` | Handles custody, fractionalization, rent, tax, and redemption. |
| `FractionalShareToken.sol` | Implements shares, vote checkpoints, and rent claims. |
| `Election.sol` | Implements proposals, weighted voting, quorum, and finalization. |
| `IFractionalShareToken.sol` | Defines the shared token interface. |
| `RevertingReceiver.sol` | Test helper for denial-of-service regression tests. |

## Getting started

```bash
npm ci
npm run compile
```

## Tests

### Hardhat suite (59 tests)

```bash
npm test
```

The suite has 59 tests: 54 functional tests and 5 characterization tests. The
characterization tests record how the prototype behaves in situations the design
does not explicitly prevent:

- voting power held by a delegate who owns no shares,
- redemption attempted by a holder with only part of the supply,
- rent entitlements after redemption,
- a proposal that was started before redemption and finalized afterwards,
- re-fractionalization of the same property.

### Foundry invariant suite

```bash
forge test
```

Five invariant families (I1 to I5) with 18 invariant functions, each run with
256 runs at depth 50 and the fixed seed `0x20261203`. Redemption is excluded from
invariant I4. No violation was found. The foundry settings are in `foundry.toml`.

The GitHub Actions workflows in `.github/workflows/` run both suites on every push.
`REVISION_TEST_PROTOCOL.md` describes the protocol that was followed.

## Experiments

Holder-scalability experiment:

```bash
npm run experiment:scalability
```

Output: `scalability-results.csv`. Fractionalization with 153 initial holders
succeeded. Configurations with 154, 160, and 200 holders were each attempted once
and reverted at the 16,777,216 gas per-transaction limit used by the Hardhat
setup. Rent distribution through `distributeRent()` stays constant in cost
because claims are pull-based.

Governance experiments:

```bash
npm run experiment:governance
```

Outputs: `governance-results.json` and `governance-results.md`. The script runs
nine ownership scenarios and measures individual governance operations for 3, 10,
25, 50, and 100 holders.

## Gas report

```bash
npm run test:gas
```

The latest output is stored in `gas-report.txt`.

## Reproducibility

- Solidity 0.8.20, EVM version `paris`, optimizer enabled with 200 runs
- Hardhat 2.28.0 (`osaka` hardfork setting)
- Foundry (forge 1.10.1)
- OpenZeppelin Contracts and Contracts Upgradeable 4.9.6

`package-lock.json` pins the dependency versions.

## Security scope

Besides the tests above, the contracts were analyzed with Slither 0.11.3. Slither
produced 17 raw results. 13 of them concern the production contracts and fall into
8 categories. The rest concern the test mock. None was confirmed as an exploitable
vulnerability in the production contracts. Raw output is in `slither-report.txt`
and `slither-report.json`, and the classification is in `SECURITY_ANALYSIS.md`.

Please rerun the analysis after any contract change. These checks do not replace a
formal audit. Public testnet deployment, formal verification, and an independent
security audit are outside the current scope.

## License

MIT
