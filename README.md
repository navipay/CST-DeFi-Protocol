# CST DeFi Protocol — Smart Contract Suite

A modular, phase-controlled DeFi tokenomics and liquidity ecosystem built with **Solidity `^0.8.20`** and **OpenZeppelin Contracts**. Designed for EVM-compatible networks (e.g., BNB Smart Chain / PancakeSwap V2), the protocol integrates dynamic price-drop sell taxes, block-based USDT staking, Merkle-proof airdrops, and automated liquidity management.

---

## Architecture & Contracts

| Contract | Description | Key Mechanisms |
| :--- | :--- | :--- |
| **`CSTToken.sol`** | Core ERC-20 asset (`CST`, 100M max supply) | Initial allocations (10M Company, 5M Team, 5M Airdrop), role-based `mint()` for mining rewards, and `_update` transfer hook for tax enforcement. |
| **`PhaseController.sol`** | Lifecycle state machine (`Phase 1` → `Phase 2` → `Phase 3`) | Controls trading activation and calculates dynamic tiered sell taxes based on price drop below `launchPrice`. |
| **`TradeRestriction.sol`** | Transfer validation & anti-dump guard | Blocks DEX trading in Phase 1; enforces `maxSellAmount` (50,000 CST) and dynamic sell taxes during Phase 2; removes restrictions in Phase 3. |
| **`CSTStaking.sol`** | Single-sided USDT staking pool | MasterChef-style `accRewardPerShare` per-block accumulator distributing `CST` rewards with a configurable 7-day unstake lock period. |
| **`CSTAirdrop.sol`** | Multi-mode token distribution | Gas-efficient `MerkleProof` whitelist claims, manual node reward allocations, admin batch airdrops, and post-deadline token sweeping. |
| **`CSTLiquidityManager.sol`** | DEX liquidity & spot price helper | Manages `CST/USDT` liquidity provisioning/removal on Uniswap V2 / PancakeSwap routers and exposes pool reserve spot pricing. |

---

## Tokenomics & Supply Distribution

* **Maximum Total Supply:** `100,000,000 CST` (18 decimals)
  * **Staking & Mining Emissions (`80%` / 80M CST):** Minted dynamically via `CSTStaking` (`isMinter` role) up to the hard cap.
  * **Company Reserve (`10%` / 10M CST):** Minted at deployment.
  * **Team Allocation (`5%` / 5M CST):** Minted at deployment.
  * **Airdrop & Node Rewards (`5%` / 5M CST):** Minted at deployment for `CSTAirdrop`.

---

## Phase Transition & Dynamic Tax Model

1. **Phase 1 (Pre-Launch / Accumulation):** DEX buys and sells are locked (`TR: trading locked in Phase 1`). Whitelisted system contracts (Staking, Airdrop) operate normally.
2. **Phase 2 (Price Discovery & Anti-Dump Protection):**
   * Liquidity is added via `CSTLiquidityManager` and registered in `PhaseController`.
   * Buys are tax-free (`0%`).
   * Sells are capped at `50,000 CST` per transaction and subject to a dynamic tax if the current spot price drops below `launchPrice`:
     * **Drop ≥ 5% (`500 bps`):** `10%` sell tax
     * **Drop ≥ 10% (`1000 bps`):** `20%` sell tax
     * **Drop ≥ 20% (`2000 bps`):** `30%` sell tax
3. **Phase 3 (Open Market):** All trading caps and sell taxes are lifted (`0%` tax).

---

## Deployment Workflow

1. **Deploy `CSTToken`** with `company`, `team`, and `airdrop` addresses.
2. **Deploy `CSTAirdrop`** passing the `CSTToken` address and fund it with the 5M airdrop allocation.
3. **Deploy `PhaseController`** (initializes in `Phase.ONE`).
4. **Deploy `TradeRestriction`** with `PhaseController` and `taxWallet`, then link `CSTToken` (`setCSTToken`).
5. **Wire Core Hooks:** Call `phaseController.setTradeRestriction()` and `cstToken.setTradeRestriction()`.
6. **Deploy `CSTStaking`** (`USDT`, `CST`, `rewardPerBlock`, `startBlock`) and authorize it via `cstToken.setMinter(staking, true)`.
7. **Deploy `CSTLiquidityManager`** (`Router`, `CST`, `USDT`) and whitelist system contracts (`Staking`, `Airdrop`, `LiquidityManager`, `Company`) in `TradeRestriction`.
8. **Activate Phase 2:** Add initial liquidity via `CSTLiquidityManager.addLiquidity()`, then call `phaseController.startPhaseTwo(launchPrice, lpPair, lpManager)`.

---

## Security Considerations

* Built with OpenZeppelin's `Ownable`, `ReentrancyGuard`, `SafeERC20`, and `MerkleProof`.
* **Production Recommendations:** Transfer contract ownership to a multi-signature wallet (e.g., Gnosis Safe) behind a `TimelockController`, and consider replacing DEX spot reserve pricing with a TWAP oracle before mainnet launch.
