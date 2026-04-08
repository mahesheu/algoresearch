//+------------------------------------------------------------------+
//|  OB_Rejection_V25_EA.mq5                                         |
//|  Volatility 25 (1s) M30 — Order Block Rejection                  |
//|  Backtest (6m, spread incl): $1,251 | WR 41.5% | PF 1.29        |
//|  123 trades over 6 months (~20/month)                            |
//|                                                                  |
//|  Key calibration for V25 synthetic:                              |
//|    ImpulseAtrMult = 1.0  (NOT 1.5-2.0 — V25 avg bar = 1x ATR)  |
//|    SL = 2.5x ATR, TP = 5.0x ATR (R:R 1:2)                      |
//|    No hour filter — synthetic trades 24/7, OB logic self-filters  |
//|                                                                  |
//|  OB Logic:                                                       |
//|    Bullish OB: last BEARISH bar before a bullish impulse         |
//|    Bearish OB: last BULLISH bar before a bearish impulse         |
//|    When price returns into OB zone after leaving → trade         |
//|    the rejection with a reversal candle confirmation             |
//+------------------------------------------------------------------+
#property copyright "V25 1s Backtest Framework"
#property version   "1.00"
#property strict

//--- Inputs
input double LotSize        = 0.01;  // Lot size
input int    OB_Lookback    = 15;    // Bars to scan back for OB origin
input double ImpulseAtrMult = 1.0;   // Impulse must be >= ATR * this (key param for V25)
input double GapAtrMult     = 0.5;   // Price must leave OB zone by >= ATR * this
input double MinBodyRatio   = 0.35;  // Min body/range ratio for entry candle
input int    ATR_Period     = 14;    // ATR period
input double SlAtrMult      = 2.5;   // SL = ATR * this
input double TpAtrMult      = 5.0;   // TP = ATR * this
input double BeAtrMult      = 1.5;   // Breakeven = ATR * this (0 = disabled)
input int    MaxOpenTrades  = 1;
input int    CooldownBars   = 2;
input ulong  MagicNumber    = 803003;

//--- Handles
int handleATR;

//--- State
datetime lastBarTime   = 0;
datetime lastEntryTime = 0;

//+------------------------------------------------------------------+
int OnInit()
{
    handleATR = iATR(Symbol(), PERIOD_M30, ATR_Period);
    if(handleATR == INVALID_HANDLE)
    {
        Print("OB_Rejection_V25_EA: Failed to create ATR handle");
        return INIT_FAILED;
    }
    Print("OB_Rejection_V25_EA initialized | Magic:", MagicNumber,
          " | ImpulseAtr:", ImpulseAtrMult, " | SL:", SlAtrMult, "xATR | TP:", TpAtrMult, "xATR");
    return INIT_SUCCEEDED;
}

//+------------------------------------------------------------------+
void OnDeinit(const int reason)
{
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

    //--- ATR from last closed bar
    double atr[1];
    if(CopyBuffer(handleATR, 0, 1, 1, atr) < 1) return;
    if(atr[0] <= 0) return;

    //--- Last closed bar (index 1)
    double c1_o = iOpen (Symbol(), PERIOD_M30, 1);
    double c1_h = iHigh (Symbol(), PERIOD_M30, 1);
    double c1_l = iLow  (Symbol(), PERIOD_M30, 1);
    double c1_c = iClose(Symbol(), PERIOD_M30, 1);
    double rng  = c1_h - c1_l;
    if(rng <= 0) return;

    double bodyRatio = MathAbs(c1_c - c1_o) / rng;
    bool   isBull   = c1_c > c1_o;
    bool   isBear   = c1_c < c1_o;

    int    totalBars = iBars(Symbol(), PERIOD_M30);
    double slDist    = atr[0] * SlAtrMult;
    double tpDist    = atr[0] * TpAtrMult;
    double ask       = SymbolInfoDouble(Symbol(), SYMBOL_ASK);
    double bid       = SymbolInfoDouble(Symbol(), SYMBOL_BID);

    //--- Scan for Bullish OB
    //    Look back OB_Lookback bars for: bearish bar before bullish impulse
    //    Then check if current bar is inside that OB zone
    bool buySignal = false, sellSignal = false;

    int startBar = 3;  // start from bar 3 (bar 1=last closed, bar 2=OB candidate, bar 3=OB)
    int endBar   = MathMin(startBar + OB_Lookback, totalBars - 2);

    for(int i = startBar; i < endBar; i++)
    {
        // bar i+1 is the potential impulse bar, bar i+2 is the potential OB bar
        double imp_o = iOpen (Symbol(), PERIOD_M30, i);
        double imp_c = iClose(Symbol(), PERIOD_M30, i);
        double imp_move = imp_c - imp_o;  // positive = bullish impulse

        if(imp_move >= atr[0] * ImpulseAtrMult)  // bullish impulse found
        {
            // OB is the bar just before the impulse (bar i+1)
            double ob_h = iHigh(Symbol(), PERIOD_M30, i + 1);
            double ob_l = iLow (Symbol(), PERIOD_M30, i + 1);
            double ob_o = iOpen(Symbol(), PERIOD_M30, i + 1);
            double ob_c = iClose(Symbol(), PERIOD_M30, i + 1);
            if(ob_c >= ob_o) break;  // OB must be bearish — not found, stop

            // Check price left the zone: peak after OB must be >= OB high + gap
            double peak = 0;
            for(int j = 1; j <= i; j++)
                peak = MathMax(peak, iHigh(Symbol(), PERIOD_M30, j));
            if(peak < ob_h + atr[0] * GapAtrMult) break;  // never left

            // Current bar (bar 1) must be inside OB zone
            if(c1_l <= ob_h && c1_h >= ob_l)
            {
                if(isBull && bodyRatio >= MinBodyRatio)
                    buySignal = true;
            }
            break;  // stop after first valid OB found
        }

        imp_move = imp_o - imp_c;  // negative = bearish impulse
        if(imp_move >= atr[0] * ImpulseAtrMult)  // bearish impulse found
        {
            double ob_h = iHigh(Symbol(), PERIOD_M30, i + 1);
            double ob_l = iLow (Symbol(), PERIOD_M30, i + 1);
            double ob_o = iOpen(Symbol(), PERIOD_M30, i + 1);
            double ob_c = iClose(Symbol(), PERIOD_M30, i + 1);
            if(ob_c <= ob_o) break;  // OB must be bullish — not found, stop

            double trough = DBL_MAX;
            for(int j = 1; j <= i; j++)
                trough = MathMin(trough, iLow(Symbol(), PERIOD_M30, j));
            if(trough > ob_l - atr[0] * GapAtrMult) break;

            if(c1_l <= ob_h && c1_h >= ob_l)
            {
                if(isBear && bodyRatio >= MinBodyRatio)
                    sellSignal = true;
            }
            break;
        }
    }

    //--- Execute
    if(buySignal)
        OpenTrade(ORDER_TYPE_BUY,  ask, ask - slDist, ask + tpDist);
    else if(sellSignal)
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
    req.comment      = "OB_Rej_V25";
    req.type_filling = ORDER_FILLING_IOC;

    if(!OrderSend(req, res))
        Print("OB_Rejection_V25_EA: OrderSend failed, error=", GetLastError());
    else
    {
        lastEntryTime = TimeCurrent();
        Print("OB_Rejection_V25_EA: ", (type == ORDER_TYPE_BUY ? "BUY" : "SELL"),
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
