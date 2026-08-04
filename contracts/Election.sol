// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "@openzeppelin/contracts/access/Ownable.sol";
import "./AssetManager.sol";
import "./interfaces/IFractionalShareToken.sol";

/// @title Election
/// @notice Implements weighted, snapshot-based governance for fractional owners of a
///         tokenized property, as depicted in Figure 4 (Voting on Asset-Related Decisions)
///         and Figure 8 (Class diagram of Election Smart Contract) of the manuscript.
/// @dev This contract is more accurately described as a *snapshot-based weighted voting
///      mechanism* than a full decentralized governance/DAO system: it records proposals and
///      tallies weighted votes against a fixed option list and a quorum threshold, but does
///      not itself execute any on-chain action as a consequence of a proposal's outcome.
///      Automated execution of accepted proposals (e.g., triggering a maintenance payment or
///      a policy change) is identified as future work.
///
///      Security-relevant design points added after review of earlier versions include:
///      1. Snapshot manipulation within the proposal-creation block: recording
///         `snapshotBlock = block.number` at proposal creation is insufficient, because
///         OpenZeppelin's checkpoint system stores at most one checkpoint per block, and any
///         later transaction *within that same block* (e.g., a share transfer) would overwrite
///         the checkpoint that `getPastVotes` reads for that block, silently changing the
///         effective snapshot after the proposal was created. This contract instead uses
///         `block.number - 1`, i.e., the state as of the end of the previous, already-final
///         block, which cannot be altered by any transaction submitted after the proposal.
///      2. Free-text vote choices (e.g., "yes" vs. "Yes" vs. "YES") in an earlier version could
///         silently fragment vote tallies. Proposals now define a fixed list of options at
///         creation time, and votes are cast by option index.
///      3. A proposal requires a positive quorum and non-zero total supply at its snapshot.
///         Equal highest tallies produce an explicit Tied state rather than array-order bias.
contract Election is Ownable {
    AssetManager public immutable assetManager;

    enum ProposalState {
        Active,
        QuorumNotMet,
        Succeeded,
        Tied
    }

    struct Proposal {
        uint256 tokenId;
        address shareToken;
        string description;
        string[] options;
        uint256 deadline;
        uint256 snapshotBlock; // = creation block - 1; immutable, cannot be manipulated post-creation
        uint256 quorumBps; // minimum participation, in basis points of total supply at snapshot
        uint256 totalVotes;
        mapping(address => bool) hasVoted;
        mapping(uint256 => uint256) optionVotes;
        bool exists;
        bool finalized;
        uint256 winningOption;
        ProposalState state;
    }

    uint256 private _proposalCounter;
    mapping(uint256 => Proposal) private _proposals;

    event ProposalCreated(
        uint256 indexed proposalId,
        uint256 indexed tokenId,
        address shareToken,
        string description,
        string[] options,
        uint256 deadline,
        uint256 snapshotBlock,
        uint256 quorumBps
    );
    event VoteCast(uint256 indexed proposalId, address indexed voter, uint256 optionIndex, uint256 weight);
    event ProposalFinalized(uint256 indexed proposalId, ProposalState state, uint256 winningOption, uint256 totalVotes);

    constructor(address assetManagerAddress) {
        require(assetManagerAddress != address(0), "Election: zero asset manager address");
        assetManager = AssetManager(assetManagerAddress);
    }

    /// @notice Creates a new governance proposal for a specific tokenized asset, with a fixed
    ///         list of voting options and a quorum requirement (in basis points of the
    ///         property's total share supply at the snapshot block).
    function createProposal(
        uint256 tokenId,
        string calldata description,
        uint256 durationSeconds,
        string[] calldata options,
        uint256 quorumBps
    ) external onlyOwner returns (uint256 proposalId) {
        address shareToken = assetManager.shareTokenOf(tokenId);
        require(shareToken != address(0), "Election: asset not fractionalized");
        require(durationSeconds > 0, "Election: invalid duration");
        require(bytes(description).length > 0, "Election: empty description");
        require(options.length >= 2, "Election: at least two options required");
        require(quorumBps > 0 && quorumBps <= 10000, "Election: invalid quorum");
        require(block.number > 0, "Election: no prior block available for snapshot");

        for (uint256 i = 0; i < options.length; i++) {
            require(bytes(options[i]).length > 0, "Election: empty option");
        }

        uint256 snapshotBlock = block.number - 1;
        require(
            IFractionalShareToken(shareToken).getPastTotalSupply(snapshotBlock) > 0,
            "Election: no snapshot supply"
        );

        proposalId = _proposalCounter++;
        Proposal storage p = _proposals[proposalId];
        p.tokenId = tokenId;
        p.shareToken = shareToken;
        p.description = description;
        p.deadline = block.timestamp + durationSeconds;
        // Use the previous, already-finalized block as the snapshot so that no transaction
        // submitted at or after proposal creation (including within the same block) can alter
        // the checkpoint this proposal reads. See contract-level NatSpec, point 1.
        p.snapshotBlock = snapshotBlock;
        p.quorumBps = quorumBps;
        p.exists = true;
        p.state = ProposalState.Active;
        // Copied element-by-element rather than via direct calldata->storage array assignment:
        // the Solidity legacy codegen does not support copying nested calldata dynamic arrays
        // (an array of strings) directly to storage in a single assignment.
        for (uint256 i = 0; i < options.length; i++) {
            p.options.push(options[i]);
        }

        emit ProposalCreated(proposalId, tokenId, shareToken, description, options, p.deadline, p.snapshotBlock, quorumBps);
    }

    /// @notice Casts a weighted vote for option `optionIndex`, using the caller's checkpointed
    ///         share balance as of the proposal's (already-final, pre-creation) snapshot block.
    function vote(uint256 proposalId, uint256 optionIndex) external {
        Proposal storage p = _proposals[proposalId];
        require(p.exists, "Election: unknown proposal");
        require(block.timestamp <= p.deadline, "Election: voting period ended");
        require(optionIndex < p.options.length, "Election: invalid option index");
        require(!p.hasVoted[msg.sender], "Election: already voted");

        uint256 weight = IFractionalShareToken(p.shareToken).getPastVotes(msg.sender, p.snapshotBlock);
        require(weight > 0, "Election: caller held no shares at snapshot");

        p.hasVoted[msg.sender] = true;
        p.optionVotes[optionIndex] += weight;
        p.totalVotes += weight;

        emit VoteCast(proposalId, msg.sender, optionIndex, weight);
    }

    /// @notice Finalizes a proposal after its deadline has passed: determines whether quorum
    ///         was met (against the share token's total supply at the snapshot block) and, if
    ///         so, records the option with the most weighted votes as the winner. Callable by
    ///         anyone once the deadline has passed, since the outcome is fully determined by
    ///         already-cast, on-chain votes. If two or more options share the highest tally,
    ///         the proposal is recorded as Tied rather than selecting an option by array order.
    function finalizeProposal(uint256 proposalId) external {
        Proposal storage p = _proposals[proposalId];
        require(p.exists, "Election: unknown proposal");
        require(block.timestamp > p.deadline, "Election: voting period not yet ended");
        require(!p.finalized, "Election: already finalized");

        uint256 supplyAtSnapshot = IFractionalShareToken(p.shareToken).getPastTotalSupply(p.snapshotBlock);
        bool quorumMet = supplyAtSnapshot > 0 && (p.totalVotes * 10000) >= (p.quorumBps * supplyAtSnapshot);

        p.finalized = true;

        if (!quorumMet) {
            p.state = ProposalState.QuorumNotMet;
            emit ProposalFinalized(proposalId, p.state, 0, p.totalVotes);
            return;
        }

        uint256 winningOption = 0;
        uint256 winningVotes = p.optionVotes[0];
        bool tied = false;
        for (uint256 i = 1; i < p.options.length; i++) {
            if (p.optionVotes[i] > winningVotes) {
                winningVotes = p.optionVotes[i];
                winningOption = i;
                tied = false;
            } else if (p.optionVotes[i] == winningVotes) {
                tied = true;
            }
        }

        if (tied) {
            p.winningOption = type(uint256).max;
            p.state = ProposalState.Tied;
            emit ProposalFinalized(proposalId, p.state, type(uint256).max, p.totalVotes);
            return;
        }

        p.winningOption = winningOption;
        p.state = ProposalState.Succeeded;
        emit ProposalFinalized(proposalId, p.state, winningOption, p.totalVotes);
    }

    function optionVotes(uint256 proposalId, uint256 optionIndex) external view returns (uint256) {
        Proposal storage p = _proposals[proposalId];
        require(p.exists, "Election: unknown proposal");
        require(optionIndex < p.options.length, "Election: invalid option index");
        return p.optionVotes[optionIndex];
    }

    function proposalInfo(uint256 proposalId)
        external
        view
        returns (
            uint256 tokenId,
            address shareToken,
            string memory description,
            string[] memory options,
            uint256 deadline,
            uint256 snapshotBlock,
            uint256 quorumBps,
            uint256 totalVotes,
            bool finalized,
            ProposalState state,
            uint256 winningOption
        )
    {
        Proposal storage p = _proposals[proposalId];
        require(p.exists, "Election: unknown proposal");
        return (
            p.tokenId,
            p.shareToken,
            p.description,
            p.options,
            p.deadline,
            p.snapshotBlock,
            p.quorumBps,
            p.totalVotes,
            p.finalized,
            p.state,
            p.winningOption
        );
    }

    function hasVoted(uint256 proposalId, address voter) external view returns (bool) {
        return _proposals[proposalId].hasVoted[voter];
    }
}
