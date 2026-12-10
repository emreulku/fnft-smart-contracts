const { expect } = require("chai");
const { ethers } = require("hardhat");
const { time } = require("@nomicfoundation/hardhat-network-helpers");

async function deploySystem() {
  const [administrator, holder1, holder2, holder3, tenant, delegatee] =
    await ethers.getSigners();

  const Asset = await ethers.getContractFactory("Asset");
  const asset = await Asset.deploy();
  await asset.waitForDeployment();

  const ShareToken = await ethers.getContractFactory("FractionalShareToken");
  const implementation = await ShareToken.deploy();
  await implementation.waitForDeployment();

  const AssetManager = await ethers.getContractFactory("AssetManager");
  const manager = await AssetManager.deploy(
    await asset.getAddress(),
    await implementation.getAddress()
  );
  await manager.waitForDeployment();

  const Election = await ethers.getContractFactory("Election");
  const election = await Election.deploy(await manager.getAddress());
  await election.waitForDeployment();

  return {
    administrator,
    holder1,
    holder2,
    holder3,
    tenant,
    delegatee,
    asset,
    manager,
    election,
  };
}

async function fractionalize(ctx, holders, amounts, tokenId = 1n) {
  await ctx.asset.mint(ctx.administrator.address, tokenId, "APT-101", 0, 0);
  await ctx.asset.approve(await ctx.manager.getAddress(), tokenId);
  await ctx.manager.fractionalize(tokenId, holders, amounts, "FNFT");
  const tokenAddress = await ctx.manager.shareTokenOf(tokenId);
  return ethers.getContractAt("FractionalShareToken", tokenAddress);
}

describe("JSSSE revision: lifecycle and governance clarifications", function () {
  it("allows snapshot voting power to be exercised by a zero-balance delegate", async function () {
    const ctx = await deploySystem();
    const token = await fractionalize(ctx, [ctx.holder1.address], [1000n]);

    await token.connect(ctx.holder1).delegate(ctx.delegatee.address);
    await ctx.election.createProposal(1n, "Approve maintenance", 3600, ["yes", "no"], 1);
    const info = await ctx.election.proposalInfo(0);

    expect(await token.balanceOf(ctx.delegatee.address)).to.equal(0n);
    expect(await token.getPastVotes(ctx.delegatee.address, info.snapshotBlock)).to.equal(1000n);
    expect(await token.getPastVotes(ctx.holder1.address, info.snapshotBlock)).to.equal(0n);

    await ctx.election.connect(ctx.delegatee).vote(0, 0);
    expect(await ctx.election.optionVotes(0, 0)).to.equal(1000n);
  });

  it("keeps redemption unavailable during holdout and enables it after full consolidation", async function () {
    const ctx = await deploySystem();
    const token = await fractionalize(
      ctx,
      [ctx.holder1.address, ctx.holder2.address],
      [600n, 400n]
    );

    await token.connect(ctx.holder1).approve(await ctx.manager.getAddress(), 600n);
    await expect(ctx.manager.connect(ctx.holder1).redeemNFT(1n)).to.be.revertedWith(
      "AssetManager: caller does not own all shares"
    );

    await token.connect(ctx.holder2).transfer(ctx.holder1.address, 400n);
    await token.connect(ctx.holder1).approve(await ctx.manager.getAddress(), 1000n);
    await ctx.manager.connect(ctx.holder1).redeemNFT(1n);

    expect(await ctx.asset.ownerOf(1n)).to.equal(ctx.holder1.address);
    expect(await token.totalSupply()).to.equal(0n);
  });

  it("preserves accrued rent claims after transfers and redemption", async function () {
    const ctx = await deploySystem();
    const token = await fractionalize(
      ctx,
      [ctx.holder1.address, ctx.holder2.address],
      [600n, 400n]
    );

    await ctx.manager.connect(ctx.tenant).distributeRent(1n, {
      value: ethers.parseEther("1"),
    });
    expect(await token.claimableRent(ctx.holder1.address)).to.equal(
      ethers.parseEther("0.54")
    );
    expect(await token.claimableRent(ctx.holder2.address)).to.equal(
      ethers.parseEther("0.36")
    );

    await token.connect(ctx.holder2).transfer(ctx.holder1.address, 400n);
    await token.connect(ctx.holder1).approve(await ctx.manager.getAddress(), 1000n);
    await ctx.manager.connect(ctx.holder1).redeemNFT(1n);

    expect(await token.claimableRent(ctx.holder1.address)).to.equal(
      ethers.parseEther("0.54")
    );
    expect(await token.claimableRent(ctx.holder2.address)).to.equal(
      ethers.parseEther("0.36")
    );

    await token.connect(ctx.holder1).claimRent();
    await token.connect(ctx.holder2).claimRent();
    expect(await ethers.provider.getBalance(await token.getAddress())).to.equal(0n);
  });

  it("keeps a pre-redemption proposal attached to its original snapshot lifecycle", async function () {
    const ctx = await deploySystem();
    const firstToken = await fractionalize(
      ctx,
      [ctx.holder1.address, ctx.holder2.address],
      [600n, 400n]
    );

    await ctx.election.createProposal(1n, "Approve maintenance", 60, ["yes", "no"], 5000);
    const before = await ctx.election.proposalInfo(0);

    await firstToken.connect(ctx.holder2).transfer(ctx.holder1.address, 400n);
    await firstToken.connect(ctx.holder1).approve(await ctx.manager.getAddress(), 1000n);
    await ctx.manager.connect(ctx.holder1).redeemNFT(1n);

    await ctx.election.connect(ctx.holder1).vote(0, 0);
    await ctx.election.connect(ctx.holder2).vote(0, 1);
    await time.increaseTo(before.deadline + 1n);
    await ctx.election.finalizeProposal(0);

    const finalized = await ctx.election.proposalInfo(0);
    expect(finalized.finalized).to.equal(true);
    expect(finalized.totalVotes).to.equal(1000n);
    expect(finalized.shareToken).to.equal(await firstToken.getAddress());

    await ctx.asset.connect(ctx.holder1).approve(await ctx.manager.getAddress(), 1n);
    await ctx.manager.fractionalize(
      1n,
      [ctx.holder3.address],
      [1000n],
      "FNFT2"
    );
    const secondTokenAddress = await ctx.manager.shareTokenOf(1n);
    expect(secondTokenAddress).to.not.equal(await firstToken.getAddress());
    expect((await ctx.election.proposalInfo(0)).shareToken).to.equal(
      await firstToken.getAddress()
    );
  });

  it("bounds aggregate rent liabilities by the share-token balance despite rounding dust", async function () {
    const ctx = await deploySystem();
    const token = await fractionalize(
      ctx,
      [ctx.holder1.address, ctx.holder2.address, ctx.holder3.address],
      [333n, 333n, 334n]
    );
    await ctx.manager.setTaxRate(1n, 0);

    const deposit = ethers.parseEther("1") + 7n;
    await ctx.manager.connect(ctx.tenant).distributeRent(1n, { value: deposit });

    const liabilities =
      (await token.claimableRent(ctx.holder1.address)) +
      (await token.claimableRent(ctx.holder2.address)) +
      (await token.claimableRent(ctx.holder3.address));
    const balance = await ethers.provider.getBalance(await token.getAddress());

    expect(liabilities).to.be.at.most(balance);
    expect(balance - liabilities).to.equal(1n);
  });
});
