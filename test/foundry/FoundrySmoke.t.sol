// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "../../contracts/Asset.sol";
import "../../contracts/AssetManager.sol";
import "../../contracts/Election.sol";
import "../../contracts/FractionalShareToken.sol";

interface Vm {
    function getCode(string calldata artifactPath) external returns (bytes memory creationCode);
}

/// @notice Dependency-free Foundry smoke test for the Hardhat contract suite.
/// @dev Uses Solidity require assertions so forge-std is not required at the
///      compatibility gate. Stateful handlers will be added after this passes.
contract FoundrySmokeTest {
    Vm private constant vm = Vm(address(uint160(uint256(keccak256("hevm cheat code")))));

    function _deploy(bytes memory creationCode) private returns (address deployed) {
        assembly {
            deployed := create(0, add(creationCode, 0x20), mload(creationCode))
        }
        require(deployed != address(0), "smoke: deployment failed");
    }

    /// @dev Same reason as the invariant test contracts: Asset.mint() uses _safeMint,
    ///      which needs this contract to be able to receive the NFT it mints to itself.
    function onERC721Received(address, address, uint256, bytes calldata) external pure returns (bytes4) {
        return 0x150b7a02;
    }

    function testCloneFractionalizationAndCustody() public {
        Asset asset = Asset(_deploy(vm.getCode("contracts/Asset.sol:Asset")));
        FractionalShareToken implementation = FractionalShareToken(
            _deploy(vm.getCode("contracts/FractionalShareToken.sol:FractionalShareToken"))
        );
        AssetManager manager = AssetManager(
            _deploy(
                abi.encodePacked(
                    vm.getCode("contracts/AssetManager.sol:AssetManager"),
                    abi.encode(address(asset), address(implementation))
                )
            )
        );
        Election election = Election(
            _deploy(
                abi.encodePacked(
                    vm.getCode("contracts/Election.sol:Election"),
                    abi.encode(address(manager))
                )
            )
        );

        uint256 tokenId = 1;
        asset.mint(address(this), tokenId, "APT-101", 0, 0);
        asset.approve(address(manager), tokenId);

        address[] memory holders = new address[](1);
        holders[0] = address(this);
        uint256[] memory amounts = new uint256[](1);
        amounts[0] = 1_000;

        address clone = manager.fractionalize(tokenId, holders, amounts, "FNFT");
        FractionalShareToken shares = FractionalShareToken(clone);

        require(clone != address(0), "smoke: zero clone");
        require(manager.shareTokenOf(tokenId) == clone, "smoke: mapping mismatch");
        require(asset.ownerOf(tokenId) == address(manager), "smoke: custody mismatch");
        require(shares.totalSupply() == 1_000, "smoke: supply mismatch");
        require(shares.balanceOf(address(this)) == 1_000, "smoke: allocation mismatch");
        require(address(election.assetManager()) == address(manager), "smoke: election mismatch");
    }
}
