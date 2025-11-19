## 📂 **LENDINGMODULE/README.md**

```markdown
# Lending Module - Decentralized Lending Protocol

## 📋 Overview
Complete lending protocol implementation featuring collateralized borrowing, dynamic interest rates, automated liquidations, and sophisticated risk management.

## 🏗️ Contracts Architecture

### LendingPool.sol
**Purpose**: Main lending pool contract managing deposits, borrows, and collateral
**Key Functions**:
- `deposit(token, amount, useAsCollateral)` - Deposit assets with collateral option
- `borrow(token, amount)` - Borrow against collateral with health checks
- `repay(token, amount)` - Repay borrowed amounts
- `withdrawCollateral(token, amount)` - Remove collateral with safety checks

**Key Features**:
- Multi-token market support
- Automatic interest accrual
- Integrated health factor monitoring

### HealthCalculator.sol
**Purpose**: Advanced risk assessment engine for position health monitoring
**Key Functions**:
- `calculateHealthFactor(user, collateralToken, debtToken)` - Real-time health scoring
- `isPositionLiquidatable(user, collateralToken)` - Liquidation eligibility
- `validateBorrow(user, additionalDebt)` - Pre-borrow risk assessment

**Risk Parameters**:
- Collateral Factors (0-100%)
- Liquidation Thresholds
- Liquidation Bonuses
- Debt Ceilings per token

### InterestRateModel.sol
**Purpose**: Sophisticated interest rate modeling with multi-segment curves
**Key Functions**:
- `calculateInterestRates(token, totalBorrows, totalLiquidity)` - Dynamic rate calculation
- `setRateConfig()` - Configure kink points and multipliers
- `getCurrentRates(token)` - Real-time rate queries

**Rate Model**:
- Base rate + utilization-based multipliers
- Kink points for rate segmentation
- Stabilization mechanisms

### LiquidationEngine.sol
**Purpose**: Automated liquidation system with fair incentive mechanisms
**Key Functions**:
- `executeLiquidation(user, collateralToken, debtToken, amount)` - Liquidate undercollateralized positions
- `calculateMaxLiquidation()` - Position-based liquidation limits
- `emergencyLiquidation()` - Admin override capability

**Liquidation Features**:
- Configurable close factors
- Dynamic bonus calculations
- Anti-manipulation protections

## 🔗 Integration Points

### Backend Integration
- **Database Tables**: `lending_positions`, `borrow_histories`, `liquidation_events`
- **Events Consumed**: `Deposit`, `Borrow`, `Repay`, `LiquidationExecuted`
- **API Endpoints**:
  - `POST /api/v1/lending/deposit`
  - `POST /api/v1/lending/borrow`
  - `GET /api/v1/lending/positions/:user`

### Frontend Integration
- **Components**: `LendingDashboard`, `BorrowModal`, `CollateralManager`, `LiquidationAlerts`
- **Routes**: `/lending/markets`, `/lending/portfolio`, `/lending/history`
- **Real-time Data**: Health factor monitoring, interest rate updates

## ⚠️ Risk Management & Security

### Risk Parameters Configuration
```javascript
// Example risk configuration
{
  "USDC": {
    "collateralFactor": 8500,    // 85%
    "liquidationThreshold": 8800, // 88%
    "liquidationBonus": 10800,    // 8% bonus
    "debtCeiling": 1000000000     // 1B units
  }
}
```

### Security Considerations
- Reentrancy protection on all external functions
- Oracle price validation and staleness checks
- Circuit breakers for extreme market conditions
- Multi-sig for critical parameter updates

## 🔄 Lending Process Flow
See the schema: [`diagrams/data-flows/lending-process-flow.png`](../diagrams/data-flows/lending-process-flow.png)

```mermaid
graph TD
    A[User Action] --> B{Action Type?}
    B -->|Deposit| C[LendingPool.deposit]
    B -->|Borrow| D[HealthCalculator.validateBorrow]
    B -->|Liquidate| E[LiquidationEngine.executeLiquidation]
    
    C --> F[Update Balances]
    D --> G[Health Check Pass?]
    G -->|Yes| H[Process Borrow]
    G -->|No| I[Reject Borrow]
    
    E --> J[Seize Collateral]
    J --> K[Repay Debt]
    K --> L[Transfer Bonus]
    
    F --> M[Update Interest]
    H --> M
    L --> M
```

## 📊 Monitoring & Analytics

- **Protocol Health**: Total borrows vs total collateral
- **Liquidation Efficiency**: Success rate and average bonus
- **Interest Rate Performance**: Rate utilization and stability
- **Risk Metrics**: Health factor distribution, at-risk positions
```