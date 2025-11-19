// SPDX-License-Identifier: BUSL-1.1
pragma solidity ^0.8.18;

/// @title ILiquidationEngine - Interface for liquidation system
/// @notice Handles liquidations of undercollateralized positions
interface ILiquidationEngine {
    /// @notice Executes a liquidation
    /// @param user Address of the user to liquidate
    /// @param collateralToken Token used as collateral
    /// @param debtToken Token representing the debt
    /// @param debtAmount Amount of debt to repay
    /// @return liquidationId ID of the liquidation
    function executeLiquidation(
        address user,
        address collateralToken,
        address debtToken,
        uint256 debtAmount
    ) external returns (bytes32 liquidationId);
    
    /// @notice Checks if a position is liquidatable
    /// @param user Address of the user
    /// @param collateralToken Collateral token address
    /// @return liquidatable True if position can be liquidated
    function isLiquidatable(address user, address collateralToken) 
        external 
        view 
        returns (bool liquidatable);
    
    /// @notice Calculates maximum liquidation amount
    /// @param user Address of the user
    /// @param collateralToken Collateral token
    /// @param debtToken Debt token
    /// @return maxLiquidationAmount Maximum amount that can be liquidated
    function calculateMaxLiquidation(
        address user,
        address collateralToken,
        address debtToken
    ) external view returns (uint256 maxLiquidationAmount);
    
}