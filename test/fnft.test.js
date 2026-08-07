const { expect } = require("chai");
const { ethers, network } = require("hardhat");
const { time, mine } = require("@nomicfoundation/hardhat-network-helpers");

async function deployFullSystem() {
  const signers = await ethers.getSigners();
  const [government, owner1, owner2, owner3, tenant, outsider] = signers;

  const Asset = await ethers.getContractFactory("Asset");
  const asset = await Asset.connect(government).deploy();
  await asset.waitForDeployment();

  const ShareTokenImpl = await ethers.getContractFactory("FractionalShareToken");
  const shareTokenImpl = await ShareTokenImpl.connect(government).deploy();
  await shareTokenImpl.waitForDeployment();

  const AssetManager = await ethers.getContractFactory("AssetManager");
  const assetManager = await AssetManager.connect(government).deploy(
    await asset.getAddress(),
    await shareTokenImpl.getAddress()
  );
  await assetManager.waitForDeployment();

  const Election = await ethers.getContractFactory("Election");
  const election = await Election.connect(government).deploy(await assetManager.getAddress());
  await election.waitForDeployment();

  const RevertingReceiver = await ethers.getContractFactory("RevertingReceiver");

  return { government, owner1, owner2, owner3, tenant, outsider, signers, asset, assetManager, election, RevertingReceiver };
}

async function mintAndFractionalize(ctx, tokenId, holders, amounts, symbol = "FNFT") {
  const { government, asset, assetManager } = ctx;
  await asset.connect(government).mint(government.address, tokenId, "APT-101", 0, 0);
  await asset.connect(government).approve(await assetManager.getAddress(), tokenId);
  const tx = await assetManager.connect(government).fractionalize(tokenId, holders, amounts, symbol);
  await tx.wait();
  const shareTokenAddr = await assetManager.shareTokenOf(tokenId);
  const shareToken = await ethers.getContractAt("FractionalShareToken", shareTokenAddr);
  return shareToken;
}

const YES_NO = ["yes", "no"];

