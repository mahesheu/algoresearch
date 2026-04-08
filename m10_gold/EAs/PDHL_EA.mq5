//+------------------------------------------------------------------+
//|                                                   PDHL_EA.mq5   |
//|                                                            MAHESH |
//|          Previous Day High/Low — Bounce & Breakout — XAUUSD      |
//|                                                                   |
//|  Concept: Yesterday's high/low are the most-watched institutional |
//|  levels. Two setups trade off these levels:                       |
//|                                                                   |
//|  BREAKOUT: Bar closes beyond PDH or PDL with strong body.        |
//|            → Price escaped the level with conviction.            |
//|            → Trade continuation.                                  |
//|                                                                   |
//|  BOUNCE:   Bar approaches PDH/PDL within proximity threshold,    |
//|            forms a reversal candle and closes back inside.       |
//|            → Institutional rejection at key level.               |
//|            → Trade the reversal.                                  |
//|                                                                   |
//|  Backtest result (XAUUSD M10, 3 months, 0.01 lot):              |
//|    Trades: 372 | WR: 25.5% | PF: 2.15 | P&L: $203.00           |
//|  Best hours: 07h(PF5.3), 12h(PF4.7), 16–18h(PF4.0), 20h(PF4.0)|
//|  Worst hours: 08h(0 wins), 10h, 11h                             |
//|  Ref: BACKTEST_RESULTS.md — Strategy S14                         |
//+------------------------------------------------------------------+
#property copyright "MAHESH"
#property link      ""
#property version   "1.00"
#property description "PDH/PDL Bounce + Breakout EA for XAUUSD M10"
#property description "Trades off yesterday's high and low — institutional levels"
#property description "Best hours: 07h, 12h, 16h, 17h, 18h, 20h UTC"
#property strict

#include <Trade\Trade.mqh>

//+------------------------------------------------------------------+
//| INPUTS                                                            |
//+------------------------------------------------------------------+

input group "══════════ TRADE SETTINGS ══════════"
input double InpLotSize          = 0.01;   // Lot Size
input int    InpMagicNumber      = 502602; // Magic Number
input int    InpMaxSpread        = 50;     // Max Spread (points)
input int    InpMaxOpenTrades    = 1;      // Max Open Trades
input int    InpSlippage         = 30;     // Slippage (points)
input int    InpCooldownBars     = 3;      // Cooldown bars after close

input group "══════════ LEVEL SETTINGS ══════════"
input int    InpProximityPts     = 30;     // Bounce zone: within N pts of PDH/PDL
input double InpMinBodyRatio     = 0.50;   // Min body ratio for signal candle
input bool   InpTradeBreakout    = true;   // Enable PDH/PDL breakout trades
input bool   InpTradeBounce      = true;   // Enable PDH/PDL bounce trades

input group "══════════ TP / SL ══════════"
input int    InpTakeProfit       = 400;    // Take Profit (points)
input int    InpStopLoss         = 150;    // Stop Loss (points)

input group "══════════ TRADE MANAGEMENT ══════════"
input bool   InpUseBreakeven     = true;   // Enable Breakeven
input int    InpBreakevenTrigger = 100;    // Breakeven trigger (points)
input int    InpBreakevenOffset  = 10;     // Breakeven offset (points)
input bool   InpUseTrailing      = false;  // Enable Trailing Stop
input int    InpTrailingStart    = 250;    // Trailing start (points)
input int    InpTrailingStep     = 60;     // Trailing step (points)

input group "══════════ HOUR FILTER ══════════"
input bool   InpUseHourFilter    = true;   // Enable hour filter
input bool   InpBlock08          = true;   // Block 08h UTC (0 wins in backtest)
input bool   InpBlock10          = true;   // Block 10h UTC (losing)
input bool   InpBlock11          = true;   // Block 11h UTC (7% WR, losing)

input group "══════════ DEBUG ══════════"
input bool   InpShowLogs         = true;   // Show PDH/PDL levels in journal

//+------------------------------------------------------------------+
//| GLOBALS                                                           |
//+------------------------------------------------------------------+
CTrade   trade;
datetime lastBarTime   = 0;
int      cooldownCount = 0;

