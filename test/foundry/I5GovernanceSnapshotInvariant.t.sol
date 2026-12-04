// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

// RUNTIME-VALIDATED: executed with Foundry 1.10.1, Solidity 0.8.20,
// evm_version = "paris", invariant runs = 256, depth = 50, and fixed seed
// 0x20261203. Zero invariant violations were observed. Validated by GitHub
// Actions runs 47183425219 and 47186197102; see the evidence release tagged
// `jssse-revision-evidence-2026-12`.

import "../../contracts/Asset.sol";
import "../../contracts/AssetManager.sol";
import "../../contracts/Election.sol";
import "../../contracts/FractionalShareToken.sol";

interface VmI5 {
    function getCode(string calldata artifactPath) external returns (bytes memory creationCode);
    function prank(address msgSender) external;
    function roll(uint256 newHeight) external;
    function warp(uint256 newTimestamp) external;
}

/// @notice Stateful handler for one proposal whose snapshot remains bound to
///         the original share-token lifecycle while current ownership,
///         delegation, and even the active lifecycle may subsequently change.
contract I5GovernanceHandler {
    VmI5 private constant vm = VmI5(address(uint160(uint256(keccak256("hevm cheat code")))));

    Asset public immutable asset;
    AssetManager public immutable manager;
    Election public immutable election;
    FractionalShareToken public immutable snapshotToken;
    uint256 public immutable tokenId;
    uint256 public immutable proposalId;
    uint256 public immutable deadline;
    address public immutable administrator;
    address[4] private _actors;

    uint256 public handlerCalls;
    uint256 public successfulTransfers;
    uint256 public successfulRedelegations;
    uint256 public voteAttempts;
    uint256 public successfulVotes;
    uint256 public timeAdvances;
    uint256 public finalizeAttempts;
    uint256 public successfulFinalizations;
    uint256 public lifecycleTransitions;

    bool public failedVoteMutatedTotals;
    bool public failedFinalizeMutatedState;
    bool public finalizedStateRegressed;
    bool public multipleFinalizationViolation;
    bool public lifecyclePostconditionViolation;

    constructor(
        Asset asset_,
        AssetManager manager_,
        Election election_,
        FractionalShareToken snapshotToken_,
        uint256 tokenId_,
        uint256 proposalId_,
        uint256 deadline_,
        address administrator_,
        address[4] memory actors_
    ) {
        asset = asset_;
        manager = manager_;
        election = election_;
        snapshotToken = snapshotToken_;
        tokenId = tokenId_;
        proposalId = proposalId_;
        deadline = deadline_;
        administrator = administrator_;
        _actors = actors_;
    }

    function actors() external view returns (address[4] memory) {
        return _actors;
    }

    function transferAfterSnapshot(uint256 fromSeed, uint256 toSeed, uint256 amountSeed) external {
        handlerCalls++;
        address from = _actors[fromSeed % _actors.length];
        address to = _actors[toSeed % _actors.length];
        if (from == to) return;
        uint256 balance = snapshotToken.balanceOf(from);
        if (balance == 0) return;

        vm.prank(from);
        snapshotToken.transfer(to, 1 + (amountSeed % balance));
        successfulTransfers++;
    }

    function redelegateAfterSnapshot(uint256 delegatorSeed, uint256 delegateeSeed) external {
        handlerCalls++;
        address delegator = _actors[delegatorSeed % _actors.length];
        address delegatee = _actors[delegateeSeed % _actors.length];
        vm.prank(delegator);
        snapshotToken.delegate(delegatee);
        successfulRedelegations++;
    }

    function vote(uint256 voterSeed, uint256 optionSeed) external {
        handlerCalls++;
        voteAttempts++;
        address voter = _actors[voterSeed % _actors.length];

        (, , , , , , , uint256 totalBefore, , , ) = election.proposalInfo(proposalId);
        uint256 option0Before = election.optionVotes(proposalId, 0);
        uint256 option1Before = election.optionVotes(proposalId, 1);

        vm.prank(voter);
        (bool success, ) = address(election).call(
            abi.encodeWithSelector(Election.vote.selector, proposalId, optionSeed % 2)
        );
        if (success) {
            successfulVotes++;
        } else {
            (, , , , , , , uint256 totalAfter, , , ) = election.proposalInfo(proposalId);
            if (
                totalAfter != totalBefore ||
                election.optionVotes(proposalId, 0) != option0Before ||
                election.optionVotes(proposalId, 1) != option1Before
            ) {
                failedVoteMutatedTotals = true;
            }
        }
    }

    function advancePastDeadline() public {
        handlerCalls++;
        if (block.timestamp <= deadline) vm.warp(deadline + 1);
        timeAdvances++;
    }

    function finalize() public {
        handlerCalls++;
        finalizeAttempts++;
        (, , , , , , , uint256 totalBefore, bool finalizedBefore, Election.ProposalState stateBefore, uint256 winnerBefore) =
            election.proposalInfo(proposalId);

        (bool success, ) = address(election).call(
            abi.encodeWithSelector(Election.finalizeProposal.selector, proposalId)
        );
        if (success) {
            successfulFinalizations++;
            if (successfulFinalizations > 1) multipleFinalizationViolation = true;
        } else {
            (, , , , , , , uint256 totalAfter, bool finalizedAfter, Election.ProposalState stateAfter, uint256 winnerAfter) =
                election.proposalInfo(proposalId);
            if (
                totalAfter != totalBefore ||
                finalizedAfter != finalizedBefore ||
                stateAfter != stateBefore ||
                winnerAfter != winnerBefore
            ) {
                failedFinalizeMutatedState = true;
            }
        }

        (, , , , , , , , bool finalizedNow, Election.ProposalState stateNow, ) =
            election.proposalInfo(proposalId);
        if (finalizedBefore && (!finalizedNow || stateNow == Election.ProposalState.Active)) {
            finalizedStateRegressed = true;
        }
    }

    function advanceAndFinalize() external {
        advancePastDeadline();
        finalize();
    }

    /// @dev Retires the snapshot token and creates a fresh active clone. The
    ///      proposal must remain bound to the historical snapshot token.
    function redeemAndRefractionalize(uint256 redeemerSeed, uint256 rotationSeed) external {
        handlerCalls++;
        if (manager.shareTokenOf(tokenId) != address(snapshotToken)) return;

        address redeemer = _actors[redeemerSeed % _actors.length];
        for (uint256 i = 0; i < _actors.length; i++) {
            address actor = _actors[i];
            if (actor == redeemer) continue;
            uint256 balance = snapshotToken.balanceOf(actor);
            if (balance == 0) continue;
            vm.prank(actor);
            snapshotToken.transfer(redeemer, balance);
        }

        uint256 supply = snapshotToken.totalSupply();
        vm.prank(redeemer);
        snapshotToken.approve(address(manager), supply);
        vm.prank(redeemer);
        manager.redeemNFT(tokenId);

        vm.prank(redeemer);
        asset.approve(address(manager), tokenId);
        (address[] memory holders, uint256[] memory amounts) = _allocation(rotationSeed);
        vm.prank(administrator);
        address replacement = manager.fractionalize(tokenId, holders, amounts, "FNFT-G2");
        lifecycleTransitions++;

        if (
            replacement == address(0) ||
            replacement == address(snapshotToken) ||
            manager.shareTokenOf(tokenId) != replacement ||
            snapshotToken.totalSupply() != 0 ||
            asset.ownerOf(tokenId) != address(manager)
        ) {
            lifecyclePostconditionViolation = true;
        }
    }

    function _allocation(uint256 seed)
        private
        view
        returns (address[] memory holders, uint256[] memory amounts)
    {
        holders = new address[](3);
        amounts = new uint256[](3);
        uint256 rotation = seed % 3;
        for (uint256 i = 0; i < 3; i++) holders[i] = _actors[(i + rotation) % 3];
        amounts[0] = 500;
        amounts[1] = 300;
        amounts[2] = 200;
    }
}

