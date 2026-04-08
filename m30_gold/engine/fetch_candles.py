"""
fetch_candles.py — Fetch M10 candles from Deriv and save as JSON
Run once. Reuse the file for all backtests.

Usage:
    python3 fetch_candles.py                    # Gold, 3 months
    python3 fetch_candles.py R_25 90            # Volatility 25, 3 months
    python3 fetch_candles.py frxXAUUSD 180      # Gold, 6 months
"""

import asyncio, json, time, sys, os
from datetime import datetime, timedelta
import websockets

DERIV_WS_URL = "wss://ws.binaryws.com/websockets/v3?app_id=1"
DATA_DIR = os.path.join(os.path.dirname(__file__), "..", "data")

SYMBOL_LABELS = {
    "frxXAUUSD": "GOLD",
    "R_25":      "V25",
    "R_75":      "V75",
    "R_100":     "V100",
    "frxEURUSD": "EURUSD",
    "frxGBPUSD": "GBPUSD",
}

async def fetch_all_candles(symbol, granularity, start_ts, end_ts):
    all_candles = []
    chunk_end   = end_ts
    chunk_num   = 0

    async with websockets.connect(DERIV_WS_URL) as ws:
        while chunk_end > start_ts:
            chunk_num += 1
            req = {
                "ticks_history":     symbol,
                "style":             "candles",
                "granularity":       granularity,
                "end":               chunk_end,
                "count":             5000,
                "adjust_start_time": 1
            }
            await ws.send(json.dumps(req))
            resp = json.loads(await ws.recv())

            if "error" in resp:
                print(f"  API error: {resp['error']['message']}")
                break

            candles = resp.get("candles", [])
            if not candles:
                print("  No more candles returned.")
                break

            # Filter to range
            candles = [c for c in candles if c["epoch"] >= start_ts]
            if not candles:
                break

            all_candles = candles + all_candles
            earliest    = candles[0]["epoch"]
            dt_str      = datetime.utcfromtimestamp(earliest).strftime("%Y-%m-%d %H:%M")
            print(f"  Chunk {chunk_num}: {len(candles)} candles | earliest {dt_str}")

            if earliest <= start_ts:
                break

            chunk_end = earliest - 1
            await asyncio.sleep(0.4)

    # Deduplicate + sort
    seen, unique = set(), []
    for c in all_candles:
        if c["epoch"] not in seen:
            seen.add(c["epoch"])
            unique.append(c)
    unique.sort(key=lambda x: x["epoch"])
    return unique


async def main():
    symbol      = sys.argv[1] if len(sys.argv) > 1 else "frxXAUUSD"
    days        = int(sys.argv[2]) if len(sys.argv) > 2 else 90
    granularity = 600   # 10 minutes

    end_ts   = int(time.time())
    start_ts = int((datetime.utcnow() - timedelta(days=days)).timestamp())

    label    = SYMBOL_LABELS.get(symbol, symbol)
    filename = f"{DATA_DIR}/{label}_M10_{days}d.json"

    os.makedirs(DATA_DIR, exist_ok=True)

    print("=" * 55)
    print(f"  Deriv Candle Fetcher")
    print(f"  Symbol      : {symbol} ({label})")
    print(f"  Timeframe   : M10 (600s)")
    print(f"  Period      : {datetime.utcfromtimestamp(start_ts).strftime('%Y-%m-%d')} "
          f"→ {datetime.utcfromtimestamp(end_ts).strftime('%Y-%m-%d')} ({days} days)")
    print(f"  Output file : {filename}")
    print("=" * 55)

    candles = await fetch_all_candles(symbol, granularity, start_ts, end_ts)

    if not candles:
        print("No data received. Check symbol name.")
        return

    date_from = datetime.utcfromtimestamp(candles[0]['epoch']).strftime('%Y-%m-%d %H:%M')
    date_to   = datetime.utcfromtimestamp(candles[-1]['epoch']).strftime('%Y-%m-%d %H:%M')

    output = {
        "symbol":      symbol,
        "label":       label,
        "granularity": granularity,
        "days":        days,
        "date_from":   date_from,
        "date_to":     date_to,
        "total_bars":  len(candles),
        "fetched_at":  datetime.utcnow().strftime('%Y-%m-%d %H:%M UTC'),
        "candles":     candles
    }

    with open(filename, "w") as f:
        json.dump(output, f)

    size_kb = os.path.getsize(filename) / 1024
    print(f"\n  Done!")
    print(f"  Total bars : {len(candles)}")
    print(f"  From       : {date_from}")
    print(f"  To         : {date_to}")
    print(f"  File size  : {size_kb:.1f} KB")
    print(f"  Saved to   : {filename}")
    print()
    print("  Use in backtest:")
    print(f'    data = load_candles("{filename}")')


asyncio.run(main())
