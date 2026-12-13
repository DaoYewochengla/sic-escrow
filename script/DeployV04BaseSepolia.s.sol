// DRAFT - NOT AUDITED - TESTNET ONLY.
// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {Script} from "forge-std/Script.sol";
import {console2} from "forge-std/console2.sol";
import {SICEscrowV04} from "../contracts/SICEscrowV04.sol";
import {BlocklistMockUSDC} from "../contracts/mocks/BlocklistMockUSDC.sol";

/// @notice Deploys the SICEscrowV04 draft plus a blocklist-capable mock USDC to Base Sepolia ONLY.
/// @dev Refuses every other chain, including Base mainnet. The mock token is worthless testnet
///      scrip; never point a production escrow at it. `mainnetEnabled` is always false here.
///      Env: PRIVATE_KEY (deployer), FEE_RECIPIENT, ARBITER, optional FEE_BPS (default 50),
///      optional REVIEW_WINDOW seconds (default 90, so the finalize path can be exercised live;
///      the design's suggested production value is 3 days).
contract DeployV04BaseSepolia is Script {
    uint256 internal constant BASE_SEPOLIA = 84532;

    function run() external {
        if (block.chainid != BASE_SEPOLIA) {
            revert("DeployV04BaseSepolia: testnet only, requires Base Sepolia (84532)");
        }

        address treasury = vm.envAddress("FEE_RECIPIENT");
        address arbiter = vm.envAddress("ARBITER");

        uint256 feeRaw = vm.envOr("FEE_BPS", uint256(50));
        if (feeRaw > type(uint16).max) revert("DeployV04BaseSepolia: FEE_BPS does not fit in uint16");
        uint16 feeBps = uint16(feeRaw);

        uint256 reviewRaw = vm.envOr("REVIEW_WINDOW", uint256(90));
        if (reviewRaw > type(uint64).max) revert("DeployV04BaseSepolia: REVIEW_WINDOW does not fit in uint64");
        uint64 reviewWindow = uint64(reviewRaw);

        uint256 deployerKey = vm.envUint("PRIVATE_KEY");

        vm.startBroadcast(deployerKey);
        BlocklistMockUSDC usdc = new BlocklistMockUSDC();
        SICEscrowV04 escrow = new SICEscrowV04(address(usdc), treasury, arbiter, feeBps, reviewWindow, false);
        vm.stopBroadcast();

        console2.log("MOCK_USDC", address(usdc));
        console2.log("ESCROW_V04", address(escrow));
        console2.log("CHAIN_ID", block.chainid);
        console2.log("MAINNET_ENABLED", uint256(0));
        console2.log("FEE_BPS", uint256(feeBps));
        console2.log("REVIEW_WINDOW", uint256(reviewWindow));
        console2.log("NOT_AUDITED", uint256(1));
    }
}
