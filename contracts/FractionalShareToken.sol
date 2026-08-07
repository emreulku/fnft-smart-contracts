// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "@openzeppelin/contracts-upgradeable/token/ERC20/extensions/ERC20VotesUpgradeable.sol";
import "@openzeppelin/contracts-upgradeable/access/OwnableUpgradeable.sol";
import "@openzeppelin/contracts-upgradeable/security/ReentrancyGuardUpgradeable.sol";

/// @title FractionalShareToken
/// @notice Represents fractional ownership of one property.
/// @dev Supports ERC-20 transfers, vote checkpoints, and pull-based rent claims.
contract FractionalShareToken is
    Initializable,
    ERC20VotesUpgradeable,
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

    /// @notice Initializes a new share-token clone.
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
        __Ownable_init();
        __ReentrancyGuard_init();

        _transferOwnership(assetManager_);
        tokenId = tokenId_;

        require(initialHolders.length == amounts.length, "FractionalShareToken: length mismatch");
        for (uint256 i = 0; i < initialHolders.length; i++) {
            _mint(initialHolders[i], amounts[i]);
        }
    }

    /// @notice Deposits net rent for proportional holder claims.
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

    /// @notice Transfers all claimable rent to the caller.
    function claimRent() external nonReentrant {
        _settle(msg.sender);
        uint256 amount = pendingRent[msg.sender];
        require(amount > 0, "FractionalShareToken: nothing to claim");
        pendingRent[msg.sender] = 0;
        (bool sent, ) = payable(msg.sender).call{value: amount}("");
        require(sent, "FractionalShareToken: claim transfer failed");
        emit RentClaimed(msg.sender, amount);
    }

    /// @notice Burns approved shares during redemption.
    /// @dev Only AssetManager can call this function.
    function burnFrom(address account, uint256 amount) external onlyOwner {
        _spendAllowance(account, _msgSender(), amount);
        _burn(account, amount);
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
        override(ERC20VotesUpgradeable)
    {
        super._afterTokenTransfer(from, to, amount);
        if (to != address(0) && delegates(to) == address(0)) {
            _delegate(to, to);
        }
    }

    function _mint(address to, uint256 amount) internal override(ERC20VotesUpgradeable) {
        super._mint(to, amount);
    }

    function _burn(address account, uint256 amount) internal override(ERC20VotesUpgradeable) {
        super._burn(account, amount);
    }
}
