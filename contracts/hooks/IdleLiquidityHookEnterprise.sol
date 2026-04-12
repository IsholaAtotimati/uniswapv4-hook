
// ...existing code...
// SPDX-License-Identifier: MIT
pragma solidity ^0.8.0;
import {BaseHook} from "../periphery/base/hooks/BaseHook.sol";
import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {PoolId} from "@uniswap/v4-core/src/types/PoolId.sol";
import {Hooks} from "@uniswap/v4-core/src/libraries/Hooks.sol";
import {StateLibrary} from "@uniswap/v4-core/src/libraries/StateLibrary.sol";
import "@openzeppelin/contracts/token/ERC20/presets/ERC20PresetMinterPauser.sol";
// Aave
import {IPool} from "@aave/core-v3/contracts/interfaces/IPool.sol";

// OpenZeppelin
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {IERC4626} from "@openzeppelin/contracts/interfaces/IERC4626.sol";
import {ReentrancyGuard} from "@openzeppelin/contracts/security/ReentrancyGuard.sol";
import {Ownable} from "@openzeppelin/contracts/access/Ownable.sol";

// Chainlink
import "@chainlink/contracts/src/v0.8/automation/interfaces/AutomationCompatibleInterface.sol";

// Types
import {SwapParams} from "@uniswap/v4-core/src/types/PoolOperation.sol";
import {BalanceDelta} from "@uniswap/v4-core/src/types/BalanceDelta.sol";

import {IdleLiquidityStorage} from "../storage/IdleLiquidityStorage.sol";
import {AaveConfig} from "../config/AaveConfig.sol";
import {AssetConfig, Strategy} from "../types/IdleLiquidityTypes.sol";

import {RebalanceManager} from "../managers/RebalanceManager.sol";
import {YieldManager} from "../managers/YieldManager.sol";

