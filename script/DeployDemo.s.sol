// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {VeilFlapGate} from "../contracts/VeilFlapGate.sol";
import {DemoToken} from "../contracts/DemoToken.sol";
import {MockFlapPortal} from "../contracts/MockFlapPortal.sol";

interface DeployVm {
    function envAddress(string calldata key) external view returns (address);
    function envOr(string calldata key, uint256 defaultValue) external view returns (uint256);
    function startBroadcast(address signer) external;
    function stopBroadcast() external;
}

contract DeployDemo {
    DeployVm private constant vm = DeployVm(address(uint160(uint256(keccak256("hevm cheat code")))));

    function run() external returns (VeilFlapGate gate, DemoToken token, MockFlapPortal mock, uint256 id) {
        require(block.chainid == 97 || block.chainid == 31337, "testnet or local only");
        address deployer = vm.envAddress("DEPLOYER");
        uint256 commitWindow = vm.envOr("COMMIT_WINDOW", uint256(15 minutes));
        uint256 revealWindow = vm.envOr("REVEAL_WINDOW", uint256(15 minutes));
        require(commitWindow > 0 && revealWindow > 0, "invalid window");
        uint256 commitEnd = block.timestamp + commitWindow;
        uint256 revealEnd = commitEnd + revealWindow;
        require(revealEnd <= type(uint64).max, "deadline overflow");
        vm.startBroadcast(deployer);
        gate = new VeilFlapGate();
        token = new DemoToken(5 ether);
        mock = new MockFlapPortal();
        token.approve(address(gate), 5 ether);
        id = gate.createLaunch(
            VeilFlapGate.Config({
                token: address(token),
                adapter: address(mock),
                liquidityReceiver: deployer,
                // revealEnd bounds both deadlines.
                // forge-lint: disable-next-line(unsafe-typecast)
                commitDeadline: uint64(commitEnd),
                // forge-lint: disable-next-line(unsafe-typecast)
                revealDeadline: uint64(revealEnd),
                uniformDeposit: 0.01 ether,
                minPrice: 0.001 ether,
                totalSupply: 5,
                maxAllocationPerWallet: 3,
                unitsPerLot: 1 ether
            })
        );
        vm.stopBroadcast();
    }
}
