"""
all_strategies.py — All strategies adapted for GOLD M30
M30 differences vs M10:
  - Less noise, bigger swings
  - TP/SL wider (500/200 pts)
  - ATR multiplier can be lower (bars already larger)
  - Session signals cleaner — fewer false breaks
  - H4 trend replaces H1 as the anchor
"""
import sys, os
sys.path.insert(0, os.path.join(os.path.dirname(os.path.dirname(__file__)), "engine"))
from backtest_engine import load_candles, run_backtest, print_report
from datetime import datetime, timedelta
from collections import defaultdict

CANDLE_FILE = os.path.join(os.path.dirname(os.path.dirname(__file__)), "data", "GOLD_M30_90d.json")

BASE = {
    "lot_size":      0.01,
    "point_size":    0.01,
    "contract_size": 100,
    "max_open":      1,
    "cooldown_bars": 2,
    "breakeven_pts": 150,
    "sl_pts":        200,
    "tp_pts":        500,
}

# ── HELPERS ──────────────────────────────────────────────────────
def bar_dt(c):   return datetime.utcfromtimestamp(c["epoch"])
def o(c):        return float(c["open"])
def h(c):        return float(c["high"])
def l(c):        return float(c["low"])
def cl(c):       return float(c["close"])

def get_ema_list(values, period):
    if len(values) < period: return None
    k = 2 / (period + 1)
    e = sum(values[:period]) / period
    for v in values[period:]: e = v * k + e * (1 - k)
    return e

def get_atr(candles, idx, period=14):
    if idx < period + 1: return None
    trs = [max(h(candles[i]) - l(candles[i]),
               abs(h(candles[i]) - cl(candles[i-1])),
               abs(l(candles[i]) - cl(candles[i-1])))
           for i in range(idx - period + 1, idx + 1)]
    return sum(trs) / period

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
    fe1 = get_ema(candles, idx-1, fast)
    se1 = get_ema(candles, idx-1, slow)
    if None in (fe, se, fe1, se1): return None, None, None
    ml = fe - se
    ml1 = fe1 - se1
    vals = []
    for j in range(idx - signal*3, idx+1):
        if j < slow: continue
        a = get_ema(candles, j, fast)
        b = get_ema(candles, j, slow)
        if a and b: vals.append(a - b)
    if len(vals) < signal: return None, None, None
    k = 2 / (signal + 1)
    sl = sum(vals[:signal]) / signal
    for v in vals[signal:]: sl = v * k + sl * (1 - k)
    return ml, sl, ml - sl

def get_bb(candles, idx, period=20, mult=2.0):
    if idx < period: return None, None, None
    closes = [cl(candles[i]) for i in range(idx - period + 1, idx + 1)]
    mid = sum(closes) / period
    std = (sum((c - mid)**2 for c in closes) / period)**0.5
    return mid, mid + mult*std, mid - mult*std

# ── PRE-COMPUTE STRUCTURES ────────────────────────────────────────
def build_asian_ranges(candles):
    asian = defaultdict(lambda: {"high": -1e9, "low": 1e9})
    for c in candles:
        dt = bar_dt(c)
        if 0 <= dt.hour <= 5:
            d = dt.strftime("%Y-%m-%d")
            asian[d]["high"] = max(asian[d]["high"], h(c))
            asian[d]["low"]  = min(asian[d]["low"],  l(c))
    return {d: {"high": v["high"], "low": v["low"], "range": v["high"]-v["low"]}
            for d, v in asian.items() if v["high"] > -1e9}

def build_daily_levels(candles):
    daily = defaultdict(lambda: {"high": -1e9, "low": 1e9})
    for c in candles:
        d = bar_dt(c).strftime("%Y-%m-%d")
        daily[d]["high"] = max(daily[d]["high"], h(c))
        daily[d]["low"]  = min(daily[d]["low"],  l(c))
    return {d: v for d, v in daily.items() if v["high"] > -1e9}

