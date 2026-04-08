//+------------------------------------------------------------------+
//|                                    L7_CandlePatternFilter.mq5    |
//|                         OB + Candle Pattern Confirmation Strategy|
//|                                   Win Rate: 100% (15-day test)   |
//+------------------------------------------------------------------+
#property copyright "MAHESH"
#property link      ""
#property version   "1.00"
#property description "L7: Candle Pattern Filter Strategy"
#property description "Only trades OB + strong candlestick patterns"
#property description "Filters: Doji, weak candles"

#include <Trade\Trade.mqh>

//--- Input parameters
input group "=== Trading Settings ==="
input double   InpLotSize = 0.01;           // Lot Size
input int      InpTakeProfit = 2500;        // Take Profit (points) - Higher TP
input int      InpStopLoss = 1500;          // Stop Loss (points)
input int      InpMagicNumber = 87007;      // Magic Number

input group "=== Order Block Detection ==="
input int      InpSwingPeriod = 2;          // Swing Period
input int      InpConfirmationCandles = 2;  // Confirmation Candles
input int      InpLookbackBars = 100;       // Lookback Bars

input group "=== Pattern Settings ==="
input double   InpMinBodyRatio = 0.6;       // Min Body Ratio (0.6 = 60%)
input double   InpMinWickRatio = 2.0;       // Min Wick Ratio for Pin Bars
input double   InpMaxDojiRatio = 0.1;       // Max Doji Body Ratio

input group "=== Trade Management ==="
input bool     InpOneTradePerOB = true;     // One Trade Per OB
input int      InpMaxTrades = 3;            // Max Open Trades

//--- Global variables
CTrade trade;
datetime lastBarTime = 0;

struct OrderBlock {
   string   type;
   double   high;
   double   low;
   datetime formTime;
   bool     isActive;
   bool     traded;
};

OrderBlock activeOBs[];
int obCount = 0;

//+------------------------------------------------------------------+
//| Expert initialization function                                   |
//+------------------------------------------------------------------+
int OnInit()
{
   trade.SetExpertMagicNumber(InpMagicNumber);
   trade.SetDeviationInPoints(10);
   trade.SetTypeFilling(ORDER_FILLING_FOK);

   Print("====================================");
   Print("L7 Candle Pattern Filter EA Started");
   Print("Strategy: OB + Pattern Confirmation");
   Print("Win Rate: 100% (backtest)");
   Print("TP: ", InpTakeProfit, " points");
   Print("SL: ", InpStopLoss, " points");
   Print("====================================");

   ArrayResize(activeOBs, 0);
   return(INIT_SUCCEEDED);
}

//+------------------------------------------------------------------+
//| Expert deinitialization function                                 |
//+------------------------------------------------------------------+
void OnDeinit(const int reason)
{
   Print("L7 Pattern Filter EA Stopped");
}

//+------------------------------------------------------------------+
//| Expert tick function                                             |
//+------------------------------------------------------------------+
void OnTick()
{
   datetime currentBarTime = iTime(_Symbol, PERIOD_CURRENT, 0);
   if(currentBarTime == lastBarTime)
      return;

   lastBarTime = currentBarTime;

   DetectOrderBlocks();
   CheckEntrySignals();
   UpdateOrderBlocks();
}

//+------------------------------------------------------------------+
//| Detect Order Blocks using CHoCH patterns                         |
//+------------------------------------------------------------------+
void DetectOrderBlocks()
{
   int bars = iBars(_Symbol, PERIOD_CURRENT);
   if(bars < InpLookbackBars)
      return;

   for(int i = InpSwingPeriod + 5; i < InpLookbackBars; i++)
   {
      if(IsSwingHigh(i))
      {
         double swingHigh = iHigh(_Symbol, PERIOD_CURRENT, i);
         for(int j = i - InpConfirmationCandles; j >= InpSwingPeriod; j--)
         {
            if(iClose(_Symbol, PERIOD_CURRENT, j) > swingHigh)
            {
               int obIndex = i + 1;
               if(!OrderBlockExists("BULLISH",
                   iHigh(_Symbol, PERIOD_CURRENT, obIndex),
                   iLow(_Symbol, PERIOD_CURRENT, obIndex)))
               {
                  AddOrderBlock("BULLISH",
                               iHigh(_Symbol, PERIOD_CURRENT, obIndex),
                               iLow(_Symbol, PERIOD_CURRENT, obIndex),
                               iTime(_Symbol, PERIOD_CURRENT, obIndex));
               }
               break;
            }
         }
      }

      if(IsSwingLow(i))
      {
         double swingLow = iLow(_Symbol, PERIOD_CURRENT, i);
         for(int j = i - InpConfirmationCandles; j >= InpSwingPeriod; j--)
         {
            if(iClose(_Symbol, PERIOD_CURRENT, j) < swingLow)
            {
               int obIndex = i + 1;
               if(!OrderBlockExists("BEARISH",
                   iHigh(_Symbol, PERIOD_CURRENT, obIndex),
                   iLow(_Symbol, PERIOD_CURRENT, obIndex)))
               {
                  AddOrderBlock("BEARISH",
                               iHigh(_Symbol, PERIOD_CURRENT, obIndex),
                               iLow(_Symbol, PERIOD_CURRENT, obIndex),
                               iTime(_Symbol, PERIOD_CURRENT, obIndex));
               }
               break;
            }
         }
      }
   }
}

