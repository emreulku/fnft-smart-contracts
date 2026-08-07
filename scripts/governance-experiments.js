const { ethers, network } = require("hardhat");
const fs = require("fs");
const path = require("path");

const STATE_NAMES = ["Active", "QuorumNotMet", "Succeeded", "Tied"];
const OPTIONS = ["yes", "no"];

function walletFor(index) {
  const key = ethers.keccak256(ethers.toUtf8Bytes(`fnft-governance-holder-${index}`));
  return new ethers.Wallet(key, ethers.provider);
}

async function fund(wallets) {
  for (const wallet of wallets) {
    await network.provider.send("hardhat_setBalance", [wallet.address, "0x56BC75E2D63100000"]);
  }
}

async function deploySystem(government) {
  const Asset = await ethers.getContractFactory("Asset");
  const asset = await Asset.connect(government).deploy();
  await asset.waitForDeployment();

  const Token = await ethers.getContractFactory("FractionalShareToken");
  const tokenImplementation = await Token.connect(government).deploy();
  await tokenImplementation.waitForDeployment();

  const Manager = await ethers.getContractFactory("AssetManager");
  const manager = await Manager.connect(government).deploy(
    await asset.getAddress(),
    await tokenImplementation.getAddress()
  );
  await manager.waitForDeployment();

  const Election = await ethers.getContractFactory("Election");
  const election = await Election.connect(government).deploy(await manager.getAddress());
  await election.waitForDeployment();

  return { asset, manager, election };
}

async function createAsset(system, government, tokenId, wallets, shares) {
  await system.asset.connect(government).mint(government.address, tokenId, `APT-${tokenId}`, 0, 0);
  await system.asset.connect(government).approve(await system.manager.getAddress(), tokenId);
  await system.manager
    .connect(government)
    .fractionalize(tokenId, wallets.map((wallet) => wallet.address), shares, "FNFT");
}

async function runScenario(government, definition, tokenId) {
  const system = await deploySystem(government);
  const wallets = definition.shares.map((_, index) => walletFor(index));
  await fund(wallets);
  await createAsset(system, government, tokenId, wallets, definition.shares);

  const createTx = await system.election
    .connect(government)
    .createProposal(tokenId, definition.name, 60, OPTIONS, definition.quorumBps);
  const createReceipt = await createTx.wait();

  const voteGas = [];
  for (const vote of definition.votes) {
    const tx = await system.election.connect(wallets[vote.holder]).vote(0, vote.option);
    voteGas.push(Number((await tx.wait()).gasUsed));
  }

  await network.provider.send("evm_increaseTime", [61]);
  await network.provider.send("evm_mine");
  const finalizeTx = await system.election.connect(government).finalizeProposal(0);
  const finalizeReceipt = await finalizeTx.wait();
  const info = await system.election.proposalInfo(0);
  const yesVotes = await system.election.optionVotes(0, 0);
  const noVotes = await system.election.optionVotes(0, 1);

  return {
    name: definition.name,
    distribution: definition.distribution,
    quorumPercent: definition.quorumBps / 100,
    yesVotes: Number(yesVotes),
    noVotes: Number(noVotes),
    outcome: STATE_NAMES[Number(info.state)],
    winningOption: Number(info.state) === 2 ? OPTIONS[Number(info.winningOption)] : null,
    gas: {
      createProposal: Number(createReceipt.gasUsed),
      votes: voteGas,
      finalizeProposal: Number(finalizeReceipt.gasUsed),
    },
  };
}

