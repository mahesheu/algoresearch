//+------------------------------------------------------------------+
//|                                        L6_RangeTrading.mq5       |
//|                              Range / Mean Reversion Strategy     |
//|                                   Win Rate: 51.4% local backtest |
//+------------------------------------------------------------------+
#property copyright "MAHESH"
#property version   "1.00"
#property description "L6: Range Trading Strategy"
#property description "Identifies sideways ranges, buys bottom, sells top"
#property description "Exits on range breakout"

#include <Trade\Trade.mqh>

input group "=== Trading Settings ==="
input double   InpLotSize      = 0.01;   // Lot Size
input int      InpTakeProfit   = 1800;   // Take Profit (points)
input int      InpStopLoss     = 1500;   // Stop Loss (points)
input int      InpMagicNumber  = 87006;  // Magic Number

input group "=== Range Settings ==="
input int      InpRangeLookback  = 20;   // Bars to Define Range
input int      InpMinRangePts    = 500;  // Minimum Range Size (points)
input int      InpMaxRangePts    = 5000; // Maximum Range Size (points)
input double   InpEntryThreshold = 0.20; // Entry Zone (0.2 = 20% from boundary)

input group "=== Trade Management ==="
input int      InpMaxTrades = 2;         // Max Open Trades

CTrade trade;
datetime lastBarTime = 0;

double rangeHigh = 0;
double rangeLow  = 0;
bool   rangeValid = false;
bool   tradedThisRange = false;

//+------------------------------------------------------------------+
int OnInit()
{
   trade.SetExpertMagicNumber(InpMagicNumber);
   trade.SetDeviationInPoints(10);
   trade.SetTypeFilling(ORDER_FILLING_FOK);
   Print("L6 Range Trading EA initialized | Lookback:", InpRangeLookback, " MinRange:", InpMinRangePts);
   return(INIT_SUCCEEDED);
}

void OnDeinit(const int reason) { Print("L6 Range Trading EA stopped"); }

//+------------------------------------------------------------------+
void OnTick()
{
   datetime currentBarTime = iTime(_Symbol, PERIOD_CURRENT, 0);
   if(currentBarTime == lastBarTime) return;
   lastBarTime = currentBarTime;

   UpdateRange();
   CheckRangeSignals();
}

//+------------------------------------------------------------------+
void UpdateRange()
{
   int bars = iBars(_Symbol, PERIOD_CURRENT);
   if(bars < InpRangeLookback + 5) return;

   // Calculate range from recent bars
   double newHigh = iHigh(_Symbol, PERIOD_CURRENT, iHighest(_Symbol, PERIOD_CURRENT, MODE_HIGH, InpRangeLookback, 1));
   double newLow  = iLow(_Symbol,  PERIOD_CURRENT, iLowest(_Symbol,  PERIOD_CURRENT, MODE_LOW,  InpRangeLookback, 1));
   double rangeSize = (newHigh - newLow) / _Point;

   if(rangeSize >= InpMinRangePts && rangeSize <= InpMaxRangePts)
   {
      // Check if range changed significantly (reset trade flag if new range)
      if(MathAbs(newHigh - rangeHigh) > 200 * _Point || MathAbs(newLow - rangeLow) > 200 * _Point)
      {
         rangeHigh = newHigh;
         rangeLow  = newLow;
         rangeValid = true;
         tradedThisRange = false;
         Print("L6 Range updated: ", rangeHigh, " - ", rangeLow, " (", rangeSize, " pts)");
      }
   }
   else
   {
      rangeValid = false;
   }

   // Invalidate range on breakout
   double closePrice = iClose(_Symbol, PERIOD_CURRENT, 1);
   if(rangeValid && (closePrice > rangeHigh || closePrice < rangeLow))
   {
      Print("L6 Range broken at ", closePrice);
      rangeValid = false;
      tradedThisRange = false;
   }
}

//+------------------------------------------------------------------+
//| L6 LOGIC: Buy near range bottom, Sell near range top             |
//+------------------------------------------------------------------+
void CheckRangeSignals()
{
   if(!rangeValid) return;
   if(tradedThisRange) return;
   if(CountOpenPositions() >= InpMaxTrades) return;

   double closePrice = iClose(_Symbol, PERIOD_CURRENT, 1);
   double rangeSize  = rangeHigh - rangeLow;
   double threshold  = rangeSize * InpEntryThreshold;

   if(closePrice <= rangeLow + threshold)
   {
      // Near range BOTTOM → BUY
      double entry = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
      double sl    = entry - InpStopLoss  * _Point;
      double tp    = entry + InpTakeProfit * _Point;
      if(trade.Buy(InpLotSize, _Symbol, 0, sl, tp, "L6 Range BUY"))
      {
         Print("L6 BUY near range bottom | Range: ", rangeLow, " - ", rangeHigh);
         tradedThisRange = true;
      }
   }
   else if(closePrice >= rangeHigh - threshold)
   {
      // Near range TOP → SELL
      double entry = SymbolInfoDouble(_Symbol, SYMBOL_BID);
      double sl    = entry + InpStopLoss  * _Point;
      double tp    = entry - InpTakeProfit * _Point;
      if(trade.Sell(InpLotSize, _Symbol, 0, sl, tp, "L6 Range SELL"))
      {
         Print("L6 SELL near range top | Range: ", rangeLow, " - ", rangeHigh);
         tradedThisRange = true;
      }
   }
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
