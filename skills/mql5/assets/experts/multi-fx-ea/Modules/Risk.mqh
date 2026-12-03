//+------------------------------------------------------------------+
//| Risk.mqh — per-volume-step risk and stop sizing.                  |
//|                                                                   |
//| Model:                                                            |
//|   InpRiskPerStep is the loss budget for ONE SYMBOL_VOLUME_STEP,   |
//|   expressed in account currency.                                   |
//|   InpSteps is the position size measured in volume steps.          |
//|                                                                   |
//|     lots    = InpSteps * SYMBOL_VOLUME_STEP                        |
//|     SL pts  = InpRiskPerStep / (pointValuePerLot * volumeStep)     |
//|     total risk = InpSteps * InpRiskPerStep                         |
//|                                                                   |
//|   Example: USD account, EURUSD step 0.01, 10 USD per step, 1 step: |
//|     pointValuePerLot = 0.00001 * 100000 = 1.00 USD                 |
//|     lots    = 1 * 0.01 = 0.01                                      |
//|     SL pts  = 10 / (1.00 * 0.01) = 1000 points = 100 pips         |
//|     total risk = 10.00 USD                                         |
//|                                                                   |
//| The SL distance depends only on the per-step risk and the symbol's |
//| volume step, not on how many steps are traded. Total risk scales   |
//| linearly with InpSteps. The ATR is not used for the stop; it is    |
//| only used by the optional trailing stop and the panel.             |
//+------------------------------------------------------------------+
#ifndef __FXEA_RISK_MQH__
#define __FXEA_RISK_MQH__

#include "Common.mqh"
#include "Quote.mqh"

//+------------------------------------------------------------------+
//| Result of a bracket calculation.                                  |
//|   valid     : numbers were computed (panel may display them)      |
//|   tradeable : all live-account checks passed                      |
//+------------------------------------------------------------------+
struct SBracket
  {
   bool     valid;
   bool     tradeable;
   double   lots;
   double   sl;
   double   tp;
   double   slPoints;
   double   riskMoney;
   double   spreadCost;
   double   margin;
   double   expectedLoss;
   string   error;
  };

//+------------------------------------------------------------------+
//| CRiskManager.                                                     |
//+------------------------------------------------------------------+
class CRiskManager
  {
private:
   CQuoteBook *m_quotes;
   double      m_riskPerStep;
   int         m_steps;
   double      m_maxSpreadPct;
   double      m_maxMarginPct;
   double      m_rewardRisk;

   double      PerLotPointValue(const string symbol) const;

protected:
public:
               CRiskManager();
   void        Init(CQuoteBook *quotes, const double riskPerStep,
                    const int steps, const double maxSpreadPctRisk,
                    const double maxMarginPctFree, const double rewardRisk);
   double      RiskPerStep() const { return(m_riskPerStep); }
   int         Steps() const { return(m_steps); }
   double      TotalRisk() const { return(m_riskPerStep * m_steps); }
   double      PointValueForLots(const string symbol,
                                 const double lots) const;
   double      MoneyForPoints(const string symbol, const double points,
                              const double lots) const;
   double      PointsForMoney(const string symbol, const double money,
                              const double lots) const;
   double      StopPointsPerStep(const string symbol) const;
   bool        Build(const string symbol, const ENUM_FX_SIGNAL dir,
                     SBracket &bracket, const bool checkAccount);
   bool        Preview(const string symbol, SBracket &bracket);
  };

//+------------------------------------------------------------------+
//| Constructor.                                                      |
//+------------------------------------------------------------------+
CRiskManager::CRiskManager()
  {
   m_quotes       = NULL;
   m_riskPerStep  = 10.0;
   m_steps        = 1;
   m_maxSpreadPct = 10.0;
   m_maxMarginPct = 30.0;
   m_rewardRisk   = 0.0;
  }

//+------------------------------------------------------------------+
//| Configure.                                                        |
//+------------------------------------------------------------------+
void CRiskManager::Init(CQuoteBook *quotes, const double riskPerStep,
                        const int steps, const double maxSpreadPctRisk,
                        const double maxMarginPctFree, const double rewardRisk)
  {
   m_quotes       = quotes;
   m_riskPerStep  = MathMax(0.0, riskPerStep);
   m_steps        = MathMax(1, steps);
   m_maxSpreadPct = MathMax(0.0, maxSpreadPctRisk);
   m_maxMarginPct = MathMax(1.0, maxMarginPctFree);
   m_rewardRisk   = MathMax(0.0, rewardRisk);
  }

