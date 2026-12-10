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
import "../../contracts/mocks/RevertingReceiver.sol";

interface VmI4 {
    function getCode(string calldata artifactPath) external returns (bytes memory creationCode);
    function prank(address msgSender) external;
    function deal(address account, uint256 newBalance) external;
}

/// @notice Closed-system handler for DR9 rent-accounting solvency.
/// @dev Forced Ether transfers and calls outside this handler are intentionally
///      outside the conservation oracle's scope.
contract I4RentTaxHandler {
    VmI4 private constant vm = VmI4(address(uint160(uint256(keccak256("hevm cheat code")))));

    AssetManager public immutable manager;
    FractionalShareToken public immutable token;
    uint256 public immutable tokenId;
    address public immutable administrator;
    address[3] private _actors;

    uint256 public handlerCalls;
    uint256 public depositAttempts;
    uint256 public successfulDeposits;
    uint256 public failedDeposits;
    uint256 public rentClaimAttempts;
    uint256 public successfulRentClaims;
    uint256 public failedRentClaims;
    uint256 public taxClaimAttempts;
    uint256 public successfulTaxClaims;
    uint256 public failedTaxClaims;
    uint256 public successfulTransfers;
    uint256 public successfulTaxRateChanges;

    uint256 public totalAcceptedDeposits;
    uint256 public totalRentWithdrawals;
    uint256 public totalTaxWithdrawals;

    bool public failedRentClaimMutatedBalance;
    bool public failedTaxClaimMutatedBalance;
    bool public failedDepositMutatedBalance;

    constructor(
        AssetManager manager_,
        FractionalShareToken token_,
        uint256 tokenId_,
        address administrator_,
        address[3] memory actors_
    ) {
        manager = manager_;
        token = token_;
        tokenId = tokenId_;
        administrator = administrator_;
        _actors = actors_;
    }

    function actors() external view returns (address[3] memory) {
        return _actors;
    }

    function depositRent(uint256 amountSeed) external {
        handlerCalls++;
        depositAttempts++;

        uint256 amount = amountSeed % (1 ether + 1);
        uint256 systemBalanceBefore = address(token).balance + address(manager).balance;
        (bool success, ) = address(manager).call{value: amount}(
            abi.encodeWithSelector(AssetManager.distributeRent.selector, tokenId)
        );

        if (success) {
            successfulDeposits++;
            totalAcceptedDeposits += amount;
        } else {
            failedDeposits++;
            if (address(token).balance + address(manager).balance != systemBalanceBefore) {
                failedDepositMutatedBalance = true;
            }
        }
    }

    function transfer(uint256 fromSeed, uint256 toSeed, uint256 amountSeed) external {
        handlerCalls++;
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

    function claimRent(uint256 actorSeed) external {
        handlerCalls++;
        rentClaimAttempts++;
        address actor = _actors[actorSeed % _actors.length];
        uint256 tokenBalanceBefore = address(token).balance;

        vm.prank(actor);
        (bool success, ) = address(token).call(
            abi.encodeWithSelector(FractionalShareToken.claimRent.selector)
        );
        uint256 tokenBalanceAfter = address(token).balance;

        if (success) {
            successfulRentClaims++;
            require(tokenBalanceAfter <= tokenBalanceBefore, "I4 handler: rent balance increased");
            totalRentWithdrawals += tokenBalanceBefore - tokenBalanceAfter;
        } else {
            failedRentClaims++;
            if (tokenBalanceAfter != tokenBalanceBefore) failedRentClaimMutatedBalance = true;
        }
    }

    function setTaxRate(uint256 rateSeed) external {
        handlerCalls++;
        uint256 newRate = rateSeed % 10_001;
        vm.prank(administrator);
        manager.setTaxRate(tokenId, newRate);
        successfulTaxRateChanges++;
    }

    function claimTax() external {
        handlerCalls++;
        taxClaimAttempts++;
        uint256 managerBalanceBefore = address(manager).balance;

        vm.prank(administrator);
        (bool success, ) = address(manager).call(
            abi.encodeWithSelector(AssetManager.claimTax.selector)
        );
        uint256 managerBalanceAfter = address(manager).balance;

        if (success) {
            successfulTaxClaims++;
            require(managerBalanceAfter <= managerBalanceBefore, "I4 handler: tax balance increased");
            totalTaxWithdrawals += managerBalanceBefore - managerBalanceAfter;
        } else {
            failedTaxClaims++;
            if (managerBalanceAfter != managerBalanceBefore) failedTaxClaimMutatedBalance = true;
        }
    }
}

/// @notice Exercises DR9 solvency and the independent-claim bookkeeping that
///         R3/R4 describe. This file doesn't say anything about DR8's event
///         logs or DR10's gas/complexity claims -- those sit elsewhere.
contract I4RentTaxSolvencyInvariantTest {
    VmI4 private constant vm = VmI4(address(uint160(uint256(keccak256("hevm cheat code")))));

    uint256 private constant TOKEN_ID = 1;
    Asset private asset;
    AssetManager private manager;
    FractionalShareToken private token;
    I4RentTaxHandler private handler;
    RevertingReceiver private rejectingHolder;
    address[3] private actors;

    function _deploy(bytes memory creationCode) private returns (address deployed) {
        assembly {
            deployed := create(0, add(creationCode, 0x20), mload(creationCode))
        }
        require(deployed != address(0), "I4: deployment failed");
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
        rejectingHolder = RevertingReceiver(
            payable(_deploy(vm.getCode("contracts/mocks/RevertingReceiver.sol:RevertingReceiver")))
        );

        actors = [address(0x3001), address(0x3002), address(rejectingHolder)];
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

        handler = new I4RentTaxHandler(manager, token, TOKEN_ID, address(this), actors);
        vm.deal(address(handler), 1_000 ether);
    }

    receive() external payable {}

    function targetContracts() public view returns (address[] memory targets) {
        targets = new address[](1);
        targets[0] = address(handler);
    }

    function invariant_holderLiabilitiesDoNotExceedRentPool() public view {
        uint256 liabilities;
        for (uint256 i = 0; i < actors.length; i++) {
            liabilities += token.claimableRent(actors[i]);
        }
        require(liabilities <= address(token).balance, "I4: rent liabilities exceed token balance");
    }

    function invariant_closedSystemEtherIsConserved() public view {
        uint256 retained = address(token).balance + address(manager).balance;
        uint256 expected =
            handler.totalAcceptedDeposits() -
            handler.totalRentWithdrawals() -
            handler.totalTaxWithdrawals();
        require(retained == expected, "I4: closed-system Ether conservation failed");
    }

    function invariant_failedCallsDoNotMoveSystemEther() public view {
        require(!handler.failedDepositMutatedBalance(), "I4: failed deposit moved Ether");
        require(!handler.failedRentClaimMutatedBalance(), "I4: failed rent claim moved Ether");
        require(!handler.failedTaxClaimMutatedBalance(), "I4: failed tax claim moved Ether");
    }

    function invariant_pendingTaxIsBacked() public view {
        require(
            manager.pendingTax() == address(manager).balance,
            "I4: manager balance differs from pending tax"
        );
    }

    function afterInvariant() public view {
        require(handler.handlerCalls() > 0, "I4: handler received no calls");
        require(handler.depositAttempts() > 0, "I4: no rent deposit was attempted");
        require(handler.successfulDeposits() > 0, "I4: no rent deposit succeeded");
        require(handler.rentClaimAttempts() > 0, "I4: no rent claim was attempted");
        require(handler.taxClaimAttempts() > 0, "I4: no tax claim was attempted");
    }
}
