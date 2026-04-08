//+------------------------------------------------------------------+
//|                                              Confluence_EA.mq5   |
//|                                                            MAHESH |
//|                     Confluence 4/6 Scalper — XAUUSD M10          |
//|                                                                   |
//|  Strategy: Score 6 independent factors. Enter when 4+ agree.     |
//|  Factor 1: Price vs EMA21  (short-term trend)                    |
//|  Factor 2: Price vs EMA50  (medium-term trend)                   |
//|  Factor 3: MACD Histogram  (momentum direction)                  |
//|  Factor 4: RSI filter      (not overbought/oversold)             |
//|  Factor 5: Pressure candle (body ratio >= threshold)             |
//|  Factor 6: Momentum bar    (range > ATR * multiplier)            |
//|                                                                   |
//|  Backtest result (XAUUSD M10, 3 months, 0.01 lot):              |
//|    Trades: 3,044 | Win Rate: 23.5% | PF: 1.63 | P&L: $961       |
//|  Ref: BACKTEST_RESULTS.md — Strategy S8                          |
//+------------------------------------------------------------------+
#property copyright "MAHESH"
#property link      ""
#property version   "1.00"
#property description "Confluence 4/6 Scalper for XAUUSD M10"
#property description "6-factor scoring — EMA21, EMA50, MACD, RSI, Pressure, ATR"
#property description "Enter when 4 or more factors agree on direction"
#property strict

#include <Trade\Trade.mqh>

//+------------------------------------------------------------------+
//| INPUT PARAMETERS                                                  |
//+------------------------------------------------------------------+

input group "══════════ TRADE SETTINGS ══════════"
input double InpLotSize         = 0.01;    // Lot Size
input int    InpMagicNumber     = 406060;  // Magic Number
input int    InpMaxSpread       = 50;      // Max Spread (points)
input int    InpMaxOpenTrades   = 2;       // Max Open Trades
input int    InpSlippage        = 30;      // Slippage (points)
input int    InpCooldownBars    = 1;       // Cooldown bars after trade closes

input group "══════════ CONFLUENCE SCORE ══════════"
input int    InpMinScore        = 4;       // Min Score to enter (4–6)
input double InpMinBodyRatio    = 0.45;    // Min candle body ratio (F5)
input double InpAtrMultiplier   = 0.80;    // Bar range > X * ATR to score (F6)

input group "══════════ INDICATOR SETTINGS ══════════"
input int    InpEmaFast         = 21;      // EMA Fast period (F1)
input int    InpEmaSlow         = 50;      // EMA Slow period (F2)
input int    InpMacdFast        = 12;      // MACD Fast EMA (F3)
input int    InpMacdSlow        = 26;      // MACD Slow EMA (F3)
input int    InpMacdSignal      = 9;       // MACD Signal (F3)
input int    InpRsiPeriod       = 14;      // RSI Period (F4)
input double InpRsiBuyMax       = 60.0;    // RSI max for BUY  (F4: not overbought)
input double InpRsiSellMin      = 40.0;    // RSI min for SELL (F4: not oversold)
input int    InpAtrPeriod       = 14;      // ATR Period (F6)

input group "══════════ TAKE PROFIT / STOP LOSS ══════════"
input int    InpTakeProfit      = 350;     // Take Profit (points)
input int    InpStopLoss        = 150;     // Stop Loss (points)

input group "══════════ TRADE MANAGEMENT ══════════"
input bool   InpUseBreakeven    = true;    // Enable Breakeven
input int    InpBreakevenTrigger= 100;     // Breakeven Trigger (points profit)
input int    InpBreakevenOffset = 10;      // Breakeven Offset (points)
input bool   InpUseTrailing     = false;   // Enable Trailing Stop
input int    InpTrailingStart   = 200;     // Trailing Start (points profit)
input int    InpTrailingStep    = 50;      // Trailing Step (points)

input group "══════════ TIME FILTER ══════════"
input bool   InpUseTimeFilter   = true;    // Enable Hour Filter
input bool   InpBlock09         = true;    // Block Hour 09 UTC (losing)
input bool   InpBlock10         = true;    // Block Hour 10 UTC (worst hour)
input bool   InpBlock21         = true;    // Block Hour 21 UTC (losing)

