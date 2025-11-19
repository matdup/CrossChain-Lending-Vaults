## 📂 **ORACLE/README.md**

```markdown
# Oracle Module - Secure Data Feeds

## 📋 Overview
Enterprise-grade oracle system providing reliable price feeds and comprehensive risk assessment for DeFi operations. Features multi-source aggregation, advanced risk modeling, and robust security mechanisms.

## 🏗️ Contracts Architecture

### PriceOracle.sol
**Purpose**: Multi-source price aggregation with validation and circuit breakers
**Key Functions**:
- `updatePrice(token, price, confidence)` - Submit price from authorized sources
- `getPrice(token)` - Retrieve validated price with freshness check
- `triggerAggregation(token)` - Manual aggregation trigger
- `configureToken(token, heartbeat, thresholds)` - Token-specific configuration

**Aggregation Features**:
- Weighted average from multiple sources
- Confidence-based weighting
- Staleness and deviation protection
- Circuit breaker on extreme movements

### RiskOracle.sol
**Purpose**: Advanced risk assessment with multi-factor analysis
**Key Functions**:
- `updateRiskAssessment(token, volatility, liquidity, marketCap, sentiment)` - Comprehensive risk scoring
- `calculateVolatility(token, periods)` - Historical volatility calculation
- `getRiskLevel(token)` - Risk classification (VERY_LOW to EXTREME)
- `meetsRiskRequirements(token, maxAllowedRisk)` - Compliance checking

**Risk Factors**:
- **Volatility Score**: Historical price stability
- **Liquidity Score**: Market depth and concentration
- **Market Cap Score**: Relative size and stability
- **Sentiment Score**: Market conditions and trends

## 🔗 Integration Points

### Backend Integration
- **Database Tables**: `price_feeds`, `risk_assessments`, `oracle_sources`
- **Events Consumed**: `PriceUpdated`, `RiskAssessmentUpdated`, `CircuitBreakerTriggered`
- **API Endpoints**:
  - `GET /api/v1/oracle/prices/:token`
  - `GET /api/v1/oracle/risk/:token`
  - `POST /api/v1/oracle/webhook/price-update`

### Frontend Integration
- **Components**: `PriceFeedMonitor`, `RiskDashboard`, `OracleHealth`
- **Routes**: `/oracle/prices`, `/oracle/risk`, `/oracle/status`
- **Real-time Updates**: Price changes, risk level adjustments

## ⚠️ Security & Configuration

### Source Management
```javascript
// Example source configuration
{
  "sourceWeights": {
    "0xSource1": 4000,  // 40% weight
    "0xSource2": 3500,  // 35% weight  
    "0xSource3": 2500   // 25% weight
  },
  "validationRules": {
    "maxDeviation": 500,    // 5% maximum deviation
    "heartbeat": 3600,      // 1 hour maximum staleness
    "minConfidence": 8000   // 80% minimum confidence
  }
}
```

### Security Measures
- Source whitelisting with role-based access
- Signature verification for price updates
- Emergency pause functionality
- Regular source performance monitoring

## 🔄 Data Flow Architecture
See the schema: [`diagrams/data-flows/oracle-data-flow.png`](../diagrams/data-flows/oracle-data-flow.png)

```mermaid
graph LR
    A[Source 1] --> B[PriceOracle]
    C[Source 2] --> B
    D[Source 3] --> B
    
    B --> E{Aggregation & Validation}
    E -->|Valid| F[Price Storage]
    E -->|Invalid| G[Circuit Breaker]
    
    F --> H[RiskOracle]
    H --> I[Risk Calculation]
    I --> J[Risk Storage]
    
    F --> K[Consumer Contracts]
    J --> K
```

### Risk Assessment Process
See the schema: [`diagrams/processes/risk-assessment-process.png`](../diagrams/processes/risk-assessment-process.png)

```mermaid
graph TD
    A[Price Data] --> B[Volatility Calculation]
    C[Liquidity Data] --> D[Liquidity Scoring]
    E[Market Data] --> F[Market Cap Analysis]
    G[Sentiment Data] --> H[Sentiment Analysis]
    
    B --> I[Risk Oracle]
    D --> I
    F --> I
    H --> I
    
    I --> J[Weighted Scoring]
    J --> K[Risk Classification]
    K --> L[VERY_LOW to EXTREME]
```

## 📊 Performance Metrics

- **Price Accuracy**: Deviation from reference prices
- **Update Latency**: Time from source to availability
- **Source Reliability**: Uptime and consistency metrics
- **Risk Model Performance**: Accuracy of risk predictions

## 🚀 Emergency Procedures

### Circuit Breaker Activation
1. Price deviation exceeds threshold
2. Automatic aggregation suspension
3. Admin notification and manual review
4. Source investigation and resolution
5. Gradual reactivation with monitoring
```

