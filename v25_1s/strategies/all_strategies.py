"""
all_strategies.py — OB Rejection & Liquidity Sweep for Volatility 25 (1s) M30

Key differences vs Gold:
  - Synthetic index — Deriv algorithm generates price (NO institutional levels)
  - 24/7 trading — no Asian/London/NY sessions to filter
  - Price scale: ~800,000 range, avg M30 ATR ~2,331 price units
  - No volume data (same as Gold on Deriv)
  - Max spike ever recorded: 3x ATR — very bounded volatility
  - SL/TP are ATR-based (not fixed pts) to auto-adapt to changing volatility
  - Spread ~233 price units deducted per trade (from engine)

  "Deriv trap" risks on synthetic:
    1. No real institutions → OBs are statistical, not structural
    2. Sweeps can continue (no one defending) → must cap wick size
    3. Random walk nature → trend filters help more than session filters
    4. ATR-based sizing protects against volatility shifts
"""
import sys, os
sys.path.insert(0, os.path.join(os.path.dirname(os.path.dirname(__file__)), "engine"))
from backtest_engine import load_candles, run_backtest, print_report
from datetime import datetime
from collections import defaultdict

CANDLE_FILE = os.path.join(os.path.dirname(os.path.dirname(__file__)), "data", "V25_1s_M30_90d.json")

# P&L scale: point_size=1.0 × contract_size=1.0 × lot=0.01
# Win on avg TP (~11,658 units) = 11,658 × 1.0 × 0.01 = $116.58
# Loss on avg SL (~4,663 units) = 4,663 × 1.0 × 0.01 = $46.63
# Spread 233 units × 1.0 × 0.01 = $2.33 per trade
BASE = {
    "lot_size":      0.01,
    "point_size":    1.0,    # 1 price unit = 1 point for V25 1s
    "contract_size": 1.0,    # synthetic index: contract = 1
    "max_open":      1,
    "cooldown_bars": 1,
    "breakeven_pts": 0,      # disabled — use ATR-based in signal
    "sl_pts":        4700,   # ~2x avg ATR, only used as fallback
    "tp_pts":        11700,  # ~5x avg ATR
    "spread_pts":    233,    # Deriv V25 1s typical spread deducted per trade
}

# ── HELPERS ──────────────────────────────────────────────────────
def bar_dt(c):  return datetime.utcfromtimestamp(c["epoch"])
def o(c):       return float(c["open"])
def h(c):       return float(c["high"])
def l(c):       return float(c["low"])
def cl(c):      return float(c["close"])

def get_atr(candles, idx, period=14):
    if idx < period + 1: return None
    trs = [max(h(candles[i]) - l(candles[i]),
               abs(h(candles[i]) - cl(candles[i-1])),
               abs(l(candles[i]) - cl(candles[i-1])))
           for i in range(idx - period + 1, idx + 1)]
    return sum(trs) / period

def get_ema_list(values, period):
    if len(values) < period: return None
    k = 2 / (period + 1)
    e = sum(values[:period]) / period
    for v in values[period:]: e = v * k + e * (1 - k)
    return e

def get_ema(candles, idx, period):
    if idx < period: return None
    closes = [cl(candles[i]) for i in range(max(0, idx - period*3), idx+1)]
    return get_ema_list(closes, period) if len(closes) >= period else None

def get_rsi(candles, idx, period=14):
    if idx < period + 1: return None
    closes = [cl(candles[i]) for i in range(idx - period, idx + 1)]
    gains = losses = 0
    for i in range(1, len(closes)):
        d = closes[i] - closes[i-1]
        if d > 0: gains += d
        else: losses -= d
    if losses == 0: return 100
    return 100 - (100 / (1 + (gains/period) / (losses/period)))

def get_macd(candles, idx, fast=12, slow=26, signal=9):
    if idx < slow + signal + 5: return None, None, None
    fe = get_ema(candles, idx, fast)
    se = get_ema(candles, idx, slow)
    if None in (fe, se): return None, None, None
    ml = fe - se
    vals = []
    for j in range(idx - signal*3, idx+1):
        if j < slow: continue
        a = get_ema(candles, j, fast)
        b = get_ema(candles, j, slow)
        if a and b: vals.append(a - b)
    if len(vals) < signal: return None, None, None
    k  = 2 / (signal + 1)
    sl_val = sum(vals[:signal]) / signal
    for v in vals[signal:]: sl_val = v * k + sl_val * (1 - k)
    return ml, sl_val, ml - sl_val


