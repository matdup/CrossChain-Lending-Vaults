## 📂 **CORE/README.md**

```markdown
# Core Module - Foundation Contracts

## 📋 Overview
Foundation layer providing ERC-4626 vaults and cross-chain infrastructure for the entire DeFi protocol. Handles secure asset custody, multi-chain operations, and protocol governance.

## 🏗️ Contracts Architecture

### VaultERC4626.sol
**Purpose**: Standard-compliant tokenized vault implementation with enterprise security features
**Key Functions**:
- `deposit(assets, receiver)` - ERC-4626 compliant deposits with role-based access
- `emergencyWithdraw()` - Emergency asset recovery when paused
- `strategyInvest(amount)` - Delegate assets to yield strategies
- `setDepositLimit(limit)` - Configure per-address deposit caps

**Dependencies**: 
- OpenZeppelin ERC-4626, AccessControl, Pausable, ReentrancyGuard
- CrossChainManager for cross-chain operations

### CrossChainVault.sol
**Purpose**: Multi-chain asset management with granular position tracking
**Key Functions**:
- `depositCrossChain(chainId, assets)` - Cross-chain deposits with allocation management
- `processCrossChainWithdrawal()` - Handle incoming cross-chain withdrawals
- `registerChainVault(chainId, vaultAddress)` - Configure new blockchain support
- `getUserCrossChainPositions()` - Multi-chain portfolio view

**Events**:
- `CrossChainDeposit(bytes32 messageId, uint64 chainId, address user, uint256 assets)`
- `CrossChainSettlement(bytes32 messageId, address user, uint256 assets, bool isDeposit)`

### CrossChainManager.sol
**Purpose**: Secure cross-chain messaging and bridge management with fee optimization
**Key Functions**:
- `sendCrossChain(destinationChainId, vault, token, amount)` - Initiate cross-chain transfers
- `receiveCrossChain()` - Process and validate incoming messages
- `setChainConfig(chainId, bridgeEndpoint, limits)` - Configure blockchain parameters
- `calculateFees(chainId, amount)` - Bridge fee estimation with dynamic pricing

**Security Features**:
- Message validation and replay protection
- Emergency stop mechanism
- Role-based access control for relayers

## 🔗 Integration Points

### Backend Integration
- **Database Tables**: `cross_chain_positions`, `bridge_transactions`, `chain_configs`
- **Events Consumed**: `MessageSent`, `MessageReceived`, `CrossChainSettlement`
- **API Endpoints**: 
  - `POST /api/v1/vaults/deposit-cross-chain`
  - `GET /api/v1/vaults/:address/positions`
  - `GET /api/v1/chains/supported`

### Frontend Integration
- **Components**: `VaultDashboard`, `CrossChainTransferModal`, `PortfolioOverview`
- **Routes**: `/vaults/:address`, `/cross-chain/transfer`, `/portfolio`
- **State Management**: Cross-chain position tracking, real-time balance updates

## ⚠️ Deployment & Security

### Upgrade Considerations
- `VaultERC4626` - CRITICAL: Affects all user deposits and shares
- `CrossChainManager` - Requires bridge provider coordination and message format compatibility
- Deployment order: CrossChainManager → Vaults → Strategies (with proper testing)

### Security Notes
- Emergency pause functions for all critical operations
- Cross-chain message validation with nonce and timestamp checks
- Multi-sig required for bridge parameter changes and fee adjustments
- Regular security reviews for cross-chain integration points

## 🔄 Process Flow
See the schema: [`diagrams/processes/core-process-flow.png`](../diagrams/processes/core-process-flow.png)

```mermaid
graph TD
    A[User Deposit] --> B{Vault Type?}
    B -->|Local| C[VaultERC4626]
    B -->|Cross-Chain| D[CrossChainVault]
    
    C --> E[Mint Shares]
    E --> F[Update Local Balances]
    
    D --> G[Check Allocation]
    G --> H[CrossChainManager]
    H --> I[Bridge Protocol]
    I --> J[Destination Chain]
    J --> K[Target Vault]
    
    F --> L[Portfolio Updated]
    K --> L
```

## 🎯 Key Metrics & Monitoring

- **TVL per Vault**: Total Value Locked tracking
- **Cross-Chain Volume**: Transfer volume between chains
- **Bridge Efficiency**: Success rate and latency
- **Gas Optimization**: Cost per operation metrics
```

