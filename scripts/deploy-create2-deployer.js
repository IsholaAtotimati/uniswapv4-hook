// scripts/deploy-create2-deployer.js
// Deploys Create2Deployer and prints the address

const hre = require("hardhat");

async function main() {
  const [deployer] = await hre.ethers.getSigners();
  const Factory = await hre.ethers.getContractFactory("Create2Deployer");
  const instance = await Factory.deploy();
  await instance.waitForDeployment();
  const address = await instance.getAddress();
  console.log("Create2Deployer deployed to:", address);
}

main().catch((error) => {
  console.error(error);
  process.exitCode = 1;
});
