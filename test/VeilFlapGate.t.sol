// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {VeilFlapGate, Ownable} from "../contracts/VeilFlapGate.sol";
import {DemoToken} from "../contracts/DemoToken.sol";
import {MockFlapPortal} from "../contracts/MockFlapPortal.sol";

interface Vm {
    function warp(uint256) external;
    function deal(address, uint256) external;
    function prank(address) external;
    function expectRevert(bytes4) external;
    function expectRevert(bytes calldata) external;
    function expectEmit(bool, bool, bool, bool, address) external;
    function chainId(uint256) external;
}

contract RejectQuote {
    receive() external payable {
        revert();
    }
}

contract VeilFlapGateTest {
    Vm private constant vm = Vm(address(uint160(uint256(keccak256("hevm cheat code")))));
    uint256 constant D = 0.01 ether;
    uint256 constant FLOOR = 0.001 ether;
    uint256 constant P = 0.002 ether;
    uint256 constant LOT = 1 ether;
    address constant A = address(0x100);
    address constant B = address(0x200);
    address constant C = address(0x300);
    address constant R = address(0x400);
    address constant STEALTH = address(0x500);
    bytes32 constant SALT = bytes32(uint256(123));
    VeilFlapGate gate;
    DemoToken token;
    MockFlapPortal portal;
    uint64 closeCommit;
    uint64 closeReveal;
    event MockPoolLaunched(
        address indexed gate, address indexed token, address indexed receiver, uint256 soldLots, uint256 quote
    );

    function setUp() public {
        gate = new VeilFlapGate();
        token = new DemoToken(1000 * LOT);
        portal = new MockFlapPortal();
        token.approve(address(gate), type(uint256).max);
        closeCommit = uint64(block.timestamp + 100);
        closeReveal = closeCommit + 100;
        _launch(address(portal), R, 5, 3);
        vm.deal(A, D * 10);
        vm.deal(B, D * 10);
        vm.deal(C, D * 10);
    }

    function _launch(address adapter, address receiver, uint256 supply, uint256 cap) private returns (uint256) {
        return gate.createLaunch(
            VeilFlapGate.Config(address(token), adapter, receiver, closeCommit, closeReveal, D, FLOOR, supply, cap, LOT)
        );
    }

    function _commit(uint256 id, address who, uint256 price, uint256 qty, address to) private returns (bytes32 hash) {
        hash = keccak256(abi.encode(id, price, qty, SALT, to, who, block.chainid, address(gate)));
        vm.prank(who);
        gate.commit{value: D}(id, hash);
    }

    function _reveal(uint256 id, address who, uint256 price, uint256 qty, address to) private {
        vm.prank(who);
        gate.reveal(id, price, qty, SALT, to);
    }

    function _fill(uint256 id, address who) private view returns (uint256 f) {
        (,,,,,, f) = gate.bids(id, who);
    }

    function _settle(uint256 id) private returns (uint256 p, uint256 sold, uint256 raised) {
        (p, sold, raised) = gate.quoteClearing(id);
        gate.settle(id, p);
    }

    function testUniformDepositAndOneCommit() public {
        vm.expectRevert(VeilFlapGate.InvalidDeposit.selector);
        vm.prank(A);
        gate.commit{value: D - 1}(1, SALT);
        vm.expectRevert(VeilFlapGate.InvalidDeposit.selector);
        vm.prank(A);
        gate.commit{value: D + 1}(1, SALT);
        vm.expectRevert(VeilFlapGate.InvalidCommitment.selector);
        vm.prank(A);
        gate.commit{value: D}(1, bytes32(0));
        _commit(1, A, P, 2, STEALTH);
        vm.expectRevert(VeilFlapGate.DuplicateCommit.selector);
        vm.prank(A);
        gate.commit{value: D}(1, SALT);
        assert(address(gate).balance == D);
    }

    function testWrongPreimageCopiedCommitAndReplayFail() public {
        bytes32 hash = _commit(1, A, P, 2, STEALTH);
        assert(hash == keccak256(abi.encode(uint256(1), P, uint256(2), SALT, STEALTH, A, block.chainid, address(gate))));
        vm.prank(B);
        gate.commit{value: D}(1, hash);
        vm.warp(closeCommit);
        vm.expectRevert(VeilFlapGate.InvalidCommitment.selector);
        _reveal(1, A, P, 1, STEALTH);
        vm.expectRevert(VeilFlapGate.InvalidCommitment.selector);
        _reveal(1, B, P, 2, STEALTH);
        _reveal(1, A, P, 2, STEALTH);
        vm.expectRevert(VeilFlapGate.InvalidCommitment.selector);
        _reveal(1, A, P, 2, STEALTH);
        uint256 network = block.chainid;
        vm.chainId(network + 1);
        assert(hash != gate.commitmentFor(1, A, P, 2, SALT, STEALTH));
        assert(hash != new VeilFlapGate().commitmentFor(1, A, P, 2, SALT, STEALTH));
    }

    function testRevealValidationAndAntiWhaleCap() public {
        uint256 id2 = _launch(address(0), R, 5, 3);
        _commit(1, A, P, 4, STEALTH);
        _commit(1, B, type(uint256).max, 2, STEALTH);
        _commit(1, C, FLOOR - 1, 1, STEALTH);
        _commit(id2, A, P, 1, address(0));
        _commit(id2, B, P, 0, STEALTH);
        _commit(id2, C, P, 1, address(gate));
        vm.warp(closeCommit);
        vm.expectRevert(VeilFlapGate.InvalidBid.selector);
        _reveal(1, A, P, 4, STEALTH);
        vm.expectRevert(VeilFlapGate.InvalidBid.selector);
        _reveal(1, B, type(uint256).max, 2, STEALTH);
        vm.expectRevert(VeilFlapGate.InvalidBid.selector);
        _reveal(1, C, FLOOR - 1, 1, STEALTH);
        vm.expectRevert(VeilFlapGate.InvalidBid.selector);
        _reveal(id2, A, P, 1, address(0));
        vm.expectRevert(VeilFlapGate.InvalidBid.selector);
        _reveal(id2, B, P, 0, STEALTH);
        vm.expectRevert(VeilFlapGate.InvalidBid.selector);
        _reveal(id2, C, P, 1, address(gate));
    }

    function testOrderIndependentClearingWithMarginalTie() public {
        uint256 id2 = _launch(address(0), R, 5, 3);
        for (uint256 id = 1; id <= id2; ++id) {
            _commit(id, C, P, 3, C);
            _commit(id, B, P, 3, B);
            _commit(id, A, P + 1, 3, A);
        }
        vm.warp(closeCommit);
        _reveal(1, C, P, 3, C);
        _reveal(1, B, P, 3, B);
        _reveal(1, A, P + 1, 3, A);
        _reveal(id2, A, P + 1, 3, A);
        _reveal(id2, B, P, 3, B);
        _reveal(id2, C, P, 3, C);
        vm.warp(closeReveal);
        vm.expectRevert(abi.encodeWithSelector(VeilFlapGate.WrongClearingPrice.selector, P));
        gate.settle(1, FLOOR);
        for (uint256 id = 1; id <= id2; ++id) {
            (uint256 price, uint256 sold, uint256 raised) = _settle(id);
            assert(price == P && sold == 5 && raised == 5 * P);
            assert(_fill(id, A) == 3 && _fill(id, B) == 2 && _fill(id, C) == 0);
        }
        gate.claim(1, C);
        assert(C.balance == 9 * D);
    }

    function testStealthDeliveryExactRefundReclaimAndGraduation() public {
        _commit(1, A, P + 1, 3, STEALTH);
        _commit(1, B, P, 3, B);
        _commit(1, C, P, 3, C);
        vm.warp(closeCommit);
        _reveal(1, A, P + 1, 3, STEALTH);
        _reveal(1, B, P, 3, B);
        vm.warp(closeReveal);
        (,, uint256 raised) = _settle(1);
        vm.expectEmit(true, true, true, true, address(portal));
        emit MockPoolLaunched(address(gate), address(token), R, 5, raised);
        gate.graduate(1);
        gate.claim(1, A);
        gate.claim(1, B);
        vm.prank(C);
        gate.reclaimUnrevealed(1);
        assert(token.balanceOf(STEALTH) == 3 * LOT && token.balanceOf(A) == 0 && token.balanceOf(B) == 2 * LOT);
        assert(A.balance == 10 * D - 3 * P && B.balance == 10 * D - 2 * P && C.balance == 10 * D);
        assert(R.balance == raised && raised + A.balance + B.balance + C.balance - 27 * D == 3 * D);
        assert(address(gate).balance == 0 && token.balanceOf(address(gate)) == 0);
        vm.expectRevert(VeilFlapGate.NotClaimable.selector);
        gate.claim(1, A);
        vm.expectRevert(VeilFlapGate.NotClaimable.selector);
        vm.prank(C);
        gate.reclaimUnrevealed(1);
        vm.expectRevert(VeilFlapGate.NothingToRelease.selector);
        gate.graduate(1);
    }

    function testPhaseBoundariesEmptySettlementAndUnsoldWithdrawal() public {
        vm.expectRevert(VeilFlapGate.WrongPhase.selector);
        _reveal(1, A, P, 1, STEALTH);
        _commit(1, A, P, 1, STEALTH);
        vm.warp(closeCommit);
        vm.expectRevert(VeilFlapGate.WrongPhase.selector);
        _commit(1, B, P, 1, B);
        vm.expectRevert(VeilFlapGate.WrongPhase.selector);
        gate.settle(1, FLOOR);
        vm.warp(closeReveal);
        vm.expectRevert(VeilFlapGate.WrongPhase.selector);
        _reveal(1, A, P, 1, STEALTH);
        (uint256 p, uint256 sold, uint256 quote) = _settle(1);
        assert(p == FLOOR && sold == 0 && quote == 0);
        vm.expectRevert(Ownable.Unauthorized.selector);
        gate.withdrawUnsold(1, R);
        vm.prank(R);
        gate.withdrawUnsold(1, R);
        vm.prank(A);
        gate.reclaimUnrevealed(1);
        assert(token.balanceOf(R) == 5 * LOT && address(gate).balance == 0);
    }

    function testRejectingReceiverCannotFreezeRefundsAndCanRedirect() public {
        address rejector = address(new RejectQuote());
        vm.deal(rejector, D);
        uint256 id = _launch(address(portal), rejector, 5, 3);
        _commit(id, rejector, P, 2, STEALTH);
        vm.warp(closeCommit);
        _reveal(id, rejector, P, 2, STEALTH);
        vm.warp(closeReveal);
        (uint256 p,,) = _settle(id);
        assert(p == FLOOR);
        vm.expectRevert(abi.encodeWithSignature("Error(string)", "receiver failed"));
        gate.graduate(id);
        vm.expectRevert(VeilFlapGate.TransferFailed.selector);
        gate.claim(id, rejector);
        assert(token.balanceOf(STEALTH) == 0);
        vm.prank(rejector);
        gate.claimTo(id, payable(A));
        assert(token.balanceOf(STEALTH) == 2 * LOT && A.balance == 11 * D - 2 * FLOOR);
        vm.expectRevert(VeilFlapGate.WrongPhase.selector);
        vm.prank(rejector);
        gate.withdrawEscrow(id, payable(R));
        vm.warp(uint256(closeReveal) + gate.GRADUATION_GRACE());
        vm.prank(rejector);
        gate.withdrawEscrow(id, payable(R));
        assert(R.balance == 2 * FLOOR && address(gate).balance == 0);
    }

    function testEscrowCannotSpendOtherLaunchDeposits() public {
        uint256 id = _launch(address(0), C, 5, 3);
        _commit(1, A, P, 2, STEALTH);
        _commit(id, B, P, 2, B);
        vm.warp(closeCommit);
        _reveal(1, A, P, 2, STEALTH);
        vm.warp(closeReveal);
        _settle(1);
        gate.graduate(1);
        gate.claim(1, A);
        assert(address(gate).balance == D && token.balanceOf(address(gate)) == 8 * LOT);
        vm.expectRevert(VeilFlapGate.WrongPhase.selector);
        vm.prank(B);
        gate.reclaimUnrevealed(id);
        _settle(id);
        vm.prank(B);
        gate.reclaimUnrevealedTo(id, payable(R));
        assert(address(gate).balance == 0 && R.balance == D + 2 * FLOOR);
        vm.prank(C);
        gate.withdrawUnsold(id, C);
        assert(token.balanceOf(C) == 5 * LOT && token.balanceOf(address(gate)) == 3 * LOT);
    }

    function testWorstOrderSixtyFourBidderSettlement() public {
        uint256 id = _launch(address(0), R, 64, 1);
        for (uint160 i = 1; i <= 64; ++i) {
            address bidder = address(1000 + i);
            vm.deal(bidder, D);
            _commit(id, bidder, FLOOR + i, 1, bidder);
        }
        vm.expectRevert(VeilFlapGate.AuctionFull.selector);
        _commit(id, A, FLOOR, 1, A);
        vm.warp(closeCommit);
        for (uint160 i = 1; i <= 64; ++i) {
            _reveal(id, address(1000 + i), FLOOR + i, 1, address(1000 + i));
        }
        vm.warp(closeReveal);
        uint256 beforeGas = gasleft();
        gate.settle(id, FLOOR + 1);
        assert(beforeGas - gasleft() < 5_000_000);
        (, uint256 sold, uint256 raised) = gate.quoteClearing(id);
        assert(sold == 64 && raised == 64 * (FLOOR + 1));
    }

    function testFuzzPoolConservation(uint96 a, uint96 b, uint16 q1, uint16 q2, uint16 supply) public {
        uint256 qty1 = 1 + uint256(q1) % 3;
        uint256 qty2 = 1 + uint256(q2) % 3;
        uint256 price1 = FLOOR + uint256(a) % (D / qty1 - FLOOR + 1);
        uint256 price2 = FLOOR + uint256(b) % (D / qty2 - FLOOR + 1);
        uint256 supplyLots = 3 + supply % 4;
        uint256 id = _launch(address(0), R, supplyLots, 3);
        _commit(id, A, price1, qty1, STEALTH);
        _commit(id, B, price2, qty2, B);
        vm.warp(closeCommit);
        _reveal(id, A, price1, qty1, STEALTH);
        _reveal(id, B, price2, qty2, B);
        vm.warp(closeReveal);
        (uint256 p, uint256 sold, uint256 raised) = _settle(id);
        uint256 fa = _fill(id, A);
        uint256 fb = _fill(id, B);
        assert(fa + fb == sold && sold <= supplyLots && fa <= qty1 && fb <= qty2);
        assert((fa == 0 || p <= price1) && (fb == 0 || p <= price2));
        gate.claim(id, A);
        gate.claim(id, B);
        uint256 refunds = A.balance + B.balance - 18 * D;
        assert(refunds + raised == 2 * D && address(gate).balance == raised);
        gate.graduate(id);
        assert(address(gate).balance == 0 && R.balance == raised);
    }
}
