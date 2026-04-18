// scripts/export-idle-liquidity-hook-bytecode-with-args.js
// Exports IdleLiquidityHookEnterprise bytecode with constructor args encoded

const fs = require("fs");
const { ethers } = require("ethers");
const artifact = require("../artifacts/contracts/hooks/IdleLiquidityHookEnterprise.sol/IdleLiquidityHook.json");

// PoolManager address for constructor
const poolManagerAddress = "0x5CA04816914892f06E958F585583E11442688502";
const encodedArgs = ethers.AbiCoder.defaultAbiCoder().encode(["address"], [poolManagerAddress]);
const bytecodeWithArgs = artifact.bytecode + encodedArgs.slice(2);

fs.writeFileSync("scripts/IdleLiquidityHook.bytecode", bytecodeWithArgs);
console.log("IdleLiquidityHook.bytecode (with constructor args) updated successfully.");
