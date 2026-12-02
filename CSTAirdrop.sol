// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "@openzeppelin/contracts/access/Ownable.sol";
import "@openzeppelin/contracts/utils/ReentrancyGuard.sol";
import "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import "@openzeppelin/contracts/utils/cryptography/MerkleProof.sol";

/**
 * @title CSTAirdrop
 * @notice Merkle-proof based airdrop for fair & gas-efficient distribution.
 *
 * Workflow:
 *   1. Owner sets a Merkle root (snapshot of eligible addresses + amounts).
 *   2. Eligible users call claim() with their proof.
 *   3. Unclaimed tokens can be swept back by owner after deadline.
 *
 * Two modes:
 *   • merkle  – whitelist claim (fair launch / node rewards)
 *   • batch   – owner pushes tokens to an array of addresses (admin airdrop)
 */
contract CSTAirdrop is Ownable, ReentrancyGuard {
    using SafeERC20 for IERC20;

    // ─── Storage ────────────────────────────────────────────────────────────
    IERC20  public immutable cst;
    bytes32 public merkleRoot;
    uint256 public claimDeadline;          // UNIX timestamp; 0 = no deadline
    bool    public claimOpen;

    mapping(address => bool)    public hasClaimed;
    mapping(address => uint256) public nodeRewards; // manual node allocations

    // ─── Events ─────────────────────────────────────────────────────────────
    event MerkleRootSet(bytes32 root, uint256 deadline);
    event Claimed(address indexed user, uint256 amount);
    event BatchAirdropped(uint256 count, uint256 totalAmount);
    event NodeRewardSet(address indexed node, uint256 amount);
    event NodeRewardClaimed(address indexed node, uint256 amount);
    event Swept(address indexed to, uint256 amount);
    event ClaimToggled(bool open);

    // ─── Constructor ────────────────────────────────────────────────────────
    constructor(address _cst) Ownable(msg.sender) {
        cst = IERC20(_cst);
    }

    // ─── Merkle Claim ────────────────────────────────────────────────────────
    /**
     * @notice Claim airdrop tokens using a Merkle proof.
     * @param amount  Allocated amount (must match the snapshot leaf)
     * @param proof   Merkle proof array
     */
    function claim(uint256 amount, bytes32[] calldata proof) external nonReentrant {
        require(claimOpen, "Airdrop: not open");
        require(!hasClaimed[msg.sender], "Airdrop: already claimed");
        if (claimDeadline != 0) require(block.timestamp <= claimDeadline, "Airdrop: deadline passed");

        bytes32 leaf = keccak256(abi.encodePacked(msg.sender, amount));
        require(MerkleProof.verify(proof, merkleRoot, leaf), "Airdrop: invalid proof");

        hasClaimed[msg.sender] = true;
        cst.safeTransfer(msg.sender, amount);
        emit Claimed(msg.sender, amount);
    }

    // ─── Node Reward Claim ───────────────────────────────────────────────────
    function claimNodeReward() external nonReentrant {
        uint256 reward = nodeRewards[msg.sender];
        require(reward > 0, "Airdrop: no node reward");
        nodeRewards[msg.sender] = 0;
        cst.safeTransfer(msg.sender, reward);
        emit NodeRewardClaimed(msg.sender, reward);
    }

    // ─── Admin ──────────────────────────────────────────────────────────────
    function setMerkleRoot(bytes32 root, uint256 deadline) external onlyOwner {
        merkleRoot    = root;
        claimDeadline = deadline;
        emit MerkleRootSet(root, deadline);
    }

    function toggleClaim(bool open) external onlyOwner {
        claimOpen = open;
        emit ClaimToggled(open);
    }

    /**
     * @notice Batch push airdrop to an array of recipients (admin-driven).
     * @dev    Use off-chain for large lists; on-chain loop is gas-limited.
     */
    function batchAirdrop(
        address[] calldata recipients,
        uint256[] calldata amounts
    ) external onlyOwner {
        require(recipients.length == amounts.length, "Airdrop: length mismatch");
        require(recipients.length <= 200, "Airdrop: batch too large");

        uint256 total;
        for (uint256 i = 0; i < recipients.length; i++) {
            require(recipients[i] != address(0), "Airdrop: zero addr");
            cst.safeTransfer(recipients[i], amounts[i]);
            total += amounts[i];
        }
        emit BatchAirdropped(recipients.length, total);
    }

    function setNodeRewards(
        address[] calldata nodes,
        uint256[] calldata amounts
    ) external onlyOwner {
        require(nodes.length == amounts.length, "Airdrop: length mismatch");
        for (uint256 i = 0; i < nodes.length; i++) {
            nodeRewards[nodes[i]] = amounts[i];
            emit NodeRewardSet(nodes[i], amounts[i]);
        }
    }

    /// @notice Sweep remaining CST back to owner after deadline
    function sweep() external onlyOwner {
        if (claimDeadline != 0) require(block.timestamp > claimDeadline, "Airdrop: deadline active");
        uint256 balance = cst.balanceOf(address(this));
        require(balance > 0, "Airdrop: nothing to sweep");
        cst.safeTransfer(msg.sender, balance);
        emit Swept(msg.sender, balance);
    }

    // ─── View ────────────────────────────────────────────────────────────────
    function remainingBalance() external view returns (uint256) {
        return cst.balanceOf(address(this));
    }
}
