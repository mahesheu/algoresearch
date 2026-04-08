"""
structural_strategies.py — Noise-reducing structural strategies for Gold M10

The problem with M10: no anchor = random signals.
These strategies use STRUCTURE as the anchor:

1. Asian Range Breakout    — London breaks Asian session range every day
2. PDH/PDL Bounce          — Previous day high/low = institutional levels
3. Fair Value Gap (FVG)    — Price fills institutional imbalances
4. H1 Trend + M10 Confluence — Higher timeframe trend filters M10 noise
"""
import sys, os
sys.path.insert(0, os.path.join(os.path.dirname(os.path.dirname(__file__)), "engine"))
from backtest_engine import load_candles, run_backtest, print_report
from datetime import datetime, timedelta
from collections import defaultdict

CANDLE_FILE = os.path.join(os.path.dirname(os.path.dirname(__file__)), "data", "GOLD_M10_90d.json")

BASE_CONFIG = {
    "lot_size":      0.01,
    "point_size":    0.01,
    "contract_size": 100,
    "max_open":      1,
    "cooldown_bars": 3,
    "breakeven_pts": 100,
    "sl_pts":        150,
    "tp_pts":        400,
}

# ── SHARED HELPERS ────────────────────────────────────────────────

def bar_dt(c):
    return datetime.utcfromtimestamp(c["epoch"])

def get_ema(values, period):
    """EMA on a list of floats."""
    if len(values) < period:
        return None
    k = 2 / (period + 1)
    e = sum(values[:period]) / period
    for v in values[period:]:
        e = v * k + e * (1 - k)
    return e

def get_atr(candles, idx, period=14):
    if idx < period + 1:
        return None
    trs = []
    for i in range(idx - period + 1, idx + 1):
        h  = float(candles[i]['high'])
        l  = float(candles[i]['low'])
        pc = float(candles[i-1]['close'])
        trs.append(max(h - l, abs(h - pc), abs(l - pc)))
    return sum(trs) / period


# ══════════════════════════════════════════════════════════════════
# PRE-COMPUTE: ASIAN RANGE per date
# Asian session = 00:00 to 05:59 UTC
# Computed once before backtest, stored in a dict by date string
# ══════════════════════════════════════════════════════════════════
def build_asian_ranges(candles):
    """Returns dict: date_str → {high, low, range}"""
    asian = defaultdict(lambda: {"high": -1e9, "low": 1e9})
    for c in candles:
        dt = bar_dt(c)
        if 0 <= dt.hour <= 5:
            d = dt.strftime("%Y-%m-%d")
            asian[d]["high"] = max(asian[d]["high"], float(c["high"]))
            asian[d]["low"]  = min(asian[d]["low"],  float(c["low"]))
    result = {}
    for d, v in asian.items():
        if v["high"] > -1e9 and v["low"] < 1e9:
            result[d] = {
                "high":  v["high"],
                "low":   v["low"],
                "range": v["high"] - v["low"]
            }
    return result


# ══════════════════════════════════════════════════════════════════
# PRE-COMPUTE: PREVIOUS DAY HIGH/LOW
# ══════════════════════════════════════════════════════════════════
def build_daily_levels(candles):
    """Returns dict: date_str → {high, low} of that full day."""
    daily = defaultdict(lambda: {"high": -1e9, "low": 1e9})
    for c in candles:
        d = bar_dt(c).strftime("%Y-%m-%d")
        daily[d]["high"] = max(daily[d]["high"], float(c["high"]))
        daily[d]["low"]  = min(daily[d]["low"],  float(c["low"]))
    result = {}
    for d, v in daily.items():
        if v["high"] > -1e9:
            result[d] = {"high": v["high"], "low": v["low"]}
    return result


