//+------------------------------------------------------------------+
//|                                       L10_SwingBreakout.mq5      |
//|                              Swing High/Low Breakout Strategy    |
//|                  Note: Negative P&L in backtest — use with care  |
//+------------------------------------------------------------------+
#property copyright "MAHESH"
#property version   "1.00"
#property description "L10: Swing Breakout Strategy"
#property description "BUY when price closes above recent swing high"
#property description "SELL when price closes below recent swing low"
#property description "WARNING: Negative in local backtest — add filters before live use"

#include <Trade\Trade.mqh>

input group "=== Trading Settings ==="
input double   InpLotSize      = 0.01;   // Lot Size
input int      InpTakeProfit   = 1800;   // Take Profit (points)
input int      InpStopLoss     = 1500;   // Stop Loss (points)
input int      InpMagicNumber  = 87010;  // Magic Number

input group "=== Swing Breakout Settings ==="
input int      InpSwingPeriod      = 3;   // Swing Detection Period
input int      InpLookbackSwings   = 3;   // Recent Swings to Watch
input int      InpMinBreakoutPts   = 20;  // Min Breakout Size (points)
input int      InpLookbackBars     = 100; // Bars to Scan

input group "=== Trade Management ==="
input int      InpMaxTrades = 3;          // Max Open Trades

CTrade trade;
datetime lastBarTime = 0;
datetime lastSignalBar = 0;

//+------------------------------------------------------------------+
int OnInit()
{
   trade.SetExpertMagicNumber(InpMagicNumber);
   trade.SetDeviationInPoints(10);
   trade.SetTypeFilling(ORDER_FILLING_FOK);
   Print("L10 Swing Breakout EA initialized | SwingPeriod:", InpSwingPeriod, " MinBreak:", InpMinBreakoutPts);
   return(INIT_SUCCEEDED);
}

void OnDeinit(const int reason) { Print("L10 Swing Breakout EA stopped"); }

//+------------------------------------------------------------------+
void OnTick()
{
   datetime currentBarTime = iTime(_Symbol, PERIOD_CURRENT, 0);
   if(currentBarTime == lastBarTime) return;
   lastBarTime = currentBarTime;

   CheckSwingBreakouts();
}

//+------------------------------------------------------------------+
//| L10 LOGIC: Trade breakouts of recent swing highs/lows            |
//+------------------------------------------------------------------+
void CheckSwingBreakouts()
{
   if(CountOpenPositions() >= InpMaxTrades) return;

   // Avoid multiple signals on same bar
   if(iTime(_Symbol, PERIOD_CURRENT, 1) == lastSignalBar) return;

   double closePrice = iClose(_Symbol, PERIOD_CURRENT, 1);
   double minBreak   = InpMinBreakoutPts * _Point;

   // Collect recent swing highs
   int swingHighCount = 0;
   double swingHighs[];
   ArrayResize(swingHighs, InpLookbackSwings);

   for(int i = InpSwingPeriod + 1; i < InpLookbackBars && swingHighCount < InpLookbackSwings; i++)
   {
      if(IsSwingHigh(i))
      {
         swingHighs[swingHighCount] = iHigh(_Symbol, PERIOD_CURRENT, i);
         swingHighCount++;
      }
   }

   // Collect recent swing lows
   int swingLowCount = 0;
   double swingLows[];
   ArrayResize(swingLows, InpLookbackSwings);

   for(int i = InpSwingPeriod + 1; i < InpLookbackBars && swingLowCount < InpLookbackSwings; i++)
   {
      if(IsSwingLow(i))
      {
         swingLows[swingLowCount] = iLow(_Symbol, PERIOD_CURRENT, i);
         swingLowCount++;
      }
   }

   // Check breakout above swing high → BUY
   for(int i = 0; i < swingHighCount; i++)
   {
      if(closePrice > swingHighs[i] + minBreak)
      {
         double entry = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
         double sl    = entry - InpStopLoss  * _Point;
         double tp    = entry + InpTakeProfit * _Point;
         if(trade.Buy(InpLotSize, _Symbol, 0, sl, tp, "L10 Swing BUY"))
         {
            Print("L10 BUY | Break above swing: ", swingHighs[i], " by ", (closePrice-swingHighs[i])/_Point, " pts");
            lastSignalBar = iTime(_Symbol, PERIOD_CURRENT, 1);
         }
         return;
      }
   }

   // Check breakout below swing low → SELL
   for(int i = 0; i < swingLowCount; i++)
   {
      if(closePrice < swingLows[i] - minBreak)
      {
         double entry = SymbolInfoDouble(_Symbol, SYMBOL_BID);
         double sl    = entry + InpStopLoss  * _Point;
         double tp    = entry - InpTakeProfit * _Point;
         if(trade.Sell(InpLotSize, _Symbol, 0, sl, tp, "L10 Swing SELL"))
         {
            Print("L10 SELL | Break below swing: ", swingLows[i], " by ", (swingLows[i]-closePrice)/_Point, " pts");
            lastSignalBar = iTime(_Symbol, PERIOD_CURRENT, 1);
         }
         return;
      }
   }
}

//+------------------------------------------------------------------+
bool IsSwingHigh(int index)
{
   double h = iHigh(_Symbol, PERIOD_CURRENT, index);
   for(int i = 1; i <= InpSwingPeriod; i++)
      if(iHigh(_Symbol,PERIOD_CURRENT,index-i) >= h || iHigh(_Symbol,PERIOD_CURRENT,index+i) >= h) return false;
   return true;
}

bool IsSwingLow(int index)
{
   double l = iLow(_Symbol, PERIOD_CURRENT, index);
   for(int i = 1; i <= InpSwingPeriod; i++)
      if(iLow(_Symbol,PERIOD_CURRENT,index-i) <= l || iLow(_Symbol,PERIOD_CURRENT,index+i) <= l) return false;
   return true;
}

int CountOpenPositions()
{
   int count=0;
   for(int i=PositionsTotal()-1;i>=0;i--)
      if(PositionSelectByTicket(PositionGetTicket(i)))
         if(PositionGetString(POSITION_SYMBOL)==_Symbol&&PositionGetInteger(POSITION_MAGIC)==InpMagicNumber) count++;
   return count;
}
//+------------------------------------------------------------------+
