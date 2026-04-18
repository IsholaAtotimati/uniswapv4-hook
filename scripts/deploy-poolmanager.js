// scripts/deploy-poolmanager.js
// Deploys PoolManager and prints its address
const { ethers } = require("hardhat");

async function main() {
  const [deployer] = await ethers.getSigners();
  const PoolManager = await ethers.getContractFactory("PoolManager");
  const poolManager = await PoolManager.deploy(deployer.address);
  await poolManager.waitForDeployment();
  console.log("PoolManager:", poolManager.target);
}

main().catch((e) => {
  console.error(e);
  process.exit(1);
});
