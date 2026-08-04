// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "@openzeppelin/contracts-upgradeable/token/ERC20/extensions/ERC20VotesUpgradeable.sol";
import "@openzeppelin/contracts-upgradeable/token/ERC20/extensions/ERC20BurnableUpgradeable.sol";
import "@openzeppelin/contracts-upgradeable/access/OwnableUpgradeable.sol";
import "@openzeppelin/contracts-upgradeable/security/ReentrancyGuardUpgradeable.sol";

/// @title FractionalShareToken
/// @notice A real, standards-compliant ERC-20 token representing fractional ownership shares
///         of a single tokenized real-estate asset (Figure 7 of the manuscript). One instance
///         of this contract is deployed as a minimal proxy clone (EIP-1167) per property by
///         the AssetManager factory, so that each property's shares are a genuine, independently
///         tradable ERC-20 token (transfer, approve, transferFrom, balanceOf, totalSupply,
///         allowance are all natively supported via inheritance), addressing the terminology
///         mismatch identified during review of the previous internal-ledger implementation.
/// @dev Combines three concerns in a single per-property token:
///      1. ERC-20 fungible share accounting (via OpenZeppelin ERC20Upgradeable).
///      2. Checkpointed voting power (via ERC20VotesUpgradeable / EIP-5805), which gives the
///         Election contract an immutable, historical snapshot of each holder's balance at
///         proposal-creation time. This is the mechanism that prevents the "vote, then
///         transfer shares, then vote again with the same shares" double-voting vulnerability
///         identified during review: governance weight is always read via getPastVotes() at a
///         fixed past block, never via the live, mutable balance.
///      3. A pull-payment ("claim") rental-income distribution mechanism using the standard
///         accumulator-per-share pattern (as used by e.g. Synthetix StakingRewards / MasterChef
///         style contracts), which avoids the push-payment denial-of-service risk of the
///         previous implementation: a single unwilling or reverting recipient can no longer
///         block rent distribution to all other co-owners, and gas cost per deposit is O(1)
///         regardless of the number of holders.
contract FractionalShareToken is
    Initializable,
    ERC20VotesUpgradeable,
    ERC20BurnableUpgradeable,
    OwnableUpgradeable,
    ReentrancyGuardUpgradeable
{
    uint256 public tokenId;

    uint256 private constant ACC_PRECISION = 1e18;
    uint256 public accRentPerShare;
    mapping(address => uint256) public rentDebt;
    mapping(address => uint256) public pendingRent;

    event RentDeposited(uint256 amount, uint256 newAccRentPerShare);
    event RentClaimed(address indexed holder, uint256 amount);

    /// @notice Initializes a freshly cloned share token. Replaces the constructor, since
    ///         minimal-proxy clones share bytecode and cannot run constructor logic per clone.
    function initialize(
        string memory name_,
        string memory symbol_,
        uint256 tokenId_,
        address assetManager_,
        address[] memory initialHolders,
        uint256[] memory amounts
    ) external initializer {
        require(assetManager_ != address(0), "FractionalShareToken: zero asset manager address");
        __ERC20_init(name_, symbol_);
        __ERC20Permit_init(name_);
        __ERC20Votes_init();
        __ERC20Burnable_init();
        __Ownable_init();
        __ReentrancyGuard_init();

        _transferOwnership(assetManager_);
        tokenId = tokenId_;

        require(initialHolders.length == amounts.length, "FractionalShareToken: length mismatch");
        for (uint256 i = 0; i < initialHolders.length; i++) {
            _mint(initialHolders[i], amounts[i]);
        }
    }

    /// @notice Deposits net rental income (after tax withholding, handled by AssetManager) to
    ///         be pulled by fractional holders in proportion to their share balance. Callable
    ///         only by the owning AssetManager contract, mirroring Figure 5's workflow while
    ///         replacing the previous push-based distribution.
    function depositRent() external payable onlyOwner {
        require(msg.value > 0, "FractionalShareToken: no rent sent");
        require(totalSupply() > 0, "FractionalShareToken: no shares outstanding");
        accRentPerShare += (msg.value * ACC_PRECISION) / totalSupply();
        emit RentDeposited(msg.value, accRentPerShare);
    }

    /// @notice Returns the amount of rent currently claimable by `holder`, including both
    ///         already-settled pending rent and rent accrued since their last settlement.
    function claimableRent(address holder) public view returns (uint256) {
        uint256 owed = pendingRent[holder];
        owed += (balanceOf(holder) * (accRentPerShare - rentDebt[holder])) / ACC_PRECISION;
        return owed;
    }

    /// @notice Pulls all currently claimable rent for the caller. Replaces the previous
    ///         push-payment loop; a single holder's inability or unwillingness to receive ETH
    ///         can no longer block distribution to other co-owners.
    function claimRent() external nonReentrant {
        _settle(msg.sender);
        uint256 amount = pendingRent[msg.sender];
        require(amount > 0, "FractionalShareToken: nothing to claim");
        pendingRent[msg.sender] = 0;
        (bool sent, ) = payable(msg.sender).call{value: amount}("");
        require(sent, "FractionalShareToken: claim transfer failed");
        emit RentClaimed(msg.sender, amount);
    }

    /// @dev Settles (freezes) `holder`'s pending rent based on their balance immediately prior
    ///      to any balance-changing operation, then resets their accumulator checkpoint.
    function _settle(address holder) internal {
        if (holder == address(0)) return;
        uint256 owed = (balanceOf(holder) * (accRentPerShare - rentDebt[holder])) / ACC_PRECISION;
        if (owed > 0) {
            pendingRent[holder] += owed;
        }
        rentDebt[holder] = accRentPerShare;
    }

    /// @dev Settles pending rent for both parties using their pre-transfer balances, before the
    ///      standard ERC-20 transfer logic (and vote-power bookkeeping) executes.
    function _beforeTokenTransfer(address from, address to, uint256 amount) internal override {
        super._beforeTokenTransfer(from, to, amount);
        _settle(from);
        _settle(to);
    }

    /// @dev Auto-activates voting-power checkpointing for first-time recipients by
    ///      self-delegating on their behalf. Without this, OpenZeppelin's ERC20Votes would
    ///      require every holder to manually call delegate() before their governance weight is
    ///      tracked -- an easy-to-miss step that would silently break the Election contract's
    ///      snapshot-based vote weighting for any holder who forgot to delegate.
    function _afterTokenTransfer(address from, address to, uint256 amount)
        internal
        override(ERC20Upgradeable, ERC20VotesUpgradeable)
    {
        super._afterTokenTransfer(from, to, amount);
        if (to != address(0) && delegates(to) == address(0)) {
            _delegate(to, to);
        }
    }

    function _mint(address to, uint256 amount) internal override(ERC20Upgradeable, ERC20VotesUpgradeable) {
        super._mint(to, amount);
    }

    function _burn(address account, uint256 amount) internal override(ERC20Upgradeable, ERC20VotesUpgradeable) {
        super._burn(account, amount);
    }
}
