// SPDX-License-Identifier: MIT
pragma solidity 0.8.33;

import {ERC4626, ERC20, IERC20} from "@openzeppelin/contracts/token/ERC20/extensions/ERC4626.sol";

contract MockProtocolVault is ERC4626 {
    error MockProtocolVault__Locked();

    bool public instantLiquidity;

    constructor(address _asset, string memory _name, string memory _symbol, bool _instantLiquidity)
        ERC20(_name, _symbol)
        ERC4626(IERC20(_asset))
    {
        instantLiquidity = _instantLiquidity;
    }

    function setInstantLiquidity(bool _isInstant) external {
        instantLiquidity = _isInstant;
    }

    function simulateYield(uint256 _amount) external {
        bool sent = IERC20(asset()).transferFrom(msg.sender, address(this), _amount);
        require(sent, "Transfer Failed");
    }

    function withdraw(uint256 _assets, address _receiver, address _owner) public override returns (uint256) {
        require(instantLiquidity, MockProtocolVault__Locked());
        return super.withdraw(_assets, _receiver, _owner);
    }
}
