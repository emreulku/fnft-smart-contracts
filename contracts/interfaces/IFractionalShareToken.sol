// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import "@openzeppelin/contracts/governance/utils/IVotes.sol";

/// @title IFractionalShareToken
/// @notice Minimal interface used by AssetManager and Election to interact with
///         FractionalShareToken clones without importing the full upgradeable implementation.
interface IFractionalShareToken is IERC20, IVotes {
    function initialize(
        string memory name_,
        string memory symbol_,
        uint256 tokenId_,
        address assetManager_,
        address[] memory initialHolders,
        uint256[] memory amounts
    ) external;

    function depositRent() external payable;

    function claimableRent(address holder) external view returns (uint256);

    function claimRent() external;

    function burnFrom(address account, uint256 amount) external;
}
