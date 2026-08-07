# F-NFT Smart Contracts

This repository contains the prototype and evaluation artifacts for:

**A Rule-Based Smart Contract Framework for Governance-Aware and Reversible Fractional Real Estate Ownership**

Authors: Ismet Abaci and Eyup Emre Ulku.

## Main features

- ERC-721 property registration.
- ERC-20 ownership shares for each property.
- Snapshot-based weighted voting.
- Quorum checks and explicit terminal states.
- Pull-based rent and tax claims.
- Full-share reassembly and NFT redemption.
- Controlled share burning during redemption.

Governance records proposal outcomes. It does not execute physical property-management actions.

## Contracts

- `Asset.sol`: Stores the property NFT and identification data.
- `AssetManager.sol`: Manages custody, fractionalization, rent, tax, and redemption.
- `FractionalShareToken.sol`: Implements shares, vote checkpoints, and rent claims.
- `Election.sol`: Implements proposals, weighted voting, quorum, and finalization.
- `IFractionalShareToken.sol`: Defines the shared token interface.
- `RevertingReceiver.sol`: Supports denial-of-service regression tests.

## Installation

```bash
npm ci
npm run compile
```

## Tests

```bash
npm test
```

The current suite contains 54 tests in nine categories.

## Experiments

Run the holder-scalability experiment:

```bash
npm run experiment:scalability
```

Output: `scalability-results.csv`.

Run the governance experiments:

```bash
npm run experiment:governance
```

Outputs:

- `governance-results.json`
- `governance-results.md`

The governance script reproduces nine ownership scenarios. It also measures individual governance operations for 3, 10, 25, 50, and 100 holders.

## Gas report

```bash
npm run test:gas
```

The repository includes the latest output in `gas-report.txt`.

## Reproducibility

- Solidity: 0.8.20
- Optimizer: enabled, 200 runs
- Hardhat: 2.28.0
- OpenZeppelin Contracts: 4.9.6
- OpenZeppelin Contracts Upgradeable: 4.9.6

`package-lock.json` fixes the dependency versions.

## Security scope

The prototype is checked with 54 regression tests and Slither 0.11.3. Slither
reported 17 raw findings. Three belong only to the test mock. No finding was
confirmed as an exploitable production vulnerability. Raw outputs are in
`slither-report.txt` and `slither-report.json`. Classifications are in
`SECURITY_ANALYSIS.md`.

Run a fresh analysis after each contract change. These checks are not a formal audit. Public testnet deployment, formal verification, and an independent security audit remain outside the current scope.

## License

MIT
