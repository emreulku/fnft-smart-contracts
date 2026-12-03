const hre = require("hardhat");

async function main() {
  const latestBlock = await hre.ethers.provider.getBlock("latest");
  const compiler = hre.config.solidity.compilers[0];

  console.log(
    JSON.stringify(
      {
        node: process.version,
        hardhat: require("hardhat/package.json").version,
        ethers: hre.ethers.version,
        solidity: compiler.version,
        evmVersion: compiler.settings.evmVersion,
        optimizer: compiler.settings.optimizer,
        network: hre.network.name,
        configuredNetwork: hre.config.networks.hardhat,
        latestBlockGasLimit: latestBlock.gasLimit.toString(),
      },
      (_key, value) => (typeof value === "bigint" ? value.toString() : value),
      2
    )
  );
}

main().catch((error) => {
  console.error(error);
  process.exitCode = 1;
});
