const { ethers } = require("hardhat");

async function main() {
  const [deployer] = await ethers.getSigners();
  console.log("Deploying contracts with:", deployer.address);

  // ===============================
  // 1️⃣ Deploy ERC20 test tokens
  // ===============================
  const ERC20 = await ethers.getContractFactory("ERC20PresetMinterPauser");

  const tokenA = await ERC20.deploy("TokenA", "TKA");
  await tokenA.waitForDeployment();

  const tokenB = await ERC20.deploy("TokenB", "TKB");
  await tokenB.waitForDeployment();

  console.log("TokenA:", tokenA.target);
  console.log("TokenB:", tokenB.target);

  // ===============================
  // 2️⃣ Deploy PoolManager
  // ===============================
  const PoolManager = await ethers.getContractFactory("PoolManager");

  const poolManager = await PoolManager.deploy(deployer.address);
  await poolManager.waitForDeployment();

  console.log("PoolManager:", poolManager.target);

  // ===============================
  // 3️⃣ Deploy/Create Create2Deployer
  // ===============================
  let create2Deployer;

  try {
    create2Deployer = await ethers.getContract("Create2Deployer");
  } catch {
    const Factory = await ethers.getContractFactory("Create2Deployer");
    create2Deployer = await Factory.deploy();
    await create2Deployer.waitForDeployment();
  }

  console.log("Create2Deployer:", create2Deployer.target);

  // ===============================
  // 4️⃣ COMMON BYTECODE
  // ===============================
  const IdleLiquidityHook = await ethers.getContractFactory("IdleLiquidityHook");

  const encodedArgs = ethers.AbiCoder.defaultAbiCoder().encode(
    ["address"],
    [poolManager.target]
  );

  const bytecode = IdleLiquidityHook.bytecode + encodedArgs.slice(2);

  // ===============================
  // 5️⃣ Deploy Hook
  // ===============================
  const hookSalt = ethers.keccak256(
    ethers.toUtf8Bytes(`HOOK_${Date.now()}`)
  );

  let hookAddress;

  try {
    hookAddress = await create2Deployer.deploy.staticCall(bytecode, hookSalt);
    console.log("Predicted Hook:", hookAddress);
  } catch (err) {
    console.error("❌ Hook constructor reverting");
    throw err;
  }

  await (await create2Deployer.deploy(bytecode, hookSalt)).wait();

  console.log("✅ Hook deployed at:", hookAddress);

  // ===============================
  // 6️⃣ Deploy Enterprise Hook
  // ===============================
  const enterpriseSalt =
    "0x00000000000000000000000000000000000000000000000000000000000031ae";

  let enterpriseAddress;

  try {
    enterpriseAddress = await create2Deployer.deploy.staticCall(
      bytecode,
      enterpriseSalt
    );
    console.log("Predicted Enterprise:", enterpriseAddress);
  } catch (err) {
    console.error("❌ Enterprise constructor reverting");
    throw err;
  }

  await (await create2Deployer.deploy(bytecode, enterpriseSalt)).wait();

  console.log("✅ Enterprise deployed at:", enterpriseAddress);

  // ===============================
  // ✅ SUMMARY
  // ===============================
  console.log("\n======== SUMMARY ========");
  console.log("TokenA:", tokenA.target);
  console.log("TokenB:", tokenB.target);
  console.log("PoolManager:", poolManager.target);
  console.log("Hook:", hookAddress);
  console.log("Enterprise:", enterpriseAddress);
  console.log("=========================\n");
}

main().catch((error) => {
  console.error("❌ Deployment failed:", error);
  process.exitCode = 1;
});