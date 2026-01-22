// SPDX-License-Identifier: MIT
pragma solidity 0.8.33;

import {ERC4626, ERC20, IERC20} from "@openzeppelin/contracts/token/ERC20/extensions/ERC4626.sol";
import {AccessControl} from "@openzeppelin/contracts/access/AccessControl.sol";
import {Pausable} from "@openzeppelin/contracts/utils/Pausable.sol";
import {IMockProtocolVault} from "../mocks/interface/IMockProtocolVault.sol";
import {console} from "forge-std/console.sol";

contract MultiStrategyVault is ERC4626, AccessControl, Pausable {
    /*==============================================================
                                ERRORS
    ==============================================================*/

    error MultiStrategyVault__UseRequestWithdraw();
    error MultiStrategyVault__InvalidCap();
    error MultiStrategyVault__CapExceeded();
    error MultiStrategyVault__InvalidBps();
    error MultiStrategyVault__NotOwner();
    error MultiStrategyVault__AlreadyClaimed();
    error MultiStrategyVault__InsufficientLiquidity();

    /*==============================================================
                            TYPE DECLARATIONS
    ==============================================================*/

    struct Allocation {
        address protocol;
        uint256 targetBps;
    }

    struct WithdrawRequest {
        address user;
        uint256 shares;
        bool claimed;
    }

    /*==============================================================
                            STATE VARIABLES
    ==============================================================*/

    bytes32 public constant MANAGER_ROLE = keccak256("MANAGER_ROLE");
    uint256 public constant MAX_BPS = 10_000;

    uint256 public nextRequestId; // Tracks requestIds
    uint256 public maxProtocolBps = 6_000; // Maximum allocation per protocol - 60% default cap
    Allocation[] public allocations; // Array of allocations for protocols

    // Tracks withdraw info for a request id
    mapping(uint256 requestId => WithdrawRequest) public withdrawRequests;
    // Tracks all the request Ids for a user address
    mapping(address user => uint256[] requestIds) public userRequests;

    /*==============================================================
                                FUNCTIONS
    ==============================================================*/
    /**
     * @notice Constructor function
     * @dev Initialise the erc-4626 tokenized vault instance and assigns access control roles
     *
     * @param _asset Vault asset that will be deposited
     * @param _name Name of the share
     * @param _symbol Symbol of the share
     */
    constructor(address _asset, string memory _name, string memory _symbol)
        ERC20(_name, _symbol)
        ERC4626(IERC20(_asset))
    {
        // Grant the roles for ADMIN and MANAGER
        _grantRole(DEFAULT_ADMIN_ROLE, msg.sender);
        _setRoleAdmin(MANAGER_ROLE, DEFAULT_ADMIN_ROLE);
        _grantRole(MANAGER_ROLE, msg.sender);
    }

    /*---------------------- Write Functions ----------------------*/

    /**
     * @notice `deposit(uint256, address)` function to deposit asset into the vault
     * @dev Accepts USDC and mints equivalent shares to receiver
     *      - Contract must be in unpaused state
     */
    function deposit(uint256 assets, address receiver) public virtual override whenNotPaused returns (uint256) {
        return super.deposit(assets, receiver);
    }

    /**
     * @notice `withdraw(uint256, address, address)` overriden to prevent user from calling this function
     * @dev Use `requestWithdraw(uint256 shares)` instead
     */
    function withdraw(uint256, address, address) public virtual override returns (uint256) {
        revert MultiStrategyVault__UseRequestWithdraw();
    }

    /**
     * @notice `redeem(uint256, address, address)` function to redeem asset for the provided share
     * @dev Burns provided shares and sends calculated assets to the receiver.
     *      - Contract must be in unpaused state
     */
    function redeem(uint256 shares, address receiver, address owner)
        public
        virtual
        override
        whenNotPaused
        returns (uint256)
    {
        return super.redeem(shares, receiver, owner);
    }

    /**
     * @notice `requestWithdraw(uint256)` adds user request to withdraw assets
     * @dev Contract must be in unpaused state
     *
     * @param shares shares to burn
     *
     * @return requestId id for the request
     */
    function requestWithdraw(uint256 shares) external whenNotPaused returns (uint256 requestId) {
        _burn(msg.sender, shares);

        requestId = nextRequestId++;

        withdrawRequests[requestId] = WithdrawRequest({user: msg.sender, shares: shares, claimed: false});

        userRequests[msg.sender].push(requestId);
    }

    /**
     * @notice `claimWithdraw(uint256)` claims the pending assets for the user
     * @dev - if underlying has instant liquidity -> immediate withdrawal
     *      - if underlying has lockup -> skips withdrawal to be claimed later
     *      - Contract must be in unpaused state
     *
     * @param requestId id of the withdraw request
     */
    function claimWithdraw(uint256 requestId) external whenNotPaused {
        WithdrawRequest storage req = withdrawRequests[requestId];

        require(req.user == msg.sender, MultiStrategyVault__NotOwner());
        require(!req.claimed, MultiStrategyVault__AlreadyClaimed());
        console.log("shares", req.shares);
        uint256 assetsToWithdraw = convertToAssets(req.shares);
        console.log("assets", assetsToWithdraw);
        uint256 len = allocations.length;
        for (uint256 i; i < len;) {
            IMockProtocolVault protocol = IMockProtocolVault(allocations[i].protocol);

            if (protocol.instantLiquidity() && assetsToWithdraw > 0) {
                // Instant withdraw if has instant liquidity
                uint256 withdrawn = protocol.withdraw(assetsToWithdraw, msg.sender, address(this));
                assetsToWithdraw -= withdrawn;
            }
        }

        require(assetsToWithdraw == 0, MultiStrategyVault__InsufficientLiquidity());
        req.claimed = true;
    }

    /**
     * @notice `setAllocations(Allocation[])` sets the allocations for the protocols
     * @dev Only callable by MANAGER
     *
     * @param _allocations Array of allocations to be set
     */
    function setAllocations(Allocation[] calldata _allocations) external onlyRole(MANAGER_ROLE) {
        uint256 totalBps;
        delete allocations; // Delete previous before new allocation

        // Add to allocations
        for (uint256 i; i < _allocations.length;) {
            require(_allocations[i].targetBps <= maxProtocolBps, MultiStrategyVault__CapExceeded());
            totalBps += _allocations[i].targetBps;
            allocations.push(_allocations[i]);

            unchecked {
                ++i;
            }
        }

        require(totalBps <= MAX_BPS, MultiStrategyVault__InvalidBps());
    }

    /**
     * @notice `rebalance()` function to deposit the assets to the underlying protocols
     * @dev Reads the allocations and deposits the calculated assets
     *      - Only callable by MANAGER
     */
    function rebalance() external onlyRole(MANAGER_ROLE) {
        uint256 totalAsset = totalAssets();

        uint256 len = allocations.length;
        // Loops through the allocations and deposit the assets
        for (uint256 i; i < len;) {
            Allocation memory a = allocations[i];
            uint256 targetAsset = (totalAsset * a.targetBps) / MAX_BPS;

            IERC20(asset()).approve(a.protocol, targetAsset);
            IMockProtocolVault(a.protocol).deposit(targetAsset, address(this));

            unchecked {
                ++i;
            }
        }
    }

    /**
     * @notice `setMaxProtocolBps(uint256) sets the max protocol bps
     * @dev Only callable by ADMIN
     *
     * @param newCap the new max bps to set for the vault
     */
    function setMaxProtocolBps(uint256 newCap) external onlyRole(DEFAULT_ADMIN_ROLE) {
        require(newCap <= MAX_BPS, MultiStrategyVault__InvalidCap());
        maxProtocolBps = newCap;
    }

    /*---------------------- Read Functions ----------------------*/

    /**
     * @dev Calculates the total assets across this vault and all underlying protocols
     */
    function totalAssets() public view virtual override returns (uint256 total) {
        total += IERC20(asset()).balanceOf(address(this));

        uint256 len = allocations.length;
        for (uint256 i; i < len;) {
            IMockProtocolVault protocol = IMockProtocolVault(allocations[i].protocol);
            uint256 shares = protocol.balanceOf(address(this));
            total += protocol.convertToAssets(shares);

            unchecked {
                ++i;
            }
        }
    }

    function _decimalsOffset() internal view virtual override returns (uint8) {
        return 12;
    }

    /*==============================================================
                                SAFETY
    ==============================================================*/

    /// @notice Emergency function to pause the contract
    /// @dev Only callable by ADMIN
    function pause() external onlyRole(DEFAULT_ADMIN_ROLE) {
        _pause();
    }

    /// @notice Emergency function to unpause the contract
    /// @dev Only callable by ADMIN
    function unpause() external onlyRole(DEFAULT_ADMIN_ROLE) {
        _unpause();
    }
}
