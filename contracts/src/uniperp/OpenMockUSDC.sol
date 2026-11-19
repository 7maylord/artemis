// SPDX-License-Identifier: MIT
// Based on uniiPERP/uniperp test/utils/mocks/MockUSDC.sol (MIT, Copyright (c) 2023 saucepoint).
// Artemis change: `mint` is permissionless so anyone can fund test accounts.
pragma solidity ^0.8.26;

import {ERC20} from "@openzeppelin/contracts/token/ERC20/ERC20.sol";

/// @notice Permissionless mock USDC (6 decimals) for the Artemis testnet venue.
/// @dev No access control by design. Test asset only, no value.
contract OpenMockUSDC is ERC20 {
    constructor() ERC20("USD Coin (Open Mock)", "USDC") {}

    function decimals() public pure override returns (uint8) {
        return 6;
    }

    function mint(address to, uint256 amount) external {
        _mint(to, amount);
    }
}
