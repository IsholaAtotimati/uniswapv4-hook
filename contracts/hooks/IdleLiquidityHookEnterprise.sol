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
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
using SafeERC20 for IERC20;

// Chainlink
import "@chainlink/contracts/src/v0.8/automation/interfaces/AutomationCompatibleInterface.sol";

// Types
import {SwapParams} from "@uniswap/v4-core/src/types/PoolOperation.sol";
import {BalanceDelta} from "@uniswap/v4-core/src/types/BalanceDelta.sol";

import {IdleLiquidityStorage} from "../storage/IdleLiquidityStorage.sol";
import {AaveConfig} from "../config/AaveConfig.sol";
import {Position, PoolConfig, Status, Strategy, AssetConfig} from "../types/IdleLiquidityTypes.sol";
import {IdleLiquidityHelpers} from "../helpers/IdleLiquidityHelpers.sol";
import {OracleManager} from "../managers/OracleManager.sol";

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
    uint256 public constant REBALANCE_COOLDOWN_BLOCKS = 20;
 
    // =========================
    // CONSTRUCTOR
    // =========================
    constructor(address _pm) BaseHook(IPoolManager(_pm)) {
        emit ConstructorDebug(_pm, address(poolManager));
    }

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
    ) public nonReentrant cooldownPassed(pid) {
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
            _rebalanceSingleLP(
                pid,
                lps[i],
                tick
            );
        }
        if (end == len) {
            needUpdate[pid] = false;
        }
        lastRebalanceBlock[pid] = block.number;
    }

    function _rebalanceSingleLP(
        PoolId pid,
        address lp,
        int24 tick
    ) internal {
        Position storage pos = positions[pid][lp];
        PoolConfig storage config = poolConfig[pid];
        bool outOfRange = IdleLiquidityHelpers.isOutOfRange(
            tick,
            pos.lowerTick,
            pos.upperTick
        );
        if (outOfRange && pos.status == Status.ACTIVE) {
            _moveToIdle(pid, pos, config);
            pos.status = Status.IDLE;
        } else if (!outOfRange && pos.status == Status.IDLE) {
            _moveToActive(pid, pos, config);
            pos.status = Status.ACTIVE;
        }
    }

    function _moveToIdle(
        PoolId pid,
        Position storage pos,
        PoolConfig storage config
    ) internal {
        for (uint256 side = 0; side < 2; ) {
            _moveToIdleSide(pid, pos, config, side);
            unchecked { ++side; }
        }
    }

    function _moveToIdleSide(
        PoolId pid,
        Position storage pos,
        PoolConfig storage config,
        uint256 side
    ) internal {
        AssetConfig storage ac = config.assets[side];
        if (ac.strategy == Strategy.NONE) {
            return;
        }
        require(ac.asset != address(0), "ASSET_NOT_SET");
        uint256 amount = side == 0 ? pos.liquidity0 : pos.liquidity1;
        if (amount < 1e6) {
            return;
        }
        _oracleAndMove(pid, pos, ac, side, amount);
    }

    function _oracleAndMove(
        PoolId pid,
        Position storage pos,
        AssetConfig storage ac,
        uint256 side,
        uint256 amount
    ) internal {
        int256 price = OracleManager.getSafePrice(priceFeed, ac.asset);
        OracleManager.checkDeviation(price, lastGoodPrice[ac.asset]);
        lastGoodPrice[ac.asset] = price;
        if (ac.strategy == Strategy.AAVE) {
            _moveToAave(pid, pos, ac, side, amount);
        } else if (ac.strategy == Strategy.ERC4626) {
            _moveToERC4626(pid, pos, ac, side, amount);
        }
    }

    function _moveToAave(
        PoolId pid,
        Position storage pos,
        AssetConfig storage ac,
        uint256 side,
        uint256 amount
    ) internal {
        _aaveApproveAndSupply(ac, amount);
        _aaveUpdateBalances(pid, pos, ac, side, amount);
    }

    function _aaveApproveAndSupply(
        AssetConfig storage ac,
        uint256 amount
    ) internal {
        IERC20 token = IERC20(ac.asset);
        require(address(ac.aavePool) != address(0), "AAVE_NOT_SET");
        require(address(ac.aToken) != address(0), "ATOKEN_NOT_SET");
        token.safeApprove(address(ac.aavePool), 0);
        token.safeApprove(address(ac.aavePool), amount);
        uint256 beforeBal = ac.aToken.balanceOf(address(this));
        ac.aavePool.supply(ac.asset, amount, address(this), 0);
        uint256 afterBal = ac.aToken.balanceOf(address(this));
        require(afterBal > beforeBal, "AAVE_DEPOSIT_FAILED");
    }

    function _aaveUpdateBalances(
        PoolId pid,
        Position storage pos,
        AssetConfig storage ac,
        uint256 side,
        uint256 amount
    ) internal {
        totalATokenPrincipal[pid][side] += amount;
        if (side == 0) {
            pos.aTokenPrincipal0 += amount;
            pos.liquidity0 = 0;
        } else {
            pos.aTokenPrincipal1 += amount;
            pos.liquidity1 = 0;
        }
    }

    function _moveToERC4626(
        PoolId pid,
        Position storage pos,
        AssetConfig storage ac,
        uint256 side,
        uint256 amount
    ) internal {
        _erc4626ApproveAndDeposit(ac, amount);
        _erc4626UpdateBalances(pid, pos, ac, side, amount);
    }

    function _erc4626ApproveAndDeposit(
        AssetConfig storage ac,
        uint256 amount
    ) internal {
        IERC20 token = IERC20(ac.asset);
        require(address(ac.vault) != address(0), "VAULT_NOT_SET");
        token.safeApprove(address(ac.vault), 0);
        token.safeApprove(address(ac.vault), amount);
        uint256 beforeBal = ac.vault.balanceOf(address(this));
        ac.vault.deposit(amount, address(this));
        uint256 afterBal = ac.vault.balanceOf(address(this));
        require(afterBal > beforeBal, "VAULT_DEPOSIT_FAILED");
    }

    function _erc4626UpdateBalances(
        PoolId pid,
        Position storage pos,
        AssetConfig storage ac,
        uint256 side,
        uint256 amount
    ) internal {
        uint256 beforeBal = ac.vault.balanceOf(address(this));
        uint256 afterBal = ac.vault.balanceOf(address(this));
        uint256 diff = afterBal > beforeBal ? afterBal - beforeBal : 0;
        totalVaultShares[pid][side] += diff;
        if (side == 0) {
            pos.vaultShares0 += diff;
            pos.liquidity0 = 0;
        } else {
            pos.vaultShares1 += diff;
            pos.liquidity1 = 0;
        }
    }

    function _moveToActive(
        PoolId pid,
        Position storage pos,
        PoolConfig storage config
    ) internal {
        for (uint256 side = 0; side < 2; ) {
            AssetConfig storage ac = config.assets[side];
            if (ac.strategy == Strategy.AAVE) {
                _withdrawFromAave(pid, pos, ac, side);
            } else if (ac.strategy == Strategy.ERC4626) {
                _withdrawFromERC4626(pid, pos, ac, side);
            }
            unchecked { ++side; }
        }
    }

    function _withdrawFromAave(
        PoolId pid,
        Position storage pos,
        AssetConfig storage ac,
        uint256 side
    ) internal {
        uint256 principal = side == 0 ? pos.aTokenPrincipal0 : pos.aTokenPrincipal1;
        if (principal == 0) return;
        ac.aavePool.withdraw(ac.asset, principal, address(this));
        totalATokenPrincipal[pid][side] -= principal;
        if (side == 0) {
            pos.aTokenPrincipal0 = 0;
        } else {
            pos.aTokenPrincipal1 = 0;
        }
    }

    function _withdrawFromERC4626(
        PoolId pid,
        Position storage pos,
        AssetConfig storage ac,
        uint256 side
    ) internal {
        uint256 shares = side == 0 ? pos.vaultShares0 : pos.vaultShares1;
        if (shares == 0) return;
        ac.vault.withdraw(shares, address(this), address(this));
        totalVaultShares[pid][side] -= shares;
        if (side == 0) {
            pos.vaultShares0 = 0;
        } else {
            pos.vaultShares1 = 0;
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

    // =========================
    // COOLDOWN LOGIC
    // =========================
    modifier cooldownPassed(PoolId pid) {
        require(
            block.number > lastRebalanceBlock[pid] + REBALANCE_COOLDOWN_BLOCKS,
            "COOLDOWN"
        );
        _;
    }
}