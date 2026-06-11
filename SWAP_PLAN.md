# DivergenceSwap - Build Plan (PLAN.md)

**Reads with:** idea-2 `SPECS.md` (this project's interfaces + `(G#)` math + frontend spec) and,
by reference, the idea-1 docs (we consume `IDivergenceIndex.getEpochLossFraction`).

**Goal:** ship **DivergenceSwap** - a perpetual swap on impermanent loss, settled against the
DivergenceIndex - with an **Auto-Hedge Hook** (add liquidity → auto-hedged) and a **flashy
real-time dashboard** whose hero shot is an LP's pool-loss and hedge-gain lines visibly canceling
to a flat net. Win on **Original Idea (30%)** (trading IL itself, a 0-match primitive) and
**Unique Execution (25%)** (funding-rate market + backstop vault + liquidations + one-click hook
+ cross-chain settlement + a genuinely live UI).

> **Strategic note:** idea 2 is the *amplifier* of idea 1. The two together tell one story -
> idea 1 measures IL, idea 2 lets you trade it. Demo them as a pair: the index is the
> thermometer, DivergenceSwap is the market built on it. That pairing is what makes the whole
> submission hard to beat on novelty.

---

## 0. The multi-agent operating model

You now have several people/agents. Split by module so they run in parallel behind the FROZEN
ABIs (idea-2 SPECS §6-§9, §12). The interface signatures are the synchronization contract.

| Role | Agent(s) | Owns | Must NOT do |
|---|---|---|---|
| **Architect** | Opus | All three docs; the `(G#)` math; ABI freeze; Decision Log; failure adjudication | Hand-write every contract (delegate) |
| **Engine impl** | Sonnet-A | `ILPerpMarket`, `FundingLib`, `SettlementLib`, `PositionLib`, `IndexConsumer` | Change FROZEN ABIs unilaterally; re-implement index math |
| **Risk impl** | Sonnet-B | `MarginLib`, liquidation path, `BackstopVault` | Weaken solvency invariants to pass |
| **Hook impl** | Sonnet-C | `AutoHedgeHook`, deploy/mining scripts, pool wiring | Pull user funds beyond the authorized hedge budget |
| **Reactive impl** | Sonnet-D / you | the four RSCs (Layer C) - your RC strength | - |
| **Frontend** | Frontend-agent | `frontend/**` dashboard (Layer D) | Block on contracts - works off FROZEN ABIs + `MockDivergenceIndex` |
| **Tester** | Gemini | `test/**`: `(W#)` vectors, `J#` invariants, the W-HERO integration, harness | Edit `src/**` to pass a test; soften an assertion |

**The loop:** Opus freezes ABIs → Gemini writes RED tests per `(W#)`/`J#` → the relevant Sonnet
agent drives to GREEN per `(G#)` → Gemini runs suite+fuzz, reports `(W#)→PASS/FAIL` with
actual-vs-expected → spec-implicating failures escalate to Opus (fix impl / fix test / amend doc
+ log). Sonnet and Gemini never renegotiate a spec between themselves.

**Paste-guard for all agents:** *"DivergenceSwap settles against idea-1's
`getEpochLossFraction(epoch)`; never re-derive IL here. The economics are a swap: long pays
premium (funding, G2/G3) and receives realized IL (settlement, G4). Keep that sign convention."*

---

## 1. Critical path (the hero-demo spine - protect it)

```
FundingLib(W1-W3) ─► SettlementLib(W4,W5) ─► MarginLib(W6-W8) ─► ILPerpMarket assembly
   ─► IndexConsumer + MockDivergenceIndex ─► settleEpoch + accrueFunding wired
   ─► AutoHedgeHook(add/remove) ─► ★ HedgeCancels W-HERO ★ ─► HERO dashboard panel ─► DEMO
```

If time collapses, **a single-chain market + auto-hedge hook + W-HERO green + the HERO panel** is
a complete, winning-grade entry. The backstop vault, liquidations, cross-chain settlement, and
panels 2-5 are amplifiers - cut from the tail, never the spine.

---

## 2. Parallelization map (what runs concurrently after Phase 0)

Once Phase 0 (ABI freeze + skeleton + `MockDivergenceIndex` + `PoolFixture`) is green, these
tracks run **in parallel**:

- **Track 1 (Engine):** Sonnet-A → libs → market core → settlement/funding. *Gates W-HERO.*
- **Track 2 (Risk):** Sonnet-B → MarginLib → liquidation → BackstopVault. *Gates liquidation +
  vault demos + J-solvency.*
- **Track 3 (Hook):** Sonnet-C → AutoHedgeHook against the (frozen) `IILPerpMarket`. *Gates the
  one-click UX + W-HERO integration.*
- **Track 4 (Reactive):** Sonnet-D/you → RSCs against frozen events/callbacks. *Gates automation
  + cross-chain.*
- **Track 5 (Frontend):** Frontend-agent → HERO panel first (against `MockDivergenceIndex`), then
  panels 2-5. *Runs entirely in parallel; only needs ABIs.*
- **Track 6 (Tests):** Gemini → unit `(W#)` per library as each lands, then integration + fuzz.

Sync points: (a) Phase 0 freeze; (b) "market core green" lets Track 3 integrate; (c) "W-HERO
green" lets Track 5 swap the mock for the real market; (d) pre-demo integration freeze.

---

## 3. Phased plan (owner · deliverable · Definition of Done = tests green)

### Phase 0 - ABI freeze & full-stack skeleton · Opus → all
Create every file (SPECS §3) with empty bodies; all FROZEN signatures compile; `MarketParams` +
demo/prod constants; `MockDivergenceIndex` + `PoolFixture` deploy hook+market+vault+mock-index.
**DoD:** `forge build` green; fixture deploy test green; SPECS §14 checklist ticked. *Unlocks all
tracks.*

### Phase 1 - Pricing & settlement libs · Sonnet-A + Gemini
`FundingLib`, `SettlementLib`. **DoD:** **W1-W5** green (skew/zero-OI, π clamp+sign-flip, funding
delta, long/short settlement, payout cap).

### Phase 2 - Margin & risk libs · Sonnet-B + Gemini
`MarginLib`, `PositionLib`. **DoD:** **W6-W10** green (equity w/ negative PnL, liq boundary,
leverage cap, funding-owed via cumulative index, close-out equity).

### Phase 3 - Market assembly · Sonnet-A + Gemini
Wire libs into `ILPerpMarket`: open/close/collateral, `accrueFunding` (cumulative index),
`settleEpoch` (idempotent, reads `IndexConsumer`/mock), ERC-6909 positions.
**DoD:** open→accrue→settle→close lifecycle test green against `MockDivergenceIndex`; a long and a
short settle to the correct basis P&L (G4 worked example reproduced on-chain).

### Phase 4 - Auto-Hedge Hook · Sonnet-C + Gemini
`AutoHedgeHook.afterAddLiquidity` opens a notional-matched long; `afterRemoveLiquidity` closes
proportionally; budget-bounded authorization. **DoD:** add⇒long of matching notional exists;
remove⇒closes; **★ W-HERO ★** green: `|poolPnL + hedgePnL| ≤ epsilon·N` across the price
scenario. *This is the milestone that proves the product.*

### Phase 5 - HERO dashboard panel · Frontend-agent (parallel; finalize here)
Panel 1 live: three-line pool/hedge/net chart, net glows when flat. Wired first to
`MockDivergenceIndex`, then to the real market once W-HERO is green. **DoD:** pushing price on a
local fork visibly diverges red/green and holds net flat on screen.

### Phase 6 - Backstop vault & liquidations · Sonnet-B + Gemini
`BackstopVault` (4626 share math, residual MTM, shortfall coverage); `liquidate` path + bonus.
**DoD:** **W11, W12** green; liquidation integration test (under-margin short gets liquidated,
bonus paid, shortfall routed to vault); **J1-J8 solvency** invariants green under ≥512 fuzz runs.

### Phase 7 - Reactive automation & cross-chain · Sonnet-D/you + Gemini
`SettlementRSC` (settle on idea-1 `EpochFinalized`), `FundingRSC`, `LiquidationRSC`,
`CrossChainSettleRSC`. **DoD:** settlement fires automatically on epoch finalize; a cross-chain
(or mocked multi-chain) test settles a hedge on chain B from chain A's finalize. README points to
RSC files+lines (partner-prize requirement).

### Phase 8 - Dashboard panels 2-5 · Frontend-agent
Funding gauge + skew, position/margin cards, liquidation ticker, vault APY + cross-chain arc.
**DoD:** each panel renders live from on-chain events on the demo fork; liquidation toast fires on
the Phase-6 liquidation; cross-chain arc animates on the Phase-7 settle.

### Phase 9 - Integration freeze, demo, README, video · you + Opus
End-to-end rehearsal of the storyboard (§5); README with partner pointers; record ≤5-min
**human-voice** demo. **DoD:** §6 submission checklist fully ticked.

---

## 4. Cadence (compress/expand to the real window)

- **D1-2:** Phase 0 freeze + skeleton; frontend-agent starts HERO against the mock immediately.
- **D3-5:** Phases 1-2 (libs, all tracks parallel). Progress Update 1: "libs green, W1-W10."
- **D6-8:** Phases 3-4 → **W-HERO green** + HERO panel live (Phase 5). The "it works" moment.
- **D9-10:** Phase 6 (vault + liquidations + solvency fuzz).
- **D11-12:** Phase 7 (Reactive + cross-chain - your strength). Progress Update 2.
- **D13:** Phase 8 (panels 2-5) + storyboard rehearsal.
- **D14:** Phase 9 - record, README, submit with hours to spare for repo/branch/video-access checks.

---

## 5. The flashy demo storyboard (≤5 min, human voice - AI voice is penalized)

Two laptops or a split screen: **left = the dashboard**, **right = a terminal** running the fork
script that pushes prices and fires actions. Every beat is a visible UI reaction.

- **0:00-0:35 - The problem, made visceral.** Open on Panel 1 with just the LP's **pool P&L**
  line. Operator pushes ETH price on the fork; the red line sinks as IL accrues. "This is every
  LP, every day - bleeding to impermanent loss. Idea 1 measured it. Now we trade it."
- **0:35-1:30 - The one-click hedge (the hook).** LP adds liquidity; the **AutoHedgeHook** fires
  (toast: *Auto-hedge opened, notional $100k*). The **hedge P&L** (green) appears. Operator pushes
  price again: red sinks, green rises, and the **net line snaps flat and glows.** Hold on it.
  "Add liquidity, and you're hedged. The IL is gone - the LP just keeps the fees." *The money shot.*
- **1:30-2:15 - Price discovery (funding gauge).** Switch focus to Panel 2. Fire a few more
  hedgers; skew tilts long; the **premium gauge ticks up** live. "No fixed insurance premium - the
  market prices IL protection in real time. More demand, higher premium, more speculators drawn in."
- **2:15-3:05 - The other side & a liquidation (Panels 3-4).** Show a **short speculator** card
  collecting premium each funding tick (steady green). Then the operator spikes IL hard; the
  short's **margin bar goes amber→red**, `LiquidationRSC` fires, the **liquidation toast flashes**.
  "Speculators earn yield underwriting IL - and the system stays solvent: over-leveraged shorts get
  liquidated automatically, the backstop vault covers the rest."
- **3:05-3:50 - Be the house (vault).** Panel 5: the **BackstopVault APY** sparkline. "Don't want
  to pick a side? Deposit to the vault, become the house, earn the residual premium. Three yield
  products from one index."
- **3:50-4:40 - Cross-chain (the Reactive flex).** Mainnet LP, hedge settled on an L2: trigger
  chain A's epoch finalize; the **cross-chain arc animates** A→B as `CrossChainSettleRSC` settles
  the hedge on the other chain. "Spot liquidity on mainnet, hedge settled on an L2 - Reactive makes
  it keeperless and cross-chain."
- **4:40-5:00 - The pairing close.** Split to show idea-1's index and idea-2's market side by side.
  "DivergenceIndex is the thermometer. DivergenceSwap is the market built on it. Measure IL - then
  make it disappear." Cut at 5:00 sharp.

Pre-record a clean take of the HERO beat (0:35-1:30) as a fallback clip in case the live fork
misbehaves - never let the demo hinge on a single live tx.

---

## 6. Submission checklist (UHI binary qualifications)
- [ ] **Public repo**, correct branch pushed/linked. (idea-1 as a submodule, clearly separated.)
- [ ] **Demo video ≤5 min, human voice**, publicly accessible.
- [ ] **Valid v4 hook** - `AutoHedgeHook` (acts in the liquidity lifecycle), attached to a pool.
- [ ] **Newly written, workable code** this cohort.
- [ ] **README partner pointers** - Reactive Network (the four RSCs in `crosschain/`, file+line)
      and the IL-&-Yield theme. State no other partners. Don't list unbuilt integrations.
- [ ] **Tests OR frontend** - we ship both: full `(W#)`/`J#` suite *and* the live dashboard.
- [ ] **Originality** - no uncredited copied code.

README must contain: the swap-on-IL thesis (3 sentences), the architecture diagram, the
`(G#)` mechanism summary + the worked example, **exact Reactive file/line pointers**, how to run
`forge test` and reproduce **W-HERO**, how to run the dashboard, and the demo link.

---

## 7. Risk register

| Risk | Likelihood | Impact | Mitigation |
|---|---|---|---|
| Hedge doesn't actually cancel IL (sign/scale error in G3/G4) | Med | Fatal - the whole pitch | W-HERO as a hard gate; the worked example (G5.9) reproduced on-chain in Phase 3 before the hook |
| Solvency hole (payouts exceed collateral+vault) | Med | Fatal - insolvent demo | J1-J8 fuzz; payout cap (G8); vault shortfall path; socialization flagged not silent |
| Funding accounting drift (per-position vs cumulative) | Med | Wrong P&L | Use the cumulative-index pattern (SPECS §6.3); W9 asserts it equals the G3 sum |
| Liquidation/oracle latency on cross-chain | Med | Loses an amplifier | Cross-chain is Phase 7, off-spine; mock multi-chain for the video if live RC is flaky |
| Dependency on idea-1 not ready | Med | Blocks integration | `MockDivergenceIndex` decouples everything; real index only needed for the final combined demo |
| Frontend lags contracts | Med | Weak demo | Frontend builds against FROZEN ABIs + mock from Day 1; HERO panel first |
| Scope explosion (5 contracts + UI + RSCs) | High | Starves the spine | Strict track parallelization + phase gating; spine first, amplifiers tail |
| AutoHedgeHook pulls unauthorized funds | Low | Trust/safety failure | Budget-bounded authorization (SPECS §9); `HedgeBudgetExceeded`; tester asserts the bound |
| AI voice / >5 min video | Low | Score markdown / judges stop | Human voice; hard 5:00 cut; pre-recorded HERO fallback clip |

---

## 8. Decision Log (Opus-owned; append-only)

| # | Decision | Reason | Affects |
|---|---|---|---|
| E1 | Mechanism = perpetual swap on the index: long pays premium (funding), receives realized IL | Clean, rigorous IRS-style primitive; balances (G5.9) | All |
| E2 | Premium π = π_base + λ·skew, clamped, sign can flip | Self-balancing price discovery; attracts the scarce side | FundingLib |
| E3 | Settle on the **netted** book; vault takes residual | Gas-bounded; solves cold-start (always a counterparty) | Market, Vault |
| E4 | Funding via cumulative-index O(1) accounting | Standard perp pattern; avoids per-position loops | Market |
| E5 | Payout cap (G8) + vault shortfall + flagged socialization | Bounds unbounded IL vs finite collateral; keeps solvency | Settlement, Vault |
| E6 | The v4 hook = AutoHedgeHook on liquidity events | Satisfies hook requirement *and* is the flashiest UX | Hook |
| E7 | Consume idea-1 via a thin `IndexConsumer` + `MockDivergenceIndex` | Decouple tracks; never duplicate index math | Adapter, tests |
| E8 | Cross-chain & vault & liquidations are amplifiers (Phases 6-8) | Protect the W-HERO spine | Scope |

*(Open decisions for YOU - log answers here:)*
- **P1 - Settlement/collateral token?** USDC assumed. Confirm.
- **P2 - Demo params:** fundingInterval, epochSeconds (align with idea-1!), maxLeverage, mm, λ,
  π_base. Pick values that make on-screen P&L move fast and legibly on your fork.
- **P3 - Position id scheme:** even/odd ERC-6909 ids for long/short, vs one id + `isLong`. Decide,
  document in README.
- **P4 - Cross-chain demo:** live two-chain via Reactive, or mocked multi-chain for the video?
- **P5 - Auto-hedge collateral source:** pre-posted budget vs pulled allowance (within the bound).
- **P6 - Anchor π_base:** static, or derived from idea-1 `getIndexBps` EMA (deriveAnchorFromIndex)?

---

## 9. One-screen summary

DivergenceSwap turns the DivergenceIndex into a **market**: LPs go **long IL** (pay premium,
receive realized IL → market-neutral), speculators go **short IL** (earn premium, underwrite),
the **backstop vault** is the house, and the **Auto-Hedge Hook** makes it one click - *add
liquidity, get hedged.* Skew-based funding discovers the price; a payout cap + vault + liquidations
keep it solvent; Reactive settles it keeperless and cross-chain; and a live dashboard shows the
LP's loss and hedge **canceling to a flat line** - the shot that wins the room. **Three sources of
truth:** idea-2 SPECS = interfaces + `(G#)`, idea-1 docs = the index we settle against, this PLAN =
order, parallelization, and the storyboard. Protect the **W-HERO** spine; amplify with vault,
liquidations, cross-chain, and panels 2-5. Demo idea 1 + idea 2 as a pair - *measure IL, then make
it disappear.*
