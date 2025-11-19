// SPDX-License-Identifier: BUSL-1.1
pragma solidity ^0.8.18;

/// @title IInterestRateModel - Interface for interest rate calculations
interface IInterestRateModel {
    function calculateInterestRates(
        address token,
        uint256 totalBorrows,
        uint256 totalLiquidity
    ) external returns (uint256 borrowRate, uint256 supplyRate);
    
    function getCurrentRates(address token) external view returns (uint256 borrowRate, uint256 supplyRate);
    
}