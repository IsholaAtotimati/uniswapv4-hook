// SPDX-License-Identifier: MIT
pragma solidity ^0.8.0;

import {PoolId} from "@uniswap/v4-core/src/types/PoolId.sol";
import {Position} from "../types/IdleLiquidityTypes.sol";

library YieldManager {
    uint256 internal constant PRECISION = 1e18;
    uint256 internal constant MAX_YIELD_BP = 2000; // 20% sanity cap

    /// @notice Update global yield index
    function updateGlobalIndex(
        mapping(PoolId => uint256[2]) storage globalIndex,
        mapping(PoolId => uint256[2]) storage totalIdle,
        PoolId pid,
        uint8 side,
        uint256 yieldAmount
    ) internal {
        require(side < 2, "INVALID_SIDE");

        uint256 total = totalIdle[pid][side];
        if (total == 0 || yieldAmount == 0) return;

        // sanity check: prevent extreme yield spikes
        require(
            (yieldAmount * 10000) / total <= MAX_YIELD_BP,
            "YIELD_TOO_HIGH"
        );

        globalIndex[pid][side] += (yieldAmount * PRECISION) / total;
    }

    /// @notice Accrue yield for a position
    function accrue(
        mapping(PoolId => uint256[2]) storage globalIndex,
        Position storage pos,
        PoolId pid,
        uint8 side
    ) internal returns (uint256 accrued) {
        require(side < 2, "INVALID_SIDE");

        uint256 currentIndex = globalIndex[pid][side];
        uint256 lastIndex;

        uint128 liquidity;

        if (side == 0) {
            lastIndex = pos.lastYieldIndex0;
            liquidity = pos.liquidity0;
        } else {
            lastIndex = pos.lastYieldIndex1;
            liquidity = pos.liquidity1;
        }

        // no liquidity = no yield
        if (liquidity == 0) {
            _updateIndex(pos, side, currentIndex);
            return 0;
        }

        // prevent underflow
        if (currentIndex <= lastIndex) {
            _updateIndex(pos, side, currentIndex);
            return 0;
        }

        uint256 indexDelta = currentIndex - lastIndex;

        accrued = (uint256(liquidity) * indexDelta) / PRECISION;

        _updateIndex(pos, side, currentIndex);
    }

    function _updateIndex(
        Position storage pos,
        uint8 side,
        uint256 newIndex
    ) private {
        if (side == 0) pos.lastYieldIndex0 = newIndex;
        else pos.lastYieldIndex1 = newIndex;
    }
}