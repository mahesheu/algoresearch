"""
power_strategies.py — More powerful strategies for Gold M10
Focus: more entries, better confluence, higher accuracy

1. MACD Cross + EMA Trend filter
2. RSI Pullback in Trend
3. Master Confluence (6-factor score system) ← most powerful
"""
import sys, os
sys.path.insert(0, os.path.join(os.path.dirname(os.path.dirname(__file__)), "engine"))
from backtest_engine import load_candles, run_backtest, print_report

CANDLE_FILE = os.path.join(os.path.dirname(os.path.dirname(__file__)), "data", "GOLD_M10_90d.json")

BASE_CONFIG = {
    "lot_size":      0.01,
    "point_size":    0.01,
    "contract_size": 100,
    "max_open":      2,
    "cooldown_bars": 1,
    "breakeven_pts": 100,
    "sl_pts":        150,
    "tp_pts":        350,
}

# ── INDICATOR HELPERS ─────────────────────────────────────────────

def get_ema(candles, idx, period):
    if idx < period:
        return None
    closes = [float(candles[i]['close']) for i in range(max(0, idx - period * 3), idx + 1)]
    if len(closes) < period:
        return None
    k = 2 / (period + 1)
    e = sum(closes[:period]) / period
    for c in closes[period:]:
        e = c * k + e * (1 - k)
    return e

def get_macd(candles, idx, fast=12, slow=26, signal=9):
    if idx < slow + signal + 5:
        return None, None, None
    fast_ema  = get_ema(candles, idx,     fast)
    slow_ema  = get_ema(candles, idx,     slow)
    fast_ema1 = get_ema(candles, idx - 1, fast)
    slow_ema1 = get_ema(candles, idx - 1, slow)
    if None in (fast_ema, slow_ema, fast_ema1, slow_ema1):
        return None, None, None
    macd_line  = fast_ema  - slow_ema
    macd_line1 = fast_ema1 - slow_ema1
    # Approximate signal line (EMA of MACD) using last few values
    macd_vals = []
    for j in range(idx - signal * 3, idx + 1):
        if j < slow:
            continue
        fe = get_ema(candles, j, fast)
        se = get_ema(candles, j, slow)
        if fe and se:
            macd_vals.append(fe - se)
    if len(macd_vals) < signal:
        return None, None, None
    k  = 2 / (signal + 1)
    sl = sum(macd_vals[:signal]) / signal
    for v in macd_vals[signal:]:
        sl = v * k + sl * (1 - k)
    hist = macd_line - sl
    return macd_line, sl, hist

def get_rsi(candles, idx, period=14):
    if idx < period + 1:
        return None
    closes = [float(candles[i]['close']) for i in range(idx - period, idx + 1)]
    gains = losses = 0
    for i in range(1, len(closes)):
        d = closes[i] - closes[i - 1]
        if d > 0: gains  += d
        else:     losses -= d
    if losses == 0:
        return 100
    rs  = (gains / period) / (losses / period)
    return 100 - (100 / (1 + rs))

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


# ══════════════════════════════════════════════════════════════════
# STRATEGY 1 — MACD CROSS + EMA TREND
# MACD line crosses signal line in direction of EMA21 trend.
# More entries than EMA pullback alone.
# ══════════════════════════════════════════════════════════════════
def macd_ema_signal(candles, idx, cfg):
    if idx < 50:
        return None

    POINT = cfg["point_size"]
    TP    = cfg["tp_pts"] * POINT
    SL    = cfg["sl_pts"] * POINT

    macd, sig, hist  = get_macd(candles, idx,     12, 26, 9)
    macd1, sig1, hist1 = get_macd(candles, idx - 1, 12, 26, 9)
    ema21 = get_ema(candles, idx, 21)
    if None in (macd, sig, macd1, sig1, ema21):
        return None

    cl1   = float(candles[idx]['close'])
    entry = float(candles[idx + 1]['open'])

    # Bullish cross: MACD crosses above signal + price above EMA21
    if macd1 < sig1 and macd > sig and cl1 > ema21:
        return ("buy",  entry - SL, entry + TP)

    # Bearish cross: MACD crosses below signal + price below EMA21
    if macd1 > sig1 and macd < sig and cl1 < ema21:
        return ("sell", entry + SL, entry - TP)

    return None


