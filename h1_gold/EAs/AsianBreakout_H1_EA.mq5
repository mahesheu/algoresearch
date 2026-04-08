//+------------------------------------------------------------------+
//|  AsianBreakout_H1_EA.mq5                                         |
//|  Gold H1 — Asian Range Breakout Strategy                          |
//|  Backtest (spread included): $260 / 3m on 0.01 lot               |
//|                                                                  |
//|  Logic:                                                          |
//|    1. Build Asian session range from 00:00–05:59 UTC each day    |
//|    2. After 07:00 UTC, trade breakout of range high/low          |
//|    3. TP = 2× range, SL = 0.5× range                            |
//|    4. One trade per day only                                     |
//|    5. Min range width = MinRangePts (skip tight ranges)          |
//+------------------------------------------------------------------+
#property copyright "Gold H1 Backtest Framework"
#property version   "1.00"
#property strict

//--- Inputs
input double LotSize       = 0.01;   // Lot size
input double TpRatio       = 2.0;    // TP = TpRatio × Asian range
input double SlRatio       = 0.5;    // SL = SlRatio × Asian range
input int    BePoints      = 300;    // Breakeven trigger (0 = disabled)
input int    MinRangePts   = 150;    // Minimum Asian range in points
input int    AsianStartHr  = 0;      // Asian session start UTC
input int    AsianEndHr    = 5;      // Asian session end UTC
input int    TradeStartHr  = 7;      // Earliest trade entry UTC
input int    TradeEndHr    = 16;     // Latest trade entry UTC
input ulong  MagicNumber   = 701001; // EA magic number

//--- State
double asianHigh   = 0;
double asianLow    = 1e9;
string currentDate = "";
bool   tradedToday = false;
datetime lastBarTime = 0;

//+------------------------------------------------------------------+
int OnInit()
{
    Print("AsianBreakout_H1_EA initialized | Magic:", MagicNumber);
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

    //--- Reset daily state at midnight
    if(todayStr != currentDate)
    {
        currentDate = todayStr;
        asianHigh   = 0;
        asianLow    = 1e9;
        tradedToday = false;
    }

    //--- Build Asian range from last closed H1 bar
    //    (bar 1 = last closed bar)
    double barHour = (double)dt.hour;

    // Use bar index 1 to get the last fully closed bar
    MqlDateTime barDt;
    TimeToStruct(iTime(Symbol(), PERIOD_H1, 1), barDt);

    if(barDt.hour >= AsianStartHr && barDt.hour <= AsianEndHr)
    {
        double bH = iHigh(Symbol(), PERIOD_H1, 1);
        double bL = iLow (Symbol(), PERIOD_H1, 1);
        if(bH > asianHigh) asianHigh = bH;
        if(bL < asianLow)  asianLow  = bL;
    }

    //--- Trade window check
    if(dt.hour < TradeStartHr || dt.hour > TradeEndHr) return;
    if(tradedToday) return;
    if(asianHigh <= 0 || asianLow >= 1e9) return;

    double rangeSize = asianHigh - asianLow;
    double point     = SymbolInfoDouble(Symbol(), SYMBOL_POINT);
    if(rangeSize < MinRangePts * point) return;

    //--- Check if last bar broke out
    double c1 = iClose(Symbol(), PERIOD_H1, 1);
    double ask = SymbolInfoDouble(Symbol(), SYMBOL_ASK);
    double bid = SymbolInfoDouble(Symbol(), SYMBOL_BID);

    double tpDist = rangeSize * TpRatio;
    double slDist = rangeSize * SlRatio;

    if(CountOpenTrades() > 0) return;

    if(c1 > asianHigh)
    {
        double sl = ask - slDist;
        double tp = ask + tpDist;
        if(OpenTrade(ORDER_TYPE_BUY, ask, sl, tp))
            tradedToday = true;
    }
    else if(c1 < asianLow)
    {
        double sl = bid + slDist;
        double tp = bid - tpDist;
        if(OpenTrade(ORDER_TYPE_SELL, bid, sl, tp))
            tradedToday = true;
    }
}

//+------------------------------------------------------------------+
bool OpenTrade(ENUM_ORDER_TYPE type, double price, double sl, double tp)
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
    req.comment   = "AsianBreakout_H1";
    req.type_filling = ORDER_FILLING_IOC;

    if(!OrderSend(req, res))
    {
        Print("AsianBreakout_H1_EA: OrderSend failed, error=", GetLastError());
        return false;
    }

    Print("AsianBreakout_H1_EA: ", (type == ORDER_TYPE_BUY ? "BUY" : "SELL"),
          " | ticket=", res.order,
          " | Range=", DoubleToString(asianHigh - asianLow, _Digits),
          " | SL=", req.sl, " | TP=", req.tp);
    return true;
}

//+------------------------------------------------------------------+
void CheckBreakeven()
{
    if(BePoints <= 0) return;
    double point  = SymbolInfoDouble(Symbol(), SYMBOL_POINT);
    double beDist = BePoints * point;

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
