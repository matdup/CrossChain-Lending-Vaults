// SPDX-License-Identifier: BUSL-1.1
pragma solidity ^0.8.18;

import "../interfaces/IPriceOracle.sol";
import "@openzeppelin/contracts/access/AccessControl.sol";
import "@openzeppelin/contracts/utils/math/Math.sol";

/// @title HealthCalculator - Calculateur de santé financière pour les positions de prêt
/// @author Mat
/// @notice Calcule et surveille le Health Factor des positions avec gestion des risques avancée
/// @dev Implémente des formules de risque standardisées de l'industrie DeFi
contract HealthCalculator is AccessControl {
    using Math for uint256;

    bytes32 public constant ADMIN_ROLE = keccak256("ADMIN_ROLE");
    bytes32 public constant LENDING_POOL_ROLE = keccak256("LENDING_POOL_ROLE");

    /// @notice Configuration des facteurs de risque par token
    struct RiskConfig {
        uint256 collateralFactor; // En basis points (8000 = 80%)
        uint256 liquidationThreshold; // En basis points (8500 = 85%)
        uint256 liquidationBonus; // En basis points (11000 = 10% bonus)
        uint256 debtCeiling; // Limite maximale de dette
        bool isActive;
    }

    /// @notice Configuration du prix oracle
    struct OracleConfig {
        address oracle;
        uint256 heartbeat;
        uint256 deviationThreshold; // En basis points
    }

    /// @notice État de santé d'une position
    struct HealthStatus {
        uint256 healthFactor;
        uint256 collateralValue;
        uint256 debtValue;
        uint256 maxBorrowCapacity;
        uint256 liquidationThreshold;
        bool isLiquidatable;
        uint256 timestamp;
    }

    // Mappings de stockage
    mapping(address => RiskConfig) public riskConfigs;
    mapping(address => OracleConfig) public oracleConfigs;
    mapping(address => mapping(address => HealthStatus)) public userHealthStatus; // user => token => status

    // Constantes
    uint256 public constant BASIS_POINTS = 10000;
    uint256 public constant HEALTH_FACTOR_PRECISION = 1e18;
    uint256 public constant MIN_HEALTH_FACTOR = 1e18; // 1.0
    uint256 public constant MAX_LIQUIDATION_BONUS = 20000; // 100% max

    // Événements
    event RiskConfigUpdated(
        address indexed token, uint256 collateralFactor, uint256 liquidationThreshold, uint256 liquidationBonus
    );

    event OracleConfigUpdated(address indexed token, address oracle, uint256 heartbeat);

    event HealthFactorUpdated(
        address indexed user, address indexed token, uint256 healthFactor, uint256 collateralValue, uint256 debtValue
    );

    event LiquidationThresholdReached(address indexed user, address indexed token, uint256 healthFactor);

    /// @notice Initialise le calculateur de santé
    constructor() {
        _setupRole(DEFAULT_ADMIN_ROLE, msg.sender);
        _setupRole(ADMIN_ROLE, msg.sender);
    }

    /// @notice Calcule le Health Factor d'une position
    /// @param user Adresse de l'utilisateur
    /// @param collateralToken Token de collateral
    /// @param collateralAmount Montant du collateral
    /// @param debtToken Token de dette
    /// @param debtAmount Montant de la dette
    /// @return healthStatus Structure complète de santé
    function calculateHealthFactor(
        address user,
        address collateralToken,
        uint256 collateralAmount,
        address debtToken,
        uint256 debtAmount
    ) external returns (HealthStatus memory healthStatus) {
        require(riskConfigs[collateralToken].isActive, "Collateral token not active");
        require(riskConfigs[debtToken].isActive, "Debt token not active");

        // Récupérer les prix
        uint256 collateralPrice = _getValidatedPrice(collateralToken);
        uint256 debtPrice = _getValidatedPrice(debtToken);

        // Calculer les valeurs
        uint256 collateralValue = collateralAmount * collateralPrice / 10 ** 18;
        uint256 debtValue = debtAmount * debtPrice / 10 ** 18;

        // Récupérer la configuration de risque
        RiskConfig memory config = riskConfigs[collateralToken];

        // Calculer le Health Factor
        uint256 healthFactor = _calculateHealthFactorInternal(collateralValue, debtValue, config.liquidationThreshold);

        // Calculer la capacité d'emprunt maximale
        uint256 maxBorrowCapacity = collateralValue * config.collateralFactor / BASIS_POINTS;

        // Déterminer si la position est liquidable
        bool isLiquidatable = healthFactor < MIN_HEALTH_FACTOR;

        healthStatus = HealthStatus({
            healthFactor: healthFactor,
            collateralValue: collateralValue,
            debtValue: debtValue,
            maxBorrowCapacity: maxBorrowCapacity,
            liquidationThreshold: config.liquidationThreshold,
            isLiquidatable: isLiquidatable,
            timestamp: block.timestamp
        });

        // Mettre à jour le stockage
        userHealthStatus[user][collateralToken] = healthStatus;

        emit HealthFactorUpdated(user, collateralToken, healthFactor, collateralValue, debtValue);

        // Alerter si sous le seuil de liquidation
        if (isLiquidatable) {
            emit LiquidationThresholdReached(user, collateralToken, healthFactor);
        }

        return healthStatus;
    }

    /// @notice Vérifie rapidement si une position est liquidable
    /// @param user Adresse de l'utilisateur
    /// @param collateralToken Token de collateral
    /// @return isLiquidatable True si la position peut être liquidée
    function isPositionLiquidatable(address user, address collateralToken) external view returns (bool isLiquidatable) {
        HealthStatus memory status = userHealthStatus[user][collateralToken];
        return status.isLiquidatable && status.timestamp + 1 hours >= block.timestamp;
    }

    /// @notice Récupère le bonus de liquidation pour un token
    /// @param collateralToken Token de collateral
    /// @return liquidationBonus Bonus en basis points
    function getLiquidationBonus(address collateralToken) external view returns (uint256 liquidationBonus) {
        return riskConfigs[collateralToken].liquidationBonus;
    }

    /// @notice Récupère le seuil de liquidation pour un token
    /// @param collateralToken Token de collateral
    /// @return liquidationThreshold Seuil en basis points
    function getLiquidationThreshold(address collateralToken) external view returns (uint256 liquidationThreshold) {
        return riskConfigs[collateralToken].liquidationThreshold;
    }

    /// @notice Configure les paramètres de risque d'un token
    /// @param token Adresse du token
    /// @param collateralFactor Facteur de collateral (basis points)
    /// @param liquidationThreshold Seuil de liquidation (basis points)
    /// @param liquidationBonus Bonus de liquidation (basis points)
    /// @param debtCeiling Plafond de dette
    function setRiskConfig(
        address token,
        uint256 collateralFactor,
        uint256 liquidationThreshold,
        uint256 liquidationBonus,
        uint256 debtCeiling
    ) external onlyRole(ADMIN_ROLE) {
        require(collateralFactor <= liquidationThreshold, "Collateral factor too high");
        require(liquidationThreshold <= BASIS_POINTS, "Invalid liquidation threshold");
        require(liquidationBonus <= MAX_LIQUIDATION_BONUS, "Liquidation bonus too high");

        riskConfigs[token] = RiskConfig({
            collateralFactor: collateralFactor,
            liquidationThreshold: liquidationThreshold,
            liquidationBonus: liquidationBonus,
            debtCeiling: debtCeiling,
            isActive: true
        });

        emit RiskConfigUpdated(token, collateralFactor, liquidationThreshold, liquidationBonus);
    }

    /// @notice Configure l'oracle pour un token
    /// @param token Adresse du token
    /// @param oracle Adresse de l'oracle
    /// @param heartbeat Fréquence de mise à jour maximale
    /// @param deviationThreshold Seuil de déviation pour les prix
    function setOracleConfig(address token, address oracle, uint256 heartbeat, uint256 deviationThreshold)
        external
        onlyRole(ADMIN_ROLE)
    {
        require(oracle != address(0), "Invalid oracle address");

        oracleConfigs[token] =
            OracleConfig({oracle: oracle, heartbeat: heartbeat, deviationThreshold: deviationThreshold});

        emit OracleConfigUpdated(token, oracle, heartbeat);
    }

    /// @notice Désactive un token pour le collateral
    /// @param token Adresse du token
    function disableToken(address token) external onlyRole(ADMIN_ROLE) {
        riskConfigs[token].isActive = false;
    }

    // Fonctions internes

    /// @notice Calcule le Health Factor interne
    function _calculateHealthFactorInternal(uint256 collateralValue, uint256 debtValue, uint256 liquidationThreshold)
        internal
        pure
        returns (uint256)
    {
        if (debtValue == 0) return type(uint256).max;

        uint256 collateralAdjusted = collateralValue * liquidationThreshold / BASIS_POINTS;
        return (collateralAdjusted * HEALTH_FACTOR_PRECISION) / debtValue;
    }

    /// @notice Récupère et valide le prix d'un token
    function _getValidatedPrice(address token) internal view returns (uint256 price) {
        OracleConfig memory config = oracleConfigs[token];
        require(config.oracle != address(0), "Oracle not configured");

        price = IPriceOracle(config.oracle).getPrice(token);
        require(price > 0, "Invalid price");

        return price;
    }

    /// @notice Récupère le statut de santé actuel d'un utilisateur
    /// @param user Adresse de l'utilisateur
    /// @param collateralToken Token de collateral
    /// @return healthStatus Statut de santé actuel
    function getHealthStatus(address user, address collateralToken)
        external
        view
        returns (HealthStatus memory healthStatus)
    {
        return userHealthStatus[user][collateralToken];
    }

    /// @notice Vérifie la validité d'un emprunt proposé
    /// @param user Adresse de l'utilisateur
    /// @param collateralToken Token de collateral
    /// @param additionalDebt Dette additionnelle proposée
    /// @return isValid True si l'emprunt est sécuritaire
    function validateBorrow(address user, address collateralToken, uint256 additionalDebt)
        external
        view
        returns (bool isValid)
    {
        HealthStatus memory currentStatus = userHealthStatus[user][collateralToken];

        if (currentStatus.timestamp == 0) return false;

        uint256 newDebtValue = currentStatus.debtValue + additionalDebt;
        uint256 newHealthFactor = _calculateHealthFactorInternal(
            currentStatus.collateralValue, newDebtValue, currentStatus.liquidationThreshold
        );

        return newHealthFactor >= MIN_HEALTH_FACTOR;
    }
}
