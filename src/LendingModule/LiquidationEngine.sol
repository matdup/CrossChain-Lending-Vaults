// SPDX-License-Identifier: BUSL-1.1
pragma solidity ^0.8.18;

import "@openzeppelin/contracts/access/AccessControl.sol";
import "@openzeppelin/contracts/security/Pausable.sol";
import "@openzeppelin/contracts/security/ReentrancyGuard.sol";
import "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import "./HealthCalculator.sol";

/// @title LiquidationEngine - Moteur de liquidation automatique pour positions sous-collatéralisées
/// @author Mat
/// @notice Gère les liquidations avec bonus et système anti-manipulation
/// @dev Implémente des mécanismes de protection contre les liquidations abusives
contract LiquidationEngine is AccessControl, Pausable, ReentrancyGuard {
    using SafeERC20 for IERC20;

    bytes32 public constant ADMIN_ROLE = keccak256("ADMIN_ROLE");
    bytes32 public constant LIQUIDATOR_ROLE = keccak256("LIQUIDATOR_ROLE");
    bytes32 public constant LENDING_POOL_ROLE = keccak256("LENDING_POOL_ROLE");

    /// @notice Structure de liquidation
    struct Liquidation {
        address user;
        address collateralToken;
        address debtToken;
        uint256 collateralSeized;
        uint256 debtRepaid;
        uint256 bonus;
        address liquidator;
        uint256 timestamp;
        bool completed;
    }

    /// @notice Configuration des liquidations
    struct LiquidationConfig {
        uint256 closeFactor; // Pourcentage max à liquider (basis points)
        uint256 maxLiquidationBonus; // Bonus maximum (basis points)
        uint256 minLiquidationAmount; // Montant minimum de liquidation
        uint256 healthFactorThreshold; // Seuil de santé pour liquidation
    }

    // Contrats externes
    HealthCalculator public healthCalculator;
    address public lendingPool;

    // Mappings de stockage
    mapping(bytes32 => Liquidation) public liquidations;
    mapping(address => LiquidationConfig) public liquidationConfigs;
    mapping(address => uint256) public totalLiquidations;
    mapping(address => mapping(address => uint256)) public userLiquidations; // user => liquidator => count

    // Événements
    event LiquidationExecuted(
        bytes32 indexed liquidationId,
        address indexed user,
        address indexed liquidator,
        address collateralToken,
        address debtToken,
        uint256 collateralSeized,
        uint256 debtRepaid,
        uint256 bonus
    );

    event LiquidationConfigUpdated(
        address indexed token, uint256 closeFactor, uint256 maxLiquidationBonus, uint256 minLiquidationAmount
    );

    event LiquidationReverted(bytes32 indexed liquidationId, address indexed user, string reason);

    event EmergencyLiquidation(bytes32 indexed liquidationId, address indexed user, address indexed admin);

    // Constantes
    uint256 public constant BASIS_POINTS = 10000;
    uint256 public constant MAX_CLOSE_FACTOR = 5000; // 50% max

    /// @notice Initialise le moteur de liquidation
    /// @param _healthCalculator Adresse du HealthCalculator
    /// @param _lendingPool Adresse du LendingPool
    constructor(address _healthCalculator, address _lendingPool) {
        require(_healthCalculator != address(0), "Invalid health calculator");
        require(_lendingPool != address(0), "Invalid lending pool");

        healthCalculator = HealthCalculator(_healthCalculator);
        lendingPool = _lendingPool;

        _setupRole(DEFAULT_ADMIN_ROLE, msg.sender);
        _setupRole(ADMIN_ROLE, msg.sender);
    }

    /// @notice Exécute une liquidation
    /// @param user Adresse de l'utilisateur à liquider
    /// @param collateralToken Token de collateral à saisir
    /// @param debtToken Token de dette à rembourser
    /// @param debtAmount Montant de dette à rembourser
    /// @return liquidationId ID de la liquidation
    function executeLiquidation(address user, address collateralToken, address debtToken, uint256 debtAmount)
        external
        whenNotPaused
        nonReentrant
        onlyRole(LIQUIDATOR_ROLE)
        returns (bytes32 liquidationId)
    {
        require(user != msg.sender, "Cannot self-liquidate");
        require(debtAmount > 0, "Debt amount must be positive");

        // Vérifier que la position est liquidable
        require(_isLiquidatable(user, collateralToken), "Position not liquidatable");

        LiquidationConfig memory config = liquidationConfigs[collateralToken];
        require(debtAmount >= config.minLiquidationAmount, "Amount below minimum");

        // Calculer le montant maximum à liquider
        uint256 maxLiquidationAmount = _calculateMaxLiquidation(user, collateralToken, debtToken);
        require(debtAmount <= maxLiquidationAmount, "Exceeds max liquidation");

        // Calculer le bonus de liquidation
        uint256 liquidationBonus = _calculateLiquidationBonus(collateralToken);
        uint256 collateralToSeize = (debtAmount * (BASIS_POINTS + liquidationBonus)) / BASIS_POINTS;

        // Créer l'ID de liquidation
        liquidationId = keccak256(abi.encodePacked(user, collateralToken, debtToken, debtAmount, block.timestamp));

        // Enregistrer la liquidation
        liquidations[liquidationId] = Liquidation({
            user: user,
            collateralToken: collateralToken,
            debtToken: debtToken,
            collateralSeized: collateralToSeize,
            debtRepaid: debtAmount,
            bonus: liquidationBonus,
            liquidator: msg.sender,
            timestamp: block.timestamp,
            completed: false
        });

        // Exécuter le transfert des tokens
        _executeTokenTransfer(user, msg.sender, collateralToken, collateralToSeize);
        _executeTokenTransfer(msg.sender, lendingPool, debtToken, debtAmount);

        // Marquer comme complétée
        liquidations[liquidationId].completed = true;

        // Mettre à jour les statistiques
        totalLiquidations[user]++;
        userLiquidations[user][msg.sender]++;

        emit LiquidationExecuted(
            liquidationId, user, msg.sender, collateralToken, debtToken, collateralToSeize, debtAmount, liquidationBonus
        );

        return liquidationId;
    }

    /// @notice Liquidation d'urgence par l'admin
    /// @param user Adresse de l'utilisateur à liquider
    /// @param collateralToken Token de collateral
    /// @param debtToken Token de dette
    /// @param debtAmount Montant de dette
    function emergencyLiquidation(address user, address collateralToken, address debtToken, uint256 debtAmount)
        external
        onlyRole(ADMIN_ROLE)
        returns (bytes32 liquidationId)
    {
        liquidationId = keccak256(abi.encodePacked(user, collateralToken, debtToken, debtAmount, block.timestamp));

        uint256 collateralToSeize = debtAmount; // Pas de bonus en mode urgence

        liquidations[liquidationId] = Liquidation({
            user: user,
            collateralToken: collateralToken,
            debtToken: debtToken,
            collateralSeized: collateralToSeize,
            debtRepaid: debtAmount,
            bonus: 0,
            liquidator: msg.sender,
            timestamp: block.timestamp,
            completed: true
        });

        _executeTokenTransfer(user, msg.sender, collateralToken, collateralToSeize);
        _executeTokenTransfer(msg.sender, lendingPool, debtToken, debtAmount);

        emit EmergencyLiquidation(liquidationId, user, msg.sender);

        return liquidationId;
    }

    /// @notice Configure les paramètres de liquidation pour un token
    /// @param token Adresse du token
    /// @param closeFactor Facteur de fermeture (basis points)
    /// @param maxLiquidationBonus Bonus maximum (basis points)
    /// @param minLiquidationAmount Montant minimum
    /// @param healthFactorThreshold Seuil de santé
    function setLiquidationConfig(
        address token,
        uint256 closeFactor,
        uint256 maxLiquidationBonus,
        uint256 minLiquidationAmount,
        uint256 healthFactorThreshold
    ) external onlyRole(ADMIN_ROLE) {
        require(closeFactor <= MAX_CLOSE_FACTOR, "Close factor too high");
        require(maxLiquidationBonus <= 5000, "Bonus too high"); // 50% max

        liquidationConfigs[token] = LiquidationConfig({
            closeFactor: closeFactor,
            maxLiquidationBonus: maxLiquidationBonus,
            minLiquidationAmount: minLiquidationAmount,
            healthFactorThreshold: healthFactorThreshold
        });

        emit LiquidationConfigUpdated(token, closeFactor, maxLiquidationBonus, minLiquidationAmount);
    }

    /// @notice Vérifie si une position est liquidable
    /// @param user Adresse de l'utilisateur
    /// @param collateralToken Token de collateral
    /// @return liquidatable True si liquidable
    function isLiquidatable(address user, address collateralToken) external view returns (bool liquidatable) {
        return _isLiquidatable(user, collateralToken);
    }

    /// @notice Calcule le montant maximum de liquidation
    /// @param user Adresse de l'utilisateur
    /// @param collateralToken Token de collateral
    /// @param debtToken Token de dette
    /// @return maxLiquidationAmount Montant maximum pouvant être liquidé
    function calculateMaxLiquidation(address user, address collateralToken, address debtToken)
        external
        view
        returns (uint256 maxLiquidationAmount)
    {
        return _calculateMaxLiquidation(user, collateralToken, debtToken);
    }

    // Fonctions internes

    /// @notice Vérifie si une position est liquidable
    function _isLiquidatable(address user, address collateralToken) internal view returns (bool) {
        return healthCalculator.isPositionLiquidatable(user, collateralToken);
    }

    /// @notice Calcule le montant maximum de liquidation
    function _calculateMaxLiquidation(address user, address collateralToken, address debtToken)
        internal
        view
        returns (uint256)
    {
        // Implémentation simplifiée - dans la réalité, il faudrait
        // récupérer les balances exactes depuis le LendingPool
        LiquidationConfig memory config = liquidationConfigs[collateralToken];

        // Pour l'exemple, retourner un montant fixe
        // En production, calculer basé sur le closeFactor et les balances
        return config.minLiquidationAmount * 10; // 10x le minimum
    }

    /// @notice Calcule le bonus de liquidation
    function _calculateLiquidationBonus(address collateralToken) internal view returns (uint256) {
        // Récupérer le bonus depuis le HealthCalculator
        return healthCalculator.getLiquidationBonus(collateralToken);
    }

    /// @notice Exécute le transfert des tokens
    function _executeTokenTransfer(address from, address to, address token, uint256 amount) internal {
        IERC20(token).safeTransferFrom(from, to, amount);
    }

    /// @notice Récupère les statistiques de liquidation d'un utilisateur
    function getUserLiquidationStats(address user) external view returns (uint256 total, uint256 byLiquidator) {
        return (totalLiquidations[user], userLiquidations[user][msg.sender]);
    }

    /// @notice Récupère les détails d'une liquidation
    function getLiquidationDetails(bytes32 liquidationId) external view returns (Liquidation memory) {
        return liquidations[liquidationId];
    }

    function pause() external onlyRole(ADMIN_ROLE) {
        _pause();
    }

    function unpause() external onlyRole(ADMIN_ROLE) {
        _unpause();
    }
}
