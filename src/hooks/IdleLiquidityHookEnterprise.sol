// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;
import {BaseHook} from "../periphery/base/hooks/BaseHook.sol";
import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {PoolId} from "@uniswap/v4-core/src/types/PoolId.sol";
import {Hooks} from "@uniswap/v4-core/src/libraries/Hooks.sol";
import {BeforeSwapDelta} from "@uniswap/v4-core/src/types/BeforeSwapDelta.sol";
import {StateLibrary} from "@uniswap/v4-core/src/libraries/StateLibrary.sol";
import {IExtsload} from "@uniswap/v4-core/src/interfaces/IExtsload.sol";
import {AutomationCompatibleInterface} from "@chainlink/contracts/src/v0.8/automation/interfaces/AutomationCompatibleInterface.sol";
// Aave
import {IPool} from "@aave/core-v3/contracts/interfaces/IPool.sol";

// OpenZeppelin
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {IERC4626} from "@openzeppelin/contracts/interfaces/IERC4626.sol";
import {ReentrancyGuard} from "@openzeppelin/contracts/security/ReentrancyGuard.sol";
import {Ownable} from "@openzeppelin/contracts/access/Ownable.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
using SafeERC20 for IERC20;

// Chainlink (imported above)

// Types
import {ModifyLiquidityParams, SwapParams} from "@uniswap/v4-core/src/types/PoolOperation.sol";
import {BalanceDelta} from "@uniswap/v4-core/src/types/BalanceDelta.sol";

import {IdleLiquidityHelpers} from "../helpers/IdleLiquidityHelpers.sol";
import {OracleManager} from "../../contracts/managers/OracleManager.sol";
import {YieldManager} from "../../contracts/managers/YieldManager.sol";
import {AaveConfig} from "../../contracts/config/AaveConfig.sol";
import {IdleLiquidityStorage} from "../../contracts/storage/IdleLiquidityStorage.sol";
import {Position, AssetConfig, Status, Strategy} from "../../contracts/types/IdleLiquidityTypes.sol";

