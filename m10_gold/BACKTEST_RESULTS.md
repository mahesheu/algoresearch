# Gold M10 Strategy Backtest Results

## Setup
- **Symbol:** XAUUSD (frxXAUUSD on Deriv)
- **Timeframe:** M10 (10 minutes)
- **Data source:** Deriv WebSocket API
- **Data file:** `candle_data/GOLD_M10_90d.json` (8,497 candles)
- **Period:** 2026-01-07 → 2026-04-07 (90 days / 3 months)
- **Lot size:** 0.01 (base for all tests)
- **Point size:** 0.01 (XAUUSD)
- **Contract size:** 100 oz

---

## Common Config (Base)
| Parameter | Value |
|---|---|
| Max open trades | 2 |
| Cooldown bars | 1 |
| Breakeven trigger | 100 pts |
| Stop Loss | 150 pts ($1.50 per 0.01 lot) |
| Take Profit | 350 pts ($3.50 per 0.01 lot) |
| R:R | 1 : 2.33 |

---

## Strategy Descriptions

### S1 — Pressure Scalper
**Concept:** Detect raw buying or selling pressure on each candle using 4 structural factors.
No indicators — pure price action.

**Entry Logic:**
- Score buying and selling pressure separately (0–4)
- Enter in the direction with score ≥ threshold AND higher than opposite

**Factors (each = 1 point):**
1. **Body Ratio** — candle body > 55% of total range (strong directional close)
2. **Wick Dominance** — for buy: lower wick smaller than upper (buyers rejected lows). For sell: upper wick smaller (sellers rejected highs)
3. **ATR Range Surge** — bar range > 1.4x average range of last 20 bars (momentum bar)
4. **Consecutive Bars** — 2+ bars in same direction with strong bodies

**Exit:** Fixed SL (150 pts below entry) + Fixed TP (400 pts). Breakeven at 120 pts profit.

**Best params:** Score ≥ 3.0, hours 01 & 13 UTC

---

### S2 — EMA Pullback
**Concept:** Trade pullbacks to the 21 EMA in the direction of the trend.
Classic trend-following entry that catches continuation after minor retracements.

**Entry Logic:**
- Price must have pulled back to touch or come within 0.5x ATR of EMA21
- Candle at EMA must be directional (body ratio ≥ 0.5) and close away from EMA
- EMA must be sloping in entry direction (current EMA > previous EMA for buy)

**Factors:**
1. EMA21 slope direction (rising = bullish trend)
2. Price touched EMA zone (within 0.5x ATR)
3. Rejection candle at EMA with body ≥ 50%

**Exit:** Fixed SL 150 pts + TP 400 pts. Breakeven at 120 pts.

**Best params:** Hours 01h (PF 3.67), avoid hour 22h (PF 0.53)

---

### S3 — Opening Range Breakout (ORB)
**Concept:** Record the high and low of the first 3 bars (30 mins) after NY session opens (13:00 UTC).
Trade the breakout when price closes beyond that range.

**Entry Logic:**
- At 13:00 UTC, record high/low of bars 13:00, 13:10, 13:20
- Wait for a bar to close above the range high (buy) or below range low (sell)
- One trade per session — once triggered, done for the day

**Exit:** Fixed SL 150 pts + TP 350 pts.

**Finding:** Underperformed on Gold (PF 1.52). Too many false breakouts at NY open on XAUUSD.
Better suited for indices or currency pairs.

---

### S4 — Bollinger Band Reversal
**Concept:** Mean reversion — when price tags the outer Bollinger Band and a reversal candle forms,
trade back toward the middle band. Works best in range-bound conditions (Asia session).

**Entry Logic:**
- Price high touches or exceeds upper BB (period 20, 2.0 std dev)
- Candle closes back inside the band (no close beyond band)
- Bearish candle with body ratio ≥ 0.45 (confirmed rejection)
- Reverse for sell setup at lower band

**Exit:** Fixed SL 150 pts + TP 350 pts.

**Best hours:** 01h (PF 3.33), 13h (PF 3.56). Avoid 23h (0 wins).

---

### S5 — 3-Bar Momentum
**Concept:** Three consecutive strong-body candles in the same direction signals sustained momentum.
Enter on the 4th candle in the same direction.

**Entry Logic:**
- Last 3 bars all have body ratio ≥ 0.55 AND close in same direction
- Enter at open of next bar in same direction

**Finding:** Too few signals (12 trades in 3 months). Signal is too strict for M10.
Could be relaxed to 2 bars (already tested as part of Pressure Scalper factor 4).

