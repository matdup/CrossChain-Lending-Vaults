// SPDX-License-Identifier: BUSL-1.1
pragma solidity ^0.8.18;

/// @title IStrategy - Interface for yield farming strategies
/// @notice Standard interface for all yield strategies
interface IStrategy {
    /// @notice Harvests yields and manages positions
    function harvest() external;
    
    /// @notice Withdraws assets from strategy
    /// @param amount Amount to withdraw
    /// @return Amount actually withdrawn
    function withdraw(uint256 amount) external returns (uint256);
    
    /// @notice Estimated total assets managed by strategy
    /// @return Total estimated assets
    function estimatedTotalAssets() external view returns (uint256);
    
    /// @notice Check if strategy should be harvested
    /// @return True if harvest conditions are met
    function shouldHarvest() external view returns (bool);
    
    /// @notice Check if strategy should be tended (rebalanced)
    /// @return True if tend conditions are met
    function shouldTend() external view returns (bool);
    
    /// @notice Emergency exit from all positions
    function emergencyExit() external;
    
    /// @notice Migrate to new strategy
    /// @param newStrategy Address of new strategy
    function migrate(address newStrategy) external;
    
}