// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "@openzeppelin/contracts/access/Ownable.sol";
import "./AssetManager.sol";
import "./interfaces/IFractionalShareToken.sol";

/// @title Election
/// @notice Implements weighted, snapshot-based voting for fractional owners.
/// @dev Records outcomes but does not execute property-management actions.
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
        uint256 snapshotBlock; // Previous finalized block.
        uint256 quorumBps; // Required participation in basis points.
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

    /// @notice Creates a proposal with fixed options and a quorum.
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
        // Use a finalized block so later transactions cannot change the snapshot.
        p.snapshotBlock = snapshotBlock;
        p.quorumBps = quorumBps;
        p.exists = true;
        p.state = ProposalState.Active;
        // Copy each dynamic string into storage.
        for (uint256 i = 0; i < options.length; i++) {
            p.options.push(options[i]);
        }

        emit ProposalCreated(proposalId, tokenId, shareToken, description, options, p.deadline, p.snapshotBlock, quorumBps);
    }

    /// @notice Casts a vote using the caller's snapshot balance.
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

    /// @notice Finalizes a proposal after its deadline.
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
