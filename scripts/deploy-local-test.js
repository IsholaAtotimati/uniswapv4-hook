const { ethers } = require("hardhat");

async function main() {
  // 1. Deploy two ERC20 tokens
  const ERC20 = await ethers.getContractFactory("ERC20PresetMinterPauser");
  const tokenA = await ERC20.deploy("TestUSDC", "tUSDC");
  await tokenA.waitForDeployment();
  const tokenB = await ERC20.deploy("TestWETH", "tWETH");
  await tokenB.waitForDeployment();

  console.log("TokenA (tUSDC):", tokenA.target);
  console.log("TokenB (tWETH):", tokenB.target);

  // 2. Deploy PoolManager (pass deployer address as initialOwner)
  const [owner] = await ethers.getSigners();
  const PoolManager = await ethers.getContractFactory("PoolManager");
  const poolManager = await PoolManager.deploy(owner.address);
  await poolManager.waitForDeployment();
  console.log("PoolManager:", poolManager.target);

  // 3. Deploy your hook (if needed)
  // const Hook = await ethers.getContractFactory("IdleLiquidityHookEnterprise");
  // const hook = await Hook.deploy(poolManager.target);
  // await hook.waitForDeployment();
  // console.log("Hook:", hook.target);

  // 4. Mint tokens to your test account
  await tokenA.mint(owner.address, ethers.parseEther("1000000"));
  await tokenB.mint(owner.address, ethers.parseEther("1000000"));
  console.log("Minted tokens to:", owner.address);

  // 5. Approve PoolManager to spend tokens
  await tokenA.approve(poolManager.target, ethers.MaxUint256);
  await tokenB.approve(poolManager.target, ethers.MaxUint256);
  console.log("Approved PoolManager for tokens");

  // 6. Output addresses for test config
  console.log("\n--- Use these addresses in your test files ---");
  console.log("POOL_MANAGER_ADDRESS=", poolManager.target);
  console.log("TOKEN_A=", tokenA.target);
  console.log("TOKEN_B=", tokenB.target);
}

main().catch((error) => {
  console.error(error);
  process.exit(1);
});
