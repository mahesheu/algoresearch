"""
backtest_engine.py — Reusable backtest engine
Loads saved candle JSON, runs any strategy, prints results.

Usage:
    from backtest_engine import load_candles, run_backtest, print_report
"""

import json
from datetime import datetime


def load_candles(filepath):
    with open(filepath) as f:
        data = json.load(f)
    candles = data["candles"]
    print(f"Loaded {len(candles)} candles | {data['label']} {data.get('timeframe','H1')}")
    print(f"From: {data['date_from']}  →  To: {data['date_to']}")
    return candles


def candle_dt(c):
    return datetime.utcfromtimestamp(c["epoch"])


def run_backtest(candles, strategy_fn, config):
    """
    Generic backtest runner.

    strategy_fn(candles, idx, config) → ("buy" | "sell" | None, sl, tp)
        Called on each bar. Returns signal + SL/TP levels (in price).
        Return None for no signal.

    config keys used here:
        lot_size       float
        point_size     float   (0.01 for XAUUSD)
        contract_size  float   (100 for XAUUSD)
        max_open       int
        cooldown_bars  int
        breakeven_pts  int     (0 = disabled)
        allowed_hours  list    ([] = all hours)
        spread_pts     int     (spread deducted per trade, default 40)
    """
    LOT        = config.get("lot_size", 0.01)
    POINT      = config.get("point_size", 0.01)
    CONTRACT   = config.get("contract_size", 100)
    MAX_OPEN   = config.get("max_open", 1)
    COOLDOWN   = config.get("cooldown_bars", 3)
    BE_TRIGGER = config.get("breakeven_pts", 0)
    HOURS      = config.get("allowed_hours", [])
    SPREAD_PNL = config.get("spread_pts", 40) * POINT * CONTRACT * LOT  # cost per trade

    trades    = []
    open_pos  = []
    equity    = 0.0
    cooldown  = 0
    wins = losses = be_exits = 0

    for i in range(50, len(candles) - 1):
        next_c   = candles[i + 1]
        entry_px = float(next_c["open"])
        h_next   = float(next_c["high"])
        l_next   = float(next_c["low"])
        bar_dt   = candle_dt(next_c)

        # ── Manage open positions ──────────────────────────────
        closed = []
        for pos in open_pos:
            hit_tp = hit_sl = False
            close_px = None

            if pos["side"] == "buy":
                # Breakeven
                if BE_TRIGGER > 0 and not pos["be_done"]:
                    if (h_next - pos["entry"]) / POINT >= BE_TRIGGER:
                        pos["sl"]      = pos["entry"]
                        pos["be_done"] = True
                if l_next <= pos["sl"]:
                    hit_sl = True; close_px = pos["sl"]
                elif h_next >= pos["tp"]:
                    hit_tp = True; close_px = pos["tp"]
            else:  # sell
                if BE_TRIGGER > 0 and not pos["be_done"]:
                    if (pos["entry"] - l_next) / POINT >= BE_TRIGGER:
                        pos["sl"]      = pos["entry"]
                        pos["be_done"] = True
                if h_next >= pos["sl"]:
                    hit_sl = True; close_px = pos["sl"]
                elif l_next <= pos["tp"]:
                    hit_tp = True; close_px = pos["tp"]

            if hit_tp or hit_sl:
                if pos["side"] == "buy":
                    pnl = (close_px - pos["entry"]) * CONTRACT * LOT - SPREAD_PNL
                else:
                    pnl = (pos["entry"] - close_px) * CONTRACT * LOT - SPREAD_PNL

                equity += pnl
                be_hit  = pos["be_done"] and hit_sl and abs(close_px - pos["entry"]) < POINT
                result  = "WIN" if hit_tp else ("BE" if be_hit else "LOSS")

                if hit_tp:   wins   += 1
                elif be_hit: be_exits += 1
                else:        losses += 1

                trades.append({
                    "date":    bar_dt.strftime("%Y-%m-%d %H:%M"),
                    "hour":    bar_dt.hour,
                    "weekday": bar_dt.weekday(),
                    "side":    pos["side"],
                    "entry":   pos["entry"],
                    "close":   close_px,
                    "pnl":     round(pnl, 4),
                    "result":  result,
                })
                closed.append(pos)

        if closed:
            cooldown = COOLDOWN
        open_pos = [p for p in open_pos if p not in closed]

        # ── Filters ───────────────────────────────────────────
        if cooldown > 0:
            cooldown -= 1
            continue

        if HOURS and bar_dt.hour not in HOURS:
            continue

        if len(open_pos) >= MAX_OPEN:
            continue

        # ── Strategy signal ───────────────────────────────────
        signal = strategy_fn(candles, i, config)
        if signal is None:
            continue

        side, sl, tp = signal
        open_pos.append({
            "side":    side,
            "entry":   entry_px,
            "sl":      sl if side == "buy" else sl,
            "tp":      tp,
            "be_done": False,
        })

    return {
        "trades":   trades,
        "wins":     wins,
        "losses":   losses,
        "be_exits": be_exits,
        "equity":   round(equity, 4),
    }


