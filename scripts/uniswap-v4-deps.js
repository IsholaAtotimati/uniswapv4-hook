// scripts/copy-uniswap-v4-deps-targeted.js
const fs = require("fs");
const path = require("path");

// ⚠️ Update this to the path where you cloned Uniswap v4 core
const UNISWAP_V4_CORE = path.resolve(__dirname, "../uniswap-v4-core");

// Local folder where dependencies will go
const DEST_DIR = path.resolve(__dirname, "../contracts/uniswap-v4");

// List only the folders/files your hook needs
const REQUIRED_PATHS = [
  "src/interfaces",
  "src/libraries",
  "src/types",
  "src/PoolManager.sol",
  "src/PoolKey.sol",
  "src/PoolId.sol",
  "src/IPoolManager.sol",
  "src/IRebalanceManager.sol",
];

// Recursive copy helper
function copyFolderRecursive(source, destination) {
  if (!fs.existsSync(source)) return;

  if (!fs.existsSync(destination)) fs.mkdirSync(destination, { recursive: true });

  const items = fs.readdirSync(source, { withFileTypes: true });

  for (const item of items) {
    const srcPath = path.join(source, item.name);
    const destPath = path.join(destination, item.name);

    if (item.isDirectory()) {
      copyFolderRecursive(srcPath, destPath);
    } else if (item.isFile() && item.name.endsWith(".sol")) {
      fs.copyFileSync(srcPath, destPath);
      console.log(`Copied: ${srcPath} -> ${destPath}`);
    }
  }
}

// Loop through required paths and copy them
for (const reqPath of REQUIRED_PATHS) {
  const src = path.join(UNISWAP_V4_CORE, reqPath);
  const dest = path.join(DEST_DIR, reqPath);
  copyFolderRecursive(src, dest);
}

console.log("✅ Finished copying targeted Solidity dependencies!");