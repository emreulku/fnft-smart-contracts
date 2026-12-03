// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

// NOT RUNTIME-VALIDATED: forge is unavailable in the current execution
// environment. This draft has only been checked with solc 0.8.20. Do not cite
// it as executed evidence until `forge test` succeeds and the run parameters
// and seed are recorded.

import "../../contracts/Asset.sol";
import "../../contracts/AssetManager.sol";
import "../../contracts/FractionalShareToken.sol";

interface VmI2 {
    function getCode(string calldata artifactPath) external returns (bytes memory creationCode);
    function prank(address msgSender) external;
}

/// @notice Closed-actor handler for the DR3 supply-conservation property.
/// @dev The actor set is intentionally fixed and every token transfer remains
///      inside that set, making sum(balanceOf(actor)) a complete supply oracle.
contract I2SupplyHandler {
    VmI2 private constant vm = VmI2(address(uint160(uint256(keccak256("hevm cheat code")))));

    FractionalShareToken public immutable token;
    AssetManager public immutable manager;
    uint256 public immutable tokenId;

    address[3] private _actors;

    uint256 public handlerCalls;
    uint256 public successfulTransfers;
    uint256 public successfulDelegations;
    uint256 public successfulRedemptions;
    uint256 public skippedAfterRedemption;

    constructor(
        FractionalShareToken token_,
        AssetManager manager_,
        uint256 tokenId_,
        address[3] memory actors_
    ) {
        token = token_;
        manager = manager_;
        tokenId = tokenId_;
        _actors = actors_;
    }

    function actors() external view returns (address[3] memory) {
        return _actors;
    }

    function transfer(uint256 fromSeed, uint256 toSeed, uint256 amountSeed) external {
        handlerCalls++;
        if (token.totalSupply() == 0) {
            skippedAfterRedemption++;
            return;
        }

        address from = _actors[fromSeed % _actors.length];
        address to = _actors[toSeed % _actors.length];
        if (from == to) return;

        uint256 balance = token.balanceOf(from);
        if (balance == 0) return;
        uint256 amount = 1 + (amountSeed % balance);

        vm.prank(from);
        token.transfer(to, amount);
        successfulTransfers++;
    }

    function approvedTransfer(
        uint256 ownerSeed,
        uint256 spenderSeed,
        uint256 toSeed,
        uint256 amountSeed
    ) external {
        handlerCalls++;
        if (token.totalSupply() == 0) {
            skippedAfterRedemption++;
            return;
        }

        address owner = _actors[ownerSeed % _actors.length];
        address spender = _actors[spenderSeed % _actors.length];
        address to = _actors[toSeed % _actors.length];
        uint256 balance = token.balanceOf(owner);
        if (balance == 0) return;
        uint256 amount = 1 + (amountSeed % balance);

        vm.prank(owner);
        token.approve(spender, amount);
        vm.prank(spender);
        token.transferFrom(owner, to, amount);
        successfulTransfers++;
    }

    function delegate(uint256 actorSeed, uint256 delegateSeed) external {
        handlerCalls++;
        if (token.totalSupply() == 0) {
            skippedAfterRedemption++;
            return;
        }

        address actor = _actors[actorSeed % _actors.length];
        address delegatee = _actors[delegateSeed % _actors.length];
        vm.prank(actor);
        token.delegate(delegatee);
        successfulDelegations++;
    }

    /// @dev Deliberately makes the full-burn state reachable. This operation is
    ///      a test-harness action, not a claim that real holders can be forced
    ///      to transfer their shares.
    function consolidateAndRedeem(uint256 redeemerSeed) external {
        handlerCalls++;
        if (token.totalSupply() == 0) {
            skippedAfterRedemption++;
            return;
        }

        address redeemer = _actors[redeemerSeed % _actors.length];
        for (uint256 i = 0; i < _actors.length; i++) {
            address actor = _actors[i];
            if (actor == redeemer) continue;
            uint256 balance = token.balanceOf(actor);
            if (balance == 0) continue;
            vm.prank(actor);
            token.transfer(redeemer, balance);
        }

        uint256 supply = token.totalSupply();
        vm.prank(redeemer);
        token.approve(address(manager), supply);
        vm.prank(redeemer);
        manager.redeemNFT(tokenId);
        successfulRedemptions++;
    }
}

