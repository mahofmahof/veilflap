// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {IFlapPortal} from "./IFlapPortal.sol";

interface IAuctionToken {
    function balanceOf(address account) external view returns (uint256);
    function transfer(address to, uint256 amount) external returns (bool);
    function transferFrom(address from, address to, uint256 amount) external returns (bool);
}

abstract contract Ownable {
    error Unauthorized();
    event OwnershipTransferred(address indexed previousOwner, address indexed newOwner);
    address public owner;

    constructor() {
        owner = msg.sender;
        emit OwnershipTransferred(address(0), msg.sender);
    }

    modifier onlyOwner() {
        if (msg.sender != owner) revert Unauthorized();
        _;
    }

    function transferOwnership(address next) external onlyOwner {
        if (next == address(0)) revert Unauthorized();
        emit OwnershipTransferred(owner, next);
        owner = next;
    }
}

abstract contract ReentrancyGuard {
    error ReentrantCall();
    uint256 private lock = 1;

    modifier nonReentrant() {
        if (lock != 1) revert ReentrantCall();
        lock = 2;
        _;
        lock = 1;
    }
}

contract VeilFlapGate is Ownable, ReentrancyGuard {
    address public constant FLAP_POOL_LAUNCH_PORTAL = 0x000042108465206185A077Edc3F3fd2b49060000;
    address public constant FLAP_VAULT_PORTAL_TESTNET = 0x027e3704fC5C16522e9393d04C60A3ac5c0d775f;
    address public constant FLAP_TOKEN_LOCKER = 0x0000A8B6741441BB4Ba0DFE313a2bc7b2Cf10000;
    address public constant FLAP_TOKEN_REGISTRY = 0x0000e9f9F5e469f0EEC27F192B4DdDE04D4c0000;
    uint256 public constant MAX_COMMITMENTS = 64;
    uint256 public constant GRADUATION_GRACE = 7 days;

    enum Phase {
        Commit,
        Reveal,
        Settlement,
        Claim
    }

    struct Config {
        address token;
        address adapter; // zero = quote escrow; otherwise must speak IFlapPortal
        address liquidityReceiver;
        uint64 commitDeadline;
        uint64 revealDeadline;
        uint256 uniformDeposit;
        uint256 minPrice;
        uint256 totalSupply; // lots, not raw ERC20 units
        uint256 maxAllocationPerWallet;
        uint256 unitsPerLot; // raw ERC20 units per lot
    }

    struct Launch {
        Config config;
        bool settled;
        bool quoteReleased;
        bool unsoldWithdrawn;
        uint256 clearingPrice;
        uint256 sold;
        uint256 totalRaised;
        address[] bidders;
        address[] revealed;
    }

    struct Bid {
        bytes32 commitment;
        bool revealed;
        bool claimed;
        uint256 bidPrice;
        uint256 quantity;
        address stealthRecipient;
        uint256 filledQty;
    }

    error InvalidConfig();
    error UnknownLaunch();
    error WrongPhase();
    error InvalidDeposit();
    error InvalidCommitment();
    error DuplicateCommit();
    error AuctionFull();
    error InvalidBid();
    error WrongClearingPrice(uint256 expected);
    error NotClaimable();
    error NothingToRelease();
    error TransferFailed();

    event LaunchCreated(uint256 indexed launchId, address indexed token, address indexed adapter);
    event Committed(uint256 indexed launchId, address indexed bidder, bytes32 commitment);
    event Revealed(
        uint256 indexed launchId, address indexed bidder, uint256 price, uint256 quantity, address recipient
    );
    event Settled(uint256 indexed launchId, uint256 clearingPrice, uint256 sold, uint256 totalRaised);
    event Claimed(
        uint256 indexed launchId, address indexed bidder, address indexed recipient, uint256 filled, uint256 refund
    );
    event UnrevealedReclaimed(uint256 indexed launchId, address indexed bidder, uint256 refund);
    event QuoteReleased(uint256 indexed launchId, address indexed destination, uint256 quote, bool viaAdapter);
    event UnsoldWithdrawn(uint256 indexed launchId, uint256 lots);

    uint256 public launchCount;
    mapping(uint256 => Launch) private launches;
    mapping(uint256 => mapping(address => Bid)) public bids;

    function createLaunch(Config calldata c) external onlyOwner nonReentrant returns (uint256 id) {
        if (
            c.token.code.length == 0 || c.liquidityReceiver == address(0) || c.liquidityReceiver == address(this)
                || (c.adapter != address(0) && (c.adapter.code.length == 0 || c.adapter == FLAP_POOL_LAUNCH_PORTAL))
                || c.commitDeadline <= block.timestamp || c.revealDeadline <= c.commitDeadline || c.minPrice == 0
                || c.uniformDeposit < c.minPrice || c.uniformDeposit > type(uint256).max / MAX_COMMITMENTS
                || c.maxAllocationPerWallet == 0 || c.maxAllocationPerWallet > c.totalSupply || c.unitsPerLot == 0
                || c.totalSupply > type(uint256).max / c.unitsPerLot
        ) revert InvalidConfig();
        id = ++launchCount;
        launches[id].config = c;
        uint256 inventory = c.totalSupply * c.unitsPerLot;
        uint256 beforeBalance = IAuctionToken(c.token).balanceOf(address(this));
        _tokenCall(c.token, abi.encodeCall(IAuctionToken.transferFrom, (msg.sender, address(this), inventory)));
        if (IAuctionToken(c.token).balanceOf(address(this)) - beforeBalance != inventory) revert TransferFailed();
        emit LaunchCreated(id, c.token, c.adapter);
    }

    function phase(uint256 id) external view returns (Phase) {
        return _phase(_launch(id));
    }

    function launchConfig(uint256 id) external view returns (Config memory) {
        return _launch(id).config;
    }

    function launchStatus(uint256 id)
        external
        view
        returns (
            Phase current,
            uint256 commits,
            uint256 reveals,
            uint256 price,
            uint256 sold,
            uint256 raised,
            bool quoteReleased
        )
    {
        Launch storage l = _launch(id);
        return (_phase(l), l.bidders.length, l.revealed.length, l.clearingPrice, l.sold, l.totalRaised, l.quoteReleased);
    }

    function commitmentFor(
        uint256 id,
        address bidder,
        uint256 bidPrice,
        uint256 quantity,
        bytes32 salt,
        address recipient
    ) public view returns (bytes32) {
        return keccak256(abi.encode(id, bidPrice, quantity, salt, recipient, bidder, block.chainid, address(this)));
    }

    function commit(uint256 id, bytes32 commitment) external payable {
        Launch storage l = _launch(id);
        if (_phase(l) != Phase.Commit) revert WrongPhase();
        if (msg.value != l.config.uniformDeposit) revert InvalidDeposit();
        if (commitment == bytes32(0)) revert InvalidCommitment();
        Bid storage b = bids[id][msg.sender];
        if (b.commitment != bytes32(0)) revert DuplicateCommit();
        if (l.bidders.length == MAX_COMMITMENTS) revert AuctionFull();
        b.commitment = commitment;
        l.bidders.push(msg.sender);
        emit Committed(id, msg.sender, commitment);
    }

    function reveal(uint256 id, uint256 bidPrice, uint256 quantity, bytes32 salt, address stealthRecipient) external {
        Launch storage l = _launch(id);
        if (_phase(l) != Phase.Reveal) revert WrongPhase();
        Bid storage b = bids[id][msg.sender];
        if (
            b.revealed || b.commitment == bytes32(0)
                || commitmentFor(id, msg.sender, bidPrice, quantity, salt, stealthRecipient) != b.commitment
        ) {
            revert InvalidCommitment();
        }
        Config storage c = l.config;
        if (
            bidPrice < c.minPrice || quantity == 0 || quantity > c.maxAllocationPerWallet
                || bidPrice > c.uniformDeposit / quantity || stealthRecipient == address(0)
                || stealthRecipient == address(this)
        ) revert InvalidBid();
        b.revealed = true;
        b.bidPrice = bidPrice;
        b.quantity = quantity;
        b.stealthRecipient = stealthRecipient;
        l.revealed.push(msg.sender);
        emit Revealed(id, msg.sender, bidPrice, quantity, stealthRecipient);
    }

    /// @notice Permissionless quote once reveals close. Descending price, ascending numeric address on ties.
    function quoteClearing(uint256 id) external view returns (uint256 price, uint256 sold, uint256 raised) {
        Launch storage l = _launch(id);
        if (l.settled) return (l.clearingPrice, l.sold, l.totalRaised);
        if (_phase(l) != Phase.Settlement) revert WrongPhase();
        (price, sold,,) = _clearing(id, l);
        raised = price * sold;
    }

    /// @notice Permissionless; the supplied price must match the independently computed result.
    function settle(uint256 id, uint256 clearingPrice) external nonReentrant {
        Launch storage l = _launch(id);
        if (_phase(l) != Phase.Settlement) revert WrongPhase();
        (uint256 price, uint256 sold, address[] memory ranked, uint256[] memory fills) = _clearing(id, l);
        if (price != clearingPrice) revert WrongClearingPrice(price);
        for (uint256 i; i < ranked.length; ++i) {
            if (fills[i] != 0) bids[id][ranked[i]].filledQty = fills[i];
        }
        l.settled = true;
        l.clearingPrice = price;
        l.sold = sold;
        l.totalRaised = sold * price;
        emit Settled(id, price, sold, l.totalRaised);
    }

    /// @notice Anyone can trigger delivery; only the bidder can redirect their refund via claimTo.
    function claim(uint256 id, address bidder) external nonReentrant {
        _claim(id, bidder, payable(bidder));
    }

    function claimTo(uint256 id, address payable refundTo) external nonReentrant {
        _claim(id, msg.sender, refundTo);
    }

    function reclaimUnrevealed(uint256 id) external nonReentrant {
        _reclaim(id, payable(msg.sender));
    }

    function reclaimUnrevealedTo(uint256 id, address payable refundTo) external nonReentrant {
        _reclaim(id, refundTo);
    }

    /// @notice Forward only proceeds, independently of claims. The escrow receiver can retry with
    /// a different destination if the adapter fails and the grace period (from reveal close) elapses.
    function graduate(uint256 id) external nonReentrant {
        Launch storage l = _launch(id);
        uint256 quote = _takeQuote(l);
        Config storage c = l.config;
        if (c.adapter == address(0)) {
            _send(payable(c.liquidityReceiver), quote);
            emit QuoteReleased(id, c.liquidityReceiver, quote, false);
        } else {
            // A code-less destination would otherwise accept a call without running a hook.
            if (c.adapter.code.length == 0) revert TransferFailed();
            IFlapPortal(c.adapter).launchPool{value: quote}(c.token, l.sold, quote, c.liquidityReceiver);
            emit QuoteReleased(id, c.adapter, quote, true);
        }
    }

    function withdrawEscrow(uint256 id, address payable to) external nonReentrant {
        Launch storage l = _launch(id);
        Config storage c = l.config;
        if (msg.sender != c.liquidityReceiver) revert Unauthorized();
        if (c.adapter != address(0) && block.timestamp < uint256(c.revealDeadline) + GRADUATION_GRACE) {
            revert WrongPhase();
        }
        uint256 quote = _takeQuote(l);
        _send(to, quote);
        emit QuoteReleased(id, to, quote, false);
    }

    function withdrawUnsold(uint256 id, address to) external nonReentrant {
        Launch storage l = _launch(id);
        Config storage c = l.config;
        if (msg.sender != c.liquidityReceiver) revert Unauthorized();
        if (!l.settled) revert WrongPhase();
        uint256 lots = c.totalSupply - l.sold;
        if (l.unsoldWithdrawn || lots == 0 || to == address(0) || to == address(this)) revert NothingToRelease();
        l.unsoldWithdrawn = true;
        _tokenCall(c.token, abi.encodeCall(IAuctionToken.transfer, (to, lots * c.unitsPerLot)));
        emit UnsoldWithdrawn(id, lots);
    }

    function _claim(uint256 id, address bidder, address payable refundTo) private {
        Launch storage l = _launch(id);
        if (!l.settled) revert WrongPhase();
        Bid storage b = bids[id][bidder];
        if (!b.revealed || b.claimed) revert NotClaimable();
        b.claimed = true;
        uint256 filled = b.filledQty;
        uint256 refund = l.config.uniformDeposit - filled * l.clearingPrice;
        if (filled != 0) {
            _tokenCall(
                l.config.token,
                abi.encodeCall(IAuctionToken.transfer, (b.stealthRecipient, filled * l.config.unitsPerLot))
            );
        }
        _send(refundTo, refund);
        emit Claimed(id, bidder, b.stealthRecipient, filled, refund);
    }

    function _reclaim(uint256 id, address payable refundTo) private {
        Launch storage l = _launch(id);
        if (!l.settled) revert WrongPhase();
        Bid storage b = bids[id][msg.sender];
        if (b.commitment == bytes32(0) || b.revealed || b.claimed) revert NotClaimable();
        b.claimed = true;
        _send(refundTo, l.config.uniformDeposit);
        emit UnrevealedReclaimed(id, msg.sender, l.config.uniformDeposit);
    }

    function _takeQuote(Launch storage l) private returns (uint256 quote) {
        if (!l.settled) revert WrongPhase();
        quote = l.totalRaised;
        if (l.quoteReleased || quote == 0) revert NothingToRelease();
        l.quoteReleased = true;
    }

    function _clearing(uint256 id, Launch storage l)
        private
        view
        returns (uint256 price, uint256 sold, address[] memory ranked, uint256[] memory fills)
    {
        ranked = l.revealed;
        uint256 n = ranked.length;
        // Cache prices in memory so the bounded insertion sort does not repeat storage reads.
        uint256[] memory prices = new uint256[](n);
        for (uint256 i; i < n; ++i) {
            address bidder = ranked[i];
            uint256 bidPrice = bids[id][bidder].bidPrice;
            uint256 j = i;
            while (j > 0 && (prices[j - 1] < bidPrice || (prices[j - 1] == bidPrice && ranked[j - 1] > bidder))) {
                ranked[j] = ranked[j - 1];
                prices[j] = prices[j - 1];
                --j;
            }
            ranked[j] = bidder;
            prices[j] = bidPrice;
        }
        fills = new uint256[](n);
        uint256 remaining = l.config.totalSupply;
        price = l.config.minPrice;
        for (uint256 i; i < n && remaining != 0; ++i) {
            uint256 wanted = bids[id][ranked[i]].quantity;
            uint256 cap = l.config.maxAllocationPerWallet;
            uint256 capped = wanted < cap ? wanted : cap;
            uint256 filled = capped < remaining ? capped : remaining;
            fills[i] = filled;
            remaining -= filled;
            if (remaining == 0) price = prices[i];
        }
        sold = l.config.totalSupply - remaining;
    }

    function _launch(uint256 id) private view returns (Launch storage l) {
        if (id == 0 || id > launchCount) revert UnknownLaunch();
        l = launches[id];
    }

    function _phase(Launch storage l) private view returns (Phase) {
        if (l.settled) return Phase.Claim;
        if (block.timestamp < l.config.commitDeadline) return Phase.Commit;
        if (block.timestamp < l.config.revealDeadline) return Phase.Reveal;
        return Phase.Settlement;
    }

    function _send(address payable to, uint256 amount) private {
        if (to == address(0) || to == address(this)) revert TransferFailed();
        if (amount == 0) return;
        (bool ok,) = to.call{value: amount}("");
        if (!ok) revert TransferFailed();
    }

    function _tokenCall(address token, bytes memory data) private {
        if (token.code.length == 0) revert TransferFailed();
        (bool ok, bytes memory result) = token.call(data);
        if (!ok || (result.length != 0 && (result.length != 32 || !abi.decode(result, (bool))))) {
            revert TransferFailed();
        }
    }
}
