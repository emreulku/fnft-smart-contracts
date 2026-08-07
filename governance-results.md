# Governance experiment results

## Scenario outcomes

| Scenario | Distribution | Quorum | Yes-No | Outcome |
|---|---:|---:|---:|---|
| Equal, two-holder tie | 500-500 | 50% | 500-500 | Tied |
| Equal, two-holder partial turnout | 500-500 | 1% | 500-0 | Succeeded (yes) |
| Equal, five-holder majority | 5 x 200 | 60% | 600-400 | Succeeded (yes) |
| Equal, five-holder quorum shortfall | 5 x 200 | 80% | 600-0 | QuorumNotMet |
| Equal, ten-holder tie | 10 x 100 | 50% | 500-500 | Tied |
| Equal, ten-holder quorum shortfall | 10 x 100 | 30% | 200-0 | QuorumNotMet |
| Concentrated, majority opposed | 600-200-100-100 | 50% | 400-600 | Succeeded (no) |
| Concentrated, minorities only | 600-200-100-100 | 50% | 400-0 | QuorumNotMet |
| Fragmented, one versus thirty | 1 x 400; 60 x 10 | 50% | 400-300 | Succeeded (yes) |

## Governance operation gas

| Holders | createProposal | vote | finalizeProposal |
|---:|---:|---:|---:|
| 3 | 298494 | 112519 | 82153 |
| 10 | 298494 | 112519 | 82153 |
| 25 | 298494 | 112519 | 82153 |
| 50 | 298494 | 112519 | 82153 |
| 100 | 298494 | 112519 | 82153 |