describe("F-NFT real estate system", function () {
  const TOKEN_ID = 1;
  const TOTAL_SHARES = 1000n;

  describe("0. Deployment and initialization guards", function () {
    it("rejects deploying AssetManager with a zero Asset NFT address", async function () {
      const [government] = await ethers.getSigners();
      const ShareTokenImpl = await ethers.getContractFactory("FractionalShareToken");
      const shareTokenImpl = await ShareTokenImpl.connect(government).deploy();
      await shareTokenImpl.waitForDeployment();
      const AssetManager = await ethers.getContractFactory("AssetManager");

      await expect(
        AssetManager.connect(government).deploy(ethers.ZeroAddress, await shareTokenImpl.getAddress())
      ).to.be.revertedWith("AssetManager: zero asset NFT address");
    });

    it("rejects deploying AssetManager with a zero share-token implementation address", async function () {
      const [government] = await ethers.getSigners();
      const Asset = await ethers.getContractFactory("Asset");
      const asset = await Asset.connect(government).deploy();
      await asset.waitForDeployment();
      const AssetManager = await ethers.getContractFactory("AssetManager");

      await expect(
        AssetManager.connect(government).deploy(await asset.getAddress(), ethers.ZeroAddress)
      ).to.be.revertedWith("AssetManager: zero share token implementation address");
    });

    it("rejects deploying Election with a zero AssetManager address", async function () {
      const [government] = await ethers.getSigners();
      const Election = await ethers.getContractFactory("Election");

      await expect(Election.connect(government).deploy(ethers.ZeroAddress)).to.be.revertedWith(
        "Election: zero asset manager address"
      );
    });

    it("rejects initializing a share token with a zero AssetManager address", async function () {
      const [government, holder] = await ethers.getSigners();
      const ShareToken = await ethers.getContractFactory("FractionalShareToken");
      const shareToken = await ShareToken.connect(government).deploy();
      await shareToken.waitForDeployment();

      await expect(
        shareToken.initialize("F-NFT Shares", "FNFT", TOKEN_ID, ethers.ZeroAddress, [holder.address], [TOTAL_SHARES])
      ).to.be.revertedWith("FractionalShareToken: zero asset manager address");
    });
  });

  describe("1. Asset minting", function () {
    it("allows the government to mint a property NFT", async function () {
      const ctx = await deployFullSystem();
      await expect(
        ctx.asset.connect(ctx.government).mint(ctx.government.address, TOKEN_ID, "APT-101", 40712800, -74006000)
      )
        .to.emit(ctx.asset, "AssetMinted")
        .withArgs(ctx.government.address, TOKEN_ID, "APT-101");
      expect(await ctx.asset.ownerOf(TOKEN_ID)).to.equal(ctx.government.address);
    });

    it("rejects minting by non-government accounts", async function () {
      const ctx = await deployFullSystem();
      await expect(
        ctx.asset.connect(ctx.owner1).mint(ctx.owner1.address, TOKEN_ID, "APT-101", 0, 0)
      ).to.be.revertedWith("Ownable: caller is not the owner");
    });

    it("rejects double-minting the same tokenId", async function () {
      const ctx = await deployFullSystem();
      await ctx.asset.connect(ctx.government).mint(ctx.government.address, TOKEN_ID, "APT-101", 0, 0);
      await expect(
        ctx.asset.connect(ctx.government).mint(ctx.government.address, TOKEN_ID, "APT-101", 0, 0)
      ).to.be.revertedWith("Asset: tokenId already minted");
    });
  });

  describe("2. Fractionalization", function () {
    it("locks the Asset NFT and mints a genuine ERC-20 token with correct balances", async function () {
      const ctx = await deployFullSystem();
      const shareToken = await mintAndFractionalize(
        ctx,
        TOKEN_ID,
        [ctx.owner1.address, ctx.owner2.address, ctx.owner3.address],
        [500n, 300n, 200n]
      );

      expect(await ctx.asset.ownerOf(TOKEN_ID)).to.equal(await ctx.assetManager.getAddress());
      expect(await shareToken.totalSupply()).to.equal(1000n);
      expect(await shareToken.balanceOf(ctx.owner1.address)).to.equal(500n);
      expect(await shareToken.balanceOf(ctx.owner2.address)).to.equal(300n);
      expect(await shareToken.balanceOf(ctx.owner3.address)).to.equal(200n);
    });

    it("rejects fractionalizing the same asset twice", async function () {
      const ctx = await deployFullSystem();
      await mintAndFractionalize(ctx, TOKEN_ID, [ctx.owner1.address], [TOTAL_SHARES]);
      await expect(
        ctx.assetManager.connect(ctx.government).fractionalize(TOKEN_ID, [ctx.owner1.address], [TOTAL_SHARES], "X")
      ).to.be.revertedWith("AssetManager: already fractionalized");
    });

    it("rejects mismatched holders/amounts array lengths", async function () {
      const ctx = await deployFullSystem();
      await ctx.asset.connect(ctx.government).mint(ctx.government.address, TOKEN_ID, "APT-101", 0, 0);
      await ctx.asset.connect(ctx.government).approve(await ctx.assetManager.getAddress(), TOKEN_ID);
      await expect(
        ctx.assetManager
          .connect(ctx.government)
          .fractionalize(TOKEN_ID, [ctx.owner1.address, ctx.owner2.address], [500n], "X")
      ).to.be.revertedWith("AssetManager: length mismatch");
    });

    it("rejects fractionalizing with an empty holder list", async function () {
      const ctx = await deployFullSystem();
      await ctx.asset.connect(ctx.government).mint(ctx.government.address, TOKEN_ID, "APT-101", 0, 0);
      await ctx.asset.connect(ctx.government).approve(await ctx.assetManager.getAddress(), TOKEN_ID);
      await expect(
        ctx.assetManager.connect(ctx.government).fractionalize(TOKEN_ID, [], [], "X")
      ).to.be.revertedWith("AssetManager: no holders provided");
    });

    it("rejects fractionalization when the total initial share amount is zero", async function () {
      const ctx = await deployFullSystem();
      await ctx.asset.connect(ctx.government).mint(ctx.government.address, TOKEN_ID, "APT-101", 0, 0);
      await ctx.asset.connect(ctx.government).approve(await ctx.assetManager.getAddress(), TOKEN_ID);
      await expect(
        ctx.assetManager
          .connect(ctx.government)
          .fractionalize(TOKEN_ID, [ctx.owner1.address, ctx.owner2.address], [0n, 0n], "X")
      ).to.be.revertedWith("AssetManager: total shares must be > 0");
      // The NFT must remain safely with the government, not locked inside AssetManager.
      expect(await ctx.asset.ownerOf(TOKEN_ID)).to.equal(ctx.government.address);
    });
  });

  describe("3. Standard ERC-20 compliance", function () {
    it("supports transfer, approve, and transferFrom", async function () {
      const ctx = await deployFullSystem();
      const shareToken = await mintAndFractionalize(ctx, TOKEN_ID, [ctx.owner1.address], [TOTAL_SHARES]);

      await shareToken.connect(ctx.owner1).transfer(ctx.owner2.address, 200n);
      expect(await shareToken.balanceOf(ctx.owner1.address)).to.equal(800n);
      expect(await shareToken.balanceOf(ctx.owner2.address)).to.equal(200n);

      await shareToken.connect(ctx.owner2).approve(ctx.owner3.address, 150n);
      expect(await shareToken.allowance(ctx.owner2.address, ctx.owner3.address)).to.equal(150n);

      await shareToken.connect(ctx.owner3).transferFrom(ctx.owner2.address, ctx.owner3.address, 150n);
      expect(await shareToken.balanceOf(ctx.owner2.address)).to.equal(50n);
      expect(await shareToken.balanceOf(ctx.owner3.address)).to.equal(150n);
    });

    it("rejects transferring more shares than owned", async function () {
      const ctx = await deployFullSystem();
      const shareToken = await mintAndFractionalize(ctx, TOKEN_ID, [ctx.owner1.address], [TOTAL_SHARES]);
      await expect(shareToken.connect(ctx.owner1).transfer(ctx.owner2.address, TOTAL_SHARES + 1n)).to.be.reverted;
    });

    it("rejects transferring shares to the zero address", async function () {
      const ctx = await deployFullSystem();
      const shareToken = await mintAndFractionalize(ctx, TOKEN_ID, [ctx.owner1.address], [TOTAL_SHARES]);
      await expect(shareToken.connect(ctx.owner1).transfer(ethers.ZeroAddress, 100n)).to.be.reverted;
    });
  });

  describe("4. Snapshot-based weighted governance", function () {
    it("tallies weighted votes proportional to snapshot ownership", async function () {
      const ctx = await deployFullSystem();
      await mintAndFractionalize(
        ctx,
        TOKEN_ID,
        [ctx.owner1.address, ctx.owner2.address, ctx.owner3.address],
        [500n, 300n, 200n]
      );

      await ctx.election.connect(ctx.government).createProposal(TOKEN_ID, "Renovate the roof", 3600, YES_NO, 1);
      const proposalId = 0;

      await ctx.election.connect(ctx.owner1).vote(proposalId, 0); // yes
      await ctx.election.connect(ctx.owner2).vote(proposalId, 1); // no
      await ctx.election.connect(ctx.owner3).vote(proposalId, 0); // yes

      expect(await ctx.election.optionVotes(proposalId, 0)).to.equal(700n);
      expect(await ctx.election.optionVotes(proposalId, 1)).to.equal(300n);
      const info = await ctx.election.proposalInfo(proposalId);
      expect(info.totalVotes).to.equal(1000n);
    });

    it("rejects reuse of the same shares after they are transferred", async function () {
      const ctx = await deployFullSystem();
      const shareToken = await mintAndFractionalize(ctx, TOKEN_ID, [ctx.owner1.address], [TOTAL_SHARES]);

      await ctx.election.connect(ctx.government).createProposal(TOKEN_ID, "Renovate the roof", 3600, YES_NO, 1);
      const proposalId = 0;

      await ctx.election.connect(ctx.owner1).vote(proposalId, 0);
      expect(await ctx.election.optionVotes(proposalId, 0)).to.equal(1000n);

      await shareToken.connect(ctx.owner1).transfer(ctx.outsider.address, TOTAL_SHARES);

      await expect(ctx.election.connect(ctx.outsider).vote(proposalId, 0)).to.be.revertedWith(
        "Election: caller held no shares at snapshot"
      );
      expect(await ctx.election.optionVotes(proposalId, 0)).to.equal(1000n);
    });

    it("prevents same-block transfers from changing the proposal snapshot", async function () {
      const ctx = await deployFullSystem();
      const shareToken = await mintAndFractionalize(ctx, TOKEN_ID, [ctx.owner1.address], [TOTAL_SHARES]);

      // Disable automine so we can force the proposal-creation transaction and a subsequent
      // share transfer into the SAME block, simulating an attacker who front-runs / back-runs
      // the proposal-creation transaction within its own block.
      await network.provider.send("evm_setAutomine", [false]);
      try {
        const createTx = await ctx.election
          .connect(ctx.government)
          .createProposal(TOKEN_ID, "Renovate the roof", 3600, YES_NO, 1);
        const transferTx = await shareToken.connect(ctx.owner1).transfer(ctx.outsider.address, TOTAL_SHARES);
        await network.provider.send("evm_mine", []); // mines BOTH queued transactions in one block
        await createTx.wait();
        await transferTx.wait();
      } finally {
        await network.provider.send("evm_setAutomine", [true]);
      }

      const proposalId = 0;
      // Even though the transfer was mined in the exact same block as proposal creation, the
      // snapshot (creation block - 1) already reflects owner1 holding all shares BEFORE that
      // block began, so owner1's vote should still weigh 1000 and outsider's should be 0 --
      // proving the snapshot cannot be shifted by same-block activity.
      await mine(1); // advance past the deadline-independent snapshot block for getPastVotes' "< clock()" requirement is already satisfied; this just moves past the shared block for clarity.

      const ownerWeight = await shareToken.getPastVotes(ctx.owner1.address, (await ctx.election.proposalInfo(proposalId)).snapshotBlock);
      const outsiderWeight = await shareToken.getPastVotes(ctx.outsider.address, (await ctx.election.proposalInfo(proposalId)).snapshotBlock);
      expect(ownerWeight).to.equal(1000n);
      expect(outsiderWeight).to.equal(0n);

      await ctx.election.connect(ctx.owner1).vote(proposalId, 0);
      expect(await ctx.election.optionVotes(proposalId, 0)).to.equal(1000n);
      await expect(ctx.election.connect(ctx.outsider).vote(proposalId, 0)).to.be.revertedWith(
        "Election: caller held no shares at snapshot"
      );
    });

    it("rejects voting from an address holding no shares at the snapshot", async function () {
      const ctx = await deployFullSystem();
      await mintAndFractionalize(ctx, TOKEN_ID, [ctx.owner1.address], [TOTAL_SHARES]);
      await ctx.election.connect(ctx.government).createProposal(TOKEN_ID, "Renovate the roof", 3600, YES_NO, 1);
      await expect(ctx.election.connect(ctx.outsider).vote(0, 0)).to.be.revertedWith(
        "Election: caller held no shares at snapshot"
      );
    });

    it("rejects double voting from the same address", async function () {
      const ctx = await deployFullSystem();
      await mintAndFractionalize(ctx, TOKEN_ID, [ctx.owner1.address], [TOTAL_SHARES]);
      await ctx.election.connect(ctx.government).createProposal(TOKEN_ID, "Renovate the roof", 3600, YES_NO, 1);
      await ctx.election.connect(ctx.owner1).vote(0, 0);
      await expect(ctx.election.connect(ctx.owner1).vote(0, 1)).to.be.revertedWith("Election: already voted");
    });

    it("rejects votes cast after the deadline", async function () {
      const ctx = await deployFullSystem();
      await mintAndFractionalize(ctx, TOKEN_ID, [ctx.owner1.address], [TOTAL_SHARES]);
      await ctx.election.connect(ctx.government).createProposal(TOKEN_ID, "Renovate the roof", 3600, YES_NO, 1);
      await time.increase(3601);
      await expect(ctx.election.connect(ctx.owner1).vote(0, 0)).to.be.revertedWith("Election: voting period ended");
    });

    it("rejects an invalid option index", async function () {
      const ctx = await deployFullSystem();
      await mintAndFractionalize(ctx, TOKEN_ID, [ctx.owner1.address], [TOTAL_SHARES]);
      await ctx.election.connect(ctx.government).createProposal(TOKEN_ID, "Renovate the roof", 3600, YES_NO, 1);
      await expect(ctx.election.connect(ctx.owner1).vote(0, 5)).to.be.revertedWith("Election: invalid option index");
    });

    it("rejects proposal creation for a non-fractionalized asset", async function () {
      const ctx = await deployFullSystem();
      await expect(
        ctx.election.connect(ctx.government).createProposal(999, "Unknown asset", 3600, YES_NO, 1)
      ).to.be.revertedWith("Election: asset not fractionalized");
    });

    it("rejects proposal creation from non-government accounts", async function () {
      const ctx = await deployFullSystem();
      await mintAndFractionalize(ctx, TOKEN_ID, [ctx.owner1.address], [TOTAL_SHARES]);
      await expect(
        ctx.election.connect(ctx.owner1).createProposal(TOKEN_ID, "Unauthorized", 3600, YES_NO, 1)
      ).to.be.revertedWith("Ownable: caller is not the owner");
    });

    it("rejects zero-duration proposals", async function () {
      const ctx = await deployFullSystem();
      await mintAndFractionalize(ctx, TOKEN_ID, [ctx.owner1.address], [TOTAL_SHARES]);
      await expect(
        ctx.election.connect(ctx.government).createProposal(TOKEN_ID, "Bad", 0, YES_NO, 1)
      ).to.be.revertedWith("Election: invalid duration");
    });

    it("rejects an empty description", async function () {
      const ctx = await deployFullSystem();
      await mintAndFractionalize(ctx, TOKEN_ID, [ctx.owner1.address], [TOTAL_SHARES]);
      await expect(
        ctx.election.connect(ctx.government).createProposal(TOKEN_ID, "", 3600, YES_NO, 1)
      ).to.be.revertedWith("Election: empty description");
    });

    it("rejects fewer than two options", async function () {
      const ctx = await deployFullSystem();
      await mintAndFractionalize(ctx, TOKEN_ID, [ctx.owner1.address], [TOTAL_SHARES]);
      await expect(
        ctx.election.connect(ctx.government).createProposal(TOKEN_ID, "Bad", 3600, ["onlyOption"], 1)
      ).to.be.revertedWith("Election: at least two options required");
    });

    it("rejects an empty option string", async function () {
      const ctx = await deployFullSystem();
      await mintAndFractionalize(ctx, TOKEN_ID, [ctx.owner1.address], [TOTAL_SHARES]);
      await expect(
        ctx.election.connect(ctx.government).createProposal(TOKEN_ID, "Bad", 3600, ["yes", ""], 1)
      ).to.be.revertedWith("Election: empty option");
    });

    it("rejects a zero quorum threshold", async function () {
      const ctx = await deployFullSystem();
      await mintAndFractionalize(ctx, TOKEN_ID, [ctx.owner1.address], [TOTAL_SHARES]);
      await expect(
        ctx.election.connect(ctx.government).createProposal(TOKEN_ID, "Bad quorum", 3600, YES_NO, 0)
      ).to.be.revertedWith("Election: invalid quorum");
    });

    it("rejects proposal creation when the share token had no supply at the snapshot block", async function () {
      const ctx = await deployFullSystem();
      await ctx.asset.connect(ctx.government).mint(ctx.government.address, TOKEN_ID, "APT-101", 0, 0);
      await ctx.asset.connect(ctx.government).approve(await ctx.assetManager.getAddress(), TOKEN_ID);

      await network.provider.send("evm_setAutomine", [false]);
      let createTx;
      try {
        const fractionalizeTx = await ctx.assetManager
          .connect(ctx.government)
          .fractionalize(TOKEN_ID, [ctx.owner1.address], [TOTAL_SHARES], "FNFT");
        createTx = await ctx.election
          .connect(ctx.government)
          .createProposal(TOKEN_ID, "Same-block proposal", 3600, YES_NO, 4000, { gasLimit: 1_000_000 });
        await network.provider.send("evm_mine", []);
        await fractionalizeTx.wait();
      } finally {
        await network.provider.send("evm_setAutomine", [true]);
      }

      await expect(createTx.wait()).to.be.rejected;
      await expect(ctx.election.proposalInfo(0)).to.be.revertedWith("Election: unknown proposal");
    });

    it("finalizes a proposal as Succeeded when quorum is met, and records the winning option", async function () {
      const ctx = await deployFullSystem();
      await mintAndFractionalize(
        ctx,
        TOKEN_ID,
        [ctx.owner1.address, ctx.owner2.address, ctx.owner3.address],
        [500n, 300n, 200n]
      );
      // Quorum: 40% of total supply must vote.
      await ctx.election.connect(ctx.government).createProposal(TOKEN_ID, "Renovate the roof", 3600, YES_NO, 4000);
      const proposalId = 0;

      await ctx.election.connect(ctx.owner1).vote(proposalId, 0); // yes, 500
      await ctx.election.connect(ctx.owner2).vote(proposalId, 1); // no, 300
      // total votes so far = 800/1000 = 80% >= 40% quorum

      await time.increase(3601);
      await expect(ctx.election.finalizeProposal(proposalId))
        .to.emit(ctx.election, "ProposalFinalized")
        .withArgs(proposalId, 2n /* Succeeded */, 0n /* "yes" wins */, 800n);

      const info = await ctx.election.proposalInfo(proposalId);
      expect(info.finalized).to.equal(true);
      expect(info.state).to.equal(2n); // ProposalState.Succeeded
      expect(info.winningOption).to.equal(0n); // "yes"
    });

    it("finalizes a proposal as QuorumNotMet when participation is below the quorum threshold", async function () {
      const ctx = await deployFullSystem();
      await mintAndFractionalize(
        ctx,
        TOKEN_ID,
        [ctx.owner1.address, ctx.owner2.address, ctx.owner3.address],
        [500n, 300n, 200n]
      );
      // Quorum: 90% of total supply must vote.
      await ctx.election.connect(ctx.government).createProposal(TOKEN_ID, "Renovate the roof", 3600, YES_NO, 9000);
      const proposalId = 0;

      await ctx.election.connect(ctx.owner1).vote(proposalId, 0); // only 500/1000 = 50% turnout

      await time.increase(3601);
      await ctx.election.finalizeProposal(proposalId);

      const info = await ctx.election.proposalInfo(proposalId);
      expect(info.state).to.equal(1n); // ProposalState.QuorumNotMet
    });

    it("finalizes an equal highest tally as Tied without selecting an option by array order", async function () {
      const ctx = await deployFullSystem();
      await mintAndFractionalize(
        ctx,
        TOKEN_ID,
        [ctx.owner1.address, ctx.owner2.address],
        [500n, 500n]
      );
      await ctx.election.connect(ctx.government).createProposal(TOKEN_ID, "Renovate the roof", 3600, YES_NO, 4000);
      await ctx.election.connect(ctx.owner1).vote(0, 0);
      await ctx.election.connect(ctx.owner2).vote(0, 1);

      await time.increase(3601);
      await ctx.election.finalizeProposal(0);

      const info = await ctx.election.proposalInfo(0);
      expect(info.state).to.equal(3n); // ProposalState.Tied
      expect(info.winningOption).to.equal(ethers.MaxUint256);
    });

    it("rejects finalizing before the deadline", async function () {
      const ctx = await deployFullSystem();
      await mintAndFractionalize(ctx, TOKEN_ID, [ctx.owner1.address], [TOTAL_SHARES]);
      await ctx.election.connect(ctx.government).createProposal(TOKEN_ID, "Renovate the roof", 3600, YES_NO, 1);
      await expect(ctx.election.finalizeProposal(0)).to.be.revertedWith("Election: voting period not yet ended");
    });

    it("rejects finalizing the same proposal twice", async function () {
      const ctx = await deployFullSystem();
      await mintAndFractionalize(ctx, TOKEN_ID, [ctx.owner1.address], [TOTAL_SHARES]);
      await ctx.election.connect(ctx.government).createProposal(TOKEN_ID, "Renovate the roof", 3600, YES_NO, 1);
      await time.increase(3601);
      await ctx.election.finalizeProposal(0);
      await expect(ctx.election.finalizeProposal(0)).to.be.revertedWith("Election: already finalized");
    });
  });

  describe("5. Tax rate governance and pull-payment tax claims", function () {
    it("applies a default 10% tax rate at fractionalization", async function () {
      const ctx = await deployFullSystem();
      await mintAndFractionalize(ctx, TOKEN_ID, [ctx.owner1.address], [TOTAL_SHARES]);
      expect(await ctx.assetManager.taxBpsOf(TOKEN_ID)).to.equal(1000n);
    });

    it("allows only the government (owner) to update the tax rate", async function () {
      const ctx = await deployFullSystem();
      await mintAndFractionalize(ctx, TOKEN_ID, [ctx.owner1.address], [TOTAL_SHARES]);
      await expect(ctx.assetManager.connect(ctx.owner1).setTaxRate(TOKEN_ID, 2000n)).to.be.revertedWith(
        "Ownable: caller is not the owner"
      );
      await expect(ctx.assetManager.connect(ctx.government).setTaxRate(TOKEN_ID, 2000n))
        .to.emit(ctx.assetManager, "TaxRateUpdated")
        .withArgs(TOKEN_ID, 1000n, 2000n);
      expect(await ctx.assetManager.taxBpsOf(TOKEN_ID)).to.equal(2000n);
    });

    it("rejects a tax rate above 100%", async function () {
      const ctx = await deployFullSystem();
      await mintAndFractionalize(ctx, TOKEN_ID, [ctx.owner1.address], [TOTAL_SHARES]);
      await expect(
        ctx.assetManager.connect(ctx.government).setTaxRate(TOKEN_ID, 10001n)
      ).to.be.revertedWith("AssetManager: invalid tax rate");
    });

    it("prevents a non-receiving government address from blocking rent distribution", async function () {
      const ctx = await deployFullSystem();
      const badGovernment = await ctx.RevertingReceiver.connect(ctx.government).deploy();
      await badGovernment.waitForDeployment();

      // Deploy a fresh system whose AssetManager is owned by the reverting-receiver contract.
      const Asset = await ethers.getContractFactory("Asset");
      const asset2 = await Asset.connect(ctx.government).deploy();
      await asset2.waitForDeployment();
      const ShareTokenImpl = await ethers.getContractFactory("FractionalShareToken");
      const impl2 = await ShareTokenImpl.connect(ctx.government).deploy();
      await impl2.waitForDeployment();
      const AssetManager = await ethers.getContractFactory("AssetManager");
      const am2 = await AssetManager.connect(ctx.government).deploy(await asset2.getAddress(), await impl2.getAddress());
      await am2.waitForDeployment();
      await am2.connect(ctx.government).transferOwnership(await badGovernment.getAddress());

      await asset2.connect(ctx.government).mint(ctx.government.address, TOKEN_ID, "APT", 0, 0);
      await asset2.connect(ctx.government).approve(await am2.getAddress(), TOKEN_ID);
      const fractionalizeData = am2.interface.encodeFunctionData("fractionalize", [
        TOKEN_ID,
        [ctx.owner1.address],
        [TOTAL_SHARES],
        "X",
      ]);
      await badGovernment.connect(ctx.government).callAsSelf(await am2.getAddress(), fractionalizeData);

      // distributeRent must succeed even though the owning "government" contract rejects ETH,
      // because the tax portion is now accumulated in pendingTax rather than pushed directly.
      const rent = ethers.parseEther("1.0");
      await expect(am2.connect(ctx.tenant).distributeRent(TOKEN_ID, { value: rent })).to.not.be.reverted;
      expect(await am2.pendingTax()).to.equal((rent * 1000n) / 10000n);

      // The government contract's own claimTax() attempt fails (it refuses ETH), but this does
      // not block rent deposits or holder claims -- only its own pull is affected.
      const claimTaxData = am2.interface.encodeFunctionData("claimTax");
      await expect(
        badGovernment.connect(ctx.government).callAsSelf(await am2.getAddress(), claimTaxData)
      ).to.be.reverted;
    });

    it("lets the government claim accumulated tax via claimTax()", async function () {
      const ctx = await deployFullSystem();
      await mintAndFractionalize(ctx, TOKEN_ID, [ctx.owner1.address], [TOTAL_SHARES]);
      const rent = ethers.parseEther("1.0");
      await ctx.assetManager.connect(ctx.tenant).distributeRent(TOKEN_ID, { value: rent });

      const expectedTax = (rent * 1000n) / 10000n;
      expect(await ctx.assetManager.pendingTax()).to.equal(expectedTax);

      const balBefore = await ethers.provider.getBalance(ctx.government.address);
      const tx = await ctx.assetManager.connect(ctx.government).claimTax();
      const receipt = await tx.wait();
      const gasCost = receipt.gasUsed * receipt.gasPrice;
      const balAfter = await ethers.provider.getBalance(ctx.government.address);

      expect(balAfter - balBefore + gasCost).to.equal(expectedTax);
      expect(await ctx.assetManager.pendingTax()).to.equal(0n);
    });

    it("rejects claimTax when there is nothing to claim", async function () {
      const ctx = await deployFullSystem();
      await expect(ctx.assetManager.connect(ctx.government).claimTax()).to.be.revertedWith(
        "AssetManager: nothing to claim"
      );
    });

    it("rejects claimTax from non-government accounts", async function () {
      const ctx = await deployFullSystem();
      await mintAndFractionalize(ctx, TOKEN_ID, [ctx.owner1.address], [TOTAL_SHARES]);
      await ctx.assetManager.connect(ctx.tenant).distributeRent(TOKEN_ID, { value: ethers.parseEther("1.0") });
      await expect(ctx.assetManager.connect(ctx.owner1).claimTax()).to.be.revertedWith(
        "Ownable: caller is not the owner"
      );
    });
  });

  describe("6. Pull-based rent distribution", function () {
    it("distributes rent proportionally and lets holders claim their own share", async function () {
      const ctx = await deployFullSystem();
      const shareToken = await mintAndFractionalize(
        ctx,
        TOKEN_ID,
        [ctx.owner1.address, ctx.owner2.address, ctx.owner3.address],
        [500n, 300n, 200n]
      );

      const rent = ethers.parseEther("1.0");
      await ctx.assetManager.connect(ctx.tenant).distributeRent(TOKEN_ID, { value: rent });

      const distributable = (rent * 9000n) / 10000n;
      const expected1 = (distributable * 500n) / 1000n;

      expect(await shareToken.claimableRent(ctx.owner1.address)).to.equal(expected1);

      const balBefore = await ethers.provider.getBalance(ctx.owner1.address);
      const tx = await shareToken.connect(ctx.owner1).claimRent();
      const receipt = await tx.wait();
      const gasCost = receipt.gasUsed * receipt.gasPrice;
      const balAfter = await ethers.provider.getBalance(ctx.owner1.address);

      expect(balAfter - balBefore + gasCost).to.equal(expected1);
      expect(await shareToken.claimableRent(ctx.owner1.address)).to.equal(0n);
    });

    it("prevents an ETH-rejecting holder from blocking other claims", async function () {
      const ctx = await deployFullSystem();
      const badReceiver = await ctx.RevertingReceiver.connect(ctx.government).deploy();
      await badReceiver.waitForDeployment();

      const shareToken = await mintAndFractionalize(
        ctx,
        TOKEN_ID,
        [await badReceiver.getAddress(), ctx.owner2.address],
        [500n, 500n]
      );

      const rent = ethers.parseEther("1.0");
      await expect(ctx.assetManager.connect(ctx.tenant).distributeRent(TOKEN_ID, { value: rent })).to.not.be
        .reverted;

      const balBefore = await ethers.provider.getBalance(ctx.owner2.address);
      const tx = await shareToken.connect(ctx.owner2).claimRent();
      const receipt = await tx.wait();
      const gasCost = receipt.gasUsed * receipt.gasPrice;
      const balAfter = await ethers.provider.getBalance(ctx.owner2.address);
      const distributable = (rent * 9000n) / 10000n;
      expect(balAfter - balBefore + gasCost).to.equal(distributable / 2n);

      const claimData = shareToken.interface.encodeFunctionData("claimRent");
      await expect(
        badReceiver.connect(ctx.government).callAsSelf(await shareToken.getAddress(), claimData)
      ).to.be.reverted;
    });

    it("rejects zero-value rent deposits", async function () {
      const ctx = await deployFullSystem();
      await mintAndFractionalize(ctx, TOKEN_ID, [ctx.owner1.address], [TOTAL_SHARES]);
      await expect(
        ctx.assetManager.connect(ctx.tenant).distributeRent(TOKEN_ID, { value: 0 })
      ).to.be.revertedWith("AssetManager: no rent sent");
    });

    it("preserves the total-supply invariant across transfers, claims, and further deposits", async function () {
      const ctx = await deployFullSystem();
      const shareToken = await mintAndFractionalize(
        ctx,
        TOKEN_ID,
        [ctx.owner1.address, ctx.owner2.address, ctx.owner3.address],
        [500n, 300n, 200n]
      );
      await shareToken.connect(ctx.owner1).transfer(ctx.owner2.address, 100n);
      await ctx.assetManager.connect(ctx.tenant).distributeRent(TOKEN_ID, { value: ethers.parseEther("0.5") });
      await shareToken.connect(ctx.owner3).transfer(ctx.owner1.address, 50n);
      await ctx.assetManager.connect(ctx.tenant).distributeRent(TOKEN_ID, { value: ethers.parseEther("0.3") });

      const total =
        (await shareToken.balanceOf(ctx.owner1.address)) +
        (await shareToken.balanceOf(ctx.owner2.address)) +
        (await shareToken.balanceOf(ctx.owner3.address));
      expect(total).to.equal(TOTAL_SHARES);
      expect(await shareToken.totalSupply()).to.equal(TOTAL_SHARES);
    });

    it("keeps the sum of holder claims within the distributable pool under integer-rounding remainder", async function () {
      const ctx = await deployFullSystem();
      const shareToken = await mintAndFractionalize(
        ctx,
        TOKEN_ID,
        [ctx.owner1.address, ctx.owner2.address, ctx.owner3.address],
        [333n, 333n, 334n]
      );
      const rent = ethers.parseEther("1.0") + 7n;
      await ctx.assetManager.connect(ctx.tenant).distributeRent(TOKEN_ID, { value: rent });

      const c1 = await shareToken.claimableRent(ctx.owner1.address);
      const c2 = await shareToken.claimableRent(ctx.owner2.address);
      const c3 = await shareToken.claimableRent(ctx.owner3.address);
      const distributable = (rent * 9000n) / 10000n;

      expect(c1 + c2 + c3).to.be.lessThanOrEqual(distributable);
      expect(distributable - (c1 + c2 + c3)).to.be.lessThan(10n);
    });

    it("rejects claimRent when the caller has nothing to claim", async function () {
      const ctx = await deployFullSystem();
      const shareToken = await mintAndFractionalize(ctx, TOKEN_ID, [ctx.owner1.address], [TOTAL_SHARES]);
      await expect(shareToken.connect(ctx.owner1).claimRent()).to.be.revertedWith(
        "FractionalShareToken: nothing to claim"
      );
    });
  });

  describe("7. Redemption and re-fractionalization lifecycle", function () {
    it("does not expose a holder-accessible burn function", async function () {
      const ctx = await deployFullSystem();
      const shareToken = await mintAndFractionalize(ctx, TOKEN_ID, [ctx.owner1.address], [TOTAL_SHARES]);

      expect(shareToken.interface.getFunction("burn(uint256)")).to.equal(null);
      expect(await shareToken.totalSupply()).to.equal(TOTAL_SHARES);
    });

    it("rejects burnFrom calls from addresses other than AssetManager", async function () {
      const ctx = await deployFullSystem();
      const shareToken = await mintAndFractionalize(ctx, TOKEN_ID, [ctx.owner1.address], [TOTAL_SHARES]);

      await shareToken.connect(ctx.owner1).approve(ctx.outsider.address, TOTAL_SHARES);
      await expect(
        shareToken.connect(ctx.outsider).burnFrom(ctx.owner1.address, TOTAL_SHARES)
      ).to.be.revertedWith("Ownable: caller is not the owner");
      expect(await shareToken.totalSupply()).to.equal(TOTAL_SHARES);
    });

    it("allows a sole shareholder to redeem the underlying NFT (after approving the burn)", async function () {
      const ctx = await deployFullSystem();
      const shareToken = await mintAndFractionalize(ctx, TOKEN_ID, [ctx.owner1.address], [TOTAL_SHARES]);

      await shareToken.connect(ctx.owner1).approve(await ctx.assetManager.getAddress(), TOTAL_SHARES);
      await ctx.assetManager.connect(ctx.owner1).redeemNFT(TOKEN_ID);

      expect(await ctx.asset.ownerOf(TOKEN_ID)).to.equal(ctx.owner1.address);
      expect(await shareToken.totalSupply()).to.equal(0n);
      expect(await ctx.assetManager.shareTokenOf(TOKEN_ID)).to.equal(ethers.ZeroAddress);
    });

    it("rejects redemption when caller does not own all shares", async function () {
      const ctx = await deployFullSystem();
      const shareToken = await mintAndFractionalize(
        ctx,
        TOKEN_ID,
        [ctx.owner1.address, ctx.owner2.address],
        [500n, 500n]
      );
      await shareToken.connect(ctx.owner1).approve(await ctx.assetManager.getAddress(), 500n);
      await expect(ctx.assetManager.connect(ctx.owner1).redeemNFT(TOKEN_ID)).to.be.revertedWith(
        "AssetManager: caller does not own all shares"
      );
    });

    it("deploys a fresh share-token clone (no stale state) if re-fractionalized after redemption", async function () {
      const ctx = await deployFullSystem();
      const firstToken = await mintAndFractionalize(ctx, TOKEN_ID, [ctx.owner1.address], [TOTAL_SHARES]);
      await firstToken.connect(ctx.owner1).approve(await ctx.assetManager.getAddress(), TOTAL_SHARES);
      await ctx.assetManager.connect(ctx.owner1).redeemNFT(TOKEN_ID);

      await ctx.asset.connect(ctx.owner1).approve(await ctx.assetManager.getAddress(), TOKEN_ID);
      await ctx.assetManager
        .connect(ctx.government)
        .fractionalize(TOKEN_ID, [ctx.owner2.address, ctx.owner3.address], [600n, 400n], "FNFT2");

      const secondTokenAddr = await ctx.assetManager.shareTokenOf(TOKEN_ID);
      expect(secondTokenAddr).to.not.equal(await firstToken.getAddress());

      const secondToken = await ethers.getContractAt("FractionalShareToken", secondTokenAddr);
      expect(await secondToken.balanceOf(ctx.owner1.address)).to.equal(0n);
      expect(await secondToken.balanceOf(ctx.owner2.address)).to.equal(600n);
      expect(await secondToken.balanceOf(ctx.owner3.address)).to.equal(400n);
    });
  });

  describe("8. Scalability: gas cost of rent deposit vs. number of fractional holders", function () {
    it("keeps distributeRent gas within a tight tolerance regardless of holder count (O(1) deposit)", async function () {
      this.timeout(120000);
      const ctx = await deployFullSystem();

      function deterministicHolderAddress(index) {
        const privateKey = ethers.keccak256(ethers.toUtf8Bytes(`fnft-gas-test-holder-${index}`));
        return new ethers.Wallet(privateKey).address;
      }

      async function deployWithNHolders(n, tokenId) {
        const holders = [];
        const amounts = [];
        for (let i = 0; i < n; i++) {
          holders.push(deterministicHolderAddress(i));
          amounts.push(1n);
        }
        await ctx.asset.connect(ctx.government).mint(ctx.government.address, tokenId, `APT-${tokenId}`, 0, 0);
        await ctx.asset.connect(ctx.government).approve(await ctx.assetManager.getAddress(), tokenId);
        await ctx.assetManager.connect(ctx.government).fractionalize(tokenId, holders, amounts, "SCALE");
        const tx = await ctx.assetManager
          .connect(ctx.tenant)
          .distributeRent(tokenId, { value: ethers.parseEther("1.0") });
        const receipt = await tx.wait();
        return receipt.gasUsed;
      }

      // Warm-up call: AssetManager.pendingTax transitions from a zero to a non-zero storage
      // slot on the very first distributeRent() call across the contract's lifetime, which
      // costs materially more gas (SSTORE zero->non-zero) than subsequent calls (SSTORE
      // non-zero->non-zero). Without this warm-up, whichever holder-count configuration runs
      // first would be unfairly penalized, confounding the O(1)-vs-O(n) comparison this
      // experiment is designed to isolate.
      await deployWithNHolders(1, 999);

      const gasWith3 = await deployWithNHolders(3, 101);
      const gasWith50 = await deployWithNHolders(50, 102);
      const gasWith100 = await deployWithNHolders(100, 103);

      // Check that rent-deposit gas remains stable as the holder count grows.
      const tolerance = Number(gasWith3) * 0.1;
      expect(Number(gasWith50)).to.be.closeTo(Number(gasWith3), tolerance);
      expect(Number(gasWith100)).to.be.closeTo(Number(gasWith3), tolerance);

      console.log(
        `      [scalability] distributeRent gas (single run) — 3 holders: ${gasWith3}, 50 holders: ${gasWith50}, 100 holders: ${gasWith100}`
      );
    });
  });
});
