"""
Strategy: Buying/Selling Pressure Scalper
Uses body ratio + wick dominance + ATR range surge + consecutive bars
"""
import sys, os
sys.path.insert(0, os.path.join(os.path.dirname(os.path.dirname(__file__)), "engine"))
from backtest_engine import load_candles, run_backtest, print_report

# ── CONFIG ────────────────────────────────────────────────────────
CANDLE_FILE = os.path.join(os.path.dirname(os.path.dirname(__file__)), "data", "GOLD_M10_90d.json")

CONFIG = {
    "lot_size":       0.01,
    "point_size":     0.01,
    "contract_size":  100,
    "max_open":       1,
    "cooldown_bars":  3,
    "breakeven_pts":  120,
    "allowed_hours":  [1, 13, 22],   # best hours from analysis

    # Strategy-specific
    "min_body_ratio":    0.55,
    "volume_lookback":   20,
    "range_multiplier":  1.4,
    "consecutive_bars":  2,
    "pressure_lookback": 3,
    "min_score":         3.0,
    "tp_pts":            400,
    "sl_pts":            150,
}

# ── STRATEGY FUNCTION ─────────────────────────────────────────────
def pressure_signal(candles, idx, cfg):
    """Returns (side, sl_price, tp_price) or None."""
    if idx < cfg["volume_lookback"] + cfg["pressure_lookback"] + 2:
        return None

    POINT = cfg["point_size"]
    c1    = candles[idx]
    o1, h1, l1, cl1 = float(c1['open']), float(c1['high']), float(c1['low']), float(c1['close'])
    range1 = h1 - l1
    if range1 <= 0:
        return None

    body_ratio = abs(cl1 - o1) / range1
    is_bull    = cl1 > o1
    is_bear    = cl1 < o1
    upper_wick = h1  - max(o1, cl1)
    lower_wick = min(o1, cl1) - l1

    buy_score = sell_score = 0.0

    # Factor 1: Body strength
    if body_ratio >= cfg["min_body_ratio"]:
        if is_bull: buy_score  += 1.0
        if is_bear: sell_score += 1.0

    # Factor 2: Wick dominance
    if is_bull and lower_wick < upper_wick * 1.5:
        buy_score  += 1.0
    if is_bear and upper_wick < lower_wick * 1.5:
        sell_score += 1.0

    # Factor 3: Bar range vs ATR (no volume from Deriv API)
    lk = cfg["volume_lookback"]
    avg_range = sum(
        float(candles[idx - i]['high']) - float(candles[idx - i]['low'])
        for i in range(2, 2 + lk)
    ) / lk
    if avg_range > 0 and (range1 / avg_range) >= cfg["range_multiplier"]:
        if is_bull: buy_score  += 1.0
        if is_bear: sell_score += 1.0

    # Factor 4: Consecutive pressure bars
    bull_c = bear_c = 0
    for i in range(idx - cfg["pressure_lookback"], idx + 1):
        if i < 0: continue
        ci  = candles[i]
        oi, hi, li, cli = float(ci['open']), float(ci['high']), float(ci['low']), float(ci['close'])
        ri  = hi - li
        if ri <= 0: continue
        bri = abs(cli - oi) / ri
        if bri >= cfg["min_body_ratio"] * 0.8:
            if cli > oi: bull_c += 1
            if cli < oi: bear_c += 1

    if bull_c >= cfg["consecutive_bars"]: buy_score  += 1.0
    if bear_c >= cfg["consecutive_bars"]: sell_score += 1.0

    # Entry
    entry = float(candles[idx + 1]['open'])
    tp_pts = cfg["tp_pts"]
    sl_pts = cfg["sl_pts"]

    if buy_score >= cfg["min_score"] and buy_score > sell_score:
        return ("buy",  entry - sl_pts * POINT, entry + tp_pts * POINT)
    if sell_score >= cfg["min_score"] and sell_score > buy_score:
        return ("sell", entry + sl_pts * POINT, entry - tp_pts * POINT)
    return None


# ── RUN ───────────────────────────────────────────────────────────
if __name__ == "__main__":
    candles = load_candles(CANDLE_FILE)
    result  = run_backtest(candles, pressure_signal, CONFIG)
    print_report(result, CONFIG, "Pressure Scalper | GOLD M10 | Hours: 01,13,22")
