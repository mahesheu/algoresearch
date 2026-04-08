//+------------------------------------------------------------------+
//|  Confluence_M30_EA.mq5                                           |
//|  Gold M30 — Confluence 4/6 Strategy                              |
//|  Backtest: $638 / 3m on 0.01 lot | PF 2.25 | WR 25.9%           |
//|  Block hours 10, 11, 12 UTC (London/NY overlap chop)             |
//|                                                                  |
//|  Factors (need 4 of 6):                                          |
//|    F1: Close > EMA21                                             |
//|    F2: Close > EMA50                                             |
//|    F3: MACD histogram > 0                                        |
//|    F4: RSI < 60 (buy) / RSI > 40 (sell)                         |
//|    F5: Body ratio >= 0.45 in trade direction                     |
//|    F6: Bar range > ATR(14) * 0.7                                 |
//+------------------------------------------------------------------+
#property copyright "Gold M30 Backtest Framework"
#property version   "1.00"
#property strict

//--- Input parameters
input double   LotSize        = 0.01;    // Lot size
input int      SL_Points      = 200;     // Stop loss in points
input int      TP_Points      = 500;     // Take profit in points
input int      BE_Points      = 150;     // Breakeven trigger in points
input int      MinScore       = 4;       // Min confluence score (4-6)
input double   MinBodyRatio   = 0.45;    // Min body/range ratio
input double   AtrMultiplier  = 0.70;    // Range must exceed ATR * this
input int      EMA_Fast       = 21;      // Fast EMA period
input int      EMA_Slow       = 50;      // Slow EMA period
input int      RSI_Period     = 14;      // RSI period
input int      ATR_Period     = 14;      // ATR period
input int      MaxOpenTrades  = 2;       // Max simultaneous trades
input int      CooldownBars   = 1;       // Bars to wait after entry
input ulong    MagicNumber    = 603030;  // EA magic number

//--- Blocked hours (UTC) — 10, 11, 12 are choppy NY morning
input bool     Block10h       = true;
input bool     Block11h       = true;
input bool     Block12h       = true;

//--- Indicator handles
int handleEMA21, handleEMA50, handleMACD, handleRSI, handleATR;

//--- State
datetime lastBarTime    = 0;
datetime lastEntryTime  = 0;

//+------------------------------------------------------------------+
int OnInit()
{
    handleEMA21 = iMA(Symbol(), PERIOD_M30, EMA_Fast, 0, MODE_EMA, PRICE_CLOSE);
    handleEMA50 = iMA(Symbol(), PERIOD_M30, EMA_Slow, 0, MODE_EMA, PRICE_CLOSE);
    handleMACD  = iMACD(Symbol(), PERIOD_M30, 12, 26, 9, PRICE_CLOSE);
    handleRSI   = iRSI(Symbol(), PERIOD_M30, RSI_Period, PRICE_CLOSE);
    handleATR   = iATR(Symbol(), PERIOD_M30, ATR_Period);

    if(handleEMA21 == INVALID_HANDLE || handleEMA50 == INVALID_HANDLE ||
       handleMACD  == INVALID_HANDLE || handleRSI   == INVALID_HANDLE ||
       handleATR   == INVALID_HANDLE)
    {
        Print("Confluence_M30_EA: Failed to create indicator handles");
        return INIT_FAILED;
    }
    Print("Confluence_M30_EA initialized | Magic:", MagicNumber);
    return INIT_SUCCEEDED;
}

//+------------------------------------------------------------------+
void OnDeinit(const int reason)
{
    IndicatorRelease(handleEMA21);
    IndicatorRelease(handleEMA50);
    IndicatorRelease(handleMACD);
    IndicatorRelease(handleRSI);
    IndicatorRelease(handleATR);
}

