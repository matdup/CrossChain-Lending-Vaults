// SPDX-License-Identifier: BUSL-1.1
pragma solidity ^0.8.18;

import "@openzeppelin/contracts/token/ERC20/IERC20.sol";

/// @title IDebtToken - Interface for debt tokens
/// @notice Represents borrowed amounts with interest accrual
interface IDebtToken is IERC20 {
    /// @notice Mints debt tokens to a user
    /// @param to Address to mint to
    /// @param amount Amount to mint
    function mint(address to, uint256 amount) external;
    
    /// @notice Burns debt tokens from a user
    /// @param from Address to burn from
    /// @param amount Amount to burn
    function burn(address from, uint256 amount) external;
    
    /// @notice Gets the current borrow index
    /// @return Current borrow index
    function getBorrowIndex() external view returns (uint256);
    
    /// @notice Gets the scaled balance of a user
    /// @param user User address
    /// @return Scaled balance
    function scaledBalanceOf(address user) external view returns (uint256);
    
}