/// @notice Checks the DR3 conservation property end to end: supply has to
///         stay whole from the R2-style initial allocation, through ordinary
///         ERC-20 transfers, all the way to the full-supply burn in R9.
contract I2SupplyConservationInvariantTest {
    VmI2 private constant vm = VmI2(address(uint160(uint256(keccak256("hevm cheat code")))));

    uint256 private constant TOKEN_ID = 1;
    uint256 private constant INITIAL_SUPPLY = 1_000;

    Asset private asset;
    AssetManager private manager;
    FractionalShareToken private token;
    I2SupplyHandler private handler;
    address[3] private actors;

    function _deploy(bytes memory creationCode) private returns (address deployed) {
        assembly {
            deployed := create(0, add(creationCode, 0x20), mload(creationCode))
        }
        require(deployed != address(0), "I2: deployment failed");
    }

    /// @dev Lets this contract receive the NFT minted to it in setUp(); Asset.mint()
    ///      uses OpenZeppelin's _safeMint, which checks for this on any contract recipient.
    ///      Needed only so the harness can mint to itself -- not a claim about production code.
    function onERC721Received(address, address, uint256, bytes calldata) external pure returns (bytes4) {
        return 0x150b7a02;
    }

    function setUp() public {
        asset = Asset(_deploy(vm.getCode("contracts/Asset.sol:Asset")));
        FractionalShareToken implementation = FractionalShareToken(
            _deploy(vm.getCode("contracts/FractionalShareToken.sol:FractionalShareToken"))
        );
        manager = AssetManager(
            _deploy(
                abi.encodePacked(
                    vm.getCode("contracts/AssetManager.sol:AssetManager"),
                    abi.encode(address(asset), address(implementation))
                )
            )
        );

        actors = [address(0x1001), address(0x1002), address(0x1003)];
        address[] memory initialHolders = new address[](3);
        uint256[] memory amounts = new uint256[](3);
        for (uint256 i = 0; i < actors.length; i++) {
            initialHolders[i] = actors[i];
        }
        amounts[0] = 500;
        amounts[1] = 300;
        amounts[2] = 200;

        asset.mint(address(this), TOKEN_ID, "APT-101", 0, 0);
        asset.approve(address(manager), TOKEN_ID);
        address clone = manager.fractionalize(TOKEN_ID, initialHolders, amounts, "FNFT");
        token = FractionalShareToken(clone);

        handler = new I2SupplyHandler(token, manager, TOKEN_ID, actors);
    }

    /// @dev Forge reads this getter to restrict invariant calls to the handler.
    function targetContracts() public view returns (address[] memory targets) {
        targets = new address[](1);
        targets[0] = address(handler);
    }

    function invariant_supplyIsConservedOrFullyBurned() public view {
        uint256 supply = token.totalSupply();
        require(supply == INITIAL_SUPPLY || supply == 0, "I2: unexpected total supply");

        uint256 knownBalances;
        for (uint256 i = 0; i < actors.length; i++) {
            knownBalances += token.balanceOf(actors[i]);
        }
        require(knownBalances == supply, "I2: actor balances do not conserve supply");
    }

    function invariant_redemptionIsACompleteBurn() public view {
        if (manager.shareTokenOf(TOKEN_ID) == address(0)) {
            require(token.totalSupply() == 0, "I2: mapping cleared before complete burn");
        }
    }

    function invariant_handlerIsExercised() public view {
        require(handler.handlerCalls() > 0, "I2: handler received no calls");
    }

    /// @dev Coverage guard evaluated after each invariant campaign. It prevents
    ///      a run containing only guarded/no-op calls from being reported as
    ///      meaningful supply-conservation evidence.
    function afterInvariant() public view {
        uint256 successfulActions =
            handler.successfulTransfers() +
            handler.successfulDelegations() +
            handler.successfulRedemptions();
        require(successfulActions > 0, "I2: no state-changing handler action succeeded");
    }
}