contract IdleLiquidityHookEnterprise is 
    BaseHook,
    IdleLiquidityStorage,
    ReentrancyGuard,
    Ownable,
    AutomationCompatibleInterface
{
    // =========================
    // EVENTS
    // =========================
    event RebalanceAttempt(PoolId indexed pid, address indexed lp);
    event EmergencyPauseSet(bool paused);
    event ConstructorDebug(address inputPoolManager, address actualPoolManager);
 
    // =========================
    // STATE
    // =========================
    PoolId[] public allPools;
    mapping(PoolId => bool) public poolExists;
    mapping(address => uint256) public failureCount;
 
    // =========================
    // CONSTRUCTOR
    // =========================
    constructor(address _pm) BaseHook(IPoolManager(_pm)) {
        emit ConstructorDebug(_pm, address(poolManager));
        // if (_pm == address(0)) {
        //     revert("INVALID_PM");
        // }
        // if (block.chainid != 11155111 && block.chainid != 80002 && block.chainid != 167009) {
        //     revert("UNEXPECTED_CHAINID");
        // }
        // if (address(poolManager) != _pm) {
        //     revert("POOLMANAGER_MISMATCH");
        // }
    }

    // =========================
    // TEST HELPERS (SAFE)
    // =========================
    // --- TEST-ONLY HELPERS REMOVED FOR PRODUCTION ---

    // =========================
    // HOOK PERMISSIONS
    // =========================
    function getHookPermissions() public pure override returns (Hooks.Permissions memory) {
        return Hooks.Permissions({
            afterSwap: true,
            beforeSwap: false,
            beforeInitialize: false,
            afterInitialize: false,
            beforeAddLiquidity: false,
            afterAddLiquidity: false,
            beforeRemoveLiquidity: false,
            afterRemoveLiquidity: false,
            beforeDonate: false,
            afterDonate: false,
            beforeSwapReturnDelta: false,
            afterSwapReturnDelta: false,
            afterAddLiquidityReturnDelta: false,
            afterRemoveLiquidityReturnDelta: false
        });
    }

    // =========================
    // HOOK LOGIC
    // =========================
    function _afterSwap(
        address,
        PoolKey calldata key,
        SwapParams calldata,
        BalanceDelta,
        bytes calldata
    ) internal override returns (bytes4, int128) {
        PoolId pid = key.toId();

        needUpdate[pid] = true;

        // ✅ auto-register pool
        if (!poolExists[pid]) {
            allPools.push(pid);
            poolExists[pid] = true;
        }

        return (this.afterSwap.selector, 0);
    }

    // =========================
    // INTERNAL HELPERS
    // =========================
    function _getCurrentTick(PoolId pid) internal view returns (int24) {
        (, int24 tick,,) = StateLibrary.getSlot0(poolManager, pid);
        return tick;
    }

    // =========================
    // REBALANCE (CORE)
    // =========================
    function rebalance(
        PoolId pid,
        uint256 start,
        uint256 maxBatch
    ) public nonReentrant {
        require(!emergencyPaused, "PAUSED");
        require(needUpdate[pid], "NO_UPDATE");
        require(maxBatch > 0 && maxBatch <= 50, "INVALID_BATCH");

        require(
            msg.sender == owner() || msg.sender == address(this),
            "NOT_AUTHORIZED"
        );

        address[] storage lps = trackedLPs[pid];

        uint256 len = lps.length;
        uint256 end = start + maxBatch > len ? len : start + maxBatch;

        int24 tick = _getCurrentTick(pid);

        for (uint256 i = start; i < end; i++) {
            emit RebalanceAttempt(pid, lps[i]);
            RebalanceManager.rebalanceSingleLP(
                poolConfig,
                positions,
                totalATokenPrincipal,
                totalVaultShares,
                priceFeed,
                lastGoodPrice,
                pid,
                lps[i],
                tick,
                address(this)
            );
        }

        if (end == len) {
            needUpdate[pid] = false;
        }
    }

    // =========================
    // KEEPER AUTOMATION
    // =========================
    function checkUpkeep(
        bytes calldata
    )
        external
        view
        override
        returns (bool upkeepNeeded, bytes memory performData)
    {
        uint256 limit = allPools.length > 20 ? 20 : allPools.length;

        for (uint256 i = 0; i < limit; i++) {
            PoolId pid = allPools[i];

            if (needUpdate[pid]) {
                return (true, abi.encode(pid, uint256(0)));
            }
        }

        return (false, bytes(""));
    }

    function performUpkeep(bytes calldata performData) external override {
        (PoolId pid, uint256 start) = abi.decode(performData, (PoolId, uint256));

        require(needUpdate[pid], "NO_UPDATE");

        rebalance(pid, start, 10);
    }

    // =========================
    // ADMIN CONFIG
    // =========================
    function setDefaultAaveConfig(PoolId pid, uint8 side) external onlyOwner {
        poolConfig[pid].assets[side].aavePool = IPool(AaveConfig.POOL);
    }

    function setPoolConfigAave(
        PoolId pid,
        uint8 side,
        address asset,
        address pool,
        address aToken,
        uint256 lpShareBP,
        uint256 protocolShareBP
    ) external onlyOwner {
        require(asset != address(0), "ZERO_ASSET");
        require(pool != address(0), "ZERO_POOL");
        require(aToken != address(0), "ZERO_ATOKEN");

        poolConfig[pid].assets[side] = AssetConfig({
            vault: IERC4626(address(0)),
            aavePool: IPool(pool),
            aToken: IERC20(aToken),
            asset: asset,
            strategy: Strategy.AAVE
        });

        poolConfig[pid].lpShareBP = lpShareBP;
        poolConfig[pid].protocolShareBP = protocolShareBP;

        if (!poolExists[pid]) {
            allPools.push(pid);
            poolExists[pid] = true;
        }
    }

    // =========================
    // EMERGENCY CONTROL
    // =========================
    function setEmergencyPause(bool _paused) external onlyOwner {
        emergencyPaused = _paused;
        emit EmergencyPauseSet(_paused);
    }

    // =========================
    // YIELD
    // =========================
    function accrueYield(PoolId pid, address lp) external nonReentrant {
        uint256 y0 = YieldManager.accrue(
            globalYieldIndex,
            positions[pid][lp],
            pid,
            0
        );

        uint256 y1 = YieldManager.accrue(
            globalYieldIndex,
            positions[pid][lp],
            pid,
            1
        );

        positions[pid][lp].accumulatedYield0 += y0;
        positions[pid][lp].accumulatedYield1 += y1;
    }
}