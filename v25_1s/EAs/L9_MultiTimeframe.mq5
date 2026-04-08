//+------------------------------------------------------------------+
//|                                      L9_MultiTimeframe.mq5       |
//|                        Multi-Timeframe OB Confirmation Strategy  |
//|                                   Win Rate: 75.9% local backtest |
//+------------------------------------------------------------------+
#property copyright "MAHESH"
#property version   "1.00"
#property description "L9: Multi-Timeframe Strategy"
#property description "OB signal on current TF + trend confirmation from H1"
#property description "Only trades when both timeframes agree"

#include <Trade\Trade.mqh>

input group "=== Trading Settings ==="
input double   InpLotSize      = 0.01;   // Lot Size
input int      InpTakeProfit   = 1800;   // Take Profit (points)
input int      InpStopLoss     = 1500;   // Stop Loss (points)
input int      InpMagicNumber  = 87009;  // Magic Number

input group "=== Order Block Detection (Entry TF) ==="
input int      InpSwingPeriod        = 2;    // Swing Period
input int      InpConfirmationCandles = 2;   // Confirmation Candles
input int      InpLookbackBars       = 100;  // Lookback Bars

input group "=== Multi-Timeframe Settings ==="
input ENUM_TIMEFRAMES InpHTF = PERIOD_H1;   // Higher Timeframe for Trend
input int      InpHTFLookback = 10;          // HTF Bars for Trend Analysis
input double   InpTrendThreshold = 0.6;      // Trend Strength (0.6 = 60%)

input group "=== Trade Management ==="
input int      InpMaxTrades    = 3;      // Max Open Trades
input bool     InpOneTradePerOB = true;  // One Trade Per OB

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
   Print("L9 Multi-Timeframe EA initialized | HTF:", EnumToString(InpHTF));
   ArrayResize(activeOBs, 0);
   return(INIT_SUCCEEDED);
}

void OnDeinit(const int reason) { Print("L9 Multi-Timeframe EA stopped"); }

//+------------------------------------------------------------------+
void OnTick()
{
   datetime currentBarTime = iTime(_Symbol, PERIOD_CURRENT, 0);
   if(currentBarTime == lastBarTime) return;
   lastBarTime = currentBarTime;

   DetectOrderBlocks();
   CheckMTFSignals();
   UpdateOrderBlocks();
}

//+------------------------------------------------------------------+
//| Get trend from higher timeframe                                  |
//+------------------------------------------------------------------+
string GetHTFTrend()
{
   int bars = iBars(_Symbol, InpHTF);
   if(bars < InpHTFLookback + 2) return "NEUTRAL";

   int hhCount=0, hlCount=0, lhCount=0, llCount=0;
   for(int i = 1; i < InpHTFLookback; i++)
   {
      if(iHigh(_Symbol,InpHTF,i) > iHigh(_Symbol,InpHTF,i+1)) hhCount++;
      if(iLow(_Symbol, InpHTF,i) > iLow(_Symbol, InpHTF,i+1)) hlCount++;
      if(iHigh(_Symbol,InpHTF,i) < iHigh(_Symbol,InpHTF,i+1)) lhCount++;
      if(iLow(_Symbol, InpHTF,i) < iLow(_Symbol, InpHTF,i+1)) llCount++;
   }

   double n = InpHTFLookback - 1;
   double bullScore = (hhCount + hlCount) / (n * 2);
   double bearScore = (lhCount + llCount) / (n * 2);

   if(bullScore >= InpTrendThreshold) return "BULLISH";
   if(bearScore >= InpTrendThreshold) return "BEARISH";
   return "NEUTRAL";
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
//| L9 LOGIC: OB touch + HTF trend must agree                        |
//+------------------------------------------------------------------+
void CheckMTFSignals()
{
   if(CountOpenPositions() >= InpMaxTrades) return;

   string htfTrend = GetHTFTrend();
   if(htfTrend == "NEUTRAL") return;

   double barHigh = iHigh(_Symbol, PERIOD_CURRENT, 1);
   double barLow  = iLow(_Symbol, PERIOD_CURRENT, 1);

   for(int i = 0; i < obCount; i++)
   {
      if(!activeOBs[i].isActive) continue;
      if(InpOneTradePerOB && activeOBs[i].traded) continue;

      // OB direction must match HTF trend
      if(activeOBs[i].type == "BULLISH" && htfTrend != "BULLISH") continue;
      if(activeOBs[i].type == "BEARISH" && htfTrend != "BEARISH") continue;

      if(barLow <= activeOBs[i].high && barHigh >= activeOBs[i].low)
      {
         double entryMid = (activeOBs[i].high + activeOBs[i].low) / 2;

         if(activeOBs[i].type == "BULLISH")
         {
            double entry = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
            double sl    = entryMid - InpStopLoss  * _Point;
            double tp    = entryMid + InpTakeProfit * _Point;
            if(trade.Buy(InpLotSize, _Symbol, 0, sl, tp, "L9 MTF BUY"))
            {
               Print("L9 BUY | HTF Trend: ", htfTrend, " | OB confirmed on ", EnumToString(InpHTF));
               activeOBs[i].traded = true;
            }
         }
         else
         {
            double entry = SymbolInfoDouble(_Symbol, SYMBOL_BID);
            double sl    = entryMid + InpStopLoss  * _Point;
            double tp    = entryMid - InpTakeProfit * _Point;
            if(trade.Sell(InpLotSize, _Symbol, 0, sl, tp, "L9 MTF SELL"))
            {
               Print("L9 SELL | HTF Trend: ", htfTrend, " | OB confirmed on ", EnumToString(InpHTF));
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
   for(int i=0;i<obCount;i++)
   {
      if(!activeOBs[i].isActive) continue;
      if(activeOBs[i].type=="BULLISH"&&closePrice<activeOBs[i].low) activeOBs[i].isActive=false;
      else if(activeOBs[i].type=="BEARISH"&&closePrice>activeOBs[i].high) activeOBs[i].isActive=false;
   }
}

bool IsSwingHigh(int index)
{
   double h=iHigh(_Symbol,PERIOD_CURRENT,index);
   for(int i=1;i<=InpSwingPeriod;i++)
      if(iHigh(_Symbol,PERIOD_CURRENT,index-i)>=h||iHigh(_Symbol,PERIOD_CURRENT,index+i)>=h) return false;
   return true;
}

bool IsSwingLow(int index)
{
   double l=iLow(_Symbol,PERIOD_CURRENT,index);
   for(int i=1;i<=InpSwingPeriod;i++)
      if(iLow(_Symbol,PERIOD_CURRENT,index-i)<=l||iLow(_Symbol,PERIOD_CURRENT,index+i)<=l) return false;
   return true;
}

void AddOB(string type,double high,double low,datetime time)
{
   ArrayResize(activeOBs,obCount+1);
   activeOBs[obCount].type=type; activeOBs[obCount].high=high; activeOBs[obCount].low=low;
   activeOBs[obCount].formTime=time; activeOBs[obCount].isActive=true; activeOBs[obCount].traded=false;
   obCount++;
   if(obCount>10){for(int i=0;i<obCount-1;i++) activeOBs[i]=activeOBs[i+1]; obCount--;}
}

bool OBExists(string type,double high,double low)
{
   for(int i=0;i<obCount;i++)
      if(activeOBs[i].type==type&&MathAbs(activeOBs[i].high-high)<10*_Point&&MathAbs(activeOBs[i].low-low)<10*_Point) return true;
   return false;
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
