// SPDX-License-Identifier: BUSL-1.1
pragma solidity ^0.8.18;

import "@openzeppelin/contracts/access/AccessControl.sol";
import "@openzeppelin/contracts/security/Pausable.sol";

/// @title PriceOracle - Decentralized price feed oracle with multi-source aggregation
/// @author Mat
/// @notice Provides secure and reliable price data for DeFi protocols with fallback mechanisms
/// @dev Implements price aggregation, validation, and circuit breaker patterns
contract PriceOracle is AccessControl, Pausable {
    bytes32 public constant ADMIN_ROLE = keccak256("ADMIN_ROLE");
    bytes32 public constant UPDATER_ROLE = keccak256("UPDATER_ROLE");
    bytes32 public constant CONSUMER_ROLE = keccak256("CONSUMER_ROLE");

    /// @notice Price data structure with metadata
    struct PriceData {
        uint256 price; // Price with 8 decimals precision
        uint256 timestamp; // Block timestamp when price was updated
        uint256 blockNumber; // Block number when price was updated
        uint256 confidence; // Confidence score (0-10000 basis points)
        address source; // Address that provided the price
    }

    /// @notice Token configuration structure
    struct TokenConfig {
        bool isActive;
        uint256 heartbeat; // Maximum time between updates
        uint256 deviationThreshold; // Maximum price deviation (basis points)
        uint256 maxPrice; // Maximum allowed price
        uint256 minPrice; // Minimum allowed price
        address[] sources; // Approved price sources
    }

    /// @notice Price source structure
    struct PriceSource {
        bool isActive;
        uint256 weight; // Weight in aggregation (basis points)
        uint256 lastUpdate;
        uint256 maxDelay; // Maximum allowed delay
    }

    // Storage mappings
    mapping(address => PriceData) public prices;
    mapping(address => TokenConfig) public tokenConfigs;
    mapping(address => mapping(address => PriceSource)) public priceSources; // token => source => config
    mapping(address => uint256) public lastAggregation; // token => timestamp

    // Constants
    uint256 public constant PRICE_PRECISION = 1e8;
    uint256 public constant BASIS_POINTS = 10000;
    uint256 public constant MAX_HEARTBEAT = 24 hours;
    uint256 public constant MAX_DEVIATION = 5000; // 50% maximum deviation

    // Events
    event PriceUpdated(
        address indexed token, uint256 price, uint256 timestamp, address indexed source, uint256 confidence
    );

    event TokenConfigUpdated(
        address indexed token, uint256 heartbeat, uint256 deviationThreshold, uint256 maxPrice, uint256 minPrice
    );

    event PriceSourceAdded(address indexed token, address indexed source, uint256 weight, uint256 maxDelay);

    event PriceSourceRemoved(address indexed token, address indexed source);

    event CircuitBreakerTriggered(address indexed token, uint256 deviation, string reason);

    event PriceAggregated(address indexed token, uint256 aggregatedPrice, uint256 timestamp, uint256 sourceCount);

    /// @notice Initializes the PriceOracle contract
    /// @dev Sets up default admin roles
    constructor() {
        _setupRole(DEFAULT_ADMIN_ROLE, msg.sender);
        _setupRole(ADMIN_ROLE, msg.sender);
        _setupRole(UPDATER_ROLE, msg.sender);
    }

    /// @notice Updates price for a token from a single source
    /// @param token Address of the token
    /// @param price Price with PRICE_PRECISION decimals
    /// @param confidence Confidence score (0-10000 basis points)
    function updatePrice(address token, uint256 price, uint256 confidence)
        external
        whenNotPaused
        onlyRole(UPDATER_ROLE)
    {
        require(token != address(0), "Invalid token address");
        require(price > 0, "Price must be positive");
        require(confidence <= BASIS_POINTS, "Invalid confidence score");

        TokenConfig memory config = tokenConfigs[token];
        require(config.isActive, "Token not configured");

        // Validate price source
        require(priceSources[token][msg.sender].isActive, "Price source not approved");

        // Validate price against configured limits
        _validatePrice(token, price);

        // Update individual source price
        prices[token] = PriceData({
            price: price,
            timestamp: block.timestamp,
            blockNumber: block.number,
            confidence: confidence,
            source: msg.sender
        });

        // Trigger aggregation if conditions are met
        _triggerAggregation(token);

        emit PriceUpdated(token, price, block.timestamp, msg.sender, confidence);
    }

    /// @notice Updates prices for multiple tokens in batch
    /// @param tokens Array of token addresses
    /// @param pricesArray Array of prices
    /// @param confidences Array of confidence scores
    function updatePricesBatch(
        address[] calldata tokens,
        uint256[] calldata pricesArray,
        uint256[] calldata confidences
    ) external whenNotPaused onlyRole(UPDATER_ROLE) {
        require(tokens.length == pricesArray.length, "Array length mismatch");
        require(tokens.length == confidences.length, "Array length mismatch");

        for (uint256 i = 0; i < tokens.length; i++) {
            updatePrice(tokens[i], pricesArray[i], confidences[i]);
        }
    }

    /// @notice Gets the current price for a token
    /// @param token Address of the token
    /// @return price Current price with PRICE_PRECISION decimals
    function getPrice(address token) external view whenNotPaused onlyRole(CONSUMER_ROLE) returns (uint256 price) {
        require(tokenConfigs[token].isActive, "Token not configured");

        PriceData memory priceData = prices[token];
        require(priceData.timestamp > 0, "Price not available");

        // Check if price is stale
        require(block.timestamp - priceData.timestamp <= tokenConfigs[token].heartbeat, "Price is stale");

        return priceData.price;
    }

    /// @notice Gets price with additional validation
    /// @param token Address of the token
    /// @return price Current price
    /// @return timestamp When the price was last updated
    /// @return confidence Confidence score of the price
    function getPriceWithMetadata(address token)
        external
        view
        whenNotPaused
        onlyRole(CONSUMER_ROLE)
        returns (uint256 price, uint256 timestamp, uint256 confidence)
    {
        PriceData memory priceData = prices[token];
        require(priceData.timestamp > 0, "Price not available");
        require(block.timestamp - priceData.timestamp <= tokenConfigs[token].heartbeat, "Price is stale");

        return (priceData.price, priceData.timestamp, priceData.confidence);
    }

    /// @notice Configures a token for price feeds
    /// @param token Address of the token
    /// @param heartbeat Maximum time between price updates
    /// @param deviationThreshold Maximum allowed deviation between updates
    /// @param maxPrice Maximum allowed price
    /// @param minPrice Minimum allowed price
    function configureToken(
        address token,
        uint256 heartbeat,
        uint256 deviationThreshold,
        uint256 maxPrice,
        uint256 minPrice
    ) external onlyRole(ADMIN_ROLE) {
        require(token != address(0), "Invalid token address");
        require(heartbeat <= MAX_HEARTBEAT, "Heartbeat too long");
        require(deviationThreshold <= MAX_DEVIATION, "Deviation threshold too high");
        require(maxPrice > minPrice, "Invalid price range");

        tokenConfigs[token] = TokenConfig({
            isActive: true,
            heartbeat: heartbeat,
            deviationThreshold: deviationThreshold,
            maxPrice: maxPrice,
            minPrice: minPrice,
            sources: new address[](0)
        });

        emit TokenConfigUpdated(token, heartbeat, deviationThreshold, maxPrice, minPrice);
    }

    /// @notice Adds a price source for a token
    /// @param token Address of the token
    /// @param source Address of the price source
    /// @param weight Weight in aggregation (basis points)
    /// @param maxDelay Maximum allowed delay for this source
    function addPriceSource(address token, address source, uint256 weight, uint256 maxDelay)
        external
        onlyRole(ADMIN_ROLE)
    {
        require(tokenConfigs[token].isActive, "Token not configured");
        require(source != address(0), "Invalid source address");
        require(weight <= BASIS_POINTS, "Invalid weight");

        if (!priceSources[token][source].isActive) {
            tokenConfigs[token].sources.push(source);
        }

        priceSources[token][source] = PriceSource({isActive: true, weight: weight, lastUpdate: 0, maxDelay: maxDelay});

        emit PriceSourceAdded(token, source, weight, maxDelay);
    }

    /// @notice Removes a price source for a token
    /// @param token Address of the token
    /// @param source Address of the price source to remove
    function removePriceSource(address token, address source) external onlyRole(ADMIN_ROLE) {
        require(priceSources[token][source].isActive, "Source not active");

        priceSources[token][source].isActive = false;

        // Remove from sources array
        address[] storage sources = tokenConfigs[token].sources;
        for (uint256 i = 0; i < sources.length; i++) {
            if (sources[i] == source) {
                sources[i] = sources[sources.length - 1];
                sources.pop();
                break;
            }
        }

        emit PriceSourceRemoved(token, source);
    }

    /// @notice Triggers manual price aggregation for a token
    /// @param token Address of the token
    function triggerAggregation(address token) external onlyRole(UPDATER_ROLE) {
        _triggerAggregation(token);
    }

    /// @notice Checks if a price is valid and fresh
    /// @param token Address of the token
    /// @return isValid True if price is valid and fresh
    function isPriceValid(address token) external view returns (bool isValid) {
        if (!tokenConfigs[token].isActive) return false;

        PriceData memory priceData = prices[token];
        if (priceData.timestamp == 0) return false;

        return block.timestamp - priceData.timestamp <= tokenConfigs[token].heartbeat;
    }

    // Internal functions

    /// @notice Validates price against configured limits
    function _validatePrice(address token, uint256 price) internal view {
        TokenConfig memory config = tokenConfigs[token];

        require(price >= config.minPrice, "Price below minimum");
        require(price <= config.maxPrice, "Price above maximum");

        // Check deviation from current price if exists
        PriceData memory currentPrice = prices[token];
        if (currentPrice.timestamp > 0) {
            uint256 deviation = _calculateDeviation(currentPrice.price, price);
            if (deviation > config.deviationThreshold) {
                emit CircuitBreakerTriggered(token, deviation, "Price deviation too high");
                // In production, might pause the token or require admin approval
            }
        }
    }

    /// @notice Triggers price aggregation from multiple sources
    function _triggerAggregation(address token) internal {
        TokenConfig memory config = tokenConfigs[token];
        address[] memory sources = config.sources;

        if (sources.length == 0) return;

        uint256 totalWeight = 0;
        uint256 weightedSum = 0;
        uint256 validSources = 0;

        for (uint256 i = 0; i < sources.length; i++) {
            address source = sources[i];
            PriceSource memory sourceConfig = priceSources[token][source];

            if (sourceConfig.isActive && _isSourceFresh(token, source)) {
                PriceData memory sourcePrice = prices[token];
                if (sourcePrice.source == source && sourcePrice.timestamp > 0) {
                    weightedSum += sourcePrice.price * sourceConfig.weight;
                    totalWeight += sourceConfig.weight;
                    validSources++;
                }
            }
        }

        require(validSources > 0, "No valid price sources");
        require(totalWeight > 0, "No valid weights");

        uint256 aggregatedPrice = weightedSum / totalWeight;

        // Update the aggregated price
        prices[token] = PriceData({
            price: aggregatedPrice,
            timestamp: block.timestamp,
            blockNumber: block.number,
            confidence: (BASIS_POINTS * validSources) / sources.length,
            source: address(this) // Mark as aggregated
        });

        lastAggregation[token] = block.timestamp;

        emit PriceAggregated(token, aggregatedPrice, block.timestamp, validSources);
    }

    /// @notice Checks if a price source is fresh
    function _isSourceFresh(address token, address source) internal view returns (bool) {
        PriceSource memory sourceConfig = priceSources[token][source];
        PriceData memory priceData = prices[token];

        return priceData.source == source && block.timestamp - priceData.timestamp <= sourceConfig.maxDelay;
    }

    /// @notice Calculates percentage deviation between two prices
    function _calculateDeviation(uint256 oldPrice, uint256 newPrice) internal pure returns (uint256) {
        if (oldPrice == 0) return 0;

        uint256 difference = oldPrice > newPrice ? oldPrice - newPrice : newPrice - oldPrice;
        return (difference * BASIS_POINTS) / oldPrice;
    }

    /// @notice Gets all configured sources for a token
    function getTokenSources(address token) external view returns (address[] memory) {
        return tokenConfigs[token].sources;
    }

    /// @notice Gets the configuration for a token
    function getTokenConfig(address token) external view returns (TokenConfig memory) {
        return tokenConfigs[token];
    }

    function pause() external onlyRole(ADMIN_ROLE) {
        _pause();
    }

    function unpause() external onlyRole(ADMIN_ROLE) {
        _unpause();
    }
}
