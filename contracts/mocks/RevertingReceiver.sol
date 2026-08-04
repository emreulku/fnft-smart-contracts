// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

/// @title RevertingReceiver
/// @notice Test-only mock that always reverts on receiving ETH. Used to verify that the
///         pull-payment rent distribution design does not allow a single unwilling/malicious
///         holder to block rent distribution to other co-owners (see manuscript Evaluation,
///         Security considerations).
contract RevertingReceiver {
    receive() external payable {
        revert("RevertingReceiver: I refuse ETH");
    }

    /// @dev Helper so the test suite can call arbitrary functions (e.g. claimRent, approve,
    ///      transfer) as this contract, to exercise both the malicious-receiver-of-rent case
    ///      and standard ERC-20 interactions from a contract account.
    function callAsSelf(address target, bytes calldata data) external returns (bytes memory) {
        (bool success, bytes memory ret) = target.call(data);
        require(success, "RevertingReceiver: call failed");
        return ret;
    }
}
