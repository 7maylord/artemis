// SPDX-License-Identifier: MIT
// Based on uniiPERP/uniperp test/utils/mocks/MockVETH.sol (MIT, Copyright (c) 2023 saucepoint).
// Artemis change: `mint` is permissionless so anyone can fund test accounts.
pragma solidity ^0.8.26;

import {ERC20} from "@openzeppelin/contracts/token/ERC20/ERC20.sol";

/// @notice Permissionless mock virtual ETH (18 decimals) for the Artemis testnet venue.
/// @dev No access control by design. Test asset only, no value.
contract OpenMockVETH is ERC20 {
    constructor() ERC20("Virtual ETH (Open Mock)", "VETH") {}

    function mint(address to, uint256 amount) external {
        _mint(to, amount);
    }
}
