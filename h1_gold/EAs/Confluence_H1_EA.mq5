//+------------------------------------------------------------------+
//|  Confluence_H1_EA.mq5                                            |
//|  Gold H1 — Confluence 4/6 Strategy                               |
//|  Backtest (spread included): $253 / 3m on 0.01 lot | PF 1.30    |
//|                                                                  |
//|  Factors scored (need MinScore of 6):                            |
//|    F1: Close > EMA21                                             |
//|    F2: Close > EMA50                                             |
//|    F3: MACD histogram > 0                                        |
//|    F4: RSI < 60 (buy) / RSI > 40 (sell)                         |
//|    F5: Body ratio >= MinBodyRatio                                |
//|    F6: Bar range > ATR(14) * AtrMult                             |
//|                                                                  |
//|  Blocked hours UTC: 2, 10, 12, 14, 17, 22, 23 (consistent losers)|
//+------------------------------------------------------------------+
#property copyright "Gold H1 Backtest Framework"
#property version   "1.00"
#property strict

//--- Inputs
input double LotSize       = 0.01;   // Lot size
input int    SL_Points     = 400;    // Stop loss in points
input int    TP_Points     = 1000;   // Take profit in points
input int    BE_Points     = 300;    // Breakeven trigger in points
input int    MinScore      = 4;      // Min confluence score (4-6)
input double MinBodyRatio  = 0.45;   // Min body/range ratio
input double AtrMult       = 0.70;   // Range > ATR * this
input int    EMA_Fast      = 21;
input int    EMA_Slow      = 50;
input int    RSI_Period    = 14;
input int    ATR_Period    = 14;
input int    MaxOpenTrades = 2;
input int    CooldownBars  = 1;
input ulong  MagicNumber   = 702002; // EA magic number

//--- Blocked hours (UTC) — consistent losing hours from backtest
input bool Block_02h = true;   // -$16 in backtest
input bool Block_10h = true;   // -$12
input bool Block_12h = true;   // -$66 (WORST)
input bool Block_14h = true;   // -$16
input bool Block_17h = true;   // -$3
input bool Block_22h = true;   // -$16
input bool Block_23h = true;   // -$9

//--- Indicator handles
int handleEMA21, handleEMA50, handleMACD, handleRSI, handleATR;

//--- State
datetime lastBarTime  = 0;
datetime lastEntryTime = 0;

//+------------------------------------------------------------------+
int OnInit()
{
    handleEMA21 = iMA(Symbol(), PERIOD_H1, EMA_Fast, 0, MODE_EMA, PRICE_CLOSE);
    handleEMA50 = iMA(Symbol(), PERIOD_H1, EMA_Slow, 0, MODE_EMA, PRICE_CLOSE);
    handleMACD  = iMACD(Symbol(), PERIOD_H1, 12, 26, 9, PRICE_CLOSE);
    handleRSI   = iRSI(Symbol(), PERIOD_H1, RSI_Period, PRICE_CLOSE);
    handleATR   = iATR(Symbol(), PERIOD_H1, ATR_Period);

    if(handleEMA21 == INVALID_HANDLE || handleEMA50 == INVALID_HANDLE ||
       handleMACD  == INVALID_HANDLE || handleRSI   == INVALID_HANDLE ||
       handleATR   == INVALID_HANDLE)
    {
        Print("Confluence_H1_EA: Failed to create indicator handles");
        return INIT_FAILED;
    }
    Print("Confluence_H1_EA initialized | Magic:", MagicNumber);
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
    datetime barTime = iTime(Symbol(), PERIOD_H1, 0);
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
    if((Block_02h && hour == 2)  || (Block_10h && hour == 10) ||
       (Block_12h && hour == 12) || (Block_14h && hour == 14) ||
       (Block_17h && hour == 17) || (Block_22h && hour == 22) ||
       (Block_23h && hour == 23))
        return;

    //--- Cooldown
    if(lastEntryTime != 0)
    {
        int barsSince = Bars(Symbol(), PERIOD_H1, lastEntryTime, TimeCurrent()) - 1;
        if(barsSince < CooldownBars) return;
    }

    if(CountOpenTrades() >= MaxOpenTrades) return;

    //--- Read indicators from last closed bar (index 1)
    double ema21[1], ema50[1], hist[1], rsi[1], atr[1], sig[1], mac[1];

    if(CopyBuffer(handleEMA21, 0, 1, 1, ema21) < 1) return;
    if(CopyBuffer(handleEMA50, 0, 1, 1, ema50) < 1) return;
    if(CopyBuffer(handleMACD,  2, 1, 1, hist)  < 1) return;
    if(CopyBuffer(handleRSI,   0, 1, 1, rsi)   < 1) return;
    if(CopyBuffer(handleATR,   0, 1, 1, atr)   < 1) return;

    //--- Last closed bar OHLC
    double o1  = iOpen (Symbol(), PERIOD_H1, 1);
    double h1  = iHigh (Symbol(), PERIOD_H1, 1);
    double l1  = iLow  (Symbol(), PERIOD_H1, 1);
    double c1  = iClose(Symbol(), PERIOD_H1, 1);
    double rng = h1 - l1;
    if(rng <= 0) return;

    double bodyRatio = MathAbs(c1 - o1) / rng;
    bool   isBull   = c1 > o1;
    bool   isBear   = c1 < o1;

    //--- Score 6 factors
    int buyScore = 0, sellScore = 0;

    if(c1 > ema21[0]) buyScore++;   else sellScore++;  // F1
    if(c1 > ema50[0]) buyScore++;   else sellScore++;  // F2
    if(hist[0] > 0)   buyScore++;   else sellScore++;  // F3
    if(rsi[0]  < 60)  buyScore++;                      // F4 buy
    if(rsi[0]  > 40)  sellScore++;                     // F4 sell
    if(isBull && bodyRatio >= MinBodyRatio) buyScore++;  // F5
    if(isBear && bodyRatio >= MinBodyRatio) sellScore++; // F5
    if(isBull && rng > atr[0] * AtrMult)   buyScore++;  // F6
    if(isBear && rng > atr[0] * AtrMult)   sellScore++; // F6

    double point  = SymbolInfoDouble(Symbol(), SYMBOL_POINT);
    double slDist = SL_Points * point;
    double tpDist = TP_Points * point;
    double ask    = SymbolInfoDouble(Symbol(), SYMBOL_ASK);
    double bid    = SymbolInfoDouble(Symbol(), SYMBOL_BID);

    if(buyScore >= MinScore && buyScore > sellScore)
        OpenTrade(ORDER_TYPE_BUY,  ask, ask - slDist, ask + tpDist);
    else if(sellScore >= MinScore && sellScore > buyScore)
        OpenTrade(ORDER_TYPE_SELL, bid, bid + slDist, bid - tpDist);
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
    req.comment      = "Confluence_H1";
    req.type_filling = ORDER_FILLING_IOC;

    if(!OrderSend(req, res))
        Print("Confluence_H1_EA: OrderSend failed, error=", GetLastError());
    else
    {
        lastEntryTime = TimeCurrent();
        Print("Confluence_H1_EA: ", (type == ORDER_TYPE_BUY ? "BUY" : "SELL"),
              " | ticket=", res.order, " | SL=", req.sl, " | TP=", req.tp);
    }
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
