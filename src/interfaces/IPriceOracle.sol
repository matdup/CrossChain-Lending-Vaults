// SPDX-License-Identifier: BUSL-1.1
pragma solidity ^0.8.18;

/// @title IPriceOracle - Interface for price feed oracles
/// @notice Provides price data for tokens with validation and freshness checks
interface IPriceOracle {
    /// @notice Gets the current price for a token
    /// @param token Address of the token
    /// @return price Current price with defined precision
    function getPrice(address token) external view returns (uint256 price);
    
    /// @notice Gets price with additional metadata
    /// @param token Address of the token
    /// @return price Current price
    /// @return timestamp When the price was last updated
    /// @return confidence Confidence score of the price
    function getPriceWithMetadata(address token) 
        external 
        view 
        returns (uint256 price, uint256 timestamp, uint256 confidence);
    
    /// @notice Checks if a price is valid and fresh
    /// @param token Address of the token
    /// @return isValid True if price is valid and fresh
    function isPriceValid(address token) external view returns (bool isValid);
    
    /// @notice Updates price for a token (restricted to updaters)
    /// @param token Address of the token
    /// @param price New price value
    /// @param confidence Confidence score
    function updatePrice(address token, uint256 price, uint256 confidence) external;
    
}