---

### S6 — MACD + EMA Trend *(Power Strategy)*
**Concept:** MACD line crosses its signal line in the direction of the EMA21 trend.
Combines momentum (MACD) with trend direction (EMA) for higher quality entries.

**Entry Logic:**
- EMA21 determines trend: price above = uptrend, below = downtrend
- MACD line crosses above signal line while price is above EMA21 → BUY
- MACD line crosses below signal line while price is below EMA21 → SELL
- Standard MACD settings: Fast 12, Slow 26, Signal 9

**Exit:** Fixed SL 150 pts + TP 350 pts. Breakeven at 100 pts.

**Best hours:** 01h (PF 5.13), 13–14h (PF ~2.7). Avoid 03h (PF 0.33), 10h (PF 0.47).

---

### S7 — RSI Pullback in Trend *(Power Strategy)*
**Concept:** Use EMA50 to define the trend. When RSI dips to oversold in an uptrend (or rallies to
overbought in downtrend), enter in the trend direction. Catches dip-buying and rally-selling setups.

**Entry Logic:**
- EMA50 defines trend direction
- RSI(14) < 35 = oversold signal. Wait for RSI to start recovering (RSI current > RSI previous)
- Confirm with a bullish candle (body ratio ≥ 0.4) at the low
- Mirror for sell: RSI > 65, RSI falling, bearish candle

**Best hours:** 08–09h (PF 9–11), 19h (PF 9.33). 
**Avoid:** 13h, 17h, 22–23h (consistent losers for RSI strategy).

---

### S8 — Confluence 4/6 ✅ BEST STRATEGY *(Power Strategy)*
**Concept:** Score 6 independent factors. Enter when 4 or more agree on direction.
No single indicator is relied upon — confluence of multiple signals = high conviction entry.
This is the most powerful strategy found in backtesting.

**Entry Logic — BUY when 4+/6 factors bullish:**
1. **EMA21** — close > EMA21 (short-term uptrend)
2. **EMA50** — close > EMA50 (medium-term uptrend)
3. **MACD Histogram** — histogram > 0 (bullish momentum)
4. **RSI** — RSI < 60 (not overbought, room to go up)
5. **Pressure Candle** — bullish candle, body ratio ≥ 0.45
6. **Momentum Bar** — bar range > 0.8x ATR14 (strong move)

**Mirror all 6 for SELL signal.**

**Parameters:**
| Parameter | Value |
|---|---|
| EMA Fast | 21 |
| EMA Slow | 50 |
| MACD | 12 / 26 / 9 |
| RSI Period | 14 |
| RSI Buy threshold | < 60 |
| RSI Sell threshold | > 40 |
| Min body ratio | 0.45 |
| ATR period | 14 |
| ATR multiplier | 0.8x |
| Min score | 4 out of 6 |
| Stop Loss | 150 pts |
| Take Profit | 350 pts |
| R:R | 1 : 2.33 |
| Breakeven | 100 pts |
| Max open trades | 2 |
| Cooldown | 1 bar |

**Exit:** Fixed SL + TP + Breakeven. Optional trailing stop.

**Hours to block:** 09h, 10h, 21h UTC (consistent losers)

**MQ5 EA:** `EAs/Confluence_EA.mq5` ✅ Generated

---

## Round 1 — Initial Strategies (single indicator)
*File: `strategies/strategy_compare.py`*
*Config: max_open=1, cooldown=3, BE=120, SL=150, TP=400, hours=[1,13,22]*

| Strategy | Trades | Win Rate | PF | Net P&L |
|---|---|---|---|---|
| EMA Pullback (21) | 91 | 27.5% | 2.38 | $58.00 |
| Bollinger Band Reversal | 38 | 26.3% | 2.05 | $20.50 |
| Opening Range Breakout | 60 | 20.0% | 1.52 | $16.50 |
| 3-Bar Momentum | 12 | 25.0% | 2.00 | $6.00 |

---

## Round 2 — Power Strategies (multi-indicator)
*File: `strategies/power_strategies.py`*
*Config: max_open=2, cooldown=1, BE=100, SL=150, TP=350*

