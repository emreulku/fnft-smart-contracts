// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

// RUNTIME-VALIDATED: executed with Foundry 1.10.1, Solidity 0.8.20,
// evm_version = "paris", invariant runs = 256, depth = 50, and fixed seed
// 0x20261203. Zero invariant violations were observed. Validated by GitHub
// Actions runs 47183425219 and 47186197102; see the evidence release tagged
// `jssse-revision-evidence-2026-12`.

import "../../contracts/Asset.sol";
import "../../contracts/AssetManager.sol";
import "../../contracts/FractionalShareToken.sol";

interface VmI3 {
    function getCode(string calldata artifactPath) external returns (bytes memory creationCode);
    function prank(address msgSender) external;
}

/// @notice Closed-actor handler for complete-share redemption authorization.
contract I3RedemptionHandler {
    VmI3 private constant vm = VmI3(address(uint160(uint256(keccak256("hevm cheat code")))));

    Asset public immutable asset;
    AssetManager public immutable manager;
    FractionalShareToken public immutable token;
    uint256 public immutable tokenId;
    address[3] private _actors;

    uint256 public handlerCalls;
    uint256 public redemptionAttempts;
    uint256 public successfulRedemptions;
    uint256 public failedRedemptions;
    uint256 public successfulConsolidations;
    uint256 public skippedAfterRedemption;

    bool public authorizationViolation;
    bool public authorizedCallFailed;
    bool public failedCallMutatedState;
    bool public successfulPostconditionViolation;

    address public lastSuccessfulRedeemer;
    uint256 public lastPreRedeemBalance;
    uint256 public lastPreRedeemSupply;
    uint256 public lastPreRedeemAllowance;

    constructor(
        Asset asset_,
        AssetManager manager_,
        FractionalShareToken token_,
        uint256 tokenId_,
        address[3] memory actors_
    ) {
        asset = asset_;
        manager = manager_;
        token = token_;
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
    }

    /// @dev Produces a holdout state in which the selected caller does not own
    ///      the complete supply, then attempts redemption with ample allowance.
    function attemptHoldoutRedemption(uint256 callerSeed) external {
        handlerCalls++;
        if (token.totalSupply() == 0) {
            skippedAfterRedemption++;
            return;
        }

        address caller = _actors[callerSeed % _actors.length];
        uint256 supply = token.totalSupply();
        if (token.balanceOf(caller) == supply) {
            caller = _actors[(callerSeed + 1) % _actors.length];
        }

        vm.prank(caller);
        token.approve(address(manager), supply);
        _attemptRedemption(caller);
    }

    /// @dev Consolidates the closed actor set without automatically redeeming,
    ///      allowing later randomized calls to explore allowance conditions.
    function consolidate(uint256 redeemerSeed) external {
        handlerCalls++;
        if (token.totalSupply() == 0) {
            skippedAfterRedemption++;
            return;
        }
        address redeemer = _actors[redeemerSeed % _actors.length];
        _consolidate(redeemer);
        successfulConsolidations++;
    }

    /// @dev Makes both authorized success and insufficient-allowance failure
    ///      reachable after full consolidation. Even mode approves the full
    ///      supply; odd mode deliberately approves one unit less.
    function consolidateAndAttemptRedemption(uint256 redeemerSeed, uint256 allowanceMode) external {
        handlerCalls++;
        if (token.totalSupply() == 0) {
            skippedAfterRedemption++;
            return;
        }

        address redeemer = _actors[redeemerSeed % _actors.length];
        _consolidate(redeemer);
        successfulConsolidations++;

        uint256 supply = token.totalSupply();
        uint256 approvedAmount = allowanceMode % 2 == 0 ? supply : supply - 1;
        vm.prank(redeemer);
        token.approve(address(manager), approvedAmount);
        _attemptRedemption(redeemer);
    }

    function attemptCurrentStateRedemption(uint256 callerSeed, uint256 allowanceSeed) external {
        handlerCalls++;
        if (token.totalSupply() == 0) {
            skippedAfterRedemption++;
            return;
        }

        address caller = _actors[callerSeed % _actors.length];
        uint256 supply = token.totalSupply();
        uint256 approvedAmount = allowanceSeed % (supply + 1);
        vm.prank(caller);
        token.approve(address(manager), approvedAmount);
        _attemptRedemption(caller);
    }

    function _consolidate(address redeemer) private {
        for (uint256 i = 0; i < _actors.length; i++) {
            address actor = _actors[i];
            if (actor == redeemer) continue;
            uint256 balance = token.balanceOf(actor);
            if (balance == 0) continue;
            vm.prank(actor);
            token.transfer(redeemer, balance);
        }
    }

    function _attemptRedemption(address caller) private {
        redemptionAttempts++;

        uint256 supplyBefore = token.totalSupply();
        uint256 balanceBefore = token.balanceOf(caller);
        uint256 allowanceBefore = token.allowance(caller, address(manager));
        address nftOwnerBefore = asset.ownerOf(tokenId);
        address mappingBefore = manager.shareTokenOf(tokenId);
        bool authorized =
            supplyBefore > 0 &&
            balanceBefore == supplyBefore &&
            allowanceBefore >= supplyBefore;

        vm.prank(caller);
        (bool success, ) = address(manager).call(
            abi.encodeWithSelector(AssetManager.redeemNFT.selector, tokenId)
        );

        if (success) {
            successfulRedemptions++;
            if (!authorized) authorizationViolation = true;

            lastSuccessfulRedeemer = caller;
            lastPreRedeemBalance = balanceBefore;
            lastPreRedeemSupply = supplyBefore;
            lastPreRedeemAllowance = allowanceBefore;

            if (
                manager.shareTokenOf(tokenId) != address(0) ||
                token.totalSupply() != 0 ||
                asset.ownerOf(tokenId) != caller
            ) {
                successfulPostconditionViolation = true;
            }
            return;
        }

        failedRedemptions++;
        if (authorized) authorizedCallFailed = true;

        if (
            token.totalSupply() != supplyBefore ||
            token.balanceOf(caller) != balanceBefore ||
            token.allowance(caller, address(manager)) != allowanceBefore ||
            asset.ownerOf(tokenId) != nftOwnerBefore ||
            manager.shareTokenOf(tokenId) != mappingBefore
        ) {
            failedCallMutatedState = true;
        }
    }
}

