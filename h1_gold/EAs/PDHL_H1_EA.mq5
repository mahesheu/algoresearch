//+------------------------------------------------------------------+
//|  PDHL_H1_EA.mq5                                                  |
//|  Gold H1 — Previous Day High/Low Strategy                        |
//|  Backtest (spread included): $199 / 3m on 0.01 lot | PF 2.56    |
//|  Win Rate 33% — highest PF of all H1 strategies                  |
//|                                                                  |
//|  Logic:                                                          |
//|    BREAKOUT: H1 bar closes beyond PDH/PDL with strong body       |
//|    BOUNCE:   H1 bar wicks to PDH/PDL (within ProximityPts)       |
//|              then closes back with reversal body                 |
//|                                                                  |
//|  Best hours: 0h, 6h, 12h, 18h, 20h, 21h                        |
//|  Worst hours: 7h, 9h, 10h, 11h, 14h, 15h, 19h, 22h, 23h       |
//+------------------------------------------------------------------+
#property copyright "Gold H1 Backtest Framework"
#property version   "1.00"
#property strict

//--- Inputs
input double LotSize        = 0.01;   // Lot size
input int    SL_Points      = 400;    // Stop loss in points
input int    TP_Points      = 1000;   // Take profit in points
input int    BE_Points      = 300;    // Breakeven trigger in points
input double MinBodyRatio   = 0.50;   // Min body ratio for entry
input int    ProximityPts   = 80;     // Max distance to PDH/PDL for bounce (points)
input int    MaxOpenTrades  = 1;      // Max simultaneous trades
input ulong  MagicNumber    = 703003; // EA magic number

//--- Blocked hours (consistent losers from backtest)
input bool Block_07h = true;
input bool Block_09h = true;
input bool Block_10h = true;
input bool Block_11h = true;
input bool Block_14h = true;
input bool Block_15h = true;
input bool Block_19h = true;
input bool Block_22h = true;
input bool Block_23h = true;

//--- State
double pdHigh      = 0;
double pdLow       = 1e9;
string lastLevelDate = "";
datetime lastBarTime = 0;

//--- Daily OHLC tracking
double dayHigh   = 0;
double dayLow    = 1e9;
string trackDate = "";

//+------------------------------------------------------------------+
int OnInit()
{
    Print("PDHL_H1_EA initialized | Magic:", MagicNumber);
    return INIT_SUCCEEDED;
}

//+------------------------------------------------------------------+
void OnTick()
{
    datetime barTime = iTime(Symbol(), PERIOD_H1, 0);
    if(barTime == lastBarTime)
    {
        CheckBreakeven();
        return;
    }
    lastBarTime = barTime;

    MqlDateTime dt;
    TimeToStruct(TimeCurrent(), dt);
    string todayStr = StringFormat("%04d-%02d-%02d", dt.year, dt.mon, dt.day);

    //--- Build yesterday's high/low by tracking current-day extremes
    //    At midnight, promote today → yesterday
    if(todayStr != trackDate)
    {
        if(trackDate != "")
        {
            //--- Yesterday is now complete → store as PDH/PDL
            if(dayHigh > 0 && dayLow < 1e9)
            {
                pdHigh = dayHigh;
                pdLow  = dayLow;
                lastLevelDate = trackDate;
            }
        }
        trackDate = todayStr;
        dayHigh = 0;
        dayLow  = 1e9;
    }

    //--- Update today's high/low from last closed bar
    double bH = iHigh(Symbol(), PERIOD_H1, 1);
    double bL = iLow (Symbol(), PERIOD_H1, 1);
    if(bH > dayHigh) dayHigh = bH;
    if(bL < dayLow)  dayLow  = bL;

    //--- Need valid PDH/PDL
    if(pdHigh <= 0 || pdLow >= 1e9) return;

    //--- Check blocked hours
    int hour = dt.hour;
    if((Block_07h && hour == 7)  || (Block_09h && hour == 9)  ||
       (Block_10h && hour == 10) || (Block_11h && hour == 11) ||
       (Block_14h && hour == 14) || (Block_15h && hour == 15) ||
       (Block_19h && hour == 19) || (Block_22h && hour == 22) ||
       (Block_23h && hour == 23))
        return;

    if(CountOpenTrades() >= MaxOpenTrades) return;

    //--- Last closed bar
    double o1  = iOpen (Symbol(), PERIOD_H1, 1);
    double h1  = iHigh (Symbol(), PERIOD_H1, 1);
    double l1  = iLow  (Symbol(), PERIOD_H1, 1);
    double c1  = iClose(Symbol(), PERIOD_H1, 1);
    double rng = h1 - l1;
    if(rng <= 0) return;

    double bodyRatio = MathAbs(c1 - o1) / rng;
    bool   isBull   = c1 > o1;
    bool   isBear   = c1 < o1;

    double point  = SymbolInfoDouble(Symbol(), SYMBOL_POINT);
    double slDist = SL_Points    * point;
    double tpDist = TP_Points    * point;
    double prox   = ProximityPts * point;
    double ask    = SymbolInfoDouble(Symbol(), SYMBOL_ASK);
    double bid    = SymbolInfoDouble(Symbol(), SYMBOL_BID);

    //--- BREAKOUT signals
    if(c1 > pdHigh && isBull && bodyRatio >= MinBodyRatio)
    {
        OpenTrade(ORDER_TYPE_BUY, ask, ask - slDist, ask + tpDist, "PDHL_Break_BUY");
        return;
    }
    if(c1 < pdLow && isBear && bodyRatio >= MinBodyRatio)
    {
        OpenTrade(ORDER_TYPE_SELL, bid, bid + slDist, bid - tpDist, "PDHL_Break_SELL");
        return;
    }

    //--- BOUNCE signals
    //    Low wicked near PDL, closed back above it with bull body
    if(MathAbs(l1 - pdLow) <= prox && isBull && bodyRatio >= MinBodyRatio && c1 > pdLow)
    {
        OpenTrade(ORDER_TYPE_BUY, ask, ask - slDist, ask + tpDist, "PDHL_Bounce_BUY");
        return;
    }
    //    High wicked near PDH, closed back below it with bear body
    if(MathAbs(h1 - pdHigh) <= prox && isBear && bodyRatio >= MinBodyRatio && c1 < pdHigh)
    {
        OpenTrade(ORDER_TYPE_SELL, bid, bid + slDist, bid - tpDist, "PDHL_Bounce_SELL");
        return;
    }
}

//+------------------------------------------------------------------+
void OpenTrade(ENUM_ORDER_TYPE type, double price, double sl, double tp, string comment)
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
    req.comment      = comment;
    req.type_filling = ORDER_FILLING_IOC;

    if(!OrderSend(req, res))
        Print("PDHL_H1_EA: OrderSend failed, error=", GetLastError());
    else
        Print("PDHL_H1_EA: ", comment,
              " | ticket=", res.order,
              " | PDH=", DoubleToString(pdHigh, _Digits),
              " | PDL=", DoubleToString(pdLow,  _Digits),
              " | SL=", req.sl, " | TP=", req.tp);
}

//+------------------------------------------------------------------+
void CheckBreakeven()
{
    if(BE_Points <= 0) return;
    double point  = SymbolInfoDouble(Symbol(), SYMBOL_POINT);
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
            if(SymbolInfoDouble(Symbol(), SYMBOL_BID) >= openPrice + beDist && curSL < openPrice)
            {
                MqlTradeRequest req = {};
                MqlTradeResult  res = {};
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
                MqlTradeRequest req = {};
                MqlTradeResult  res = {};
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
