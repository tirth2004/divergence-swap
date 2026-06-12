# DivergenceSwap

Trade impermanent loss as a perpetual swap, settled against the DivergenceIndex.

This is idea 2 of the family. Idea 1 (DivergenceIndex) is a Uniswap v4 hook that measures an LP's
impermanent loss as a live on-chain number. DivergenceSwap turns that number into a market, and adds
an Auto-Hedge Hook so that adding liquidity automatically hedges your IL.

The one-line pitch: idea 1 is the thermometer, idea 2 is the market built on it. Measure IL, then
make it disappear.

## How it works

The index gives a realized IL fraction per epoch, `R = getEpochLossFraction(epoch)`. The market is a
perpetual swap on that:

- An LP goes LONG IL: pays a periodic premium (funding) and receives the realized IL each epoch. The
  realized leg cancels the pool's IL, so the LP becomes market-neutral and just keeps the fees.
- A speculator goes SHORT IL: collects the premium and pays the realized IL. A yield product that
  profits in calm markets and underwrites the hedgers.
- A backstop vault is the house: it takes the residual open interest so there is always a
  counterparty, and earns the residual premium. Passive depositors get a third yield product.
- The Auto-Hedge Hook opens and closes a correctly sized long-IL position automatically when an LP
  adds or removes liquidity. Add liquidity, and you are hedged.

It is a perpetual swap on the IL index with skew-based funding, full margin and liquidation, an
ERC-4626-style backstop, and a one-click hook, settled against idea 1.

## The mechanism (the G-formulas)

All values WAD. `N` is notional, `dir = +1` long / `-1` short. Premium and index rates are annualized
fractions; realized epoch fractions are per-epoch. `Y` is a year in seconds, `ef = epochSeconds/Y`.

```
(G1) skew s      = (OI_L - OI_S) / (OI_L + OI_S)
(G2) premium pi  = clamp(pi_base + lambda*s, pi_min, pi_max)        // sign can flip when shorts crowd
(G3) funding     = -dir * N * pi * (dt/Y)                           // O(1) via a cumulative index
(G4) settlement  = +dir * N * R                                     // long receives N*R, short pays
(G7) leverage    = N <= collateral * maxLeverage
(G6) liquidate   = equity/N < maintenanceMargin
(G8) payout cap  = long payout per epoch <= N * payoutCapFrac       // bounds short/vault liability
(G9) vault       = takes |OI_L - OI_S| residual, earns residual premium, covers shortfall
```

