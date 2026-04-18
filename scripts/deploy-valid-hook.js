// Deploys IdleLiquidityHookEnterprise to a valid CREATE2 address
// that satisfies Uniswap v4 hook permission bits

const { ethers } = require("hardhat");
const { keccak256, toBeHex, zeroPadValue } = ethers;

const AFTER_SWAP_FLAG = 1 << 7; // 0x80
const ALL_HOOK_MASK = 0xFFF;

async function main() {
  const poolManagerAddress = process.env.POOL_MANAGER_ADDRESS;
  if (!poolManagerAddress) {
    throw new Error("❌ Set POOL_MANAGER_ADDRESS in .env");
  }

  // -----------------------------
  // 1. Deploy CREATE2 Deployer
  // -----------------------------
  const Create2Deployer = await ethers.getContractFactory("Create2Deployer");
  const create2 = await Create2Deployer.deploy();
  await create2.waitForDeployment();

  const deployerAddress = create2.target;
  console.log("Create2Deployer:", deployerAddress);

  // -----------------------------
  // 2. Prepare Hook Bytecode
  // -----------------------------
  const Hook = await ethers.getContractFactory("IdleLiquidityHookEnterprise");
  const bytecode = Hook.bytecode;

  // -----------------------------
  // 3. Find valid salt + address
  // -----------------------------
  let found = null;

  for (let i = 0; i < 100000; i++) {
    const salt = zeroPadValue(toBeHex(i), 32);

    const initCode = ethers.AbiCoder.defaultAbiCoder().encode(
      ["address"],
      [poolManagerAddress]
    );

    const fullBytecode = bytecode + initCode.slice(2);

    const predictedAddress = ethers.getCreate2Address(
      deployerAddress, // ✅ FIXED (critical)
      salt,
      keccak256(fullBytecode)
    );

    if (
      (BigInt(predictedAddress) & BigInt(ALL_HOOK_MASK)) ===
      BigInt(AFTER_SWAP_FLAG)
    ) {
      found = { salt, fullBytecode, predictedAddress };
      console.log("✅ Found valid salt:", i);
      break;
    }
  }

  if (!found) {
    throw new Error("❌ No valid CREATE2 address found");
  }

  const { salt, fullBytecode, predictedAddress } = found;

  console.log("Predicted Hook Address:", predictedAddress);

  // -----------------------------
  // 4. Deploy Hook via CREATE2
  // -----------------------------
  const tx = await create2.deploy(fullBytecode, salt, {
  gasLimit: 15_000_000,
  maxFeePerGas: ethers.parseUnits("20", "gwei"),
  maxPriorityFeePerGas: ethers.parseUnits("2", "gwei"),
});
  await tx.wait();

  console.log("🚀 Hook deployed at:", predictedAddress);

  // -----------------------------
  // 5. Verify deployment
  // -----------------------------
  const code = await ethers.provider.getCode(predictedAddress);
  if (code === "0x") {
    throw new Error("❌ Deployment failed (no code at address)");
  }

  console.log("✅ Deployment verified (code exists)");
}

main().catch((err) => {
  console.error("❌ ERROR:", err);
  process.exit(1);
});