//+------------------------------------------------------------------+
//| Account-currency value of one point for one lot.                  |
//|                                                                   |
//| Forex/CFD: point * contract is expressed in the profit currency;  |
//| it is converted with the SAME snapshot used by the panel.         |
//| Futures-style symbols (not the EA's target) fall back to the      |
//| broker's tick value, which is already in deposit currency.        |
//+------------------------------------------------------------------+
double CRiskManager::PerLotPointValue(const string symbol) const
  {
   if(m_quotes == NULL)
      return(0.0);

   SFxQuote q;
   if(!m_quotes.GetBySymbol(symbol, q))
      return(0.0);

   ENUM_SYMBOL_CALC_MODE mode =
      (ENUM_SYMBOL_CALC_MODE)SymbolInfoInteger(symbol, SYMBOL_TRADE_CALC_MODE);

   if(mode == SYMBOL_CALC_MODE_FUTURES ||
      mode == SYMBOL_CALC_MODE_EXCH_FUTURES ||
      mode == SYMBOL_CALC_MODE_EXCH_FUTURES_FORTS)
     {
      if(q.tickSize <= 0.0)
         return(0.0);
      return(q.tickValue * q.point / q.tickSize);
     }

   if(q.contract <= 0.0)
      return(0.0);

   double valueProfit = q.point * q.contract;
   double valueAcc    = 0.0;
   if(!m_quotes.Convert(valueProfit, q.profitCcy, m_quotes.AccountCurrency(),
                        true, valueAcc))
      return(0.0);
   return(valueAcc);
  }

//+------------------------------------------------------------------+
//| Account-currency value of one point at a given lot size.          |
//+------------------------------------------------------------------+
double CRiskManager::PointValueForLots(const string symbol,
                                       const double lots) const
  {
   if(lots <= 0.0)
      return(0.0);
   return(PerLotPointValue(symbol) * lots);
  }

//+------------------------------------------------------------------+
//| Money value of a points distance at a given lot size.             |
//+------------------------------------------------------------------+
double CRiskManager::MoneyForPoints(const string symbol, const double points,
                                    const double lots) const
  {
   return(points * PointValueForLots(symbol, lots));
  }

//+------------------------------------------------------------------+
//| Points that a money amount buys at a given lot size.              |
//+------------------------------------------------------------------+
double CRiskManager::PointsForMoney(const string symbol, const double money,
                                    const double lots) const
  {
   double pv = PointValueForLots(symbol, lots);
   if(pv <= 0.0 || money <= 0.0)
      return(0.0);
   return(money / pv);
  }

//+------------------------------------------------------------------+
//| Stop distance implied by the per-step risk at the volume step.    |
//| The distance is independent of InpSteps.                          |
//+------------------------------------------------------------------+
double CRiskManager::StopPointsPerStep(const string symbol) const
  {
   if(m_quotes == NULL)
      return(0.0);

   SFxQuote q;
   if(!m_quotes.GetBySymbol(symbol, q))
      return(0.0);

   double step = (q.volumeStep > 0.0 ? q.volumeStep : q.volumeMin);
   double pv   = PerLotPointValue(symbol);
   if(step <= 0.0 || pv <= 0.0)
      return(0.0);

   return(m_riskPerStep / (pv * step));
  }

