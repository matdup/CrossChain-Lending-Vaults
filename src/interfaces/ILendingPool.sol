// SPDX-License-Identifier: BUSL-1.1
pragma solidity ^0.8.18;

/// @title ILendingPool - Interface for lending pool operations
interface ILendingPool {
    struct UserPosition {
        uint256 collateralBalance;
        uint256 borrowBalance;
        uint256 borrowIndex;
        uint256 lastUpdateTimestamp;
    }

    struct Market {
        bool isActive;
        uint256 totalBorrows;
        uint256 totalLiquidity;
        uint256 borrowIndex;
        uint256 reserveFactor;
        uint256 exchangeRate;
        uint256 lastUpdateTimestamp;
        address aToken;
        address debtToken;
    }

    function deposit(address token, uint256 amount, bool useAsCollateral) external;
    function borrow(address token, uint256 amount) external;
    function repay(address token, uint256 amount) external;
    function withdrawCollateral(address token, uint256 amount) external;
    function getUserPosition(address user, address token) external view returns (UserPosition memory);
    function getUserCollaterals(address user) external view returns (address[] memory);
    function getMarket(address token) external view returns (Market memory);
    
}