def build_h4_bars(candles):
    groups = defaultdict(list)
    for c in candles:
        groups[c["epoch"] // 14400].append(c)
    h4 = []
    for k in sorted(groups):
        bars = sorted(groups[k], key=lambda x: x["epoch"])
        h4.append({"epoch": bars[0]["epoch"], "open": o(bars[0]),
                   "high": max(h(b) for b in bars), "low": min(l(b) for b in bars),
                   "close": cl(bars[-1])})
    return h4

def build_h4_ema_map(h4_bars, period=21):
    ema_map, closes, ema_val = {}, [], None
    k = 2 / (period + 1)
    for bar in h4_bars:
        closes.append(bar["close"])
        if len(closes) >= period:
            ema_val = sum(closes[-period:]) / period if ema_val is None else bar["close"] * k + ema_val * (1 - k)
            ema_map[bar["epoch"]] = ema_val
    return ema_map

def get_h4_ema_at(epoch, h4_ema_map):
    h4_epoch = (epoch // 14400) * 14400
    for offset in range(0, 25):
        key = h4_epoch - offset * 14400
        if key in h4_ema_map: return h4_ema_map[key]
    return None


# ══════════════════════════════════════════════════════════════════
# S1 — CONFLUENCE 4/6
# ══════════════════════════════════════════════════════════════════
def confluence_signal(candles, idx, cfg):
    if idx < 60: return None
    POINT = cfg["point_size"]
    TP, SL = cfg["tp_pts"] * POINT, cfg["sl_pts"] * POINT
    body_th = cfg.get("min_body_ratio", 0.45)

    c1 = candles[idx]
    o1, h1, l1, cl1 = o(c1), h(c1), l(c1), cl(c1)
    rng = h1 - l1
    if rng <= 0: return None

    body_ratio = abs(cl1 - o1) / rng
    is_bull, is_bear = cl1 > o1, cl1 < o1

    ema21 = get_ema(candles, idx, 21)
    ema50 = get_ema(candles, idx, 50)
    rsi   = get_rsi(candles, idx, 14)
    atr   = get_atr(candles, idx, 14)
    _, _, hist  = get_macd(candles, idx)
    _, _, hist1 = get_macd(candles, idx-1)
    if None in (ema21, ema50, rsi, atr, hist, hist1): return None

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

    min_score = cfg.get("min_score", 4)
    if buy >= min_score and buy > sell:
        return ("buy",  entry - SL, entry + TP)
    if sell >= min_score and sell > buy:
        return ("sell", entry + SL, entry - TP)
    return None


# ══════════════════════════════════════════════════════════════════
# S2 — H4 TREND + M30 ENTRY  (H4 replaces H1 for M30 timeframe)
# ══════════════════════════════════════════════════════════════════
def make_h4_trend_m30(h4_ema_map):
    def signal(candles, idx, cfg):
        if idx < 60: return None
        POINT = cfg["point_size"]
        TP, SL = cfg["tp_pts"] * POINT, cfg["sl_pts"] * POINT
        body_th = cfg.get("min_body_ratio", 0.45)

        c1 = candles[idx]
        o1, h1, l1, cl1 = o(c1), h(c1), l(c1), cl(c1)
        rng = h1 - l1
        if rng <= 0: return None

        h4_ema = get_h4_ema_at(c1["epoch"], h4_ema_map)
        if h4_ema is None: return None

        body_ratio = abs(cl1 - o1) / rng
        is_bull, is_bear = cl1 > o1, cl1 < o1
        atr = get_atr(candles, idx, 14)
        if atr is None: return None

        m30_closes = [cl(candles[i]) for i in range(max(0, idx-60), idx+1)]
        m30_ema21 = get_ema_list(m30_closes, 21)
        if m30_ema21 is None: return None

        entry = o(candles[idx+1])
        h4_up   = cl1 > h4_ema
        h4_down = cl1 < h4_ema

        if h4_up   and cl1 > m30_ema21 and is_bull and body_ratio >= body_th and rng > atr * 0.6:
            return ("buy",  entry - SL, entry + TP)
        if h4_down and cl1 < m30_ema21 and is_bear and body_ratio >= body_th and rng > atr * 0.6:
            return ("sell", entry + SL, entry - TP)
        return None
    return signal


# ══════════════════════════════════════════════════════════════════
# S3 — PDH/PDL BOUNCE + BREAKOUT
# ══════════════════════════════════════════════════════════════════
def make_pdhl(daily_levels):
    def signal(candles, idx, cfg):
        if idx < 10: return None
        POINT = cfg["point_size"]
        TP, SL = cfg["tp_pts"] * POINT, cfg["sl_pts"] * POINT
        body_th = cfg.get("min_body_ratio", 0.50)
        prox    = cfg.get("pdhl_proximity", 50) * POINT   # wider for M30

        c1 = candles[idx]
        dt = bar_dt(c1)
        prev = (dt - timedelta(days=1)).strftime("%Y-%m-%d")
        if prev not in daily_levels: return None

        pdh = daily_levels[prev]["high"]
        pdl = daily_levels[prev]["low"]
        o1, h1, l1, cl1 = o(c1), h(c1), l(c1), cl(c1)
        rng = h1 - l1
        if rng <= 0: return None
        body_ratio = abs(cl1 - o1) / rng
        is_bull, is_bear = cl1 > o1, cl1 < o1
        entry = o(candles[idx+1])

        # Breakout
        if cl1 > pdh and is_bull and body_ratio >= body_th:
            return ("buy",  entry - SL, entry + TP)
        if cl1 < pdl and is_bear and body_ratio >= body_th:
            return ("sell", entry + SL, entry - TP)
        # Bounce
        if abs(l1 - pdl) <= prox and is_bull and body_ratio >= body_th and cl1 > pdl:
            return ("buy",  entry - SL, entry + TP)
        if abs(h1 - pdh) <= prox and is_bear and body_ratio >= body_th and cl1 < pdh:
            return ("sell", entry + SL, entry - TP)
        return None
    return signal


# ══════════════════════════════════════════════════════════════════
# S4 — ASIAN RANGE BREAKOUT
# ══════════════════════════════════════════════════════════════════
def make_asian_breakout(asian_ranges):
    traded_dates = set()
    def signal(candles, idx, cfg):
        if idx < 5: return None
        POINT = cfg["point_size"]
        c1 = candles[idx]
        dt = bar_dt(c1)
        if dt.hour < 7 or dt.hour > 16: return None
        date = dt.strftime("%Y-%m-%d")
        if date in traded_dates: return None
        if date not in asian_ranges: return None
        ar = asian_ranges[date]
        if ar["range"] < 80 * POINT: return None   # wider min for M30

        cl1   = cl(c1)
        entry = o(candles[idx+1])
        tp_d  = ar["range"] * cfg.get("tp_ratio", 1.5)
        sl_d  = ar["range"] * 0.4

        if cl1 > ar["high"]:
            traded_dates.add(date)
            return ("buy",  entry - sl_d, entry + tp_d)
        if cl1 < ar["low"]:
            traded_dates.add(date)
            return ("sell", entry + sl_d, entry - tp_d)
        return None
    return signal


# ══════════════════════════════════════════════════════════════════
# S5 — EMA CROSSOVER  (21/50 cross — works well on M30)
# ══════════════════════════════════════════════════════════════════
def ema_cross_signal(candles, idx, cfg):
    if idx < 60: return None
    POINT = cfg["point_size"]
    TP, SL = cfg["tp_pts"] * POINT, cfg["sl_pts"] * POINT
    body_th = cfg.get("min_body_ratio", 0.40)

    ema21  = get_ema(candles, idx,   21)
    ema21p = get_ema(candles, idx-1, 21)
    ema50  = get_ema(candles, idx,   50)
    ema50p = get_ema(candles, idx-1, 50)
    if None in (ema21, ema21p, ema50, ema50p): return None

    c1 = candles[idx]
    o1, h1, l1, cl1 = o(c1), h(c1), l(c1), cl(c1)
    rng = h1 - l1
    if rng <= 0: return None
    body_ratio = abs(cl1 - o1) / rng
    entry = o(candles[idx+1])

    # Golden cross: EMA21 crosses above EMA50
    if ema21p < ema50p and ema21 > ema50 and cl1 > o1 and body_ratio >= body_th:
        return ("buy",  entry - SL, entry + TP)
    # Death cross: EMA21 crosses below EMA50
    if ema21p > ema50p and ema21 < ema50 and cl1 < o1 and body_ratio >= body_th:
        return ("sell", entry + SL, entry - TP)
    return None


# ══════════════════════════════════════════════════════════════════
# S6 — RSI DIVERGENCE + TREND  (M30 RSI signals are cleaner)
# ══════════════════════════════════════════════════════════════════
def rsi_trend_signal(candles, idx, cfg):
    if idx < 60: return None
    POINT = cfg["point_size"]
    TP, SL = cfg["tp_pts"] * POINT, cfg["sl_pts"] * POINT
    body_th = cfg.get("min_body_ratio", 0.40)
    rsi_ob  = cfg.get("rsi_ob", 65)
    rsi_os  = cfg.get("rsi_os", 35)

    rsi  = get_rsi(candles, idx,   14)
    rsi1 = get_rsi(candles, idx-1, 14)
    ema50 = get_ema(candles, idx,  50)
    if None in (rsi, rsi1, ema50): return None

    c1 = candles[idx]
    o1, h1, l1, cl1 = o(c1), h(c1), l(c1), cl(c1)
    rng = h1 - l1
    if rng <= 0: return None
    body_ratio = abs(cl1 - o1) / rng
    entry = o(candles[idx+1])

    if cl1 > ema50 and rsi1 < rsi_os and rsi > rsi1 and cl1 > o1 and body_ratio >= body_th:
        return ("buy",  entry - SL, entry + TP)
    if cl1 < ema50 and rsi1 > rsi_ob and rsi < rsi1 and cl1 < o1 and body_ratio >= body_th:
        return ("sell", entry + SL, entry - TP)
    return None


# ══════════════════════════════════════════════════════════════════
# S7 — BOLLINGER BAND REVERSAL  (wider bands suit M30)
# ══════════════════════════════════════════════════════════════════
def bb_reversal_signal(candles, idx, cfg):
    if idx < 25: return None
    POINT = cfg["point_size"]
    TP, SL = cfg["tp_pts"] * POINT, cfg["sl_pts"] * POINT
    body_th = cfg.get("min_body_ratio", 0.45)

    mid, upper, lower = get_bb(candles, idx, 20, cfg.get("bb_mult", 2.0))
    if mid is None: return None

    c1 = candles[idx]
    o1, h1, l1, cl1 = o(c1), h(c1), l(c1), cl(c1)
    rng = h1 - l1
    if rng <= 0: return None
    body_ratio = abs(cl1 - o1) / rng
    entry = o(candles[idx+1])

    if h1 >= upper and cl1 < o1 and body_ratio >= body_th and cl1 < upper:
        return ("sell", entry + SL, entry - TP)
    if l1 <= lower and cl1 > o1 and body_ratio >= body_th and cl1 > lower:
        return ("buy",  entry - SL, entry + TP)
    return None


# ══════════════════════════════════════════════════════════════════
# S8 — LIQUIDITY SWEEP  (M30 sweeps are more meaningful than M10)
# ══════════════════════════════════════════════════════════════════
def liquidity_sweep_signal(candles, idx, cfg):
    if idx < 30: return None
    POINT = cfg["point_size"]
    TP, SL = cfg["tp_pts"] * POINT, cfg["sl_pts"] * POINT
    lookback = cfg.get("sweep_lookback", 10)
    body_th  = cfg.get("min_body_ratio", 0.40)
    max_wick = cfg.get("max_wick_pts", 200)   # cap SL — skip if wick > 200 pts

    c1 = candles[idx]
    o1, h1, l1, cl1 = o(c1), h(c1), l(c1), cl(c1)
    rng = h1 - l1
    if rng <= 0: return None

    body_ratio = abs(cl1 - o1) / rng
    swing_high = max(h(candles[i]) for i in range(idx - lookback, idx))
    swing_low  = min(l(candles[i]) for i in range(idx - lookback, idx))
    atr = get_atr(candles, idx, 14)
    if atr is None: return None

    entry = o(candles[idx+1])

    # BUY sweep: wick below swing low, close back above
    wick_below = swing_low - l1
    if (l1 < swing_low and cl1 > swing_low and
        wick_below >= atr * 0.20 and wick_below <= max_wick * POINT and
        cl1 > o1 and body_ratio >= body_th):
        sl_price = l1 - 30 * POINT
        return ("buy", sl_price, entry + TP)

    # SELL sweep: wick above swing high, close back below
    wick_above = h1 - swing_high
    if (h1 > swing_high and cl1 < swing_high and
        wick_above >= atr * 0.20 and wick_above <= max_wick * POINT and
        cl1 < o1 and body_ratio >= body_th):
        sl_price = h1 + 30 * POINT
        return ("sell", sl_price, entry - TP)
    return None


# ══════════════════════════════════════════════════════════════════
# S9 — ORDER BLOCK (OB) REJECTION  (ICT/SMC concept — best on M30)
#
# Logic:
#   Bullish OB  = last bearish candle before a strong bullish impulse
#   Bearish OB  = last bullish candle before a strong bearish impulse
#
#   When price retraces back INTO the OB zone → expect rejection → enter.
#
#   Steps:
#   1. Scan back `ob_lookback` bars for an impulse (≥ atr * impulse_mult)
#   2. The candle just before the impulse is the OB candle
#   3. OB zone = [low(OB), high(OB)] for bullish OB
#   4. Current price must be inside that zone
#   5. Current bar must show a reversal candle (body in direction of trade)
# ══════════════════════════════════════════════════════════════════
def ob_rejection_signal(candles, idx, cfg):
    if idx < 40: return None
    POINT    = cfg["point_size"]
    TP, SL   = cfg["tp_pts"] * POINT, cfg["sl_pts"] * POINT
    body_th  = cfg.get("min_body_ratio", 0.40)
    lookback = cfg.get("ob_lookback", 20)      # bars to scan for impulse origin
    imp_mult = cfg.get("impulse_mult", 1.5)    # impulse must be > atr * this

    atr = get_atr(candles, idx, 14)
    if atr is None: return None

    c1 = candles[idx]
    o1, h1, l1, cl1 = o(c1), h(c1), l(c1), cl(c1)
    rng = h1 - l1
    if rng <= 0: return None
    body_ratio = abs(cl1 - o1) / rng
    entry = o(candles[idx+1])

    # ── search for a bullish OB: last bearish bar before a bullish impulse ──
    for i in range(idx - 2, idx - lookback, -1):
        if i < 2: break
        # impulse bar = bar after the OB
        imp_bar = candles[i + 1]
        imp_move = cl(imp_bar) - o(imp_bar)
        if imp_move < atr * imp_mult: continue           # not a strong bull impulse
        ob_bar = candles[i]
        if cl(ob_bar) >= o(ob_bar): continue             # OB must be bearish
        ob_high = h(ob_bar)
        ob_low  = l(ob_bar)
        # price must have moved away, then returned into OB zone
        # check that bars between OB and now went up then came back
        peak = max(h(candles[j]) for j in range(i+1, idx))
        if peak < ob_high + atr: continue                 # never really left the zone
        # current bar must be inside OB zone
        if not (l1 <= ob_high and h1 >= ob_low): continue
        # current bar must be a bullish reversal candle
        if cl1 > o1 and body_ratio >= body_th:
            return ("buy", entry - SL, entry + TP)
        break                                             # found OB, no signal — stop

    # ── search for a bearish OB: last bullish bar before a bearish impulse ──
    for i in range(idx - 2, idx - lookback, -1):
        if i < 2: break
        imp_bar = candles[i + 1]
        imp_move = o(imp_bar) - cl(imp_bar)
        if imp_move < atr * imp_mult: continue           # not a strong bear impulse
        ob_bar = candles[i]
        if cl(ob_bar) <= o(ob_bar): continue             # OB must be bullish
        ob_high = h(ob_bar)
        ob_low  = l(ob_bar)
        trough = min(l(candles[j]) for j in range(i+1, idx))
        if trough > ob_low - atr: continue               # never left the zone
        if not (l1 <= ob_high and h1 >= ob_low): continue
        if cl1 < o1 and body_ratio >= body_th:
            return ("sell", entry + SL, entry - TP)
        break

    return None


# ══════════════════════════════════════════════════════════════════
# S10 — OB REJECTION + H4 TREND FILTER  (best combo for M30)
# ══════════════════════════════════════════════════════════════════
def make_ob_h4_filtered(h4_ema_map):
    def signal(candles, idx, cfg):
        if idx < 40: return None
        POINT    = cfg["point_size"]
        TP, SL   = cfg["tp_pts"] * POINT, cfg["sl_pts"] * POINT
        body_th  = cfg.get("min_body_ratio", 0.40)
        lookback = cfg.get("ob_lookback", 20)
        imp_mult = cfg.get("impulse_mult", 1.5)

        atr = get_atr(candles, idx, 14)
        if atr is None: return None

        c1 = candles[idx]
        o1, h1, l1, cl1 = o(c1), h(c1), l(c1), cl(c1)
        rng = h1 - l1
        if rng <= 0: return None
        body_ratio = abs(cl1 - o1) / rng
        entry = o(candles[idx+1])

        h4_ema = get_h4_ema_at(c1["epoch"], h4_ema_map)
        if h4_ema is None: return None
        h4_up   = cl1 > h4_ema
        h4_down = cl1 < h4_ema

        # Bullish OB (only trade when H4 uptrend)
        if h4_up:
            for i in range(idx - 2, idx - lookback, -1):
                if i < 2: break
                imp_bar  = candles[i + 1]
                imp_move = cl(imp_bar) - o(imp_bar)
                if imp_move < atr * imp_mult: continue
                ob_bar = candles[i]
                if cl(ob_bar) >= o(ob_bar): continue
                ob_high = h(ob_bar)
                ob_low  = l(ob_bar)
                peak = max(h(candles[j]) for j in range(i+1, idx))
                if peak < ob_high + atr: continue
                if not (l1 <= ob_high and h1 >= ob_low): continue
                if cl1 > o1 and body_ratio >= body_th:
                    return ("buy", entry - SL, entry + TP)
                break

        # Bearish OB (only trade when H4 downtrend)
        if h4_down:
            for i in range(idx - 2, idx - lookback, -1):
                if i < 2: break
                imp_bar  = candles[i + 1]
                imp_move = o(imp_bar) - cl(imp_bar)
                if imp_move < atr * imp_mult: continue
                ob_bar = candles[i]
                if cl(ob_bar) <= o(ob_bar): continue
                ob_high = h(ob_bar)
                ob_low  = l(ob_bar)
                trough = min(l(candles[j]) for j in range(i+1, idx))
                if trough > ob_low - atr: continue
                if not (l1 <= ob_high and h1 >= ob_low): continue
                if cl1 < o1 and body_ratio >= body_th:
                    return ("sell", entry + SL, entry - TP)
                break

        return None
    return signal


# ══════════════════════════════════════════════════════════════════
# RUN ALL
# ══════════════════════════════════════════════════════════════════
if __name__ == "__main__":
    candles = load_candles(CANDLE_FILE)
    print("\nBuilding structural levels...")
    asian  = build_asian_ranges(candles)
    daily  = build_daily_levels(candles)
    h4b    = build_h4_bars(candles)
    h4ema  = build_h4_ema_map(h4b, 21)
    print(f"  Asian ranges : {len(asian)} days | Daily levels: {len(daily)} days")
    print(f"  H4 bars: {len(h4b)} | H4 EMA entries: {len(h4ema)}")

    strategies = [
        ("Confluence 4/6         | All hours",  confluence_signal,
         {**BASE, "allowed_hours": [], "min_score": 4, "min_body_ratio": 0.45, "max_open": 2, "cooldown_bars": 1}),

        ("Confluence 5/6         | All hours",  confluence_signal,
         {**BASE, "allowed_hours": [], "min_score": 5, "min_body_ratio": 0.45, "max_open": 2, "cooldown_bars": 1}),

        ("H4 Trend + M30 Entry   | All hours",  make_h4_trend_m30(h4ema),
         {**BASE, "allowed_hours": [], "min_body_ratio": 0.45, "max_open": 2, "cooldown_bars": 1}),

        ("PDH/PDL Bounce+Break   | All hours",  make_pdhl(daily),
         {**BASE, "allowed_hours": [], "min_body_ratio": 0.50, "pdhl_proximity": 50}),

        ("PDH/PDL Bounce+Break   | 07–17h",     make_pdhl(daily),
         {**BASE, "allowed_hours": list(range(7, 18)), "min_body_ratio": 0.50, "pdhl_proximity": 50}),

        ("Asian Range Breakout   | 07–16h",     make_asian_breakout(asian),
         {**BASE, "allowed_hours": [], "tp_ratio": 1.5, "sl_pts": 150}),

        ("EMA 21/50 Crossover    | All hours",  ema_cross_signal,
         {**BASE, "allowed_hours": [], "min_body_ratio": 0.40}),

        ("RSI Pullback in Trend  | All hours",  rsi_trend_signal,
         {**BASE, "allowed_hours": [], "rsi_ob": 65, "rsi_os": 35, "min_body_ratio": 0.40}),

        ("BB Reversal            | All hours",  bb_reversal_signal,
         {**BASE, "allowed_hours": [], "bb_mult": 2.0, "min_body_ratio": 0.45}),

        ("Liquidity Sweep (capped)| All hours", liquidity_sweep_signal,
         {**BASE, "allowed_hours": [], "sweep_lookback": 10, "min_body_ratio": 0.40, "max_wick_pts": 200}),

        ("OB Rejection           | All hours",  ob_rejection_signal,
         {**BASE, "allowed_hours": [], "ob_lookback": 20, "impulse_mult": 1.5, "min_body_ratio": 0.40}),

        ("OB Rejection + H4 Filt | All hours",  make_ob_h4_filtered(h4ema),
         {**BASE, "allowed_hours": [], "ob_lookback": 20, "impulse_mult": 1.5, "min_body_ratio": 0.40}),

        ("OB Rejection + H4 Filt | 07–20h",     make_ob_h4_filtered(h4ema),
         {**BASE, "allowed_hours": list(range(7, 21)), "ob_lookback": 20, "impulse_mult": 1.2, "min_body_ratio": 0.35}),
    ]

    summary = []
    for name, fn, cfg in strategies:
        result  = run_backtest(candles, fn, cfg)
        print_report(result, cfg, f"M30 | {name}")
        total = result["wins"] + result["losses"] + result["be_exits"]
        wr    = result["wins"] / total * 100 if total else 0
        gw    = sum(t["pnl"] for t in result["trades"] if t["pnl"] > 0)
        gl    = abs(sum(t["pnl"] for t in result["trades"] if t["pnl"] < 0))
        pf    = gw / gl if gl > 0 else float("inf")
        summary.append((name, total, round(wr,1), round(pf,2), round(result["equity"],2)))

    print()
    print("=" * 74)
    print("  M30 GOLD — STRATEGY COMPARISON (3 months, 0.01 lot)")
    print("  SL: 200pts=$2.00 | TP: 500pts=$5.00 | R:R = 1:2.5")
    print("=" * 74)
    print(f"  {'Strategy':<38} {'Trades':>7} {'WR%':>6} {'PF':>6} {'P&L':>9}")
    print("  " + "-" * 68)
    best = max(s[4] for s in summary)
    for s in sorted(summary, key=lambda x: -x[4]):
        tag = "  ★ BEST" if s[4] == best else ""
        pf_s = f"{s[3]:.2f}" if s[3] != float("inf") else "   ∞"
        print(f"  {s[0]:<38} {s[1]:>7} {s[2]:>5.1f}% {pf_s:>6} ${s[4]:>8.2f}{tag}")
    print("=" * 74)
