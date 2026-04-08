//+------------------------------------------------------------------+
//|                                            H1Trend_M10_EA.mq5   |
//|                                                            MAHESH |
//|              H1 Trend Filter + M10 Entry — XAUUSD                |
//|                                                                   |
//|  Concept: H1 EMA21 defines the real trend above M10 noise.       |
//|  Only take M10 entries that align with H1 trend direction.       |
//|                                                                   |
//|  M10 Entry (3-factor mini confluence):                           |
//|    1. Price above/below M10 EMA21 (same as H1 direction)        |
//|    2. Pressure candle — body ratio >= threshold                  |
//|    3. Momentum bar   — range > ATR * multiplier                  |
//|                                                                   |
//|  Backtest result (XAUUSD M10, 3 months, 0.01 lot):              |
//|    Trades: 1,081 | WR: 22.9% | PF: 1.79 | P&L: $438.50         |
//|  Ref: BACKTEST_RESULTS.md — Strategy S16                         |
//+------------------------------------------------------------------+
#property copyright "MAHESH"
#property link      ""
#property version   "1.00"
#property description "H1 Trend Filter + M10 Entry for XAUUSD"
#property description "H1 EMA21 sets direction. M10: EMA + body + ATR confirm entry."
#property description "Blocks choppy hours: 10h, 11h, 12h, 19h, 22h UTC"
#property strict

#include <Trade\Trade.mqh>

//+------------------------------------------------------------------+
//| INPUTS                                                            |
//+------------------------------------------------------------------+

input group "══════════ TRADE SETTINGS ══════════"
input double InpLotSize          = 0.01;   // Lot Size
input int    InpMagicNumber      = 501601; // Magic Number
input int    InpMaxSpread        = 50;     // Max Spread (points)
input int    InpMaxOpenTrades    = 2;      // Max Open Trades
input int    InpSlippage         = 30;     // Slippage (points)
input int    InpCooldownBars     = 3;      // Cooldown bars after trade closes

input group "══════════ H1 TREND FILTER ══════════"
input int    InpH1EmaPeriod      = 21;     // H1 EMA Period (trend anchor)

input group "══════════ M10 ENTRY CONDITIONS ══════════"
input int    InpM10EmaPeriod     = 21;     // M10 EMA Period
input double InpMinBodyRatio     = 0.45;   // Min body/range ratio (F2)
input int    InpAtrPeriod        = 14;     // ATR Period (F3)
input double InpAtrMultiplier    = 0.70;   // Min range vs ATR to qualify (F3)

input group "══════════ TP / SL ══════════"
input int    InpTakeProfit       = 400;    // Take Profit (points)
input int    InpStopLoss         = 150;    // Stop Loss (points)

input group "══════════ TRADE MANAGEMENT ══════════"
input bool   InpUseBreakeven     = true;   // Enable Breakeven
input int    InpBreakevenTrigger = 100;    // Breakeven trigger (points)
input int    InpBreakevenOffset  = 10;     // Breakeven offset (points)
input bool   InpUseTrailing      = false;  // Enable Trailing Stop
input int    InpTrailingStart    = 250;    // Trailing start (points profit)
input int    InpTrailingStep     = 60;     // Trailing step (points)

input group "══════════ HOUR FILTER ══════════"
input bool   InpUseHourFilter    = true;   // Enable hour filter
input bool   InpBlock10          = true;   // Block 10h UTC (mid-London chop)
input bool   InpBlock11          = true;   // Block 11h UTC (losing)
input bool   InpBlock12          = false;  // Block 12h UTC (optional)
input bool   InpBlock19          = true;   // Block 19h UTC (losing)
input bool   InpBlock22          = true;   // Block 22h UTC (losing)

input group "══════════ DEBUG ══════════"
input bool   InpShowLogs         = true;   // Show entry logic in journal

//+------------------------------------------------------------------+
//| GLOBALS                                                           |
//+------------------------------------------------------------------+
CTrade   trade;
datetime lastBarTime   = 0;
int      cooldownCount = 0;

int handleH1Ema;    // H1 EMA handle
int handleM10Ema;   // M10 EMA handle
int handleAtr;      // M10 ATR handle

//+------------------------------------------------------------------+
//| INIT                                                              |
//+------------------------------------------------------------------+
int OnInit()
{
   trade.SetExpertMagicNumber(InpMagicNumber);
   trade.SetDeviationInPoints(InpSlippage);
   trade.SetTypeFilling(ORDER_FILLING_FOK);

   // H1 EMA — on H1 timeframe
   handleH1Ema  = iMA(Symbol(), PERIOD_H1,      InpH1EmaPeriod,  0, MODE_EMA, PRICE_CLOSE);
   // M10 EMA + ATR — on current (M10) timeframe
   handleM10Ema = iMA(Symbol(), PERIOD_CURRENT, InpM10EmaPeriod, 0, MODE_EMA, PRICE_CLOSE);
   handleAtr    = iATR(Symbol(), PERIOD_CURRENT, InpAtrPeriod);

   if(handleH1Ema  == INVALID_HANDLE ||
      handleM10Ema == INVALID_HANDLE ||
      handleAtr    == INVALID_HANDLE)
   {
      Alert("Failed to create indicator handles.");
      return INIT_FAILED;
   }

   Print("══════════════════════════════════════════");
   Print("  H1 Trend + M10 Entry EA");
   Print("  Symbol  : ", Symbol(), " | TF: M10");
   Print("  H1 EMA  : ", InpH1EmaPeriod, " period");
   Print("  M10 EMA : ", InpM10EmaPeriod, " period");
   Print("  TP: ", InpTakeProfit, " pts | SL: ", InpStopLoss, " pts");
   Print("  R:R = 1:", DoubleToString((double)InpTakeProfit/InpStopLoss, 2));
   Print("══════════════════════════════════════════");

   return INIT_SUCCEEDED;
}