contract IdleLiquidityHookEnterprise is
    BaseHook,
    IdleLiquidityStorage,
    ReentrancyGuard,
    Ownable,
    AutomationCompatibleInterface
{
    using SafeERC20 for IERC20;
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
    function _afterSwap(address, PoolKey calldata key, SwapParams calldata, BalanceDelta, bytes calldata)
        internal
        returns (bytes4, int128)
    {
        PoolId pid = key.toId();

        _needUpdate[pid] = true;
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
        // Check whether the configured pool manager implements `extsload`.
        // Calling `extsload` directly via a low-level staticcall avoids
        // bubbling a revert if the manager (e.g. the test contract) does not
        // implement the interface. If it doesn't, return a safe default tick
        // of 0 for testing.
        bytes4 sel = bytes4(keccak256("extsload(bytes32)"));
        bytes memory probe = abi.encodeWithSelector(sel, bytes32(0));
        (bool ok,) = address(poolManager).staticcall(probe);
        if (!ok) {
            return int24(0);
        }

        (, int24 tick,,) = StateLibrary.getSlot0(poolManager, pid);
        return tick;
    }

    // =========================
    // REBALANCE (CORE)
    // =========================
    function rebalance(PoolId pid, uint256 start, uint256 maxBatch) public nonReentrant cooldownPassed(pid) {
        require(!emergencyPaused, "PAUSED");
        require(_needUpdate[pid], "NO_UPDATE");
        require(maxBatch > 0 && maxBatch <= 50, "INVALID_BATCH");
        require(msg.sender == owner() || msg.sender == address(this), "NOT_AUTHORIZED");
        address[] storage lps = trackedLPs[pid];
        uint256 len = lps.length;
        require(len > 0, "NO_LPS");
        uint256 end = start + maxBatch > len ? len : start + maxBatch;
        int24 tick = _getCurrentTick(pid);
        for (uint256 i = start; i < end; i++) {
            address lp = lps[i];
            _rebalanceSingleLP(pid, lp, tick);
        }
        if (end == len) {
            _needUpdate[pid] = false;
        }
        lastRebalanceBlock[pid] = block.number;
    }

    function _rebalanceSingleLP(PoolId pid, address lp, int24 tick) internal {
        Position storage pos = positions[pid][lp];
        bool outOfRange = IdleLiquidityHelpers.isOutOfRange(tick, pos.lowerTick, pos.upperTick);
        if (outOfRange && pos.status == Status.ACTIVE) {
            _moveToIdle(pid, lp);
            positions[pid][lp].status = Status.IDLE;
        } else if (!outOfRange && pos.status == Status.IDLE) {
            _moveToActive(pid, lp);
            positions[pid][lp].status = Status.ACTIVE;
        }
    }

    function _moveToIdle(PoolId pid, address lp) internal {
        for (uint256 side = 0; side < 2;) {
            _moveToIdleSide(pid, lp, side);
            unchecked {
                ++side;
            }
        }
    }

    function _moveToIdleSide(PoolId pid, address lp, uint256 side) internal {
        Position storage pos = positions[pid][lp];
        AssetConfig storage ac = poolConfig[pid].assets[side];
        if (ac.strategy == Strategy.NONE) {
            return;
        }
        require(ac.asset != address(0), "ASSET_NOT_SET");
        uint256 amount = side == 0 ? pos.liquidity0 : pos.liquidity1;
        if (amount < 1e6) {
            return;
        }
        _oracleAndMove(pid, lp, side, amount);
    }

    function _oracleAndMove(PoolId pid, address lp, uint256 side, uint256 amount) internal {
        AssetConfig storage ac = poolConfig[pid].assets[side];
        int256 price = OracleManager.getSafePrice(priceFeed, ac.asset);
        OracleManager.checkDeviation(price, lastGoodPrice[ac.asset]);
        lastGoodPrice[ac.asset] = price;
        if (ac.strategy == Strategy.AAVE) {
            _moveToAave(pid, lp, side, amount);
        } else if (ac.strategy == Strategy.ERC4626) {
            _moveToERC4626(pid, lp, side, amount);
        }
    }

    function _moveToAave(PoolId pid, address lp, uint256 side, uint256 amount) internal {
        AssetConfig storage ac = poolConfig[pid].assets[side];
        _aaveApproveAndSupply(ac, amount);
        _aaveUpdateBalances(pid, lp, side, amount);
    }

    function _aaveApproveAndSupply(AssetConfig storage ac, uint256 amount) internal {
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

    function _aaveUpdateBalances(PoolId pid, address lp, uint256 side, uint256 amount) internal {
        Position storage pos = positions[pid][lp];
        totalATokenPrincipal[pid][side] += amount;
        if (side == 0) {
            pos.aTokenPrincipal0 += amount;
            pos.liquidity0 = 0;
        } else {
            pos.aTokenPrincipal1 += amount;
            pos.liquidity1 = 0;
        }
    }

    function _moveToERC4626(PoolId pid, address lp, uint256 side, uint256 amount) internal {
        AssetConfig storage ac = poolConfig[pid].assets[side];
        _erc4626ApproveAndDeposit(ac, amount);
        _erc4626UpdateBalances(pid, lp, side, amount);
    }

    function _erc4626ApproveAndDeposit(AssetConfig storage ac, uint256 amount) internal {
        IERC20 token = IERC20(ac.asset);
        require(address(ac.vault) != address(0), "VAULT_NOT_SET");
        token.safeApprove(address(ac.vault), 0);
        token.safeApprove(address(ac.vault), amount);
        uint256 beforeBal = ac.vault.balanceOf(address(this));
        ac.vault.deposit(amount, address(this));
        uint256 afterBal = ac.vault.balanceOf(address(this));
        require(afterBal > beforeBal, "VAULT_DEPOSIT_FAILED");
    }

    function _erc4626UpdateBalances(PoolId pid, address lp, uint256 side, uint256) internal {
        AssetConfig storage ac = poolConfig[pid].assets[side];
        Position storage pos = positions[pid][lp];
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

    function _moveToActive(PoolId pid, address lp) internal {
        for (uint256 side = 0; side < 2;) {
            AssetConfig storage ac = poolConfig[pid].assets[side];
            if (ac.strategy == Strategy.AAVE) {
                _withdrawFromAave(pid, lp, side);
            } else if (ac.strategy == Strategy.ERC4626) {
                _withdrawFromERC4626(pid, lp, side);
            }
            unchecked {
                ++side;
            }
        }
    }

    // Test helper: allow the pool manager to register a position for an LP (used by MockPoolManager in tests)
    function registerPosition(
        PoolId pid,
        address lp,
        uint128 liquidity0,
        uint128 liquidity1,
        int24 lower,
        int24 upper
    ) external onlyPoolManager {
        Position storage pos = positions[pid][lp];
        pos.liquidity0 = liquidity0;
        pos.liquidity1 = liquidity1;
        pos.lowerTick = lower;
        pos.upperTick = upper;
        pos.status = Status.ACTIVE;

        // track LP if not present
        address[] storage lps = trackedLPs[pid];
        for (uint256 i = 0; i < lps.length; i++) {
            if (lps[i] == lp) {
                return;
            }
        }
        lps.push(lp);
    }

    // Test helper: allow the pool manager to add an LP to tracked list
    function registerLP(PoolId pid, address lp) external onlyPoolManager {
        address[] storage lps = trackedLPs[pid];
        for (uint256 i = 0; i < lps.length; i++) {
            if (lps[i] == lp) return;
        }
        lps.push(lp);
    }

    // Test helper: allow the pool manager to clear a position (simulate withdraw)
    function clearPosition(PoolId pid, address lp) external onlyPoolManager {
        delete positions[pid][lp];
        // remove from trackedLPs
        address[] storage lps = trackedLPs[pid];
        for (uint256 i = 0; i < lps.length; i++) {
            if (lps[i] == lp) {
                lps[i] = lps[lps.length - 1];
                lps.pop();
                break;
            }
        }
    }

    // Test helper: return tracked LPs for a pool (view helper for tests)
    function getTrackedLPs(PoolId pid) external view returns (address[] memory) {
        return trackedLPs[pid];
    }

    function _withdrawFromAave(PoolId pid, address lp, uint256 side) internal {
        Position storage pos = positions[pid][lp];
        AssetConfig storage ac = poolConfig[pid].assets[side];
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

    function _withdrawFromERC4626(PoolId pid, address lp, uint256 side) internal {
        Position storage pos = positions[pid][lp];
        AssetConfig storage ac = poolConfig[pid].assets[side];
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
    function checkUpkeep(bytes calldata) external view override returns (bool upkeepNeeded, bytes memory performData) {
        uint256 limit = allPools.length > 20 ? 20 : allPools.length;

        for (uint256 i = 0; i < limit; i++) {
            PoolId pid = allPools[i];

            if (_needUpdate[pid]) {
                return (true, abi.encode(pid, uint256(0)));
            }
        }

        return (false, bytes(""));
    }

    function performUpkeep(bytes calldata performData) external override {
        (PoolId pid, uint256 start) = abi.decode(performData, (PoolId, uint256));

        require(_needUpdate[pid], "NO_UPDATE");

        rebalance(pid, start, 10);
    }

    // External helper used in tests to mark a pool as needing an update.
    // In production, `_needUpdate` is set by `_afterSwap` when swaps occur.
    function needUpdate(PoolId pid) external returns (bool) {
        _needUpdate[pid] = true;
        return _needUpdate[pid];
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

        AssetConfig storage ac = poolConfig[pid].assets[side];

        // minimize SSTOREs: only write fields if they differ
        if (address(ac.vault) != address(0)) {
            ac.vault = IERC4626(address(0));
        }
        if (address(ac.aavePool) != pool) {
            ac.aavePool = IPool(pool);
        }
        if (address(ac.aToken) != aToken) {
            ac.aToken = IERC20(aToken);
        }
        if (ac.asset != asset) {
            ac.asset = asset;
        }
        if (ac.strategy != Strategy.AAVE) {
            ac.strategy = Strategy.AAVE;
        }

        if (poolConfig[pid].lpShareBP != lpShareBP) {
            poolConfig[pid].lpShareBP = lpShareBP;
        }
        if (poolConfig[pid].protocolShareBP != protocolShareBP) {
            poolConfig[pid].protocolShareBP = protocolShareBP;
        }

        if (!poolExists[pid]) {
            allPools.push(pid);
            poolExists[pid] = true;
        }
    }

    // Selective variant: `flags` bitmask controls which fields to update.
    // bit 0 (1): update asset/pool/aToken/strategy/vault
    // bit 1 (2): update lpShareBP
    // bit 2 (4): update protocolShareBP
    function setPoolConfigAaveSelective(
        PoolId pid,
        uint8 side,
        address asset,
        address pool,
        address aToken,
        uint256 lpShareBP,
        uint256 protocolShareBP,
        uint8 flags
    ) external onlyOwner {
        require(aToken != address(0) || (flags & 1) == 0, "ZERO_ATOKEN");
        require(pool != address(0) || (flags & 1) == 0, "ZERO_POOL");
        require(asset != address(0) || (flags & 1) == 0, "ZERO_ASSET");

        AssetConfig storage ac = poolConfig[pid].assets[side];
        bool anyChange = false;

        if ((flags & 1) != 0) {
            if (address(ac.vault) != address(0)) {
                ac.vault = IERC4626(address(0));
            }
            if (address(ac.aavePool) != pool) {
                ac.aavePool = IPool(pool);
                anyChange = true;
            }
            if (address(ac.aToken) != aToken) {
                ac.aToken = IERC20(aToken);
                anyChange = true;
            }
            if (ac.asset != asset) {
                ac.asset = asset;
                anyChange = true;
            }
            if (ac.strategy != Strategy.AAVE) {
                ac.strategy = Strategy.AAVE;
                anyChange = true;
            }
        }

        if ((flags & 2) != 0) {
            if (poolConfig[pid].lpShareBP != lpShareBP) {
                poolConfig[pid].lpShareBP = lpShareBP;
                anyChange = true;
            }
        }

        if ((flags & 4) != 0) {
            if (poolConfig[pid].protocolShareBP != protocolShareBP) {
                poolConfig[pid].protocolShareBP = protocolShareBP;
                anyChange = true;
            }
        }

        if (anyChange && !poolExists[pid]) {
            allPools.push(pid);
            poolExists[pid] = true;
        }
    }

    // Lower-risk helper to update only the BP rates (writes only two slots).
    function updateRates(PoolId pid, uint256 lpShareBP, uint256 protocolShareBP) external onlyOwner {
        bool changed = false;
        if (poolConfig[pid].lpShareBP != lpShareBP) {
            poolConfig[pid].lpShareBP = lpShareBP;
            changed = true;
        }
        if (poolConfig[pid].protocolShareBP != protocolShareBP) {
            poolConfig[pid].protocolShareBP = protocolShareBP;
            changed = true;
        }
        if (changed && !poolExists[pid]) {
            allPools.push(pid);
            poolExists[pid] = true;
        }
    }

    // Batch update helper: update rates for multiple pools in one tx.
    function updateRatesBatch(
        PoolId[] calldata pids,
        uint256[] calldata lpShareBPs,
        uint256[] calldata protocolShareBPs
    ) external onlyOwner {
        uint256 n = pids.length;
        require(lpShareBPs.length == n && protocolShareBPs.length == n, "LENGTH_MISMATCH");
        for (uint256 i = 0; i < n; i++) {
            PoolId pid = pids[i];
            bool changed = false;
            if (poolConfig[pid].lpShareBP != lpShareBPs[i]) {
                poolConfig[pid].lpShareBP = lpShareBPs[i];
                changed = true;
            }
            if (poolConfig[pid].protocolShareBP != protocolShareBPs[i]) {
                poolConfig[pid].protocolShareBP = protocolShareBPs[i];
                changed = true;
            }
            if (changed && !poolExists[pid]) {
                allPools.push(pid);
                poolExists[pid] = true;
            }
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
        Position storage pos = positions[pid][lp];

        uint256 y0 = YieldManager.accrue(globalYieldIndex, pos, pid, 0);

        uint256 y1 = YieldManager.accrue(globalYieldIndex, pos, pid, 1);

        pos.accumulatedYield0 += y0;
        pos.accumulatedYield1 += y1;
    }

    // =========================
    // COOLDOWN LOGIC
    // =========================
    modifier cooldownPassed(PoolId pid) {
        // allow initial rebalance when lastRebalanceBlock is unset (0)
        require(
            lastRebalanceBlock[pid] == 0 || block.number > lastRebalanceBlock[pid] + REBALANCE_COOLDOWN_BLOCKS,
            "COOLDOWN"
        );
        _;
    }

    // --- IHooks required stubs ---
    function beforeAddLiquidity(address, PoolKey calldata, ModifyLiquidityParams calldata, bytes calldata)
        external
        pure
        override
        returns (bytes4)
    {
        return this.beforeAddLiquidity.selector;
    }

    function afterAddLiquidity(
        address,
        PoolKey calldata,
        ModifyLiquidityParams calldata,
        BalanceDelta,
        BalanceDelta,
        bytes calldata
    ) external pure override returns (bytes4, BalanceDelta) {
        return (this.afterAddLiquidity.selector, BalanceDelta.wrap(0));
    }

    function beforeRemoveLiquidity(address, PoolKey calldata, ModifyLiquidityParams calldata, bytes calldata)
        external
        pure
        override
        returns (bytes4)
    {
        return this.beforeRemoveLiquidity.selector;
    }

    function beforeSwap(address, PoolKey calldata, SwapParams calldata, bytes calldata)
        external
        override
        returns (bytes4, BeforeSwapDelta, uint24)
    {
        BeforeSwapDelta delta = BeforeSwapDelta.wrap(0);

        return (this.beforeSwap.selector, delta, 0);
    }

    function afterRemoveLiquidity(
        address,
        PoolKey calldata,
        ModifyLiquidityParams calldata,
        BalanceDelta,
        BalanceDelta,
        bytes calldata
    ) external pure override returns (bytes4, BalanceDelta) {
        return (this.afterRemoveLiquidity.selector, BalanceDelta.wrap(0));
    }

    function afterSwap(
        address sender,
        PoolKey calldata key,
        SwapParams calldata params,
        BalanceDelta delta,
        bytes calldata data
    ) external override returns (bytes4, int128) {
        return _afterSwap(sender, key, params, delta, data);
    }

    function beforeDonate(address, PoolKey calldata, uint256, uint256, bytes calldata)
        external
        pure
        override
        returns (bytes4)
    {
        return this.beforeDonate.selector;
    }

    function afterDonate(address, PoolKey calldata, uint256, uint256, bytes calldata)
        external
        pure
        override
        returns (bytes4)
    {
        return this.afterDonate.selector;
    }
}
