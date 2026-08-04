const solc = require("solc");
const fs = require("fs");
const path = require("path");

const CONTRACTS_DIR = path.join(__dirname, "..", "contracts");
const NODE_MODULES = path.join(__dirname, "..", "node_modules");

function findImports(importPath) {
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

const files = fs.readdirSync(CONTRACTS_DIR).filter((f) => f.endsWith(".sol"));
const sources = {};
for (const f of files) {
  sources[f] = { content: fs.readFileSync(path.join(CONTRACTS_DIR, f), "utf8") };
}

const input = {
  language: "Solidity",
  sources,
  settings: {
    optimizer: { enabled: true, runs: 200 },
    outputSelection: {
      "*": {
        "*": ["abi", "evm.bytecode.object", "evm.deployedBytecode.object"],
        "": ["ast"],
      },
    },
  },
};

const output = JSON.parse(solc.compile(JSON.stringify(input), { import: findImports }));
fs.writeFileSync(path.join(__dirname, "..", "standard-json-output.json"), JSON.stringify(output));
console.log("Wrote standard-json-output.json");
