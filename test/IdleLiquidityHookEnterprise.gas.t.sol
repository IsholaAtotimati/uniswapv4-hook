// SPDX-License-Identifier: MIT
pragma solidity ^0.8.0;

import "forge-std/Test.sol";
import "../src/hooks/IdleLiquidityHookEnterprise.sol";
import {PoolId} from "@uniswap/v4-core/src/types/PoolId.sol";
import {ERC20PresetMinterPauser} from "@openzeppelin/contracts/token/ERC20/presets/ERC20PresetMinterPauser.sol";

contract IdleLiquidityHookEnterpriseGasTest is Test {
    IdleLiquidityHookEnterprise hook;
    address owner;

    ERC20PresetMinterPauser token0;
    ERC20PresetMinterPauser token1;

    function setUp() public {
        owner = address(this);

        // deploy hook (mock pool manager for simplicity)
        hook = new IdleLiquidityHookEnterprise(address(this));

        token0 = new ERC20PresetMinterPauser("T0", "T0");
        token1 = new ERC20PresetMinterPauser("T1", "T1");

        token0.mint(address(this), 1000 ether);
        token1.mint(address(this), 1000 ether);
    }

    /*//////////////////////////////////////////////////////////////
                        GAS: CONFIG SETUP
    //////////////////////////////////////////////////////////////*/
    function testGas_SetPoolConfig() public {
        PoolId pid = PoolId.wrap(bytes32(uint256(1)));

        hook.setPoolConfigAave(
            pid,
            0,
            address(token0),
            address(0xBEEF),
            address(0xDEAD),
            9000,
            1000
        );
    }

    /*//////////////////////////////////////////////////////////////
                        GAS: POSITION UPDATE FLOW
    //////////////////////////////////////////////////////////////*/
    function testGas_PositionFlow() public {
        PoolId pid = PoolId.wrap(bytes32(uint256(2)));

        hook.setPoolConfigAave(
            pid,
            0,
            address(token0),
            address(0xBEEF),
            address(0xDEAD),
            9000,
            1000
        );

        hook.needUpdate(pid);
    }

    /*//////////////////////////////////////////////////////////////
                        GAS: REBALANCE
    //////////////////////////////////////////////////////////////*/
    function testGas_Rebalance() public {
        PoolId pid = PoolId.wrap(bytes32(uint256(3)));

        hook.setPoolConfigAave(
            pid,
            0,
            address(token0),
            address(0xBEEF),
            address(0xDEAD),
            9000,
            1000
        );

        hook.needUpdate(pid);

        // measure rebalance cost
        hook.rebalance(pid, 0, 1);
    }

    /*//////////////////////////////////////////////////////////////
                        GAS: FULL FLOW SIMULATION
    //////////////////////////////////////////////////////////////*/
    function testGas_FullFlow() public {
        PoolId pid = PoolId.wrap(bytes32(uint256(4)));

        hook.setPoolConfigAave(
            pid,
            0,
            address(token0),
            address(0xBEEF),
            address(0xDEAD),
            9000,
            1000
        );

        hook.needUpdate(pid);

        hook.rebalance(pid, 0, 1);

        hook.needUpdate(pid);
    }
}