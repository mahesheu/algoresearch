"""
smc_strategies.py — Smart Money / Price Action strategies on Gold M10

1. Engulfing at Bollinger Band  — reversal engulfing candle at BB outer band
2. Liquidity Sweep              — price sweeps swing high/low then reverses
3. Engulfing + Liquidity Sweep  — both conditions must fire together (combined)
"""
import sys, os
sys.path.insert(0, os.path.join(os.path.dirname(os.path.dirname(__file__)), "engine"))
from backtest_engine import load_candles, run_backtest, print_report

CANDLE_FILE = os.path.join(os.path.dirname(os.path.dirname(__file__)), "data", "GOLD_M10_90d.json")

BASE_CONFIG = {
    "lot_size":      0.01,
    "point_size":    0.01,
    "contract_size": 100,
    "max_open":      1,
    "cooldown_bars": 2,
    "breakeven_pts": 100,
    "sl_pts":        150,
    "tp_pts":        350,
}

# ── HELPERS ───────────────────────────────────────────────────────

def get_bb(candles, idx, period=20, mult=2.0):
    if idx < period:
        return None, None, None
    closes = [float(candles[i]['close']) for i in range(idx - period + 1, idx + 1)]
    mid    = sum(closes) / period
    std    = (sum((c - mid) ** 2 for c in closes) / period) ** 0.5
    return mid, mid + mult * std, mid - mult * std

def get_atr(candles, idx, period=14):
    if idx < period + 1:
        return None
    trs = []
    for i in range(idx - period + 1, idx + 1):
        h  = float(candles[i]['high'])
        l  = float(candles[i]['low'])
        pc = float(candles[i - 1]['close'])
        trs.append(max(h - l, abs(h - pc), abs(l - pc)))
    return sum(trs) / period

def get_swing_high(candles, idx, lookback):
    """Highest high in last N bars (excluding current)."""
    return max(float(candles[i]['high']) for i in range(idx - lookback, idx))

def get_swing_low(candles, idx, lookback):
    """Lowest low in last N bars (excluding current)."""
    return min(float(candles[i]['low']) for i in range(idx - lookback, idx))


# ══════════════════════════════════════════════════════════════════
# STRATEGY 1 — ENGULFING AT BOLLINGER BAND
#
# Concept: A bullish/bearish engulfing candle forms at the BB outer
# band. The outer band acts as dynamic support/resistance.
# Price rejected at the band AND the new candle fully engulfs the
# previous one = strong reversal signal.
#
# BUY setup:
#   - Lower BB touched or breached by current or previous candle
#   - Current candle is bullish
#   - Current candle body engulfs previous candle body (opens ≤ prev low, closes ≥ prev open)
#   - Current candle closes above lower BB
#
# SELL setup: mirror at upper BB
# ══════════════════════════════════════════════════════════════════
def engulfing_bb_signal(candles, idx, cfg):
    if idx < 25:
        return None

    POINT  = cfg["point_size"]
    TP     = cfg["tp_pts"] * POINT
    SL     = cfg["sl_pts"] * POINT
    period = cfg.get("bb_period", 20)
    mult   = cfg.get("bb_mult",   2.0)

    mid, upper, lower = get_bb(candles, idx, period, mult)
    if mid is None:
        return None

    # Current bar (bar 1 = signal candle)
    c1 = candles[idx]
    o1, h1  = float(c1['open']),  float(c1['high'])
    l1, cl1 = float(c1['low']),   float(c1['close'])

    # Previous bar (bar 2)
    c2 = candles[idx - 1]
    o2, h2  = float(c2['open']),  float(c2['high'])
    l2, cl2 = float(c2['low']),   float(c2['close'])

    entry = float(candles[idx + 1]['open'])

    # ── BULLISH ENGULFING AT LOWER BB ─────────────────────────────
    # Previous candle must be bearish
    # Current candle engulfs: opens at or below prev low, closes at or above prev open
    # Either bar touched the lower band
    prev_bearish   = cl2 < o2
    bull_engulf    = cl1 > o1 and o1 <= l2 and cl1 >= o2
    touched_lower  = l1 <= lower * 1.001 or l2 <= lower * 1.001
    closes_inside  = cl1 > lower

    if prev_bearish and bull_engulf and touched_lower and closes_inside:
        return ("buy", entry - SL, entry + TP)

    # ── BEARISH ENGULFING AT UPPER BB ─────────────────────────────
    prev_bullish   = cl2 > o2
    bear_engulf    = cl1 < o1 and o1 >= h2 and cl1 <= o2
    touched_upper  = h1 >= upper * 0.999 or h2 >= upper * 0.999
    closes_inside2 = cl1 < upper

    if prev_bullish and bear_engulf and touched_upper and closes_inside2:
        return ("sell", entry + SL, entry - TP)

    return None


