// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "@openzeppelin/contracts/token/ERC721/ERC721.sol";
import "@openzeppelin/contracts/access/Ownable.sol";

/// @title Asset
/// @notice Represents a single real-estate property as a unique, non-fungible token.
/// @dev Implements the ERC-721 standard, as illustrated in Figure 6 (Class diagram of
///      Asset Smart Contract) of the accompanying manuscript. Deployment and minting are
///      restricted to the Government actor (the contract owner), consistent with Section 3.7.1.
contract Asset is ERC721, Ownable {
    /// @dev GPS coordinates and off-chain metadata reference for each minted property.
    struct PropertyInfo {
        string apartmentId;
        int256 latitudeE6; // latitude * 1e6, stored as integer to avoid floating point on-chain
        int256 longitudeE6; // longitude * 1e6
        bool exists;
    }

    mapping(uint256 => PropertyInfo) private _properties;

    event AssetMinted(address indexed to, uint256 indexed tokenId, string apartmentId);

    constructor() ERC721("RealEstateAsset", "REA") {}

    /// @notice Mints a new real-estate NFT representing a physical property.
    /// @dev Corresponds to the "Mint Asset NFT" interaction in Figure 2 of the manuscript.
    function mint(
        address to,
        uint256 tokenId,
        string calldata apartmentId,
        int256 latitudeE6,
        int256 longitudeE6
    ) external onlyOwner {
        require(!_properties[tokenId].exists, "Asset: tokenId already minted");
        _safeMint(to, tokenId);
        _properties[tokenId] = PropertyInfo(apartmentId, latitudeE6, longitudeE6, true);
        emit AssetMinted(to, tokenId, apartmentId);
    }

    function propertyInfo(uint256 tokenId) external view returns (PropertyInfo memory) {
        require(_properties[tokenId].exists, "Asset: unknown tokenId");
        return _properties[tokenId];
    }
}
