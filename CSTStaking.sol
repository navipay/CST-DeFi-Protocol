// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "@openzeppelin/contracts/access/Ownable.sol";
import "@openzeppelin/contracts/utils/ReentrancyGuard.sol";
import "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";

/**
 * @title CSTStaking
 * @notice Users stake USDT to earn CST rewards released block-by-block.
 *
 * Reward model (per-block accumulator):
 *   accRewardPerShare increases each block proportionally to rewardPerBlock.
 *   Each user's pending = stakedAmount * accRewardPerShare - rewardDebt.
 *
 * The contract holds no CST; it requests minting from CSTToken (minter role)
 * OR pulls from the mining-pool wallet if direct minting is not used.
 */
contract CSTStaking is Ownable, ReentrancyGuard {
    using SafeERC20 for IERC20;

    // ─── Types ──────────────────────────────────────────────────────────────
    struct UserInfo {
        uint256 amount;        // USDT staked
        uint256 rewardDebt;    // already-accounted reward
        uint256 pendingReward; // unclaimed CST
        uint256 lastStakeTime;
    }

    // ─── Storage ────────────────────────────────────────────────────────────
    IERC20  public immutable usdt;
    ICSTMintable public immutable cst;

    uint256 public rewardPerBlock;          // CST (18 dec) emitted per block
    uint256 public accRewardPerShare;       // * 1e12 precision
    uint256 public lastRewardBlock;
    uint256 public totalStaked;

    uint256 public minStake   = 10 * 1e18;  // 10 USDT minimum
    uint256 public lockPeriod = 7 days;     // unstake lock

    // emergency flag
    bool public emergencyPaused;

    mapping(address => UserInfo) public userInfo;

    // ─── Events ─────────────────────────────────────────────────────────────
    event Staked(address indexed user, uint256 amount);
    event Unstaked(address indexed user, uint256 amount);
    event RewardClaimed(address indexed user, uint256 reward);
    event RewardPerBlockUpdated(uint256 newRate);
    event EmergencyPaused(bool status);
    event EmergencyWithdraw(address indexed user, uint256 amount);

    // ─── Constructor ────────────────────────────────────────────────────────
    constructor(
        address _usdt,
        address _cst,
        uint256 _rewardPerBlock,
        uint256 _startBlock
    ) Ownable(msg.sender) {
        usdt            = IERC20(_usdt);
        cst             = ICSTMintable(_cst);
        rewardPerBlock  = _rewardPerBlock;
        lastRewardBlock = _startBlock > block.number ? _startBlock : block.number;
    }

    // ─── Modifiers ──────────────────────────────────────────────────────────
    modifier notPaused() {
        require(!emergencyPaused, "Staking: paused");
        _;
    }

    // ─── Core: Pool Update ──────────────────────────────────────────────────
    function _updatePool() internal {
        if (block.number <= lastRewardBlock) return;
        if (totalStaked == 0) {
            lastRewardBlock = block.number;
            return;
        }
        uint256 blocks  = block.number - lastRewardBlock;
        uint256 reward  = blocks * rewardPerBlock;
        accRewardPerShare += (reward * 1e12) / totalStaked;
        lastRewardBlock = block.number;
    }

    function _pendingReward(address _user) internal view returns (uint256) {
        UserInfo storage u = userInfo[_user];
        uint256 acc = accRewardPerShare;
        if (block.number > lastRewardBlock && totalStaked > 0) {
            uint256 blocks = block.number - lastRewardBlock;
            acc += (blocks * rewardPerBlock * 1e12) / totalStaked;
        }
        return u.pendingReward + (u.amount * acc / 1e12) - u.rewardDebt;
    }

    // ─── User Actions ───────────────────────────────────────────────────────
    function stake(uint256 amount) external nonReentrant notPaused {
        require(amount >= minStake, "Staking: below minimum");
        _updatePool();

        UserInfo storage u = userInfo[msg.sender];

        // Harvest pending before updating balance
        if (u.amount > 0) {
            uint256 pending = (u.amount * accRewardPerShare / 1e12) - u.rewardDebt;
            u.pendingReward += pending;
        }

        usdt.safeTransferFrom(msg.sender, address(this), amount);
        u.amount        += amount;
        u.lastStakeTime  = block.timestamp;
        totalStaked     += amount;
        u.rewardDebt     = u.amount * accRewardPerShare / 1e12;

        emit Staked(msg.sender, amount);
    }

    function unstake(uint256 amount) external nonReentrant notPaused {
        UserInfo storage u = userInfo[msg.sender];
        require(u.amount >= amount, "Staking: insufficient balance");
        require(block.timestamp >= u.lastStakeTime + lockPeriod, "Staking: locked");

        _updatePool();

        uint256 pending = (u.amount * accRewardPerShare / 1e12) - u.rewardDebt;
        u.pendingReward += pending;

        u.amount    -= amount;
        totalStaked -= amount;
        u.rewardDebt = u.amount * accRewardPerShare / 1e12;

        usdt.safeTransfer(msg.sender, amount);
        emit Unstaked(msg.sender, amount);
    }

    function claimReward() external nonReentrant notPaused {
        _updatePool();
        UserInfo storage u = userInfo[msg.sender];

        uint256 pending = (u.amount * accRewardPerShare / 1e12) - u.rewardDebt + u.pendingReward;
        require(pending > 0, "Staking: nothing to claim");

        u.pendingReward = 0;
        u.rewardDebt    = u.amount * accRewardPerShare / 1e12;

        cst.mint(msg.sender, pending);
        emit RewardClaimed(msg.sender, pending);
    }

    // ─── Emergency Withdraw (no reward) ─────────────────────────────────────
    function emergencyWithdraw() external nonReentrant {
        require(emergencyPaused, "Staking: not emergency");
        UserInfo storage u = userInfo[msg.sender];
        uint256 amount = u.amount;
        require(amount > 0, "Staking: nothing staked");

        totalStaked    -= amount;
        u.amount        = 0;
        u.rewardDebt    = 0;
        u.pendingReward = 0;

        usdt.safeTransfer(msg.sender, amount);
        emit EmergencyWithdraw(msg.sender, amount);
    }

    // ─── Views ──────────────────────────────────────────────────────────────
    function pendingReward(address user) external view returns (uint256) {
        return _pendingReward(user);
    }

    function getUserInfo(address user) external view returns (
        uint256 amount,
        uint256 pending,
        uint256 unlockTime
    ) {
        UserInfo storage u = userInfo[user];
        amount      = u.amount;
        pending     = _pendingReward(user);
        unlockTime  = u.lastStakeTime + lockPeriod;
    }

    // ─── Admin ──────────────────────────────────────────────────────────────
    function setRewardPerBlock(uint256 rate) external onlyOwner {
        _updatePool();
        rewardPerBlock = rate;
        emit RewardPerBlockUpdated(rate);
    }

    function setMinStake(uint256 amount) external onlyOwner {
        minStake = amount;
    }

    function setLockPeriod(uint256 period) external onlyOwner {
        require(period <= 90 days, "Staking: too long");
        lockPeriod = period;
    }

    function setEmergencyPaused(bool status) external onlyOwner {
        emergencyPaused = status;
        emit EmergencyPaused(status);
    }

    /// @notice Recover accidentally sent tokens (not USDT)
    function recoverToken(address token, uint256 amount) external onlyOwner {
        require(token != address(usdt), "Staking: cannot recover USDT");
        IERC20(token).safeTransfer(msg.sender, amount);
    }
}

interface ICSTMintable {
    function mint(address to, uint256 amount) external;
}