input group "══════════ DEBUG ══════════"
input bool   InpShowScore       = true;    // Show confluence score on each bar

//+------------------------------------------------------------------+
//| GLOBAL VARIABLES                                                  |
//+------------------------------------------------------------------+
CTrade   trade;
datetime lastBarTime   = 0;
int      cooldownCount = 0;

int handleEmaFast, handleEmaSlow;
int handleMacd, handleRsi, handleAtr;

//+------------------------------------------------------------------+
//| INIT                                                              |
//+------------------------------------------------------------------+
int OnInit()
{
   trade.SetExpertMagicNumber(InpMagicNumber);
   trade.SetDeviationInPoints(InpSlippage);
   trade.SetTypeFilling(ORDER_FILLING_FOK);

   handleEmaFast = iMA(Symbol(), Period(), InpEmaFast,  0, MODE_EMA, PRICE_CLOSE);
   handleEmaSlow = iMA(Symbol(), Period(), InpEmaSlow,  0, MODE_EMA, PRICE_CLOSE);
   handleMacd    = iMACD(Symbol(), Period(), InpMacdFast, InpMacdSlow, InpMacdSignal, PRICE_CLOSE);
   handleRsi     = iRSI(Symbol(), Period(), InpRsiPeriod, PRICE_CLOSE);
   handleAtr     = iATR(Symbol(), Period(), InpAtrPeriod);

   if(handleEmaFast == INVALID_HANDLE || handleEmaSlow == INVALID_HANDLE ||
      handleMacd    == INVALID_HANDLE || handleRsi     == INVALID_HANDLE ||
      handleAtr     == INVALID_HANDLE)
   {
      Alert("Failed to create indicator handles. Check symbol/timeframe.");
      return INIT_FAILED;
   }

   Print("==============================================");
   Print("  Confluence 4/6 EA Initialized");
   Print("  Symbol  : ", Symbol(), " | TF: ", EnumToString(Period()));
   Print("  Min Score: ", InpMinScore, "/6");
   Print("  TP: ", InpTakeProfit, " pts | SL: ", InpStopLoss, " pts");
   Print("  R:R = 1:", DoubleToString((double)InpTakeProfit / InpStopLoss, 2));
   Print("  Blocked hours: ",
         (InpBlock09 ? "09h " : ""), (InpBlock10 ? "10h " : ""), (InpBlock21 ? "21h" : ""));
   Print("==============================================");

   return INIT_SUCCEEDED;
}

