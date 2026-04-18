// scripts/deploy-idle-liquidity-hook-direct.js
// Deploys IdleLiquidityHookEnterprise directly (no CREATE2) for debugging constructor revert reasons

const hre = require("hardhat");

async function main() {
  const poolManagerAddress = "0x5CA04816914892f06E958F585583E11442688502";
  const [deployer] = await hre.ethers.getSigners();
  console.log("Deployer:", deployer.address);
  const Hook = await hre.ethers.getContractFactory("IdleLiquidityHookEnterprise");
  try {
    const hook = await Hook.deploy(poolManagerAddress, { gasLimit: 6000000 });
    await hook.waitForDeployment();
    console.log("Deployed IdleLiquidityHookEnterprise at:", hook.target);
  } catch (err) {
    console.error("Deployment failed:", err);
  }
}

main().catch((error) => {
  console.error(error);
  process.exitCode = 1;
});
