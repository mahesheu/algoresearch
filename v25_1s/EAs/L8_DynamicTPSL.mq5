//+------------------------------------------------------------------+
//|                                         L8_DynamicTPSL.mq5       |
//|                        Dynamic TP/SL via ATR - BEST PERFORMER    |
//|                                   Win Rate: 74.0% local backtest |
//+------------------------------------------------------------------+
#property copyright "MAHESH"
#property version   "1.00"
#property description "L8: Dynamic TP/SL Strategy  *** BEST PERFORMER ***"
#property description "ATR-based adaptive TP/SL — wider in volatile markets"
#property description "Uses proper ATR: max(H-L, |H-prevC|, |L-prevC|)"

#include <Trade\Trade.mqh>

input group "=== Trading Settings ==="
input double   InpLotSize      = 0.01;   // Lot Size
input int      InpMagicNumber  = 87008;  // Magic Number

input group "=== Order Block Detection ==="
input int      InpSwingPeriod        = 2;    // Swing Period
input int      InpConfirmationCandles = 2;   // Confirmation Candles
input int      InpLookbackBars       = 100;  // Lookback Bars

input group "=== ATR Dynamic TP/SL ==="
input int      InpATRPeriod        = 14;    // ATR Period
input double   InpTPMultiplier     = 2.5;   // TP = ATR × Multiplier
input double   InpSLMultiplier     = 1.5;   // SL = ATR × Multiplier
input int      InpMinTP            = 800;   // Minimum TP (points)
input int      InpMaxTP            = 3000;  // Maximum TP (points)
input int      InpMinSL            = 500;   // Minimum SL (points)
input int      InpMaxSL            = 2000;  // Maximum SL (points)

input group "=== Trade Management ==="
input int      InpMaxTrades    = 3;      // Max Open Trades
input bool     InpOneTradePerOB = true;  // One Trade Per OB

CTrade trade;
datetime lastBarTime = 0;
int atrHandle = INVALID_HANDLE;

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

   atrHandle = iATR(_Symbol, PERIOD_CURRENT, InpATRPeriod);
   if(atrHandle == INVALID_HANDLE)
   {
      Print("L8: Failed to create ATR indicator");
      return(INIT_FAILED);
   }

   Print("L8 Dynamic TP/SL EA initialized | ATR:", InpATRPeriod, " TP:", InpTPMultiplier, "x SL:", InpSLMultiplier, "x");
   ArrayResize(activeOBs, 0);
   return(INIT_SUCCEEDED);
}

void OnDeinit(const int reason)
{
   if(atrHandle != INVALID_HANDLE) IndicatorRelease(atrHandle);
   Print("L8 Dynamic TP/SL EA stopped");
}

//+------------------------------------------------------------------+
void OnTick()
{
   datetime currentBarTime = iTime(_Symbol, PERIOD_CURRENT, 0);
   if(currentBarTime == lastBarTime) return;
   lastBarTime = currentBarTime;

   DetectOrderBlocks();
   CheckDynamicSignals();
   UpdateOrderBlocks();
}

//+------------------------------------------------------------------+
double GetATR()
{
   double atrBuffer[];
   ArraySetAsSeries(atrBuffer, true);
   if(CopyBuffer(atrHandle, 0, 1, 1, atrBuffer) <= 0) return 0;
   return atrBuffer[0];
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
//| L8 LOGIC: OB touch + ATR-based TP/SL                            |
//+------------------------------------------------------------------+
void CheckDynamicSignals()
{
   if(CountOpenPositions() >= InpMaxTrades) return;

   double atr = GetATR();
   if(atr <= 0) return;

   // Calculate dynamic distances
   double rawTP = atr * InpTPMultiplier;
   double rawSL = atr * InpSLMultiplier;
   double tpDist = MathMax(InpMinTP * _Point, MathMin(InpMaxTP * _Point, rawTP));
   double slDist = MathMax(InpMinSL * _Point, MathMin(InpMaxSL * _Point, rawSL));

   double barHigh = iHigh(_Symbol, PERIOD_CURRENT, 1);
   double barLow  = iLow(_Symbol, PERIOD_CURRENT, 1);

   for(int i = 0; i < obCount; i++)
   {
      if(!activeOBs[i].isActive) continue;
      if(InpOneTradePerOB && activeOBs[i].traded) continue;

      if(barLow <= activeOBs[i].high && barHigh >= activeOBs[i].low)
      {
         if(activeOBs[i].type == "BULLISH")
         {
            double entry = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
            double sl    = entry - slDist;
            double tp    = entry + tpDist;
            if(trade.Buy(InpLotSize, _Symbol, 0, sl, tp, "L8 ATR BUY"))
            {
               Print("L8 BUY | ATR:", atr/_Point, " pts | TP:", tpDist/_Point, " SL:", slDist/_Point, " RR:1:", tpDist/slDist);
               activeOBs[i].traded = true;
            }
         }
         else
         {
            double entry = SymbolInfoDouble(_Symbol, SYMBOL_BID);
            double sl    = entry + slDist;
            double tp    = entry - tpDist;
            if(trade.Sell(InpLotSize, _Symbol, 0, sl, tp, "L8 ATR SELL"))
            {
               Print("L8 SELL | ATR:", atr/_Point, " pts | TP:", tpDist/_Point, " SL:", slDist/_Point, " RR:1:", tpDist/slDist);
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
