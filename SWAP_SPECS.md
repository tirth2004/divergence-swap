# DivergenceSwap - Engineering Specification (SPECS.md)

**The IL-Swap market: trade impermanent loss as a perpetual swap, settled against the
DivergenceIndex.** This is "idea 2" - the first consumer of the DivergenceIndex oracle (idea 1).

**Companion to:** `PLAN.md` (build loop & demo storyboard) and, by reference, the idea-1
docs `DivergenceIndex_MathSpec.md` + idea-1 `SPECS.md` (we consume its `IDivergenceIndex`
interface and its `getEpochLossFraction`).

**Audience:** the architect (Opus), the contract-implementer agents (Sonnet ×N, split by
module), the frontend agent, the tester agent (Gemini), and you (orchestrator).

> **Naming:** idea 1 = **DivergenceIndex** (the measurement hook/oracle). idea 2 =
> **DivergenceSwap** (this - the market + the auto-hedge hook). One product family.

> **Formula id scheme:** idea-1 math uses `(F#)`. idea-2 math (this doc, §5) uses `(G#)`.
> Test vectors here use `(W#)` to avoid clashing with idea-1's `(V#)`. Signatures in §6-§9
> are FROZEN at Phase 0; changes go through Opus + the Decision Log in `PLAN.md`.

---

## 1. What DivergenceSwap is, in one screen

An LP in a Uniswap pool silently loses money to impermanent loss / arbitrage. DivergenceIndex
(idea 1) now **measures** that loss as a live on-chain number, `R = getEpochLossFraction(epoch)`.
DivergenceSwap turns that number into a **market**:

- A **hedger** (the LP) goes **long IL**: pays a periodic **premium** (funding) and **receives
  the realized IL** each epoch. The realized leg cancels their pool's IL → the LP becomes
  market-neutral, keeping fee income for a known premium cost.
- A **speculator** goes **short IL**: collects the premium and pays the realized IL - a yield
  product that profits in calm markets and underwrites the hedgers.
- A **backstop vault** ("be the house") provides collateral that absorbs net open-interest
  imbalance and earns the residual premium - solving the cold-start problem (there is always a
  counterparty) and giving passive depositors a third yield product.
