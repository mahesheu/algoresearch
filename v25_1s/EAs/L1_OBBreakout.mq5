//+------------------------------------------------------------------+
//|                                          L1_OBBreakout.mq5       |
//|                              OB Breakout (Invalidation) Strategy |
//|                                   Win Rate: 43.8% local backtest |
//+------------------------------------------------------------------+
#property copyright "MAHESH"
#property version   "1.00"
#property description "L1: OB Breakout Strategy"
#property description "Enters when Order Block is BROKEN (invalidated)"
#property description "Bullish OB broken down = SELL | Bearish OB broken up = BUY"

#include <Trade\Trade.mqh>

//--- Input parameters
input group "=== Trading Settings ==="
input double   InpLotSize      = 0.01;   // Lot Size
input int      InpTakeProfit   = 1000;   // Take Profit (points)
input int      InpStopLoss     = 1500;   // Stop Loss (points)
input int      InpMagicNumber  = 87001;  // Magic Number

input group "=== Order Block Detection ==="
input int      InpSwingPeriod        = 2;    // Swing Period
input int      InpConfirmationCandles = 2;   // Confirmation Candles
input int      InpLookbackBars       = 100;  // Lookback Bars

input group "=== Trade Management ==="
input int      InpMaxTrades    = 3;      // Max Open Trades
input bool     InpOneTradePerOB = true;  // One Trade Per OB

//--- Globals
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
int OnInit()
{
   trade.SetExpertMagicNumber(InpMagicNumber);
   trade.SetDeviationInPoints(10);
   trade.SetTypeFilling(ORDER_FILLING_FOK);
   Print("L1 OB Breakout EA initialized | TP:", InpTakeProfit, " SL:", InpStopLoss);
   ArrayResize(activeOBs, 0);
   return(INIT_SUCCEEDED);
}

void OnDeinit(const int reason) { Print("L1 OB Breakout EA stopped"); }

//+------------------------------------------------------------------+
void OnTick()
{
   datetime currentBarTime = iTime(_Symbol, PERIOD_CURRENT, 0);
   if(currentBarTime == lastBarTime) return;
   lastBarTime = currentBarTime;

   DetectOrderBlocks();
   CheckBreakoutSignals();
   UpdateOrderBlocks();
}

//+------------------------------------------------------------------+
void DetectOrderBlocks()
{
   int bars = iBars(_Symbol, PERIOD_CURRENT);
   if(bars < InpLookbackBars) return;

   for(int i = InpSwingPeriod + 5; i < InpLookbackBars; i++)
   {
      // Bullish CHoCH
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
      // Bearish CHoCH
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
//| L1 LOGIC: Enter when OB is BROKEN (opposite of rejection)        |
//+------------------------------------------------------------------+
void CheckBreakoutSignals()
{
   if(CountOpenPositions() >= InpMaxTrades) return;

   double closePrice = iClose(_Symbol, PERIOD_CURRENT, 1);

   for(int i = 0; i < obCount; i++)
   {
      if(!activeOBs[i].isActive) continue;
      if(InpOneTradePerOB && activeOBs[i].traded) continue;

      if(activeOBs[i].type == "BULLISH" && closePrice < activeOBs[i].low)
      {
         // Bullish OB broken DOWN → SELL
         double entry = SymbolInfoDouble(_Symbol, SYMBOL_BID);
         double sl    = entry + InpStopLoss  * _Point;
         double tp    = entry - InpTakeProfit * _Point;

         if(trade.Sell(InpLotSize, _Symbol, 0, sl, tp, "L1 OB Breakout SELL"))
         {
            Print("L1 SELL: OB Broken Down at ", entry);
            activeOBs[i].traded   = true;
            activeOBs[i].isActive = false;
         }
      }
      else if(activeOBs[i].type == "BEARISH" && closePrice > activeOBs[i].high)
      {
         // Bearish OB broken UP → BUY
         double entry = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
         double sl    = entry - InpStopLoss  * _Point;
         double tp    = entry + InpTakeProfit * _Point;

         if(trade.Buy(InpLotSize, _Symbol, 0, sl, tp, "L1 OB Breakout BUY"))
         {
            Print("L1 BUY: OB Broken Up at ", entry);
            activeOBs[i].traded   = true;
            activeOBs[i].isActive = false;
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

void AddOB(string type, double high, double low, datetime time)
{
   ArrayResize(activeOBs, obCount + 1);
   activeOBs[obCount].type     = type;
   activeOBs[obCount].high     = high;
   activeOBs[obCount].low      = low;
   activeOBs[obCount].formTime = time;
   activeOBs[obCount].isActive = true;
   activeOBs[obCount].traded   = false;
   obCount++;
   if(obCount > 10) { for(int i=0;i<obCount-1;i++) activeOBs[i]=activeOBs[i+1]; obCount--; }
}

bool OBExists(string type, double high, double low)
{
   for(int i=0;i<obCount;i++)
      if(activeOBs[i].type==type && MathAbs(activeOBs[i].high-high)<10*_Point && MathAbs(activeOBs[i].low-low)<10*_Point)
         return true;
   return false;
}

int CountOpenPositions()
{
   int count = 0;
   for(int i=PositionsTotal()-1;i>=0;i--)
      if(PositionSelectByTicket(PositionGetTicket(i)))
         if(PositionGetString(POSITION_SYMBOL)==_Symbol && PositionGetInteger(POSITION_MAGIC)==InpMagicNumber)
            count++;
   return count;
}
//+------------------------------------------------------------------+
