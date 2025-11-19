// SPDX-License-Identifier: BUSL-1.1
pragma solidity ^0.8.18;

import "@openzeppelin/contracts/access/AccessControl.sol";
import "@openzeppelin/contracts/security/Pausable.sol";
import "@openzeppelin/contracts/security/ReentrancyGuard.sol";
import "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import "@openzeppelin/contracts/utils/math/SafeMath.sol";
import "@openzeppelin/contracts/utils/math/Math.sol";

/// @title CrossChainManager - Gestionnaire sécurisé pour les opérations cross-chain
/// @author Mat
/// @notice Ce contrat gère les communications et transferts cross-chain entre différentes blockchains
/// @dev Utilise LayerZero/CCIP pour le bridging, avec système de sécurité multi-niveaux
contract CrossChainManager is AccessControl, Pausable, ReentrancyGuard {
    using SafeERC20 for IERC20;

    bytes32 public constant ADMIN_ROLE = keccak256("ADMIN_ROLE");
    bytes32 public constant VAULT_ROLE = keccak256("VAULT_ROLE");
    bytes32 public constant RELAYER_ROLE = keccak256("RELAYER_ROLE");

    /// @notice Structure pour les messages cross-chain
    struct CrossChainMessage {
        uint64 destinationChainId;
        address destinationVault;
        address token;
        uint256 amount;
        address user;
        bytes32 messageId;
        uint256 timestamp;
        MessageStatus status;
    }

    /// @notice Statuts possibles d'un message cross-chain
    enum MessageStatus {
        PENDING,
        SUCCESS,
        FAILED,
        RETRY
    }

    /// @notice Configuration par chainId
    struct ChainConfig {
        bool isSupported;
        address bridgeEndpoint;
        uint256 maxTransferLimit;
        uint256 minTransferLimit;
        uint256 feePercentage; // en basis points (100 = 1%)
    }

    /// @notice Frais de bridge accumulés par token
    struct BridgeFees {
        uint256 totalFees;
        uint256 lastCollection;
    }

    // Mappings de stockage
    mapping(uint64 => ChainConfig) public chainConfigs;
    mapping(bytes32 => CrossChainMessage) public messages;
    mapping(address => mapping(uint64 => uint256)) public chainLimits; // token => chainId => limit
    mapping(address => BridgeFees) public bridgeFees;
    mapping(address => bool) public supportedTokens;

    // Événements
    event MessageSent(
        bytes32 indexed messageId,
        uint64 indexed destinationChainId,
        address indexed user,
        address token,
        uint256 amount,
        address destinationVault
    );

    event MessageReceived(
        bytes32 indexed messageId,
        uint64 indexed sourceChainId,
        address indexed user,
        address token,
        uint256 amount,
        address sourceVault
    );

    event MessageStatusUpdated(bytes32 indexed messageId, MessageStatus oldStatus, MessageStatus newStatus);

    event ChainConfigUpdated(uint64 indexed chainId, bool isSupported, uint256 maxTransferLimit, uint256 feePercentage);

    event BridgeFeesCollected(address indexed token, uint256 amount, address collector);

    event EmergencyStopActivated(address indexed admin, string reason);
    event EmergencyStopDeactivated(address indexed admin);

    // Variables d'état
    uint256 public constant FEE_DENOMINATOR = 10000;
    uint256 public totalMessages;
    bool public emergencyStop;

    /// @notice Initialise le manager cross-chain
    /// @dev Définit le déployeur comme admin
    constructor() {
        _setupRole(DEFAULT_ADMIN_ROLE, msg.sender);
        _setupRole(ADMIN_ROLE, msg.sender);
    }

    /// @notice Envoie des fonds vers une autre blockchain
    /// @param destinationChainId ID de la blockchain destination
    /// @param destinationVault Adresse du vault sur la blockchain destination
    /// @param token Adresse du token à transférer
    /// @param amount Montant à transférer
    /// @return messageId ID du message cross-chain
    function sendCrossChain(uint64 destinationChainId, address destinationVault, address token, uint256 amount)
        external
        whenNotPaused
        nonReentrant
        onlyRole(VAULT_ROLE)
        returns (bytes32 messageId)
    {
        require(!emergencyStop, "Emergency stop active");
        require(amount > 0, "Amount must be positive");
        require(supportedTokens[token], "Token not supported");

        ChainConfig memory config = chainConfigs[destinationChainId];
        require(config.isSupported, "Chain not supported");
        require(amount >= config.minTransferLimit, "Amount below minimum");
        require(amount <= config.maxTransferLimit, "Amount exceeds maximum");

        // Vérifier la limite de chain
        require(amount <= chainLimits[token][destinationChainId], "Chain limit exceeded");

        // Calculer les frais
        uint256 fee = (amount * config.feePercentage) / FEE_DENOMINATOR;
        uint256 amountAfterFee = amount - fee;

        // Mettre à jour les frais accumulés
        bridgeFees[token].totalFees += fee;

        // Créer le message
        messageId = keccak256(
            abi.encodePacked(
                block.chainid,
                destinationChainId,
                destinationVault,
                token,
                amountAfterFee,
                msg.sender,
                block.timestamp,
                totalMessages
            )
        );

        messages[messageId] = CrossChainMessage({
            destinationChainId: destinationChainId,
            destinationVault: destinationVault,
            token: token,
            amount: amountAfterFee,
            user: msg.sender,
            messageId: messageId,
            timestamp: block.timestamp,
            status: MessageStatus.PENDING
        });

        totalMessages++;

        // Ici, l'intégration avec LayerZero/CCIP serait implémentée
        // _sendViaLayerZero(destinationChainId, destinationVault, messageId);

        emit MessageSent(messageId, destinationChainId, msg.sender, token, amountAfterFee, destinationVault);

        return messageId;
    }

    /// @notice Reçoit un message cross-chain (appelé par le relayer)
    /// @param sourceChainId ID de la blockchain source
    /// @param sourceVault Adresse du vault source
    /// @param messageId ID du message
    /// @param token Adresse du token
    /// @param amount Montant à recevoir
    /// @param user Adresse de l'utilisateur destinataire
    function receiveCrossChain(
        uint64 sourceChainId,
        address sourceVault,
        bytes32 messageId,
        address token,
        uint256 amount,
        address user
    ) external whenNotPaused nonReentrant onlyRole(RELAYER_ROLE) {
        require(!emergencyStop, "Emergency stop active");
        require(messages[messageId].messageId == bytes32(0), "Message already processed");
        require(supportedTokens[token], "Token not supported");

        // Vérifier la validité de la source
        ChainConfig memory config = chainConfigs[sourceChainId];
        require(config.isSupported, "Source chain not supported");

        // Enregistrer le message reçu
        messages[messageId] = CrossChainMessage({
            destinationChainId: uint64(block.chainid),
            destinationVault: user,
            token: token,
            amount: amount,
            user: user,
            messageId: messageId,
            timestamp: block.timestamp,
            status: MessageStatus.SUCCESS
        });

        // Ici, le transfert des tokens serait effectué
        // _transferToVault(user, token, amount);

        emit MessageReceived(messageId, sourceChainId, user, token, amount, sourceVault);
    }

    /// @notice Met à jour le statut d'un message
    /// @param messageId ID du message
    /// @param newStatus Nouveau statut
    function updateMessageStatus(bytes32 messageId, MessageStatus newStatus) external onlyRole(RELAYER_ROLE) {
        require(messages[messageId].messageId != bytes32(0), "Message not found");

        MessageStatus oldStatus = messages[messageId].status;
        messages[messageId].status = newStatus;

        emit MessageStatusUpdated(messageId, oldStatus, newStatus);
    }

    /// @notice Configure une blockchain supportée
    /// @param chainId ID de la blockchain
    /// @param bridgeEndpoint Adresse du endpoint de bridge
    /// @param maxTransferLimit Limite maximum de transfert
    /// @param minTransferLimit Limite minimum de transfert
    /// @param feePercentage Pourcentage de frais en basis points
    function setChainConfig(
        uint64 chainId,
        address bridgeEndpoint,
        uint256 maxTransferLimit,
        uint256 minTransferLimit,
        uint256 feePercentage
    ) external onlyRole(ADMIN_ROLE) {
        require(maxTransferLimit > minTransferLimit, "Invalid limits");
        require(feePercentage <= 500, "Fee too high"); // Max 5%

        chainConfigs[chainId] = ChainConfig({
            isSupported: true,
            bridgeEndpoint: bridgeEndpoint,
            maxTransferLimit: maxTransferLimit,
            minTransferLimit: minTransferLimit,
            feePercentage: feePercentage
        });

        emit ChainConfigUpdated(chainId, true, maxTransferLimit, feePercentage);
    }

    /// @notice Désactive une blockchain
    /// @param chainId ID de la blockchain à désactiver
    function disableChain(uint64 chainId) external onlyRole(ADMIN_ROLE) {
        require(chainConfigs[chainId].isSupported, "Chain already disabled");
        chainConfigs[chainId].isSupported = false;

        emit ChainConfigUpdated(chainId, false, 0, 0);
    }

    /// @notice Définit la limite pour un token sur une chain spécifique
    /// @param token Adresse du token
    /// @param chainId ID de la blockchain
    /// @param limit Nouvelle limite
    function setChainLimit(address token, uint64 chainId, uint256 limit) external onlyRole(ADMIN_ROLE) {
        require(supportedTokens[token], "Token not supported");
        require(chainConfigs[chainId].isSupported, "Chain not supported");

        chainLimits[token][chainId] = limit;
    }

    /// @notice Ajoute un token supporté
    /// @param token Adresse du token
    function addSupportedToken(address token) external onlyRole(ADMIN_ROLE) {
        require(token != address(0), "Invalid token");
        supportedTokens[token] = true;
    }

    /// @notice Retire un token supporté
    /// @param token Adresse du token
    function removeSupportedToken(address token) external onlyRole(ADMIN_ROLE) {
        supportedTokens[token] = false;
    }

    /// @notice Collecte les frais de bridge accumulés
    /// @param token Adresse du token
    function collectBridgeFees(address token) external onlyRole(ADMIN_ROLE) {
        uint256 fees = bridgeFees[token].totalFees;
        require(fees > 0, "No fees to collect");

        bridgeFees[token].totalFees = 0;
        bridgeFees[token].lastCollection = block.timestamp;

        IERC20(token).safeTransfer(msg.sender, fees);

        emit BridgeFeesCollected(token, fees, msg.sender);
    }

    /// @notice Active l'arrêt d'urgence
    /// @param reason Raison de l'activation
    function activateEmergencyStop(string calldata reason) external onlyRole(ADMIN_ROLE) {
        emergencyStop = true;
        _pause();

        emit EmergencyStopActivated(msg.sender, reason);
    }

    /// @notice Désactive l'arrêt d'urgence
    function deactivateEmergencyStop() external onlyRole(ADMIN_ROLE) {
        emergencyStop = false;
        _unpause();

        emit EmergencyStopDeactivated(msg.sender);
    }

    /// @notice Récupère la configuration d'une blockchain
    /// @param chainId ID de la blockchain
    /// @return config Configuration de la blockchain
    function getChainConfig(uint64 chainId) external view returns (ChainConfig memory config) {
        return chainConfigs[chainId];
    }

    /// @notice Récupère les informations d'un message
    /// @param messageId ID du message
    /// @return message Informations du message
    function getMessage(bytes32 messageId) external view returns (CrossChainMessage memory message) {
        return messages[messageId];
    }

    /// @notice Vérifie si une blockchain est supportée
    /// @param chainId ID de la blockchain
    /// @return bool True si supportée
    function isChainSupported(uint64 chainId) external view returns (bool) {
        return chainConfigs[chainId].isSupported;
    }

    /// @notice Calcule les frais pour un transfert cross-chain
    /// @param chainId ID de la blockchain destination
    /// @param amount Montant à transférer
    /// @return fees Frais calculés
    function calculateFees(uint64 chainId, uint256 amount) external view returns (uint256 fees) {
        require(chainConfigs[chainId].isSupported, "Chain not supported");
        return (amount * chainConfigs[chainId].feePercentage) / FEE_DENOMINATOR;
    }
}
