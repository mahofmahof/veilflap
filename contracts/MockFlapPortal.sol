// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {IFlapPortal} from "./IFlapPortal.sol";

/// @notice Test fixture: records a graduation and forwards the exact quote; does not create a DEX pool.
contract MockFlapPortal is IFlapPortal {
    event MockPoolLaunched(
        address indexed gate, address indexed token, address indexed receiver, uint256 soldLots, uint256 quote
    );

    function launchPool(address token, uint256 tokenSupply, uint256 quoteRaised, address liquidityReceiver)
        external
        payable
    {
        require(token.code.length > 0 && tokenSupply > 0 && quoteRaised > 0 && msg.value == quoteRaised, "bad launch");
        require(liquidityReceiver != address(0), "bad receiver");
        (bool ok,) = liquidityReceiver.call{value: quoteRaised}("");
        require(ok, "receiver failed");
        emit MockPoolLaunched(msg.sender, token, liquidityReceiver, tokenSupply, quoteRaised);
    }
}
