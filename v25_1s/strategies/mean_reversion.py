"""
mean_reversion.py — RSI Extreme + BB Reversal strategies for V25 (1s) M30
180-day dataset for statistical confidence.

Why mean-reversion on V25:
  - V25 is calibrated to 25% annualized volatility — it CANNOT trend forever
  - The algorithm is a bounded random walk — extremes must revert
  - RSI/BB extremes are mathematically reliable signals on bounded volatility
  - More data = more statistical confidence that any edge is real
"""
import sys, os
sys.path.insert(0, os.path.join(os.path.dirname(os.path.dirname(__file__)), "engine"))
from backtest_engine import load_candles, run_backtest, print_report
from datetime import datetime

CANDLE_FILE = os.path.join(os.path.dirname(os.path.dirname(__file__)), "data", "V25_1s_M30_180d.json")

BASE = {
    "lot_size":      0.01,
    "point_size":    1.0,
    "contract_size": 1.0,
    "max_open":      1,
    "cooldown_bars": 2,
    "breakeven_pts": 0,
    "spread_pts":    233,
}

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

def get_bb(candles, idx, period=20, mult=2.0):
    if idx < period: return None, None, None
    closes = [cl(candles[i]) for i in range(idx - period + 1, idx + 1)]
    mid = sum(closes) / period
    std = (sum((c - mid)**2 for c in closes) / period)**0.5
    return mid, mid + mult*std, mid - mult*std

def get_stoch_rsi(candles, idx, rsi_period=14, stoch_period=14):
    """StochRSI — RSI of RSI, catches overbought/oversold faster"""
    if idx < rsi_period + stoch_period + 5: return None
    rsi_vals = []
    for j in range(idx - stoch_period + 1, idx + 1):
        r = get_rsi(candles, j, rsi_period)
        if r is None: return None
        rsi_vals.append(r)
    if len(rsi_vals) < stoch_period: return None
    lo, hi = min(rsi_vals), max(rsi_vals)
    if hi == lo: return 50
    return (rsi_vals[-1] - lo) / (hi - lo) * 100


# ══════════════════════════════════════════════════════════════════
# S1 — RSI EXTREME REVERSAL
# Buy when RSI exits oversold, Sell when RSI exits overbought
# Confirmation: reversal body candle required
# ══════════════════════════════════════════════════════════════════
def rsi_reversal_signal(candles, idx, cfg):
    if idx < 30: return None
    atr = get_atr(candles, idx, 14)
    if atr is None: return None

    rsi      = get_rsi(candles, idx,   cfg.get("rsi_period", 7))
    rsi_prev = get_rsi(candles, idx-1, cfg.get("rsi_period", 7))
    if None in (rsi, rsi_prev): return None

    ob  = cfg.get("rsi_ob",  75)
    os_ = cfg.get("rsi_os",  25)
    sl_atr = cfg.get("sl_atr", 2.5)
    tp_atr = cfg.get("tp_atr", 5.0)
    body_th = cfg.get("min_body_ratio", 0.35)

    c1 = candles[idx]
    o1, h1, l1, cl1 = o(c1), h(c1), l(c1), cl(c1)
    rng = h1 - l1
    if rng <= 0: return None
    body_ratio = abs(cl1 - o1) / rng
    entry = o(candles[idx+1])

    # RSI exits oversold → BUY
    if rsi_prev < os_ and rsi > os_ and cl1 > o1 and body_ratio >= body_th:
        return ("buy",  entry - atr * sl_atr, entry + atr * tp_atr)

    # RSI exits overbought → SELL
    if rsi_prev > ob and rsi < ob and cl1 < o1 and body_ratio >= body_th:
        return ("sell", entry + atr * sl_atr, entry - atr * tp_atr)

    return None