- An **Auto-Hedge Hook** (a real Uniswap v4 hook) opens/*closes* a correctly-sized long-IL
  position **automatically** when an LP adds/removes liquidity. *Add liquidity → you're hedged.*

It is, precisely, a **perpetual swap on the IL index** with skew-based funding, full margin &
liquidation, an ERC-4626-style backstop, and a one-click hook UX - settled against idea 1.

---

## 2. System architecture (four layers)

```
 LAYER B - Auto-Hedge Hook (v4)                LAYER A - The IL Perp engine
 ┌────────────────────────────┐    opens/closes  ┌──────────────────────────────────────┐
 │ AutoHedgeHook              │ ───position────► │ ILPerpMarket                          │
 │  afterAddLiquidity  ──────┐│                  │  - positions (ERC-6909 long/short)    │
 │  afterRemoveLiquidity ────┤│                  │  - open interest, skew                │
 │  (sizes hedge = LP value) ││                  │  - funding (premium) accrual  (G2,G3) │
 └────────────────────────────┘                  │  - epoch settlement           (G4)    │
                                                  │  - margin / liquidation       (G5-G7) │
 LAYER C - Reactive automation                    │  - payout cap                 (G8)    │
 ┌────────────────────────────┐   triggers        └───────────────┬──────────────────────┘
 │ SettlementRSC  (per epoch) │ ─────────────────►                │ reads R each epoch
 │ FundingRSC     (interval)  │                                   ▼
 │ LiquidationRSC (watch)     │                  ┌──────────────────────────────────────┐
 │ CrossChainSettleRSC        │                  │ IDivergenceIndex  (idea 1 oracle)     │
 └────────────────────────────┘                  │  getEpochLossFraction(epoch) → R      │
                                                  │  getDivergence(), getIndexBps()       │
 LAYER A (cont.)  ┌─────────────────────┐         └──────────────────────────────────────┘
                  │ BackstopVault (4626) │ ◄── absorbs residual OI, earns residual premium (G9)
                  └─────────────────────┘

 LAYER D - Flashy real-time dashboard (React): live "P&L cancels" hero chart, funding gauge,
           position/margin cards, liquidation ticker, cross-chain settlement animation. (§10)
```

**One market per underlying pool.** Each Uniswap pool that has a DivergenceIndex hook gets one
`ILPerpMarket` that settles against *that pool's* index, on *that pool's* epoch boundaries. The
demo uses one ETH/USDC pool → one market; cross-chain replicates it.

---

## 3. Repository structure

```
divergence-swap/
├── foundry.toml ; remappings.txt ; .env.example
├── README.md                              # submission-critical (partner pointers!)
├── lib/  (v4-core, v4-periphery, openzeppelin, solmate ERC6909/4626, idea-1 repo as submodule)
├── src/
│   ├── interfaces/
│   │   ├── IILPerpMarket.sol              # §6.1  FROZEN  (open/close/settle/funding views)
│   │   ├── IBackstopVault.sol             # §8.1  FROZEN
│   │   └── IDivergenceIndex.sol           # imported from idea-1 (consumer view) - DO NOT fork logic
│   ├── libraries/
│   │   ├── FundingLib.sol                 # §7.1  (G1-G3) skew + premium + funding payment
│   │   ├── SettlementLib.sol              # §7.2  (G4, G8) floating leg + payout cap
│   │   ├── MarginLib.sol                  # §7.3  (G5-G7) equity, margin ratio, liq check
│   │   └── PositionLib.sol                # §7.4  position struct math, PnL accumulation
│   ├── ILPerpMarket.sol                   # §6  the engine
│   ├── BackstopVault.sol                  # §8  ERC-4626-style "be the house" (G9)
│   ├── hooks/
│   │   └── AutoHedgeHook.sol              # §9  the v4 hook (the hook requirement + UX)
│   ├── adapters/
│   │   └── IndexConsumer.sol              # §6.4 thin reader of idea-1's IDivergenceIndex
│   └── crosschain/
│       ├── SettlementRSC.sol              # §11 Reactive: epoch settlement trigger
│       ├── FundingRSC.sol                 # §11 Reactive: funding-interval trigger
│       ├── LiquidationRSC.sol             # §11 Reactive: margin watcher / liq trigger
│       └── CrossChainSettleRSC.sol        # §11 Reactive: settle a hedge on another chain
├── test/
│   ├── unit/        (FundingLib.t, SettlementLib.t, MarginLib.t → W1-W12)
│   ├── integration/ (HedgeCancels.t ← HERO, Liquidation.t, VaultYield.t, AutoHedgeHook.t)
│   ├── crosschain/  (CrossChainSettle.t)
│   ├── invariant/   (SolvencyInvariants.t ← J1-J8)
│   └── harness/     (MockDivergenceIndex.sol, PriceScenario.sol, PoolFixture.sol)
├── script/          (DeployMarket.s.sol, DeployHook.s.sol, DeployCrosschain.s.sol, SeedDemo.s.sol)
└── frontend/        (§10 - React dashboard; Vite + wagmi/viem + Recharts)
```

---

## 4. Dependencies & toolchain

| Dependency | Use |
|---|---|
| Foundry | build/test/fuzz/fork |
| `Uniswap/v4-core`, `v4-periphery` | `IHooks`, `BaseHook`, `PoolManager`, routers (tests) |
| `solmate` (or OZ) | `ERC6909` (positions), `ERC4626` (vault), `SafeTransferLib` |
| OpenZeppelin | `Math.mulDiv`/`FullMath`, `SafeCast`, `ReentrancyGuard` |
| **idea-1 repo** | submodule; we import `IDivergenceIndex` only (consumer). Never duplicate index logic. |
| Reactive SDK | RSCs (Workshop 7) |
| Frontend | Vite, TypeScript, `wagmi`+`viem`, `@tanstack/react-query`, Recharts/visx, Tailwind |

`foundry.toml`: same Solidity version as idea-1 / v4-core, `via_ir = true`, `optimizer_runs=800`,
`fuzz.runs ≥ 512`, fork endpoints for the demo chain(s). **Pin everything** (reproducibility +
the returning-team "new code" rule).

---

## 5. Mechanism & math (the `(G#)` formulas - the economic core)

All values WAD (1e18) unless noted. `N` = position notional (quote terms). `dir = +1` long IL,
`−1` short IL. Premium/index rates are **annualized fractions** (WAD); realized epoch fractions
are **per-epoch** (WAD). `Y = 31,536,000 s` (year). `ef = epochSeconds / Y` (epoch fraction).

### 5.1 Open interest & skew (G1)
```
(G1)  OI_L = Σ notional of longs ;  OI_S = Σ notional of shorts
      skew s = (OI_L − OI_S) / (OI_L + OI_S)     ∈ [−1, 1] ;  s = 0 if OI_L+OI_S == 0
```

### 5.2 Premium (funding) rate (G2)
The market price of IL protection, annualized. Anchored to an expected-IL baseline so that in
equilibrium it is *fair*, then tilted by skew so the crowded side pays:
```
(G2)  π = clamp( π_base + λ · s ,  π_min ,  π_max )
      π_base = anchor to expected IL  (e.g., EMA of idea-1 getIndexBps, or σ²/8 estimate)
      λ      = skew sensitivity (annualized WAD per unit skew)
```
`π > 0` ⇒ longs pay shorts (protection costs money). Heavy short crowding (`s` very negative)
can drive `π < 0` ⇒ shorts pay longs to attract hedgers. Self-balancing price discovery.

### 5.3 Funding payment per interval (G3)
Over a funding interval `Δt_f` (seconds), per position:
```
(G3)  funding_pnl = − dir · N · π · (Δt_f / Y)
```
Long (dir=+1) pays when π>0; short receives. Accrues into the position's `fundingAccrued`.
(Mechanism: maintain a global cumulative funding index `cumFunding += π·Δt_f/Y`; a position's
owed funding = `N · (cumFunding_now − cumFunding_at_entry) · dir_sign` - O(1) per position,
standard perp accounting. See §7.1.)

### 5.4 Epoch settlement - the floating leg (G4)
At each epoch boundary, read realized fraction `R = index.getEpochLossFraction(epoch)` (WAD):
```
(G4)  settle_pnl = + dir · N · R
```
Long receives `N·R` (the insurance payout that cancels pool IL); short pays it. Realized into
the position's `realizedPnl` and the counterparties' collateral.

**Net per-epoch P&L of a position** (the basis): `dir · N · (R − π·ef)`. A long hedger with
`N = V_pool` nets `fees − N·π·ef` overall (pool IL fully offset). A short nets `N·(π·ef − R)`.

### 5.5 Margin, leverage, liquidation (G5-G7)
```
(G5)  equity = collateral + realizedPnl + unrealizedFunding(+settlement pending)
      marginRatio m = equity / N
(G6)  liquidatable  ⇔  m < mm   (maintenance margin ratio, e.g., 1.25e16 = 1.25%)
(G7)  at open:  N ≤ collateral · maxLeverage   (e.g., maxLeverage = 10e18)
```
Liquidation closes the position, pays a liquidator bonus from remaining collateral, routes any
shortfall to the backstop vault (G9). Maintenance margin and bonus are immutables.

### 5.6 Payout cap (G8) - bound short/vault liability
Realized IL is theoretically large; collateral is finite. Cap each epoch's payout to longs:
```
(G8)  payout_to_long ≤ N · payoutCapFrac     (payoutCapFrac e.g. 5e16 = 5% of notional/epoch)
```
Excess realized loss beyond the cap is drawn from the backstop vault, then socialized pro-rata
across shorts if the vault is exhausted (documented degradation, not a silent failure).

### 5.7 Backstop vault (G9) - "be the house"
The vault deposits quote collateral, mints ERC-4626 shares, and **takes the residual open
interest** so there is always a counterparty:
```
(G9)  vault residual notional = |OI_L − OI_S| on the under-supplied side
      vault earns funding on the residual (G3) and pays/earns settlement on it (G4)
      sharePrice = totalVaultEquity / totalShares
```
Vault depositors are automated speculators: yield = residual premium − residual realized IL.
This is the GLP/“be the house” model; it bootstraps liquidity and is a clean passive product.

### 5.8 Health/basis for display (G10)
```
(G10) basis = π − R_annualized_recent ;  fundingRateDisplay = π ;  utilisation = (OI_L+OI_S)/vaultEquity
```

### 5.9 Worked example (put on a slide)
ETH/USDC pool, LP value `V = $100,000`. Epoch realized IL `R = 0.5%` (from idea 1). Skew
`s = 0.4` (hedgers crowded), `π_base = 8%/yr`, `λ = 10%/yr`, so `π = 12%/yr`; daily epoch
`ef = 1/365`.
```
Long (LP, N=100k):  settle +100k·0.005 = +$500   (cancels the pool's −$500 IL)
                    funding −100k·0.12/365 = −$32.9  (premium paid)
   ⇒ LP keeps fees, IL neutralized, cost = $32.9 for the day.
Short (spec, N=100k): funding +$32.9 ; settle −$500  ⇒ −$467 this epoch (IL spiked > premium)
   …but on a calm day (R≈0): short nets +$32.9, long pays $32.9 for protection it didn't need.
```
Over many epochs the short's premium income vs occasional payouts is the underwriting business;
the LP's small steady premium buys away all IL variance. **That asymmetry is the demo.**

---

## 6. `ILPerpMarket` - the engine

### 6.1 `IILPerpMarket` - FROZEN
```solidity
interface IILPerpMarket {
    struct Position {
        uint256 notional;        // N, quote WAD
        uint256 collateral;      // posted margin, quote WAD
        bool    isLong;          // long IL = hedger
        int256  realizedPnl;     // settled P&L not yet withdrawn
        uint256 entryCumFunding; // funding index snapshot at open (G3 accounting)
        uint64  openedEpoch;     // first epoch this position is exposed to
        address owner;
    }

    // ── trading ──
    function openPosition(bool isLong, uint256 notional, uint256 collateral)
        external returns (uint256 positionId);   // (G7) leverage check
    function closePosition(uint256 positionId) external;            // realizes funding+settle, returns equity
    function addCollateral(uint256 positionId, uint256 amount) external;
    function removeCollateral(uint256 positionId, uint256 amount) external; // re-checks (G6)

    // ── keeper / automation (Reactive-callable) ──
    function accrueFunding() external;                 // advances cumFunding by (G2,G3)
    function settleEpoch(uint256 epochId) external;    // (G4) reads index, distributes; idempotent
    function liquidate(uint256 positionId) external;   // (G6) anyone/keeper; pays bonus

    // ── views (dashboard + hook) ──
    function premiumRate() external view returns (int256 piWad);        // (G2) annualized, signed
    function skew() external view returns (int256 sWad);                // (G1)
    function openInterest() external view returns (uint256 oiLong, uint256 oiShort);
    function positionEquity(uint256 positionId) external view returns (int256 equityWad);
    function marginRatio(uint256 positionId) external view returns (uint256 mWad);
    function getPosition(uint256 positionId) external view returns (Position memory);
    function index() external view returns (address); // the IDivergenceIndex consumed
}
```

### 6.2 Immutables & params
```solidity
contract ILPerpMarket is IILPerpMarket, ERC6909 {
    IDivergenceIndex public immutable idx;        // idea-1 oracle for THIS pool
    IERC20          public immutable quote;       // settlement/collateral token (e.g., USDC)
    IBackstopVault  public immutable vault;
    MarketParams    public immutable p;           // §6.3
    // positionId space split: even ids = long token, odd = short token (ERC-6909 ids), or a
    // single id per position with isLong stored - implementer choice, document in README.
}
struct MarketParams {
    uint256 piBaseWad;       // π_base anchor (or 0 to derive from idx EMA)
    uint256 lambdaWad;       // λ skew sensitivity
    int256  piMinWad; int256 piMaxWad;     // clamp bounds (G2)
    uint64  fundingInterval; // Δt_f seconds (demo: e.g. 5s; prod: 3600s)
    uint256 maxLeverageWad;  // (G7)
    uint256 maintMarginWad;  // mm (G6)
    uint256 liqBonusWad;     // liquidator bonus fraction of collateral
    uint256 payoutCapFracWad;// (G8)
    bool    deriveAnchorFromIndex; // if true, π_base = EMA(idx.getIndexBps)
}
```

### 6.3 Funding accounting (O(1) per position - standard perp pattern)
Maintain `uint256 cumFundingLongWad` style globals updated in `accrueFunding()`:
```
on accrueFunding():
   dt = now - lastFundingTs ;  if dt < fundingInterval: return
   pi = FundingLib.premiumRate(skew(), p, idxAnchor())        // (G2)
   cumFunding += signed( pi * dt / Y )                        // (G3) cumulative
   lastFundingTs = now ; emit FundingAccrued(pi, skew())
position owed funding (realized at close/settle) = N * (cumFunding - entryCumFunding) * dirSign
```

### 6.4 `IndexConsumer` adapter
Thin, read-only wrapper around idea-1's `IDivergenceIndex`: exposes `realizedFraction(epoch)`,
`currentEpoch()`, `divergence()`, `indexBpsEMA()`. It exists so the market depends on a small,
swappable surface (and so the tester can drop in `MockDivergenceIndex`). **No index math here.**

### 6.5 settleEpoch - idempotent, the heart of (G4)/(G8)
```
on settleEpoch(e):
   require not settled[e]; require e < idx.currentEpoch()   // epoch finalized in idea-1
   R = consumer.realizedFraction(e)                          // (G4)
   for the netted book: longPayout = min(R, payoutCapFrac) ; shortPay = R (capped)   // (G8)
   move collateral long↔short for matched OI; vault covers residual & any cap overflow (G9)
   settled[e] = true ; emit EpochSettled(e, R, ...)
```
Implementation note: settle on the **netted** book (matched long/short OI settle peer-to-peer;
the imbalance settles against the vault). Iterate-free design: settle at the aggregate level and
let each position realize its share lazily on interaction via the cumulative indices - preferred
for gas. Document whichever approach is chosen.

---

## 7. Libraries (pure - unit-tested directly by the tester)

### 7.1 `FundingLib` - (G1-G3)
```solidity
library FundingLib {
    function skew(uint256 oiLong, uint256 oiShort) internal pure returns (int256 sWad);      // G1
    function premiumRate(int256 sWad, MarketParams memory p, uint256 anchorWad)
        internal pure returns (int256 piWad);                                                // G2
    function fundingDelta(int256 piWad, uint64 dt) internal pure returns (int256 cumDeltaWad);// G3
}
```
Tests: **W1** (skew bounds incl. zero-OI), **W2** (π clamps; sign flips when shorts crowded),
**W3** (cumulative funding delta over an interval).

### 7.2 `SettlementLib` - (G4, G8)
```solidity
library SettlementLib {
    function settlePnl(bool isLong, uint256 N, uint256 R_wad) internal pure returns (int256);   // G4
    function cappedPayout(uint256 N, uint256 R_wad, uint256 capFracWad)
        internal pure returns (uint256 longPayout, uint256 overflow);                            // G8
}
```
Tests: **W4** (long +N·R, short −N·R), **W5** (cap binds; overflow computed).

### 7.3 `MarginLib` - (G5-G7)
```solidity
library MarginLib {
    function equity(uint256 collateral, int256 realizedPnl, int256 unrealizedWad)
        internal pure returns (int256);                                                  // G5
    function marginRatio(int256 equityWad, uint256 N) internal pure returns (uint256);   // G5
    function liquidatable(uint256 mWad, uint256 mmWad) internal pure returns (bool);      // G6
    function maxNotional(uint256 collateral, uint256 maxLevWad) internal pure returns (uint256); // G7
}
```
Tests: **W6** (equity incl. negative PnL), **W7** (liq threshold boundary), **W8** (leverage cap).

### 7.4 `PositionLib`
Position PnL accumulation, funding-owed from cumulative indices, close-out equity. Tests:
**W9** (funding owed via cumulative index matches G3 sum), **W10** (close returns correct equity).

---

## 8. `BackstopVault` - "be the house" (G9)

### 8.1 `IBackstopVault` - FROZEN (ERC-4626-shaped)
```solidity
interface IBackstopVault {
    function deposit(uint256 assets, address receiver) external returns (uint256 shares);
    function redeem(uint256 shares, address receiver, address owner) external returns (uint256 assets);
    function totalAssets() external view returns (uint256);   // includes residual MTM
    function sharePrice() external view returns (uint256);    // (G9)
    // market-only hooks:
    function coverShortfall(uint256 amount) external returns (uint256 covered); // onlyMarket
    function takeResidual(int256 residualPnlWad) external;                       // onlyMarket
}
```
The vault's `totalAssets` marks in its residual exposure so `sharePrice` reflects live risk.
`onlyMarket` functions are callable solely by the paired `ILPerpMarket`. Tests: **W11** (deposit/
redeem share math), **W12** (shortfall coverage reduces assets; share price drops). Invariant
**J-solvency** below.

---

## 9. `AutoHedgeHook` - the v4 hook (hook requirement + the killer UX)

A v4 hook that makes LPing IL-neutral with zero extra clicks. Permissions:
`afterAddLiquidity`, `afterRemoveLiquidity`, and `afterInitialize` (to bind the market). All
other flags false.

```solidity
contract AutoHedgeHook is BaseHook {
    ILPerpMarket public immutable market;       // the IL perp for this pool
    IDivergenceIndex public immutable idx;       // same pool's index
    mapping(bytes32 lpKey => uint256 positionId) public hedgeOf; // per (owner,pool,range)

    // afterAddLiquidity: size hedge = value of liquidity just added (quote terms, at idx ref
    //   price); open/extend a LONG-IL position of that notional, funded from a user-preposted
    //   collateral budget or a pulled allowance. Store positionId in hedgeOf.
    // afterRemoveLiquidity: proportionally reduce/close the LONG-IL hedge; return freed collateral.
}
```
Design notes:
- The hook **opts in**: LPs set an allowance / collateral budget for auto-hedging; the hook
  never pulls funds the LP didn't authorize (and per the action rules, hedge sizing is bounded
  by that pre-authorized budget - no surprise leverage).
- Sizing uses the index's reference price (idea-1 `IDivergenceIndex`) to value the added
  liquidity in quote terms → `notional`.
- This is genuinely a hook (acts in the liquidity lifecycle) **and** the flashiest line in the
  pitch: *"Add liquidity on Uniswap and you're automatically hedged against impermanent loss."*
Tests: **AutoHedgeHook.t** - add liquidity ⇒ a long position of matching notional exists; remove
⇒ it closes; the combined pool+hedge P&L over a price move is ≈ flat (the integration hero, W-HERO).

---

## 10. Frontend - the flashy real-time dashboard (Layer D)

**Stack:** Vite + TypeScript, `wagmi`/`viem` for chain reads + event subscriptions,
`@tanstack/react-query` for polling/caching, Recharts (or visx) for charts, Tailwind for styling.
Read the idea-1 `frontend-design` skill conventions for visual polish before building.

**Data sources (all on-chain events + views - no backend needed):**
- idea-1 `IndexUpdated`, `DivergenceUpdated`, `EpochFinalized`
- idea-2 `PositionOpened/Closed`, `FundingAccrued`, `EpochSettled`, `Liquidation`, vault `Deposit/Redeem`
- views: `premiumRate()`, `skew()`, `openInterest()`, `marginRatio()`, `sharePrice()`,
  `getDivergence()`, `getIndexBps()`.

**The five screens / panels (the demo is driven by these):**

1. **HERO - "Your IL, neutralized."** A single time-series chart with three lines: the LP's
   **pool P&L** (sinks as IL accrues, red), the **hedge P&L** (rises, green), and the **net**
   (a near-flat line, bold). As the operator pushes the price on the fork, the red and green
   diverge and the net stays flat. This is the screenshot that wins the room. Animate the net
   line glowing when |net| < epsilon.
2. **Funding gauge & skew.** A radial gauge for `premiumRate()` (the live price of IL protection)
   and a skew bar (longs vs shorts). When hedgers pile in during the demo, the gauge ticks up -
   *visible price discovery.*
3. **Position cards.** Long & short cards with notional, collateral, live `marginRatio()` as a
   colored bar (green→amber→red), realized + unrealized PnL, funding accrued. A short card driven
   toward liquidation goes amber then red.
4. **Liquidation ticker.** A live feed/toast stream of `Liquidation` events - when the over-
   leveraged short blows up on an IL spike, a card flashes and a toast fires. Exciting, real.
5. **Backstop vault & cross-chain.** Vault APY / `sharePrice()` sparkline; and a **cross-chain
   settlement animation**: a mainnet LP's hedge settling via the Reactive callback on the L2 -
   show the event hop from chain A to chain B with an animated arc (the Reactive sponsor flex).

**Build priority:** Panel 1 (HERO) first and standalone - it can demo against `MockDivergenceIndex`
before the full stack is live. Panels 2-5 layer on. The frontend agent owns this in parallel with
contracts, reading only the FROZEN ABIs.

---

## 11. Reactive automation (Layer C - your RC strength; specify event/callback shapes only)

| RSC | Watches | Triggers (callback) |
|---|---|---|
| `SettlementRSC` | idea-1 `EpochFinalized(epochId)` | `ILPerpMarket.settleEpoch(epochId)` - settle the instant the index finalizes an epoch |
| `FundingRSC` | a time/interval cadence (or block cron) | `ILPerpMarket.accrueFunding()` |
| `LiquidationRSC` | `DivergenceUpdated` / price moves / margin telemetry events | `ILPerpMarket.liquidate(positionId)` for under-margin positions |
| `CrossChainSettleRSC` | idea-1 `EpochFinalized` on chain A | settle a hedger's position on chain B (cross-chain IL settlement - the headline cross-chain demo) |

The hook/market emit enough telemetry (margin warnings, epoch boundaries) for the watchers. RSC
internals follow Reactive templates (Workshop 7); only the event subscribed and the callback
invoked are specified here. **This is the load-bearing partner integration - README must point to
these files + lines.**

---

## 12. Events & errors (stable names for tests + dashboard)
```solidity
// events
event PositionOpened(uint256 indexed id, address indexed owner, bool isLong, uint256 notional, uint256 collateral);
event PositionClosed(uint256 indexed id, int256 finalEquity);
event FundingAccrued(int256 premiumRateWad, int256 skewWad);
event EpochSettled(uint256 indexed epochId, uint256 realizedFractionWad, uint256 longPayout, uint256 fromVault);
event Liquidation(uint256 indexed id, address indexed liquidator, uint256 bonus, uint256 shortfallToVault);
event AutoHedgeOpened(bytes32 indexed lpKey, uint256 indexed positionId, uint256 notional);
event AutoHedgeClosed(bytes32 indexed lpKey, uint256 indexed positionId, uint256 returned);
// errors
error LeverageTooHigh();           // (G7)
error PositionHealthy();           // liquidate() on a safe position
error EpochNotFinalized(uint256);  // settle before idea-1 finalized
error EpochAlreadySettled(uint256);
error OnlyMarket();                // vault auth
error HedgeBudgetExceeded();       // AutoHedgeHook authorization bound
```

---

## 13. Test-harness spec (tester's targets)

- **`MockDivergenceIndex.sol`** - implements idea-1 `IDivergenceIndex`; lets the tester set
  `realizedFraction[epoch]`, `currentEpoch`, `divergence`, `indexBpsEMA` directly. Decouples
  idea-2 tests from idea-1 internals (and unblocks the frontend HERO panel early).
- **`PriceScenario.sol`** - scripts a deterministic price path + the corresponding realized-IL
  fractions, so `HedgeCancels.t` can assert the net P&L stays within epsilon across the path.
- **`PoolFixture.sol`** - v4 `Deployers` wrapper deploying a pool + `AutoHedgeHook` + market +
  vault + mock index, with `addLiquidity/removeLiquidity/swap/warp` helpers.

**Hero integration test `HedgeCancels.t` (W-HERO):** add LP liquidity (auto-hedge opens), run the
price scenario producing known IL, settle each epoch against the mock index, assert
`|poolPnL + hedgePnL| ≤ epsilon · notional` across the whole path. This is idea-2's V14-equivalent
- the proof the product works, and the basis of the HERO panel.

**Solvency invariants `J1-J8` (fuzz):** for random sequences of open/close/swap/settle/liquidate/
deposit/redeem -
J1 Σ(all position equity) + vault assets == total collateral deposited − fees paid (conservation);
J2 a position can never withdraw more than its equity; J3 `settleEpoch` is idempotent per epoch;
J4 funding is zero-sum across longs+shorts+vault each interval; J5 a liquidated position's
shortfall is fully covered by collateral+bonus+vault (or socialized, flagged); J6 vault sharePrice
never increases on a pure loss-coverage event; J7 payout cap (G8) is never exceeded; J8 no
interaction reverts on `OI==0` / empty book / `V==0`.

---

## 14. Phase-0 "interface-complete" exit
All files in §3 exist and compile with empty/reverting bodies; every FROZEN signature
(§6.1, §7, §8.1, §9, §12) present; `MarketParams` + demo/prod constants exist;
`MockDivergenceIndex` + `PoolFixture` deploy a full stack (hook+market+vault+mock index). From
here the contract agents, the tester, and the frontend agent all proceed in parallel against
frozen ABIs.