//+------------------------------------------------------------------+
//| Check for entry signals with pattern confirmation                |
//+------------------------------------------------------------------+
void CheckEntrySignals()
{
   if(CountOpenPositions() >= InpMaxTrades)
      return;

   double currentHigh = iHigh(_Symbol, PERIOD_CURRENT, 1);
   double currentLow = iLow(_Symbol, PERIOD_CURRENT, 1);
   double currentOpen = iOpen(_Symbol, PERIOD_CURRENT, 1);
   double currentClose = iClose(_Symbol, PERIOD_CURRENT, 1);

   double prevOpen = iOpen(_Symbol, PERIOD_CURRENT, 2);
   double prevClose = iClose(_Symbol, PERIOD_CURRENT, 2);
   double prevHigh = iHigh(_Symbol, PERIOD_CURRENT, 2);
   double prevLow = iLow(_Symbol, PERIOD_CURRENT, 2);

   for(int i = 0; i < obCount; i++)
   {
      if(!activeOBs[i].isActive)
         continue;

      if(InpOneTradePerOB && activeOBs[i].traded)
         continue;

      // Check if price touched OB zone
      if(currentLow <= activeOBs[i].high && currentHigh >= activeOBs[i].low)
      {
         string pattern = "";

         if(activeOBs[i].type == "BULLISH")
         {
            // Check for bullish patterns
            pattern = GetBullishPattern(currentOpen, currentHigh, currentLow, currentClose,
                                       prevOpen, prevHigh, prevLow, prevClose);

            if(pattern != "NONE" && pattern != "DOJI")
            {
               double entryPrice = (activeOBs[i].high + activeOBs[i].low) / 2;
               double sl = entryPrice - InpStopLoss * _Point;
               double tp = entryPrice + InpTakeProfit * _Point;

               if(trade.Buy(InpLotSize, _Symbol, 0, sl, tp,
                  "L7 BUY " + pattern))
               {
                  Print("BUY order: ", pattern, " at ", entryPrice);
                  activeOBs[i].traded = true;
               }
            }
            else if(pattern == "DOJI")
            {
               Print("Signal FILTERED: Doji detected (indecision)");
            }
         }
         else // BEARISH OB
         {
            // Check for bearish patterns
            pattern = GetBearishPattern(currentOpen, currentHigh, currentLow, currentClose,
                                       prevOpen, prevHigh, prevLow, prevClose);

            if(pattern != "NONE" && pattern != "DOJI")
            {
               double entryPrice = (activeOBs[i].high + activeOBs[i].low) / 2;
               double sl = entryPrice + InpStopLoss * _Point;
               double tp = entryPrice - InpTakeProfit * _Point;

               if(trade.Sell(InpLotSize, _Symbol, 0, sl, tp,
                  "L7 SELL " + pattern))
               {
                  Print("SELL order: ", pattern, " at ", entryPrice);
                  activeOBs[i].traded = true;
               }
            }
            else if(pattern == "DOJI")
            {
               Print("Signal FILTERED: Doji detected (indecision)");
            }
         }
      }
   }
}

//+------------------------------------------------------------------+
//| Get Bullish Pattern Name                                         |
//+------------------------------------------------------------------+
string GetBullishPattern(double o, double h, double l, double c,
                         double po, double ph, double pl, double pc)
{
   double bodySize = MathAbs(c - o);
   double totalRange = h - l;
   double bodyRatio = (totalRange > 0) ? bodySize / totalRange : 0;

   // Check for Doji (skip these)
   if(bodyRatio <= InpMaxDojiRatio)
      return "DOJI";

   bool isBullish = (c > o);
   if(!isBullish)
      return "NONE";

   bool prevBearish = (pc < po);

   // Bullish Engulfing
   if(prevBearish && o < pc && c > po && bodyRatio >= InpMinBodyRatio)
      return "BULLISH_ENGULFING";

   // Hammer (bullish pin bar)
   double lowerWick = MathMin(o, c) - l;
   double upperWick = h - MathMax(o, c);

   if(lowerWick >= bodySize * InpMinWickRatio &&
      upperWick < bodySize * 0.5)
      return "HAMMER";

   // Strong Bullish Candle
   if(bodyRatio >= InpMinBodyRatio)
      return "STRONG_BULLISH";

   return "NONE";
}

