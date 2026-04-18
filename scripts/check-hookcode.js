// scripts/check-hookcode.js
// Checks if there is contract code at the deterministic hook address

const hre = require("hardhat");

async function main() {
  const address = process.argv[2];
  if (!address) {
    console.error("Usage: node scripts/check-hookcode.js <address>");
    process.exit(1);
  }
  const code = await hre.ethers.provider.getCode(address);
  if (!code || code === "0x") {
    console.log("No contract code found at", address);
  } else {
    console.log("Contract code exists at", address, "length:", code.length);
  }
}

main().catch((err) => {
  console.error(err);
  process.exitCode = 1;
});
