// SPDX-License-Identifier: BUSL-1.1
pragma solidity ^0.8.18;

/**
 * @title SystemConstants
 * @notice Constantes partagées à travers tout le système
 */
library SystemConstants {
    uint256 public constant BASIS_POINTS = 10000;
    uint256 public constant FEE_DENOMINATOR = 10000;
    uint256 public constant PRICE_PRECISION = 1e8;
    uint256 public constant HEALTH_FACTOR_PRECISION = 1e18;
    
    // Rôles communs
    bytes32 public constant ADMIN_ROLE = keccak256("ADMIN_ROLE");
    bytes32 public constant STRATEGIST_ROLE = keccak256("STRATEGIST_ROLE");
    bytes32 public constant KEEPER_ROLE = keccak256("KEEPER_ROLE");
    
    // Limites de sécurité
    uint256 public constant MAX_PERFORMANCE_FEE = 2000; // 20%
    uint256 public constant MAX_WITHDRAWAL_FEE = 100;   // 1%
    uint256 public constant MAX_RESERVE_FACTOR = 3000;  // 30%
}