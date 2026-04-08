"""
run_all.py — Run all strategy rounds and show master comparison
Usage: python3 run_all.py
"""
import sys, os
sys.path.insert(0, os.path.join(os.path.dirname(__file__), "engine"))
from backtest_engine import load_candles, run_backtest
from datetime import datetime

DATA_FILE = os.path.join(os.path.dirname(__file__), "data", "GOLD_M10_90d.json")

# Import all strategy rounds
sys.path.insert(0, os.path.join(os.path.dirname(__file__), "strategies"))
from round1_basic    import pressure_signal
from round1_compare  import ema_pullback_signal, bb_reversal_signal, orb_signal, three_bar_momentum_signal
from round2_power    import macd_ema_signal, rsi_pullback_signal, confluence_signal
from round3_smc      import engulfing_bb_signal, liquidity_sweep_signal, sweep_engulf_signal
from round4_structural import (build_asian_ranges, build_daily_levels, build_h1_bars,
                                build_h1_ema_map, make_asian_breakout, make_pdhl,
                                fvg_signal, make_h1_trend_m10)

BASE = {
    "lot_size": 0.01, "point_size": 0.01, "contract_size": 100,
    "max_open": 1, "cooldown_bars": 2, "breakeven_pts": 100,
    "sl_pts": 150, "tp_pts": 400,
}

if __name__ == "__main__":
    candles = load_candles(DATA_FILE)
    print("\nBuilding structural levels...")
    asian  = build_asian_ranges(candles)
    daily  = build_daily_levels(candles)
    h1b    = build_h1_bars(candles)
    h1ema  = build_h1_ema_map(h1b, 21)

    all_strategies = [
        # Round 1
        ("R1 | Pressure Scalper",       pressure_signal,           {**BASE, "allowed_hours": [1,13,22], "min_score":3.0, "min_body_ratio":0.55, "volume_lookback":20, "range_multiplier":1.4, "consecutive_bars":2, "pressure_lookback":3}),
        ("R1 | EMA Pullback",           ema_pullback_signal,       {**BASE, "allowed_hours": [1,13,22], "ema_period":21}),
        # Round 2
        ("R2 | MACD + EMA",             macd_ema_signal,           {**BASE, "allowed_hours": [], "max_open":2, "cooldown_bars":1}),
        ("R2 | RSI Pullback",           rsi_pullback_signal,       {**BASE, "allowed_hours": [], "rsi_ob":65, "rsi_os":35, "max_open":2, "cooldown_bars":1}),
        ("R2 | Confluence 4/6",         confluence_signal,         {**BASE, "allowed_hours": [], "min_score":4, "min_body_ratio":0.45, "max_open":2, "cooldown_bars":1, "tp_pts":350}),
        # Round 3
        ("R3 | Engulfing at BB",        engulfing_bb_signal,       {**BASE, "allowed_hours": [], "bb_period":20, "bb_mult":2.0}),
        ("R3 | Liquidity Sweep",        liquidity_sweep_signal,    {**BASE, "allowed_hours": [], "sweep_lookback":15, "min_body_ratio":0.40}),
        # Round 4
        ("R4 | Asian Range Breakout",   make_asian_breakout(asian),{**BASE, "allowed_hours": [], "tp_ratio":1.5, "sl_pts":120}),
        ("R4 | PDH/PDL",                make_pdhl(daily),          {**BASE, "allowed_hours": [], "min_body_ratio":0.50, "pdhl_proximity":30}),
        ("R4 | H1 Trend + M10",         make_h1_trend_m10(h1ema),  {**BASE, "allowed_hours": [], "min_body_ratio":0.45, "max_open":2, "cooldown_bars":1}),
    ]

    print(f"\n{'='*72}")
    print(f"  MASTER STRATEGY COMPARISON — GOLD M10 | {datetime.now().strftime('%Y-%m-%d')}")
    print(f"{'='*72}")
    print(f"  {'Strategy':<32} {'Trades':>7} {'WR%':>6} {'PF':>6} {'P&L':>9} {'Monthly':>9}")
    print(f"  {'-'*68}")

    results = []
    for name, fn, cfg in all_strategies:
        r     = run_backtest(candles, fn, cfg)
        total = r["wins"] + r["losses"] + r["be_exits"]
        wr    = r["wins"] / total * 100 if total else 0
        gw    = sum(t["pnl"] for t in r["trades"] if t["pnl"] > 0)
        gl    = abs(sum(t["pnl"] for t in r["trades"] if t["pnl"] < 0))
        pf    = gw / gl if gl > 0 else float("inf")
        pnl   = round(r["equity"], 2)
        monthly = round(pnl / 3, 2)
        results.append((name, total, round(wr,1), round(pf,2), pnl, monthly))

    for s in sorted(results, key=lambda x: -x[4]):
        tag = " ★" if s[4] == max(r[4] for r in results) else ""
        pf_str = f"{s[3]:.2f}" if s[3] != float("inf") else "  ∞"
        print(f"  {s[0]:<32} {s[1]:>7} {s[2]:>5.1f}% {pf_str:>6} ${s[4]:>8.2f} ${s[5]:>8.2f}{tag}")

    print(f"{'='*72}")
    print(f"\n  Lot 0.01 | SL 150pts=$1.50 | TP 400pts=$4.00 | 3-month period")
    print(f"  Scale to 0.1 lot = multiply all P&L × 10")
