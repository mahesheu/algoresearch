# Volatility 25 (1s) M30 — Backtest Results
**Symbol:** `1HZ25V` | **Timeframe:** M30 | **Data:** 8,651 bars (6 months, 24/7)  
**Period:** 2025-10-09 → 2026-04-07  
**Lot:** 0.01 | **SL:** ~2.5× ATR | **TP:** ~5× ATR | **R:R 1:2** | **Spread:** 233pts deducted

---

## Round 1 — 90 Days (4,331 bars) — Strategy Scan

| Strategy | Trades | WR% | PF | P&L |
|---|---|---|---|---|
| Liquidity Sweep (raw) | 13 | 53.8% | 2.53 | $376 |
| OB Rejection | 1–14 | 7% | 0.14 | -$552 |
| Confluence 4/6 | 305 | 23% | 0.71 | -$3,329 |

**Finding:** OB Rejection and trend-following fail on synthetic. Deriv's algorithm doesn't respect institutional levels.

---

## Round 2 — 180 Days (8,651 bars) — Mean Reversion

| Strategy | Trades | WR% | PF | P&L (6m) | Monthly |
|---|---|---|---|---|---|
| **BB Reversal \| 20p 2.0x** | 163 | 39.9% | 1.25 | **$1,406** | **$234** |
| **BB Reversal \| 2.0x tight** | 166 | 34.3% | 1.20 | **$1,004** | **$167** |
| **RSI + BB Combo \| p7 ob75/os25** | 98 | 38.8% | 1.21 | **$726** | **$121** |
| Liquidity Sweep | 33 | 42.4% | 1.78 | $528 | $88 |
| RSI + BB Combo \| p14 ob70/os30 | 57 | 40.4% | 1.25 | $486 | $81 |
| BB Reversal \| 2.5x | 70 | 35.7% | 1.04 | $103 | $17 |
| StochRSI Reversal | 191 | 34.6% | 0.99 | -$51 | LOSER |
| RSI Reversal alone | 146–191 | 32–33% | 0.89–0.96 | -$292 to -$861 | LOSER |

---

## Strategy Descriptions

### S1 — BB Reversal ★ BEST STRATEGY
**Concept:** Bollinger Band extreme touch + reversal candle. V25 volatility is bounded by design (25% annualized), so price that wicks outside the 2σ band and closes back inside tends to revert.

**Entry logic:**
- **BUY:** Bar wicks below lower BB (20, 2.0σ) → closes back above it + bullish body ratio ≥ 0.35
- **SELL:** Bar wicks above upper BB (20, 2.0σ) → closes back below it + bearish body ratio ≥ 0.35

**SL/TP:** ATR-based (dynamic)
- SL = entry ± 2.5 × ATR(14)
- TP = entry ± 5.0 × ATR(14)
- No fixed points — adapts to changing volatility

**Parameters:** BB(20, 2.0) | ATR(14) | body ≥ 0.35 | cooldown 2 bars | max 1 open
**EA file:** `EAs/BB_Reversal_V25_EA.mq5` | Magic: 801001

### S2 — RSI + BB Combo ★ CLEANER SIGNALS
**Concept:** Both RSI extreme exit AND BB band touch must fire simultaneously. Fewer trades but higher quality.

**Entry logic:**
- **BUY:** Previous RSI(7) < 25 → current RSI > 25 (exits oversold) AND bar also wicked below lower BB → bullish body
- **SELL:** Previous RSI(7) > 75 → current RSI < 75 (exits overbought) AND bar also wicked above upper BB → bearish body

**Parameters:** RSI(7) ob75/os25 | BB(20, 2.0) | ATR(14) | body ≥ 0.35 | cooldown 2 bars
**EA file:** `EAs/RSI_BB_Combo_V25_EA.mq5` | Magic: 802002

---

## Why OB Rejection Fails on Deriv Synthetic

| Factor | Real Market (Gold) | Deriv V25 Synthetic |
|---|---|---|
| Price driver | Supply/demand, institutions | Algorithm (random walk) |
| OB validity | Institutions defend positions | No one defending — algorithm ignores |
| Trend behaviour | Real trends from news/flows | Bounded 25% volatility — can't trend forever |
| Best strategy | Momentum + trend | Mean-reversion (BB, RSI extreme) |
| OB 6m result | PF 2.5+ | PF 0.14 (loser) |

**User insight confirmed:** "In 1 hour OB used to work but when coming to more volume it fails — maybe Deriv make them fail." Yes — H1 OB had only 4-8 trades (statistically meaningless). At M30 with 14+ trades, the true edge is revealed: OBs have no edge on synthetic indices.

---

## V25 1s Price Notes
- Price scale: ~700,000–900,000 (completely different from Gold's ~3,000)
- Avg M30 ATR: ~2,331 price units
- Max ever spike: 3.0× ATR (very bounded, no blowout risk)
- Spread: ~233 price units (~10% of ATR) — deducted in backtest
- Contract size in MT5: verify before live trading (P&L scaling depends on Deriv's lot spec)

---

*Last updated: 2026-04-07*