# ══════════════════════════════════════════════════════════════════
# STRATEGY 2 — RSI PULLBACK IN TREND
# EMA50 sets trend. RSI dips to oversold in uptrend = buy.
# RSI rallies to overbought in downtrend = sell.
# Catches more entries than waiting for EMA touch.
# ══════════════════════════════════════════════════════════════════
def rsi_pullback_signal(candles, idx, cfg):
    if idx < 55:
        return None

    POINT    = cfg["point_size"]
    TP       = cfg["tp_pts"] * POINT
    SL       = cfg["sl_pts"] * POINT
    rsi_ob   = cfg.get("rsi_ob", 65)
    rsi_os   = cfg.get("rsi_os", 35)

    rsi   = get_rsi(candles, idx,     14)
    rsi1  = get_rsi(candles, idx - 1, 14)
    ema50 = get_ema(candles, idx, 50)
    ema21 = get_ema(candles, idx, 21)
    if None in (rsi, rsi1, ema50, ema21):
        return None

    c1    = candles[idx]
    cl1   = float(c1['close'])
    o1    = float(c1['open'])
    h1    = float(c1['high'])
    l1    = float(c1['low'])
    range1 = h1 - l1
    entry = float(candles[idx + 1]['open'])
    body_ratio = abs(cl1 - o1) / range1 if range1 > 0 else 0

    # BUY: uptrend (price > EMA50) + RSI was oversold + now recovering + bullish bar
    if cl1 > ema50 and rsi1 < rsi_os and rsi > rsi1 and cl1 > o1 and body_ratio >= 0.4:
        return ("buy",  entry - SL, entry + TP)

    # SELL: downtrend (price < EMA50) + RSI was overbought + now falling + bearish bar
    if cl1 < ema50 and rsi1 > rsi_ob and rsi < rsi1 and cl1 < o1 and body_ratio >= 0.4:
        return ("sell", entry + SL, entry - TP)

    return None