//+------------------------------------------------------------------+
//| Build a full bracket (SL, TP, lots).                              |
//|                                                                   |
//| checkAccount = false is the panel preview path: numbers are       |
//| computed but no margin/OrderCalcProfit calls are made.            |
//+------------------------------------------------------------------+
bool CRiskManager::Build(const string symbol, const ENUM_FX_SIGNAL dir,
                         SBracket &bracket, const bool checkAccount)
  {
   bracket.valid        = false;
   bracket.tradeable    = false;
   bracket.lots         = 0.0;
   bracket.sl           = 0.0;
   bracket.tp           = 0.0;
   bracket.slPoints     = 0.0;
   bracket.riskMoney    = 0.0;
   bracket.spreadCost   = 0.0;
   bracket.margin       = 0.0;
   bracket.expectedLoss = 0.0;
   bracket.error        = "";

   if(m_quotes == NULL)
     {
      bracket.error = "quote book missing";
      return(false);
     }
   if(dir == FX_SIGNAL_NONE)
     {
      bracket.error = "no direction";
      return(false);
     }

   SFxQuote q;
   if(!m_quotes.GetBySymbol(symbol, q))
     {
      bracket.error = "no quote";
      return(false);
     }

   double pvPerLot = PerLotPointValue(symbol);
   if(pvPerLot <= 0.0)
     {
      bracket.error = "cannot value a point (missing conversion pair?)";
      return(false);
     }

   //--- 1. position size = N volume steps -----------------------------
   double step = (q.volumeStep > 0.0 ? q.volumeStep : q.volumeMin);
   if(step <= 0.0)
     {
      bracket.error = "volume step is zero";
      return(false);
     }

   double lots = m_steps * step;
   if(lots < q.volumeMin)
     {
      bracket.error = StringFormat("%d step(s) of %.3f is below min lot %.3f",
                                   m_steps, step, q.volumeMin);
      return(false);
     }
   if(q.volumeMax > 0.0 && lots > q.volumeMax)
     {
      bracket.error = StringFormat("%d step(s) of %.3f exceeds max lot %.3f",
                                   m_steps, step, q.volumeMax);
      return(false);
     }
   lots = NormalizeDouble(lots, 8);

   //--- 2. per-step risk -> stop distance -----------------------------
   double point  = q.point;
   double stops  = MathMax(1.0, (double)q.stopsLevel);
   double totalRisk = m_riskPerStep * m_steps;

   //--- independent of N: total risk / lots = per-step risk / step
   double slPoints = m_riskPerStep / (pvPerLot * step);
   if(slPoints <= 0.0)
     {
      bracket.error = "risk per step is too small for a stop";
      return(false);
     }
   if(slPoints < stops + 1.0)
      slPoints = stops + 1.0;   // broker minimum stop distance

   double slDistance = slPoints * point;
   double entry = (dir == FX_SIGNAL_BUY) ? q.ask : q.bid;
   double sl = (dir == FX_SIGNAL_BUY) ? entry - slDistance
                                      : entry + slDistance;
   double tp = 0.0;
   if(m_rewardRisk > 0.0)
     {
      tp = (dir == FX_SIGNAL_BUY) ? entry + m_rewardRisk * slDistance
                                  : entry - m_rewardRisk * slDistance;
     }

   sl = NormalizeDouble(sl, q.digits);
   if(tp > 0.0)
      tp = NormalizeDouble(tp, q.digits);

   bracket.valid     = true;
   bracket.lots      = lots;
   bracket.sl        = sl;
   bracket.tp        = tp;
   bracket.slPoints  = slPoints;
   bracket.riskMoney = MoneyForPoints(symbol, slPoints, lots);

   bool spreadOk = false;
   bracket.spreadCost = m_quotes.SpreadCost(symbol, lots, spreadOk);
   if(!spreadOk)
      bracket.spreadCost = 0.0;

   if(!checkAccount)
     {
      bracket.tradeable = true;
      return(true);
     }

   //--- 3. live-account gates -----------------------------------------
   if(m_maxSpreadPct > 0.0 && totalRisk > 0.0 &&
      bracket.spreadCost > totalRisk * m_maxSpreadPct / 100.0)
     {
      bracket.error = StringFormat("spread cost %.2f > %.1f%% of risk",
                                   bracket.spreadCost, m_maxSpreadPct);
      return(true);
     }

   bool marginOk = false;
   bracket.margin = m_quotes.MarginFor(
      symbol, lots,
      (dir == FX_SIGNAL_BUY ? ORDER_TYPE_BUY : ORDER_TYPE_SELL), marginOk);
   double freeMargin = AccountInfoDouble(ACCOUNT_MARGIN_FREE);
   if(!marginOk || freeMargin <= 0.0 ||
      bracket.margin > freeMargin * m_maxMarginPct / 100.0)
     {
      bracket.error = StringFormat("margin %.2f > %.1f%% free (%.2f)",
                                   bracket.margin, m_maxMarginPct, freeMargin);
      return(true);
     }

   //--- 4. final broker-side verification: the intended loss must be in
   //--- line with the total budget (commissions/swap are not included)
   double profit = 0.0;
   bool calcOk = OrderCalcProfit(
      (dir == FX_SIGNAL_BUY ? ORDER_TYPE_BUY : ORDER_TYPE_SELL),
      symbol, lots, entry, sl, profit);
   if(!calcOk)
     {
      bracket.error = "OrderCalcProfit failed";
      return(true);
     }
   bracket.expectedLoss = MathAbs(profit);
   if(bracket.expectedLoss > totalRisk * 1.10)
     {
      bracket.error = StringFormat("expected loss %.2f > budget %.2f",
                                   bracket.expectedLoss, totalRisk);
      return(true);
     }

   bracket.tradeable = true;
   return(true);
  }

//+------------------------------------------------------------------+
//| Panel preview: numbers only, no account checks.                   |
//+------------------------------------------------------------------+
bool CRiskManager::Preview(const string symbol, SBracket &bracket)
  {
   return(Build(symbol, FX_SIGNAL_BUY, bracket, false));
  }

#endif // __FXEA_RISK_MQH__
