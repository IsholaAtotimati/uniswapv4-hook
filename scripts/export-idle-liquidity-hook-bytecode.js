// scripts/export-idle-liquidity-hook-bytecode.js
// Run this script with: node scripts/export-idle-liquidity-hook-bytecode.js

const fs = require("fs");
const artifact = require("../artifacts/contracts/hooks/IdleLiquidityHookEnterprise.sol/IdleLiquidityHook.json");
fs.writeFileSync("scripts/IdleLiquidityHook.bytecode", artifact.bytecode);
console.log("IdleLiquidityHook.bytecode updated successfully.");
