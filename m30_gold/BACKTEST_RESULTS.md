# Gold M30 — Backtest Results
**Data:** `data/GOLD_M30_90d.json` — 2,833 M30 bars, 2026-01-07 to 2026-04-07  
**Lot:** 0.01 | **SL:** 200pts=$2.00 | **TP:** 500pts=$5.00 | **R:R 1:2.5**  
**Point size:** 0.01 (XAUUSD, Deriv)

---

## Round 1 — All Strategies (13 variants)

| Strategy | Trades | WR% | PF | P&L (3m) | Monthly |
|---|---|---|---|---|---|
| **Confluence 4/6 \| Block 10-12h** | 889 | 25.9% | 2.25 | **$638** | **$213** |
| Confluence 4/6 \| All hours | 1013 | 24.3% | 2.02 | $622 | $207 |
| Confluence 5/6 \| All hours | 585 | 24.4% | 2.03 | $363 | $121 |
| H4 Trend + M30 Entry | 466 | 25.1% | 2.00 | $293 | $98 |
| Asian Range Breakout | 48 | 10.4% | 1.54 | $169 | $56 |
| PDH/PDL Bounce+Break \| All hours | 161 | 29.2% | 2.67 | $147 | $49 |
| RSI Pullback (ob60/os40) | 112 | 25.9% | 2.50 | $87 | $29 |
| RSI Pullback in Trend | 65 | 29.2% | 4.32 | $73 | $24 |
| PDH/PDL Bounce+Break \| 07-17h | 86 | 25.6% | 2.04 | $56 | $19 |
| OB Rejection + H4 Filt \| 07-20h | 17 | 29.4% | 4.17 | $19 | $6 |
| OB Rejection \| All hours | 29 | 20.7% | 2.50 | $18 | $6 |
| BB Reversal | 108 | 19.4% | 1.69 | $43 | $14 |
| OB Rejection + H4 Filt \| All hours | 12 | 16.7% | 2.50 | $6 | $2 |
| Liquidity Sweep (capped 200pt) | 0 | — | — | $0 | — |
| EMA 21/50 Crossover | 22 | 13.6% | 0.94 | $-1 | — |

**Scaling (Confluence 4/6 blocked):**
| Lot | 3M P&L | Monthly |
|---|---|---|
| 0.05 | $3,190 | $1,063 |
| 0.10 | $6,380 | $2,127 |
| 0.50 | $31,900 | $10,633 |

---

## Strategy Descriptions

### S1 — Confluence 4/6 ★ BEST M30 STRATEGY
**Entry logic:** Score 6 factors, need 4+:
1. Close > EMA21
2. Close > EMA50
3. MACD histogram > 0
4. RSI < 60 (buy) / RSI > 40 (sell)
5. Bullish/bearish body ratio ≥ 0.45
6. Bar range > ATR × 0.7 (momentum)

**Best config:**
- Block hours 10, 11, 12 UTC (NY morning open — choppy, range-bound)
- SL: 200pts, TP: 500pts, R:R 1:2.5
- max_open: 2, cooldown_bars: 1

**Why hours 10-12 are bad:** The 10-12 UTC window is NY pre-market overlap with London close — Gold becomes choppy and mean-reverting, breaking trend signals.

**EA file:** `EAs/Confluence_M30_EA.mq5`

### S2 — H4 Trend + M30 Entry
**Entry logic:** H4 EMA21 determines trend direction. Within trend, look for M30 EMA21 alignment + bullish/bearish body ≥ 0.45 + range > ATR × 0.6.  
**Losing hours:** 2h, 7h, 10h, 22h  
**Use case:** Good secondary filter — confirms bigger trend before M30 entry.

### S3 — PDH/PDL Bounce + Breakout
**Entry logic:** Both bounce (within 50pts of PDH/PDL + reversal) and breakout (close beyond level). Body ratio ≥ 0.50.  
**Best on:** Tue/Wed (Mon often flat, Thu volatile).  
**Note:** 29.2% WR but low trade count — statistical confidence lower.

### S4 — Asian Range Breakout
**Entry logic:** Define 00:00–05:59 UTC range. Trade breakout after 07:00 UTC (London open). TP = 1.5× Asian range, SL = 0.4× range.  
**Variable SL/TP** — uses range-based sizing. Low trade count (48 trades).

### S5 — RSI Pullback in Trend
**Entry logic:** Close vs EMA50 for trend. RSI exits oversold (< 35 → rising) for buy; RSI exits overbought (> 65 → falling) for sell. Confirmation: bullish body + body ratio ≥ 0.40.  
**Best PF:** 4.32 (tight RSI thresholds) — fewer trades but cleaner signals.

### S6 — OB Rejection (Order Block)
**Concept (ICT/SMC):** The last opposite-color candle before a strong impulse move becomes the "Order Block." When price retraces into that OB zone, trade the rejection.  
**Logic:**
1. Scan back 20 bars for an impulse move ≥ ATR × 1.5
2. The bar just before the impulse is the OB candle
3. OB zone = [low, high] of that candle
4. Price must have left the zone, then returned
5. Current bar must be a reversal candle inside the zone

**Result:** Low trade count (17-29 trades) — OBs are rare on M30. Good PF (2.5-4.17) but needs more data to confirm.  
**Best variant:** OB + H4 Filter, 07-20h session — PF 4.17

### S7 — Liquidity Sweep (Capped)
**Result:** 0 trades — the `max_wick_pts=200` cap combined with M30's naturally large ATR means no sweeps qualify. M30 Gold bars average ~400-600pt ATR, so 200pt sweeps are below minimum threshold. **Verdict: Not viable on M30.**

---

## Hourly Analysis — Confluence 4/6 (All hours vs Blocked)

| Hour | All Hours P&L | Notes |
|---|---|---|
| 01h | $48 | London open — strong |
| 03h | $47 | Asian late — good |
| 15h | $81 | NY mid-session — BEST |
| 13h | $38 | NY open prep |
| 10h | -$4 | BLOCK — London/NY overlap chop |
| 11h | -$3 | BLOCK — continuation of chop |
| 12h | -$13 | BLOCK — WORST hour |

**Fix:** Remove hours 10, 11, 12 → WR improves from 24.3% → 25.9%, PF 2.02 → 2.25, P&L $622 → $638.

---

## Notes on M30 vs M10

| Factor | M10 | M30 |
|---|---|---|
| Noise | High | Lower |
| Best strategy | H1 Trend + M10 ($183) | Confluence 4/6 ($638) |
| Trade count | ~333/month | ~296/month |
| SL | 150pts | 200pts |
| TP | 400pts | 500pts |
| OB Rejection | N/A | Low trades, good PF |
| Liquidity Sweep | Failed (variable SL) | Failed (ATR too big for cap) |

M30 Confluence 4/6 produces **3.5× more P&L than best M10 strategy** with similar trade frequency.

---

*Last updated: 2026-04-07*