# ══════════════════════════════════════════════════════════════════
# PRE-COMPUTE: H1 BARS from M10
# Aggregate 6 M10 bars per hour into H1 OHLC
# ══════════════════════════════════════════════════════════════════
def build_h1_bars(candles):
    """Returns list of H1 bars built from M10 data."""
    hour_groups = defaultdict(list)
    for c in candles:
        hour_key = c["epoch"] // 3600  # floor to hour
        hour_groups[hour_key].append(c)

    h1_bars = []
    for hour_key in sorted(hour_groups.keys()):
        bars = sorted(hour_groups[hour_key], key=lambda x: x["epoch"])
        h1_bars.append({
            "epoch": bars[0]["epoch"],
            "open":  float(bars[0]["open"]),
            "high":  max(float(b["high"]) for b in bars),
            "low":   min(float(b["low"])  for b in bars),
            "close": float(bars[-1]["close"]),
        })
    return h1_bars


def build_h1_ema_map(h1_bars, period=21):
    """
    For each H1 bar epoch, compute EMA21 on H1 closes up to that point.
    Returns dict: h1_epoch → ema_value
    """
    ema_map   = {}
    closes    = []
    ema_val   = None
    k         = 2 / (period + 1)

    for bar in h1_bars:
        closes.append(bar["close"])
        if len(closes) >= period:
            if ema_val is None:
                ema_val = sum(closes[-period:]) / period
            else:
                ema_val = bar["close"] * k + ema_val * (1 - k)
            ema_map[bar["epoch"]] = ema_val

    return ema_map


