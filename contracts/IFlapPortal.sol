// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

/// @notice VeilFlap's payable graduation adapter ABI, NOT the canonical Flap Portal ABI.
/// @dev tokenSupply is the number of auction lots sold, not ERC20 inventory sent to the adapter.
interface IFlapPortal {
    function launchPool(address token, uint256 tokenSupply, uint256 quoteRaised, address liquidityReceiver)
        external
        payable;
}