# ══════════════════════════════════════════════════════════════════
# STRATEGY 2 — LIQUIDITY SWEEP
#
# Concept: Smart money sweeps liquidity pools sitting above swing
# highs (buy stops) or below swing lows (sell stops), then reverses.
# The sweep traps retail traders in the wrong direction.
#
# BUY setup (sweep of lows):
#   - Current candle wicks BELOW the N-bar swing low (sweeps stops)
#   - Current candle CLOSES ABOVE the swing low (rejection — false break)
#   - Bullish candle body (closed higher than opened)
#   - Body ratio ≥ threshold (strong rejection)
#
# SELL setup (sweep of highs): mirror
# ══════════════════════════════════════════════════════════════════
def liquidity_sweep_signal(candles, idx, cfg):
    if idx < 30:
        return None

    POINT    = cfg["point_size"]
    TP       = cfg["tp_pts"]  * POINT
    SL       = cfg["sl_pts"]  * POINT
    lookback = cfg.get("sweep_lookback", 15)
    body_th  = cfg.get("min_body_ratio", 0.40)

    c1       = candles[idx]
    o1, h1   = float(c1['open']), float(c1['high'])
    l1, cl1  = float(c1['low']),  float(c1['close'])
    range1   = h1 - l1
    if range1 <= 0:
        return None

    body_ratio   = abs(cl1 - o1) / range1
    swing_high   = get_swing_high(candles, idx, lookback)
    swing_low    = get_swing_low (candles, idx, lookback)
    atr          = get_atr(candles, idx, 14)
    if atr is None:
        return None

    entry = float(candles[idx + 1]['open'])

    # ── BUY: Sweep of sell-side liquidity (below swing low) ───────
    # Wick went below swing low AND candle closed back above it
    # Minimum wick below = 20% of ATR (meaningful sweep, not just noise)
    swept_low      = l1 < swing_low
    rejected_low   = cl1 > swing_low
    wick_below     = (swing_low - l1) >= atr * 0.20
    bullish_close  = cl1 > o1 and body_ratio >= body_th

    if swept_low and rejected_low and wick_below and bullish_close:
        # SL below the sweep wick low
        sl_price = l1 - 20 * POINT
        tp_price = entry + TP
        return ("buy", sl_price, tp_price)

    # ── SELL: Sweep of buy-side liquidity (above swing high) ──────
    swept_high     = h1 > swing_high
    rejected_high  = cl1 < swing_high
    wick_above     = (h1 - swing_high) >= atr * 0.20
    bearish_close  = cl1 < o1 and body_ratio >= body_th

    if swept_high and rejected_high and wick_above and bearish_close:
        sl_price = h1 + 20 * POINT
        tp_price = entry - TP
        return ("sell", sl_price, tp_price)

    return None


# ══════════════════════════════════════════════════════════════════
# STRATEGY 3 — ENGULFING + LIQUIDITY SWEEP (COMBINED)
#
# Concept: The most powerful signal — a liquidity sweep happens AND
# the reversal candle is also an engulfing. Double confirmation.
# Fewer trades but highest conviction.
# ══════════════════════════════════════════════════════════════════
def sweep_engulf_signal(candles, idx, cfg):
    if idx < 30:
        return None

    POINT    = cfg["point_size"]
    TP       = cfg["tp_pts"]  * POINT
    SL       = cfg["sl_pts"]  * POINT
    lookback = cfg.get("sweep_lookback", 15)
    body_th  = cfg.get("min_body_ratio", 0.40)

    c1      = candles[idx]
    o1, h1  = float(c1['open']), float(c1['high'])
    l1, cl1 = float(c1['low']),  float(c1['close'])
    range1  = h1 - l1
    if range1 <= 0:
        return None

    c2      = candles[idx - 1]
    o2, cl2 = float(c2['open']), float(c2['close'])
    l2      = float(c2['low'])
    h2      = float(c2['high'])

    body_ratio = abs(cl1 - o1) / range1
    swing_high = get_swing_high(candles, idx, lookback)
    swing_low  = get_swing_low (candles, idx, lookback)
    atr        = get_atr(candles, idx, 14)
    if atr is None:
        return None

    entry = float(candles[idx + 1]['open'])

    # ── BUY: Liquidity sweep below + bullish engulfing ────────────
    sweep_buy   = (l1 < swing_low and cl1 > swing_low and
                   (swing_low - l1) >= atr * 0.20)
    engulf_buy  = cl1 > o1 and o1 <= l2 and cl1 >= o2 and cl2 < o2

    if sweep_buy and engulf_buy and body_ratio >= body_th:
        sl_price = l1 - 20 * POINT
        return ("buy", sl_price, entry + TP)

    # ── SELL: Liquidity sweep above + bearish engulfing ───────────
    sweep_sell  = (h1 > swing_high and cl1 < swing_high and
                   (h1 - swing_high) >= atr * 0.20)
    engulf_sell = cl1 < o1 and o1 >= h2 and cl1 <= o2 and cl2 > o2

    if sweep_sell and engulf_sell and body_ratio >= body_th:
        sl_price = h1 + 20 * POINT
        return ("sell", sl_price, entry - TP)

    return None


