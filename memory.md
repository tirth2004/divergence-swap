# DivergenceSwap - progress memory

Last updated: 2026-06-11. Single builder (no Sonnet/Gemini split). This file is the handoff doc if
another agent continues. Read SWAP_PLAN.md + SWAP_SPECS.md (in the parent extract dir) for the full
spec. Idea-1 (DivergenceIndex) is the sibling project at ../IL-index, already done (40 tests green).

## What this project is
A perpetual swap on impermanent loss. LP goes LONG IL (pays premium/funding, receives realized IL
each epoch -> hedged). Speculator goes SHORT IL (earns premium, pays IL). BackstopVault is the
house. AutoHedgeHook opens/closes the LP's long automatically on add/removeLiquidity. Settles
against idea-1's getEpochLossFraction(epoch).

## P-decisions made (were open in PLAN section 8)
- P1 collateral token: a generic 18-dec ERC20 (USDC-like). MockERC20 in tests.
- P2 demo params: fundingInterval=5s, epochSeconds=60 (matches idea-1 demo), maxLeverage=10e18,
  mm=1.25e16 (1.25%), lambda=0.10e18, piBase=0.08e18, piMin=-0.5e18, piMax=2e18,
  liqBonus=2e16 (2% of collateral), payoutCapFrac=5e16 (5%/epoch).
- P3 position ids: ONE ERC-6909 id per position (sequential), isLong stored in the struct. Minted
  to owner as a receipt. Documented.
- P4 cross-chain: mocked multi-chain for the video (deterministic).
- P5 auto-hedge collateral: LP pre-posts a collateral budget to the hook (setBudget), hook spends
  within it. Never pulls beyond the budget (HedgeBudgetExceeded).
- P6 pi_base anchor: static (deriveAnchorFromIndex=false) for the demo; flag supported.

## Build approach / env facts
- Reused IL-index lib/ (v4-core @ main commit 46c6834 which has PoolOperation.sol; periphery; OZ
  5.1.0; solmate inside v4-core/lib). BaseHook + HookMiner vendored into src/base (periphery moved
  BaseHook out post-v4.0).
- foundry: solc 0.8.26, via_ir, optimizer_runs=200 (800 caused v4-core Yul stack-too-deep in idea1).
- solmate ERC6909 + ERC4626 available via remapping solmate/=lib/v4-core/lib/solmate/.
- GOTCHA from idea-1: via_ir CSE-caches block.number/timestamp in test loops, so
  vm.roll(block.number+1) freezes. Use explicit counters in test helpers (_nextBlock).
- GOTCHA from idea-1: a v4 pool with fee>0 folds the LP fee into the swap delta. For IL/markout
  measurement use fee=0 pools in tests. (Less relevant here since we consume idea-1's R via mock.)

## Critical path (protect this spine)
FundingLib(W1-3) -> SettlementLib(W4,5) -> MarginLib(W6-8) -> PositionLib(W9,10) ->
ILPerpMarket assembly -> IndexConsumer + MockDivergenceIndex -> settleEpoch + accrueFunding ->
AutoHedgeHook(add/remove) -> W-HERO (|poolPnL+hedgePnL| <= eps*N) -> BackstopVault(W11,12) ->
J1-J8 solvency -> RSC shapes -> README. Frontend (Layer D) only if tokens remain.

## STATUS / TODO  (update this every chunk)
- [x] Phase 0 scaffold: dirs, foundry.toml, remappings, vendored base, copied lib, memory.md
- [x] interfaces: IILPerpMarket, IBackstopVault, IDivergenceIndex (consumer), MarketParams (demo/prod)
- [x] Phase 1 libs: FundingLib (G1-3), SettlementLib (G4,G8)  -> W1-W5 GREEN
- [x] Phase 2 libs: MarginLib (G5-7), PositionLib  -> W6-W10 GREEN (13 unit tests pass)
- [x] Phase 3 ILPerpMarket + IndexConsumer + MockDivergenceIndex -> lifecycle GREEN (5 tests:
      settlement basis, funding long-pays-short, open/settle/close conservation, leverage cap, payout cap)
- [x] BackstopVault written (deposit/redeem/coverShortfall/takeResidual, residual MTM). W11/W12 tests TODO.
- [x] Phase 4 AutoHedgeHook + PoolFixture -> W-HERO GREEN. test_WHERO_hedgeCancelsIL: poolPnl -6000,
      hedgePnl +5999.97, net -34 (just premium) << 1% of N. remove-closes-hedge also green.
      Note: vault must be seeded with house liquidity (_seedVault) to be the residual counterparty
      when book is one-sided (no short). Also: don't vm.prank(lp) before modifyLiquidity - pool tokens
      are owned by the test contract; the hedge owner is passed in hookData instead.
- [x] BackstopVault unit tests W11,12 GREEN + liquidation paths (bonus/healthy-revert/insolvent->vault) GREEN
- [x] J1/J7/J8 solvency invariants GREEN (handler-based, 0 reverts over 8192 calls). J2/J4/J5/J6 covered
      implicitly by lifecycle+liquidation+conservation; could add explicit ones if time.
- [x] Phase 7 RSC shapes (src/crosschain/ReactiveRSCs.sol: SettlementRSC concrete-able, topics lib) +
      cross-chain settle test GREEN (mocked multi-chain). FundingRSC/LiquidationRSC/CrossChainSettleRSC
      documented as the same shape.
- [x] README (plain voice, no em-dashes) + deploy scripts (DeployMarket, DeployHook) + .env.example
- [ ] Frontend HERO panel - NOT built (optional; tests satisfy the "tests OR frontend" qualification).
      All events/views it needs are exposed; spec in SWAP_SPECS.md section 10.

## DONE. 31 tests green across 9 suites. Build clean (solc 0.8.26, via_ir, runs=200).
Spine complete: libs -> market -> hook -> W-HERO -> vault/liquidation -> invariants -> RSC/cross-chain.
Remaining for a human: record <=5min human-voice demo, optional frontend, push to public repo,
submit. git history: phased commits on main. No remote pushed yet.

## Notes for the next agent
- Keep idea-1 settlement sign convention: long receives +N*R, pays funding when pi>0.
- Never re-derive IL here; read R from the (mock) index.
- W-HERO is the proof-of-product. Get it green before polishing amplifiers.