Worked example (also in the tests): LP value `N = $100k`, epoch IL `R = 0.5%`, skew `s = 0.4`,
`pi_base = 8%/yr`, `lambda = 10%/yr` so `pi = 12%/yr`, daily epoch. The long LP receives
`+100k*0.5% = +$500` (cancels the pool's -$500 IL) and pays `-100k*0.12/365 = -$32.9` funding. The LP
keeps its fees, IL neutralized, cost $32.9 for the day. The short nets the opposite. Over many epochs
the short's steady premium income versus occasional payouts is the underwriting business.

## Architecture

```
 AutoHedgeHook (v4)                 ILPerpMarket (the engine)
  afterAddLiquidity  -- opens -->    positions (ERC-6909), open interest, skew
  afterRemoveLiquidity -- closes -->  funding accrual (G2,G3, cumulative index)
                                      epoch settlement (G4, cumulative index)
                                      margin / liquidation (G5-G7), payout cap (G8)
                                            |  reads R each epoch
                                            v
 IndexConsumer  ----------------->  IDivergenceIndex (idea-1 oracle)
                                            getEpochLossFraction(epoch) -> R

 BackstopVault (ERC-4626-shaped) <-- residual counterparty (G9), shortfall cover

 Reactive RSCs: SettlementRSC (settle on EpochFinalized), FundingRSC (accrue),
                LiquidationRSC (watch margin), CrossChainSettleRSC (settle on another chain)
```

The economics live in pure libraries that are unit-tested one formula at a time. The market holds
state and wires them together. Funding and settlement both use the standard O(1) cumulative-index
pattern, and the vault is the residual counterparty so the book is always zero-sum across longs,
shorts, and the vault.

| Contract | Role |
|---|---|
| [`ILPerpMarket.sol`](src/ILPerpMarket.sol) | the engine; ERC-6909 positions |
| [`hooks/AutoHedgeHook.sol`](src/hooks/AutoHedgeHook.sol) | the v4 hook; one-click hedging |
| [`BackstopVault.sol`](src/BackstopVault.sol) | be the house (G9) |
| [`libraries/`](src/libraries) | `FundingLib` (G1-3), `SettlementLib` (G4,G8), `MarginLib` (G5-7), `PositionLib` |
| [`adapters/IndexConsumer.sol`](src/adapters/IndexConsumer.sol) | thin reader of the idea-1 index |
| [`crosschain/ReactiveRSCs.sol`](src/crosschain/ReactiveRSCs.sol) | the Reactive automation shapes |

## The Uniswap v4 hook

**The hook is [`src/hooks/AutoHedgeHook.sol`](src/hooks/AutoHedgeHook.sol).** It is a real Uniswap v4
hook (`AutoHedgeHook is BaseHook`) attached to the pool, and it is the feature that makes the whole
product one click: **add liquidity, and you are automatically hedged against impermanent loss.**

It acts in the liquidity lifecycle, so its permissions are exactly:

| Permission | What the hook does there |
|---|---|
| `afterAddLiquidity` | Reads the LP's desired hedge from `hookData`, then opens a notional-matched **long-IL** position in the `ILPerpMarket` on the LP's behalf, funded from a pre-posted collateral budget. Stores the position under the LP's key. (`_afterAddLiquidity`) |
| `afterRemoveLiquidity` | Closes that LP's hedge proportionally and credits the payout back to the LP's budget. (`_afterRemoveLiquidity`) |

All other hook flags are off. Because v4 encodes permissions in the contract address, the hook is
deployed to a **mined CREATE2 address** (see `test/harness/PoolFixture.sol` and
`script/DeployHook.s.sol`, both using `HookMiner`); the constructor's `BaseHook` check rejects any
address that does not carry these two flags.

How the pieces connect:

```
LP adds liquidity to the v4 pool
        │  PoolManager calls back
        ▼
AutoHedgeHook.afterAddLiquidity  ──opens──►  ILPerpMarket.openPosition(long, N, collateral)
        │                                          (the hedge that receives the realized IL)
LP removes liquidity
        ▼
AutoHedgeHook.afterRemoveLiquidity ──closes──►  ILPerpMarket.closePosition(id)  ──► budget refunded
```

Safety: the hook is **opt-in and budget-bounded**. An LP calls `setBudget(amount)` to pre-post the
collateral the hook may spend; the hook can never pull or risk more than that budget
(`HedgeBudgetExceeded`). It never touches the LP's pool tokens, only the hedge collateral they
explicitly posted.

Where to see it work: the hook is exercised end to end in
[`test/integration/HedgeCancels.t.sol`](test/integration/HedgeCancels.t.sol) (W-HERO), where adding
liquidity through the real pool fires `afterAddLiquidity`, opens the hedge, and the pool loss and
hedge gain then cancel across the IL path.

## Partner integrations and where they live in code

- Reactive Network, the load-bearing automation. The shapes are in
  [`crosschain/ReactiveRSCs.sol`](src/crosschain/ReactiveRSCs.sol): `SettlementRSC` reacts to idea-1's
  `EpochFinalized` and calls `ILPerpMarket.settleEpoch`, `FundingRSC` calls `accrueFunding` on a
  cadence, `LiquidationRSC` watches margin and calls `liquidate`, and `CrossChainSettleRSC` settles a
  hedge on another chain from a chain-A epoch finalize. The cross-chain settlement flow is exercised
  end to end in [`test/crosschain/CrossChainSettle.t.sol`](test/crosschain/CrossChainSettle.t.sol).
  The transport follows the Reactive Workshop-7 template; the event subscriptions and callbacks are
  the new surfaces.
- The Impermanent Loss and Yield theme, which is the whole product: a way to hedge IL plus three
  yield products (short, long, vault).

No other partner integrations. The cross-chain demo runs as a deterministic mocked multi-chain
scenario so it is reproducible.

## The proof: W-HERO

The product claim is "the hedge cancels the LP's IL". The hero test proves it: an LP adds liquidity
through the hook, the auto-hedge opens, and across a scripted IL path the LP's pool P&L and the hedge
P&L cancel to within a tiny fraction of notional (only the funding premium remains).

```bash
forge test --match-path test/integration/HedgeCancels.t.sol -vv
# poolPnl -6000, hedgePnl +5999.97, net -34 (the premium), on a 100k notional
```

## Running it

```bash
git submodule update --init --recursive    # or: forge install
forge build
forge test           # 31 tests green
```

Test map:

| File | Covers |
|---|---|
| `test/unit/FundingLib.t.sol` | W1, W2, W3 (skew, premium clamp + sign flip, funding delta) |
| `test/unit/SettlementLib.t.sol` | W4, W5 (settlement, payout cap) |
| `test/unit/MarginLib.t.sol` | W6-W10 (equity, liq boundary, leverage, funding cumulative, close-out) |
| `test/unit/BackstopVault.t.sol` | W11, W12 (share math, shortfall coverage) |
| `test/integration/Lifecycle.t.sol` | open/settle/close, funding, conservation, caps |
| `test/integration/HedgeCancels.t.sol` | W-HERO (the hedge cancels IL) |
| `test/integration/Liquidation.t.sol` | liquidation: bonus, healthy-revert, insolvent-to-vault |
| `test/crosschain/CrossChainSettle.t.sol` | mocked cross-chain settlement via the RSC |
| `test/invariant/SolvencyInvariants.t.sol` | J1 conservation, J7 cap, J8 views-safe (fuzz) |

Deploy:

```bash
cp .env.example .env
forge script script/DeployMarket.s.sol --rpc-url $MAINNET_RPC_URL --broadcast
forge script script/DeployHook.s.sol   --rpc-url $MAINNET_RPC_URL --broadcast
```

### Decisions
- Collateral/settlement token: a generic 18-decimal ERC20 (USDC-like).
- One ERC-6909 id per position, `isLong` stored in the struct.
- Cross-chain is mocked multi-chain for the demo; the aggregator and RSC logic are real.
- pi_base anchor is static for the demo; deriving it from the index EMA is supported via a flag.
- The hedge collateral is pre-posted by the LP as a budget the hook spends within (never beyond it).
- BaseHook and HookMiner are vendored into [`src/base/`](src/base) (MIT, credited) to decouple the
  hook from v4-periphery moving BaseHook to a separate repo after v4.0.

### Dependencies
`v4-core` (pinned to a main commit with `PoolOperation`), `v4-periphery`,
`openzeppelin-contracts@5.1.0`, and `solmate` (ERC-6909 positions, ERC-4626-shaped vault).

### Frontend
The dashboard spec (a live "P&L cancels" hero chart, funding gauge, position cards, liquidation
ticker, vault and cross-chain animation) is in SWAP_SPECS.md section 10. Every value it needs is
already exposed as events and views (`PositionOpened/Closed`, `FundingAccrued`, `EpochSettled`,
`Liquidation`, `premiumRate()`, `skew()`, `openInterest()`, `marginRatio()`, `sharePrice()`), so it
can be built against the ABIs and the `MockDivergenceIndex` without touching the contracts.

## Test coverage in detail

The whole product is verified by a layered suite of **31 tests**: pure-math unit tests for every
formula, full end-to-end integration tests, and fuzzed solvency invariants. Every test maps to a
specific economic claim (`W#` = a math/behaviour vector, `J#` = a solvency invariant). Run all of it
with `forge test`.

### Unit tests (the math, formula by formula)

These call the pure libraries directly and pin each `(G#)` formula to an exact expected number, so a
regression in the economics fails loudly and in isolation.

| Test | What it proves |
|---|---|
| `FundingLib::test_W1_skew` | Skew is computed correctly across the full range, including the empty book (no divide-by-zero). |
| `FundingLib::test_W2_premium_signFlip` | The premium tilts with skew and **flips negative** when shorts crowd the book (so shorts pay longs). |
| `FundingLib::test_W2_premium_clamp` | The premium is bounded by `pi_min`/`pi_max` and never runs away. |
| `FundingLib::test_W2_deriveAnchor` | The premium anchor can be driven from the index EMA when that mode is enabled. |
| `FundingLib::test_W3_fundingDelta` | The per-interval funding accrual equals `pi * dt / year`, with the sign carried. |
| `SettlementLib::test_W4_settlePnl` | A long receives `+N*R`, a short pays `-N*R` (the floating leg). |
| `SettlementLib::test_W5_cappedPayout_binds` | The per-epoch payout cap binds and the overflow is computed. |
| `SettlementLib::test_W5_cappedPayout_underCap` | Below the cap, the full payout flows and overflow is zero. |
| `MarginLib::test_W6_equity_negativePnl` | Equity correctly nets a negative PnL leg. |
| `MarginLib::test_W7_liqBoundary` | The liquidation threshold is exact at the boundary and an insolvent position is always liquidatable. |
| `MarginLib::test_W8_leverageCap` | The open-time leverage cap is enforced. |
| `MarginLib::test_W9_fundingCumulative` | Funding owed via the O(1) cumulative index equals the per-interval sum (long pays, short earns). |
| `MarginLib::test_W10_closeoutEquity` | Close-out equity is correct and floored at zero (no negative payout). |
| `BackstopVault::test_W11_shareMath` | Vault deposit/redeem share math is correct (first deposit 1:1, later deposits pro-rata). |
| `BackstopVault::test_W12_shortfallCoverage` | Covering a shortfall reduces assets and drops the share price correctly. |
| `BackstopVault::test_residualMarking` | Marking residual exposure moves the share price without a token transfer. |
| `BackstopVault::test_onlyMarket` | Only the paired market can touch the vault's privileged functions. |

### Integration tests (the system end to end, through a real v4 pool)

| Test | What it proves |
|---|---|
| **`HedgeCancels::test_WHERO_hedgeCancelsIL`** | **The headline proof.** An LP adds liquidity, the hook auto-opens a matched hedge, and across a scripted IL path the pool loss and the hedge gain cancel to within ~0.03% of notional (only the premium remains). This is the whole product, demonstrated. |
| `HedgeCancels::test_removeLiquidity_closesHedge` | Removing liquidity closes the hedge and credits the payout back to the LP's budget. |
| `Lifecycle::test_settlement_basisPnl` | Epoch settlement moves exactly `N*R` from short to long. |
| `Lifecycle::test_funding_longPaysShort` | Funding flows from longs to shorts at a positive premium, in the right amount. |
| `Lifecycle::test_openSettleClose_conservation` | A full open -> settle -> close cycle pays out the exact right amounts and drains the market to zero (conservation). |
| `Lifecycle::test_leverageCap_reverts` | An over-leveraged open is rejected. |
| `Lifecycle::test_payoutCap_binds` | An extreme IL epoch settles at the capped payout, not the raw loss. |
| `Liquidation::test_liquidate_bonusPath` | A thin-margin short driven under maintenance gets liquidated and the keeper earns a bonus. |
| `Liquidation::test_liquidate_healthy_reverts` | A healthy position cannot be liquidated. |
| `Liquidation::test_liquidate_insolvent_shortfallToVault` | An insolvent position's shortfall is fully covered by the backstop vault, keeping the system solvent. |
| `CrossChainSettle::test_crossChain_settlementFlow` | The Reactive Smart Contract reacts to an `EpochFinalized` event and the callback settles the hedge on the destination chain (mocked multi-chain). |

### Invariant tests (fuzzed solvency, hundreds of random action sequences)

A handler fires random sequences of open / close / settle / accrue / liquidate / deposit, and after
every step these properties must still hold. They run over hundreds of randomized sequences (8000+
calls) with zero failures.

| Invariant | What it guarantees |
|---|---|
| `J1_conservation` | Token conservation: no interaction ever mints or burns value; the system's books always balance. |
| `J7_payoutCapMonotone` | The settlement index only ever advances by capped fractions, so the payout cap can never be exceeded. |
| `J8_viewsSafe` | No view ever reverts on any reachable state, including an empty book or wiped positions. |

### Why this matters
A perpetual market is only as good as its solvency guarantees. Rather than assert "it works," every
economic rule (funding, settlement, margin, the payout cap, the vault backstop) is pinned by a named
test, the headline hedge-cancels-IL claim is proven end to end through a real Uniswap v4 pool, and
the money-conservation property is fuzzed. The suite is the spec.
