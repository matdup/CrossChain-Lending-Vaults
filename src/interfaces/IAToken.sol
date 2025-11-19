// SPDX-License-Identifier: BUSL-1.1
pragma solidity ^0.8.18;

import "@openzeppelin/contracts/token/ERC20/IERC20.sol";

/// @title IAToken - Interface for vault share tokens
/// @notice Represents shares in a lending pool with rebasing functionality
interface IAToken is IERC20 {
    /// @notice Mints aTokens to a user
    /// @param to Address to mint to
    /// @param amount Amount to mint
    function mint(address to, uint256 amount) external;
    
    /// @notice Burns aTokens from a user
    /// @param from Address to burn from
    /// @param amount Amount to burn
    function burn(address from, uint256 amount) external;
    
    /// @notice Gets the underlying asset address
    /// @return Address of the underlying token
    function asset() external view returns (address);
    
    /// @notice Converts shares to assets
    /// @param shares Amount of shares
    /// @return assets Amount of underlying assets
    function convertToAssets(uint256 shares) external view returns (uint256 assets);
    
    /// @notice Converts assets to shares
    /// @param assets Amount of assets
    /// @return shares Amount of shares
    function convertToShares(uint256 assets) external view returns (uint256 shares);
    
}

