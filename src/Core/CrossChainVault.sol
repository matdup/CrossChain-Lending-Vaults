// SPDX-License-Identifier: BUSL-1.1
pragma solidity ^0.8.18;

import "@openzeppelin/contracts/token/ERC20/extensions/ERC4626.sol";
import "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import "@openzeppelin/contracts/access/AccessControl.sol";
import "@openzeppelin/contracts/security/Pausable.sol";
import "@openzeppelin/contracts/security/ReentrancyGuard.sol";
import "./CrossChainManager.sol";

/// @title CrossChainVault - Vault ERC-4626 avec capacités cross-chain
/// @author Mat
/// @notice Vault multi-chains permettant des dépôts/retraits sur différentes blockchains
/// @dev Combine ERC-4626 standard avec gestion cross-chain via CrossChainManager
contract CrossChainVault is ERC4626, AccessControl, Pausable, ReentrancyGuard {
    using SafeERC20 for IERC20;

    bytes32 public constant ADMIN_ROLE = keccak256("ADMIN_ROLE");
    bytes32 public constant INVESTOR_ROLE = keccak256("INVESTOR_ROLE");
    bytes32 public constant STRATEGY_ROLE = keccak256("STRATEGY_ROLE");

    CrossChainManager public crossChainManager;

    /// @notice Structure pour les positions cross-chain
    struct CrossChainPosition {
        uint64 chainId;
        uint256 shares;
        uint256 timestamp;
        bool isActive;
    }

    /// @notice Configuration par blockchain
    struct ChainVaultConfig {
        bool isActive;
        address vaultAddress;
        uint256 allocationLimit; // Pourcentage en basis points
        uint256 currentAllocation;
    }

    // Mappings de stockage
    mapping(address => CrossChainPosition[]) public userCrossChainPositions;
    mapping(uint64 => ChainVaultConfig) public chainVaultConfigs;
    mapping(uint64 => uint256) public chainTotalAssets;
    mapping(bytes32 => bool) public processedMessages;

    // Événements
    event CrossChainDeposit(
        bytes32 indexed messageId,
        uint64 indexed destinationChainId,
        address indexed user,
        uint256 assets,
        uint256 shares
    );

    event CrossChainWithdrawal(
        bytes32 indexed messageId, uint64 indexed sourceChainId, address indexed user, uint256 assets, uint256 shares
    );

    event CrossChainAllocationUpdated(uint64 indexed chainId, uint256 oldAllocation, uint256 newAllocation);

    event ChainVaultRegistered(uint64 indexed chainId, address vaultAddress, uint256 allocationLimit);

    event CrossChainManagerUpdated(address oldManager, address newManager);

    event CrossChainSettlement(
        bytes32 indexed messageId, address indexed user, uint64 chainId, uint256 assets, uint256 shares, bool isDeposit
    );

    // Variables d'état
    uint256 public constant ALLOCATION_DENOMINATOR = 10000;
    uint256 public maxCrossChainAllocation; // Max total allocation cross-chain
    uint256 public totalCrossChainAssets;
    uint64[] public supportedChains;

    /// @notice Initialise le vault cross-chain
    /// @param _asset Token sous-jacent du vault
    /// @param _crossChainManager Adresse du CrossChainManager
    /// @param _name Nom des shares du vault
    /// @param _symbol Symbole des shares du vault
    constructor(address _asset, address _crossChainManager, string memory _name, string memory _symbol)
        ERC4626(IERC20(_asset))
        ERC20(_name, _symbol)
    {
        require(_asset != address(0), "Asset cannot be zero");
        require(_crossChainManager != address(0), "Manager cannot be zero");

        crossChainManager = CrossChainManager(_crossChainManager);
        maxCrossChainAllocation = 5000; // 50% par défaut

        _setupRole(DEFAULT_ADMIN_ROLE, msg.sender);
        _setupRole(ADMIN_ROLE, msg.sender);
        _setupRole(STRATEGY_ROLE, msg.sender);
    }

    /// @notice Dépose des assets sur une blockchain distante
    /// @param chainId ID de la blockchain destination
    /// @param assets Montant d'assets à déposer
    /// @return messageId ID du message cross-chain
    function depositCrossChain(uint64 chainId, uint256 assets)
        external
        whenNotPaused
        nonReentrant
        onlyRole(INVESTOR_ROLE)
        returns (bytes32 messageId)
    {
        require(assets > 0, "Assets must be positive");
        require(chainVaultConfigs[chainId].isActive, "Chain not active");
        require(assets <= maxDeposit(msg.sender), "Exceeds deposit limit");

        // Vérifier l'allocation disponible
        ChainVaultConfig storage config = chainVaultConfigs[chainId];
        require(config.currentAllocation + assets <= config.allocationLimit, "Chain allocation exceeded");

        // Calculer les shares
        uint256 shares = previewDeposit(assets);
        require(shares > 0, "No shares minted");

        // Effectuer le dépôt local
        _deposit(msg.sender, msg.sender, assets, shares);

        // Mettre à jour les allocations
        config.currentAllocation += assets;
        totalCrossChainAssets += assets;

        // Envoyer via cross-chain
        messageId = crossChainManager.sendCrossChain(chainId, chainVaultConfigs[chainId].vaultAddress, asset(), assets);

        // Enregistrer la position
        userCrossChainPositions[msg.sender].push(
            CrossChainPosition({chainId: chainId, shares: shares, timestamp: block.timestamp, isActive: true})
        );

        emit CrossChainDeposit(messageId, chainId, msg.sender, assets, shares);
        return messageId;
    }

    /// @notice Retire des assets d'une blockchain distante
    /// @param chainId ID de la blockchain source
    /// @param shares Nombre de shares à retirer
    /// @return messageId ID du message cross-chain
    function withdrawCrossChain(uint64 chainId, uint256 shares)
        external
        whenNotPaused
        nonReentrant
        onlyRole(INVESTOR_ROLE)
        returns (bytes32 messageId)
    {
        require(shares > 0, "Shares must be positive");
        require(chainVaultConfigs[chainId].isActive, "Chain not active");

        // Vérifier que l'utilisateur a assez de shares sur cette chain
        uint256 sharesOnChain = _getUserSharesOnChain(msg.sender, chainId);
        require(shares <= sharesOnChain, "Insufficient cross-chain shares");

        // Calculer les assets correspondants
        uint256 assets = previewRedeem(shares);

        // Initier le retrait cross-chain
        messageId = crossChainManager.sendCrossChain(chainId, chainVaultConfigs[chainId].vaultAddress, asset(), assets);

        // Marquer les shares comme en cours de retrait
        _updateUserSharesOnChain(msg.sender, chainId, shares, false);

        emit CrossChainWithdrawal(messageId, chainId, msg.sender, assets, shares);
        return messageId;
    }

    /// @notice Traite un retrait cross-chain (appelé par le manager)
    /// @param sourceChainId ID de la blockchain source
    /// @param messageId ID du message
    /// @param assets Montant d'assets reçus
    /// @param user Adresse de l'utilisateur
    function processCrossChainWithdrawal(uint64 sourceChainId, bytes32 messageId, uint256 assets, address user)
        external
        whenNotPaused
        nonReentrant
    {
        require(msg.sender == address(crossChainManager), "Only manager");
        require(!processedMessages[messageId], "Message already processed");

        // Calculer les shares à mint
        uint256 shares = previewDeposit(assets);

        // Mint les shares à l'utilisateur
        _mint(user, shares);

        // Mettre à jour les allocations
        chainVaultConfigs[sourceChainId].currentAllocation -= assets;
        totalCrossChainAssets -= assets;

        processedMessages[messageId] = true;

        emit CrossChainSettlement(messageId, user, sourceChainId, assets, shares, false);
    }

    /// @notice Enregistre un vault sur une autre blockchain
    /// @param chainId ID de la blockchain
    /// @param vaultAddress Adresse du vault sur la blockchain distante
    /// @param allocationLimit Limite d'allocation en basis points
    function registerChainVault(uint64 chainId, address vaultAddress, uint256 allocationLimit)
        external
        onlyRole(ADMIN_ROLE)
    {
        require(vaultAddress != address(0), "Invalid vault address");
        require(allocationLimit <= ALLOCATION_DENOMINATOR, "Allocation too high");

        if (!chainVaultConfigs[chainId].isActive) {
            supportedChains.push(chainId);
        }

        uint256 oldAllocation = chainVaultConfigs[chainId].allocationLimit;
        chainVaultConfigs[chainId] = ChainVaultConfig({
            isActive: true,
            vaultAddress: vaultAddress,
            allocationLimit: allocationLimit,
            currentAllocation: chainVaultConfigs[chainId].currentAllocation
        });

        emit ChainVaultRegistered(chainId, vaultAddress, allocationLimit);
        emit CrossChainAllocationUpdated(chainId, oldAllocation, allocationLimit);
    }

    /// @notice Met à jour l'allocation pour une blockchain
    /// @param chainId ID de la blockchain
    /// @param newAllocation Nouvelle allocation en basis points
    function updateChainAllocation(uint64 chainId, uint256 newAllocation) external onlyRole(ADMIN_ROLE) {
        require(chainVaultConfigs[chainId].isActive, "Chain not active");
        require(newAllocation <= ALLOCATION_DENOMINATOR, "Allocation too high");
        require(chainVaultConfigs[chainId].currentAllocation <= newAllocation, "Cannot reduce below current allocation");

        uint256 oldAllocation = chainVaultConfigs[chainId].allocationLimit;
        chainVaultConfigs[chainId].allocationLimit = newAllocation;

        emit CrossChainAllocationUpdated(chainId, oldAllocation, newAllocation);
    }

    /// @notice Met à jour le CrossChainManager
    /// @param newManager Nouvelle adresse du manager
    function updateCrossChainManager(address newManager) external onlyRole(ADMIN_ROLE) {
        require(newManager != address(0), "Invalid manager");

        address oldManager = address(crossChainManager);
        crossChainManager = CrossChainManager(newManager);

        emit CrossChainManagerUpdated(oldManager, newManager);
    }

    /// @notice Définit l'allocation cross-chain maximum
    /// @param newAllocation Nouvelle allocation en basis points
    function setMaxCrossChainAllocation(uint256 newAllocation) external onlyRole(ADMIN_ROLE) {
        require(newAllocation <= ALLOCATION_DENOMINATOR, "Allocation too high");
        maxCrossChainAllocation = newAllocation;
    }

    /// @notice Récupère les positions cross-chain d'un utilisateur
    /// @param user Adresse de l'utilisateur
    /// @return positions Liste des positions cross-chain
    function getUserCrossChainPositions(address user) external view returns (CrossChainPosition[] memory positions) {
        return userCrossChainPositions[user];
    }

    /// @notice Calcule le TVL total (local + cross-chain)
    /// @return totalAssets Actifs totaux sous gestion
    function totalAssets() public view override returns (uint256) {
        return super.totalAssets() + totalCrossChainAssets;
    }

    /// @notice Vérifie l'allocation disponible pour une blockchain
    /// @param chainId ID de la blockchain
    /// @return availableAllocation Allocation disponible
    function getAvailableAllocation(uint64 chainId) external view returns (uint256) {
        ChainVaultConfig memory config = chainVaultConfigs[chainId];
        if (!config.isActive) return 0;
        return config.allocationLimit - config.currentAllocation;
    }

    /// @notice Récupère la liste des blockchains supportées
    /// @return chains Liste des IDs de blockchains supportées
    function getSupportedChains() external view returns (uint64[] memory) {
        return supportedChains;
    }

    // Fonctions internes

    /// @notice Récupère les shares d'un utilisateur sur une blockchain spécifique
    function _getUserSharesOnChain(address user, uint64 chainId) internal view returns (uint256 totalShares) {
        CrossChainPosition[] storage positions = userCrossChainPositions[user];
        for (uint256 i = 0; i < positions.length; i++) {
            if (positions[i].chainId == chainId && positions[i].isActive) {
                totalShares += positions[i].shares;
            }
        }
        return totalShares;
    }

    /// @notice Met à jour les shares d'un utilisateur sur une blockchain
    function _updateUserSharesOnChain(address user, uint64 chainId, uint256 shares, bool isAdding) internal {
        CrossChainPosition[] storage positions = userCrossChainPositions[user];

        if (isAdding) {
            positions.push(
                CrossChainPosition({chainId: chainId, shares: shares, timestamp: block.timestamp, isActive: true})
            );
        } else {
            // Pour le retrait, on réduit proportionnellement toutes les positions
            uint256 sharesToRemove = shares;
            for (uint256 i = 0; i < positions.length && sharesToRemove > 0; i++) {
                if (positions[i].chainId == chainId && positions[i].isActive) {
                    uint256 sharesInPosition = positions[i].shares;
                    if (sharesInPosition <= sharesToRemove) {
                        positions[i].isActive = false;
                        sharesToRemove -= sharesInPosition;
                    } else {
                        positions[i].shares -= sharesToRemove;
                        sharesToRemove = 0;
                    }
                }
            }
            require(sharesToRemove == 0, "Insufficient shares to remove");
        }
    }

    // Override des fonctions ERC-4626 pour inclure la logique cross-chain

    function maxDeposit(address) public view override returns (uint256) {
        uint256 localMax = super.maxDeposit(msg.sender);
        uint256 crossChainCapacity = (totalAssets() * maxCrossChainAllocation) / ALLOCATION_DENOMINATOR;
        return localMax < crossChainCapacity ? localMax : crossChainCapacity;
    }

    function pause() external onlyRole(ADMIN_ROLE) {
        _pause();
    }

    function unpause() external onlyRole(ADMIN_ROLE) {
        _unpause();
    }
}