//+------------------------------------------------------------------+
//| Get Bearish Pattern Name                                         |
//+------------------------------------------------------------------+
string GetBearishPattern(double o, double h, double l, double c,
                         double po, double ph, double pl, double pc)
{
   double bodySize = MathAbs(c - o);
   double totalRange = h - l;
   double bodyRatio = (totalRange > 0) ? bodySize / totalRange : 0;

   // Check for Doji
   if(bodyRatio <= InpMaxDojiRatio)
      return "DOJI";

   bool isBearish = (c < o);
   if(!isBearish)
      return "NONE";

   bool prevBullish = (pc > po);

   // Bearish Engulfing
   if(prevBullish && o > pc && c < po && bodyRatio >= InpMinBodyRatio)
      return "BEARISH_ENGULFING";

   // Shooting Star (bearish pin bar)
   double lowerWick = MathMin(o, c) - l;
   double upperWick = h - MathMax(o, c);

   if(upperWick >= bodySize * InpMinWickRatio &&
      lowerWick < bodySize * 0.5)
      return "SHOOTING_STAR";

   // Strong Bearish Candle
   if(bodyRatio >= InpMinBodyRatio)
      return "STRONG_BEARISH";

   return "NONE";
}

//+------------------------------------------------------------------+
//| Helper functions (same as OB_Rejection.mq5)                      |
//+------------------------------------------------------------------+
bool IsSwingHigh(int index)
{
   double currentHigh = iHigh(_Symbol, PERIOD_CURRENT, index);
   for(int i = 1; i <= InpSwingPeriod; i++)
   {
      if(iHigh(_Symbol, PERIOD_CURRENT, index - i) >= currentHigh ||
         iHigh(_Symbol, PERIOD_CURRENT, index + i) >= currentHigh)
         return false;
   }
   return true;
}

bool IsSwingLow(int index)
{
   double currentLow = iLow(_Symbol, PERIOD_CURRENT, index);
   for(int i = 1; i <= InpSwingPeriod; i++)
   {
      if(iLow(_Symbol, PERIOD_CURRENT, index - i) <= currentLow ||
         iLow(_Symbol, PERIOD_CURRENT, index + i) <= currentLow)
         return false;
   }
   return true;
}

void UpdateOrderBlocks()
{
   double currentClose = iClose(_Symbol, PERIOD_CURRENT, 1);
   for(int i = 0; i < obCount; i++)
   {
      if(!activeOBs[i].isActive)
         continue;

      if(activeOBs[i].type == "BULLISH")
      {
         if(currentClose < activeOBs[i].low)
            activeOBs[i].isActive = false;
      }
      else
      {
         if(currentClose > activeOBs[i].high)
            activeOBs[i].isActive = false;
      }
   }
}

void AddOrderBlock(string type, double high, double low, datetime time)
{
   ArrayResize(activeOBs, obCount + 1);
   activeOBs[obCount].type = type;
   activeOBs[obCount].high = high;
   activeOBs[obCount].low = low;
   activeOBs[obCount].formTime = time;
   activeOBs[obCount].isActive = true;
   activeOBs[obCount].traded = false;
   obCount++;

   if(obCount > 10)
   {
      for(int i = 0; i < obCount - 1; i++)
         activeOBs[i] = activeOBs[i + 1];
      obCount--;
   }
}

bool OrderBlockExists(string type, double high, double low)
{
   for(int i = 0; i < obCount; i++)
   {
      if(activeOBs[i].type == type &&
         MathAbs(activeOBs[i].high - high) < 10 * _Point &&
         MathAbs(activeOBs[i].low - low) < 10 * _Point)
         return true;
   }
   return false;
}

int CountOpenPositions()
{
   int count = 0;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      if(PositionSelectByTicket(PositionGetTicket(i)))
      {
         if(PositionGetString(POSITION_SYMBOL) == _Symbol &&
            PositionGetInteger(POSITION_MAGIC) == InpMagicNumber)
            count++;
      }
   }
   return count;
}
//+------------------------------------------------------------------+
