// scripts/deploy-idle-liquidity-hook.js
// Deploys IdleLiquidityHookEnterprise to Unichain Sepolia at a deterministic address using CREATE2

const hre = require("hardhat");
const fs = require("fs");
const { ethers } = hre;

async function main() {
  // --- CONFIG ---
  const poolManagerAddress = "0x5CA04816914892f06E958F585583E11442688502";
  const create2DeployerAddress = "0x8AB7E6418c2dEb7840F63ec99A1098B257387DFF"; // <-- UPDATED
  const salt = "0x000000000000000000000000000000000000000000000000000000000000249a";
  const expectedAddress = "0xCDbcf14B62D75b73bA762824815a4966bCAd8008";

  // --- Prepare bytecode with constructor arg ---
  const artifact = require("../artifacts/contracts/hooks/IdleLiquidityHookEnterprise.sol/IdleLiquidityHookEnterprise.json");
  const iface = new ethers.Interface(artifact.abi);
  const constructorArg = ethers.AbiCoder.defaultAbiCoder().encode(["address"], [poolManagerAddress]);
  const bytecode = artifact.bytecode + constructorArg.slice(2);

  // --- Connect to Create2Deployer ---
  const [deployer] = await ethers.getSigners();
  const Create2Deployer = await ethers.getContractFactory("Create2Deployer");
  const create2Deployer = Create2Deployer.attach(create2DeployerAddress);

  // --- Deploy via CREATE2 ---
  console.log("Deploying IdleLiquidityHookEnterprise via CREATE2...");
  const tx = await create2Deployer.deploy(bytecode, salt, { gasLimit: 6000000 });
  console.log("Transaction hash:", tx.hash);
  const receipt = await tx.wait();
  console.log("Transaction receipt:", receipt);
  console.log("Deployed! Should be at:", expectedAddress);
}

main().catch((error) => {
  console.error(error);
  process.exitCode = 1;
});
