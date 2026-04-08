"""
strategy_compare.py — Run all 4 strategies against saved Gold M10 data
Compare results side by side.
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
    "cooldown_bars": 3,
    "breakeven_pts": 120,
    "sl_pts":        150,
    "tp_pts":        400,
}

# ══════════════════════════════════════════════════════════════════
# STRATEGY 1 — EMA PULLBACK
# Trend = 21 EMA direction. Enter when price pulls back to EMA
# and a bullish/bearish pressure candle forms at EMA level.
# ══════════════════════════════════════════════════════════════════
def ema(candles, idx, period):
    """Simple EMA up to idx."""
    closes = [float(candles[i]['close']) for i in range(max(0, idx - period * 3), idx + 1)]
    if len(closes) < period:
        return None
    k = 2 / (period + 1)
    e = sum(closes[:period]) / period
    for c in closes[period:]:
        e = c * k + e * (1 - k)
    return e

def ema_pullback_signal(candles, idx, cfg):
    if idx < 50:
        return None

    POINT  = cfg["point_size"]
    TP     = cfg["tp_pts"] * POINT
    SL     = cfg["sl_pts"] * POINT
    period = cfg.get("ema_period", 21)

    e1 = ema(candles, idx,     period)
    e2 = ema(candles, idx - 1, period)
    if e1 is None or e2 is None:
        return None

    c1      = candles[idx]
    o1, h1  = float(c1['open']), float(c1['high'])
    l1, cl1 = float(c1['low']),  float(c1['close'])
    range1  = h1 - l1
    if range1 <= 0:
        return None

    body_ratio = abs(cl1 - o1) / range1
    trend_up   = e1 > e2
    trend_dn   = e1 < e2

    # Price touched EMA (within 0.3x ATR)
    atr_approx = range1
    near_ema   = abs((h1 + l1) / 2 - e1) < atr_approx * 0.5

    entry = float(candles[idx + 1]['open'])

    # BUY: uptrend + price near EMA + bullish candle
    if trend_up and near_ema and cl1 > o1 and body_ratio >= 0.5 and l1 <= e1 * 1.001:
        return ("buy", entry - SL, entry + TP)

    # SELL: downtrend + price near EMA + bearish candle
    if trend_dn and near_ema and cl1 < o1 and body_ratio >= 0.5 and h1 >= e1 * 0.999:
        return ("sell", entry + SL, entry - TP)

    return None


# ══════════════════════════════════════════════════════════════════
# STRATEGY 2 — OPENING RANGE BREAKOUT (ORB)
# Record high/low of first 3 bars at session open (13:00 UTC).
# Trade breakout of that range. One trade per session.
# ══════════════════════════════════════════════════════════════════
_orb_sessions = {}   # date → {high, low, traded}

def orb_signal(candles, idx, cfg):
    from datetime import datetime
    if idx < 5:
        return None

    POINT = cfg["point_size"]
    TP    = cfg["tp_pts"] * POINT
    SL    = cfg["sl_pts"] * POINT

    c1   = candles[idx]
    dt   = datetime.utcfromtimestamp(c1['epoch'])
    hour = dt.hour
    date = dt.strftime("%Y-%m-%d")

    # Build ORB range from first 3 bars of 13:00 session
    if hour == 13:
        bars_in_hour = [candles[j] for j in range(max(0, idx - 5), idx + 1)
                        if datetime.utcfromtimestamp(candles[j]['epoch']).hour == 13
                        and datetime.utcfromtimestamp(candles[j]['epoch']).strftime("%Y-%m-%d") == date]
        if len(bars_in_hour) >= 3:
            orb_high = max(float(b['high']) for b in bars_in_hour[:3])
            orb_low  = min(float(b['low'])  for b in bars_in_hour[:3])
            _orb_sessions[date] = _orb_sessions.get(date, {"high": orb_high, "low": orb_low, "traded": False})
            _orb_sessions[date]["high"] = orb_high
            _orb_sessions[date]["low"]  = orb_low

    # Trade breakout — only after ORB is built, only in 13–16h window
    if hour not in [13, 14, 15]:
        return None
    if date not in _orb_sessions:
        return None

    orb = _orb_sessions[date]
    if orb["traded"]:
        return None

    c_high = float(c1['high'])
    c_low  = float(c1['low'])
    c_close = float(c1['close'])
    entry  = float(candles[idx + 1]['open'])

    # Breakout up
    if c_close > orb["high"] and c_high > orb["high"]:
        orb["traded"] = True
        return ("buy", entry - SL, entry + TP)

    # Breakout down
    if c_close < orb["low"] and c_low < orb["low"]:
        orb["traded"] = True
        return ("sell", entry + SL, entry - TP)

    return None


# ══════════════════════════════════════════════════════════════════
# STRATEGY 3 — BOLLINGER BAND REVERSAL
# Price touches outer band + reversal candle = fade back to middle.
# Best in Asia hour (01h) when Gold is range-bound.
# ══════════════════════════════════════════════════════════════════
def bollinger(candles, idx, period=20, mult=2.0):
    if idx < period:
        return None, None, None
    closes = [float(candles[i]['close']) for i in range(idx - period + 1, idx + 1)]
    mid    = sum(closes) / period
    var    = sum((c - mid) ** 2 for c in closes) / period
    std    = var ** 0.5
    return mid, mid + mult * std, mid - mult * std

def bb_reversal_signal(candles, idx, cfg):
    if idx < 25:
        return None

    POINT = cfg["point_size"]
    TP    = cfg["tp_pts"] * POINT
    SL    = cfg["sl_pts"] * POINT
    mult  = cfg.get("bb_mult", 2.0)

    mid, upper, lower = bollinger(candles, idx, 20, mult)
    if mid is None:
        return None

    c1      = candles[idx]
    o1, h1  = float(c1['open']), float(c1['high'])
    l1, cl1 = float(c1['low']),  float(c1['close'])
    range1  = h1 - l1
    if range1 <= 0:
        return None

    body_ratio = abs(cl1 - o1) / range1
    entry      = float(candles[idx + 1]['open'])

    # Price touched upper band + bearish reversal candle (close back below upper)
    if h1 >= upper and cl1 < o1 and body_ratio >= 0.45 and cl1 < upper:
        return ("sell", entry + SL, entry - TP)

    # Price touched lower band + bullish reversal candle (close back above lower)
    if l1 <= lower and cl1 > o1 and body_ratio >= 0.45 and cl1 > lower:
        return ("buy", entry - SL, entry + TP)

    return None


# ══════════════════════════════════════════════════════════════════
# STRATEGY 4 — 3-BAR MOMENTUM
# 3 consecutive strong-body bars in same direction = enter on 4th.
# Momentum continuation — no indicators needed.
# ══════════════════════════════════════════════════════════════════
def three_bar_momentum_signal(candles, idx, cfg):
    if idx < 5:
        return None

    POINT      = cfg["point_size"]
    TP         = cfg["tp_pts"] * POINT
    SL         = cfg["sl_pts"] * POINT
    body_th    = cfg.get("min_body_ratio", 0.55)
    bars_req   = cfg.get("momentum_bars", 3)

    bull_count = bear_count = 0
    for i in range(idx - bars_req + 1, idx + 1):
        c   = candles[i]
        o, h = float(c['open']), float(c['high'])
        l, cl = float(c['low']), float(c['close'])
        r   = h - l
        if r <= 0:
            continue
        br = abs(cl - o) / r
        if br >= body_th:
            if cl > o: bull_count += 1
            if cl < o: bear_count += 1

    entry = float(candles[idx + 1]['open'])

    if bull_count >= bars_req:
        return ("buy",  entry - SL, entry + TP)
    if bear_count >= bars_req:
        return ("sell", entry + SL, entry - TP)

    return None


# ══════════════════════════════════════════════════════════════════
# RUN ALL & COMPARE
# ══════════════════════════════════════════════════════════════════
if __name__ == "__main__":
    candles = load_candles(CANDLE_FILE)
    print()

    strategies = [
        ("EMA Pullback          | GOLD M10 | Hours: 01,13,22",
         ema_pullback_signal,
         {**BASE_CONFIG, "allowed_hours": [1, 13, 22], "ema_period": 21}),

        ("Opening Range Breakout| GOLD M10 | Hour:  13",
         orb_signal,
         {**BASE_CONFIG, "allowed_hours": [], "cooldown_bars": 0}),

        ("Bollinger Band Reversal| GOLD M10 | Hours: 01,13,22",
         bb_reversal_signal,
         {**BASE_CONFIG, "allowed_hours": [1, 13, 22], "bb_mult": 2.0}),

        ("3-Bar Momentum        | GOLD M10 | Hours: 01,13,22",
         three_bar_momentum_signal,
         {**BASE_CONFIG, "allowed_hours": [1, 13, 22], "momentum_bars": 3, "min_body_ratio": 0.55}),
    ]

    summary = []
    for name, fn, cfg in strategies:
        result = run_backtest(candles, fn, cfg)
        print_report(result, cfg, name)
        total = result["wins"] + result["losses"] + result["be_exits"]
        wr    = result["wins"] / total * 100 if total else 0
        gw    = sum(t["pnl"] for t in result["trades"] if t["pnl"] > 0)
        gl    = abs(sum(t["pnl"] for t in result["trades"] if t["pnl"] < 0))
        pf    = gw / gl if gl > 0 else float("inf")
        summary.append((name.split("|")[0].strip(), total, round(wr, 1), round(pf, 2), round(result["equity"], 2)))

    # ── SIDE BY SIDE COMPARISON ───────────────────────────────────
    print()
    print("=" * 70)
    print("  STRATEGY COMPARISON SUMMARY — GOLD M10 (3 months, 0.01 lot)")
    print("=" * 70)
    print(f"  {'Strategy':<28} {'Trades':>7} {'WR%':>6} {'PF':>6} {'Net P&L':>10}")
    print("  " + "-" * 62)
    best_pnl = max(s[4] for s in summary)
    for s in sorted(summary, key=lambda x: -x[4]):
        tag = "  <-- BEST" if s[4] == best_pnl else ""
        print(f"  {s[0]:<28} {s[1]:>7} {s[2]:>5.1f}% {s[3]:>6.2f} ${s[4]:>9.2f}{tag}")
    print("=" * 70)