double   pdh = 0, pdl = 0;       // Previous day high / low
datetime lastLevelDate = 0;       // Last date we computed PDH/PDL

//+------------------------------------------------------------------+
//| INIT                                                              |
//+------------------------------------------------------------------+
int OnInit()
{
   trade.SetExpertMagicNumber(InpMagicNumber);
   trade.SetDeviationInPoints(InpSlippage);
   trade.SetTypeFilling(ORDER_FILLING_FOK);

   Print("══════════════════════════════════════════");
   Print("  PDH/PDL Bounce + Breakout EA");
   Print("  Symbol  : ", Symbol(), " | TF: M10");
   Print("  Proximity: ", InpProximityPts, " pts");
   Print("  TP: ", InpTakeProfit, " pts | SL: ", InpStopLoss, " pts");
   Print("  R:R = 1:", DoubleToString((double)InpTakeProfit/InpStopLoss, 2));
   Print("  Breakout trades: ", InpTradeBreakout ? "ON" : "OFF");
   Print("  Bounce trades  : ", InpTradeBounce   ? "ON" : "OFF");
   Print("══════════════════════════════════════════");

   return INIT_SUCCEEDED;
}

//+------------------------------------------------------------------+
//| TICK                                                              |
//+------------------------------------------------------------------+
void OnTick()
{
   datetime currentBar = iTime(Symbol(), Period(), 0);
   if(currentBar == lastBarTime)
   {
      ManageTrades();
      return;
   }
   lastBarTime = currentBar;

   // Spread filter
   if((double)SymbolInfoInteger(Symbol(), SYMBOL_SPREAD) > InpMaxSpread)
      return;

   // Hour filter
   if(InpUseHourFilter && IsBlockedHour())
      return;

   // Cooldown
   if(cooldownCount > 0) { cooldownCount--; return; }

   // Max trades
   if(CountTrades() >= InpMaxOpenTrades) return;

   // Update PDH/PDL on new day
   UpdateDailyLevels();

   if(pdh <= 0 || pdl <= 0) return;

   // ── BAR 1 OHLC ────────────────────────────────────────────────
   double o1  = iOpen (Symbol(), Period(), 1);
   double h1  = iHigh (Symbol(), Period(), 1);
   double l1  = iLow  (Symbol(), Period(), 1);
   double cl1 = iClose(Symbol(), Period(), 1);
   double rng = h1 - l1;
   if(rng <= 0) return;

   double bodyRatio = MathAbs(cl1 - o1) / rng;
   bool   isBull    = cl1 > o1;
   bool   isBear    = cl1 < o1;

   double point  = SymbolInfoDouble(Symbol(), SYMBOL_POINT);
   int    digits = (int)SymbolInfoInteger(Symbol(), SYMBOL_DIGITS);
   double prox   = InpProximityPts * point;

   if(InpShowLogs)
      Print("PDH=", DoubleToString(pdh, digits),
            " PDL=", DoubleToString(pdl, digits),
            " | Bar: O=", o1, " H=", h1, " L=", l1, " C=", cl1);

   double ask = SymbolInfoDouble(Symbol(), SYMBOL_ASK);
   double bid = SymbolInfoDouble(Symbol(), SYMBOL_BID);
   double tp_pts = InpTakeProfit * point;
   double sl_pts = InpStopLoss  * point;

   // ══ BREAKOUT SETUPS ══════════════════════════════════════════

   if(InpTradeBreakout)
   {
      // BUY breakout: bar closes above PDH with strong bull body
      if(cl1 > pdh && isBull && bodyRatio >= InpMinBodyRatio)
      {
         double sl = NormalizeDouble(ask - sl_pts, digits);
         double tp = NormalizeDouble(ask + tp_pts, digits);
         if(trade.Buy(InpLotSize, Symbol(), ask, sl, tp, "PDHL Break BUY"))
            Print("BUY BREAKOUT above PDH=", DoubleToString(pdh, digits),
                  " | Body=", DoubleToString(bodyRatio, 2));
         return;
      }

      // SELL breakout: bar closes below PDL with strong bear body
      if(cl1 < pdl && isBear && bodyRatio >= InpMinBodyRatio)
      {
         double sl = NormalizeDouble(bid + sl_pts, digits);
         double tp = NormalizeDouble(bid - tp_pts, digits);
         if(trade.Sell(InpLotSize, Symbol(), bid, sl, tp, "PDHL Break SELL"))
            Print("SELL BREAKOUT below PDL=", DoubleToString(pdl, digits),
                  " | Body=", DoubleToString(bodyRatio, 2));
         return;
      }
   }

   // ══ BOUNCE SETUPS ════════════════════════════════════════════

   if(InpTradeBounce)
   {
      // BUY bounce at PDL: price came near PDL, rejected up, bull candle closes above PDL
      bool nearPDL    = MathAbs(l1 - pdl) <= prox;
      bool rejectedUp = isBull && bodyRatio >= InpMinBodyRatio && cl1 > pdl;
      if(nearPDL && rejectedUp)
      {
         double sl = NormalizeDouble(ask - sl_pts, digits);
         double tp = NormalizeDouble(ask + tp_pts, digits);
         if(trade.Buy(InpLotSize, Symbol(), ask, sl, tp, "PDHL Bounce BUY"))
            Print("BUY BOUNCE at PDL=", DoubleToString(pdl, digits),
                  " | Low=", l1, " | Body=", DoubleToString(bodyRatio, 2));
         return;
      }

      // SELL bounce at PDH: price came near PDH, rejected down, bear candle closes below PDH
      bool nearPDH     = MathAbs(h1 - pdh) <= prox;
      bool rejectedDn  = isBear && bodyRatio >= InpMinBodyRatio && cl1 < pdh;
      if(nearPDH && rejectedDn)
      {
         double sl = NormalizeDouble(bid + sl_pts, digits);
         double tp = NormalizeDouble(bid - tp_pts, digits);
         if(trade.Sell(InpLotSize, Symbol(), bid, sl, tp, "PDHL Bounce SELL"))
            Print("SELL BOUNCE at PDH=", DoubleToString(pdh, digits),
                  " | High=", h1, " | Body=", DoubleToString(bodyRatio, 2));
         return;
      }
   }
}