| Strategy | Hours | Trades | Win Rate | PF | Net P&L |
|---|---|---|---|---|---|
| **Confluence 4/6** | All | **3,044** | 23.5% | 1.63 | **$961.50** |
| Confluence 5/6 | All | 1,711 | 23.1% | 1.59 | $514.00 |
| Confluence 4/6 | 01,13,22 | 348 | 26.1% | 1.85 | $146.00 |
| MACD + EMA | All | 442 | 21.3% | 1.51 | $111.50 |
| RSI Pullback | All | 131 | 28.2% | 1.88 | $60.50 |

---

## Confluence 4/6 — Hourly Breakdown (All Hours)
| Hour UTC | Trades | Win Rate | P&L | Status |
|---|---|---|---|---|
| 00h | 132 | 25.0% | +$48.00 | OK |
| 01h | 136 | 31.6% | +$84.50 | ⭐ BEST |
| 02h | 129 | 24.8% | +$44.50 | OK |
| 03h | 118 | 26.3% | +$47.00 | OK |
| 04h | 114 | 18.4% | +$15.00 | OK |
| 05h | 134 | 30.6% | +$76.00 | GOOD |
| 06h | 148 | 27.0% | +$71.00 | GOOD |
| 07h | 136 | 22.1% | +$21.00 | OK |
| 08h | 137 | 24.1% | +$49.50 | OK |
| 09h | 138 | 15.9% | -$2.50 | ❌ REMOVE |
| 10h | 141 | 13.5% | -$26.50 | ❌ WORST |
| 11h | 132 | 20.5% | +$30.00 | OK |
| 12h | 154 | 19.5% | +$25.50 | OK |
| 13h | 155 | 24.5% | +$68.50 | ⭐ BEST |
| 14h | 154 | 25.3% | +$72.00 | ⭐ BEST |
| 15h | 147 | 24.5% | +$58.50 | GOOD |
| 16h | 132 | 26.5% | +$58.00 | GOOD |
| 17h | 116 | 23.3% | +$34.50 | OK |
| 18h | 138 | 26.1% | +$63.00 | GOOD |
| 19h | 130 | 21.5% | +$36.50 | OK |
| 20h | 119 | 27.7% | +$61.50 | GOOD |
| 21h | 64 | 15.6% | -$5.50 | ❌ REMOVE |
| 22h | 33 | 15.2% | +$1.00 | WEAK |
| 23h | 107 | 23.4% | +$30.50 | OK |

**Hours to block in EA:** 09h, 10h, 21h

---

## Confluence 4/6 — Day of Week
| Day | Trades | Win Rate | P&L |
|---|---|---|---|
| Monday | 595 | 24.7% | +$225.00 |
| Tuesday | 634 | 25.6% | +$240.00 |
| Wednesday | 619 | 24.1% | +$212.50 |
| Thursday | 652 | 19.8% | +$127.50 |
| Friday | 544 | 23.3% | +$156.50 |

Thursday weakest. All days profitable.

---

## Scaling — Confluence 4/6 (All Hours, $961.50 base on 0.01 lot)
| Lot | Capital (50x SL) | 3-Month P&L | Monthly |
|---|---|---|---|
| 0.01 | $75 | $961 | $320 |
| 0.05 | $375 | $4,807 | $1,602 |
| 0.10 | $750 | $9,615 | $3,205 |
| 0.50 | $3,750 | $48,075 | $16,025 |
| 1.00 | $7,500 | $96,150 | $32,050 |

---

## Key Observations
- **Deriv API has NO volume data** — volume factor replaced with ATR range surge
- **Gold M10 candle range** averages $10–30 per bar — candle SL too wide, use fixed SL
- **Best hours consistently:** 01h (late Asia), 05–06h (early London), 13–14h (NY open), 15–16h (NY afternoon)
- **Worst hours consistently:** 09–10h (mid-London chop, institutions done, retail noise), 21h (post-NY thin)
- **Best days:** Tuesday, Monday
- **Weakest day:** Thursday

---

---

## Round 3 — SMC / Price Action Strategies
*File: `strategies/smc_strategies.py`*
*Config: max_open=1, cooldown=2, BE=100, SL=150, TP=350 (sweep combos use TP=500)*

| Strategy | Hours | Trades | Win Rate | PF | Net P&L |
|---|---|---|---|---|---|
| Sweep + Engulfing combo | All | 4 | 25.0% | ∞ | $5.00 |
| Engulfing at BB | All | 17 | 11.8% | 0.93 | -$0.50 |
| Liquidity Sweep | All | 73 | 24.7% | 0.21 | **-$239** |
| Sweep + BB Zone | All | 71 | 25.4% | 0.32 | -$195 |

### Why Liquidity Sweep failed badly

