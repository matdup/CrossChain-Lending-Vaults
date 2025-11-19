// SPDX-License-Identifier: BUSL-1.1
pragma solidity ^0.8.18;

import "./BaseStrategy.sol";

// Aave V3 interfaces
interface IAavePool {
    function supply(address asset, uint256 amount, address onBehalfOf, uint16 referralCode) external;

    function withdraw(address asset, uint256 amount, address to) external returns (uint256);

    function getReserveData(address asset)
        external
        view
        returns (
            uint256,
            uint128,
            uint128,
            uint128,
            uint128,
            uint128,
            uint40,
            address,
            address,
            address,
            address,
            uint8
        );
}

interface IAToken {
    function balanceOf(address user) external view returns (uint256);
    function scaledBalanceOf(address user) external view returns (uint256);
}

/// @title AaveStrategy - Yield farming strategy for Aave protocol
/// @author Mat
/// @notice Deposits assets into Aave to earn lending yields with automatic compounding
/// @dev Implements Aave V3 integration with optimized gas usage and risk management
contract AaveStrategy is BaseStrategy {
    // Aave specific addresses
    IAavePool public constant AAVE_POOL = IAavePool(0x87870Bca3F3fD6335C3F4ce8392D69350B4fA4E2);
    address public aToken;

    // Strategy specific state
    uint256 public minCompoundAmount = 1e6; // Minimum amount to compound (1 USDC)
    uint256 public lastCompoundTimestamp;
    uint256 public compoundCooldown = 6 hours;

    // Events
    event AaveSupplied(address indexed asset, uint256 amount);
    event AaveWithdrawn(address indexed asset, uint256 amount);
    event Compounded(uint256 amountCompounded, uint256 timestamp);

    /// @notice Initializes Aave strategy
    /// @param _want Address of the want token (USDC, DAI, etc.)
    /// @param _vault Address of the parent vault
    /// @param _performanceFee Performance fee (basis points)
    /// @param _withdrawalFee Withdrawal fee (basis points)
    /// @param _aToken Address of corresponding aToken
    constructor(address _want, address _vault, uint256 _performanceFee, uint256 _withdrawalFee, address _aToken)
        BaseStrategy(_want, _vault, _performanceFee, _withdrawalFee)
    {
        require(_aToken != address(0), "Invalid aToken address");
        aToken = _aToken;

        // Approve Aave pool to spend want tokens
        IERC20(_want).safeApprove(address(AAVE_POOL), type(uint256).max);
    }

    /// @notice Estimated total assets including Aave deposits
    /// @return Total assets managed by strategy
    function estimatedTotalAssets() public view override returns (uint256) {
        // Balance in strategy + balance in Aave
        uint256 contractBalance = IERC20(config.want).balanceOf(address(this));
        uint256 aaveBalance = IAToken(aToken).balanceOf(address(this));
        return contractBalance + aaveBalance;
    }

    /// @notice Check if strategy should be harvested
    /// @return True if harvest conditions are met
    function shouldHarvest() public view override returns (bool) {
        // Harvest if cooldown passed and we have enough yield to compound
        bool cooldownPassed = block.timestamp >= lastCompoundTimestamp + compoundCooldown;
        bool enoughYield = _calculateHarvestableProfit() >= minCompoundAmount;
        return cooldownPassed && enoughYield;
    }

    /// @notice Harvest yields from Aave and compound
    function _harvest() internal override {
        uint256 harvestableProfit = _calculateHarvestableProfit();

        if (harvestableProfit < minCompoundAmount) {
            return; // Not enough to compound
        }

        // Withdraw profit from Aave
        uint256 beforeBalance = IERC20(config.want).balanceOf(address(this));
        AAVE_POOL.withdraw(config.want, harvestableProfit, address(this));
        uint256 afterBalance = IERC20(config.want).balanceOf(address(this));

        uint256 actualProfit = afterBalance - beforeBalance;

        if (actualProfit > 0) {
            // Reinvest profit back into Aave
            AAVE_POOL.supply(config.want, actualProfit, address(this), 0);

            // Update reporting
            _reportHarvest(actualProfit, 0, 0);

            lastCompoundTimestamp = block.timestamp;
            emit Compounded(actualProfit, block.timestamp);
        }
    }

    /// @notice Withdraw assets from Aave
    /// @param _amount Amount to withdraw
    /// @return Amount actually withdrawn
    function _withdraw(uint256 _amount) internal override returns (uint256) {
        uint256 balanceBefore = IERC20(config.want).balanceOf(address(this));

        if (_amount > 0) {
            // Calculate how much we need to withdraw from Aave
            uint256 contractBalance = IERC20(config.want).balanceOf(address(this));
            if (contractBalance < _amount) {
                uint256 neededFromAave = _amount - contractBalance;
                AAVE_POOL.withdraw(config.want, neededFromAave, address(this));
            }
        }

        uint256 balanceAfter = IERC20(config.want).balanceOf(address(this));
        uint256 withdrawn = balanceAfter - balanceBefore;

        // Apply withdrawal fee if any
        if (config.withdrawalFee > 0 && withdrawn > 0) {
            uint256 fee = (withdrawn * config.withdrawalFee) / BASIS_POINTS;
            withdrawn -= fee;
            // Send fee to treasury
            // IERC20(config.want).safeTransfer(treasury, fee);
        }

        // Transfer to vault
        if (withdrawn > 0) {
            IERC20(config.want).safeTransfer(config.vault, withdrawn);
        }

        emit AaveWithdrawn(config.want, withdrawn);
        return withdrawn;
    }

    /// @notice Deposit available funds into Aave
    function _depositToAave() internal {
        uint256 balance = IERC20(config.want).balanceOf(address(this));
        if (balance > 0) {
            AAVE_POOL.supply(config.want, balance, address(this), 0);
            emit AaveSupplied(config.want, balance);
        }
    }

    /// @notice Calculate harvestable profit from Aave
    /// @return Harvestable profit amount
    function _calculateHarvestableProfit() internal view returns (uint256) {
        // Current aToken balance represents principal + interest
        uint256 currentBalance = IAToken(aToken).balanceOf(address(this));

        // Calculate profit (current balance minus principal)
        if (currentBalance > config.totalDebt) {
            return currentBalance - config.totalDebt;
        }
        return 0;
    }

    /// @notice Get current Aave supply APY
    /// @return Current supply APY in basis points
    function getAaveAPY() public view returns (uint256) {
        // This would integrate with Aave's oracle to get current rates
        // Simplified implementation
        (uint256 liquidityRate,,,,,,,,,,) = AAVE_POOL.getReserveData(config.want);

        // Convert liquidity rate to APY (simplified calculation)
        return (liquidityRate * 10000) / 1e27; // Convert ray to basis points
    }

    /// @notice Calculate expected return
    function _calculateExpectedReturn() internal view override returns (uint256) {
        uint256 currentAssets = estimatedTotalAssets();
        uint256 apy = getAaveAPY();
        return (currentAssets * apy) / (BASIS_POINTS * 365 days);
    }

    /// @notice Calculate APR
    function _calculateAPR() internal view override returns (uint256) {
        return getAaveAPY(); // Aave provides APR directly
    }

    /// @notice Calculate APY (compounded)
    function _calculateAPY() internal view override returns (uint256) {
        uint256 apr = getAaveAPY();
        // Simple APY calculation: APY = (1 + APR/365)^365 - 1
        // Simplified for on-chain calculation
        return apr; // In production, implement proper compounding formula
    }

    /// @notice Prepare for migration
    function _prepareMigration(address _newStrategy) internal override {
        // Withdraw all funds from Aave
        uint256 aaveBalance = IAToken(aToken).balanceOf(address(this));
        if (aaveBalance > 0) {
            AAVE_POOL.withdraw(config.want, aaveBalance, address(this));
        }
    }

    /// @notice Set compound cooldown and minimum amount
    function setCompoundParams(uint256 _cooldown, uint256 _minAmount) external onlyRole(ADMIN_ROLE) {
        require(_cooldown >= 1 hours, "Cooldown too short");
        require(_minAmount > 0, "Min amount must be positive");

        compoundCooldown = _cooldown;
        minCompoundAmount = _minAmount;
    }

    /// @notice Emergency exit override
    function _emergencyExit() internal override {
        // Withdraw everything from Aave first
        uint256 aaveBalance = IAToken(aToken).balanceOf(address(this));
        if (aaveBalance > 0) {
            AAVE_POOL.withdraw(config.want, aaveBalance, address(this));
        }

        // Then call parent emergency exit
        super._emergencyExit();
    }
}