# ══════════════════════════════════════════════════════════════════
# S1 — LIQUIDITY SWEEP  (ATR-calibrated for V25 1s)
#
# V25 1s adaptation:
#   - Cap wick at 2.5x ATR (prevents entering on genuine trend breaks)
#   - Minimum wick = 0.3x ATR (only real sweeps, not noise)
#   - SL placed 0.5x ATR below/above wick extreme (not fixed)
#   - TP = 4x ATR from entry (wide enough for synthetic reversion)
# ══════════════════════════════════════════════════════════════════
def liquidity_sweep_signal(candles, idx, cfg):
    if idx < 30: return None

    c1 = candles[idx]
    o1, h1, l1, cl1 = o(c1), h(c1), l(c1), cl(c1)
    rng = h1 - l1
    if rng <= 0: return None

    atr = get_atr(candles, idx, 14)
    if atr is None: return None

    body_ratio  = abs(cl1 - o1) / rng
    body_th     = cfg.get("min_body_ratio", 0.35)
    lookback    = cfg.get("sweep_lookback", 12)
    min_wick    = cfg.get("min_wick_atr", 0.3)   # wick must be at least 0.3x ATR
    max_wick    = cfg.get("max_wick_atr", 2.5)   # cap at 2.5x ATR (not a real trend break)
    tp_atr      = cfg.get("tp_atr", 4.0)
    sl_buffer   = cfg.get("sl_buffer_atr", 0.5)  # SL = wick extreme + 0.5 ATR

    swing_high = max(h(candles[i]) for i in range(idx - lookback, idx))
    swing_low  = min(l(candles[i]) for i in range(idx - lookback, idx))

    entry = o(candles[idx+1])

    # BUY: wick sweeps below swing low, closes back above — bearish trap → buy
    wick_below = swing_low - l1
    if (l1 < swing_low and cl1 > swing_low and
        cl1 > o1 and body_ratio >= body_th and
        wick_below >= atr * min_wick and wick_below <= atr * max_wick):
        sl = l1 - atr * sl_buffer
        tp = entry + atr * tp_atr
        return ("buy", sl, tp)

    # SELL: wick sweeps above swing high, closes back below — bullish trap → sell
    wick_above = h1 - swing_high
    if (h1 > swing_high and cl1 < swing_high and
        cl1 < o1 and body_ratio >= body_th and
        wick_above >= atr * min_wick and wick_above <= atr * max_wick):
        sl = h1 + atr * sl_buffer
        tp = entry - atr * tp_atr
        return ("sell", sl, tp)

    return None


# ══════════════════════════════════════════════════════════════════
# S2 — LIQUIDITY SWEEP + TREND FILTER
#
# Extra filter: only take sweeps in direction of EMA21 trend
# This avoids counter-trend sweeps on synthetic (higher trap risk)
# ══════════════════════════════════════════════════════════════════
def sweep_with_trend(candles, idx, cfg):
    if idx < 40: return None

    sig = liquidity_sweep_signal(candles, idx, cfg)
    if sig is None: return None

    ema21 = get_ema(candles, idx, 21)
    if ema21 is None: return None

    cl1  = cl(candles[idx])
    side = sig[0]

    # Only take in trend direction
    if side == "buy"  and cl1 < ema21: return None
    if side == "sell" and cl1 > ema21: return None

    return sig