# ══════════════════════════════════════════════════════════════════
# STRATEGY 4 — LIQUIDITY SWEEP + BB ZONE
#
# Concept: Liquidity sweep happens inside or near a BB band zone.
# The confluence of sweep + BB extreme = very high probability reversal.
# ══════════════════════════════════════════════════════════════════
def sweep_bb_signal(candles, idx, cfg):
    if idx < 30:
        return None

    POINT    = cfg["point_size"]
    TP       = cfg["tp_pts"]  * POINT
    SL       = cfg["sl_pts"]  * POINT
    lookback = cfg.get("sweep_lookback", 15)
    body_th  = cfg.get("min_body_ratio", 0.40)
    mult     = cfg.get("bb_mult", 2.0)

    mid, upper, lower = get_bb(candles, idx, 20, mult)
    if mid is None:
        return None

    c1      = candles[idx]
    o1, h1  = float(c1['open']), float(c1['high'])
    l1, cl1 = float(c1['low']),  float(c1['close'])
    range1  = h1 - l1
    if range1 <= 0:
        return None

    body_ratio = abs(cl1 - o1) / range1
    swing_high = get_swing_high(candles, idx, lookback)
    swing_low  = get_swing_low (candles, idx, lookback)
    atr        = get_atr(candles, idx, 14)
    if atr is None:
        return None

    entry = float(candles[idx + 1]['open'])

    # BUY: sweep low + near lower BB
    sweep_buy  = (l1 < swing_low and cl1 > swing_low and
                  (swing_low - l1) >= atr * 0.20 and
                  cl1 > o1 and body_ratio >= body_th)
    near_lower = l1 <= lower * 1.002   # within 0.2% of lower band

    if sweep_buy and near_lower:
        sl_price = l1 - 20 * POINT
        return ("buy", sl_price, entry + TP)

    # SELL: sweep high + near upper BB
    sweep_sell = (h1 > swing_high and cl1 < swing_high and
                  (h1 - swing_high) >= atr * 0.20 and
                  cl1 < o1 and body_ratio >= body_th)
    near_upper = h1 >= upper * 0.998

    if sweep_sell and near_upper:
        sl_price = h1 + 20 * POINT
        return ("sell", sl_price, entry - TP)

    return None


# ══════════════════════════════════════════════════════════════════
# RUN ALL + COMPARE
# ══════════════════════════════════════════════════════════════════
if __name__ == "__main__":
    candles = load_candles(CANDLE_FILE)
    print()

    strategies = [
        (
            "Engulfing at BB           | All Hours",
            engulfing_bb_signal,
            {**BASE_CONFIG, "allowed_hours": [], "bb_period": 20, "bb_mult": 2.0}
        ),
        (
            "Liquidity Sweep           | All Hours",
            liquidity_sweep_signal,
            {**BASE_CONFIG, "allowed_hours": [], "sweep_lookback": 15, "min_body_ratio": 0.40}
        ),
        (
            "Sweep + Engulfing (combo) | All Hours",
            sweep_engulf_signal,
            {**BASE_CONFIG, "allowed_hours": [], "sweep_lookback": 15, "min_body_ratio": 0.40,
             "tp_pts": 500, "sl_pts": 150}
        ),
        (
            "Sweep + BB Zone           | All Hours",
            sweep_bb_signal,
            {**BASE_CONFIG, "allowed_hours": [], "sweep_lookback": 15, "min_body_ratio": 0.40,
             "bb_mult": 2.0, "tp_pts": 500, "sl_pts": 150}
        ),
        # Best hours only
        (
            "Liquidity Sweep           | Hours 01,05,13,14",
            liquidity_sweep_signal,
            {**BASE_CONFIG, "allowed_hours": [1, 5, 13, 14], "sweep_lookback": 15,
             "min_body_ratio": 0.40}
        ),
        (
            "Sweep + Engulfing (combo) | Hours 01,05,13,14",
            sweep_engulf_signal,
            {**BASE_CONFIG, "allowed_hours": [1, 5, 13, 14], "sweep_lookback": 15,
             "min_body_ratio": 0.40, "tp_pts": 500, "sl_pts": 150}
        ),
    ]

    summary = []
    for name, fn, cfg in strategies:
        result  = run_backtest(candles, fn, cfg)
        print_report(result, cfg, name)
        total   = result["wins"] + result["losses"] + result["be_exits"]
        wr      = result["wins"] / total * 100 if total else 0
        gw      = sum(t["pnl"] for t in result["trades"] if t["pnl"] > 0)
        gl      = abs(sum(t["pnl"] for t in result["trades"] if t["pnl"] < 0))
        pf      = gw / gl if gl > 0 else float("inf")
        summary.append((name, total, round(wr,1), round(pf,2), round(result["equity"],2)))

    print()
    print("=" * 74)
    print("  SMC STRATEGY COMPARISON — GOLD M10 (3 months, 0.01 lot)")
    print("=" * 74)
    print(f"  {'Strategy':<40} {'Trades':>7} {'WR%':>6} {'PF':>6} {'Net P&L':>9}")
    print("  " + "-" * 70)
    best = max(s[4] for s in summary)
    for s in sorted(summary, key=lambda x: -x[4]):
        tag = "  <-- BEST" if s[4] == best else ""
        print(f"  {s[0]:<40} {s[1]:>7} {s[2]:>5.1f}% {s[3]:>6.2f} ${s[4]:>8.2f}{tag}")
    print("=" * 74)
