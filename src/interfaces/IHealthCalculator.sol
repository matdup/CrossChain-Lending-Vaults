// SPDX-License-Identifier: BUSL-1.1
pragma solidity ^0.8.18;

/// @title IHealthCalculator - Interface for health factor calculations
interface IHealthCalculator {
    struct HealthStatus {
        uint256 healthFactor;
        uint256 collateralValue;
        uint256 debtValue;
        uint256 maxBorrowCapacity;
        uint256 liquidationThreshold;
        bool isLiquidatable;
        uint256 timestamp;
    }

    function calculateHealthFactor(
        address user,
        address collateralToken,
        uint256 collateralAmount,
        address debtToken,
        uint256 debtAmount
    ) external returns (HealthStatus memory);

    function isPositionLiquidatable(address user, address collateralToken) external view returns (bool);
    
    function getLiquidationBonus(address collateralToken) external view returns (uint256);
    
}