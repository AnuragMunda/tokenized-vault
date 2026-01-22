// SPDX-License-Identifier: MIT
pragma solidity 0.8.33;

import {IERC4626} from "@openzeppelin/contracts/interfaces/IERC4626.sol";

interface IMockProtocolVault is IERC4626 {
    function instantLiquidity() external view returns (bool);

    function setInstantLiquidity(bool _isInstant) external;

    function simulateYield(uint256 _amount) external;
}
