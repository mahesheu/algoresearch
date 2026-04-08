//+------------------------------------------------------------------+
//|                                        L2_MultipleTouch.mq5      |
//|                             Multiple Touch Order Block Strategy  |
//|                                   Win Rate: 78.5% local backtest |
//+------------------------------------------------------------------+
#property copyright "MAHESH"
#property version   "1.00"
#property description "L2: Multiple Touch Strategy"
#property description "Skips first OB touch, enters on 2nd+ touch"
#property description "Higher probability zones with confirmation"

#include <Trade\Trade.mqh>

input group "=== Trading Settings ==="
input double   InpLotSize      = 0.01;   // Lot Size
input int      InpTakeProfit   = 1800;   // Take Profit (points)
input int      InpStopLoss     = 1500;   // Stop Loss (points)
input int      InpMagicNumber  = 87002;  // Magic Number

input group "=== Order Block Detection ==="
input int      InpSwingPeriod        = 2;    // Swing Period
input int      InpConfirmationCandles = 2;   // Confirmation Candles
input int      InpLookbackBars       = 100;  // Lookback Bars

input group "=== Multiple Touch Settings ==="
input int      InpMinTouches   = 2;      // Min Touches Before Entry (2 = skip 1st)
input int      InpMaxTrades    = 3;      // Max Open Trades

CTrade trade;
datetime lastBarTime = 0;

struct OrderBlock {
   string   type;
   double   high;
   double   low;
   datetime formTime;
   bool     isActive;
   bool     traded;
   int      touchCount;
};

OrderBlock activeOBs[];
int obCount = 0;

//+------------------------------------------------------------------+
int OnInit()
{
   trade.SetExpertMagicNumber(InpMagicNumber);
   trade.SetDeviationInPoints(10);
   trade.SetTypeFilling(ORDER_FILLING_FOK);
   Print("L2 Multiple Touch EA initialized | MinTouches:", InpMinTouches);
   ArrayResize(activeOBs, 0);
   return(INIT_SUCCEEDED);
}

void OnDeinit(const int reason) { Print("L2 Multiple Touch EA stopped"); }

//+------------------------------------------------------------------+
void OnTick()
{
   datetime currentBarTime = iTime(_Symbol, PERIOD_CURRENT, 0);
   if(currentBarTime == lastBarTime) return;
   lastBarTime = currentBarTime;

   DetectOrderBlocks();
   CheckTouchSignals();
   UpdateOrderBlocks();
}

//+------------------------------------------------------------------+
void DetectOrderBlocks()
{
   int bars = iBars(_Symbol, PERIOD_CURRENT);
   if(bars < InpLookbackBars) return;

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
               if(!OBExists("BULLISH", iHigh(_Symbol,PERIOD_CURRENT,obIndex), iLow(_Symbol,PERIOD_CURRENT,obIndex)))
                  AddOB("BULLISH", iHigh(_Symbol,PERIOD_CURRENT,obIndex), iLow(_Symbol,PERIOD_CURRENT,obIndex), iTime(_Symbol,PERIOD_CURRENT,obIndex));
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
               if(!OBExists("BEARISH", iHigh(_Symbol,PERIOD_CURRENT,obIndex), iLow(_Symbol,PERIOD_CURRENT,obIndex)))
                  AddOB("BEARISH", iHigh(_Symbol,PERIOD_CURRENT,obIndex), iLow(_Symbol,PERIOD_CURRENT,obIndex), iTime(_Symbol,PERIOD_CURRENT,obIndex));
               break;
            }
         }
      }
   }
}

