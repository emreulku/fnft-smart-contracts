const fs = require("fs");
const path = require("path");

const ROOT = path.join(__dirname, "..");
const CONTRACTS_DIR = path.join(ROOT, "contracts");
const NODE_MODULES = path.join(ROOT, "node_modules");

const sources = {}; // key: canonical path (posix, relative to project root or node_modules) -> {content}
const visited = new Set();

function keyToFsPath(key) {
  if (key.startsWith("@openzeppelin/")) {
    return path.join(NODE_MODULES, key);
  }
  return path.join(CONTRACTS_DIR, key);
}

function resolveImport(currentKey, importPath) {
  if (importPath.startsWith(".")) {
    const currentDir = path.posix.dirname(currentKey);
    return path.posix.normalize(path.posix.join(currentDir, importPath));
  }
  return importPath;
}

function processFile(key) {
  if (visited.has(key)) return;
  visited.add(key);
  const fsPath = keyToFsPath(key);
  const content = fs.readFileSync(fsPath, "utf8");
  sources[key] = { content };

  // Support both `import "path";` and named imports such as
  // `import {Initializable} from "path";`, which OpenZeppelin uses.
  const importRegex = /import\s+(?:[^;]*?\s+from\s+)?(?:"([^"]+)"|'([^']+)')\s*;/g;
  let m;
  while ((m = importRegex.exec(content)) !== null) {
    const imp = m[1] || m[2];
    const nextKey = resolveImport(key, imp);
    processFile(nextKey);
  }
}

const ownFiles = fs.readdirSync(CONTRACTS_DIR).filter((f) => f.endsWith(".sol"));
for (const f of ownFiles) {
  processFile(f);
}

const input = {
  language: "Solidity",
  sources,
  settings: {
    optimizer: { enabled: true, runs: 200 },
    outputSelection: {
      "*": {
        "*": [
          "abi",
          "devdoc",
          "userdoc",
          "evm.bytecode.object",
          "evm.bytecode.sourceMap",
          "evm.deployedBytecode.object",
          "evm.deployedBytecode.sourceMap",
          "evm.methodIdentifiers"
        ],
        "": ["ast"],
      },
    },
  },
};

fs.writeFileSync(path.join(ROOT, "standard-json-input.json"), JSON.stringify(input, null, 2));
console.log("Wrote standard-json-input.json with", Object.keys(sources).length, "source files:");
console.log(Object.keys(sources).join("\n"));