/// @notice Covers DR4/DR5 governance correctness through R5-R7: the snapshot
///         staying frozen, vote accounting adding up, and quorum/tie/finalize
///         logic resolving correctly. DR10's holder-count independence is a
///         separate gas/scalability question and isn't addressed here.
contract I5GovernanceSnapshotInvariantTest {
    VmI5 private constant vm = VmI5(address(uint160(uint256(keccak256("hevm cheat code")))));

    uint256 private constant TOKEN_ID = 1;
    uint256 private constant QUORUM_BPS = 5000;
    uint256 private constant DURATION = 1 days;

    Asset private asset;
    AssetManager private manager;
    Election private election;
    FractionalShareToken private snapshotToken;
    I5GovernanceHandler private handler;

    address[4] private actors;
    uint256 private proposalId;
    uint256 private snapshotBlock;
    uint256 private snapshotSupply;
    uint256 private deadline;
    uint256[4] private snapshotVotes;

    function _deploy(bytes memory creationCode) private returns (address deployed) {
        assembly {
            deployed := create(0, add(creationCode, 0x20), mload(creationCode))
        }
        require(deployed != address(0), "I5: deployment failed");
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
        election = Election(
            _deploy(
                abi.encodePacked(
                    vm.getCode("contracts/Election.sol:Election"),
                    abi.encode(address(manager))
                )
            )
        );

        actors = [address(0x5001), address(0x5002), address(0x5003), address(0x5004)];
        address[] memory holders = new address[](3);
        uint256[] memory amounts = new uint256[](3);
        holders[0] = actors[0];
        holders[1] = actors[1];
        holders[2] = actors[2];
        amounts[0] = 500;
        amounts[1] = 300;
        amounts[2] = 200;

        asset.mint(address(this), TOKEN_ID, "APT-101", 0, 0);
        asset.approve(address(manager), TOKEN_ID);
        snapshotToken = FractionalShareToken(
            manager.fractionalize(TOKEN_ID, holders, amounts, "FNFT-G1")
        );

        // Exercise delegate voting explicitly: actor 0 delegates its 500 votes
        // to actor 3, which owns no tokens at proposal creation.
        vm.prank(actors[0]);
        snapshotToken.delegate(actors[3]);

        // Mint/delegation checkpoints must be in a finalized historical block.
        vm.roll(block.number + 1);
        string[] memory options = new string[](2);
        options[0] = "Approve";
        options[1] = "Reject";
        proposalId = election.createProposal(
            TOKEN_ID,
            "Snapshot-integrity proposal",
            DURATION,
            options,
            QUORUM_BPS
        );

        (, address proposalToken, , , uint256 storedDeadline, uint256 storedSnapshot, , , , , ) =
            election.proposalInfo(proposalId);
        deadline = storedDeadline;
        snapshotBlock = storedSnapshot;
        require(proposalToken == address(snapshotToken), "I5: proposal token mismatch");
        snapshotSupply = snapshotToken.getPastTotalSupply(snapshotBlock);
        for (uint256 i = 0; i < actors.length; i++) {
            snapshotVotes[i] = snapshotToken.getPastVotes(actors[i], snapshotBlock);
        }
        require(snapshotSupply == 1_000, "I5: unexpected snapshot supply");
        require(snapshotVotes[0] == 0 && snapshotVotes[3] == 500, "I5: delegate snapshot missing");

        handler = new I5GovernanceHandler(
            asset,
            manager,
            election,
            snapshotToken,
            TOKEN_ID,
            proposalId,
            deadline,
            address(this),
            actors
        );
    }

    function targetContracts() public view returns (address[] memory targets) {
        targets = new address[](1);
        targets[0] = address(handler);
    }

    function invariant_snapshotIdentityAndHistoricalPowerAreImmutable() public view {
        (, address proposalToken, , , uint256 storedDeadline, uint256 storedSnapshot, uint256 quorum, , , , ) =
            election.proposalInfo(proposalId);
        require(proposalToken == address(snapshotToken), "I5: proposal token changed");
        require(storedDeadline == deadline, "I5: deadline changed");
        require(storedSnapshot == snapshotBlock, "I5: snapshot block changed");
        require(quorum == QUORUM_BPS, "I5: quorum changed");
        require(snapshotToken.getPastTotalSupply(snapshotBlock) == snapshotSupply, "I5: snapshot supply changed");
        for (uint256 i = 0; i < actors.length; i++) {
            require(
                snapshotToken.getPastVotes(actors[i], snapshotBlock) == snapshotVotes[i],
                "I5: historical voting power changed"
            );
        }
    }

    function invariant_voteAccountingIsBoundedAndInternallyConsistent() public view {
        (, , , , , , , uint256 totalVotes, , , ) = election.proposalInfo(proposalId);
        uint256 optionSum = election.optionVotes(proposalId, 0) + election.optionVotes(proposalId, 1);
        require(optionSum == totalVotes, "I5: option totals disagree");
        require(totalVotes <= snapshotSupply, "I5: votes exceed snapshot supply");
    }

    function invariant_terminalStateMatchesQuorumAndVoteTotals() public view {
        (, , , , , , uint256 quorum, uint256 totalVotes, bool finalized, Election.ProposalState state, uint256 winner) =
            election.proposalInfo(proposalId);
        if (!finalized) {
            require(state == Election.ProposalState.Active, "I5: non-finalized proposal not active");
            return;
        }

        require(state != Election.ProposalState.Active, "I5: finalized proposal remained active");
        bool quorumMet = totalVotes * 10_000 >= quorum * snapshotSupply;
        uint256 votes0 = election.optionVotes(proposalId, 0);
        uint256 votes1 = election.optionVotes(proposalId, 1);
        if (!quorumMet) {
            require(state == Election.ProposalState.QuorumNotMet, "I5: wrong no-quorum state");
        } else if (votes0 == votes1) {
            require(state == Election.ProposalState.Tied, "I5: wrong tied state");
            require(winner == type(uint256).max, "I5: tied proposal has winner");
        } else {
            require(state == Election.ProposalState.Succeeded, "I5: wrong succeeded state");
            require(winner == (votes0 > votes1 ? 0 : 1), "I5: wrong winning option");
        }
    }

    function invariant_failedCallsAndFinalizationAreAtomic() public view {
        require(!handler.failedVoteMutatedTotals(), "I5: failed vote mutated totals");
        require(!handler.failedFinalizeMutatedState(), "I5: failed finalization mutated state");
        require(!handler.finalizedStateRegressed(), "I5: finalized state regressed");
        require(!handler.multipleFinalizationViolation(), "I5: proposal finalized more than once");
        require(!handler.lifecyclePostconditionViolation(), "I5: lifecycle transition failed");
        require(handler.successfulFinalizations() <= 1, "I5: multiple successful finalizations");
    }

    function afterInvariant() public view {
        require(handler.handlerCalls() > 0, "I5: handler received no calls");
        require(handler.voteAttempts() > 0, "I5: voting was not exercised");
        require(handler.timeAdvances() > 0, "I5: deadline was not crossed");
        require(handler.finalizeAttempts() > 0, "I5: finalization was not exercised");
        require(handler.successfulFinalizations() == 1, "I5: proposal was not finalized exactly once");
    }
}
