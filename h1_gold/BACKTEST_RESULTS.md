# Gold H1 — Backtest Results
**Data:** `data/GOLD_H1_90d.json` — 1,417 H1 bars, 2026-01-07 to 2026-04-07  
**Lot:** 0.01 | **SL:** 400pts=$4.00 | **TP:** 1000pts=$10.00 | **R:R 1:2.5**  
**Spread:** 40pts deducted per trade (Deriv XAUUSD typical spread)

---

## Round 1 — All Strategies (12 variants)

| Strategy | Trades | WR% | PF | P&L (3m) | Monthly |
|---|---|---|---|---|---|
| **Asian Range Breakout** | 45 | 11.1% | 1.68 | **$260** | **$87** |
| **Confluence 4/6 \| All hours** | 512 | 22.1% | 1.30 | **$253** | **$84** |
| **PDH/PDL Bounce+Break \| All hours** | 103 | 33.0% | 2.56 | **$199** | **$66** |
| Confluence 5/6 \| All hours | 292 | 23.6% | 1.38 | $181 | $60 |
| H4 Trend + H1 Entry \| All hours | 253 | 24.1% | 1.37 | $157 | $52 |
| Confluence 4/6 \| 06-20h | 359 | 21.2% | 1.25 | $144 | $48 |
| H4 Trend + H1 Entry \| 06-20h | 181 | 23.8% | 1.33 | $102 | $34 |
| PDH/PDL Bounce+Break \| 07-17h | 50 | 24.0% | 2.44 | $68 | $23 |
| OB Rejection + H4 Filter | 4-8 | 25% | 1.3-1.85 | ~$5 | — |
| RSI Pullback in Trend | 20 | 10.0% | 0.71 | -$8 | LOSER |
| BB Reversal | 44 | 9.1% | 0.44 | -$50 | LOSER |

**Scaling (Confluence 4/6, 0.01 lot):**
| Lot | 3M P&L | Monthly |
|---|---|---|
| 0.05 | $1,266 | $422 |
| 0.10 | $2,532 | $844 |
| 0.50 | $12,660 | $4,220 |
| 1.00 | $25,320 | $8,440 |

---

## Strategy Descriptions

### S1 — Asian Range Breakout ★ BEST P&L
**Entry logic:**
1. Define Asian session range: 00:00–05:59 UTC (high and low of all H1 bars in that window)
2. Wait for London open: 07:00 UTC onwards
3. When price closes a H1 bar above range high → BUY
4. When price closes a H1 bar below range low → SELL
5. Minimum range width: 150pts (skip if range too tight)
6. One trade per day only

**TP/SL:** Variable — TP = 2× Asian range, SL = 0.5× Asian range  
**Note:** Low trade count (45 trades/3m = 15/month). Variable SL means P&L per trade varies.  
**Best hours:** 11h, 12h (range closes then breaks)  
**EA file:** `EAs/AsianBreakout_H1_EA.mq5`

### S2 — Confluence 4/6 ★ HIGHEST TRADE VOLUME
**Entry logic:** Score 6 factors, need 4+:
1. Close > EMA21
2. Close > EMA50
3. MACD histogram > 0 (bullish momentum)
4. RSI < 60 (buy) / RSI > 40 (sell) — not overbought/oversold
5. Body ratio ≥ 0.45 (pressure candle)
6. Bar range > ATR(14) × 0.7 (momentum bar)

**Best hours:** 3h (PF 2.84), 5h (PF 2.55), 9h (PF 2.95), 16h (PF 2.85)  
**Worst hours:** 12h (0 wins!), 2h, 10h, 14h, 17h, 22h, 23h  
**Block in EA:** Hours 2, 10, 12, 14, 17, 22, 23  
**EA file:** `EAs/Confluence_H1_EA.mq5`

### S3 — PDH/PDL Bounce + Breakout ★ BEST PROFIT FACTOR (2.56)
**Entry logic:** Previous day's High and Low act as institutional levels.
- **Breakout:** Close beyond PDH/PDL with body ratio ≥ 0.50 → trade continuation
- **Bounce:** Price comes within 80pts of PDH or PDL, then reversal candle closes back → counter-trend

**Best hours:** 0h (PF 72!), 6h (PF 72), 18h (PF 24), 21h (PF 48)  
**Worst hours:** 7h, 9h, 10h, 11h, 14h, 15h, 19h, 22h, 23h  
**EA file:** `EAs/PDHL_H1_EA.mq5`

### Notes on H1 vs M30
| Factor | M30 | H1 |
|---|---|---|
| Best P&L | $638 (Confluence) | $260 (Asian Breakout) |
| With spread | ~$370 est | $260 (already included) |
| Trade count | ~296/month | ~170/month |
| Spread impact | 40pts / 500pt TP = 8% | 40pts / 1000pt TP = 4% |
| Signal quality | Good | Best |
| OB Rejection | 17-29 trades | 4-8 trades (too few) |

M30 Confluence wins on raw P&L. H1 PDH/PDL has better PF. **Best approach: run M30 Confluence + H1 PDH/PDL together.**

---

## Hourly Winners/Losers — Confluence 4/6 H1

| Hour | P&L | Action |
|---|---|---|
| 3h | +$56 | KEEP |
| 9h | +$44 | KEEP |
| 16h | +$44 | KEEP |
| 5h | +$29 | KEEP |
| 12h | -$66 | BLOCK ← WORST |
| 2h | -$16 | BLOCK |
| 14h | -$16 | BLOCK |
| 10h | -$12 | BLOCK |
| 17h | -$3 | BLOCK |
| 22h | -$16 | BLOCK |
| 23h | -$9 | BLOCK |

---

*Last updated: 2026-04-07*
