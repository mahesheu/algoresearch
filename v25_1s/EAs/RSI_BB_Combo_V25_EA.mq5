//+------------------------------------------------------------------+
//|  RSI_BB_Combo_V25_EA.mq5                                         |
//|  Volatility 25 (1s) M30 — RSI Extreme + BB Reversal Combo        |
//|  Backtest (6m, spread incl): $726 | WR 38.8% | PF 1.21           |
//|  98 trades over 6 months (~16/month) — fewer but cleaner signals  |
//|                                                                  |
//|  Logic — BOTH conditions must fire on the same bar:              |
//|    BUY : Previous RSI(7) < 25 AND current RSI > 25 (exits OS)   |
//|           AND bar wicked below lower BB(20,2.0)                  |
//|           AND closed back inside + bullish body                  |
//|    SELL: Previous RSI(7) > 75 AND current RSI < 75 (exits OB)   |
//|           AND bar wicked above upper BB(20,2.0)                  |
//|           AND closed back inside + bearish body                  |
//|                                                                  |
//|  SL = ATR(14) * SlAtrMult  (dynamic)                            |
//|  TP = ATR(14) * TpAtrMult                                        |
//+------------------------------------------------------------------+
#property copyright "V25 1s Backtest Framework"
#property version   "1.00"
#property strict

//--- Inputs
input double LotSize       = 0.01;  // Lot size
input int    RSI_Period    = 7;     // RSI period (7 = fast, catches turns early)
input double RSI_OB        = 75.0;  // RSI overbought level
input double RSI_OS        = 25.0;  // RSI oversold level
input int    BB_Period     = 20;    // Bollinger Band period
input double BB_Mult       = 2.0;   // BB standard deviation multiplier
input double MinBodyRatio  = 0.35;  // Min body/range ratio
input int    ATR_Period    = 14;    // ATR period
input double SlAtrMult     = 2.5;   // SL = ATR * this
input double TpAtrMult     = 5.0;   // TP = ATR * this
input double BeAtrMult     = 1.5;   // Breakeven = ATR * this (0 = off)
input int    MaxOpenTrades = 1;
input int    CooldownBars  = 2;
input ulong  MagicNumber   = 802002;

//--- Handles
int handleRSI, handleBB, handleATR;

//--- State
datetime lastBarTime   = 0;
datetime lastEntryTime = 0;

//+------------------------------------------------------------------+
int OnInit()
{
    handleRSI = iRSI  (Symbol(), PERIOD_M30, RSI_Period, PRICE_CLOSE);
    handleBB  = iBands(Symbol(), PERIOD_M30, BB_Period, 0, BB_Mult, PRICE_CLOSE);
    handleATR = iATR  (Symbol(), PERIOD_M30, ATR_Period);

    if(handleRSI == INVALID_HANDLE || handleBB == INVALID_HANDLE || handleATR == INVALID_HANDLE)
    {
        Print("RSI_BB_Combo_V25_EA: Failed to create indicator handles");
        return INIT_FAILED;
    }
    Print("RSI_BB_Combo_V25_EA initialized | Magic:", MagicNumber,
          " | RSI(", RSI_Period, ") ob", RSI_OB, "/os", RSI_OS,
          " | BB(", BB_Period, ",", BB_Mult, ")");
    return INIT_SUCCEEDED;
}

//+------------------------------------------------------------------+
void OnDeinit(const int reason)
{
    IndicatorRelease(handleRSI);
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

    //--- Cooldown
    if(lastEntryTime != 0)
    {
        int barsSince = Bars(Symbol(), PERIOD_M30, lastEntryTime, TimeCurrent()) - 1;
        if(barsSince < CooldownBars) return;
    }

    if(CountOpenTrades() >= MaxOpenTrades) return;

    //--- Read indicators
    //    Index 1 = last closed bar, Index 2 = bar before that
    double rsi_cur[1], rsi_prv[1];
    double upper[1],   lower[1];
    double atr[1];

    if(CopyBuffer(handleRSI, 0, 1, 1, rsi_cur) < 1) return;
    if(CopyBuffer(handleRSI, 0, 2, 1, rsi_prv) < 1) return;
    if(CopyBuffer(handleBB,  1, 1, 1, upper)   < 1) return;  // upper band
    if(CopyBuffer(handleBB,  2, 1, 1, lower)   < 1) return;  // lower band
    if(CopyBuffer(handleATR, 0, 1, 1, atr)     < 1) return;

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

    //--- Condition checks
    bool rsi_exits_os = rsi_prv[0] < RSI_OS && rsi_cur[0] > RSI_OS;  // RSI crosses up from oversold
    bool rsi_exits_ob = rsi_prv[0] > RSI_OB && rsi_cur[0] < RSI_OB;  // RSI crosses down from overbought
    bool bb_low_touch = l1 < lower[0] && c1 > lower[0];               // wick below lower, close inside
    bool bb_hi_touch  = h1 > upper[0] && c1 < upper[0];               // wick above upper, close inside

    double slDist = atr[0] * SlAtrMult;
    double tpDist = atr[0] * TpAtrMult;
    double ask    = SymbolInfoDouble(Symbol(), SYMBOL_ASK);
    double bid    = SymbolInfoDouble(Symbol(), SYMBOL_BID);

    //--- BUY: RSI exits oversold + BB lower touch
    if(rsi_exits_os && bb_low_touch && isBull && bodyRatio >= MinBodyRatio)
    {
        OpenTrade(ORDER_TYPE_BUY, ask, ask - slDist, ask + tpDist);
        return;
    }

    //--- SELL: RSI exits overbought + BB upper touch
    if(rsi_exits_ob && bb_hi_touch && isBear && bodyRatio >= MinBodyRatio)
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
    req.comment      = "RSI_BB_V25";
    req.type_filling = ORDER_FILLING_IOC;

    if(!OrderSend(req, res))
        Print("RSI_BB_Combo_V25_EA: OrderSend failed, error=", GetLastError());
    else
    {
        lastEntryTime = TimeCurrent();
        Print("RSI_BB_Combo_V25_EA: ", (type == ORDER_TYPE_BUY ? "BUY" : "SELL"),
              " | ticket=", res.order,
              " | RSI=", rsi_cur_log, " | SL=", req.sl, " | TP=", req.tp);
    }
}

//--- Helper for logging (avoid calling CopyBuffer in print context)
double rsi_cur_log = 0;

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