def print_report(result, config, strategy_name="Strategy"):
    trades   = result["trades"]
    wins     = result["wins"]
    losses   = result["losses"]
    be_exits = result["be_exits"]
    equity   = result["equity"]
    total    = wins + losses + be_exits

    win_rate = wins / total * 100 if total else 0
    avg_win  = (sum(t["pnl"] for t in trades if t["result"] == "WIN") / wins) if wins else 0
    avg_loss = (sum(t["pnl"] for t in trades if t["result"] == "LOSS") / losses) if losses else 0
    gross_w  = sum(t["pnl"] for t in trades if t["pnl"] > 0)
    gross_l  = abs(sum(t["pnl"] for t in trades if t["pnl"] < 0))
    pf       = gross_w / gross_l if gross_l > 0 else float("inf")
    lot      = config.get("lot_size", 0.01)

    print()
    print("=" * 60)
    print(f"  {strategy_name}")
    print("=" * 60)
    print(f"  Total Trades   : {total}  (~{total//3}/month)")
    print(f"  Wins           : {wins}")
    print(f"  Losses         : {losses}")
    print(f"  Breakeven      : {be_exits}")
    print(f"  Win Rate       : {win_rate:.1f}%")
    print(f"  Avg Win        : ${avg_win:.2f}")
    print(f"  Avg Loss       : ${avg_loss:.2f}")
    print(f"  Profit Factor  : {pf:.2f}")
    print(f"  Net P&L        : ${equity:.2f}  (lot {lot})")
    print("=" * 60)

    # Hourly P&L
    print()
    print(f"  {'Hr':>3}  {'Tr':>4}  {'W':>4}  {'L':>4}  {'WR%':>6}  {'P&L':>8}  {'PF':>5}")
    print("  " + "-" * 45)
    for h in range(24):
        ht = [t for t in trades if t["hour"] == h]
        if not ht: continue
        hw = sum(1 for t in ht if t["result"] == "WIN")
        hl = sum(1 for t in ht if t["result"] == "LOSS")
        hpnl = sum(t["pnl"] for t in ht)
        hgw  = sum(t["pnl"] for t in ht if t["pnl"] > 0)
        hgl  = abs(sum(t["pnl"] for t in ht if t["pnl"] < 0))
        hpf  = hgw / hgl if hgl > 0 else float("inf")
        flag = " <-- LOSING" if hpnl < 0 else (" BEST" if hpf > 2.5 and hw > 3 else "")
        print(f"  {h:>3}h  {len(ht):>4}  {hw:>4}  {hl:>4}  "
              f"{hw/len(ht)*100:>5.1f}%  ${hpnl:>6.2f}  {hpf:>5.2f}{flag}")

    # Day of week
    days = ["Mon","Tue","Wed","Thu","Fri","Sat","Sun"]
    print()
    print(f"  {'Day':<5}  {'Tr':>4}  {'W':>4}  {'L':>4}  {'WR%':>6}  {'P&L':>8}")
    print("  " + "-" * 37)
    for d in range(7):
        dt = [t for t in trades if t["weekday"] == d]
        if not dt: continue
        dw = sum(1 for t in dt if t["result"] == "WIN")
        dl = sum(1 for t in dt if t["result"] == "LOSS")
        print(f"  {days[d]:<5}  {len(dt):>4}  {dw:>4}  {dl:>4}  "
              f"{dw/len(dt)*100:>5.1f}%  ${sum(t['pnl'] for t in dt):>7.2f}")

    # Scaling
    POINT    = config.get("point_size", 0.01)
    CONTRACT = config.get("contract_size", 100)
    SL_PTS   = config.get("sl_pts", 150)
    print()
    print(f"  SCALING (based on ${equity:.2f} on lot {lot} over 3 months)")
    print(f"  {'Lot':>5}  {'3M P&L':>9}  {'Monthly':>9}  {'Cap(50xSL)':>11}")
    print("  " + "-" * 40)
    for l in [0.01, 0.05, 0.1, 0.5, 1.0]:
        scale  = l / lot
        p3m    = equity * scale
        pm     = p3m / 3
        cap    = SL_PTS * POINT * CONTRACT * l * 50
        print(f"  {l:>5.2f}  ${p3m:>8.2f}  ${pm:>8.2f}  ${cap:>10,.0f}")
