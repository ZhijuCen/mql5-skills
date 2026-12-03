//+------------------------------------------------------------------+
//| Execution.mqh — CTrade wrapper with retcode handling and retries. |
//|                                                                   |
//| Every call that can fail returns bool; no silent ResultRetcode()   |
//| is left unread. Position queries are filtered by BOTH the symbol   |
//| and the EA magic number, so several instances can coexist.         |
//|                                                                   |
//| Retry policy: requote / price changed / price off / timeout are    |
//| retried with a refreshed price up to InpExecRetries times.         |
//| Partial fills are accepted and logged; the position manager reads  |
//| the actual POSITION_VOLUME rather than the requested volume.       |
//+------------------------------------------------------------------+
#ifndef __FXEA_EXECUTION_MQH__
#define __FXEA_EXECUTION_MQH__

#include <Trade\Trade.mqh>
#include "Common.mqh"
#include "Quote.mqh"

//+------------------------------------------------------------------+
//| CExecution.                                                       |
//+------------------------------------------------------------------+
class CExecution
  {
private:
   CTrade   m_trade;
   long     m_magic;
   int      m_slippage;
   int      m_retries;
   string   m_lastError;

   static bool Retryable(const uint retcode);

protected:
public:
            CExecution();
   void     Init(const long magic, const int slippage, const int retries);
   bool     Open(const SFxQuote &quote, const ENUM_FX_SIGNAL dir,
                 const double lots, const double sl, const double tp,
                 const string comment);
   bool     CloseSymbol(const string symbol, const string reason);
   bool     CloseTicket(const ulong ticket, const string reason,
                        const bool quiet = false);
   bool     Modify(const ulong ticket, const double sl, const double tp);
   int      CountAll();
   int      CountSymbol(const string symbol);
   bool     HasPosition(const string symbol);
   bool     GetPosition(const string symbol, ulong &ticket, double &openPrice,
                        double &sl, double &tp, long &type,
                        datetime &openTime, double &volume);
   string   LastError() const { return(m_lastError); }
   uint     LastRetcode() const { return(m_trade.ResultRetcode()); }
  };

//+------------------------------------------------------------------+
//| Retcodes worth retrying with a fresh price.                       |
//+------------------------------------------------------------------+
bool CExecution::Retryable(const uint retcode)
  {
   return(retcode == TRADE_RETCODE_REQUOTE ||
          retcode == TRADE_RETCODE_PRICE_CHANGED ||
          retcode == TRADE_RETCODE_PRICE_OFF ||
          retcode == TRADE_RETCODE_TIMEOUT ||
          retcode == TRADE_RETCODE_TOO_MANY_REQUESTS ||
          retcode == TRADE_RETCODE_CONNECTION);
  }

//+------------------------------------------------------------------+
//| Constructor.                                                      |
//+------------------------------------------------------------------+
CExecution::CExecution()
  {
   m_magic     = 0;
   m_slippage  = 10;
   m_retries   = 3;
   m_lastError = "";
  }

//+------------------------------------------------------------------+
//| Configure CTrade.                                                 |
//+------------------------------------------------------------------+
void CExecution::Init(const long magic, const int slippage, const int retries)
  {
   m_magic    = magic;
   m_slippage = MathMax(0, slippage);
   m_retries  = MathMax(0, retries);

   m_trade.SetExpertMagicNumber(m_magic);
   m_trade.SetDeviationInPoints((ulong)m_slippage);
   m_trade.SetMarginMode();
   m_trade.LogLevel(LOG_LEVEL_ERRORS);
  }

