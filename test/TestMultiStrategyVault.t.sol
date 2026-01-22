// SPDX-License-Identifier: MIT
pragma solidity 0.8.33;

import {Test, console} from "forge-std/Test.sol";
import {MultiStrategyVault} from "../src/vault/MultiStrategyVault.sol";
import {MockUSDC} from "../src/mocks/MockUSDC.sol";
import {MockProtocolVault} from "../src/mocks/MockProtocolVault.sol";

contract TestMultiStrategyVault is Test {
    struct Allocation {
        address protocol;
        uint256 targetBps;
    }

    MultiStrategyVault vault;
    MockUSDC musdc;
    MockProtocolVault protocolA;
    MockProtocolVault protocolB;

    address admin = makeAddr("admin");
    address user = makeAddr("user");

    function setUp() external {
        musdc = new MockUSDC();
        protocolA = new MockProtocolVault(address(musdc), "ProtocolA MUSDC", "PAMUSDC", true);
        protocolB = new MockProtocolVault(address(musdc), "ProtocolB MUSDC", "PBMUSDC", false);

        vm.deal(admin, 2 ether);
        vm.prank(admin);
        vault = new MultiStrategyVault(address(musdc), "Vault MUSDC", "VMUSDC");

        musdc.mint(user, 1_000e6);

        // Approvals
        vm.prank(user);
        musdc.approve(address(vault), type(uint256).max);

        // Manager sets allocations
        MultiStrategyVault.Allocation[] memory allocations = new MultiStrategyVault.Allocation[](2);

        allocations[0] = MultiStrategyVault.Allocation({
            protocol: address(protocolA),
            targetBps: 6000
        });

        allocations[1] = MultiStrategyVault.Allocation({
            protocol: address(protocolB),
            targetBps: 4000
        });

        vm.prank(admin);
        vault.setAllocations(allocations);
    }

    function test_UserFlow() external {
        
        /// 1. User deposits 1000 USDC

        vm.startPrank(user);
        uint256 shares = vault.deposit(1_000e6, user);
        vm.stopPrank();
 
        assertEq(shares, 1_000e6);
        assertEq(vault.balanceOf(user), 1_000e6);

        
        /// 2. Manager rebalances to 60/40
        vm.prank(admin);
        vault.rebalance();

        assertEq(
            protocolA.convertToAssets(
                protocolA.balanceOf(address(vault))
            ),
            600e6
        );

        assertEq(
            protocolB.convertToAssets(
                protocolB.balanceOf(address(vault))
            ),
            400e6
        );

        
        //*/ 3. Protocol A increases in value by 10%

        // Mint yield to test contract and send to Protocol A
        musdc.mint(address(this), 60e6);
        musdc.approve(address(protocolA), 60e6);
        protocolA.simulateYield(60e6);

        
        //* 4. totalAssets() reflects aggregated value */
        /// Expected total = 600 + 60 + 400 = 1060 USDC

        uint256 totalAssets = vault.totalAssets();

        assertApproxEqAbs(
            totalAssets,
            1_060e6,
            2
        );

        //* 5. User’s shares are now worth ~1060 USDC */

        uint256 userAssets = vault.convertToAssets(
            vault.balanceOf(user)
        );

        assertApproxEqAbs(
            userAssets,
            1_060e6,
            2
        );

        //* 6. User withdraws (Protocol B has lockup) */

        vm.startPrank(user);
        uint256 requestId = vault.requestWithdraw(
            vault.balanceOf(user)
        );
        vm.stopPrank();

        //* 7. Claim withdrawal */
        ///     - Protocol A has liquidity
        ///     - Protocol B is locked → should fail*/

        vm.startPrank(user);
        vm.expectRevert("INSUFFICIENT_LIQUIDITY");
        vault.claimWithdraw(requestId);
        vm.stopPrank();
    }
}