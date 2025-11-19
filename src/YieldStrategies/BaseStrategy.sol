// SPDX-License-Identifier: BUSL-1.1
pragma solidity ^0.8.18;

import "@openzeppelin/contracts/access/AccessControl.sol";
import "@openzeppelin/contracts/security/Pausable.sol";
import "@openzeppelin/contracts/security/ReentrancyGuard.sol";
import "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";

/// @title BaseStrategy - Abstract base contract for all yield farming strategies
/// @author Mat
/// @notice Provides common functionality, security patterns, and interfaces for all strategies
/// @dev Implements standard hooks, access control, and emergency procedures
abstract contract BaseStrategy is AccessControl, Pausable, ReentrancyGuard {
    using SafeERC20 for IERC20;

    bytes32 public constant ADMIN_ROLE = keccak256("ADMIN_ROLE");
    bytes32 public constant STRATEGIST_ROLE = keccak256("STRATEGIST_ROLE");
    bytes32 public constant KEEPER_ROLE = keccak256("KEEPER_ROLE");
    bytes32 public constant VAULT_ROLE = keccak256("VAULT_ROLE");

    /// @notice Strategy configuration structure
    struct StrategyConfig {
        address want; // Primary token the strategy handles
        address vault; // Vault that owns this strategy
        uint256 performanceFee; // Performance fee (basis points)
        uint256 withdrawalFee; // Withdrawal fee (basis points)
        uint256 debtRatio; // Maximum borrow ratio (basis points)
        uint256 minDebtPerHarvest; // Minimum profit to trigger harvest
        uint256 maxDebtPerHarvest; // Maximum profit per harvest
        uint256 lastReport; // Timestamp of last report
        uint256 totalDebt; // Total outstanding debt
        uint256 totalGain; // Total lifetime gains
        uint256 totalLoss; // Total lifetime losses
    }

    /// @notice Performance metrics structure
    struct PerformanceMetrics {
        uint256 estimatedTotalAssets;
        uint256 debtOutstanding;
        uint256 creditAvailable;
        uint256 expectedReturn;
        uint256 apr; // Annual Percentage Rate (basis points)
        uint256 apy; // Annual Percentage Yield (basis points)
    }

    // Strategy configuration
    StrategyConfig public config;

    // Constants
    uint256 public constant BASIS_POINTS = 10000;
    uint256 public constant MAX_BPS = 10000;
    uint256 public constant MAX_PERFORMANCE_FEE = 2000; // 20% max
    uint256 public constant MAX_WITHDRAWAL_FEE = 100; // 1% max

    // Events
    event StrategyInitialized(
        address indexed want, address indexed vault, uint256 performanceFee, uint256 withdrawalFee
    );

    event Harvested(uint256 profit, uint256 loss, uint256 debtPayment, uint256 debtOutstanding, uint256 performanceFee);

    event StrategyUpdated(uint256 performanceFee, uint256 withdrawalFee, uint256 debtRatio);

    event EmergencyExitActivated();
    event TendExecuted(uint256 totalAssetsTended);

    /// @notice Initializes the base strategy
    /// @param _want Address of the want token
    /// @param _vault Address of the parent vault
    /// @param _performanceFee Performance fee (basis points)
    /// @param _withdrawalFee Withdrawal fee (basis points)
    constructor(address _want, address _vault, uint256 _performanceFee, uint256 _withdrawalFee) {
        require(_want != address(0), "Invalid want token");
        require(_vault != address(0), "Invalid vault");
        require(_performanceFee <= MAX_PERFORMANCE_FEE, "Performance fee too high");
        require(_withdrawalFee <= MAX_WITHDRAWAL_FEE, "Withdrawal fee too high");

        config = StrategyConfig({
            want: _want,
            vault: _vault,
            performanceFee: _performanceFee,
            withdrawalFee: _withdrawalFee,
            debtRatio: 10000, // 100% initially
            minDebtPerHarvest: 0,
            maxDebtPerHarvest: type(uint256).max,
            lastReport: block.timestamp,
            totalDebt: 0,
            totalGain: 0,
            totalLoss: 0
        });

        _setupRole(DEFAULT_ADMIN_ROLE, msg.sender);
        _setupRole(ADMIN_ROLE, msg.sender);
        _setupRole(STRATEGIST_ROLE, msg.sender);
        _setupRole(KEEPER_ROLE, msg.sender);
        _setupRole(VAULT_ROLE, _vault);

        emit StrategyInitialized(_want, _vault, _performanceFee, _withdrawalFee);
    }

    /// @notice Primary entry point for strategy execution
    /// @dev Called by keepers to harvest yields and manage positions
    function harvest() external whenNotPaused nonReentrant onlyRole(KEEPER_ROLE) {
        _harvest();
    }

    /// @notice Withdraw assets from strategy
    /// @param _amount Amount of want tokens to withdraw
    /// @return Amount actually withdrawn
    function withdraw(uint256 _amount) external whenNotPaused nonReentrant onlyRole(VAULT_ROLE) returns (uint256) {
        return _withdraw(_amount);
    }

    /// @notice Migrate all assets to new strategy
    /// @param _newStrategy Address of new strategy
    function migrate(address _newStrategy) external whenNotPaused onlyRole(ADMIN_ROLE) {
        require(_newStrategy != address(0), "Invalid new strategy");
        _prepareMigration(_newStrategy);
        _transferAllAssets(_newStrategy);
    }

    /// @notice Update strategy parameters
    /// @param _performanceFee New performance fee (basis points)
    /// @param _withdrawalFee New withdrawal fee (basis points)
    /// @param _debtRatio New debt ratio (basis points)
    function setStrategyParams(uint256 _performanceFee, uint256 _withdrawalFee, uint256 _debtRatio)
        external
        onlyRole(ADMIN_ROLE)
    {
        require(_performanceFee <= MAX_PERFORMANCE_FEE, "Performance fee too high");
        require(_withdrawalFee <= MAX_WITHDRAWAL_FEE, "Withdrawal fee too high");
        require(_debtRatio <= BASIS_POINTS, "Debt ratio too high");

        config.performanceFee = _performanceFee;
        config.withdrawalFee = _withdrawalFee;
        config.debtRatio = _debtRatio;

        emit StrategyUpdated(_performanceFee, _withdrawalFee, _debtRatio);
    }

    /// @notice Emergency function to exit position and return all assets to vault
    function emergencyExit() external whenNotPaused onlyRole(ADMIN_ROLE) {
        _emergencyExit();
        emit EmergencyExitActivated();
    }

    /// @notice Estimated total assets managed by strategy
    /// @return Total estimated assets
    function estimatedTotalAssets() public view virtual returns (uint256) {
        return IERC20(config.want).balanceOf(address(this));
    }

    /// @notice Check if strategy should be harvested
    /// @return True if harvest conditions are met
    function shouldHarvest() public view virtual returns (bool) {
        // Harvest if enough time has passed or significant profit available
        return block.timestamp >= config.lastReport + 12 hours;
    }

    /// @notice Check if strategy should be tended (rebalanced)
    /// @return True if tend conditions are met
    function shouldTend() public view virtual returns (bool) {
        return false; // Override in child contracts
    }

    // Abstract functions to be implemented by child strategies

    /// @notice Harvest yields and manage positions
    function _harvest() internal virtual;

    /// @notice Withdraw assets from strategy
    function _withdraw(uint256 _amount) internal virtual returns (uint256);

    /// @notice Prepare for migration to new strategy
    function _prepareMigration(address _newStrategy) internal virtual;

    /// @notice Emergency exit procedure
    function _emergencyExit() internal virtual {
        // Default implementation - withdraw all assets
        uint256 balance = estimatedTotalAssets();
        if (balance > 0) {
            IERC20(config.want).safeTransfer(config.vault, balance);
        }
        config.totalDebt = 0;
    }

    /// @notice Transfer all assets to new strategy
    function _transferAllAssets(address _newStrategy) internal virtual {
        uint256 balance = IERC20(config.want).balanceOf(address(this));
        if (balance > 0) {
            IERC20(config.want).safeTransfer(_newStrategy, balance);
        }
    }

    /// @notice Protected function to send performance fees to treasury
    function _chargePerformanceFee(uint256 _profit) internal returns (uint256) {
        if (_profit == 0 || config.performanceFee == 0) return 0;

        uint256 fee = (_profit * config.performanceFee) / BASIS_POINTS;
        if (fee > 0) {
            // In production, send to treasury address
            // IERC20(config.want).safeTransfer(treasury, fee);
        }
        return fee;
    }

    /// @notice Report harvest results and update accounting
    function _reportHarvest(uint256 _profit, uint256 _loss, uint256 _debtPayment) internal {
        config.totalGain += _profit;
        config.totalLoss += _loss;
        config.totalDebt = config.totalDebt + _profit - _loss - _debtPayment;
        config.lastReport = block.timestamp;

        emit Harvested(_profit, _loss, _debtPayment, 0, _chargePerformanceFee(_profit));
    }

    /// @notice Get performance metrics for strategy
    function getPerformanceMetrics() external view returns (PerformanceMetrics memory) {
        return PerformanceMetrics({
            estimatedTotalAssets: estimatedTotalAssets(),
            debtOutstanding: config.totalDebt,
            creditAvailable: _calculateCreditAvailable(),
            expectedReturn: _calculateExpectedReturn(),
            apr: _calculateAPR(),
            apy: _calculateAPY()
        });
    }

    /// @notice Calculate available credit for strategy
    function _calculateCreditAvailable() internal view virtual returns (uint256) {
        uint256 strategyLimit = (IERC20(config.want).balanceOf(config.vault) * config.debtRatio) / BASIS_POINTS;
        uint256 currentDebt = config.totalDebt;

        if (strategyLimit > currentDebt) {
            return strategyLimit - currentDebt;
        }
        return 0;
    }

    /// @notice Calculate expected return (to be overridden)
    function _calculateExpectedReturn() internal view virtual returns (uint256) {
        return 0;
    }

    /// @notice Calculate APR (to be overridden)
    function _calculateAPR() internal view virtual returns (uint256) {
        return 0;
    }

    /// @notice Calculate APY (to be overridden)
    function _calculateAPY() internal view virtual returns (uint256) {
        return 0;
    }

    function pause() external onlyRole(ADMIN_ROLE) {
        _pause();
    }

    function unpause() external onlyRole(ADMIN_ROLE) {
        _unpause();
    }

    /// @notice Receive ether (if strategy handles ETH)
    receive() external payable {}
}