//+------------------------------------------------------------------+
//| Open a market position at the current bid/ask.                    |
//+------------------------------------------------------------------+
bool CExecution::Open(const SFxQuote &quote, const ENUM_FX_SIGNAL dir,
                      const double lots, const double sl, const double tp,
                      const string comment)
  {
   m_lastError = "";
   if(dir == FX_SIGNAL_NONE || !quote.valid || lots <= 0.0)
     {
      m_lastError = "invalid open request";
      return(false);
     }

   ENUM_ORDER_TYPE type = (dir == FX_SIGNAL_BUY) ? ORDER_TYPE_BUY
                                                 : ORDER_TYPE_SELL;
   uint lastRc = 0;

   for(int attempt = 0; attempt <= m_retries; attempt++)
     {
      //--- refresh the executable price on every attempt
      double price = SymbolInfoDouble(quote.symbol,
                                      (dir == FX_SIGNAL_BUY ? SYMBOL_ASK
                                                            : SYMBOL_BID));
      if(price <= 0.0)
         price = (dir == FX_SIGNAL_BUY ? quote.ask : quote.bid);

      m_trade.SetTypeFillingBySymbol(quote.symbol);
      bool ok = m_trade.PositionOpen(quote.symbol, type, lots, price,
                                     sl, tp, comment);
      lastRc = m_trade.ResultRetcode();

      if(ok && (lastRc == TRADE_RETCODE_DONE ||
                lastRc == TRADE_RETCODE_DONE_PARTIAL))
        {
         double filled = m_trade.ResultVolume();
         if(filled <= 0.0)
            filled = lots;
         if(filled + 1e-9 < lots)
            PrintFormat("[MultiFXEA] partial fill %s: requested %.2f, got %.2f",
                        quote.symbol, lots, filled);

         PrintFormat("[MultiFXEA] opened %s %s %.2f @ %.5f SL=%.5f TP=%.5f",
                     quote.symbol, (dir == FX_SIGNAL_BUY ? "BUY" : "SELL"),
                     filled, price, sl, tp);
         return(true);
        }

      if(Retryable(lastRc) && attempt < m_retries)
        {
         PrintFormat("[MultiFXEA] open retry %d/%d %s rc=%u (%s)",
                     attempt + 1, m_retries, quote.symbol, lastRc,
                     m_trade.ResultRetcodeDescription());
         continue;
        }
      break;
     }

   m_lastError = StringFormat("retcode=%u (%s)", lastRc,
                              m_trade.ResultRetcodeDescription());
   PrintFormat("[MultiFXEA] open failed %s %s %.2f: %s",
               quote.symbol, (dir == FX_SIGNAL_BUY ? "BUY" : "SELL"),
               lots, m_lastError);
   return(false);
  }

//+------------------------------------------------------------------+
//| Close every position on `symbol` owned by this magic.             |
//+------------------------------------------------------------------+
bool CExecution::CloseSymbol(const string symbol, const string reason)
  {
   bool allOk = true;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
     {
      ulong ticket = PositionGetTicket(i);
      if(ticket == 0)
         continue;
      if(PositionGetString(POSITION_SYMBOL) != symbol)
         continue;
      if((long)PositionGetInteger(POSITION_MAGIC) != m_magic)
         continue;

      if(!CloseTicket(ticket, reason))
         allOk = false;
     }
   return(allOk);
  }

//+------------------------------------------------------------------+
//| Close one position by ticket.                                     |
//+------------------------------------------------------------------+
bool CExecution::CloseTicket(const ulong ticket, const string reason,
                             const bool quiet)
  {
   m_lastError = "";
   uint lastRc = 0;

   for(int attempt = 0; attempt <= m_retries; attempt++)
     {
      if(m_trade.PositionClose(ticket))
        {
         PrintFormat("[MultiFXEA] closed #%I64u (%s)", ticket, reason);
         return(true);
        }

      lastRc = m_trade.ResultRetcode();
      if(lastRc == TRADE_RETCODE_POSITION_CLOSED ||
         lastRc == TRADE_RETCODE_NO_CHANGES)
        {
         PrintFormat("[MultiFXEA] close #%I64u already flat (%s)",
                     ticket, reason);
         return(true);
        }

      if(Retryable(lastRc) && attempt < m_retries)
        {
         if(!quiet)
            PrintFormat("[MultiFXEA] close retry %d/%d #%I64u rc=%u",
                        attempt + 1, m_retries, ticket, lastRc);
         continue;
        }
      break;
     }

   m_lastError = StringFormat("close retcode=%u (%s)", lastRc,
                              m_trade.ResultRetcodeDescription());
   if(!quiet)
      PrintFormat("[MultiFXEA] close failed #%I64u: %s", ticket, m_lastError);
   return(false);
  }