def get_h1_ema_at(m10_epoch, h1_ema_map):
    """Get the H1 EMA value valid at the time of an M10 bar."""
    hour_epoch = (m10_epoch // 3600) * 3600
    # Walk back up to 24 hours to find last available H1 EMA
    for offset in range(0, 25):
        key = hour_epoch - offset * 3600
        if key in h1_ema_map:
            return h1_ema_map[key]
    return None


# ══════════════════════════════════════════════════════════════════
# STRATEGY 1 — ASIAN RANGE BREAKOUT
#
# Asian session (00:00–05:59 UTC) sets a tight range.
# London open (07:00+) breaks this range with institutional volume.
# That break is real momentum, not M10 noise.
#
# BUY:  M10 bar closes above Asian high → price escaping upward
# SELL: M10 bar closes below Asian low  → price escaping downward
#
# SL: Inside Asian range (below Asian high for buy, above low for sell)
# TP: 1.5x to 2x Asian range height
# Only trade 07:00–14:00 UTC (London + NY open)
# One trade per day maximum
# ══════════════════════════════════════════════════════════════════
def make_asian_breakout(asian_ranges):
    traded_dates = set()

    def signal(candles, idx, cfg):
        if idx < 10:
            return None

        POINT = cfg["point_size"]
        c1    = candles[idx]
        dt    = bar_dt(c1)
        hour  = dt.hour
        date  = dt.strftime("%Y-%m-%d")

        # Only trade London + NY window
        if hour < 7 or hour > 14:
            return None

        # One trade per day
        if date in traded_dates:
            return None

        # Need today's Asian range
        if date not in asian_ranges:
            return None

        ar     = asian_ranges[date]
        ar_rng = ar["range"]

        # Minimum range — skip if Asian was too quiet (< 50 pts)
        if ar_rng < 50 * POINT:
            return None

        cl1   = float(c1["close"])
        entry = float(candles[idx + 1]["open"])
        tp_dist = ar_rng * cfg.get("tp_ratio", 1.5)
        sl_dist = ar_rng * 0.4   # SL = 40% inside range

        # BUY: close above Asian high
        if cl1 > ar["high"]:
            traded_dates.add(date)
            sl = entry - sl_dist
            tp = entry + tp_dist
            return ("buy", sl, tp)

        # SELL: close below Asian low
        if cl1 < ar["low"]:
            traded_dates.add(date)
            sl = entry + sl_dist
            tp = entry - tp_dist
            return ("sell", sl, tp)

        return None

    return signal


# ══════════════════════════════════════════════════════════════════
# STRATEGY 2 — PREVIOUS DAY HIGH/LOW (PDH/PDL)
#
# Yesterday's high and low are the most-watched institutional levels.
# Two setups:
#   BREAKOUT: price breaks PDH/PDL cleanly with a strong candle
#   BOUNCE:   price approaches PDH/PDL and rejects with reversal candle
#
# These levels cause real reactions because stop orders cluster there.
# ══════════════════════════════════════════════════════════════════
def make_pdhl(daily_levels):
    def signal(candles, idx, cfg):
        if idx < 10:
            return None

        POINT  = cfg["point_size"]
        TP     = cfg["tp_pts"] * POINT
        SL     = cfg["sl_pts"] * POINT
        body_th = cfg.get("min_body_ratio", 0.50)

        c1    = candles[idx]
        dt    = bar_dt(c1)
        today = dt.strftime("%Y-%m-%d")
        prev  = (datetime.utcfromtimestamp(c1["epoch"]) - timedelta(days=1)).strftime("%Y-%m-%d")

        if prev not in daily_levels:
            return None

        pdh  = daily_levels[prev]["high"]
        pdl  = daily_levels[prev]["low"]

        o1, h1  = float(c1["open"]), float(c1["high"])
        l1, cl1 = float(c1["low"]),  float(c1["close"])
        rng     = h1 - l1
        if rng <= 0:
            return None

        body_ratio = abs(cl1 - o1) / rng
        entry      = float(candles[idx + 1]["open"])
        proximity  = cfg.get("pdhl_proximity", 30) * POINT  # within 30 pts of level

        # ── BREAKOUT: close beyond PDH/PDL with strong candle ────
        if cl1 > pdh and cl1 > o1 and body_ratio >= body_th:
            return ("buy",  entry - SL, entry + TP)

        if cl1 < pdl and cl1 < o1 and body_ratio >= body_th:
            return ("sell", entry + SL, entry - TP)

        # ── BOUNCE: price near PDH/PDL, reversal candle ──────────
        # Near PDH → price rejected → sell
        if abs(h1 - pdh) <= proximity and cl1 < o1 and body_ratio >= body_th and cl1 < pdh:
            return ("sell", entry + SL, entry - TP)

        # Near PDL → price rejected → buy
        if abs(l1 - pdl) <= proximity and cl1 > o1 and body_ratio >= body_th and cl1 > pdl:
            return ("buy",  entry - SL, entry + TP)

        return None

    return signal


# ══════════════════════════════════════════════════════════════════
# STRATEGY 3 — FAIR VALUE GAP (FVG)
#
# An FVG forms when price moves so fast it leaves an imbalance:
#   Bullish FVG: Bar[i-2].high < Bar[i].low  → gap between bar i-2 and bar i
#   Bearish FVG: Bar[i-2].low  > Bar[i].high → gap between bar i-2 and bar i
#
# Smart money fills these gaps later. When price returns to an FVG zone:
#   - Enter in the direction of the original move (with the trend)
#   - SL beyond the FVG zone
#   - TP = 2x SL (the fill is confirmed, continuation expected)
#
# Only trade FVGs formed within last N bars (recent = more relevant)
# ══════════════════════════════════════════════════════════════════
def fvg_signal(candles, idx, cfg):
    if idx < 20:
        return None

    POINT    = cfg["point_size"]
    TP       = cfg["tp_pts"] * POINT
    SL       = cfg["sl_pts"] * POINT
    max_age  = cfg.get("fvg_max_age", 30)  # only look at FVGs < 30 bars old
    min_gap  = cfg.get("fvg_min_gap", 10)  # minimum gap size in points

    c_cur   = candles[idx]
    cur_h   = float(c_cur["high"])
    cur_l   = float(c_cur["low"])
    cur_cl  = float(c_cur["close"])
    cur_o   = float(c_cur["open"])
    entry   = float(candles[idx + 1]["open"])

    # Scan backwards for recent FVGs
    for j in range(idx - 2, max(idx - max_age, 2), -1):
        prev2_h = float(candles[j - 1]["high"])
        prev2_l = float(candles[j - 1]["low"])
        bar_h   = float(candles[j + 1]["high"])
        bar_l   = float(candles[j + 1]["low"])

        # ── BULLISH FVG: gap between [j-1].high and [j+1].low ────
        if prev2_h < bar_l:
            gap_top = bar_l
            gap_bot = prev2_h
            gap_sz  = (gap_top - gap_bot) / POINT

            if gap_sz < min_gap:
                continue

            # Current price entering the FVG from above (filling down into gap)
            in_gap = cur_l <= gap_top and cur_h >= gap_bot

            if in_gap and cur_cl > cur_o:   # bullish close inside gap = buy
                sl_price = gap_bot - 20 * POINT
                return ("buy", sl_price, entry + TP)

        # ── BEARISH FVG: gap between [j+1].high and [j-1].low ────
        if prev2_l > bar_h:
            gap_bot = bar_h
            gap_top = prev2_l
            gap_sz  = (gap_top - gap_bot) / POINT

            if gap_sz < min_gap:
                continue

            # Current price entering the FVG from below (filling up into gap)
            in_gap = cur_h >= gap_bot and cur_l <= gap_top

            if in_gap and cur_cl < cur_o:   # bearish close inside gap = sell
                sl_price = gap_top + 20 * POINT
                return ("sell", sl_price, entry - TP)

    return None


# ══════════════════════════════════════════════════════════════════
# STRATEGY 4 — H1 TREND FILTER + M10 CONFLUENCE
#
# This is the most powerful noise reducer:
# Use H1 EMA21 to define the real trend.
# Only take M10 signals that AGREE with the H1 trend.
# This filters ~50% of bad signals that go against the bigger move.
#
# H1 trend UP   (H1 close > H1 EMA21) → only take BUY signals on M10
# H1 trend DOWN (H1 close < H1 EMA21) → only take SELL signals on M10
#
# M10 entry: 3-factor mini confluence
#   1. M10 EMA21 in same direction as H1
#   2. Pressure candle (body ratio ≥ 0.45)
#   3. Bar range > 0.7x ATR14
# ══════════════════════════════════════════════════════════════════
def make_h1_trend_m10(h1_ema_map):
    def signal(candles, idx, cfg):
        if idx < 60:
            return None

        POINT    = cfg["point_size"]
        TP       = cfg["tp_pts"] * POINT
        SL       = cfg["sl_pts"] * POINT
        body_th  = cfg.get("min_body_ratio", 0.45)

        c1       = candles[idx]
        o1, h1   = float(c1["open"]), float(c1["high"])
        l1, cl1  = float(c1["low"]),  float(c1["close"])
        rng      = h1 - l1
        if rng <= 0:
            return None

        # H1 trend
        h1_ema = get_h1_ema_at(c1["epoch"], h1_ema_map)
        if h1_ema is None:
            return None

        h1_bull = cl1 > h1_ema   # price above H1 EMA = H1 uptrend
        h1_bear = cl1 < h1_ema

        # M10 mini confluence
        body_ratio = abs(cl1 - o1) / rng
        is_bull    = cl1 > o1
        is_bear    = cl1 < o1

        atr = get_atr(candles, idx, 14)
        if atr is None:
            return None

        # M10 EMA21
        m10_closes = [float(candles[i]["close"]) for i in range(max(0, idx-60), idx+1)]
        m10_ema21  = get_ema(m10_closes, 21)
        if m10_ema21 is None:
            return None

        entry = float(candles[idx + 1]["open"])

        # BUY: H1 uptrend + M10 EMA up + pressure bull candle + momentum
        if (h1_bull and
            cl1 > m10_ema21 and
            is_bull and body_ratio >= body_th and
            rng > atr * 0.7):
            return ("buy",  entry - SL, entry + TP)

        # SELL: H1 downtrend + M10 EMA down + pressure bear candle + momentum
        if (h1_bear and
            cl1 < m10_ema21 and
            is_bear and body_ratio >= body_th and
            rng > atr * 0.7):
            return ("sell", entry + SL, entry - TP)

        return None

    return signal


# ══════════════════════════════════════════════════════════════════
# RUN ALL
# ══════════════════════════════════════════════════════════════════
if __name__ == "__main__":
    candles = load_candles(CANDLE_FILE)
    print("\nPre-computing structural levels...")

    asian_ranges = build_asian_ranges(candles)
    daily_levels = build_daily_levels(candles)
    h1_bars      = build_h1_bars(candles)
    h1_ema_map   = build_h1_ema_map(h1_bars, period=21)

    print(f"  Asian ranges computed : {len(asian_ranges)} days")
    print(f"  Daily levels computed : {len(daily_levels)} days")
    print(f"  H1 bars built         : {len(h1_bars)} bars")
    print(f"  H1 EMA map            : {len(h1_ema_map)} entries")

    strategies = [
        (
            "Asian Range Breakout    | 07–14h only",
            make_asian_breakout(asian_ranges),
            {**BASE_CONFIG, "allowed_hours": [], "tp_ratio": 1.5,
             "sl_pts": 120, "tp_pts": 400}
        ),
        (
            "PDH/PDL Bounce+Break    | All Hours",
            make_pdhl(daily_levels),
            {**BASE_CONFIG, "allowed_hours": [], "min_body_ratio": 0.50,
             "pdhl_proximity": 30}
        ),
        (
            "PDH/PDL Bounce+Break    | Hours 07–17",
            make_pdhl(daily_levels),
            {**BASE_CONFIG, "allowed_hours": list(range(7, 18)),
             "min_body_ratio": 0.50, "pdhl_proximity": 30}
        ),
        (
            "Fair Value Gap (FVG)    | All Hours",
            fvg_signal,
            {**BASE_CONFIG, "allowed_hours": [], "fvg_max_age": 30,
             "fvg_min_gap": 10, "tp_pts": 400}
        ),
        (
            "Fair Value Gap (FVG)    | Hours 07–17",
            fvg_signal,
            {**BASE_CONFIG, "allowed_hours": list(range(7, 18)),
             "fvg_max_age": 30, "fvg_min_gap": 10, "tp_pts": 400}
        ),
        (
            "H1 Trend + M10 Entry    | All Hours",
            make_h1_trend_m10(h1_ema_map),
            {**BASE_CONFIG, "allowed_hours": [], "min_body_ratio": 0.45,
             "tp_pts": 400}
        ),
        (
            "H1 Trend + M10 Entry    | Block 09,10,21",
            make_h1_trend_m10(h1_ema_map),
            {**BASE_CONFIG,
             "allowed_hours": [h for h in range(24) if h not in [9, 10, 21]],
             "min_body_ratio": 0.45, "tp_pts": 400}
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
    print("=" * 76)
    print("  STRUCTURAL STRATEGY COMPARISON — GOLD M10 (3 months, 0.01 lot)")
    print("=" * 76)
    print(f"  {'Strategy':<42} {'Trades':>7} {'WR%':>6} {'PF':>6} {'Net P&L':>9}")
    print("  " + "-" * 72)
    best = max(s[4] for s in summary)
    for s in sorted(summary, key=lambda x: -x[4]):
        tag = "  <-- BEST" if s[4] == best else ""
        print(f"  {s[0]:<42} {s[1]:>7} {s[2]:>5.1f}% {s[3]:>6.2f} ${s[4]:>8.2f}{tag}")
    print("=" * 76)
