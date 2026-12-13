// DRAFT - NOT AUDITED - TESTNET ONLY. Not real USDC. No value.
// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {ERC20} from "@openzeppelin/contracts/token/ERC20/ERC20.sol";
import {Ownable} from "@openzeppelin/contracts/access/Ownable.sol";
import {SicSupportedChain} from "../../src/SicSupportedChain.sol";

/// @title BlocklistMockUSDC
/// @notice Testnet stand-in for Circle USDC with a blocklist, used to exercise the
///         SICEscrowV04 pull-payment recovery paths on Base Sepolia.
/// @dev Mirrors the one Circle behaviour that matters for v0.4: a transfer whose
///      sender or recipient is blocklisted reverts. Mint is public and unlimited;
///      this token is not a dollar claim and must never back a production escrow.
///      The chain guard refuses Base mainnet.
contract BlocklistMockUSDC is SicSupportedChain, ERC20, Ownable {
    mapping(address account => bool blocked) public blocklisted;

    event BlocklistUpdated(address indexed account, bool blocked);

    error Blocklisted(address account);

    constructor() ERC20("Blocklist Mock USDC (SIC testnet)", "mUSDC") Ownable(msg.sender) {
        _requireSupportedChain();
    }

    function decimals() public pure override returns (uint8) {
        return 6;
    }

    /// @notice Mints arbitrary test balances. There is no supply cap.
    function mint(address to, uint256 amount) external {
        _mint(to, amount);
    }

    /// @notice Adds or removes an account from the blocklist. Owner only, like Circle's blacklister.
    function setBlocklisted(address account, bool blocked) external onlyOwner {
        blocklisted[account] = blocked;
        emit BlocklistUpdated(account, blocked);
    }

    function _update(address from, address to, uint256 value) internal override {
        if (blocklisted[from]) revert Blocklisted(from);
        if (blocklisted[to]) revert Blocklisted(to);
        super._update(from, to, value);
    }
}