# ══════════════════════════════════════════════════════════════════
# S2 — BB EXTREME TOUCH REVERSAL
# Price wicks outside BB band then closes back inside with reversal body
# ══════════════════════════════════════════════════════════════════
def bb_reversal_signal(candles, idx, cfg):
    if idx < 25: return None
    atr = get_atr(candles, idx, 14)
    if atr is None: return None

    bb_period = cfg.get("bb_period", 20)
    bb_mult   = cfg.get("bb_mult",   2.0)
    mid, upper, lower = get_bb(candles, idx, bb_period, bb_mult)
    if mid is None: return None

    sl_atr  = cfg.get("sl_atr",  2.5)
    tp_atr  = cfg.get("tp_atr",  5.0)
    body_th = cfg.get("min_body_ratio", 0.35)

    c1 = candles[idx]
    o1, h1, l1, cl1 = o(c1), h(c1), l(c1), cl(c1)
    rng = h1 - l1
    if rng <= 0: return None
    body_ratio = abs(cl1 - o1) / rng
    entry = o(candles[idx+1])

    # Wick below lower band, close back inside → BUY
    if l1 < lower and cl1 > lower and cl1 > o1 and body_ratio >= body_th:
        return ("buy",  entry - atr * sl_atr, entry + atr * tp_atr)

    # Wick above upper band, close back inside → SELL
    if h1 > upper and cl1 < upper and cl1 < o1 and body_ratio >= body_th:
        return ("sell", entry + atr * sl_atr, entry - atr * tp_atr)

    return None


# ══════════════════════════════════════════════════════════════════
# S3 — RSI + BB COMBO  (both must agree — highest quality signals)
# ══════════════════════════════════════════════════════════════════
def rsi_bb_combo(candles, idx, cfg):
    if idx < 30: return None
    atr = get_atr(candles, idx, 14)
    if atr is None: return None

    rsi      = get_rsi(candles, idx,   cfg.get("rsi_period", 7))
    rsi_prev = get_rsi(candles, idx-1, cfg.get("rsi_period", 7))
    ob  = cfg.get("rsi_ob",  75)
    os_ = cfg.get("rsi_os",  25)
    if None in (rsi, rsi_prev): return None

    bb_period = cfg.get("bb_period", 20)
    bb_mult   = cfg.get("bb_mult",   2.0)
    mid, upper, lower = get_bb(candles, idx, bb_period, bb_mult)
    if mid is None: return None

    sl_atr  = cfg.get("sl_atr",  2.5)
    tp_atr  = cfg.get("tp_atr",  5.0)
    body_th = cfg.get("min_body_ratio", 0.35)

    c1 = candles[idx]
    o1, h1, l1, cl1 = o(c1), h(c1), l(c1), cl(c1)
    rng = h1 - l1
    if rng <= 0: return None
    body_ratio = abs(cl1 - o1) / rng
    entry = o(candles[idx+1])

    rsi_os_exit = rsi_prev < os_ and rsi > os_
    rsi_ob_exit = rsi_prev > ob  and rsi < ob
    bb_low_touch = l1 < lower and cl1 > lower
    bb_hi_touch  = h1 > upper and cl1 < upper

    if rsi_os_exit and bb_low_touch and cl1 > o1 and body_ratio >= body_th:
        return ("buy",  entry - atr * sl_atr, entry + atr * tp_atr)
    if rsi_ob_exit and bb_hi_touch  and cl1 < o1 and body_ratio >= body_th:
        return ("sell", entry + atr * sl_atr, entry - atr * tp_atr)
    return None


