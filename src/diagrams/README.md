# Diagrams Documentation

## 📁 Structure Overview

### 🏗️ Architecture Diagrams
- `system-overview.png` - High-level system architecture
- `contract-dependencies.png` - Module dependency graph

### 🔄 Data Flow Diagrams  
- `global-data-flow.png` - System-wide data interactions
- `oracle-data-flow.png` - Oracle data processing pipeline
- `lending-process-flow.png` - Lending module workflows
- `strategy-lifecycle.png` - Yield strategy execution flow

### ⚡ Process Diagrams
- `core-process-flow.png` - Core module user interactions
- `cross-chain-arbitrage-flow.png` - Arbitrage strategy execution
- `risk-assessment-process.png` - Risk calculation workflow

## 🛠️ Generation Tools

Diagrams are generated using:
- **Mermaid.js** for diagram definition
- **Mermaid CLI** for PNG generation
- Standardized color schemes and styling

## 🔄 Update Process

1. Edit `.mmd` files in respective folders
2. Run generation script: `npm run diagrams:build`
3. Verify PNG outputs
4. Update references in README files