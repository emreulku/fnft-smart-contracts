// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "@openzeppelin/contracts/token/ERC721/IERC721.sol";
import "@openzeppelin/contracts/access/Ownable.sol";
import "@openzeppelin/contracts/security/ReentrancyGuard.sol";
import "@openzeppelin/contracts/proxy/Clones.sol";
import "./interfaces/IFractionalShareToken.sol";

/// @title AssetManager
/// @notice Manages NFT custody and deploys one ERC-20 share token per property.
/// @dev Share tokens use EIP-1167 minimal-proxy clones.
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

    /// @notice Locks an NFT and allocates shares in one atomic transaction.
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

    /// @notice Updates the tax rate for future rent deposits.
    function setTaxRate(uint256 tokenId, uint256 newBps) external onlyOwner {
        require(shareTokenOf[tokenId] != address(0), "AssetManager: not fractionalized");
        require(newBps <= 10000, "AssetManager: invalid tax rate");
        uint256 old = taxBpsOf[tokenId];
        taxBpsOf[tokenId] = newBps;
        emit TaxRateUpdated(tokenId, old, newBps);
    }

    /// @notice Withholds tax and deposits net rent for proportional claims.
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

    /// @notice Lets the contract owner claim accumulated tax.
    function claimTax() external onlyOwner nonReentrant {
        uint256 amount = pendingTax;
        require(amount > 0, "AssetManager: nothing to claim");
        pendingTax = 0;
        (bool sent, ) = payable(owner()).call{value: amount}("");
        require(sent, "AssetManager: tax claim transfer failed");
        emit TaxClaimed(owner(), amount);
    }

    /// @notice Burns the complete approved supply and returns the underlying NFT.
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
