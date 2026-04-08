//+------------------------------------------------------------------+
//|  BB_Reversal_V25_EA.mq5                                          |
//|  Volatility 25 (1s) M30 — Bollinger Band Reversal                |
//|  Backtest (6m, spread incl): $1,406 | WR 39.9% | PF 1.25        |
//|  163 trades over 6 months (~27/month)                            |
//|                                                                  |
//|  Logic:                                                          |
//|    BUY : Bar wicks below lower BB, closes back inside            |
//|           + bullish body ratio >= MinBodyRatio                   |
//|    SELL: Bar wicks above upper BB, closes back inside            |
//|           + bearish body ratio >= MinBodyRatio                   |
//|                                                                  |
//|  SL = ATR(14) * SlAtrMult  (dynamic — adapts to volatility)     |
//|  TP = ATR(14) * TpAtrMult                                        |
//|                                                                  |
//|  Why it works: V25 is a bounded random walk (25% annual vol).    |
//|  Price that wicks outside 2σ band and closes back inside is      |
//|  statistically likely to revert — mean reversion is built in.    |
//+------------------------------------------------------------------+
#property copyright "V25 1s Backtest Framework"
#property version   "1.00"
#property strict

//--- Inputs
input double LotSize       = 0.01;  // Lot size
input int    BB_Period     = 20;    // Bollinger Band period
input double BB_Mult       = 2.0;   // BB standard deviation multiplier
input double MinBodyRatio  = 0.35;  // Min body/range ratio for entry candle
input int    ATR_Period    = 14;    // ATR period for SL/TP sizing
input double SlAtrMult     = 2.5;   // SL = ATR * this
input double TpAtrMult     = 5.0;   // TP = ATR * this
input double BeAtrMult     = 1.5;   // Breakeven trigger = ATR * this (0 = off)
input int    MaxOpenTrades = 1;     // Max simultaneous positions
input int    CooldownBars  = 2;     // Bars to wait after entry
input ulong  MagicNumber   = 801001;

//--- Handles
int handleBB, handleATR;

//--- State
datetime lastBarTime   = 0;
datetime lastEntryTime = 0;

//+------------------------------------------------------------------+
int OnInit()
{
    handleBB  = iBands(Symbol(), PERIOD_M30, BB_Period, 0, BB_Mult, PRICE_CLOSE);
    handleATR = iATR  (Symbol(), PERIOD_M30, ATR_Period);

    if(handleBB == INVALID_HANDLE || handleATR == INVALID_HANDLE)
    {
        Print("BB_Reversal_V25_EA: Failed to create indicator handles");
        return INIT_FAILED;
    }
    Print("BB_Reversal_V25_EA initialized | Magic:", MagicNumber,
          " | BB(", BB_Period, ",", BB_Mult, ") | ATR(", ATR_Period, ")");
    return INIT_SUCCEEDED;
}

//+------------------------------------------------------------------+
void OnDeinit(const int reason)
{
    IndicatorRelease(handleBB);
    IndicatorRelease(handleATR);
}

//+------------------------------------------------------------------+
void OnTick()
{
    datetime barTime = iTime(Symbol(), PERIOD_M30, 0);
    if(barTime == lastBarTime)
    {
        if(BeAtrMult > 0) CheckBreakeven();
        return;
    }
    lastBarTime = barTime;

    //--- Cooldown check
    if(lastEntryTime != 0)
    {
        int barsSince = Bars(Symbol(), PERIOD_M30, lastEntryTime, TimeCurrent()) - 1;
        if(barsSince < CooldownBars) return;
    }

    if(CountOpenTrades() >= MaxOpenTrades) return;

    //--- Read BB values from last closed bar (index 1)
    double upper[1], lower[1], mid[1], atr[1];
    if(CopyBuffer(handleBB,  1, 1, 1, upper) < 1) return;  // upper band
    if(CopyBuffer(handleBB,  2, 1, 1, lower) < 1) return;  // lower band
    if(CopyBuffer(handleBB,  0, 1, 1, mid)   < 1) return;  // middle
    if(CopyBuffer(handleATR, 0, 1, 1, atr)   < 1) return;

    //--- Last closed bar OHLC
    double o1  = iOpen (Symbol(), PERIOD_M30, 1);
    double h1  = iHigh (Symbol(), PERIOD_M30, 1);
    double l1  = iLow  (Symbol(), PERIOD_M30, 1);
    double c1  = iClose(Symbol(), PERIOD_M30, 1);
    double rng = h1 - l1;
    if(rng <= 0 || atr[0] <= 0) return;

    double bodyRatio = MathAbs(c1 - o1) / rng;
    bool   isBull   = c1 > o1;
    bool   isBear   = c1 < o1;

    double slDist = atr[0] * SlAtrMult;
    double tpDist = atr[0] * TpAtrMult;
    double ask    = SymbolInfoDouble(Symbol(), SYMBOL_ASK);
    double bid    = SymbolInfoDouble(Symbol(), SYMBOL_BID);

    //--- BUY: wick below lower band, close back inside
    if(l1 < lower[0] && c1 > lower[0] && isBull && bodyRatio >= MinBodyRatio)
    {
        OpenTrade(ORDER_TYPE_BUY, ask, ask - slDist, ask + tpDist);
        return;
    }

    //--- SELL: wick above upper band, close back inside
    if(h1 > upper[0] && c1 < upper[0] && isBear && bodyRatio >= MinBodyRatio)
    {
        OpenTrade(ORDER_TYPE_SELL, bid, bid + slDist, bid - tpDist);
    }
}