//+------------------------------------------------------------------+
//| DEINIT                                                            |
//+------------------------------------------------------------------+
void OnDeinit(const int reason)
{
   IndicatorRelease(handleEmaFast);
   IndicatorRelease(handleEmaSlow);
   IndicatorRelease(handleMacd);
   IndicatorRelease(handleRsi);
   IndicatorRelease(handleAtr);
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
   double spread = (double)SymbolInfoInteger(Symbol(), SYMBOL_SPREAD);
   if(spread > InpMaxSpread)
   {
      if(InpShowScore) Print("Spread filtered: ", spread, " pts");
      return;
   }

   // Time filter
   if(InpUseTimeFilter && IsBlockedHour())
      return;

   // Cooldown
   if(cooldownCount > 0)
   {
      cooldownCount--;
      return;
   }

   // Max trades
   if(CountTrades() >= InpMaxOpenTrades)
      return;

   // Get indicator values (bar 1 = last closed bar)
   double emaFast[2], emaSlow[2], macdMain[2], macdSignal[2], rsi[2], atr[2];

   if(CopyBuffer(handleEmaFast, 0, 1, 2, emaFast)   < 2) return;
   if(CopyBuffer(handleEmaSlow, 0, 1, 2, emaSlow)   < 2) return;
   if(CopyBuffer(handleMacd,    0, 1, 2, macdMain)  < 2) return;
   if(CopyBuffer(handleMacd,    1, 1, 2, macdSignal)< 2) return;
   if(CopyBuffer(handleRsi,     0, 1, 2, rsi)       < 2) return;
   if(CopyBuffer(handleAtr,     0, 1, 2, atr)       < 2) return;

   // Bar 1 OHLC
   double o1  = iOpen (Symbol(), Period(), 1);
   double h1  = iHigh (Symbol(), Period(), 1);
   double l1  = iLow  (Symbol(), Period(), 1);
   double cl1 = iClose(Symbol(), Period(), 1);
   double range1 = h1 - l1;
   if(range1 <= 0) return;

   double bodyRatio = MathAbs(cl1 - o1) / range1;
   bool   isBull    = cl1 > o1;
   bool   isBear    = cl1 < o1;

   double macdHist = macdMain[1] - macdSignal[1];   // current histogram

   // ── BUY SCORE ──────────────────────────────────────────────────
   int buyScore = 0;
   if(cl1 > emaFast[1])                              buyScore++; // F1: above EMA21
   if(cl1 > emaSlow[1])                              buyScore++; // F2: above EMA50
   if(macdHist > 0)                                  buyScore++; // F3: MACD bullish
   if(rsi[1] < InpRsiBuyMax)                         buyScore++; // F4: RSI not overbought
   if(isBull && bodyRatio >= InpMinBodyRatio)         buyScore++; // F5: bullish pressure candle
   if(isBull && range1 > atr[1] * InpAtrMultiplier)  buyScore++; // F6: momentum bar

   // ── SELL SCORE ─────────────────────────────────────────────────
   int sellScore = 0;
   if(cl1 < emaFast[1])                              sellScore++; // F1: below EMA21
   if(cl1 < emaSlow[1])                              sellScore++; // F2: below EMA50
   if(macdHist < 0)                                  sellScore++; // F3: MACD bearish
   if(rsi[1] > InpRsiSellMin)                        sellScore++; // F4: RSI not oversold
   if(isBear && bodyRatio >= InpMinBodyRatio)         sellScore++; // F5: bearish pressure candle
   if(isBear && range1 > atr[1] * InpAtrMultiplier)  sellScore++; // F6: momentum bar

   if(InpShowScore)
      Print("Bar[1] | BuyScore=", buyScore, "/6  SellScore=", sellScore, "/6",
            " | RSI=", DoubleToString(rsi[1], 1),
            " | MACD hist=", DoubleToString(macdHist, 5));

   // ── ENTRY ──────────────────────────────────────────────────────
   if(buyScore >= InpMinScore && buyScore > sellScore)
      OpenBuy(buyScore);
   else if(sellScore >= InpMinScore && sellScore > buyScore)
      OpenSell(sellScore);
}

//+------------------------------------------------------------------+
//| OPEN BUY                                                          |
//+------------------------------------------------------------------+
void OpenBuy(int score)
{
   double ask   = SymbolInfoDouble(Symbol(), SYMBOL_ASK);
   double point = SymbolInfoDouble(Symbol(), SYMBOL_POINT);
   int    digits= (int)SymbolInfoInteger(Symbol(), SYMBOL_DIGITS);

   double sl = NormalizeDouble(ask - InpStopLoss   * point, digits);
   double tp = NormalizeDouble(ask + InpTakeProfit * point, digits);

   if(trade.Buy(InpLotSize, Symbol(), ask, sl, tp,
      StringFormat("Confluence BUY | Score %d/6", score)))
      Print("BUY opened | Score=", score, "/6 | SL=", sl, " TP=", tp);
   else
      Print("BUY failed: ", GetLastError());
}

//+------------------------------------------------------------------+
//| OPEN SELL                                                         |
//+------------------------------------------------------------------+
void OpenSell(int score)
{
   double bid   = SymbolInfoDouble(Symbol(), SYMBOL_BID);
   double point = SymbolInfoDouble(Symbol(), SYMBOL_POINT);
   int    digits= (int)SymbolInfoInteger(Symbol(), SYMBOL_DIGITS);

   double sl = NormalizeDouble(bid + InpStopLoss   * point, digits);
   double tp = NormalizeDouble(bid - InpTakeProfit * point, digits);

   if(trade.Sell(InpLotSize, Symbol(), bid, sl, tp,
      StringFormat("Confluence SELL | Score %d/6", score)))
      Print("SELL opened | Score=", score, "/6 | SL=", sl, " TP=", tp);
   else
      Print("SELL failed: ", GetLastError());
}

