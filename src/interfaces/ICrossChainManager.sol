// SPDX-License-Identifier: BUSL-1.1
pragma solidity ^0.8.18;

/// @title ICrossChainManager - Interface for cross-chain operations
/// @notice Handles cross-chain messaging and asset transfers
interface ICrossChainManager {
    /// @notice Sends funds to another chain
    /// @param destinationChainId ID of the destination chain
    /// @param destinationVault Address of the vault on destination chain
    /// @param token Address of the token to transfer
    /// @param amount Amount to transfer
    /// @return messageId ID of the cross-chain message
    function sendCrossChain(
        uint64 destinationChainId,
        address destinationVault,
        address token,
        uint256 amount
    ) external returns (bytes32 messageId);
    
    /// @notice Receives cross-chain message (called by relayer)
    /// @param sourceChainId ID of the source chain
    /// @param sourceVault Address of the source vault
    /// @param messageId ID of the message
    /// @param token Address of the token
    /// @param amount Amount received
    /// @param user Address of the recipient user
    function receiveCrossChain(
        uint64 sourceChainId,
        address sourceVault,
        bytes32 messageId,
        address token,
        uint256 amount,
        address user
    ) external;
    
    /// @notice Gets chain configuration
    /// @param chainId ID of the chain
    /// @return isSupported Whether the chain is supported
    /// @return maxTransferLimit Maximum transfer limit
    /// @return feePercentage Fee percentage in basis points
    function getChainConfig(uint64 chainId) 
        external 
        view 
        returns (bool isSupported, uint256 maxTransferLimit, uint256 feePercentage);
    
    /// @notice Checks if a chain is supported
    /// @param chainId ID of the chain
    /// @return True if supported
    function isChainSupported(uint64 chainId) external view returns (bool);
    
}