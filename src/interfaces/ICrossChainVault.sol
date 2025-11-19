// SPDX-License-Identifier: BUSL-1.1
pragma solidity ^0.8.18;

/// @title ICrossChainVault - Interface for cross-chain vault operations
interface ICrossChainVault {
    struct CrossChainPosition {
        uint64 chainId;
        uint256 shares;
        uint256 timestamp;
        bool isActive;
    }

    function depositCrossChain(uint64 chainId, uint256 assets) external returns (bytes32 messageId);
    function withdrawCrossChain(uint64 chainId, uint256 shares) external returns (bytes32 messageId);
    function processCrossChainWithdrawal(uint64 sourceChainId, bytes32 messageId, uint256 assets, address user) external;
    function getUserCrossChainPositions(address user) external view returns (CrossChainPosition[] memory);
    
}