# ══════════════════════════════════════════════════════════════════
# S4 — STOCH RSI REVERSAL  (faster signals — catches turns earlier)
# ══════════════════════════════════════════════════════════════════
def stoch_rsi_reversal(candles, idx, cfg):
    if idx < 40: return None
    atr = get_atr(candles, idx, 14)
    if atr is None: return None

    srsi      = get_stoch_rsi(candles, idx,   cfg.get("rsi_period", 14), 14)
    srsi_prev = get_stoch_rsi(candles, idx-1, cfg.get("rsi_period", 14), 14)
    if None in (srsi, srsi_prev): return None

    ob  = cfg.get("srsi_ob", 80)
    os_ = cfg.get("srsi_os", 20)
    sl_atr  = cfg.get("sl_atr", 2.5)
    tp_atr  = cfg.get("tp_atr", 5.0)
    body_th = cfg.get("min_body_ratio", 0.35)

    c1 = candles[idx]
    o1, h1, l1, cl1 = o(c1), h(c1), l(c1), cl(c1)
    rng = h1 - l1
    if rng <= 0: return None
    body_ratio = abs(cl1 - o1) / rng
    entry = o(candles[idx+1])

    if srsi_prev < os_ and srsi > os_ and cl1 > o1 and body_ratio >= body_th:
        return ("buy",  entry - atr * sl_atr, entry + atr * tp_atr)
    if srsi_prev > ob  and srsi < ob  and cl1 < o1 and body_ratio >= body_th:
        return ("sell", entry + atr * sl_atr, entry - atr * tp_atr)
    return None


# ══════════════════════════════════════════════════════════════════
# S5 — LIQUIDITY SWEEP (from 90d test — carry forward to 180d)
# ══════════════════════════════════════════════════════════════════
def liquidity_sweep_signal(candles, idx, cfg):
    if idx < 30: return None
    c1 = candles[idx]
    o1, h1, l1, cl1 = o(c1), h(c1), l(c1), cl(c1)
    rng = h1 - l1
    if rng <= 0: return None
    atr = get_atr(candles, idx, 14)
    if atr is None: return None

    body_ratio = abs(cl1 - o1) / rng
    body_th    = cfg.get("min_body_ratio", 0.35)
    lookback   = cfg.get("sweep_lookback", 12)
    min_wick   = cfg.get("min_wick_atr", 0.3)
    max_wick   = cfg.get("max_wick_atr", 2.5)
    tp_atr     = cfg.get("tp_atr", 4.0)
    sl_buf     = cfg.get("sl_buffer_atr", 0.5)

    swing_high = max(h(candles[i]) for i in range(idx - lookback, idx))
    swing_low  = min(l(candles[i]) for i in range(idx - lookback, idx))
    entry      = o(candles[idx+1])

    wick_below = swing_low - l1
    if (l1 < swing_low and cl1 > swing_low and cl1 > o1 and body_ratio >= body_th and
            atr * min_wick <= wick_below <= atr * max_wick):
        return ("buy",  l1 - atr * sl_buf, entry + atr * tp_atr)

    wick_above = h1 - swing_high
    if (h1 > swing_high and cl1 < swing_high and cl1 < o1 and body_ratio >= body_th and
            atr * min_wick <= wick_above <= atr * max_wick):
        return ("sell", h1 + atr * sl_buf, entry - atr * tp_atr)

    return None


