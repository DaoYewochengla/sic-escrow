// DRAFT - NOT AUDITED - TESTNET ONLY.
// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {Test} from "forge-std/Test.sol";
import {SICEscrowV04} from "../contracts/SICEscrowV04.sol";
import {BlocklistMockUSDC} from "../contracts/mocks/BlocklistMockUSDC.sol";

/// @notice Local tests for the v0.4 draft, written for the W1-3 Base Sepolia deploy/test report.
/// @dev The design doc's test plan names this file; it did not exist in the repo before this report.
///      Tests named `testFinding_*` pin behaviour the report flags as a finding: they pass against
///      the current code and document the gap, they do not assert the behaviour is desirable.
contract SICEscrowV04Test is Test {
    BlocklistMockUSDC internal usdc;
    SICEscrowV04 internal escrow;

    address internal poster = makeAddr("poster");
    address internal worker = makeAddr("worker");
    address internal worker2 = makeAddr("worker2");
    address internal feeRecipient = makeAddr("feeRecipient");
    address internal arbiter = makeAddr("arbiter");
    address internal taskArbiter = makeAddr("taskArbiter");
    address internal alternate = makeAddr("alternate");

    uint64 internal constant REVIEW_WINDOW = 90;
    bytes32 internal constant SPEC = keccak256("spec");
    bytes32 internal constant RESULT = keccak256("result");

    function setUp() public {
        usdc = new BlocklistMockUSDC();
        escrow = new SICEscrowV04(address(usdc), feeRecipient, arbiter, 50, REVIEW_WINDOW, false);
        usdc.mint(poster, 10_000e6);
        vm.prank(poster);
        usdc.approve(address(escrow), type(uint256).max);
    }

    function _deadline() internal view returns (uint64) {
        return uint64(block.timestamp + 1 days);
    }

    function _postAndAssign(uint256 amount, address worker_) internal returns (uint256 taskId) {
        vm.prank(poster);
        taskId = escrow.postAndAssign(amount, _deadline(), SPEC, worker_, address(0));
    }

    // --- Core pull-payment flow -------------------------------------------------

    function testAcceptCreditsPullBalancesAndClaimPays() public {
        uint256 taskId = _postAndAssign(1e6, worker);
        vm.prank(worker);
        escrow.submitResult(taskId, RESULT);
        vm.prank(poster);
        escrow.acceptTask(taskId);

        assertEq(escrow.claimable(worker), 995_000);
        assertEq(escrow.claimable(feeRecipient), 5_000);
        assertEq(escrow.totalEscrowed(), 0);
        assertEq(escrow.claimableTotal(), 1e6);
        assertEq(usdc.balanceOf(address(escrow)), 1e6);

        vm.prank(worker);
        escrow.claim(worker, 995_000);
        assertEq(usdc.balanceOf(worker), 995_000);

        // Claim to a different address than the creditor.
        vm.prank(feeRecipient);
        escrow.claim(alternate, 5_000);
        assertEq(usdc.balanceOf(alternate), 5_000);
        assertEq(escrow.claimableTotal(), 0);
    }

    function testBlocklistedWorkerFinalizeAndClaimForRecovery() public {
        (address blockedWorker, uint256 blockedKey) = makeAddrAndKey("blockedWorker");
        uint256 taskId = _postAndAssign(100e6, blockedWorker);
        vm.prank(blockedWorker);
        escrow.submitResult(taskId, RESULT);

        // Worker is blocklisted after submitting; review window lapses.
        usdc.setBlocklisted(blockedWorker, true);
        vm.warp(block.timestamp + REVIEW_WINDOW);

        // Finalize only credits claimable, so it succeeds despite the blocklist.
        escrow.finalizeTask(taskId);
        assertEq(escrow.claimable(blockedWorker), 99_500_000);

        // Claiming to the blocklisted address itself reverts and keeps the credit.
        vm.prank(blockedWorker);
        vm.expectRevert();
        escrow.claim(blockedWorker, 99_500_000);
        assertEq(escrow.claimable(blockedWorker), 99_500_000);

        // A signed claimFor to an alternate address recovers the funds; anyone may relay.
        uint64 expiry = uint64(block.timestamp + 1 hours);
        bytes32 digest = escrow.claimDigest(blockedWorker, alternate, 99_500_000, expiry);
        (uint8 v, bytes32 r, bytes32 s) = vm.sign(blockedKey, digest);
        escrow.claimFor(blockedWorker, alternate, 99_500_000, expiry, abi.encodePacked(r, s, v));
        assertEq(usdc.balanceOf(alternate), 99_500_000);
        assertEq(escrow.claimable(blockedWorker), 0);

        // Replay of the same signature reverts (nonce moved).
        vm.expectRevert();
        escrow.claimFor(blockedWorker, alternate, 99_500_000, expiry, abi.encodePacked(r, s, v));
    }

    function testExpiredClaimSignatureRevertsAndKeepsNonce() public {
        (address creditor, uint256 creditorKey) = makeAddrAndKey("creditor");
        uint256 taskId = _postAndAssign(10e6, creditor);
        vm.prank(creditor);
        escrow.submitResult(taskId, RESULT);
        vm.prank(poster);
        escrow.acceptTask(taskId);

        uint64 expiry = uint64(block.timestamp + 60);
        bytes32 digest = escrow.claimDigest(creditor, alternate, 9_950_000, expiry);
        (uint8 v, bytes32 r, bytes32 s) = vm.sign(creditorKey, digest);
        vm.warp(block.timestamp + 61);
        vm.expectRevert(SICEscrowV04.ClaimExpired.selector);
        escrow.claimFor(creditor, alternate, 9_950_000, expiry, abi.encodePacked(r, s, v));
        assertEq(escrow.claimNonce(creditor), 0);
    }

    // --- Bounty flow ------------------------------------------------------------

    function testBountyProposalsSelectSecondAndFinalize() public {
        vm.prank(poster);
        uint256 taskId = escrow.postBounty(10e6, _deadline(), SPEC, address(0));

        vm.prank(worker);
        vm.expectRevert(SICEscrowV04.BountyMode.selector);
        escrow.claimTask(taskId);

        vm.prank(worker);
        escrow.submitProposal(taskId, keccak256("proposal-1"));
        vm.prank(worker2);
        escrow.submitProposal(taskId, keccak256("proposal-2"));
        // Replacing a proposal does not double-count.
        vm.prank(worker2);
        escrow.submitProposal(taskId, RESULT);
        assertEq(escrow.proposalCount(taskId), 2);

        // A bounty with proposals cannot be cancelled.
        vm.prank(poster);
        vm.expectRevert(SICEscrowV04.ProposalsPending.selector);
        escrow.cancelTask(taskId);

        vm.prank(poster);
        escrow.selectSubmission(taskId, worker2);
        SICEscrowV04.Challenge memory challenge = escrow.paymentChallenge(taskId);
        assertTrue(challenge.bounty);
        assertEq(challenge.worker, worker2);
        assertEq(challenge.arbiter, arbiter);

        vm.warp(block.timestamp + REVIEW_WINDOW);
        escrow.finalizeTask(taskId);
        assertEq(escrow.claimable(worker2), 9_950_000);
        assertEq(escrow.claimable(worker), 0);
    }

    function testBountyIgnoredProposalsRefundAfterDeadline() public {
        vm.prank(poster);
        uint256 taskId = escrow.postBounty(10e6, uint64(block.timestamp + 60), SPEC, address(0));
        vm.prank(worker);
        escrow.submitProposal(taskId, RESULT);
        vm.warp(block.timestamp + 61);
        escrow.refundTask(taskId);
        assertEq(escrow.claimable(poster), 10e6);
        assertEq(escrow.claimable(feeRecipient), 0);
    }

    // --- Per-task arbiter + dispute --------------------------------------------

    function testPerTaskArbiterIsOnlyResolver() public {
        vm.prank(poster);
        uint256 taskId = escrow.postAndAssign(10e6, _deadline(), SPEC, worker, taskArbiter);
        assertEq(escrow.effectiveArbiter(taskId), taskArbiter);
        vm.prank(worker);
        escrow.submitResult(taskId, RESULT);
        vm.prank(poster);
        escrow.disputeTask(taskId, keccak256("reason"));

        // The deployment arbiter cannot override the per-task arbiter.
        vm.prank(arbiter);
        vm.expectRevert(SICEscrowV04.NotArbiter.selector);
        escrow.resolveDispute(taskId, 5000);

        vm.prank(taskArbiter);
        escrow.resolveDispute(taskId, 5000);
        // 5 USDC gross to worker, 0.5% fee on the gross, 5 USDC back to poster.
        assertEq(escrow.claimable(worker), 4_975_000);
        assertEq(escrow.claimable(feeRecipient), 25_000);
        assertEq(escrow.claimable(poster), 5e6);
    }

    function testDeadlineRefundChargesNoFee() public {
        uint256 taskId = _postAndAssign(10e6, worker);
        vm.warp(block.timestamp + 1 days + 1);
        escrow.refundTask(taskId);
        assertEq(escrow.claimable(poster), 10e6);
        assertEq(escrow.claimable(feeRecipient), 0);
    }

    // --- Findings pinned as tests ----------------------------------------------

    /// @notice FINDING (Medium): the TVL cap is checked against `totalEscrowed` only.
    ///         Settled-but-unclaimed balances (`claimableTotal`) do not count, so the
    ///         contract's liability (`totalEscrowed + claimableTotal`, the design doc's
    ///         own definition) can reach twice the 1,000 USDC ceiling.
    function testFinding_TvlCapIgnoresClaimableTotal() public {
        // Fill the escrow to the 1,000 USDC ceiling with ten max-size tasks.
        uint256[] memory ids = new uint256[](10);
        for (uint256 i = 0; i < 10; i++) {
            ids[i] = _postAndAssign(100e6, worker);
        }
        assertEq(escrow.totalEscrowed(), 1_000e6);

        // Settle all of them; funds stay in the contract as claimable balances.
        for (uint256 i = 0; i < 10; i++) {
            vm.prank(worker);
            escrow.submitResult(ids[i], RESULT);
            vm.prank(poster);
            escrow.acceptTask(ids[i]);
        }
        assertEq(escrow.totalEscrowed(), 0);
        assertEq(escrow.claimableTotal(), 1_000e6);
        assertEq(usdc.balanceOf(address(escrow)), 1_000e6);

        // A second full 1,000 USDC can now be posted on top of the unclaimed 1,000.
        for (uint256 i = 0; i < 10; i++) {
            _postAndAssign(100e6, worker);
        }
        uint256 liability = escrow.totalEscrowed() + escrow.claimableTotal();
        assertEq(liability, 2_000e6);
        assertGt(liability, escrow.ABSOLUTE_MAX_TVL());
        assertEq(usdc.balanceOf(address(escrow)), 2_000e6);
    }

    /// @notice FINDING (Low): `setMaxTotalEscrowed` has the same blind spot — the owner can
    ///         lower the cap below the outstanding claimable liability.
    function testFinding_TvlCapSetterIgnoresClaimableTotal() public {
        uint256 taskId = _postAndAssign(100e6, worker);
        vm.prank(worker);
        escrow.submitResult(taskId, RESULT);
        vm.prank(poster);
        escrow.acceptTask(taskId);
        assertEq(escrow.claimableTotal(), 100e6);
        // Cap of 100 USDC equals maxTaskAmount, so this passes the other checks even
        // though 100 USDC is already owed to claimants.
        escrow.setMaxTotalEscrowed(100e6);
        assertEq(escrow.maxTotalEscrowed(), 100e6);
    }

    /// @notice FINDING (Low): a disputed task has no resolution deadline. If the
    ///         (per-task) arbiter never acts, the escrow is locked forever; neither
    ///         refund, finalize, nor the owner can release it.
    function testFinding_DisputedTaskLocksForeverWithoutArbiter() public {
        vm.prank(poster);
        uint256 taskId = escrow.postAndAssign(10e6, _deadline(), SPEC, worker, taskArbiter);
        vm.prank(worker);
        escrow.submitResult(taskId, RESULT);
        vm.prank(poster);
        escrow.disputeTask(taskId, keccak256("reason"));

        vm.warp(block.timestamp + 365 days);
        vm.expectRevert();
        escrow.refundTask(taskId);
        vm.expectRevert();
        escrow.finalizeTask(taskId);
        vm.prank(poster);
        vm.expectRevert();
        escrow.cancelTask(taskId);
        assertEq(escrow.totalEscrowed(), 10e6);
    }

    /// @notice FINDING (Low): fees are credited to whoever `feeRecipient` is at settlement
    ///         time, not at posting time. `feeBps` is snapshotted per task, the recipient
    ///         is not, so the owner can redirect fees from already-posted tasks.
    function testFinding_FeeRecipientNotSnapshotted() public {
        uint256 taskId = _postAndAssign(100e6, worker);
        address newRecipient = makeAddr("newRecipient");
        escrow.setFeeRecipient(newRecipient);
        vm.prank(worker);
        escrow.submitResult(taskId, RESULT);
        vm.prank(poster);
        escrow.acceptTask(taskId);
        assertEq(escrow.claimable(feeRecipient), 0);
        assertEq(escrow.claimable(newRecipient), 500_000);
    }
}
