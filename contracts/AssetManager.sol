// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "@openzeppelin/contracts/token/ERC721/IERC721.sol";
import "@openzeppelin/contracts/access/Ownable.sol";
import "@openzeppelin/contracts/security/ReentrancyGuard.sol";
import "@openzeppelin/contracts/proxy/Clones.sol";
import "./interfaces/IFractionalShareToken.sol";

/// @title AssetManager
/// @notice Locks a single Asset NFT (ERC-721) and fractionalizes it by deploying a dedicated,
///         standards-compliant ERC-20 share token (FractionalShareToken) for that property via
///         a minimal-proxy clone (EIP-1167), as illustrated in Figure 7 of the manuscript.
/// @dev This is a revised design relative to the initial internal-ledger implementation. Each
///      tokenized property now has its own genuine ERC-20 token contract (rather than a shared
///      internal balance mapping inside AssetManager), which:
///      (a) correctly matches the manuscript's description of an ERC-20-based fractionalization
///          mechanism instead of only being "ERC-20-style";
///      (b) gives each property's shares independent wallet/exchange compatibility;
///      (c) via FractionalShareToken's ERC20Votes extension, provides snapshot-based governance
///          weight, eliminating the "transfer-then-revote" double-voting vulnerability that
///          existed in the previous live-balance-based design;
///      (d) via FractionalShareToken's pull-payment claimRent(), eliminates the push-payment
///          denial-of-service risk of the previous distributeRent() implementation.
///      Clone deployment (rather than one full contract deployment per property) keeps the
///      marginal gas cost of tokenizing an additional property low and roughly constant.
contract AssetManager is Ownable, ReentrancyGuard {
    IERC721 public immutable assetNFT;
    address public immutable shareTokenImplementation;

    mapping(uint256 => address) public shareTokenOf; // tokenId => FractionalShareToken clone
    mapping(uint256 => uint256) public taxBpsOf; // tokenId => tax rate in basis points (0-10000)
    uint256 public pendingTax; // accumulated tax owed to the Government, pulled via claimTax()

    event Fractionalized(uint256 indexed tokenId, address indexed shareToken, uint256 totalShares);
    event Redeemed(uint256 indexed tokenId, address indexed redeemer);
    event RentDistributed(uint256 indexed tokenId, uint256 totalRent, uint256 taxAmount);
    event TaxRateUpdated(uint256 indexed tokenId, uint256 oldBps, uint256 newBps);
    event TaxClaimed(address indexed government, uint256 amount);

    constructor(address assetNFTAddress, address shareTokenImplementationAddress) {
        require(assetNFTAddress != address(0), "AssetManager: zero asset NFT address");
        require(
            shareTokenImplementationAddress != address(0),
            "AssetManager: zero share token implementation address"
        );
        assetNFT = IERC721(assetNFTAddress);
        shareTokenImplementation = shareTokenImplementationAddress;
    }

    /// @notice Locks the Asset NFT in this contract and deploys a dedicated ERC-20 share-token
    ///         clone for it, minting `amounts[i]` shares to each `initialHolders[i]`. Mirrors
    ///         "Use AssetManager to fractionalize NFT" (Figure 2) followed by the batch
    ///         assignment shown in Figure 3, combined into a single atomic call so that the
    ///         asset is never left in a fractionalized-but-undistributed intermediate state.
    function fractionalize(
        uint256 tokenId,
        address[] calldata initialHolders,
        uint256[] calldata amounts,
        string calldata symbol
    ) external onlyOwner nonReentrant returns (address shareToken) {
        require(shareTokenOf[tokenId] == address(0), "AssetManager: already fractionalized");
        require(initialHolders.length > 0, "AssetManager: no holders provided");
        require(initialHolders.length == amounts.length, "AssetManager: length mismatch");

        uint256 total = 0;
        for (uint256 i = 0; i < amounts.length; i++) {
            total += amounts[i];
        }
        require(total > 0, "AssetManager: total shares must be > 0");

        assetNFT.transferFrom(assetNFT.ownerOf(tokenId), address(this), tokenId);

        shareToken = Clones.clone(shareTokenImplementation);
        shareTokenOf[tokenId] = shareToken;
        taxBpsOf[tokenId] = 1000; // default 10%, adjustable via setTaxRate

        IFractionalShareToken(shareToken).initialize(
            string(abi.encodePacked("F-NFT Shares #", _toString(tokenId))),
            symbol,
            tokenId,
            address(this),
            initialHolders,
            amounts
        );

        emit Fractionalized(tokenId, shareToken, total);
    }

    /// @notice Updates the tax withholding rate applied to future rent deposits for a given
    ///         asset. Restricted to the Government actor (contract owner), directly addressing
    ///         the review finding that the previous design allowed the rent-paying tenant to
    ///         choose their own tax rate.
    function setTaxRate(uint256 tokenId, uint256 newBps) external onlyOwner {
        require(shareTokenOf[tokenId] != address(0), "AssetManager: not fractionalized");
        require(newBps <= 10000, "AssetManager: invalid tax rate");
        uint256 old = taxBpsOf[tokenId];
        taxBpsOf[tokenId] = newBps;
        emit TaxRateUpdated(tokenId, old, newBps);
    }

    /// @notice Accepts a rental payment, withholds tax at the asset's configured rate, and
    ///         deposits the remainder into the property's share token for holders to claim
    ///         proportionally via claimRent(). Mirrors Figure 5. The tax portion is credited
    ///         to an internal `pendingTax` accumulator rather than sent directly to the
    ///         Government, so that a Government address which is a contract that rejects ETH
    ///         (or is temporarily unable to receive it) cannot block rent distribution --
    ///         mirroring the same pull-payment fix already applied to holder distributions.
    function distributeRent(uint256 tokenId) external payable nonReentrant {
        address shareToken = shareTokenOf[tokenId];
        require(shareToken != address(0), "AssetManager: not fractionalized");
        require(msg.value > 0, "AssetManager: no rent sent");

        uint256 taxAmount = (msg.value * taxBpsOf[tokenId]) / 10000;
        uint256 net = msg.value - taxAmount;

        if (taxAmount > 0) {
            pendingTax += taxAmount;
        }
        if (net > 0) {
            IFractionalShareToken(shareToken).depositRent{value: net}();
        }

        emit RentDistributed(tokenId, msg.value, taxAmount);
    }

    /// @notice Lets the Government (contract owner) pull accumulated tax revenue. Replaces
    ///         the previous synchronous push-transfer to owner() inside distributeRent, which
    ///         would have reverted (blocking rent distribution for every asset) if the
    ///         Government address were ever a contract unable to receive ETH.
    function claimTax() external onlyOwner nonReentrant {
        uint256 amount = pendingTax;
        require(amount > 0, "AssetManager: nothing to claim");
        pendingTax = 0;
        (bool sent, ) = payable(owner()).call{value: amount}("");
        require(sent, "AssetManager: tax claim transfer failed");
        emit TaxClaimed(owner(), amount);
    }

    /// @notice Redeems the underlying Asset NFT once the caller holds 100% of its fractional
    ///         shares. The caller must first approve this contract to burn their shares
    ///         (`shareToken.approve(assetManager, totalSupply)`), following the standard
    ///         ERC-20 approve-then-act pattern. Clears the tokenId => shareToken mapping so
    ///         that any future re-fractionalization deploys a brand-new clone with fresh
    ///         storage, avoiding stale-holder-list carryover from a previous ownership cycle.
    function redeemNFT(uint256 tokenId) external nonReentrant {
        address shareToken = shareTokenOf[tokenId];
        require(shareToken != address(0), "AssetManager: not fractionalized");

        IFractionalShareToken token = IFractionalShareToken(shareToken);
        uint256 supply = token.totalSupply();
        require(supply > 0, "AssetManager: no shares outstanding");
        require(token.balanceOf(msg.sender) == supply, "AssetManager: caller does not own all shares");

        token.burnFrom(msg.sender, supply);
        delete shareTokenOf[tokenId];

        assetNFT.transferFrom(address(this), msg.sender, tokenId);

        emit Redeemed(tokenId, msg.sender);
    }

    function _toString(uint256 value) internal pure returns (string memory) {
        if (value == 0) return "0";
        uint256 temp = value;
        uint256 digits;
        while (temp != 0) {
            digits++;
            temp /= 10;
        }
        bytes memory buffer = new bytes(digits);
        while (value != 0) {
            digits -= 1;
            buffer[digits] = bytes1(uint8(48 + (value % 10)));
            value /= 10;
        }
        return string(buffer);
    }
}