//+------------------------------------------------------------------+
//| UPDATE PDH / PDL — scan back to find yesterday's candles        |
//+------------------------------------------------------------------+
void UpdateDailyLevels()
{
   MqlDateTime today_dt;
   TimeToStruct(TimeCurrent(), today_dt);

   // Build today's date at midnight
   datetime todayMidnight = StringToTime(
      StringFormat("%04d.%02d.%02d 00:00",
         today_dt.year, today_dt.mon, today_dt.day));

   // Already computed for today?
   if(lastLevelDate == todayMidnight)
      return;

   // Scan back through M10 bars to find yesterday's high/low
   double yHigh = 0, yLow = DBL_MAX;
   bool   found = false;

   for(int i = 1; i < 500; i++)
   {
      datetime barTime = iTime(Symbol(), Period(), i);
      if(barTime == 0) break;

      MqlDateTime bdt;
      TimeToStruct(barTime, bdt);
      datetime barMidnight = StringToTime(
         StringFormat("%04d.%02d.%02d 00:00", bdt.year, bdt.mon, bdt.day));

      // Yesterday = one day before today
      datetime yesterday = todayMidnight - 86400;

      if(barMidnight == yesterday)
      {
         double h = iHigh(Symbol(), Period(), i);
         double l = iLow (Symbol(), Period(), i);
         if(h > yHigh) yHigh = h;
         if(l < yLow)  yLow  = l;
         found = true;
      }
      else if(barMidnight < yesterday)
         break;   // gone too far back
   }

   if(found && yHigh > 0 && yLow < DBL_MAX)
   {
      pdh           = yHigh;
      pdl           = yLow;
      lastLevelDate = todayMidnight;
      Print("PDH/PDL Updated | PDH=", DoubleToString(pdh, (int)SymbolInfoInteger(Symbol(), SYMBOL_DIGITS)),
            " | PDL=", DoubleToString(pdl, (int)SymbolInfoInteger(Symbol(), SYMBOL_DIGITS)));
   }
}