**Root cause — SL placement is the killer:**
The sweep SL is placed at the wick low/high + buffer. On Gold M10, sweep wicks can be
$10–40 wide. When the trade loses, avg loss = **-$17.77** vs avg win = only **$3.50**.
That's a **1:0.2 R:R in practice** — impossible to be profitable even with 50% win rate.

**The concept is valid** (price does reverse after sweeps) but needs:
- Dynamic SL capped at fixed pts (e.g. 150 pts max)
- Or bigger TP (TP 500+ pts) to compensate
- Or stricter sweep definition (larger wick required)

### Strategy Descriptions

#### S9 — Engulfing at Bollinger Band
**Concept:** Bullish/bearish engulfing candle forms at the BB outer band — double confirmation of reversal.
**Entry:** Previous candle bearish + current candle fully engulfs it + price at lower/upper BB
**Problem:** Too few signals (17 in 3 months). BB outer band touch + engulfing is rare on M10.

#### S10 — Liquidity Sweep
**Concept:** Price wicks below swing low (or above swing high), trapping stops, then reverses.
**Entry:** Wick beyond N-bar swing, close back inside, directional body ≥ 40%
**Problem:** SL must be placed at wick extreme — creates huge variable losses on Gold.
**Fix needed:** Cap SL at 150 pts. If wick is wider than 150 pts, skip the trade.

#### S11 — Sweep + Engulfing (Combined)
**Concept:** Both liquidity sweep AND engulfing must fire on same candle. Highest conviction.
**Result:** Only 4 trades in 3 months — too rare on M10.
**Verdict:** Works as a concept but needs more data (6+ months) to evaluate.

#### S12 — Sweep + BB Zone
**Concept:** Liquidity sweep happens near BB outer band — triple confluence.
**Problem:** Same SL issue as plain sweep. Wide variable losses kill profitability.

### Key Lesson from Round 3
SMC setups (sweeps) require **variable SL** placed at the wick — this works on higher timeframes
(H1, H4) where the wick is a few pips relative to the move. On M10, Gold wicks can be proportionally
huge, making the R:R unfavourable. **Sweeps need capping or higher timeframe confirmation.**

---

---

## Round 4 — Structural / Noise-Reducing Strategies
*File: `strategies/structural_strategies.py`*
*Config: max_open=1, cooldown=3, BE=100, SL=150, TP=400*

**Motivation:** M10 has too much noise. These strategies use structural anchors
(session levels, institutional price zones, higher timeframe trend) to filter noise.

| Strategy | Hours | Trades | Win Rate | PF | Net P&L |
|---|---|---|---|---|---|
| **H1 Trend + M10 Entry** | All | **1,081** | 22.9% | **1.79** | **$438.50** |
| H1 Trend + M10 Entry | Block 09,10,21 | 984 | 23.7% | 1.84 | $425.00 |
| PDH/PDL Bounce+Break | All | 372 | 25.5% | **2.15** | $203.00 |
| PDH/PDL Bounce+Break | 07–17h | 196 | 21.9% | 1.88 | $80.50 |
| Asian Range Breakout | 07–14h | 45 | 6.7% | 1.28 | $51.31 |
| Fair Value Gap (FVG) | All | 1,423 | 23.6% | 0.62 | **-$909** |
| Fair Value Gap (FVG) | 07–17h | 726 | 23.0% | 0.59 | -$521 |

---

### Strategy Descriptions — Round 4

#### S13 — Asian Range Breakout
**Concept:** Asian session (00:00–05:59 UTC) sets a tight range. London (07:00+) breaks it with real volume.
**Entry:** Bar closes above Asian high (buy) or below Asian low (sell). Only 07:00–14:00 UTC. 1 trade/day.
**SL:** 40% of Asian range (inside range). **TP:** 1.5x Asian range height.
**Finding:** Only 45 trades (too selective). When it wins it wins big (avg $77). SL is variable — problematic.
**Why rare:** Asian range must exist, break must happen, not already traded that day. Very strict.

#### S14 — PDH/PDL Bounce + Breakout ⭐ Strong
**Concept:** Yesterday's high/low are the most-watched institutional levels. Two setups:
- **Breakout:** Bar closes beyond PDH/PDL with strong body → momentum continuation
- **Bounce:** Bar approaches PDH/PDL within 30 pts and rejects with reversal candle

