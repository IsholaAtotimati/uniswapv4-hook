// SPDX-License-Identifier: MIT
// This script brute-forces a CREATE2 salt to deploy a Uniswap v4 hook contract to an address with the required permission bits set.
// Usage: node bruteForceHookAddress.js <deployerAddress> <bytecode> <requiredBitsHex> <networkRPC>
// Example: node bruteForceHookAddress.js 0xYourDeployer ... 0x40 https://rpc-url

const { ethers } = require("ethers");

// Parse args

const fs = require("fs");
const [,, deployer, bytecodeArg, requiredBitsHex, rpc] = process.argv;
if (!deployer || !bytecodeArg || !requiredBitsHex || !rpc) {
  console.error("Usage: node bruteForceHookAddress.js <deployerAddress> <bytecode> <requiredBitsHex> <networkRPC>");
  process.exit(1);
}

// If bytecodeArg is a file, read its contents; otherwise, treat as hex string
let bytecode;
if (fs.existsSync(bytecodeArg)) {
  bytecode = fs.readFileSync(bytecodeArg, "utf8").trim();
  if (bytecode.startsWith('0x')) {
    // already hex
  } else {
    bytecode = '0x' + bytecode;
  }
} else {
  bytecode = bytecodeArg;
}

const requiredBits = BigInt(requiredBitsHex);
const provider = new ethers.JsonRpcProvider(rpc);

async function findSalt(){
  for (let i = 0n; i < 2n ** 32n; i++) {
    const salt = ethers.zeroPadValue(ethers.toBeHex(i), 32);
    const address = ethers.getCreate2Address(deployer, salt, ethers.keccak256(bytecode));
    if ((BigInt(address) & 0x3FFFn) === requiredBits) {
      return { salt, address };
    }
    if (i % 100000n === 0n) process.stdout.write(`Checked ${i} salts...\r`);
  }
  throw new Error("No valid salt found in range");
}

(async () => {
  const { salt, address } = await findSalt();
  console.log("Found valid salt:", salt);
  console.log("Deploy to address:", address);
})();