//+------------------------------------------------------------------+
//| Modify SL/TP of one position.                                     |
//+------------------------------------------------------------------+
bool CExecution::Modify(const ulong ticket, const double sl, const double tp)
  {
   m_lastError = "";
   uint lastRc = 0;

   for(int attempt = 0; attempt <= m_retries; attempt++)
     {
      if(m_trade.PositionModify(ticket, sl, tp))
         return(true);

      lastRc = m_trade.ResultRetcode();
      if(lastRc == TRADE_RETCODE_NO_CHANGES)
         return(true);

      if(Retryable(lastRc) && attempt < m_retries)
        {
         PrintFormat("[MultiFXEA] modify retry %d/%d #%I64u rc=%u",
                     attempt + 1, m_retries, ticket, lastRc);
         continue;
        }
      break;
     }

   m_lastError = StringFormat("modify retcode=%u (%s)", lastRc,
                              m_trade.ResultRetcodeDescription());
   return(false);
  }

//+------------------------------------------------------------------+
//| Count this EA's positions across all symbols.                     |
//+------------------------------------------------------------------+
int CExecution::CountAll()
  {
   int count = 0;
   for(int i = 0; i < PositionsTotal(); i++)
     {
      ulong ticket = PositionGetTicket(i);
      if(ticket == 0)
         continue;
      if((long)PositionGetInteger(POSITION_MAGIC) == m_magic)
         count++;
     }
   return(count);
  }

//+------------------------------------------------------------------+
//| Count this EA's positions on one symbol.                          |
//+------------------------------------------------------------------+
int CExecution::CountSymbol(const string symbol)
  {
   int count = 0;
   for(int i = 0; i < PositionsTotal(); i++)
     {
      ulong ticket = PositionGetTicket(i);
      if(ticket == 0)
         continue;
      if(PositionGetString(POSITION_SYMBOL) != symbol)
         continue;
      if((long)PositionGetInteger(POSITION_MAGIC) == m_magic)
         count++;
     }
   return(count);
  }

//+------------------------------------------------------------------+
//| Does this EA hold a position on `symbol`?                         |
//+------------------------------------------------------------------+
bool CExecution::HasPosition(const string symbol)
  {
   return(CountSymbol(symbol) > 0);
  }

//+------------------------------------------------------------------+
//| Copy the first matching position.                                 |
//+------------------------------------------------------------------+
bool CExecution::GetPosition(const string symbol, ulong &ticket,
                             double &openPrice, double &sl, double &tp,
                             long &type, datetime &openTime, double &volume)
  {
   for(int i = 0; i < PositionsTotal(); i++)
     {
      ulong t = PositionGetTicket(i);
      if(t == 0)
         continue;
      if(PositionGetString(POSITION_SYMBOL) != symbol)
         continue;
      if((long)PositionGetInteger(POSITION_MAGIC) != m_magic)
         continue;

      ticket    = t;
      openPrice = PositionGetDouble(POSITION_PRICE_OPEN);
      sl        = PositionGetDouble(POSITION_SL);
      tp        = PositionGetDouble(POSITION_TP);
      type      = PositionGetInteger(POSITION_TYPE);
      openTime  = (datetime)PositionGetInteger(POSITION_TIME);
      volume    = PositionGetDouble(POSITION_VOLUME);
      return(true);
     }
   return(false);
  }

#endif // __FXEA_EXECUTION_MQH__
