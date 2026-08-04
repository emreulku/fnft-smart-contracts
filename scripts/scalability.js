/**
 * Reproducible scalability experiment for Table Z / Table Y of the manuscript.
 *
 * Measures gas cost of AssetManager.fractionalize() and AssetManager.distributeRent() as a
 * function of the number of initial fractional holders. Successful configurations are
 * repeated `REPEATS` times (default 3); configurations at and beyond the observed failure
 * boundary are attempted once. Success/failure and min/max/mean/stddev are reported.
 *
 * Usage (from the project root, after `npm install` and `npx hardhat compile` on a
 * network-connected machine -- or `node scripts/compile.js` in the sandboxed fallback flow):
 *
 *   npx hardhat run scripts/scalability.js --network hardhat
 *
 * Output is written to scalability-results.csv and also printed to stdout.
 */
const { ethers } = require("hardhat");
const fs = require("fs");
const path = require("path");

const HOLDER_COUNTS = [1, 3, 10, 25, 50, 100, 150, 153, 154, 160, 200];
const REPEATS = 3;

function deterministicHolderAddress(index) {
  const privateKey = ethers.keccak256(ethers.toUtf8Bytes(`fnft-scalability-holder-${index}`));
  return new ethers.Wallet(privateKey).address;
}

function mean(arr) {
  return arr.reduce((a, b) => a + b, 0) / arr.length;
}
function stddev(arr) {
  const m = mean(arr);
  return Math.sqrt(mean(arr.map((x) => (x - m) ** 2)));
}

async function deployFreshSystem(government) {
  const Asset = await ethers.getContractFactory("Asset");
  const asset = await Asset.connect(government).deploy();
  await asset.waitForDeployment();

  const ShareTokenImpl = await ethers.getContractFactory("FractionalShareToken");
  const impl = await ShareTokenImpl.connect(government).deploy();
  await impl.waitForDeployment();

  const AssetManager = await ethers.getContractFactory("AssetManager");
  const assetManager = await AssetManager.connect(government).deploy(
    await asset.getAddress(),
    await impl.getAddress()
  );
  await assetManager.waitForDeployment();

  return { asset, assetManager };
}

async function main() {
  const [government, tenant] = await ethers.getSigners();
  const results = [];

  for (const n of HOLDER_COUNTS) {
    const fractionalizeGasSamples = [];
    const distributeRentGasSamples = [];
    let failure = null;

    for (let r = 0; r < REPEATS; r++) {
      // Fresh AssetManager per repeat so that pendingTax / storage warm-up effects (see
      // manuscript Section 3.X.4) do not bias later repeats relative to earlier ones.
      const { asset, assetManager } = await deployFreshSystem(government);

      const holders = [];
      const amounts = [];
      for (let i = 0; i < n; i++) {
        // Hash-derived fixed keys provide deterministic, address-like byte distributions.
        // Avoid sequential 0x...0001 addresses because their many zero bytes would
        // artificially reduce calldata gas.
        holders.push(deterministicHolderAddress(i));
        amounts.push(1n);
      }

      const tokenId = 1;
      await asset.connect(government).mint(government.address, tokenId, "APT", 0, 0);
      await asset.connect(government).approve(await assetManager.getAddress(), tokenId);

      try {
        const fracTx = await assetManager.connect(government).fractionalize(tokenId, holders, amounts, "SCALE");
        const fracReceipt = await fracTx.wait();
        fractionalizeGasSamples.push(Number(fracReceipt.gasUsed));
      } catch (e) {
        failure = e.shortMessage || e.reason || e.message || String(e);
        break;
      }

      // Warm-up the pendingTax slot with a throwaway asset before the measured deposit, so
      // that the measured distributeRent call reflects steady-state (non-first-call) gas cost.
      const warmupTokenId = 2;
      await asset.connect(government).mint(government.address, warmupTokenId, "WARMUP", 0, 0);
      await asset.connect(government).approve(await assetManager.getAddress(), warmupTokenId);
      await assetManager.connect(government).fractionalize(warmupTokenId, [government.address], [1n], "WARM");
      await assetManager.connect(tenant).distributeRent(warmupTokenId, { value: ethers.parseEther("0.01") });

      const rentTx = await assetManager.connect(tenant).distributeRent(tokenId, { value: ethers.parseEther("1.0") });
      const rentReceipt = await rentTx.wait();
      distributeRentGasSamples.push(Number(rentReceipt.gasUsed));
    }

    if (failure) {
      results.push({ holders: n, status: "failed", error: failure });
      console.log(`holders=${n}\tstatus=failed\terror=${failure}`);
      continue;
    }

    results.push({
      holders: n,
      status: "success",
      fractionalize: {
        min: Math.min(...fractionalizeGasSamples),
        max: Math.max(...fractionalizeGasSamples),
        mean: mean(fractionalizeGasSamples),
        stddev: stddev(fractionalizeGasSamples),
        samples: fractionalizeGasSamples,
      },
      distributeRent: {
        min: Math.min(...distributeRentGasSamples),
        max: Math.max(...distributeRentGasSamples),
        mean: mean(distributeRentGasSamples),
        stddev: stddev(distributeRentGasSamples),
        samples: distributeRentGasSamples,
      },
    });

    console.log(
      `holders=${n}\tfractionalize_mean=${mean(fractionalizeGasSamples).toFixed(0)}\t` +
        `distributeRent_mean=${mean(distributeRentGasSamples).toFixed(0)}\t` +
        `distributeRent_stddev=${stddev(distributeRentGasSamples).toFixed(1)}`
    );
  }

  const csvLines = [
    "holders,status,repeats,fractionalize_min,fractionalize_max,fractionalize_mean,fractionalize_stddev,distributeRent_min,distributeRent_max,distributeRent_mean,distributeRent_stddev,error",
  ];
  for (const r of results) {
    if (r.status === "failed") {
      csvLines.push([r.holders, r.status, 1, "", "", "", "", "", "", "", "", JSON.stringify(r.error)].join(","));
      continue;
    }
    csvLines.push(
      [
        r.holders,
        r.status,
        r.fractionalize.samples.length,
        r.fractionalize.min,
        r.fractionalize.max,
        r.fractionalize.mean.toFixed(1),
        r.fractionalize.stddev.toFixed(1),
        r.distributeRent.min,
        r.distributeRent.max,
        r.distributeRent.mean.toFixed(1),
        r.distributeRent.stddev.toFixed(1),
        "",
      ].join(",")
    );
  }
  const outPath = path.join(__dirname, "..", "scalability-results.csv");
  fs.writeFileSync(outPath, csvLines.join("\n") + "\n");
  console.log(`\nWrote ${outPath}`);
}

main().catch((e) => {
  console.error(e);
  process.exit(1);
});