# ══════════════════════════════════════════════════════════════════
# RUN ALL
# ══════════════════════════════════════════════════════════════════
if __name__ == "__main__":
    candles = load_candles(CANDLE_FILE)
    print(f"\n  {len(candles)} bars | 6 months | 24/7 synthetic\n")

    strategies = [
        ("RSI Reversal     | p7  ob75/os25",  rsi_reversal_signal,
         {**BASE, "rsi_period": 7,  "rsi_ob": 75, "rsi_os": 25, "sl_atr": 2.5, "tp_atr": 5.0, "min_body_ratio": 0.35}),

        ("RSI Reversal     | p14 ob75/os25",  rsi_reversal_signal,
         {**BASE, "rsi_period": 14, "rsi_ob": 75, "rsi_os": 25, "sl_atr": 2.5, "tp_atr": 5.0, "min_body_ratio": 0.35}),

        ("RSI Reversal     | p7  ob80/os20",  rsi_reversal_signal,
         {**BASE, "rsi_period": 7,  "rsi_ob": 80, "rsi_os": 20, "sl_atr": 2.5, "tp_atr": 5.0, "min_body_ratio": 0.35}),

        ("BB Reversal      | 20p 2.0x",       bb_reversal_signal,
         {**BASE, "bb_period": 20, "bb_mult": 2.0, "sl_atr": 2.5, "tp_atr": 5.0, "min_body_ratio": 0.35}),

        ("BB Reversal      | 20p 2.5x",       bb_reversal_signal,
         {**BASE, "bb_period": 20, "bb_mult": 2.5, "sl_atr": 2.5, "tp_atr": 5.0, "min_body_ratio": 0.35}),

        ("BB Reversal      | 20p 2.0x tight", bb_reversal_signal,
         {**BASE, "bb_period": 20, "bb_mult": 2.0, "sl_atr": 2.0, "tp_atr": 5.0, "min_body_ratio": 0.45}),

        ("RSI + BB Combo   | p7  ob75/os25",  rsi_bb_combo,
         {**BASE, "rsi_period": 7,  "rsi_ob": 75, "rsi_os": 25,
          "bb_period": 20, "bb_mult": 2.0, "sl_atr": 2.5, "tp_atr": 5.0, "min_body_ratio": 0.35}),

        ("RSI + BB Combo   | p14 ob70/os30",  rsi_bb_combo,
         {**BASE, "rsi_period": 14, "rsi_ob": 70, "rsi_os": 30,
          "bb_period": 20, "bb_mult": 2.0, "sl_atr": 2.5, "tp_atr": 5.0, "min_body_ratio": 0.35}),

        ("StochRSI Reversal| ob80/os20",      stoch_rsi_reversal,
         {**BASE, "rsi_period": 14, "srsi_ob": 80, "srsi_os": 20, "sl_atr": 2.5, "tp_atr": 5.0, "min_body_ratio": 0.35}),

        ("Liquidity Sweep  | 90d params",     liquidity_sweep_signal,
         {**BASE, "sweep_lookback": 12, "min_body_ratio": 0.35,
          "min_wick_atr": 0.3, "max_wick_atr": 2.5, "tp_atr": 4.0, "sl_buffer_atr": 0.5}),
    ]

    summary = []
    for name, fn, cfg in strategies:
        result  = run_backtest(candles, fn, cfg)
        print_report(result, cfg, f"V25_1s M30 180d | {name}")
        total = result["wins"] + result["losses"] + result["be_exits"]
        wr    = result["wins"] / total * 100 if total else 0
        gw    = sum(t["pnl"] for t in result["trades"] if t["pnl"] > 0)
        gl    = abs(sum(t["pnl"] for t in result["trades"] if t["pnl"] < 0))
        pf    = gw / gl if gl > 0 else float("inf")
        summary.append((name, total, round(wr,1), round(pf,2), round(result["equity"],2)))

    print()
    print("=" * 78)
    print("  V25 (1s) M30 — MEAN REVERSION | 6 months | 8,651 bars")
    print("  Spread 233pts deducted | ATR-based SL/TP")
    print("=" * 78)
    print(f"  {'Strategy':<40} {'Trades':>7} {'WR%':>6} {'PF':>6} {'P&L':>10}")
    print("  " + "-" * 72)
    best_pf  = max(s[3] for s in summary if s[1] >= 20)  # PF from strategies with enough trades
    best_pnl = max(s[4] for s in summary)
    for s in sorted(summary, key=lambda x: -x[4]):
        tag  = "  ★" if s[4] == best_pnl else ""
        low  = "  ⚠ low trades" if s[1] < 20 else ""
        pf_s = f"{s[3]:.2f}" if s[3] != float("inf") else "    ∞"
        print(f"  {s[0]:<40} {s[1]:>7} {s[2]:>5.1f}% {pf_s:>6} ${s[4]:>9.2f}{tag}{low}")
    print("=" * 78)
    print("\n  Strategies with < 20 trades flagged ⚠ — results not statistically reliable")
