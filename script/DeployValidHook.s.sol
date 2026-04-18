// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "forge-std/Script.sol";
import "../src/hooks/IdleLiquidityHookEnterprise.sol";
import "../src/helpers/Create2Deployer.sol";

contract DeployValidHook is Script {
    function run() external {
        address poolManager = vm.envAddress("POOL_MANAGER_ADDRESS");
        address deployer = vm.envAddress("CREATE2_DEPLOYER_ADDRESS"); // Use on-chain deployer

        bytes memory bytecode = type(IdleLiquidityHookEnterprise).creationCode;
        bytes memory initCode = abi.encode(poolManager);
        bytes memory fullBytecode = abi.encodePacked(bytecode, initCode);

        uint256 salt;
        address predicted;
        uint256 mask = 0xFFF;
        uint256 required = 1 << 7; // AFTER_SWAP_FLAG

        for (uint256 i = 0; i < 100_000; i++) {
            bytes32 s = bytes32(i);
            predicted = computeCreate2Address(deployer, s, keccak256(fullBytecode));
            if (uint256(uint160(predicted)) & mask == required) {
                salt = i;
                break;
            }
        }

        console2.log("Deploying to valid hook address:", predicted);
        vm.broadcast();
        Create2Deployer(deployer).deploy(fullBytecode, bytes32(salt));
        console2.log("Deployed IdleLiquidityHookEnterprise at:", predicted);
    }

    function computeCreate2Address(address deployer, bytes32 salt, bytes32 codeHash) internal pure returns (address) {
        return address(uint160(uint256(keccak256(abi.encodePacked(bytes1(0xff), deployer, salt, codeHash)))));
    }
}
