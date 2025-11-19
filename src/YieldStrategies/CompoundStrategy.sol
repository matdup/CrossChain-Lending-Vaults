// SPDX-License-Identifier: BUSL-1.1
pragma solidity ^0.8.18;

import "./BaseStrategy.sol";

// Compound V3 interfaces
interface IComet {
    function supply(address asset, uint256 amount) external;
    function withdraw(address asset, uint256 amount) external;
    function balanceOf(address account) external view returns (uint256);
    function baseToken() external view returns (address);
    function getSupplyRate(uint256 utilization) external view returns (uint64);
    function getUtilization() external view returns (uint256);
}

interface ICometRewards {
    function claim(address comet, address account, bool shouldAccrue) external;
}

/// @title CompoundStrategy - Yield farming strategy for Compound V3 protocol
/// @author Mat
/// @notice Deposits assets into Compound V3 to earn lending yields with reward claiming
/// @dev Implements Compound V3 integration with COMP reward harvesting and gas optimization
contract CompoundStrategy is BaseStrategy {
    // Compound V3 addresses
    IComet public comet;
    ICometRewards public constant COMPOUND_REWARDS = ICometRewards(0x1B0e765f6224c21223aE2c16BF6d9f2d0F5d6C8a);

    // Strategy specific state
    uint256 public lastRewardClaim;
    uint256 public rewardClaimCooldown = 1 days;
    address public rewardToken; // COMP token address
    uint256 public minRewardClaim = 1e15; // 0.001 ETH worth of COMP

    // Events
    event CompoundSupplied(address indexed asset, uint256 amount);
    event CompoundWithdrawn(address indexed asset, uint256 amount);
    event RewardsClaimed(address indexed rewardToken, uint256 amount);

    /// @notice Initializes Compound strategy
    /// @param _want Address of the want token (USDC, etc.)
    /// @param _vault Address of the parent vault
    /// @param _performanceFee Performance fee (basis points)
    /// @param _withdrawalFee Withdrawal fee (basis points)
    /// @param _comet Address of Compound Comet contract
    /// @param _rewardToken Address of reward token (COMP)
    constructor(
        address _want,
        address _vault,
        uint256 _performanceFee,
        uint256 _withdrawalFee,
        address _comet,
        address _rewardToken
    ) BaseStrategy(_want, _vault, _performanceFee, _withdrawalFee) {
        require(_comet != address(0), "Invalid comet address");
        require(_rewardToken != address(0), "Invalid reward token");

        comet = IComet(_comet);
        rewardToken = _rewardToken;

        // Verify that want token matches comet base token
        require(comet.baseToken() == _want, "Want token mismatch");

        // Approve Comet to spend want tokens
        IERC20(_want).safeApprove(_comet, type(uint256).max);
    }

    /// @notice Estimated total assets including Compound deposits
    /// @return Total assets managed by strategy
    function estimatedTotalAssets() public view override returns (uint256) {
        // Balance in strategy + balance in Compound
        uint256 contractBalance = IERC20(config.want).balanceOf(address(this));
        uint256 compoundBalance = comet.balanceOf(address(this));
        return contractBalance + compoundBalance;
    }

    /// @notice Check if strategy should be harvested
    /// @return True if harvest conditions are met
    function shouldHarvest() public view override returns (bool) {
        bool cooldownPassed = block.timestamp >= config.lastReport + 12 hours;
        bool rewardsAvailable = _shouldClaimRewards();
        return cooldownPassed || rewardsAvailable;
    }

    /// @notice Harvest yields from Compound and claim rewards
    function _harvest() internal override {
        uint256 harvestedProfit = 0;
        uint256 harvestedLoss = 0;

        // Claim COMP rewards if available and worthwhile
        if (_shouldClaimRewards()) {
            uint256 rewardAmount = _claimRewards();
            if (rewardAmount > 0) {
                // Swap COMP to want token (simplified - in production use DEX)
                harvestedProfit += _swapRewardsToWant(rewardAmount);
                lastRewardClaim = block.timestamp;
            }
        }

        // Compound interest is automatically accrued in balanceOf
        // We calculate profit by comparing current balance to recorded debt
        uint256 currentBalance = comet.balanceOf(address(this));
        if (currentBalance > config.totalDebt) {
            harvestedProfit += currentBalance - config.totalDebt;
        } else if (currentBalance < config.totalDebt) {
            harvestedLoss += config.totalDebt - currentBalance;
        }

        if (harvestedProfit > 0 || harvestedLoss > 0) {
            _reportHarvest(harvestedProfit, harvestedLoss, 0);
        }
    }

    /// @notice Withdraw assets from Compound
    /// @param _amount Amount to withdraw
    /// @return Amount actually withdrawn
    function _withdraw(uint256 _amount) internal override returns (uint256) {
        uint256 balanceBefore = IERC20(config.want).balanceOf(address(this));

        if (_amount > 0) {
            // Calculate how much we need to withdraw from Compound
            uint256 contractBalance = IERC20(config.want).balanceOf(address(this));
            if (contractBalance < _amount) {
                uint256 neededFromCompound = _amount - contractBalance;
                comet.withdraw(config.want, neededFromCompound);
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

        emit CompoundWithdrawn(config.want, withdrawn);
        return withdrawn;
    }

    /// @notice Deposit available funds into Compound
    function _depositToCompound() internal {
        uint256 balance = IERC20(config.want).balanceOf(address(this));
        if (balance > 0) {
            comet.supply(config.want, balance);
            emit CompoundSupplied(config.want, balance);
        }
    }

    /// @notice Check if rewards should be claimed
    /// @return True if rewards should be claimed
    function _shouldClaimRewards() internal view returns (bool) {
        bool cooldownPassed = block.timestamp >= lastRewardClaim + rewardClaimCooldown;
        // In production, check actual reward balance via rewards contract
        return cooldownPassed;
    }

    /// @notice Claim COMP rewards
    /// @return rewardAmount Amount of rewards claimed
    function _claimRewards() internal returns (uint256 rewardAmount) {
        uint256 balanceBefore = IERC20(rewardToken).balanceOf(address(this));

        COMPOUND_REWARDS.claim(address(comet), address(this), true);

        uint256 balanceAfter = IERC20(rewardToken).balanceOf(address(this));
        rewardAmount = balanceAfter - balanceBefore;

        if (rewardAmount > 0) {
            emit RewardsClaimed(rewardToken, rewardAmount);
        }

        return rewardAmount;
    }

    /// @notice Swap reward tokens to want tokens
    /// @param rewardAmount Amount of reward tokens to swap
    /// @return wantAmount Amount of want tokens received
    function _swapRewardsToWant(uint256 rewardAmount) internal returns (uint256 wantAmount) {
        // Simplified implementation - in production use Uniswap or other DEX
        // For now, just return 0 to avoid complexity
        return 0;
    }

    /// @notice Get current Compound supply rate
    /// @return supplyRate Current supply rate in basis points
    function getCompoundSupplyRate() public view returns (uint256 supplyRate) {
        uint256 utilization = comet.getUtilization();
        uint64 rate = comet.getSupplyRate(utilization);
        return (uint256(rate) * 10000) / 1e18; // Convert to basis points
    }

    /// @notice Calculate expected return
    function _calculateExpectedReturn() internal view override returns (uint256) {
        uint256 currentAssets = estimatedTotalAssets();
        uint256 supplyRate = getCompoundSupplyRate();
        return (currentAssets * supplyRate) / (BASIS_POINTS * 365 days);
    }

    /// @notice Calculate APR
    function _calculateAPR() internal view override returns (uint256) {
        return getCompoundSupplyRate();
    }

    /// @notice Calculate APY (compounded)
    function _calculateAPY() internal view override returns (uint256) {
        uint256 apr = getCompoundSupplyRate();
        // Simple compounding calculation
        return apr; // In production, implement proper compounding
    }

    /// @notice Prepare for migration
    function _prepareMigration(address _newStrategy) internal override {
        // Withdraw all funds from Compound
        uint256 compoundBalance = comet.balanceOf(address(this));
        if (compoundBalance > 0) {
            comet.withdraw(config.want, compoundBalance);
        }

        // Claim any pending rewards
        if (_shouldClaimRewards()) {
            _claimRewards();
        }
    }

    /// @notice Set reward claim parameters
    function setRewardParams(uint256 _cooldown, uint256 _minAmount) external onlyRole(ADMIN_ROLE) {
        require(_cooldown >= 1 hours, "Cooldown too short");
        rewardClaimCooldown = _cooldown;
        minRewardClaim = _minAmount;
    }

    /// @notice Emergency exit override
    function _emergencyExit() internal override {
        // Withdraw everything from Compound first
        uint256 compoundBalance = comet.balanceOf(address(this));
        if (compoundBalance > 0) {
            comet.withdraw(config.want, compoundBalance);
        }

        // Claim any available rewards
        _claimRewards();

        // Then call parent emergency exit
        super._emergencyExit();
    }
}
