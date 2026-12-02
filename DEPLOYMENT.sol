// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

/**
 * ╔══════════════════════════════════════════════════════════════════════════╗
 * ║               CST DeFi Project — Deployment & Integration Guide         ║
 * ╚══════════════════════════════════════════════════════════════════════════╝
 *
 * CONTRACT SUITE
 * ─────────────────────────────────────────────────────────────────────────
 *  1. CSTToken.sol            – ERC20, 100M supply, minter hook, transfer gate
 *  2. PhaseController.sol     – P1 → P2 → P3 state machine + dynamic tax params
 *  3. TradeRestriction.sol    – Transfer hook: enforces phase rules + sell caps
 *  4. CSTStaking.sol          – Stake USDT → earn CST (block reward model)
 *  5. CSTAirdrop.sol          – Merkle-proof + batch airdrop + node rewards
 *  6. CSTLiquidityManager.sol – LP add/remove + spot price oracle
 *
 * DEPLOYMENT ORDER
 * ─────────────────────────────────────────────────────────────────────────
 * Step 1 — Deploy wallets / multisigs:
 *   miningPoolWallet   (80M CST recipient)
 *   companyWallet      (10M CST recipient)
 *   teamWallet         (5M  CST recipient — consider vesting)
 *   airdropWallet      = CSTAirdrop address (deploy first as placeholder, or 2-pass)
 *
 * Step 2 — Deploy CSTAirdrop (needs CST address → use 2-pass or proxy)
 *   • For simplest flow: deploy Airdrop BEFORE Token using CREATE2 / factory
 *   • OR deploy Token with a temp wallet for airdrop slot, then transfer later
 *
 * Step 3 — Deploy CSTToken:
 *   constructor(miningPoolWallet, companyWallet, teamWallet, airdropWallet)
 *
 * Step 4 — Deploy PhaseController:
 *   constructor()
 *
 * Step 5 — Deploy TradeRestriction:
 *   constructor(phaseController.address, usdt.address, taxWallet)
 *   tradeRestriction.setCSTToken(cst.address)
 *
 * Step 6 — Wire PhaseController → TradeRestriction:
 *   phaseController.setTradeRestriction(tradeRestriction.address)
 *
 * Step 7 — Wire CSTToken → TradeRestriction:
 *   cst.setTradeRestriction(tradeRestriction.address)
 *
 * Step 8 — Deploy CSTStaking:
 *   constructor(usdt.address, cst.address, rewardPerBlock, startBlock)
 *   cst.setMinter(staking.address, true)
 *
 * Step 9 — Deploy CSTLiquidityManager:
 *   constructor(pancakeRouter.address, cst.address, usdt.address)
 *   tradeRestriction.setWhitelisted(liquidityManager.address, true)
 *
 * Step 10 — Whitelist system contracts in TradeRestriction:
 *   tradeRestriction.setWhitelisted(staking.address,          true)
 *   tradeRestriction.setWhitelisted(airdrop.address,          true)
 *   tradeRestriction.setWhitelisted(miningPoolWallet,         true)
 *   tradeRestriction.setWhitelisted(companyWallet,            true)
 *
 * PHASE TRANSITION CHECKLIST
 * ─────────────────────────────────────────────────────────────────────────
 * ▸ Phase 1 → Phase 2:
 *     1. Add initial CST + USDT liquidity via CSTLiquidityManager.addLiquidity()
 *     2. Register LP pair: tradeRestriction.setLpPair(pair)
 *     3. Set launch price:  tradeRestriction.setLaunchPrice(price)
 *     4. Advance phase:     phaseController.startPhaseTwo(price)
 *
 * ▸ Phase 2 → Phase 3:
 *     1. Confirm price stability (off-chain monitoring)
 *     2. phaseController.startPhaseThree()
 *
 * SECURITY NOTES
 * ─────────────────────────────────────────────────────────────────────────
 * • Use a multisig (Gnosis Safe) as owner for all contracts before mainnet.
 * • Add a timelock (e.g. OpenZeppelin TimelockController) for sensitive ops.
 * • Audit TradeRestriction thoroughly — a bug here can brick ALL transfers.
 * • The "sell-only" design has been softened to "buy allowed + sell cap + tax"
 *   to avoid honeypot classification by DexTools / Token Sniffer.
 * • Consider Chainlink TWAP for launchPrice instead of manual input.
 * • Team tokens (5M) should ideally be time-locked via a vesting contract.
 */
