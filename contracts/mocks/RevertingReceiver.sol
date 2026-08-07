// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

/// @title RevertingReceiver
/// @notice Test mock that rejects ETH transfers.
contract RevertingReceiver {
    receive() external payable {
        revert("RevertingReceiver: I refuse ETH");
    }

    /// @dev Calls a target from this contract.
    function callAsSelf(address target, bytes calldata data) external returns (bytes memory) {
        (bool success, bytes memory ret) = target.call(data);
        require(success, "RevertingReceiver: call failed");
        return ret;
    }
}
