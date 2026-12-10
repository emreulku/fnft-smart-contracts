const solc = require("solc");
const fs = require("fs");
const path = require("path");

const CONTRACTS_DIR = path.join(__dirname, "..", "contracts");
const ARTIFACTS_DIR = path.join(__dirname, "..", "artifacts");
const NODE_MODULES = path.join(__dirname, "..", "node_modules");

function findImports(importPath) {
  // Resolve @openzeppelin/... and local ./ imports
  let fullPath;
  if (importPath.startsWith(".")) {
    fullPath = path.join(CONTRACTS_DIR, importPath);
  } else {
    fullPath = path.join(NODE_MODULES, importPath);
  }
  try {
    return { contents: fs.readFileSync(fullPath, "utf8") };
  } catch (e) {
    return { error: "File not found: " + importPath };
  }
}

function collectSources() {
  const sources = {};
  function walk(dir, prefix) {
    for (const entry of fs.readdirSync(dir, { withFileTypes: true })) {
      const fullPath = path.join(dir, entry.name);
      const relKey = prefix ? prefix + "/" + entry.name : entry.name;
      if (entry.isDirectory()) {
        walk(fullPath, relKey);
      } else if (entry.name.endsWith(".sol")) {
        sources[relKey] = { content: fs.readFileSync(fullPath, "utf8") };
      }
    }
  }
  walk(CONTRACTS_DIR, "");
  return sources;
}

function main() {
  const sources = collectSources();

  const input = {
    language: "Solidity",
    sources,
    settings: {
      evmVersion: "paris",
      optimizer: { enabled: true, runs: 200 },
      outputSelection: {
        "*": {
          "*": ["abi", "evm.bytecode.object", "evm.deployedBytecode.object", "evm.gasEstimates"],
        },
      },
    },
  };

  const output = JSON.parse(solc.compile(JSON.stringify(input), { import: findImports }));

  let hasError = false;
  if (output.errors) {
    for (const err of output.errors) {
      if (err.severity === "error") {
        hasError = true;
        console.error(err.formattedMessage);
      } else {
        console.warn(err.formattedMessage);
      }
    }
  }
  if (hasError) {
    process.exit(1);
  }

  // Write artifacts in a Hardhat-compatible layout: artifacts/contracts/<file>/<Contract>.json
  for (const fileName of Object.keys(output.contracts)) {
    const contractsInFile = output.contracts[fileName];
    for (const contractName of Object.keys(contractsInFile)) {
      const contractData = contractsInFile[contractName];
      const outDir = path.join(ARTIFACTS_DIR, "contracts", fileName);
      fs.mkdirSync(outDir, { recursive: true });
      const artifact = {
        _format: "hh-sol-artifact-1",
        contractName,
        sourceName: "contracts/" + fileName,
        abi: contractData.abi,
        bytecode: "0x" + contractData.evm.bytecode.object,
        deployedBytecode: "0x" + contractData.evm.deployedBytecode.object,
        linkReferences: contractData.evm.bytecode.linkReferences || {},
        deployedLinkReferences: contractData.evm.deployedBytecode.linkReferences || {},
      };
      fs.writeFileSync(
        path.join(outDir, contractName + ".json"),
        JSON.stringify(artifact, null, 2)
      );
      console.log("Compiled:", fileName, "->", contractName);
    }
  }

  // Minimal build-info + debug files so hardhat doesn't choke on missing dbg files
  for (const fileName of Object.keys(output.contracts)) {
    const contractsInFile = output.contracts[fileName];
    for (const contractName of Object.keys(contractsInFile)) {
      const outDir = path.join(ARTIFACTS_DIR, "contracts", fileName);
      const dbgPath = path.join(outDir, contractName + ".dbg.json");
      fs.writeFileSync(
        dbgPath,
        JSON.stringify({ _format: "hh-sol-dbg-1", buildInfo: "../../build-info/manual.json" }, null, 2)
      );
    }
  }

  console.log("\nCompilation successful.");
}

main();
