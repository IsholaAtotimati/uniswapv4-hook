// scripts/get-valid-hook-address.js
// Utility to deploy PoolManager, then deploy IdleLiquidityHookEnterprise at a valid address, and print both addresses for test use

const { ethers } = require("hardhat");
const { keccak256, toBeHex, zeroPadValue } = ethers;

const AFTER_SWAP_FLAG = 1 << 7; // 0x80 (user requested)
const ALL_HOOK_MASK = 0xFFF;

function getSaltAndInitCode(bytecode, constructorTypes, constructorArgs, permissionMask, permissionFlag) {
  for (let saltI = 0; saltI < 100000; saltI++) {
    const salt = zeroPadValue(toBeHex(saltI), 32);
    const initCode = ethers.AbiCoder.defaultAbiCoder().encode(constructorTypes, constructorArgs);
    const fullBytecode = bytecode + initCode.slice(2);
    const address = ethers.getCreate2Address(
      ethers.ZeroAddress,
      salt,
      keccak256(fullBytecode)
    );
    if ((BigInt(address) & BigInt(permissionMask)) === BigInt(permissionFlag)) {
      return { salt, fullBytecode, address };
    }
  }
  throw new Error("No valid address found in 100000 attempts");
}

async function main() {
  const [deployer] = await ethers.getSigners();
  // Deploy PoolManager
  const PoolManager = await ethers.getContractFactory("PoolManager");
  const poolManager = await PoolManager.deploy(deployer.address);
  await poolManager.waitForDeployment();
  console.log("PoolManager:", poolManager.target);

  // Deploy Create2Deployer
  const Create2Deployer = await ethers.getContractFactory("Create2Deployer");
  const create2 = await Create2Deployer.deploy();
  await create2.waitForDeployment();

  // Find valid hook address
  const Hook = await ethers.getContractFactory("IdleLiquidityHookEnterprise");
  const bytecode = Hook.bytecode;
  const { salt, fullBytecode, address } = getSaltAndInitCode(
    bytecode,
    ["address"],
    [poolManager.target],
    ALL_HOOK_MASK,
    AFTER_SWAP_FLAG
  );
  // Deploy hook
  const tx = await create2.deploy(fullBytecode, salt);
  await tx.wait();
  console.log("ValidHook:", address);
}

main().catch((e) => {
  console.error(e);
  process.exit(1);
});
