// scripts/redeploy-poolmanager.js
// Redeploys PoolManager and prints the new address

const hre = require("hardhat");

async function main() {
  const [deployer] = await hre.ethers.getSigners();
  console.log("Deploying PoolManager with account:", deployer.address);

  const PoolManager = await hre.ethers.getContractFactory("PoolManager");
  const poolManager = await PoolManager.deploy(deployer.address);
  await poolManager.waitForDeployment();

  const address = await poolManager.getAddress();
  console.log("PoolManager deployed to:", address);
}

main().catch((error) => {
  console.error(error);
  process.exitCode = 1;
});
