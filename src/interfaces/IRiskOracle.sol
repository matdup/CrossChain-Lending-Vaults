// SPDX-License-Identifier: BUSL-1.1
pragma solidity ^0.8.18;

/// @title IRiskOracle - Interface for risk assessment oracle
/// @notice Provides risk metrics and volatility data
interface IRiskOracle {
    /// @notice Risk level enumeration
    enum RiskLevel {
        VERY_LOW,
        LOW,
        MEDIUM,
        HIGH,
        VERY_HIGH,
        EXTREME
    }
    
    /// @notice Risk assessment structure
    struct RiskAssessment {
        uint256 volatilityScore;
        uint256 liquidityScore;
        uint256 marketCapScore;
        uint256 sentimentScore;
        uint256 overallRiskScore;
        uint256 lastUpdate;
        uint256 confidence;
        RiskLevel riskLevel;
    }
    
    /// @notice Gets risk assessment for a token
    /// @param token Address of the token
    /// @return assessment Full risk assessment
    function getRiskAssessment(address token) 
        external 
        view 
        returns (RiskAssessment memory assessment);
    
    /// @notice Gets current risk level for a token
    /// @param token Address of the token
    /// @return riskLevel Current risk level
    function getRiskLevel(address token) external view returns (RiskLevel riskLevel);
    
    /// @notice Checks if token meets risk requirements
    /// @param token Address of the token
    /// @param maxAllowedRisk Maximum allowed risk level
    /// @return meetsRequirements True if token meets requirements
    function meetsRiskRequirements(address token, RiskLevel maxAllowedRisk) 
        external 
        view 
        returns (bool meetsRequirements);
        
}