//+------------------------------------------------------------------+
//| DEINIT                                                            |
//+------------------------------------------------------------------+
void OnDeinit(const int reason)
{
   IndicatorRelease(handleH1Ema);
   IndicatorRelease(handleM10Ema);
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
   if((double)SymbolInfoInteger(Symbol(), SYMBOL_SPREAD) > InpMaxSpread)
      return;

   // Hour filter
   if(InpUseHourFilter && IsBlockedHour())
      return;

   // Cooldown
   if(cooldownCount > 0) { cooldownCount--; return; }

   // Max trades
   if(CountTrades() >= InpMaxOpenTrades) return;

   // ── READ INDICATORS ───────────────────────────────────────────
   double h1Ema[1], m10Ema[1], atr[1];

   // H1 EMA: bar 1 on H1 = last closed H1 bar
   if(CopyBuffer(handleH1Ema,  0, 1, 1, h1Ema)  < 1) return;
   // M10 EMA: bar 1 = last closed M10 bar
   if(CopyBuffer(handleM10Ema, 0, 1, 1, m10Ema) < 1) return;
   if(CopyBuffer(handleAtr,    0, 1, 1, atr)    < 1) return;

   // ── BAR 1 OHLC ────────────────────────────────────────────────
   double o1  = iOpen (Symbol(), Period(), 1);
   double h1b = iHigh (Symbol(), Period(), 1);
   double l1  = iLow  (Symbol(), Period(), 1);
   double cl1 = iClose(Symbol(), Period(), 1);
   double rng = h1b - l1;
   if(rng <= 0 || atr[0] <= 0) return;

   double bodyRatio = MathAbs(cl1 - o1) / rng;
   bool   isBull    = cl1 > o1;
   bool   isBear    = cl1 < o1;

   // ── H1 TREND DIRECTION ────────────────────────────────────────
   bool h1Uptrend   = cl1 > h1Ema[0];   // price above H1 EMA = bullish trend
   bool h1Downtrend = cl1 < h1Ema[0];

   // ── M10 FILTERS ───────────────────────────────────────────────
   bool m10Bull = cl1 > m10Ema[0];      // F1: M10 EMA direction
   bool m10Bear = cl1 < m10Ema[0];
   bool goodBody = bodyRatio >= InpMinBodyRatio;         // F2: pressure candle
   bool momentum = rng > atr[0] * InpAtrMultiplier;     // F3: strong bar

   if(InpShowLogs)
      Print("H1 EMA=", DoubleToString(h1Ema[0],2),
            " | Trend=", h1Uptrend ? "UP" : (h1Downtrend ? "DOWN" : "FLAT"),
            " | Body=", DoubleToString(bodyRatio,2),
            " | Rng/ATR=", DoubleToString(rng/atr[0],2));

   double point  = SymbolInfoDouble(Symbol(), SYMBOL_POINT);
   int    digits = (int)SymbolInfoInteger(Symbol(), SYMBOL_DIGITS);

   // ── BUY: H1 uptrend + all 3 M10 factors ──────────────────────
   if(h1Uptrend && m10Bull && isBull && goodBody && momentum)
   {
      double ask = SymbolInfoDouble(Symbol(), SYMBOL_ASK);
      double sl  = NormalizeDouble(ask - InpStopLoss   * point, digits);
      double tp  = NormalizeDouble(ask + InpTakeProfit * point, digits);
      if(trade.Buy(InpLotSize, Symbol(), ask, sl, tp, "H1Trend BUY"))
         Print("BUY | H1=UP | Body=", DoubleToString(bodyRatio,2),
               " | Rng/ATR=", DoubleToString(rng/atr[0],2));
   }

   // ── SELL: H1 downtrend + all 3 M10 factors ───────────────────
   else if(h1Downtrend && m10Bear && isBear && goodBody && momentum)
   {
      double bid = SymbolInfoDouble(Symbol(), SYMBOL_BID);
      double sl  = NormalizeDouble(bid + InpStopLoss   * point, digits);
      double tp  = NormalizeDouble(bid - InpTakeProfit * point, digits);
      if(trade.Sell(InpLotSize, Symbol(), bid, sl, tp, "H1Trend SELL"))
         Print("SELL | H1=DOWN | Body=", DoubleToString(bodyRatio,2),
               " | Rng/ATR=", DoubleToString(rng/atr[0],2));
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
      if(PositionGetString(POSITION_SYMBOL) != Symbol()) continue;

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
   if(InpBlock10 && h == 10) return true;
   if(InpBlock11 && h == 11) return true;
   if(InpBlock12 && h == 12) return true;
   if(InpBlock19 && h == 19) return true;
   if(InpBlock22 && h == 22) return true;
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