**Best hours:** 07h (PF 5.33), 12h (PF 4.67), 18h (PF 4.00), 20h (PF 4.00)
**Worst hours:** 08h (0 wins!), 10–11h (losing)
**Best day:** Tuesday (30.9% WR, $79.50). Weakest: Friday (18.6%)
**PF 2.15** — second best overall, very consistent across days

#### S15 — Fair Value Gap (FVG) ❌ Failed
**Concept:** Price fills institutional imbalances — gaps left when price moved too fast.
**Entry:** Price re-enters FVG zone, directional close inside gap.
**Why it failed:** SL is placed at FVG edge — FVG edge can be $5–15 away from entry.
Avg loss = -$5.52 vs avg win = $4.00. Terrible R:R in practice.
**Fix needed:** Must cap SL at 150 pts max. Skip if FVG is wider than SL cap.
**Note:** FVG concept is valid on H1/H4. On M10 it's too noisy and gaps are too narrow.

#### S16 — H1 Trend + M10 Entry ✅ Best Overall
**Concept:** Aggregate M10 bars into H1. Use H1 EMA21 as the real trend.
Only take M10 signals in the H1 trend direction — filters ~50% of false signals.

**M10 entry conditions (3-factor mini confluence):**
1. M10 bar closes above/below M10 EMA21 (same direction as H1)
2. Pressure candle — body ratio ≥ 0.45
3. Momentum bar — range > 0.7x ATR14

**Why it works:** H1 trend is above the M10 noise. When you only take M10 signals aligned
with H1, you're trading with institutional momentum, not against it.

**Best hours (H1 trend filter):**
- 03h: PF 3.64 — strong Asian trend continuation
- 05h: PF 2.98 — early London pre-market
- 02h: PF 3.20
- 01h: PF 2.67

**Worst hours:** 10–12h (mid-London chop), 22h, 19h — even H1 trend doesn't help here

**PF 1.79, $438.50** — profitable at all 5 days of the week

---

## Overall Strategy Ranking (All Rounds)

| Rank | Strategy | Trades | WR% | PF | Net P&L (0.01 lot) |
|---|---|---|---|---|---|
| 1 | **Confluence 4/6** (Round 2) | 3,044 | 23.5% | 1.63 | **$961.50** |
| 2 | **H1 Trend + M10** (Round 4) | 1,081 | 22.9% | 1.79 | $438.50 |
| 3 | PDH/PDL (Round 4) | 372 | 25.5% | **2.15** | $203.00 |
| 4 | Pressure Scalper (Round 1) | 145 | 33.1% | **2.91** | $126.00 |
| 5 | EMA Pullback (Round 1) | 91 | 27.5% | 2.38 | $58.00 |
| ❌ | FVG (Round 4) | 1,423 | 23.6% | 0.62 | -$909 |
| ❌ | Liquidity Sweep (Round 3) | 73 | 24.7% | 0.21 | -$239 |

**Key insight:** Higher trade count = higher total profit, but lower PF.
Fewer trades = cleaner signals, higher PF. Best combination TBD.

---

## Next Steps / To Test
- [ ] **H1 Trend + Confluence 4/6 combined** — most promising combo
- [ ] PDH/PDL with hour filter (remove 08h, 10h, 11h) — expect PF > 2.5
- [ ] Liquidity Sweep with fixed 150pt SL cap
- [ ] FVG with fixed 150pt SL cap
- [ ] Asian Range on longer lookback (6 months) to validate
- [ ] Fetch 6-month data for all strategies
- [ ] Build H1 Trend + Confluence EA in MQ5

---

## Files
| File | Purpose |
|---|---|
| `fetch_candles.py` | Fetch & save candle data from Deriv API |
| `backtest_engine.py` | Reusable engine — load, run, report |
| `candle_data/GOLD_M10_90d.json` | 3-month Gold M10 data (8,497 bars) |
| `strategies/pressure_strategy.py` | S1 — Pressure scalper |
| `strategies/strategy_compare.py` | Round 1 — single indicator strategies |
| `strategies/power_strategies.py` | Round 2 — multi-indicator power strategies |
| `EAs/Confluence_EA.mq5` | ✅ Confluence 4/6 MQ5 EA (S8) |
| `EAs/H1Trend_M10_EA.mq5` | ✅ H1 Trend + M10 Entry EA (S16) |
| `EAs/PDHL_EA.mq5` | ✅ PDH/PDL Bounce + Breakout EA (S14) |
| `latest/MT5_EAs/PressureScalper_EA.mq5` | Pressure scalper MQ5 EA |

---

*Last updated: 2026-04-07*