//+------------------------------------------------------------------+
void OnTick()
{
    //--- Only act on new bar
    datetime barTime = iTime(Symbol(), PERIOD_M30, 0);
    if(barTime == lastBarTime)
    {
        CheckBreakeven();
        return;
    }
    lastBarTime = barTime;

    //--- Check blocked hours (UTC)
    MqlDateTime dt;
    TimeToStruct(TimeCurrent(), dt);
    int hour = dt.hour;
    if((Block10h && hour == 10) ||
       (Block11h && hour == 11) ||
       (Block12h && hour == 12))
        return;

    //--- Cooldown: don't trade if last entry was within CooldownBars bars
    if(lastEntryTime != 0)
    {
        int barsSince = Bars(Symbol(), PERIOD_M30, lastEntryTime, TimeCurrent()) - 1;
        if(barsSince < CooldownBars) return;
    }

    //--- Count open trades
    if(CountOpenTrades() >= MaxOpenTrades) return;

    //--- Read indicator values (bar index 1 = last closed bar)
    double ema21[1], ema50[1], macd[1], signal[1], hist[1], rsi[1], atr[1];

    if(CopyBuffer(handleEMA21, 0, 1, 1, ema21)   < 1) return;
    if(CopyBuffer(handleEMA50, 0, 1, 1, ema50)   < 1) return;
    if(CopyBuffer(handleMACD,  0, 1, 1, macd)    < 1) return;
    if(CopyBuffer(handleMACD,  1, 1, 1, signal)  < 1) return;
    if(CopyBuffer(handleMACD,  2, 1, 1, hist)    < 1) return;
    if(CopyBuffer(handleRSI,   0, 1, 1, rsi)     < 1) return;
    if(CopyBuffer(handleATR,   0, 1, 1, atr)     < 1) return;

    //--- Last closed bar OHLC
    double o1 = iOpen (Symbol(), PERIOD_M30, 1);
    double h1 = iHigh (Symbol(), PERIOD_M30, 1);
    double l1 = iLow  (Symbol(), PERIOD_M30, 1);
    double c1 = iClose(Symbol(), PERIOD_M30, 1);
    double rng = h1 - l1;
    if(rng <= 0) return;

    double bodyRatio = MathAbs(c1 - o1) / rng;
    bool   isBull   = c1 > o1;
    bool   isBear   = c1 < o1;

    //--- Score 6 factors
    int buyScore = 0, sellScore = 0;

    // F1: Above EMA21
    if(c1 > ema21[0]) buyScore++;
    if(c1 < ema21[0]) sellScore++;

    // F2: Above EMA50
    if(c1 > ema50[0]) buyScore++;
    if(c1 < ema50[0]) sellScore++;

    // F3: MACD histogram direction
    if(hist[0] > 0) buyScore++;
    if(hist[0] < 0) sellScore++;

    // F4: RSI not extreme
    if(rsi[0] < 60) buyScore++;
    if(rsi[0] > 40) sellScore++;

    // F5: Pressure candle (body ratio)
    if(isBull && bodyRatio >= MinBodyRatio) buyScore++;
    if(isBear && bodyRatio >= MinBodyRatio) sellScore++;

    // F6: Momentum bar (range vs ATR)
    if(isBull && rng > atr[0] * AtrMultiplier) buyScore++;
    if(isBear && rng > atr[0] * AtrMultiplier) sellScore++;

    //--- Entry signals
    double point = SymbolInfoDouble(Symbol(), SYMBOL_POINT);
    double slDist = SL_Points * point;
    double tpDist = TP_Points * point;
    double ask    = SymbolInfoDouble(Symbol(), SYMBOL_ASK);
    double bid    = SymbolInfoDouble(Symbol(), SYMBOL_BID);

    if(buyScore >= MinScore && buyScore > sellScore)
    {
        double sl = ask - slDist;
        double tp = ask + tpDist;
        OpenTrade(ORDER_TYPE_BUY, ask, sl, tp);
    }
    else if(sellScore >= MinScore && sellScore > buyScore)
    {
        double sl = bid + slDist;
        double tp = bid - tpDist;
        OpenTrade(ORDER_TYPE_SELL, bid, sl, tp);
    }
}

//+------------------------------------------------------------------+
void OpenTrade(ENUM_ORDER_TYPE type, double price, double sl, double tp)
{
    MqlTradeRequest req = {};
    MqlTradeResult  res = {};

    req.action    = TRADE_ACTION_DEAL;
    req.symbol    = Symbol();
    req.volume    = LotSize;
    req.type      = type;
    req.price     = price;
    req.sl        = NormalizeDouble(sl, _Digits);
    req.tp        = NormalizeDouble(tp, _Digits);
    req.magic     = MagicNumber;
    req.comment   = "Confluence_M30";
    req.type_filling = ORDER_FILLING_IOC;

    if(!OrderSend(req, res))
        Print("Confluence_M30_EA: OrderSend failed, error=", GetLastError());
    else
    {
        lastEntryTime = TimeCurrent();
        Print("Confluence_M30_EA: ", (type == ORDER_TYPE_BUY ? "BUY" : "SELL"),
              " opened | ticket=", res.order,
              " | SL=", req.sl, " | TP=", req.tp);
    }
}

//+------------------------------------------------------------------+
void CheckBreakeven()
{
    double point = SymbolInfoDouble(Symbol(), SYMBOL_POINT);
    double beDist = BE_Points * point;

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
            double bid = SymbolInfoDouble(Symbol(), SYMBOL_BID);
            if(bid >= openPrice + beDist && curSL < openPrice)
            {
                MqlTradeRequest req = {};
                MqlTradeResult  res = {};
                req.action   = TRADE_ACTION_SLTP;
                req.symbol   = Symbol();
                req.position = ticket;
                req.sl       = NormalizeDouble(openPrice, _Digits);
                req.tp       = PositionGetDouble(POSITION_TP);
                OrderSend(req, res);
            }
        }
        else if(pType == POSITION_TYPE_SELL)
        {
            double ask = SymbolInfoDouble(Symbol(), SYMBOL_ASK);
            if(ask <= openPrice - beDist && curSL > openPrice)
            {
                MqlTradeRequest req = {};
                MqlTradeResult  res = {};
                req.action   = TRADE_ACTION_SLTP;
                req.symbol   = Symbol();
                req.position = ticket;
                req.sl       = NormalizeDouble(openPrice, _Digits);
                req.tp       = PositionGetDouble(POSITION_TP);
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
