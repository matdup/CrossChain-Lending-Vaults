// SPDX-License-Identifier: BUSL-1.1
pragma solidity ^0.8.18;

import "@openzeppelin/contracts/access/AccessControl.sol";
import "@openzeppelin/contracts/security/Pausable.sol";
import "@openzeppelin/contracts/security/ReentrancyGuard.sol";
import "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import "./HealthCalculator.sol";
import "./InterestRateModel.sol";
import "./LiquidationEngine.sol";

/// @title LendingPool - Pool de prêt décentralisé avec gestion avancée des risques
/// @author Mat
/// @notice Permet les dépôts, emprunts et retraits avec système de collateral et taux dynamiques
/// @dev Intègre HealthCalculator et InterestRateModel pour une gestion complète des risques
contract LendingPool is AccessControl, Pausable, ReentrancyGuard {
    using SafeERC20 for IERC20;

    bytes32 public constant ADMIN_ROLE = keccak256("ADMIN_ROLE");
    bytes32 public constant INVESTOR_ROLE = keccak256("INVESTOR_ROLE");
    bytes32 public constant LIQUIDATOR_ROLE = keccak256("LIQUIDATOR_ROLE");

    /// @notice Structure de marché pour chaque token supporté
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

    /// @notice Structure de position utilisateur
    struct UserPosition {
        uint256 collateralBalance;
        uint256 borrowBalance;
        uint256 borrowIndex;
        uint256 lastUpdateTimestamp;
    }

    // Contrats externes
    HealthCalculator public healthCalculator;
    InterestRateModel public interestRateModel;
    LiquidationEngine public liquidationEngine;

    // Mappings de stockage
    mapping(address => Market) public markets;
    mapping(address => mapping(address => UserPosition)) public userPositions; // user => token => position
    mapping(address => address[]) public userCollaterals; // user => liste des tokens en collateral

    // Événements
    event Deposit(address indexed user, address indexed token, uint256 amount, uint256 aTokensMinted);

    event Withdraw(address indexed user, address indexed token, uint256 amount, uint256 aTokensBurned);

    event Borrow(address indexed user, address indexed token, uint256 amount, uint256 debtTokensMinted);

    event Repay(address indexed user, address indexed token, uint256 amount, uint256 debtTokensBurned);

    event CollateralAdded(address indexed user, address indexed token, uint256 amount);

    event CollateralRemoved(address indexed user, address indexed token, uint256 amount);

    event MarketAdded(address indexed token, address aToken, address debtToken, uint256 reserveFactor);

    event MarketUpdated(address indexed token, uint256 newReserveFactor);

    event InterestAccrued(address indexed token, uint256 borrowIndex, uint256 totalBorrows, uint256 totalLiquidity);

    // Constantes
    uint256 public constant BORROW_INDEX_PRECISION = 1e18;
    uint256 public constant MAX_RESERVE_FACTOR = 3000; // 30% max

    /// @notice Initialise le pool de prêt
    /// @param _healthCalculator Adresse du HealthCalculator
    /// @param _interestRateModel Adresse du InterestRateModel
    /// @param _liquidationEngine Adresse du LiquidationEngine
    constructor(address _healthCalculator, address _interestRateModel, address _liquidationEngine) {
        require(_healthCalculator != address(0), "Invalid health calculator");
        require(_interestRateModel != address(0), "Invalid interest model");
        require(_liquidationEngine != address(0), "Invalid liquidation engine");

        healthCalculator = HealthCalculator(_healthCalculator);
        interestRateModel = InterestRateModel(_interestRateModel);
        liquidationEngine = LiquidationEngine(_liquidationEngine);

        _setupRole(DEFAULT_ADMIN_ROLE, msg.sender);
        _setupRole(ADMIN_ROLE, msg.sender);
    }

    /// @notice Dépose des tokens comme collateral ou liquidité
    /// @param token Adresse du token à déposer
    /// @param amount Montant à déposer
    /// @param useAsCollateral True pour utiliser comme collateral
    function deposit(address token, uint256 amount, bool useAsCollateral)
        external
        whenNotPaused
        nonReentrant
        onlyRole(INVESTOR_ROLE)
    {
        require(amount > 0, "Amount must be positive");
        require(markets[token].isActive, "Market not active");

        _accrueInterest(token);

        // Transferer les tokens
        IERC20(token).safeTransferFrom(msg.sender, address(this), amount);

        // Mettre à jour la liquidité
        markets[token].totalLiquidity += amount;

        // Mint aTokens
        uint256 aTokensMinted = _calculateATokens(token, amount);
        // IERC20(markets[token].aToken).mint(msg.sender, aTokensMinted);

        if (useAsCollateral) {
            _addCollateral(msg.sender, token, amount);
        }

        emit Deposit(msg.sender, token, amount, aTokensMinted);
    }

    /// @notice Emprunte des tokens contre du collateral
    /// @param token Adresse du token à emprunter
    /// @param amount Montant à emprunter
    function borrow(address token, uint256 amount) external whenNotPaused nonReentrant onlyRole(INVESTOR_ROLE) {
        require(amount > 0, "Amount must be positive");
        require(markets[token].isActive, "Market not active");

        _accrueInterest(token);

        // Vérifier la santé de la position
        require(_isBorrowAllowed(msg.sender, token, amount), "Borrow not allowed");

        // Mettre à jour les emprunts
        markets[token].totalBorrows += amount;
        userPositions[msg.sender][token].borrowBalance += amount;

        // Mint debt tokens
        // IERC20(markets[token].debtToken).mint(msg.sender, amount);

        // Transferer les tokens à l'utilisateur
        IERC20(token).safeTransfer(msg.sender, amount);

        // Mettre à jour le Health Factor
        _updateHealthFactor(msg.sender);

        emit Borrow(msg.sender, token, amount, amount);
    }

    /// @notice Rembourse un emprunt
    /// @param token Adresse du token à rembourser
    /// @param amount Montant à rembourser
    function repay(address token, uint256 amount) external whenNotPaused nonReentrant onlyRole(INVESTOR_ROLE) {
        require(amount > 0, "Amount must be positive");

        _accrueInterest(token);

        UserPosition storage position = userPositions[msg.sender][token];
        uint256 currentDebt = position.borrowBalance;
        require(currentDebt >= amount, "Repay amount too high");

        // Transferer les tokens
        IERC20(token).safeTransferFrom(msg.sender, address(this), amount);

        // Mettre à jour les emprunts
        markets[token].totalBorrows -= amount;
        position.borrowBalance -= amount;

        // Burn debt tokens
        // IERC20(markets[token].debtToken).burn(msg.sender, amount);

        // Mettre à jour le Health Factor
        _updateHealthFactor(msg.sender);

        emit Repay(msg.sender, token, amount, amount);
    }

    /// @notice Retire du collateral
    /// @param token Adresse du token collateral
    /// @param amount Montant à retirer
    function withdrawCollateral(address token, uint256 amount)
        external
        whenNotPaused
        nonReentrant
        onlyRole(INVESTOR_ROLE)
    {
        require(amount > 0, "Amount must be positive");

        UserPosition storage position = userPositions[msg.sender][token];
        require(position.collateralBalance >= amount, "Insufficient collateral");

        // Vérifier que le retrait est sécuritaire
        require(_isWithdrawAllowed(msg.sender, token, amount), "Withdraw not allowed");

        position.collateralBalance -= amount;

        // Retirer du tableau des collaterals si nécessaire
        if (position.collateralBalance == 0) {
            _removeCollateralToken(msg.sender, token);
        }

        // Transferer les tokens
        IERC20(token).safeTransfer(msg.sender, amount);

        // Mettre à jour le Health Factor
        _updateHealthFactor(msg.sender);

        emit CollateralRemoved(msg.sender, token, amount);
    }

    /// @notice Ajoute un nouveau marché supporté
    /// @param token Adresse du token
    /// @param aToken Adresse du token aToken
    /// @param debtToken Adresse du token de dette
    /// @param reserveFactor Facteur de réserve (basis points)
    function addMarket(address token, address aToken, address debtToken, uint256 reserveFactor)
        external
        onlyRole(ADMIN_ROLE)
    {
        require(token != address(0), "Invalid token");
        require(!markets[token].isActive, "Market already exists");
        require(reserveFactor <= MAX_RESERVE_FACTOR, "Reserve factor too high");

        markets[token] = Market({
            isActive: true,
            totalBorrows: 0,
            totalLiquidity: 0,
            borrowIndex: BORROW_INDEX_PRECISION,
            reserveFactor: reserveFactor,
            exchangeRate: BORROW_INDEX_PRECISION,
            lastUpdateTimestamp: block.timestamp,
            aToken: aToken,
            debtToken: debtToken
        });

        emit MarketAdded(token, aToken, debtToken, reserveFactor);
    }

    /// @notice Met à jour le facteur de réserve d'un marché
    /// @param token Adresse du token
    /// @param newReserveFactor Nouveau facteur de réserve
    function updateReserveFactor(address token, uint256 newReserveFactor) external onlyRole(ADMIN_ROLE) {
        require(markets[token].isActive, "Market not active");
        require(newReserveFactor <= MAX_RESERVE_FACTOR, "Reserve factor too high");

        markets[token].reserveFactor = newReserveFactor;

        emit MarketUpdated(token, newReserveFactor);
    }

    /// @notice Accrûe les intérêts pour un marché
    /// @param token Adresse du token
    function accrueInterest(address token) external whenNotPaused {
        _accrueInterest(token);
    }

    // Fonctions internes

    /// @notice Accrûe les intérêts pour un token
    function _accrueInterest(address token) internal {
        Market storage market = markets[token];
        if (market.lastUpdateTimestamp == block.timestamp) return;

        if (market.totalBorrows > 0) {
            (uint256 borrowRate,) =
                interestRateModel.calculateInterestRates(token, market.totalBorrows, market.totalLiquidity);

            uint256 timeElapsed = block.timestamp - market.lastUpdateTimestamp;
            uint256 interestAccumulated = (market.totalBorrows * borrowRate * timeElapsed) / (365 days * 10000); // basis points adjustment

            market.totalBorrows += interestAccumulated;
            market.borrowIndex += (interestAccumulated * BORROW_INDEX_PRECISION) / market.totalBorrows;
        }

        market.lastUpdateTimestamp = block.timestamp;

        emit InterestAccrued(token, market.borrowIndex, market.totalBorrows, market.totalLiquidity);
    }

    /// @notice Ajoute du collateral pour un utilisateur
    function _addCollateral(address user, address token, uint256 amount) internal {
        UserPosition storage position = userPositions[user][token];

        if (position.collateralBalance == 0) {
            userCollaterals[user].push(token);
        }

        position.collateralBalance += amount;

        emit CollateralAdded(user, token, amount);
    }

    /// @notice Retire un token collateral de la liste
    function _removeCollateralToken(address user, address token) internal {
        address[] storage collaterals = userCollaterals[user];
        for (uint256 i = 0; i < collaterals.length; i++) {
            if (collaterals[i] == token) {
                collaterals[i] = collaterals[collaterals.length - 1];
                collaterals.pop();
                break;
            }
        }
    }

    /// @notice Calcule les aTokens à mint
    function _calculateATokens(address token, uint256 amount) internal view returns (uint256) {
        return (amount * BORROW_INDEX_PRECISION) / markets[token].exchangeRate;
    }

    /// @notice Vérifie si un emprunt est autorisé
    function _isBorrowAllowed(address user, address borrowToken, uint256 amount) internal returns (bool) {
        // Pour chaque collateral, vérifier la santé globale
        address[] memory collaterals = userCollaterals[user];

        for (uint256 i = 0; i < collaterals.length; i++) {
            address collateralToken = collaterals[i];
            UserPosition memory position = userPositions[user][collateralToken];

            if (position.collateralBalance > 0) {
                HealthCalculator.HealthStatus memory status = healthCalculator.calculateHealthFactor(
                    user,
                    collateralToken,
                    position.collateralBalance,
                    borrowToken,
                    userPositions[user][borrowToken].borrowBalance + amount
                );

                if (status.isLiquidatable) {
                    return false;
                }
            }
        }

        return true;
    }

    /// @notice Vérifie si un retrait est autorisé
    function _isWithdrawAllowed(address user, address collateralToken, uint256 amount) internal returns (bool) {
        UserPosition memory position = userPositions[user][collateralToken];
        uint256 newCollateral = position.collateralBalance - amount;

        // Vérifier tous les emprunts après retrait
        address[] memory borrowTokens = userCollaterals[user];

        for (uint256 i = 0; i < borrowTokens.length; i++) {
            address borrowToken = borrowTokens[i];
            if (userPositions[user][borrowToken].borrowBalance > 0) {
                HealthCalculator.HealthStatus memory status = healthCalculator.calculateHealthFactor(
                    user, collateralToken, newCollateral, borrowToken, userPositions[user][borrowToken].borrowBalance
                );

                if (status.isLiquidatable) {
                    return false;
                }
            }
        }

        return true;
    }

    /// @notice Met à jour le Health Factor pour tous les collaterals
    function _updateHealthFactor(address user) internal {
        address[] memory collaterals = userCollaterals[user];

        for (uint256 i = 0; i < collaterals.length; i++) {
            address collateralToken = collaterals[i];
            UserPosition memory collateralPosition = userPositions[user][collateralToken];

            if (collateralPosition.collateralBalance > 0) {
                // Pour chaque token emprunté, mettre à jour le Health Factor
                for (uint256 j = 0; j < collaterals.length; j++) {
                    address borrowToken = collaterals[j];
                    UserPosition memory borrowPosition = userPositions[user][borrowToken];

                    if (borrowPosition.borrowBalance > 0) {
                        healthCalculator.calculateHealthFactor(
                            user,
                            collateralToken,
                            collateralPosition.collateralBalance,
                            borrowToken,
                            borrowPosition.borrowBalance
                        );
                    }
                }
            }
        }
    }

    /// @notice Récupère la position utilisateur
    function getUserPosition(address user, address token) external view returns (UserPosition memory) {
        return userPositions[user][token];
    }

    /// @notice Récupère la liste des collaterals d'un utilisateur
    function getUserCollaterals(address user) external view returns (address[] memory) {
        return userCollaterals[user];
    }

    function pause() external onlyRole(ADMIN_ROLE) {
        _pause();
    }

    function unpause() external onlyRole(ADMIN_ROLE) {
        _unpause();
    }
}
