        event CallbackLog(string message);
    event Settled();
// SPDX-License-Identifier: MIT
pragma solidity ^0.8.0;

import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {IUnlockCallback} from "@uniswap/v4-core/src/interfaces/callback/IUnlockCallback.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {ModifyLiquidityParams, SwapParams} from "@uniswap/v4-core/src/types/PoolOperation.sol";

contract TestUnlocker is IUnlockCallback {
    IPoolManager public immutable poolManager;
    address public owner;

    constructor(address _poolManager) {
        poolManager = IPoolManager(_poolManager);
        owner = msg.sender;
    }


    // Data encoding: abi.encode(poolKey, modifyParams, doSwap, swapParams)
    function unlockCallback(bytes calldata data) external override returns (bytes memory) {
        (
            PoolKey memory poolKey,
            ModifyLiquidityParams memory modifyParams,
            bool doSwap,
            SwapParams memory swapParams
        ) = abi.decode(data, (PoolKey, ModifyLiquidityParams, bool, SwapParams));

        emit CallbackLog("Before modifyLiquidity");
        // Add liquidity
        poolManager.modifyLiquidity(
            poolKey,
            modifyParams,
            ""
        );

        emit CallbackLog("After modifyLiquidity");

        // Optionally perform a swap
        if (doSwap) {
            emit CallbackLog("Before swap");
            poolManager.swap(
                poolKey,
                swapParams,
                ""
            );
            emit CallbackLog("After swap");
        }

        // Settle all currency deltas after operations
        emit CallbackLog("Before settle");
        poolManager.settle();
        emit CallbackLog("After settle");
        emit Settled();

        return "";
    }

    // Helper to call unlock from this contract
    function callUnlock(bytes calldata data) external {
        require(msg.sender == owner, "Only owner");
        poolManager.unlock(data);
    }
}
