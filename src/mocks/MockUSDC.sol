// SPDX-License-Identifier: MIT
pragma solidity 0.8.33;

import {ERC20} from "@openzeppelin/contracts/token/ERC20/ERC20.sol";

contract MockUSDC is ERC20 {
    constructor() ERC20("Mock USD Coin", "MUSDC") {}

    function mint(address _recipient, uint256 _value) external {
        _mint(_recipient, _value);
    }

    function decimals() public view virtual override returns (uint8) {
        return 6;
    }
}