# ══════════════════════════════════════════════════════════════════
# STRATEGY 3 — MASTER CONFLUENCE (6-Factor Score)
# Each factor adds 1 point. Buy/Sell when score ≥ min_score.
#
#  Factor 1: EMA21 trend (price above/below)
#  Factor 2: EMA50 trend (longer confirmation)
#  Factor 3: MACD histogram direction
#  Factor 4: RSI not against trade (< 60 for buy, > 40 for sell)
#  Factor 5: Pressure candle (body ratio ≥ threshold)
#  Factor 6: Bar range > ATR (momentum candle)
#
# Score 4/6 = good entry, 5/6 = strong, 6/6 = max conviction
# ══════════════════════════════════════════════════════════════════
def confluence_signal(candles, idx, cfg):
    if idx < 60:
        return None

    POINT     = cfg["point_size"]
    TP        = cfg["tp_pts"] * POINT
    SL        = cfg["sl_pts"] * POINT
    min_score = cfg.get("min_score", 4)
    body_th   = cfg.get("min_body_ratio", 0.45)

    c1    = candles[idx]
    o1, h1 = float(c1['open']), float(c1['high'])
    l1, cl1 = float(c1['low']), float(c1['close'])
    range1 = h1 - l1
    if range1 <= 0:
        return None

    body_ratio = abs(cl1 - o1) / range1
    is_bull    = cl1 > o1
    is_bear    = cl1 < o1

    ema21 = get_ema(candles, idx, 21)
    ema50 = get_ema(candles, idx, 50)
    rsi   = get_rsi(candles, idx, 14)
    atr   = get_atr(candles, idx, 14)
    _, _, hist  = get_macd(candles, idx,     12, 26, 9)
    _, _, hist1 = get_macd(candles, idx - 1, 12, 26, 9)

    if None in (ema21, ema50, rsi, atr, hist, hist1):
        return None

    entry = float(candles[idx + 1]['open'])

    # ── BUY SCORE ──────────────────────────────────────────────
    buy = 0
    buy += 1 if cl1 > ema21  else 0   # F1: above fast EMA
    buy += 1 if cl1 > ema50  else 0   # F2: above slow EMA
    buy += 1 if hist > 0     else 0   # F3: MACD bullish
    buy += 1 if rsi < 60     else 0   # F4: RSI not overbought
    buy += 1 if (is_bull and body_ratio >= body_th) else 0   # F5: bullish pressure candle
    buy += 1 if (is_bull and range1 > atr * 0.8) else 0     # F6: momentum bar

    # ── SELL SCORE ─────────────────────────────────────────────
    sell = 0
    sell += 1 if cl1 < ema21 else 0   # F1: below fast EMA
    sell += 1 if cl1 < ema50 else 0   # F2: below slow EMA
    sell += 1 if hist < 0    else 0   # F3: MACD bearish
    sell += 1 if rsi > 40    else 0   # F4: RSI not oversold
    sell += 1 if (is_bear and body_ratio >= body_th) else 0  # F5: bearish pressure candle
    sell += 1 if (is_bear and range1 > atr * 0.8) else 0    # F6: momentum bar

    if buy >= min_score and buy > sell:
        return ("buy",  entry - SL, entry + TP)
    if sell >= min_score and sell > buy:
        return ("sell", entry + SL, entry - TP)

    return None


# ══════════════════════════════════════════════════════════════════
# RUN ALL + COMPARE
# ══════════════════════════════════════════════════════════════════
if __name__ == "__main__":
    candles = load_candles(CANDLE_FILE)
    print()

    strategies = [
        (
            "MACD + EMA Trend      | All Hours",
            macd_ema_signal,
            {**BASE_CONFIG, "allowed_hours": []}
        ),
        (
            "RSI Pullback in Trend | All Hours",
            rsi_pullback_signal,
            {**BASE_CONFIG, "allowed_hours": [], "rsi_ob": 65, "rsi_os": 35}
        ),
        (
            "Confluence 4/6        | All Hours",
            confluence_signal,
            {**BASE_CONFIG, "allowed_hours": [], "min_score": 4, "min_body_ratio": 0.45}
        ),
        (
            "Confluence 5/6        | All Hours (strict)",
            confluence_signal,
            {**BASE_CONFIG, "allowed_hours": [], "min_score": 5, "min_body_ratio": 0.45}
        ),
        (
            "Confluence 4/6        | Hours 01,13,22",
            confluence_signal,
            {**BASE_CONFIG, "allowed_hours": [1, 13, 22], "min_score": 4, "min_body_ratio": 0.45}
        ),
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
        summary.append((name, total, round(wr, 1), round(pf, 2), round(result["equity"], 2)))

    print()
    print("=" * 72)
    print("  POWER STRATEGY COMPARISON — GOLD M10 (3 months, 0.01 lot)")
    print("=" * 72)
    print(f"  {'Strategy':<38} {'Trades':>7} {'WR%':>6} {'PF':>6} {'Net P&L':>10}")
    print("  " + "-" * 68)
    best_pnl = max(s[4] for s in summary)
    for s in sorted(summary, key=lambda x: -x[4]):
        tag = "  <-- BEST" if s[4] == best_pnl else ""
        print(f"  {s[0]:<38} {s[1]:>7} {s[2]:>5.1f}% {s[3]:>6.2f} ${s[4]:>9.2f}{tag}")
    print("=" * 72)