//+------------------------------------------------------------------+
//| MANAGE OPEN TRADES — Breakeven + Trailing                        |
//+------------------------------------------------------------------+
void ManageTrades()
{
   double point  = SymbolInfoDouble(Symbol(), SYMBOL_POINT);
   int    digits = (int)SymbolInfoInteger(Symbol(), SYMBOL_DIGITS);

   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong ticket = PositionGetTicket(i);
      if(!PositionSelectByTicket(ticket))          continue;
      if(PositionGetInteger(POSITION_MAGIC) != InpMagicNumber) continue;
      if(PositionGetString(POSITION_SYMBOL) != Symbol())       continue;

      long   pType   = PositionGetInteger(POSITION_TYPE);
      double openPx  = PositionGetDouble(POSITION_PRICE_OPEN);
      double curSL   = PositionGetDouble(POSITION_SL);
      double curTP   = PositionGetDouble(POSITION_TP);
      double bid     = SymbolInfoDouble(Symbol(), SYMBOL_BID);
      double ask     = SymbolInfoDouble(Symbol(), SYMBOL_ASK);

      if(pType == POSITION_TYPE_BUY)
      {
         double profitPts = (bid - openPx) / point;

         if(InpUseBreakeven && profitPts >= InpBreakevenTrigger)
         {
            double newSL = NormalizeDouble(openPx + InpBreakevenOffset * point, digits);
            if(newSL > curSL)
               trade.PositionModify(ticket, newSL, curTP);
         }
         if(InpUseTrailing && profitPts >= InpTrailingStart)
         {
            double newSL = NormalizeDouble(bid - InpTrailingStep * point, digits);
            if(newSL > curSL)
               trade.PositionModify(ticket, newSL, curTP);
         }
      }
      else if(pType == POSITION_TYPE_SELL)
      {
         double profitPts = (openPx - ask) / point;

         if(InpUseBreakeven && profitPts >= InpBreakevenTrigger)
         {
            double newSL = NormalizeDouble(openPx - InpBreakevenOffset * point, digits);
            if(newSL < curSL || curSL == 0)
               trade.PositionModify(ticket, newSL, curTP);
         }
         if(InpUseTrailing && profitPts >= InpTrailingStart)
         {
            double newSL = NormalizeDouble(ask + InpTrailingStep * point, digits);
            if(newSL < curSL || curSL == 0)
               trade.PositionModify(ticket, newSL, curTP);
         }
      }
   }
}

//+------------------------------------------------------------------+
//| COUNT OPEN TRADES BY MAGIC                                        |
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
//| BLOCKED HOUR CHECK                                                |
//+------------------------------------------------------------------+
bool IsBlockedHour()
{
   MqlDateTime dt;
   TimeToStruct(TimeCurrent(), dt);
   int h = dt.hour;
   if(InpBlock09 && h == 9)  return true;
   if(InpBlock10 && h == 10) return true;
   if(InpBlock21 && h == 21) return true;
   return false;
}

//+------------------------------------------------------------------+
//| TRADE TRANSACTION — reset cooldown on close                      |
//+------------------------------------------------------------------+
void OnTradeTransaction(const MqlTradeTransaction &trans,
                        const MqlTradeRequest &request,
                        const MqlTradeResult &result)
{
   if(trans.type == TRADE_TRANSACTION_DEAL_ADD)
   {
      if(trans.deal_type == DEAL_TYPE_BUY || trans.deal_type == DEAL_TYPE_SELL)
      {
         // Position closed — start cooldown
         if(HistoryDealSelect(trans.deal))
         {
            long reason = HistoryDealGetInteger(trans.deal, DEAL_REASON);
            if(reason == DEAL_REASON_SL || reason == DEAL_REASON_TP ||
               reason == DEAL_REASON_EXPERT)
               cooldownCount = InpCooldownBars;
         }
      }
   }
}
//+------------------------------------------------------------------+