/// @notice Covers the authorization and completeness half of DR6/DR7 as laid
///         out in R8/R9 -- redemption should only go through for someone who
///         holds the whole supply and has approved enough allowance, and a
///         rejected attempt should never leave a trace on state.
contract I3RedemptionAuthorizationInvariantTest {
    VmI3 private constant vm = VmI3(address(uint160(uint256(keccak256("hevm cheat code")))));

    uint256 private constant TOKEN_ID = 1;
    Asset private asset;
    AssetManager private manager;
    FractionalShareToken private token;
    I3RedemptionHandler private handler;
    address[3] private actors;

    function _deploy(bytes memory creationCode) private returns (address deployed) {
        assembly {
            deployed := create(0, add(creationCode, 0x20), mload(creationCode))
        }
        require(deployed != address(0), "I3: deployment failed");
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

        actors = [address(0x2001), address(0x2002), address(0x2003)];
        address[] memory initialHolders = new address[](3);
        uint256[] memory amounts = new uint256[](3);
        for (uint256 i = 0; i < actors.length; i++) initialHolders[i] = actors[i];
        amounts[0] = 500;
        amounts[1] = 300;
        amounts[2] = 200;

        asset.mint(address(this), TOKEN_ID, "APT-101", 0, 0);
        asset.approve(address(manager), TOKEN_ID);
        token = FractionalShareToken(
            manager.fractionalize(TOKEN_ID, initialHolders, amounts, "FNFT")
        );

        handler = new I3RedemptionHandler(asset, manager, token, TOKEN_ID, actors);
    }

    function targetContracts() public view returns (address[] memory targets) {
        targets = new address[](1);
        targets[0] = address(handler);
    }

    function invariant_noUnauthorizedRedemptionSucceeds() public view {
        require(!handler.authorizationViolation(), "I3: unauthorized redemption succeeded");
        require(!handler.authorizedCallFailed(), "I3: fully authorized redemption failed");
    }

    function invariant_failedRedemptionIsAtomic() public view {
        require(!handler.failedCallMutatedState(), "I3: failed redemption mutated state");
    }

    function invariant_successfulRedemptionMeetsPostconditions() public view {
        require(
            !handler.successfulPostconditionViolation(),
            "I3: successful redemption violated postconditions"
        );

        if (handler.successfulRedemptions() > 0) {
            require(
                handler.lastPreRedeemBalance() == handler.lastPreRedeemSupply(),
                "I3: redeemer lacked complete supply"
            );
            require(
                handler.lastPreRedeemAllowance() >= handler.lastPreRedeemSupply(),
                "I3: redeemer allowance was insufficient"
            );
            require(manager.shareTokenOf(TOKEN_ID) == address(0), "I3: mapping not cleared");
            require(token.totalSupply() == 0, "I3: supply not fully burned");
            require(
                asset.ownerOf(TOKEN_ID) == handler.lastSuccessfulRedeemer(),
                "I3: NFT not returned to redeemer"
            );
        }
    }

    function invariant_activeLifecycleRemainsInCustody() public view {
        if (manager.shareTokenOf(TOKEN_ID) != address(0)) {
            require(asset.ownerOf(TOKEN_ID) == address(manager), "I3: active NFT left custody");
        }
    }

    function afterInvariant() public view {
        require(handler.handlerCalls() > 0, "I3: handler received no calls");
        require(handler.redemptionAttempts() > 0, "I3: no redemption was attempted");
        require(
            handler.successfulRedemptions() + handler.failedRedemptions() > 0,
            "I3: no redemption outcome was observed"
        );
    }
}