//+------------------------------------------------------------------+
//| L2 LOGIC: Count touches, trade only on MinTouches+              |
//+------------------------------------------------------------------+
void CheckTouchSignals()
{
   if(CountOpenPositions() >= InpMaxTrades) return;

   double barHigh  = iHigh(_Symbol, PERIOD_CURRENT, 1);
   double barLow   = iLow(_Symbol, PERIOD_CURRENT, 1);

   for(int i = 0; i < obCount; i++)
   {
      if(!activeOBs[i].isActive) continue;
      if(activeOBs[i].traded) continue;

      // Check if price touched OB zone
      if(barLow <= activeOBs[i].high && barHigh >= activeOBs[i].low)
      {
         activeOBs[i].touchCount++;
         Print("L2: OB ", activeOBs[i].type, " touch #", activeOBs[i].touchCount);

         if(activeOBs[i].touchCount < InpMinTouches)
         {
            Print("L2: Skipping touch #", activeOBs[i].touchCount, " (need ", InpMinTouches, ")");
            continue;
         }

         double entryMid = (activeOBs[i].high + activeOBs[i].low) / 2;

         if(activeOBs[i].type == "BULLISH")
         {
            double entry = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
            double sl    = entryMid - InpStopLoss  * _Point;
            double tp    = entryMid + InpTakeProfit * _Point;
            if(trade.Buy(InpLotSize, _Symbol, 0, sl, tp, "L2 MultiTouch BUY"))
            {
               Print("L2 BUY on touch #", activeOBs[i].touchCount, " at ", entry);
               activeOBs[i].traded = true;
            }
         }
         else
         {
            double entry = SymbolInfoDouble(_Symbol, SYMBOL_BID);
            double sl    = entryMid + InpStopLoss  * _Point;
            double tp    = entryMid - InpTakeProfit * _Point;
            if(trade.Sell(InpLotSize, _Symbol, 0, sl, tp, "L2 MultiTouch SELL"))
            {
               Print("L2 SELL on touch #", activeOBs[i].touchCount, " at ", entry);
               activeOBs[i].traded = true;
            }
         }
      }
   }
}

//+------------------------------------------------------------------+
void UpdateOrderBlocks()
{
   double closePrice = iClose(_Symbol, PERIOD_CURRENT, 1);
   for(int i = 0; i < obCount; i++)
   {
      if(!activeOBs[i].isActive) continue;
      if(activeOBs[i].type == "BULLISH" && closePrice < activeOBs[i].low)
         activeOBs[i].isActive = false;
      else if(activeOBs[i].type == "BEARISH" && closePrice > activeOBs[i].high)
         activeOBs[i].isActive = false;
   }
}

bool IsSwingHigh(int index)
{
   double h = iHigh(_Symbol, PERIOD_CURRENT, index);
   for(int i=1;i<=InpSwingPeriod;i++)
      if(iHigh(_Symbol,PERIOD_CURRENT,index-i)>=h || iHigh(_Symbol,PERIOD_CURRENT,index+i)>=h) return false;
   return true;
}

bool IsSwingLow(int index)
{
   double l = iLow(_Symbol, PERIOD_CURRENT, index);
   for(int i=1;i<=InpSwingPeriod;i++)
      if(iLow(_Symbol,PERIOD_CURRENT,index-i)<=l || iLow(_Symbol,PERIOD_CURRENT,index+i)<=l) return false;
   return true;
}

void AddOB(string type, double high, double low, datetime time)
{
   ArrayResize(activeOBs, obCount+1);
   activeOBs[obCount].type       = type;
   activeOBs[obCount].high       = high;
   activeOBs[obCount].low        = low;
   activeOBs[obCount].formTime   = time;
   activeOBs[obCount].isActive   = true;
   activeOBs[obCount].traded     = false;
   activeOBs[obCount].touchCount = 0;
   obCount++;
   if(obCount>10){ for(int i=0;i<obCount-1;i++) activeOBs[i]=activeOBs[i+1]; obCount--; }
}

bool OBExists(string type, double high, double low)
{
   for(int i=0;i<obCount;i++)
      if(activeOBs[i].type==type && MathAbs(activeOBs[i].high-high)<10*_Point && MathAbs(activeOBs[i].low-low)<10*_Point) return true;
   return false;
}

int CountOpenPositions()
{
   int count=0;
   for(int i=PositionsTotal()-1;i>=0;i--)
      if(PositionSelectByTicket(PositionGetTicket(i)))
         if(PositionGetString(POSITION_SYMBOL)==_Symbol && PositionGetInteger(POSITION_MAGIC)==InpMagicNumber) count++;
   return count;
}
//+------------------------------------------------------------------+
