// SPDX-License-Identifier: BUSL-1.1
pragma solidity ^0.8.18;

import "@openzeppelin/contracts/access/AccessControl.sol";
import "@openzeppelin/contracts/utils/math/Math.sol";

/// @title InterestRateModel - Modèle de taux d'intérêt avancé avec courbe de taux
/// @author Mat
/// @notice Implémente un modèle de taux d'intérêt basé sur l'utilisation avec courbes personnalisables
/// @dev Supporte les modèles linéaires, exponentiels et à paliers avec paramètres ajustables
contract InterestRateModel is AccessControl {
    using Math for uint256;

    bytes32 public constant ADMIN_ROLE = keccak256("ADMIN_ROLE");
    bytes32 public constant LENDING_POOL_ROLE = keccak256("LENDING_POOL_ROLE");

    /// @notice Configuration des taux pour un marché
    struct RateConfig {
        uint256 baseRate; // Taux de base (basis points)
        uint256 multiplier; // Multiplicateur (basis points)
        uint256 jumpMultiplier; // Multiplicateur de saut (basis points)
        uint256 kink1; // Premier point d'inflexion (basis points)
        uint256 kink2; // Deuxième point d'inflexion (basis points)
        uint256 maxRate; // Taux maximum (basis points)
        uint256 adjustmentSpeed; // Vitesse d'ajustement (basis points)
        uint256 lastUpdate;
        uint256 utilizationRate;
    }

    /// @notice Structure pour les paramètres de stabilisation
    struct StabilizationParams {
        uint256 targetUtilization;
        uint256 stabilityThreshold;
        uint256 adjustmentFactor;
    }

    // Mappings de stockage
    mapping(address => RateConfig) public rateConfigs;
    mapping(address => StabilizationParams) public stabilizationParams;

    // Constantes
    uint256 public constant BASIS_POINTS = 10000;
    uint256 public constant RATE_PRECISION = 1e18;
    uint256 public constant BLOCKS_PER_YEAR = 2102400; // ~15s par bloc

    // Événements
    event RateConfigUpdated(
        address indexed token,
        uint256 baseRate,
        uint256 multiplier,
        uint256 jumpMultiplier,
        uint256 kink1,
        uint256 kink2,
        uint256 maxRate
    );

    event InterestRateCalculated(
        address indexed token, uint256 utilizationRate, uint256 borrowRate, uint256 supplyRate, uint256 timestamp
    );

    event StabilizationParamsUpdated(address indexed token, uint256 targetUtilization, uint256 stabilityThreshold);

    /// @notice Initialise le modèle de taux
    constructor() {
        _setupRole(DEFAULT_ADMIN_ROLE, msg.sender);
        _setupRole(ADMIN_ROLE, msg.sender);
    }

    /// @notice Calcule les taux d'intérêt basés sur l'utilisation
    /// @param token Adresse du token
    /// @param totalBorrows Emprunts totaux
    /// @param totalLiquidity Liquidité totale
    /// @return borrowRate Taux d'emprunt (basis points)
    /// @return supplyRate Taux de fourniture (basis points)
    function calculateInterestRates(address token, uint256 totalBorrows, uint256 totalLiquidity)
        external
        returns (uint256 borrowRate, uint256 supplyRate)
    {
        require(totalLiquidity > 0, "No liquidity");

        RateConfig storage config = rateConfigs[token];
        uint256 utilizationRate = (totalBorrows * BASIS_POINTS) / (totalBorrows + totalLiquidity);

        // Appliquer la stabilisation si configurée
        utilizationRate = _applyStabilization(token, utilizationRate, config);

        // Calculer le taux d'emprunt
        borrowRate = _calculateBorrowRate(utilizationRate, config);

        // Calculer le taux de fourniture (borrowRate * utilization * (1 - reserve factor))
        supplyRate = (borrowRate * utilizationRate) / BASIS_POINTS;

        // Mettre à jour la configuration
        config.utilizationRate = utilizationRate;
        config.lastUpdate = block.timestamp;

        emit InterestRateCalculated(token, utilizationRate, borrowRate, supplyRate, block.timestamp);

        return (borrowRate, supplyRate);
    }

    /// @notice Configure les paramètres de taux pour un token
    /// @param token Adresse du token
    /// @param baseRate Taux de base (basis points)
    /// @param multiplier Multiplicateur (basis points)
    /// @param jumpMultiplier Multiplicateur de saut (basis points)
    /// @param kink1 Premier point d'inflexion (basis points)
    /// @param kink2 Deuxième point d'inflexion (basis points)
    /// @param maxRate Taux maximum (basis points)
    /// @param adjustmentSpeed Vitesse d'ajustement (basis points)
    function setRateConfig(
        address token,
        uint256 baseRate,
        uint256 multiplier,
        uint256 jumpMultiplier,
        uint256 kink1,
        uint256 kink2,
        uint256 maxRate,
        uint256 adjustmentSpeed
    ) external onlyRole(ADMIN_ROLE) {
        require(kink1 < kink2, "Invalid kink points");
        require(kink2 <= BASIS_POINTS, "Kink2 too high");
        require(baseRate <= maxRate, "Base rate exceeds max");
        require(multiplier <= 100000, "Multiplier too high"); // 1000% max

        rateConfigs[token] = RateConfig({
            baseRate: baseRate,
            multiplier: multiplier,
            jumpMultiplier: jumpMultiplier,
            kink1: kink1,
            kink2: kink2,
            maxRate: maxRate,
            adjustmentSpeed: adjustmentSpeed,
            lastUpdate: block.timestamp,
            utilizationRate: 0
        });

        emit RateConfigUpdated(token, baseRate, multiplier, jumpMultiplier, kink1, kink2, maxRate);
    }

    /// @notice Configure les paramètres de stabilisation
    /// @param token Adresse du token
    /// @param targetUtilization Utilisation cible (basis points)
    /// @param stabilityThreshold Seuil de stabilité (basis points)
    /// @param adjustmentFacteur Facteur d'ajustement (basis points)
    function setStabilizationParams(
        address token,
        uint256 targetUtilization,
        uint256 stabilityThreshold,
        uint256 adjustmentFacteur
    ) external onlyRole(ADMIN_ROLE) {
        require(targetUtilization <= BASIS_POINTS, "Invalid target utilization");
        require(stabilityThreshold <= BASIS_POINTS / 2, "Threshold too high");

        stabilizationParams[token] = StabilizationParams({
            targetUtilization: targetUtilization,
            stabilityThreshold: stabilityThreshold,
            adjustmentFactor: adjustmentFacteur
        });

        emit StabilizationParamsUpdated(token, targetUtilization, stabilityThreshold);
    }

    /// @notice Récupère les taux actuels pour un token
    /// @param token Adresse du token
    /// @return borrowRate Taux d'emprunt actuel
    /// @return supplyRate Taux de fourniture actuel
    function getCurrentRates(address token) external view returns (uint256 borrowRate, uint256 supplyRate) {
        RateConfig memory config = rateConfigs[token];
        if (config.lastUpdate == 0) return (0, 0);

        borrowRate = _calculateBorrowRate(config.utilizationRate, config);
        supplyRate = (borrowRate * config.utilizationRate) / BASIS_POINTS;

        return (borrowRate, supplyRate);
    }

    // Fonctions internes

    /// @notice Calcule le taux d'emprunt basé sur l'utilisation
    function _calculateBorrowRate(uint256 utilization, RateConfig memory config) internal pure returns (uint256) {
        if (utilization <= config.kink1) {
            // Segment 1: linéaire de base
            return config.baseRate + (utilization * config.multiplier) / BASIS_POINTS;
        } else if (utilization <= config.kink2) {
            // Segment 2: entre kink1 et kink2
            uint256 rateAtKink1 = config.baseRate + (config.kink1 * config.multiplier) / BASIS_POINTS;
            return rateAtKink1 + ((utilization - config.kink1) * config.jumpMultiplier) / BASIS_POINTS;
        } else {
            // Segment 3: au-dessus de kink2 - taux maximum
            return config.maxRate;
        }
    }

    /// @notice Applique la stabilisation du taux d'utilisation
    function _applyStabilization(address token, uint256 currentUtilization, RateConfig memory config)
        internal
        view
        returns (uint256 stabilizedUtilization)
    {
        StabilizationParams memory params = stabilizationParams[token];

        if (params.targetUtilization == 0) {
            return currentUtilization;
        }

        // Si proche de la cible, stabiliser
        if (
            currentUtilization > params.targetUtilization + params.stabilityThreshold
                || currentUtilization < params.targetUtilization - params.stabilityThreshold
        ) {
            // Ajustement progressif vers la cible
            uint256 adjustment =
                ((currentUtilization > params.targetUtilization
                                ? currentUtilization - params.targetUtilization
                                : params.targetUtilization - currentUtilization)
                        * params.adjustmentFactor) / BASIS_POINTS;

            if (currentUtilization > params.targetUtilization) {
                stabilizedUtilization = currentUtilization - adjustment;
            } else {
                stabilizedUtilization = currentUtilization + adjustment;
            }
        } else {
            stabilizedUtilization = currentUtilization;
        }

        return stabilizedUtilization.min(BASIS_POINTS);
    }

    /// @notice Calcule les intérêts accumulés
    /// @param principal Principal initial
    /// @param rate Taux d'intérêt (basis points par an)
    /// @param timeElapsed Temps écoulé en secondes
    /// @return interest Intérêts accumulés
    function calculateAccruedInterest(uint256 principal, uint256 rate, uint256 timeElapsed)
        external
        pure
        returns (uint256 interest)
    {
        if (principal == 0 || rate == 0 || timeElapsed == 0) {
            return 0;
        }

        // Intérêts = principal * taux * temps / (secondes par an * basis points)
        interest = (principal * rate * timeElapsed) / (365 days * BASIS_POINTS);
        return interest;
    }
}