# ══════════════════════════════════════════════════════════════════
# S3 — OB REJECTION  (adapted for synthetic — statistical, not structural)
#
# V25 1s adaptation:
#   - Impulse threshold: 2.0x ATR (stronger than Gold's 1.5x)
#     because synthetic has more random large bars
#   - OB zone: [low, high] of the last opposite-color bar before impulse
#   - Price must have moved AT LEAST 1x ATR away from OB, then returned
#   - Entry: reversal candle inside OB zone + body ratio check
#   - SL: ATR-based (2x ATR from entry)
#   - TP: ATR-based (5x ATR from entry)
# ══════════════════════════════════════════════════════════════════
def ob_rejection_signal(candles, idx, cfg):
    if idx < 40: return None

    c1 = candles[idx]
    o1, h1, l1, cl1 = o(c1), h(c1), l(c1), cl(c1)
    rng = h1 - l1
    if rng <= 0: return None

    atr = get_atr(candles, idx, 14)
    if atr is None: return None

    body_ratio = abs(cl1 - o1) / rng
    body_th    = cfg.get("min_body_ratio", 0.35)
    lookback   = cfg.get("ob_lookback", 20)
    imp_mult   = cfg.get("impulse_mult", 2.0)   # higher threshold for synthetic
    sl_atr     = cfg.get("sl_atr", 2.0)
    tp_atr     = cfg.get("tp_atr", 5.0)

    entry = o(candles[idx+1])

    # ── Bullish OB: last bearish bar before bullish impulse ──
    for i in range(idx - 2, idx - lookback, -1):
        if i < 2: break
        imp_move = cl(candles[i+1]) - o(candles[i+1])
        if imp_move < atr * imp_mult: continue          # need strong impulse
        ob_bar = candles[i]
        if cl(ob_bar) >= o(ob_bar): continue            # OB must be bearish
        ob_high = h(ob_bar)
        ob_low  = l(ob_bar)
        # Price must have moved well away from OB before returning
        peak = max(h(candles[j]) for j in range(i+1, idx))
        if peak < ob_high + atr: continue               # never left zone
        # Current bar must be inside OB zone
        if not (l1 <= ob_high and h1 >= ob_low): continue
        if cl1 > o1 and body_ratio >= body_th:
            sl = entry - atr * sl_atr
            tp = entry + atr * tp_atr
            return ("buy", sl, tp)
        break

    # ── Bearish OB: last bullish bar before bearish impulse ──
    for i in range(idx - 2, idx - lookback, -1):
        if i < 2: break
        imp_move = o(candles[i+1]) - cl(candles[i+1])
        if imp_move < atr * imp_mult: continue
        ob_bar = candles[i]
        if cl(ob_bar) <= o(ob_bar): continue            # OB must be bullish
        ob_high = h(ob_bar)
        ob_low  = l(ob_bar)
        trough = min(l(candles[j]) for j in range(i+1, idx))
        if trough > ob_low - atr: continue
        if not (l1 <= ob_high and h1 >= ob_low): continue
        if cl1 < o1 and body_ratio >= body_th:
            sl = entry + atr * sl_atr
            tp = entry - atr * tp_atr
            return ("sell", sl, tp)
        break

    return None


# ══════════════════════════════════════════════════════════════════
# S4 — OB REJECTION + EMA TREND FILTER
# ══════════════════════════════════════════════════════════════════
def ob_with_trend(candles, idx, cfg):
    if idx < 40: return None
    sig = ob_rejection_signal(candles, idx, cfg)
    if sig is None: return None

    ema21 = get_ema(candles, idx, 21)
    if ema21 is None: return None

    cl1  = cl(candles[idx])
    side = sig[0]
    if side == "buy"  and cl1 < ema21: return None
    if side == "sell" and cl1 > ema21: return None
    return sig


# ══════════════════════════════════════════════════════════════════
# S5 — CONFLUENCE 4/6  (baseline — same as Gold but ATR-scaled SL/TP)
# ══════════════════════════════════════════════════════════════════
def confluence_signal(candles, idx, cfg):
    if idx < 60: return None

    c1 = candles[idx]
    o1, h1, l1, cl1 = o(c1), h(c1), l(c1), cl(c1)
    rng = h1 - l1
    if rng <= 0: return None

    body_ratio = abs(cl1 - o1) / rng
    body_th    = cfg.get("min_body_ratio", 0.45)
    is_bull, is_bear = cl1 > o1, cl1 < o1

    atr   = get_atr(candles, idx, 14)
    ema21 = get_ema(candles, idx, 21)
    ema50 = get_ema(candles, idx, 50)
    rsi   = get_rsi(candles, idx, 14)
    _, _, hist = get_macd(candles, idx)
    if None in (atr, ema21, ema50, rsi, hist): return None

    entry = o(candles[idx+1])
    buy = sell = 0
    buy  += 1 if cl1 > ema21 else 0
    buy  += 1 if cl1 > ema50 else 0
    buy  += 1 if hist > 0    else 0
    buy  += 1 if rsi < 60    else 0
    buy  += 1 if is_bull and body_ratio >= body_th else 0
    buy  += 1 if is_bull and rng > atr * 0.7 else 0

    sell += 1 if cl1 < ema21 else 0
    sell += 1 if cl1 < ema50 else 0
    sell += 1 if hist < 0    else 0
    sell += 1 if rsi > 40    else 0
    sell += 1 if is_bear and body_ratio >= body_th else 0
    sell += 1 if is_bear and rng > atr * 0.7 else 0

    sl_dist = atr * cfg.get("sl_atr", 2.0)
    tp_dist = atr * cfg.get("tp_atr", 5.0)
    min_score = cfg.get("min_score", 4)

    if buy >= min_score and buy > sell:
        return ("buy",  entry - sl_dist, entry + tp_dist)
    if sell >= min_score and sell > buy:
        return ("sell", entry + sl_dist, entry - tp_dist)
    return None


