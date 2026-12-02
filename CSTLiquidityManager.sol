// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "@openzeppelin/contracts/access/Ownable.sol";
import "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";

/**
 * @title CSTLiquidityManager
 * @notice Manages initial and ongoing liquidity for CST/USDT pair on
 *         Uniswap V2-compatible DEX (PancakeSwap on BSC).
 *
 * Responsibilities:
 *   • Add initial liquidity when Phase 2 starts
 *   • Provide price-oracle helper (spot price from LP reserves)
 *   • Allow owner to remove LP tokens in emergency
 *   • Forward USDT raised from public sale into LP
 */
contract CSTLiquidityManager is Ownable {
    using SafeERC20 for IERC20;

    // ─── Interfaces ─────────────────────────────────────────────────────────
    IUniswapV2Router02 public immutable router;
    IERC20 public immutable cst;
    IERC20 public immutable usdt;

    address public lpPair;              // set after first addLiquidity
    uint256 public totalLPReceived;

    // ─── Events ─────────────────────────────────────────────────────────────
    event LiquidityAdded(uint256 cstAmount, uint256 usdtAmount, uint256 lpTokens);
    event LiquidityRemoved(uint256 lpTokens, uint256 cstOut, uint256 usdtOut);
    event LPPairRegistered(address pair);

    // ─── Constructor ────────────────────────────────────────────────────────
    constructor(
        address _router,
        address _cst,
        address _usdt
    ) Ownable(msg.sender) {
        router = IUniswapV2Router02(_router);
        cst    = IERC20(_cst);
        usdt   = IERC20(_usdt);
    }

    // ─── Add Liquidity ───────────────────────────────────────────────────────
    /**
     * @notice Adds CST + USDT liquidity to the DEX pool.
     * @param cstAmount   CST to deposit (must be pre-approved)
     * @param usdtAmount  USDT to deposit (must be pre-approved)
     * @param slippageBps Acceptable slippage in bps (e.g. 100 = 1%)
     */
    function addLiquidity(
        uint256 cstAmount,
        uint256 usdtAmount,
        uint256 slippageBps
    ) external onlyOwner returns (uint256 lpTokens) {
        require(cstAmount > 0 && usdtAmount > 0, "LM: zero amount");
        require(slippageBps <= 1000, "LM: slippage too high");

        cst.safeTransferFrom(msg.sender, address(this), cstAmount);
        usdt.safeTransferFrom(msg.sender, address(this), usdtAmount);

        cst.forceApprove(address(router), cstAmount);
        usdt.forceApprove(address(router), usdtAmount);

        uint256 cstMin  = cstAmount  - (cstAmount  * slippageBps / 10000);
        uint256 usdtMin = usdtAmount - (usdtAmount * slippageBps / 10000);

        (, , lpTokens) = router.addLiquidity(
            address(cst),
            address(usdt),
            cstAmount,
            usdtAmount,
            cstMin,
            usdtMin,
            address(this),    // LP tokens held here
            block.timestamp + 300
        );

        totalLPReceived += lpTokens;

        // Register pair address on first add
        if (lpPair == address(0)) {
            address factory = router.factory();
            lpPair = IUniswapV2Factory(factory).getPair(address(cst), address(usdt));
            emit LPPairRegistered(lpPair);
        }

        emit LiquidityAdded(cstAmount, usdtAmount, lpTokens);
    }

    // ─── Remove Liquidity (emergency / governance) ───────────────────────────
    function removeLiquidity(
        uint256 lpAmount,
        uint256 slippageBps
    ) external onlyOwner returns (uint256 cstOut, uint256 usdtOut) {
        require(lpPair != address(0), "LM: no pair");
        require(slippageBps <= 1000, "LM: slippage too high");

        IERC20 lpToken = IERC20(lpPair);
        lpToken.forceApprove(address(router), lpAmount);

        // Estimate minimum out based on current reserves
        (uint256 resCST, uint256 resUSDT) = _getReserves();
        uint256 totalLP = lpToken.totalSupply();
        uint256 cstMin  = (resCST  * lpAmount / totalLP) * (10000 - slippageBps) / 10000;
        uint256 usdtMin = (resUSDT * lpAmount / totalLP) * (10000 - slippageBps) / 10000;

        (cstOut, usdtOut) = router.removeLiquidity(
            address(cst),
            address(usdt),
            lpAmount,
            cstMin,
            usdtMin,
            msg.sender,
            block.timestamp + 300
        );

        emit LiquidityRemoved(lpAmount, cstOut, usdtOut);
    }

    // ─── Price Oracle (spot) ─────────────────────────────────────────────────
    /**
     * @notice Returns the current CST spot price in USDT (18 decimals).
     * @dev    Based on AMM reserves — do NOT use for on-chain price-sensitive logic
     *         without TWAP manipulation resistance.
     */
    function getSpotPrice() external view returns (uint256 priceUSDT) {
        (uint256 resCST, uint256 resUSDT) = _getReserves();
        require(resCST > 0, "LM: empty pool");
        priceUSDT = (resUSDT * 1e18) / resCST;
    }

    function _getReserves() internal view returns (uint256 resCST, uint256 resUSDT) {
        require(lpPair != address(0), "LM: no pair");
        (uint112 r0, uint112 r1,) = IUniswapV2Pair(lpPair).getReserves();
        address token0 = IUniswapV2Pair(lpPair).token0();
        if (token0 == address(cst)) {
            resCST = uint256(r0); resUSDT = uint256(r1);
        } else {
            resCST = uint256(r1); resUSDT = uint256(r0);
        }
    }

    // ─── Views ───────────────────────────────────────────────────────────────
    function lpBalance() external view returns (uint256) {
        if (lpPair == address(0)) return 0;
        return IERC20(lpPair).balanceOf(address(this));
    }

    function lpReserves() external view returns (uint256 cstReserve, uint256 usdtReserve) {
        (cstReserve, usdtReserve) = _getReserves();
    }

    // ─── Rescue ──────────────────────────────────────────────────────────────
    function rescueToken(address token, uint256 amount) external onlyOwner {
        require(token != lpPair, "LM: cannot rescue LP");
        IERC20(token).safeTransfer(msg.sender, amount);
    }
}

// ─── Uniswap V2 Interfaces ───────────────────────────────────────────────────
interface IUniswapV2Router02 {
    function factory() external pure returns (address);
    function addLiquidity(
        address tokenA, address tokenB,
        uint256 amountADesired, uint256 amountBDesired,
        uint256 amountAMin, uint256 amountBMin,
        address to, uint256 deadline
    ) external returns (uint256 amountA, uint256 amountB, uint256 liquidity);
    function removeLiquidity(
        address tokenA, address tokenB,
        uint256 liquidity,
        uint256 amountAMin, uint256 amountBMin,
        address to, uint256 deadline
    ) external returns (uint256 amountA, uint256 amountB);
}

interface IUniswapV2Factory {
    function getPair(address tokenA, address tokenB) external view returns (address pair);
}

interface IUniswapV2Pair {
    function getReserves() external view returns (uint112 reserve0, uint112 reserve1, uint32 blockTimestampLast);
    function token0() external view returns (address);
    function totalSupply() external view returns (uint256);
}