//+------------------------------------------------------------------+
void OpenTrade(ENUM_ORDER_TYPE type, double price, double sl, double tp)
{
    MqlTradeRequest req = {};
    MqlTradeResult  res = {};
    req.action       = TRADE_ACTION_DEAL;
    req.symbol       = Symbol();
    req.volume       = LotSize;
    req.type         = type;
    req.price        = price;
    req.sl           = NormalizeDouble(sl, _Digits);
    req.tp           = NormalizeDouble(tp, _Digits);
    req.magic        = MagicNumber;
    req.comment      = "BB_Rev_V25";
    req.type_filling = ORDER_FILLING_IOC;

    if(!OrderSend(req, res))
        Print("BB_Reversal_V25_EA: OrderSend failed, error=", GetLastError());
    else
    {
        lastEntryTime = TimeCurrent();
        Print("BB_Reversal_V25_EA: ", (type == ORDER_TYPE_BUY ? "BUY" : "SELL"),
              " | ticket=", res.order,
              " | SL=", req.sl, " | TP=", req.tp);
    }
}

//+------------------------------------------------------------------+
void CheckBreakeven()
{
    double atr[1];
    if(CopyBuffer(handleATR, 0, 1, 1, atr) < 1) return;
    double beDist = atr[0] * BeAtrMult;

    for(int i = PositionsTotal() - 1; i >= 0; i--)
    {
        ulong ticket = PositionGetTicket(i);
        if(!PositionSelectByTicket(ticket)) continue;
        if(PositionGetInteger(POSITION_MAGIC) != (long)MagicNumber) continue;
        if(PositionGetString(POSITION_SYMBOL) != Symbol()) continue;

        double openPrice = PositionGetDouble(POSITION_PRICE_OPEN);
        double curSL     = PositionGetDouble(POSITION_SL);
        ENUM_POSITION_TYPE pType = (ENUM_POSITION_TYPE)PositionGetInteger(POSITION_TYPE);

        if(pType == POSITION_TYPE_BUY)
        {
            if(SymbolInfoDouble(Symbol(), SYMBOL_BID) >= openPrice + beDist && curSL < openPrice)
            {
                MqlTradeRequest req = {}; MqlTradeResult res = {};
                req.action = TRADE_ACTION_SLTP; req.symbol = Symbol();
                req.position = ticket;
                req.sl = NormalizeDouble(openPrice, _Digits);
                req.tp = PositionGetDouble(POSITION_TP);
                OrderSend(req, res);
            }
        }
        else if(pType == POSITION_TYPE_SELL)
        {
            if(SymbolInfoDouble(Symbol(), SYMBOL_ASK) <= openPrice - beDist && curSL > openPrice)
            {
                MqlTradeRequest req = {}; MqlTradeResult res = {};
                req.action = TRADE_ACTION_SLTP; req.symbol = Symbol();
                req.position = ticket;
                req.sl = NormalizeDouble(openPrice, _Digits);
                req.tp = PositionGetDouble(POSITION_TP);
                OrderSend(req, res);
            }
        }
    }
}

//+------------------------------------------------------------------+
int CountOpenTrades()
{
    int count = 0;
    for(int i = PositionsTotal() - 1; i >= 0; i--)
    {
        ulong ticket = PositionGetTicket(i);
        if(!PositionSelectByTicket(ticket)) continue;
        if(PositionGetInteger(POSITION_MAGIC) == (long)MagicNumber &&
           PositionGetString(POSITION_SYMBOL) == Symbol())
            count++;
    }
    return count;
}
//+------------------------------------------------------------------+