# ══════════════════════════════════════════════════════════════════
# RUN ALL
# ══════════════════════════════════════════════════════════════════
if __name__ == "__main__":
    candles = load_candles(CANDLE_FILE)
    print(f"\n  Bars: {len(candles)} (24/7 synthetic — includes weekends)")

    strategies = [
        ("Liquidity Sweep        | Raw",          liquidity_sweep_signal,
         {**BASE, "sweep_lookback": 12, "min_body_ratio": 0.35,
          "min_wick_atr": 0.3, "max_wick_atr": 2.5, "tp_atr": 4.0, "sl_buffer_atr": 0.5}),

        ("Liquidity Sweep        | Tight wick",   liquidity_sweep_signal,
         {**BASE, "sweep_lookback": 12, "min_body_ratio": 0.40,
          "min_wick_atr": 0.4, "max_wick_atr": 2.0, "tp_atr": 4.0, "sl_buffer_atr": 0.5}),

        ("Liquidity Sweep + Trend| EMA21 filter", sweep_with_trend,
         {**BASE, "sweep_lookback": 12, "min_body_ratio": 0.35,
          "min_wick_atr": 0.3, "max_wick_atr": 2.5, "tp_atr": 4.0, "sl_buffer_atr": 0.5}),

        ("Liquidity Sweep + Trend| Tight + EMA",  sweep_with_trend,
         {**BASE, "sweep_lookback": 12, "min_body_ratio": 0.40,
          "min_wick_atr": 0.4, "max_wick_atr": 2.0, "tp_atr": 4.0, "sl_buffer_atr": 0.5}),

        ("OB Rejection           | imp 2.0x ATR", ob_rejection_signal,
         {**BASE, "ob_lookback": 20, "impulse_mult": 2.0,
          "min_body_ratio": 0.35, "sl_atr": 2.0, "tp_atr": 5.0}),

        ("OB Rejection           | imp 1.5x ATR", ob_rejection_signal,
         {**BASE, "ob_lookback": 20, "impulse_mult": 1.5,
          "min_body_ratio": 0.35, "sl_atr": 2.0, "tp_atr": 5.0}),

        ("OB Rejection + Trend   | imp 2.0x ATR", ob_with_trend,
         {**BASE, "ob_lookback": 20, "impulse_mult": 2.0,
          "min_body_ratio": 0.35, "sl_atr": 2.0, "tp_atr": 5.0}),

        ("OB Rejection + Trend   | imp 1.5x ATR", ob_with_trend,
         {**BASE, "ob_lookback": 20, "impulse_mult": 1.5,
          "min_body_ratio": 0.35, "sl_atr": 2.0, "tp_atr": 5.0}),

        ("Confluence 4/6         | ATR SL/TP",    confluence_signal,
         {**BASE, "min_score": 4, "min_body_ratio": 0.45,
          "sl_atr": 2.0, "tp_atr": 5.0, "max_open": 2, "cooldown_bars": 1}),
    ]

    summary = []
    for name, fn, cfg in strategies:
        result  = run_backtest(candles, fn, cfg)
        print_report(result, cfg, f"V25_1s M30 | {name}")
        total = result["wins"] + result["losses"] + result["be_exits"]
        wr    = result["wins"] / total * 100 if total else 0
        gw    = sum(t["pnl"] for t in result["trades"] if t["pnl"] > 0)
        gl    = abs(sum(t["pnl"] for t in result["trades"] if t["pnl"] < 0))
        pf    = gw / gl if gl > 0 else float("inf")
        summary.append((name, total, round(wr,1), round(pf,2), round(result["equity"],2)))

    print()
    print("=" * 78)
    print("  V25 (1s) M30 — STRATEGY COMPARISON (3 months, 0.01 lot)")
    print("  SL ~2x ATR | TP ~5x ATR | R:R 1:2.5 | Spread 233pts deducted")
    print("=" * 78)
    print(f"  {'Strategy':<42} {'Trades':>7} {'WR%':>6} {'PF':>6} {'P&L':>10}")
    print("  " + "-" * 72)
    best = max(s[4] for s in summary)
    for s in sorted(summary, key=lambda x: -x[4]):
        tag  = "  ★" if s[4] == best else ""
        pf_s = f"{s[3]:.2f}" if s[3] != float("inf") else "    ∞"
        print(f"  {s[0]:<42} {s[1]:>7} {s[2]:>5.1f}% {pf_s:>6} ${s[4]:>9.2f}{tag}")
    print("=" * 78)
    print("\n  Note: P&L scale = price_units × 0.01 lot × contract_size=1")
    print("  Verify actual $/lot in Deriv MT5 before live trading")
