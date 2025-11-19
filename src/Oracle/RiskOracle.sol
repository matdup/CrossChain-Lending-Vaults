// SPDX-License-Identifier: BUSL-1.1
pragma solidity ^0.8.18;

import "@openzeppelin/contracts/access/AccessControl.sol";
import "@openzeppelin/contracts/security/Pausable.sol";

/// @title RiskOracle - Advanced risk assessment oracle for DeFi protocols
/// @author Mat
/// @notice Provides real-time risk metrics, volatility data, and market sentiment analysis
/// @dev Implements sophisticated risk models with multi-factor analysis
contract RiskOracle is AccessControl, Pausable {
    bytes32 public constant ADMIN_ROLE = keccak256("ADMIN_ROLE");
    bytes32 public constant UPDATER_ROLE = keccak256("UPDATER_ROLE");
    bytes32 public constant CONSUMER_ROLE = keccak256("CONSUMER_ROLE");

    /// @notice Comprehensive risk assessment structure
    struct RiskAssessment {
        uint256 volatilityScore; // 0-10000 (basis points)
        uint256 liquidityScore; // 0-10000 (basis points)
        uint256 marketCapScore; // 0-10000 (basis points)
        uint256 sentimentScore; // 0-10000 (basis points)
        uint256 overallRiskScore; // 0-10000 (basis points)
        uint256 lastUpdate;
        uint256 confidence;
        RiskLevel riskLevel;
    }

    /// @notice Historical volatility data
    struct VolatilityData {
        uint256 dailyVolatility; // 24h volatility (basis points)
        uint256 weeklyVolatility; // 7d volatility (basis points)
        uint256 monthlyVolatility; // 30d volatility (basis points)
        uint256 lastUpdate;
    }

    /// @notice Liquidity metrics structure
    struct LiquidityMetrics {
        uint256 totalLiquidity; // Total liquidity across DEXs
        uint256 liquidityDepth; // Liquidity depth score
        uint256 concentrationRisk; // Concentration risk (basis points)
        uint256 slippageFactor; // Average slippage (basis points)
    }

    /// @notice Risk level enumeration
    enum RiskLevel {
        VERY_LOW,
        LOW,
        MEDIUM,
        HIGH,
        VERY_HIGH,
        EXTREME
    }

    /// @notice Token risk configuration
    struct TokenRiskConfig {
        bool isActive;
        uint256 volatilityThreshold;
        uint256 liquidityThreshold;
        uint256 marketCapThreshold;
        uint256 maxRiskScore;
        address[] dataSources;
    }

    // Storage mappings
    mapping(address => RiskAssessment) public riskAssessments;
    mapping(address => VolatilityData) public volatilityData;
    mapping(address => LiquidityMetrics) public liquidityMetrics;
    mapping(address => TokenRiskConfig) public tokenRiskConfigs;
    mapping(address => uint256[]) public priceHistory; // Circular buffer for prices
    mapping(address => uint256) public historyPointers;

    // Constants
    uint256 public constant BASIS_POINTS = 10000;
    uint256 public constant MAX_HISTORY = 720; // 30 days of hourly data
    uint256 public constant UPDATE_COOLDOWN = 1 hours;

    // Events
    event RiskAssessmentUpdated(
        address indexed token, uint256 overallRiskScore, RiskLevel riskLevel, uint256 timestamp
    );

    event VolatilityDataUpdated(
        address indexed token, uint256 dailyVolatility, uint256 weeklyVolatility, uint256 monthlyVolatility
    );

    event LiquidityMetricsUpdated(
        address indexed token, uint256 totalLiquidity, uint256 liquidityDepth, uint256 concentrationRisk
    );

    event TokenRiskConfigUpdated(
        address indexed token, uint256 volatilityThreshold, uint256 liquidityThreshold, uint256 marketCapThreshold
    );

    event RiskThresholdBreached(address indexed token, uint256 riskScore, RiskLevel riskLevel, string metric);

    /// @notice Initializes the RiskOracle contract
    constructor() {
        _setupRole(DEFAULT_ADMIN_ROLE, msg.sender);
        _setupRole(ADMIN_ROLE, msg.sender);
        _setupRole(UPDATER_ROLE, msg.sender);
    }

    /// @notice Updates comprehensive risk assessment for a token
    /// @param token Address of the token
    /// @param volatilityScore Volatility score (0-10000)
    /// @param liquidityScore Liquidity score (0-10000)
    /// @param marketCapScore Market cap score (0-10000)
    /// @param sentimentScore Market sentiment score (0-10000)
    /// @param confidence Confidence in the assessment (0-10000)
    function updateRiskAssessment(
        address token,
        uint256 volatilityScore,
        uint256 liquidityScore,
        uint256 marketCapScore,
        uint256 sentimentScore,
        uint256 confidence
    ) external whenNotPaused onlyRole(UPDATER_ROLE) {
        require(token != address(0), "Invalid token address");
        require(tokenRiskConfigs[token].isActive, "Token not configured");
        require(confidence <= BASIS_POINTS, "Invalid confidence score");

        // Validate individual scores
        _validateRiskScore(volatilityScore, "Volatility");
        _validateRiskScore(liquidityScore, "Liquidity");
        _validateRiskScore(marketCapScore, "MarketCap");
        _validateRiskScore(sentimentScore, "Sentiment");

        // Calculate overall risk score (weighted average)
        uint256 overallRiskScore =
            _calculateOverallRisk(volatilityScore, liquidityScore, marketCapScore, sentimentScore);

        // Determine risk level
        RiskLevel riskLevel = _determineRiskLevel(overallRiskScore);

        // Update storage
        riskAssessments[token] = RiskAssessment({
            volatilityScore: volatilityScore,
            liquidityScore: liquidityScore,
            marketCapScore: marketCapScore,
            sentimentScore: sentimentScore,
            overallRiskScore: overallRiskScore,
            lastUpdate: block.timestamp,
            confidence: confidence,
            riskLevel: riskLevel
        });

        // Check for threshold breaches
        _checkRiskThresholds(token, overallRiskScore, riskLevel);

        emit RiskAssessmentUpdated(token, overallRiskScore, riskLevel, block.timestamp);
    }

    /// @notice Updates volatility data for a token
    /// @param token Address of the token
    /// @param dailyVolatility 24-hour volatility (basis points)
    /// @param weeklyVolatility 7-day volatility (basis points)
    /// @param monthlyVolatility 30-day volatility (basis points)
    function updateVolatilityData(
        address token,
        uint256 dailyVolatility,
        uint256 weeklyVolatility,
        uint256 monthlyVolatility
    ) external whenNotPaused onlyRole(UPDATER_ROLE) {
        require(token != address(0), "Invalid token address");

        volatilityData[token] = VolatilityData({
            dailyVolatility: dailyVolatility,
            weeklyVolatility: weeklyVolatility,
            monthlyVolatility: monthlyVolatility,
            lastUpdate: block.timestamp
        });

        emit VolatilityDataUpdated(token, dailyVolatility, weeklyVolatility, monthlyVolatility);
    }

    /// @notice Updates liquidity metrics for a token
    /// @param token Address of the token
    /// @param totalLiquidity Total liquidity across DEXs
    /// @param liquidityDepth Liquidity depth score
    /// @param concentrationRisk Concentration risk (basis points)
    /// @param slippageFactor Average slippage (basis points)
    function updateLiquidityMetrics(
        address token,
        uint256 totalLiquidity,
        uint256 liquidityDepth,
        uint256 concentrationRisk,
        uint256 slippageFactor
    ) external whenNotPaused onlyRole(UPDATER_ROLE) {
        require(token != address(0), "Invalid token address");

        liquidityMetrics[token] = LiquidityMetrics({
            totalLiquidity: totalLiquidity,
            liquidityDepth: liquidityDepth,
            concentrationRisk: concentrationRisk,
            slippageFactor: slippageFactor
        });

        emit LiquidityMetricsUpdated(token, totalLiquidity, liquidityDepth, concentrationRisk);
    }

    /// @notice Records price for volatility calculation
    /// @param token Address of the token
    /// @param price Current price
    function recordPrice(address token, uint256 price) external whenNotPaused onlyRole(UPDATER_ROLE) {
        require(token != address(0), "Invalid token address");
        require(price > 0, "Invalid price");

        uint256 pointer = historyPointers[token];
        if (priceHistory[token].length < MAX_HISTORY) {
            priceHistory[token].push(price);
        } else {
            priceHistory[token][pointer] = price;
            historyPointers[token] = (pointer + 1) % MAX_HISTORY;
        }
    }

    /// @notice Gets comprehensive risk assessment for a token
    /// @param token Address of the token
    /// @return assessment Full risk assessment
    function getRiskAssessment(address token)
        external
        view
        whenNotPaused
        onlyRole(CONSUMER_ROLE)
        returns (RiskAssessment memory assessment)
    {
        require(tokenRiskConfigs[token].isActive, "Token not configured");
        assessment = riskAssessments[token];
        require(assessment.lastUpdate > 0, "No risk assessment available");

        return assessment;
    }

    /// @notice Gets current risk level for a token
    /// @param token Address of the token
    /// @return riskLevel Current risk level
    function getRiskLevel(address token)
        external
        view
        whenNotPaused
        onlyRole(CONSUMER_ROLE)
        returns (RiskLevel riskLevel)
    {
        require(tokenRiskConfigs[token].isActive, "Token not configured");
        RiskAssessment memory assessment = riskAssessments[token];
        require(assessment.lastUpdate > 0, "No risk assessment available");

        return assessment.riskLevel;
    }

    /// @notice Checks if a token meets risk requirements for lending
    /// @param token Address of the token
    /// @param maxAllowedRisk Maximum allowed risk level
    /// @return meetsRequirements True if token meets risk requirements
    function meetsRiskRequirements(address token, RiskLevel maxAllowedRisk)
        external
        view
        returns (bool meetsRequirements)
    {
        if (!tokenRiskConfigs[token].isActive) return false;

        RiskAssessment memory assessment = riskAssessments[token];
        if (assessment.lastUpdate == 0) return false;

        return uint256(assessment.riskLevel) <= uint256(maxAllowedRisk);
    }

    /// @notice Configures risk parameters for a token
    /// @param token Address of the token
    /// @param volatilityThreshold Volatility threshold (basis points)
    /// @param liquidityThreshold Liquidity threshold (basis points)
    /// @param marketCapThreshold Market cap threshold
    /// @param maxRiskScore Maximum allowed risk score
    function configureTokenRisk(
        address token,
        uint256 volatilityThreshold,
        uint256 liquidityThreshold,
        uint256 marketCapThreshold,
        uint256 maxRiskScore
    ) external onlyRole(ADMIN_ROLE) {
        require(token != address(0), "Invalid token address");
        require(maxRiskScore <= BASIS_POINTS, "Invalid max risk score");

        tokenRiskConfigs[token] = TokenRiskConfig({
            isActive: true,
            volatilityThreshold: volatilityThreshold,
            liquidityThreshold: liquidityThreshold,
            marketCapThreshold: marketCapThreshold,
            maxRiskScore: maxRiskScore,
            dataSources: new address[](0)
        });

        emit TokenRiskConfigUpdated(token, volatilityThreshold, liquidityThreshold, marketCapThreshold);
    }

    /// @notice Calculates volatility from price history
    /// @param token Address of the token
    /// @param periods Number of periods to calculate
    /// @return volatility Calculated volatility (basis points)
    function calculateVolatility(address token, uint256 periods) external view returns (uint256 volatility) {
        require(periods > 1, "Insufficient periods");
        uint256[] memory prices = priceHistory[token];
        require(prices.length >= periods, "Insufficient price history");

        return _calculateVolatility(prices, periods);
    }

    // Internal functions

    /// @notice Calculates overall risk score from components
    function _calculateOverallRisk(
        uint256 volatilityScore,
        uint256 liquidityScore,
        uint256 marketCapScore,
        uint256 sentimentScore
    ) internal pure returns (uint256) {
        // Weighted average with emphasis on volatility and liquidity
        uint256 totalWeight = 40 + 30 + 20 + 10; // 100 total
        uint256 weightedSum =
            (volatilityScore * 40) + (liquidityScore * 30) + (marketCapScore * 20) + (sentimentScore * 10);

        return weightedSum / totalWeight;
    }

    /// @notice Determines risk level from score
    function _determineRiskLevel(uint256 riskScore) internal pure returns (RiskLevel) {
        if (riskScore < 1000) return RiskLevel.VERY_LOW;
        if (riskScore < 2500) return RiskLevel.LOW;
        if (riskScore < 5000) return RiskLevel.MEDIUM;
        if (riskScore < 7500) return RiskLevel.HIGH;
        if (riskScore < 9000) return RiskLevel.VERY_HIGH;
        return RiskLevel.EXTREME;
    }

    /// @notice Validates risk score bounds
    function _validateRiskScore(uint256 score, string memory metric) internal pure {
        require(score <= BASIS_POINTS, string(abi.encodePacked(metric, " score too high")));
    }

    /// @notice Checks for risk threshold breaches
    function _checkRiskThresholds(address token, uint256 riskScore, RiskLevel riskLevel) internal {
        TokenRiskConfig memory config = tokenRiskConfigs[token];

        if (riskScore > config.maxRiskScore) {
            emit RiskThresholdBreached(token, riskScore, riskLevel, "OverallRisk");
        }

        RiskAssessment memory assessment = riskAssessments[token];
        if (assessment.volatilityScore > config.volatilityThreshold) {
            emit RiskThresholdBreached(token, riskScore, riskLevel, "Volatility");
        }

        if (assessment.liquidityScore < config.liquidityThreshold) {
            emit RiskThresholdBreached(token, riskScore, riskLevel, "Liquidity");
        }
    }

    /// @notice Calculates volatility from price array
    function _calculateVolatility(uint256[] memory prices, uint256 periods) internal pure returns (uint256) {
        require(prices.length >= periods, "Insufficient data");

        // Calculate mean
        uint256 sum = 0;
        for (uint256 i = 0; i < periods; i++) {
            sum += prices[i];
        }
        uint256 mean = sum / periods;

        // Calculate variance
        uint256 variance = 0;
        for (uint256 i = 0; i < periods; i++) {
            if (prices[i] > mean) {
                variance += (prices[i] - mean) * (prices[i] - mean);
            } else {
                variance += (mean - prices[i]) * (mean - prices[i]);
            }
        }
        variance /= periods;

        // Calculate standard deviation (volatility)
        uint256 volatility = _sqrt(variance);

        // Convert to basis points relative to mean
        return (volatility * BASIS_POINTS) / mean;
    }

    /// @notice Square root implementation (Babylonian method)
    function _sqrt(uint256 x) internal pure returns (uint256 y) {
        if (x == 0) return 0;

        uint256 z = (x + 1) / 2;
        y = x;
        while (z < y) {
            y = z;
            z = (x / z + z) / 2;
        }
        return y;
    }

    /// @notice Gets price history for a token
    function getPriceHistory(address token) external view returns (uint256[] memory) {
        return priceHistory[token];
    }

    /// @notice Gets volatility data for a token
    function getVolatilityData(address token) external view returns (VolatilityData memory) {
        return volatilityData[token];
    }

    function pause() external onlyRole(ADMIN_ROLE) {
        _pause();
    }

    function unpause() external onlyRole(ADMIN_ROLE) {
        _unpause();
    }
}