//+------------------------------------------------------------------+
//| MANAGE TRADES                                                     |
//+------------------------------------------------------------------+
void ManageTrades()
{
   double point  = SymbolInfoDouble(Symbol(), SYMBOL_POINT);
   int    digits = (int)SymbolInfoInteger(Symbol(), SYMBOL_DIGITS);

   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong ticket = PositionGetTicket(i);
      if(!PositionSelectByTicket(ticket)) continue;
      if(PositionGetInteger(POSITION_MAGIC) != InpMagicNumber) continue;
      if(PositionGetString(POSITION_SYMBOL) != Symbol())       continue;

      long   pType  = PositionGetInteger(POSITION_TYPE);
      double openPx = PositionGetDouble(POSITION_PRICE_OPEN);
      double curSL  = PositionGetDouble(POSITION_SL);
      double curTP  = PositionGetDouble(POSITION_TP);
      double bid    = SymbolInfoDouble(Symbol(), SYMBOL_BID);
      double ask    = SymbolInfoDouble(Symbol(), SYMBOL_ASK);

      if(pType == POSITION_TYPE_BUY)
      {
         double pts = (bid - openPx) / point;
         if(InpUseBreakeven && pts >= InpBreakevenTrigger)
         {
            double newSL = NormalizeDouble(openPx + InpBreakevenOffset * point, digits);
            if(newSL > curSL) trade.PositionModify(ticket, newSL, curTP);
         }
         if(InpUseTrailing && pts >= InpTrailingStart)
         {
            double newSL = NormalizeDouble(bid - InpTrailingStep * point, digits);
            if(newSL > curSL) trade.PositionModify(ticket, newSL, curTP);
         }
      }
      else if(pType == POSITION_TYPE_SELL)
      {
         double pts = (openPx - ask) / point;
         if(InpUseBreakeven && pts >= InpBreakevenTrigger)
         {
            double newSL = NormalizeDouble(openPx - InpBreakevenOffset * point, digits);
            if(newSL < curSL || curSL == 0) trade.PositionModify(ticket, newSL, curTP);
         }
         if(InpUseTrailing && pts >= InpTrailingStart)
         {
            double newSL = NormalizeDouble(ask + InpTrailingStep * point, digits);
            if(newSL < curSL || curSL == 0) trade.PositionModify(ticket, newSL, curTP);
         }
      }
   }
}

//+------------------------------------------------------------------+
//| BLOCKED HOUR CHECK                                                |
//+------------------------------------------------------------------+
bool IsBlockedHour()
{
   MqlDateTime dt;
   TimeToStruct(TimeCurrent(), dt);
   int h = dt.hour;
   if(InpBlock08 && h == 8)  return true;
   if(InpBlock10 && h == 10) return true;
   if(InpBlock11 && h == 11) return true;
   return false;
}

//+------------------------------------------------------------------+
//| COUNT TRADES                                                      |
//+------------------------------------------------------------------+
int CountTrades()
{
   int count = 0;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong ticket = PositionGetTicket(i);
      if(!PositionSelectByTicket(ticket)) continue;
      if(PositionGetInteger(POSITION_MAGIC) == InpMagicNumber &&
         PositionGetString(POSITION_SYMBOL) == Symbol())
         count++;
   }
   return count;
}

//+------------------------------------------------------------------+
//| TRADE TRANSACTION — cooldown on close                            |
//+------------------------------------------------------------------+
void OnTradeTransaction(const MqlTradeTransaction &trans,
                        const MqlTradeRequest     &request,
                        const MqlTradeResult      &result)
{
   if(trans.type == TRADE_TRANSACTION_DEAL_ADD)
      if(HistoryDealSelect(trans.deal))
      {
         long entry = HistoryDealGetInteger(trans.deal, DEAL_ENTRY);
         if(entry == DEAL_ENTRY_OUT || entry == DEAL_ENTRY_INOUT)
            cooldownCount = InpCooldownBars;
      }
}
//+------------------------------------------------------------------+
