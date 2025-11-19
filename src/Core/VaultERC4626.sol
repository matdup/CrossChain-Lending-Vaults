// SPDX-License-Identifier: BUSL-1.1
pragma solidity ^0.8.18;

import "@openzeppelin/contracts/token/ERC20/extensions/ERC4626.sol";
import "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import "@openzeppelin/contracts/access/AccessControl.sol";
import "@openzeppelin/contracts/security/Pausable.sol";
import "@openzeppelin/contracts/security/ReentrancyGuard.sol";

/// @title SecureVaultERC4626 - A secure, role-based ERC-4626 vault with deposit limits and emergency withdrawal
/// @author Mat
/// @notice This contract allows investors to deposit and withdraw ERC-20 tokens using ERC-4626 standard with admin control
/// @dev Uses OpenZeppelin's ERC4626, AccessControl, Pausable, and ReentrancyGuard for robust permissions and security
contract VaultERC4626 is ERC4626, AccessControl, Pausable, ReentrancyGuard {
    using SafeERC20 for IERC20;

    bytes32 public constant ADMIN_ROLE = keccak256("ADMIN_ROLE");
    bytes32 public constant INVESTOR_ROLE = keccak256("INVESTOR_ROLE");
    bytes32 public constant AUDITOR_ROLE = keccak256("AUDITOR_ROLE");
    bytes32 public constant STRATEGY_ROLE = keccak256("STRATEGY_ROLE");

    uint256 public depositLimitPerAddress;

    /// @notice Event for when an emergency withdrawal is made
    /// @param user The address of the user making the emergency withdrawal
    /// @param shares The amount of shares withdrawn in an emergency
    /// @param totalAssets The total assets after the emergency withdrawal is made
    event EmergencyWithdrawal(address indexed user, uint256 shares, uint256 totalAssets);

    /// @notice Event for when the deposit limit is updated
    /// @param newLimit The new deposit limit
    event DepositLimitUpdated(uint256 newLimit);

    /// @notice Initializes the vault with the token address and deposit limit
    /// @param _asset The address of the ERC-20 token to be accepted as asset
    /// @param _depositLimit The maximum deposit per address in asset units
    /// @param _name The name for the vault share token
    /// @param _symbol The symbol for the vault share token
    constructor(address _asset, uint256 _depositLimit, string memory _name, string memory _symbol)
        ERC4626(IERC20(_asset))
        ERC20(_name, _symbol)
    {
        require(_asset != address(0), "Token address cannot be zero");
        depositLimitPerAddress = _depositLimit;

        _setupRole(DEFAULT_ADMIN_ROLE, msg.sender);
        _setupRole(ADMIN_ROLE, msg.sender);
        _setupRole(STRATEGY_ROLE, msg.sender);
    }

    /// @notice Deposit assets into the vault and mint shares to receiver
    /// @param assets The amount of assets to deposit
    /// @param receiver The address to receive the vault shares
    /// @return shares The amount of shares minted
    function deposit(uint256 assets, address receiver)
        public
        override
        whenNotPaused
        nonReentrant
        onlyRole(INVESTOR_ROLE)
        returns (uint256 shares)
    {
        require(assets > 0, "Amount must be greater than 0");
        require(assets <= maxDeposit(receiver), "Deposit limit exceeded");

        shares = super.deposit(assets, receiver);
        return shares;
    }

    /// @notice Mint shares from the vault and transfer assets from caller
    /// @param shares The amount of shares to mint
    /// @param receiver The address to receive the vault shares
    /// @return assets The amount of assets deposited
    function mint(uint256 shares, address receiver)
        public
        override
        whenNotPaused
        nonReentrant
        onlyRole(INVESTOR_ROLE)
        returns (uint256 assets)
    {
        require(shares > 0, "Shares must be greater than 0");
        require(shares <= maxMint(receiver), "Mint limit exceeded");

        assets = super.mint(shares, receiver);
        return assets;
    }

    /// @notice Withdraw assets from the vault by burning shares from owner
    /// @param assets The amount of assets to withdraw
    /// @param receiver The address to receive the assets
    /// @param owner The address owning the shares
    /// @return shares The amount of shares burned
    function withdraw(uint256 assets, address receiver, address owner)
        public
        override
        whenNotPaused
        nonReentrant
        onlyRole(INVESTOR_ROLE)
        returns (uint256 shares)
    {
        require(assets > 0, "Amount must be greater than 0");
        shares = super.withdraw(assets, receiver, owner);
        return shares;
    }

    /// @notice Redeem shares for assets from the vault
    /// @param shares The amount of shares to redeem
    /// @param receiver The address to receive the assets
    /// @param owner The address owning the shares
    /// @return assets The amount of assets withdrawn
    function redeem(uint256 shares, address receiver, address owner)
        public
        override
        whenNotPaused
        nonReentrant
        onlyRole(INVESTOR_ROLE)
        returns (uint256 assets)
    {
        require(shares > 0, "Shares must be greater than 0");
        assets = super.redeem(shares, receiver, owner);
        return assets;
    }

    /// @notice Maximum amount of assets that can be deposited by an address
    /// @param receiver The address that would receive the shares
    /// @return The maximum deposit amount
    function maxDeposit(address receiver) public view override returns (uint256) {
        if (!hasRole(INVESTOR_ROLE, receiver)) return 0;
        uint256 currentBalance = balanceOf(receiver);
        uint256 currentAssets = convertToAssets(currentBalance);
        if (currentAssets >= depositLimitPerAddress) return 0;
        return depositLimitPerAddress - currentAssets;
    }

    /// @notice Maximum amount of shares that can be minted by an address
    /// @param receiver The address that would receive the shares
    /// @return The maximum mint amount
    function maxMint(address receiver) public view override returns (uint256) {
        return convertToShares(maxDeposit(receiver));
    }

    /// @notice Emergency withdraw only works when paused and investor has shares
    /// @dev Burns all shares and transfers equivalent assets to the investor
    function emergencyWithdraw() external whenPaused nonReentrant onlyRole(INVESTOR_ROLE) {
        uint256 shares = balanceOf(msg.sender);
        require(shares > 0, "No shares to withdraw");

        uint256 assets = convertToAssets(shares);
        _burn(msg.sender, shares);
        IERC20(asset()).safeTransfer(msg.sender, assets);

        emit EmergencyWithdrawal(msg.sender, shares, totalAssets());
    }

    /// @notice Pauses deposit, withdrawal, mint and redeem operations
    function pause() external onlyRole(ADMIN_ROLE) {
        _pause();
    }

    /// @notice Unpauses deposit, withdrawal, mint and redeem operations
    function unpause() external onlyRole(ADMIN_ROLE) {
        _unpause();
    }

    /// @notice Updates the deposit limit per user
    /// @param newLimit New deposit limit in asset units
    function setDepositLimit(uint256 newLimit) external onlyRole(ADMIN_ROLE) {
        depositLimitPerAddress = newLimit;
        emit DepositLimitUpdated(newLimit);
    }

    /// @notice Allows strategy contracts to invest vault assets
    /// @param amount The amount of assets to transfer to strategy
    function strategyInvest(uint256 amount) external onlyRole(STRATEGY_ROLE) {
        require(amount <= totalAssets(), "Insufficient vault assets");
        IERC20(asset()).safeTransfer(msg.sender, amount);
    }

    /// @notice Allows strategy contracts to return assets to vault
    /// @param amount The amount of assets to transfer back to vault
    function strategyWithdraw(uint256 amount) external onlyRole(STRATEGY_ROLE) {
        IERC20(asset()).safeTransferFrom(msg.sender, address(this), amount);
    }

    /// @notice Grants a role to an account (admin only)
    /// @param role The role to grant (INVESTOR_ROLE, AUDITOR_ROLE, etc.)
    /// @param account The address to assign the role to
    function grantVaultRole(bytes32 role, address account) external onlyRole(ADMIN_ROLE) {
        _grantRole(role, account);
    }

    /// @notice Revokes a role from an account (admin only)
    /// @param role The role to revoke
    /// @param account The address to remove the role from
    function revokeVaultRole(bytes32 role, address account) external onlyRole(ADMIN_ROLE) {
        _revokeRole(role, account);
    }

    /// @notice Allows auditors to view the balance of an address
    /// @param account The address to check the balance of
    /// @return The balance of the specified address
    function viewBalance(address account) external view onlyRole(AUDITOR_ROLE) returns (uint256) {
        return balanceOf(account);
    }

    /// @notice Returns the balance of the caller (investor-only)
    /// @return The caller's current vault share balance
    function getMyBalance() external view onlyRole(INVESTOR_ROLE) returns (uint256) {
        return balanceOf(msg.sender);
    }

    /// @notice Allows admin to recover any ERC-20 tokens mistakenly sent to the vault (excluding the vault asset)
    /// @param tokenAddress The address of the token to be recovered
    /// @param amount The amount of tokens to recover
    function recoverERC20(address tokenAddress, uint256 amount) external onlyRole(ADMIN_ROLE) {
        require(tokenAddress != address(asset()), "Cannot recover vault asset");
        IERC20(tokenAddress).safeTransfer(msg.sender, amount);
    }
}
