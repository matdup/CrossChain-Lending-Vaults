// SPDX-License-Identifier: BUSL-1.1
pragma solidity ^0.8.18;

import "./BaseStrategy.sol";

// Cross-chain interfaces
interface ICrossChainManager {
    function sendCrossChain(uint64 destinationChainId, address destinationVault, address token, uint256 amount)
        external
        returns (bytes32);

    function getChainConfig(uint64 chainId)
        external
        view
        returns (bool isSupported, uint256 maxTransferLimit, uint256 feePercentage);
}

interface IPriceOracle {
    function getPrice(address token) external view returns (uint256);
}

/// @title CrossChainArbStrategy - Cross-chain arbitrage strategy for yield optimization
/// @author Mat
/// @notice Executes arbitrage opportunities across multiple blockchains
/// @dev Implements sophisticated cross-chain yield farming with risk management
contract CrossChainArbStrategy is BaseStrategy {
    // Cross-chain components
    ICrossChainManager public crossChainManager;
    IPriceOracle public priceOracle;

    // Strategy specific state
    struct ChainOpportunity {
        uint64 chainId;
        uint256 expectedYield; // Expected yield in basis points
        uint256 maxAllocation; // Maximum allocation in want tokens
        uint256 currentAllocation; // Current allocation
        bool isActive;
    }

    struct ArbitragePosition {
        uint64 sourceChainId;
        uint64 targetChainId;
        uint256 amount;
        uint256 expectedProfit;
        uint256 timestamp;
        bytes32 messageId;
        bool isActive;
    }

    mapping(uint64 => ChainOpportunity) public chainOpportunities;
    mapping(bytes32 => ArbitragePosition) public arbitragePositions;
    uint64[] public supportedChains;

    // Risk parameters
    uint256 public maxSingleArbAmount = 10000e6; // 10,000 USDC max per arb
    uint256 public minExpectedProfit = 50; // 0.5% minimum profit
    uint256 public maxSlippage = 100; // 1% max slippage
    uint256 public cooldownPeriod = 30 minutes;

    uint256 public lastArbitrageExecution;
    uint256 public totalArbProfit;
    uint256 public totalArbLoss;

    // Events
    event ArbitrageExecuted(
        bytes32 indexed positionId,
        uint64 indexed sourceChain,
        uint64 indexed targetChain,
        uint256 amount,
        uint256 expectedProfit
    );

    event ArbitrageCompleted(bytes32 indexed positionId, uint256 actualProfit, uint256 slippage);

    event ChainOpportunityUpdated(uint64 indexed chainId, uint256 expectedYield, uint256 maxAllocation);

    /// @notice Initializes cross-chain arbitrage strategy
    /// @param _want Address of the want token
    /// @param _vault Address of the parent vault
    /// @param _performanceFee Performance fee (basis points)
    /// @param _withdrawalFee Withdrawal fee (basis points)
    /// @param _crossChainManager Address of cross-chain manager
    /// @param _priceOracle Address of price oracle
    constructor(
        address _want,
        address _vault,
        uint256 _performanceFee,
        uint256 _withdrawalFee,
        address _crossChainManager,
        address _priceOracle
    ) BaseStrategy(_want, _vault, _performanceFee, _withdrawalFee) {
        require(_crossChainManager != address(0), "Invalid cross-chain manager");
        require(_priceOracle != address(0), "Invalid price oracle");

        crossChainManager = ICrossChainManager(_crossChainManager);
        priceOracle = IPriceOracle(_priceOracle);
    }

    /// @notice Estimated total assets across all chains
    /// @return Total assets managed by strategy
    function estimatedTotalAssets() public view override returns (uint256) {
        uint256 total = IERC20(config.want).balanceOf(address(this));

        // Add allocations on other chains (simplified - in production would track actual balances)
        for (uint256 i = 0; i < supportedChains.length; i++) {
            total += chainOpportunities[supportedChains[i]].currentAllocation;
        }

        return total;
    }

    /// @notice Check if arbitrage opportunity exists
    /// @return True if profitable arbitrage exists
    function shouldHarvest() public view override returns (bool) {
        if (block.timestamp < lastArbitrageExecution + cooldownPeriod) {
            return false;
        }

        (bool opportunityExists, uint64 bestChainId, uint256 expectedProfit) = _findBestArbitrage();
        return opportunityExists && expectedProfit >= minExpectedProfit;
    }

    /// @notice Execute cross-chain arbitrage
    function _harvest() internal override {
        (bool opportunityExists, uint64 bestChainId, uint256 expectedProfit) = _findBestArbitrage();

        if (!opportunityExists || expectedProfit < minExpectedProfit) {
            return;
        }

        // Calculate amount to arbitrage (capped by various limits)
        uint256 arbAmount = _calculateArbAmount(bestChainId, expectedProfit);

        if (arbAmount == 0) {
            return;
        }

        // Execute cross-chain transfer
        bytes32 messageId = _executeCrossChainArbitrage(bestChainId, arbAmount, expectedProfit);

        if (messageId != bytes32(0)) {
            lastArbitrageExecution = block.timestamp;
            _updateAllocations(bestChainId, arbAmount, true);
        }
    }

    /// @notice Withdraw assets from strategy
    /// @param _amount Amount to withdraw
    /// @return Amount actually withdrawn
    function _withdraw(uint256 _amount) internal override returns (uint256) {
        uint256 totalWithdrawn = 0;
        uint256 remainingAmount = _amount;

        // First, use local balance
        uint256 localBalance = IERC20(config.want).balanceOf(address(this));
        uint256 fromLocal = localBalance < remainingAmount ? localBalance : remainingAmount;

        if (fromLocal > 0) {
            IERC20(config.want).safeTransfer(config.vault, fromLocal);
            totalWithdrawn += fromLocal;
            remainingAmount -= fromLocal;
        }

        // If more needed, recall funds from other chains
        if (remainingAmount > 0) {
            uint256 recalled = _recallFromChains(remainingAmount);
            totalWithdrawn += recalled;
        }

        // Apply withdrawal fee
        if (config.withdrawalFee > 0 && totalWithdrawn > 0) {
            uint256 fee = (totalWithdrawn * config.withdrawalFee) / BASIS_POINTS;
            totalWithdrawn -= fee;
            // IERC20(config.want).safeTransfer(treasury, fee);
        }

        return totalWithdrawn;
    }

    /// @notice Add chain opportunity for arbitrage
    /// @param chainId Chain ID to add
    /// @param expectedYield Expected yield on this chain (basis points)
    /// @param maxAllocation Maximum allocation to this chain
    function addChainOpportunity(uint64 chainId, uint256 expectedYield, uint256 maxAllocation)
        external
        onlyRole(ADMIN_ROLE)
    {
        require(expectedYield > 0, "Invalid expected yield");
        require(maxAllocation > 0, "Invalid max allocation");

        (bool isSupported,,) = crossChainManager.getChainConfig(chainId);
        require(isSupported, "Chain not supported by bridge");

        if (!chainOpportunities[chainId].isActive) {
            supportedChains.push(chainId);
        }

        chainOpportunities[chainId] = ChainOpportunity({
            chainId: chainId,
            expectedYield: expectedYield,
            maxAllocation: maxAllocation,
            currentAllocation: chainOpportunities[chainId].currentAllocation,
            isActive: true
        });

        emit ChainOpportunityUpdated(chainId, expectedYield, maxAllocation);
    }

    /// @notice Remove chain from arbitrage opportunities
    /// @param chainId Chain ID to remove
    function removeChainOpportunity(uint64 chainId) external onlyRole(ADMIN_ROLE) {
        require(chainOpportunities[chainId].isActive, "Chain not active");

        chainOpportunities[chainId].isActive = false;

        // Remove from supported chains array
        for (uint256 i = 0; i < supportedChains.length; i++) {
            if (supportedChains[i] == chainId) {
                supportedChains[i] = supportedChains[supportedChains.length - 1];
                supportedChains.pop();
                break;
            }
        }

        // Recall funds from this chain
        _recallFromChain(chainId, chainOpportunities[chainId].currentAllocation);
    }

    // Internal functions

    /// @notice Find best arbitrage opportunity
    function _findBestArbitrage() internal view returns (bool, uint64, uint256) {
        uint64 bestChainId = 0;
        uint256 bestProfit = 0;

        for (uint256 i = 0; i < supportedChains.length; i++) {
            uint64 chainId = supportedChains[i];
            ChainOpportunity memory opportunity = chainOpportunities[chainId];

            if (opportunity.isActive) {
                uint256 availableAllocation = opportunity.maxAllocation - opportunity.currentAllocation;
                uint256 potentialProfit = (availableAllocation * opportunity.expectedYield) / BASIS_POINTS;

                if (potentialProfit > bestProfit && availableAllocation > 0) {
                    bestProfit = potentialProfit;
                    bestChainId = chainId;
                }
            }
        }

        return (bestChainId != 0, bestChainId, bestProfit);
    }

    /// @notice Calculate arbitrage amount considering various limits
    function _calculateArbAmount(uint64 chainId, uint256 expectedProfit) internal view returns (uint256) {
        ChainOpportunity memory opportunity = chainOpportunities[chainId];
        uint256 availableAllocation = opportunity.maxAllocation - opportunity.currentAllocation;

        // Consider multiple limits
        uint256 amountByAllocation = availableAllocation;
        uint256 amountByProfit = (expectedProfit * BASIS_POINTS) / opportunity.expectedYield;
        uint256 amountByMaxSingle = maxSingleArbAmount;

        // Take minimum of all limits
        uint256 calculatedAmount = amountByAllocation;
        if (amountByProfit < calculatedAmount) calculatedAmount = amountByProfit;
        if (amountByMaxSingle < calculatedAmount) calculatedAmount = amountByMaxSingle;

        // Ensure we have enough local balance
        uint256 localBalance = IERC20(config.want).balanceOf(address(this));
        if (localBalance < calculatedAmount) {
            calculatedAmount = localBalance;
        }

        return calculatedAmount;
    }

    /// @notice Execute cross-chain arbitrage transfer
    function _executeCrossChainArbitrage(uint64 chainId, uint256 amount, uint256 expectedProfit)
        internal
        returns (bytes32 messageId)
    {
        // In production, this would be the target chain's vault address
        address targetVault = address(0); // Would be configured per chain

        messageId = crossChainManager.sendCrossChain(chainId, targetVault, config.want, amount);

        // Record the arbitrage position
        arbitragePositions[messageId] = ArbitragePosition({
            sourceChainId: uint64(block.chainid),
            targetChainId: chainId,
            amount: amount,
            expectedProfit: expectedProfit,
            timestamp: block.timestamp,
            messageId: messageId,
            isActive: true
        });

        emit ArbitrageExecuted(messageId, uint64(block.chainid), chainId, amount, expectedProfit);

        return messageId;
    }

    /// @notice Update chain allocations
    function _updateAllocations(uint64 chainId, uint256 amount, bool isIncrease) internal {
        if (isIncrease) {
            chainOpportunities[chainId].currentAllocation += amount;
        } else {
            chainOpportunities[chainId].currentAllocation -= amount;
        }
    }

    /// @notice Recall funds from specific chain
    function _recallFromChain(uint64 chainId, uint256 amount) internal returns (uint256) {
        // In production, this would initiate cross-chain withdrawal
        // For now, simulate successful recall
        _updateAllocations(chainId, amount, false);
        return amount;
    }

    /// @notice Recall funds from multiple chains
    function _recallFromChains(uint256 amount) internal returns (uint256 totalRecalled) {
        uint256 remaining = amount;

        for (uint256 i = 0; i < supportedChains.length && remaining > 0; i++) {
            uint64 chainId = supportedChains[i];
            ChainOpportunity storage opportunity = chainOpportunities[chainId];

            if (opportunity.currentAllocation > 0) {
                uint256 recallAmount =
                    opportunity.currentAllocation < remaining ? opportunity.currentAllocation : remaining;

                uint256 recalled = _recallFromChain(chainId, recallAmount);
                totalRecalled += recalled;
                remaining -= recalled;
            }
        }

        return totalRecalled;
    }

    /// @notice Calculate expected return
    function _calculateExpectedReturn() internal view override returns (uint256) {
        uint256 totalExpected = 0;

        for (uint256 i = 0; i < supportedChains.length; i++) {
            ChainOpportunity memory opportunity = chainOpportunities[supportedChains[i]];
            if (opportunity.isActive) {
                totalExpected += (opportunity.currentAllocation * opportunity.expectedYield) / BASIS_POINTS;
            }
        }

        return totalExpected / 365 days; // Daily expected return
    }

    /// @notice Calculate weighted average APR
    function _calculateAPR() internal view override returns (uint256) {
        uint256 totalAllocation = 0;
        uint256 weightedYield = 0;

        for (uint256 i = 0; i < supportedChains.length; i++) {
            ChainOpportunity memory opportunity = chainOpportunities[supportedChains[i]];
            if (opportunity.isActive && opportunity.currentAllocation > 0) {
                weightedYield += opportunity.currentAllocation * opportunity.expectedYield;
                totalAllocation += opportunity.currentAllocation;
            }
        }

        if (totalAllocation == 0) return 0;
        return weightedYield / totalAllocation;
    }

    /// @notice Calculate APY
    function _calculateAPY() internal view override returns (uint256) {
        return _calculateAPR(); // Same as APR for simplicity
    }

    /// @notice Prepare for migration
    function _prepareMigration(address _newStrategy) internal override {
        // Recall all funds from other chains
        _recallFromChains(type(uint256).max);
    }

    /// @notice Set arbitrage parameters
    function setArbParams(uint256 _maxSingleArb, uint256 _minExpectedProfit, uint256 _maxSlippage, uint256 _cooldown)
        external
        onlyRole(ADMIN_ROLE)
    {
        require(_maxSingleArb > 0, "Invalid max arb amount");
        require(_minExpectedProfit > 0, "Invalid min profit");
        require(_maxSlippage <= 500, "Slippage too high"); // 5% max
        require(_cooldown >= 5 minutes, "Cooldown too short");

        maxSingleArbAmount = _maxSingleArb;
        minExpectedProfit = _minExpectedProfit;
        maxSlippage = _maxSlippage;
        cooldownPeriod = _cooldown;
    }

    /// @notice Get supported chains count
    function getSupportedChainsCount() external view returns (uint256) {
        return supportedChains.length;
    }

    /// @notice Emergency exit override
    function _emergencyExit() internal override {
        // Recall all funds from other chains first
        _recallFromChains(type(uint256).max);

        // Then call parent emergency exit
        super._emergencyExit();
    }
}