function scenarioDefinitions() {
  return [
    {
      name: "Equal, two-holder tie",
      distribution: "500-500",
      shares: [500n, 500n],
      quorumBps: 5000,
      votes: [{ holder: 0, option: 0 }, { holder: 1, option: 1 }],
    },
    {
      name: "Equal, two-holder partial turnout",
      distribution: "500-500",
      shares: [500n, 500n],
      quorumBps: 100,
      votes: [{ holder: 0, option: 0 }],
    },
    {
      name: "Equal, five-holder majority",
      distribution: "5 x 200",
      shares: Array(5).fill(200n),
      quorumBps: 6000,
      votes: [0, 1, 2].map((holder) => ({ holder, option: 0 })).concat(
        [3, 4].map((holder) => ({ holder, option: 1 }))
      ),
    },
    {
      name: "Equal, five-holder quorum shortfall",
      distribution: "5 x 200",
      shares: Array(5).fill(200n),
      quorumBps: 8000,
      votes: [0, 1, 2].map((holder) => ({ holder, option: 0 })),
    },
    {
      name: "Equal, ten-holder tie",
      distribution: "10 x 100",
      shares: Array(10).fill(100n),
      quorumBps: 5000,
      votes: Array.from({ length: 10 }, (_, holder) => ({ holder, option: holder < 5 ? 0 : 1 })),
    },
    {
      name: "Equal, ten-holder quorum shortfall",
      distribution: "10 x 100",
      shares: Array(10).fill(100n),
      quorumBps: 3000,
      votes: [{ holder: 0, option: 0 }, { holder: 1, option: 0 }],
    },
    {
      name: "Concentrated, majority opposed",
      distribution: "600-200-100-100",
      shares: [600n, 200n, 100n, 100n],
      quorumBps: 5000,
      votes: [{ holder: 1, option: 0 }, { holder: 2, option: 0 }, { holder: 3, option: 0 }, { holder: 0, option: 1 }],
    },
    {
      name: "Concentrated, minorities only",
      distribution: "600-200-100-100",
      shares: [600n, 200n, 100n, 100n],
      quorumBps: 5000,
      votes: [{ holder: 1, option: 0 }, { holder: 2, option: 0 }, { holder: 3, option: 0 }],
    },
    {
      name: "Fragmented, one versus thirty",
      distribution: "1 x 400; 60 x 10",
      shares: [400n, ...Array(60).fill(10n)],
      quorumBps: 5000,
      votes: [{ holder: 0, option: 0 }].concat(
        Array.from({ length: 30 }, (_, index) => ({ holder: index + 1, option: 1 }))
      ),
    },
  ];
}

async function runOperationScaling(government) {
  const results = [];
  for (const count of [3, 10, 25, 50, 100]) {
    const system = await deploySystem(government);
    const wallets = Array.from({ length: count }, (_, index) => walletFor(index));
    await fund([wallets[0]]);
    await createAsset(system, government, 1000 + count, wallets, Array(count).fill(1n));

    const createTx = await system.election
      .connect(government)
      .createProposal(1000 + count, "Operation cost", 60, OPTIONS, 1);
    const createGas = Number((await createTx.wait()).gasUsed);
    const voteTx = await system.election.connect(wallets[0]).vote(0, 0);
    const voteGas = Number((await voteTx.wait()).gasUsed);

    await network.provider.send("evm_increaseTime", [61]);
    await network.provider.send("evm_mine");
    const finalizeTx = await system.election.connect(government).finalizeProposal(0);
    const finalizeGas = Number((await finalizeTx.wait()).gasUsed);

    results.push({ holders: count, createProposal: createGas, vote: voteGas, finalizeProposal: finalizeGas });
  }
  return results;
}

function markdown(results) {
  const lines = [
    "# Governance experiment results",
    "",
    "## Scenario outcomes",
    "",
    "| Scenario | Distribution | Quorum | Yes-No | Outcome |",
    "|---|---:|---:|---:|---|",
  ];
  for (const row of results.scenarios) {
    const outcome = row.winningOption ? `${row.outcome} (${row.winningOption})` : row.outcome;
    lines.push(`| ${row.name} | ${row.distribution} | ${row.quorumPercent}% | ${row.yesVotes}-${row.noVotes} | ${outcome} |`);
  }
  lines.push("", "## Governance operation gas", "", "| Holders | createProposal | vote | finalizeProposal |", "|---:|---:|---:|---:|");
  for (const row of results.operationScaling) {
    lines.push(`| ${row.holders} | ${row.createProposal} | ${row.vote} | ${row.finalizeProposal} |`);
  }
  return `${lines.join("\n")}\n`;
}

async function main() {
  const [government] = await ethers.getSigners();
  const scenarios = [];
  let tokenId = 1;
  for (const definition of scenarioDefinitions()) {
    scenarios.push(await runScenario(government, definition, tokenId++));
  }
  const operationScaling = await runOperationScaling(government);
  const results = { generatedAt: new Date().toISOString(), scenarios, operationScaling };

  const jsonPath = path.join(__dirname, "..", "governance-results.json");
  const markdownPath = path.join(__dirname, "..", "governance-results.md");
  fs.writeFileSync(jsonPath, `${JSON.stringify(results, null, 2)}\n`);
  fs.writeFileSync(markdownPath, markdown(results));
  console.log(`Wrote ${jsonPath}`);
  console.log(`Wrote ${markdownPath}`);
}

main().catch((error) => {
  console.error(error);
  process.exitCode = 1;
});
