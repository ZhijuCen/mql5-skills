//+------------------------------------------------------------------+
//| Quote.mqh — one-shot quote snapshot + FX conversion.              |
//|                                                                   |
//| Design rule: every panel row and every conversion in one refresh  |
//| uses the SAME snapshot timestamp and the same bid/ask values.      |
//| Bid/ask come from SymbolInfoDouble(SYMBOL_BID/SYMBOL_ASK); the     |
//| snapshot time is sampled once, before the loop.                    |
//|                                                                   |
//| Conversion is side-aware:                                         |
//|   BASE -> QUOTE : sell BASE at BID          (rate = bid)          |
//|   QUOTE -> BASE : buy  BASE at ASK          (rate = 1 / ask)      |
//| A one-pivot (normally USD) leg is used for crosses such as JPY     |
//| -> EUR when no direct pair exists.                                 |
//+------------------------------------------------------------------+
#ifndef __FXEA_QUOTE_MQH__
#define __FXEA_QUOTE_MQH__

#include "Common.mqh"

//+------------------------------------------------------------------+
//| Immutable-ish per-symbol market data used by all modules.         |
//+------------------------------------------------------------------+
struct SFxQuote
{
    string   symbol;
    string   baseCcy;
    string   profitCcy;
    double   bid;
    double   ask;
    double   point;
    double   tickSize;
    double   tickValue;
    double   contract;
    double   volumeMin;
    double   volumeMax;
    double   volumeStep;
    int      digits;
    int      spreadPoints;
    int      stopsLevel;
    int      freezeLevel;
    bool     valid;
    datetime time;
};

//+------------------------------------------------------------------+
//| CQuoteBook: holds the configured symbols and their snapshot.      |
//+------------------------------------------------------------------+
class CQuoteBook
{
    private:
        string   m_symbols[];
    SFxQuote m_quotes[];
    int      m_count;
    string   m_accountCcy;
    datetime m_snapshotTime;

    bool     DirectRate(const string from, const string to, double &rate) const;

    protected:
        public:
        CQuoteBook();
    void     Init(string &symbols[]);
    bool     Refresh();
    int      Count() const { return(m_count); }
    string   SymbolAt(const int index) const;
    bool     Get(const int index, SFxQuote &quote) const;
    bool     GetBySymbol(const string symbol, SFxQuote &quote) const;
    int      Find(const string symbol) const;
    string   AccountCurrency() const { return(m_accountCcy); }
    datetime SnapshotTime() const { return(m_snapshotTime); }

    bool     Convert(const double amount, const string from, const string to,
        const bool conservative, double &result) const;
    bool     RateText(const string from, const string to,
        string &forwardText, string &reverseText) const;
    double   SpreadCost(const string symbol, const double lots, bool &ok) const;
    double   MarginFor(const string symbol, const double lots,
        const ENUM_ORDER_TYPE type, bool &ok) const;
};

//+------------------------------------------------------------------+
//| Constructor.                                                      |
//+------------------------------------------------------------------+
CQuoteBook::CQuoteBook()
{
    m_count        = 0;
    m_accountCcy   = AccountInfoString(ACCOUNT_CURRENCY);
    m_snapshotTime = 0;
}

//+------------------------------------------------------------------+
//| Copy the configured symbol list.                                  |
//+------------------------------------------------------------------+
void CQuoteBook::Init(string &symbols[])
{
    m_count = ArraySize(symbols);
    ArrayResize(m_symbols, m_count);
    ArrayResize(m_quotes, m_count);
    for(int i = 0; i < m_count; i++)
    {
        m_symbols[i]        = symbols[i];
        m_quotes[i].symbol  = symbols[i];
        m_quotes[i].valid   = false;
        m_quotes[i].bid     = 0.0;
        m_quotes[i].ask     = 0.0;
        m_quotes[i].time    = 0;
    }
    m_accountCcy = AccountInfoString(ACCOUNT_CURRENCY);
}

//+------------------------------------------------------------------+
//| Refresh the whole snapshot. All read prices share one timestamp.  |
//+------------------------------------------------------------------+
bool CQuoteBook::Refresh()
{
    m_snapshotTime = FxNow();
    bool anyValid  = false;

    for(int i = 0; i < m_count; i++)
    {
        SFxQuote q;
        q.symbol     = m_symbols[i];
        q.baseCcy    = SymbolInfoString(q.symbol, SYMBOL_CURRENCY_BASE);
        q.profitCcy  = SymbolInfoString(q.symbol, SYMBOL_CURRENCY_PROFIT);
        q.bid        = SymbolInfoDouble(q.symbol, SYMBOL_BID);
        q.ask        = SymbolInfoDouble(q.symbol, SYMBOL_ASK);
        q.point      = SymbolInfoDouble(q.symbol, SYMBOL_POINT);
        q.tickSize   = SymbolInfoDouble(q.symbol, SYMBOL_TRADE_TICK_SIZE);
        q.tickValue  = SymbolInfoDouble(q.symbol, SYMBOL_TRADE_TICK_VALUE);
        q.contract   = SymbolInfoDouble(q.symbol, SYMBOL_TRADE_CONTRACT_SIZE);
        q.volumeMin  = SymbolInfoDouble(q.symbol, SYMBOL_VOLUME_MIN);
        q.volumeMax  = SymbolInfoDouble(q.symbol, SYMBOL_VOLUME_MAX);
        q.volumeStep = SymbolInfoDouble(q.symbol, SYMBOL_VOLUME_STEP);
        q.digits     = (int)SymbolInfoInteger(q.symbol, SYMBOL_DIGITS);
        q.stopsLevel = (int)SymbolInfoInteger(q.symbol, SYMBOL_TRADE_STOPS_LEVEL);
      q.freezeLevel = (int)SymbolInfoInteger(q.symbol, SYMBOL_TRADE_FREEZE_LEVEL);
        q.time       = m_snapshotTime;
        q.valid      = (q.bid > 0.0 && q.ask > 0.0 && q.ask >= q.bid && q.point > 0.0);

        if(q.valid && q.contract <= 0.0)
            q.valid = false;
        if(q.valid && q.volumeMin <= 0.0)
            q.valid = false;

        q.spreadPoints = 0;
        if(q.valid)
            q.spreadPoints = (int)MathRound((q.ask - q.bid) / q.point);

        m_quotes[i] = q;
        if(q.valid)
            anyValid = true;
    }
    return(anyValid);
}

//+------------------------------------------------------------------+
//| Symbol name at a snapshot index.                                  |
//+------------------------------------------------------------------+
string CQuoteBook::SymbolAt(const int index) const
{
    if(index < 0 || index >= m_count)
        return("");
    return(m_symbols[index]);
}

//+------------------------------------------------------------------+
//| Copy a snapshot record by index.                                  |
//+------------------------------------------------------------------+
bool CQuoteBook::Get(const int index, SFxQuote &quote) const
{
    if(index < 0 || index >= m_count)
        return(false);
    quote = m_quotes[index];
    return(quote.valid);
}

//+------------------------------------------------------------------+
//| Copy a snapshot record by symbol name.                            |
//+------------------------------------------------------------------+
bool CQuoteBook::GetBySymbol(const string symbol, SFxQuote &quote) const
{
    int idx = Find(symbol);
    if(idx < 0)
        return(false);
    return(Get(idx, quote));
}

//+------------------------------------------------------------------+
//| Find a configured symbol by exact name.                           |
//+------------------------------------------------------------------+
int CQuoteBook::Find(const string symbol) const
{
    for(int i = 0; i < m_count; i++)
    {
        if(m_symbols[i] == symbol)
            return(i);
    }
    return(-1);
}

//+------------------------------------------------------------------+
//| Side-aware direct conversion between two currencies.              |
//+------------------------------------------------------------------+
bool CQuoteBook::DirectRate(const string from, const string to,
    double &rate) const
{
    if(from == to)
    {
        rate = 1.0;
        return(true);
    }

    for(int i = 0; i < m_count; i++)
    {
        if(!m_quotes[i].valid)
            continue;
        if(m_quotes[i].baseCcy == from && m_quotes[i].profitCcy == to)
        {
            // Selling the base currency receives the bid.
            rate = m_quotes[i].bid;
            return(rate > 0.0);
        }
        if(m_quotes[i].baseCcy == to && m_quotes[i].profitCcy == from)
        {
            // Buying the base currency pays the ask.
            if(m_quotes[i].ask <= 0.0)
                continue;
            rate = 1.0 / m_quotes[i].ask;
            return(true);
        }
    }
    return(false);
}

//+------------------------------------------------------------------+
//| Convert an amount using the current snapshot.                     |
//| `conservative` is kept for API clarity: the implementation always  |
//| uses the side that is worse for the caller (bid when selling, ask  |
//| when buying), so it is conservative by construction.              |
//+------------------------------------------------------------------+
bool CQuoteBook::Convert(const double amount, const string from,
    const string to, const bool conservative,
    double &result) const
{
    result = 0.0;
    if(from == to)
    {
        result = amount;
        return(true);
    }

    double direct = 0.0;
    if(DirectRate(from, to, direct))
    {
        result = amount * direct;
        return(true);
    }

    //--- one-pivot conversion (USD is normally in the configured list)
    double best     = 0.0;
    bool   found    = false;
    for(int i = 0; i < m_count; i++)
    {
        if(!m_quotes[i].valid)
            continue;
        string pivots[2];
        pivots[0] = m_quotes[i].baseCcy;
        pivots[1] = m_quotes[i].profitCcy;

        for(int p = 0; p < 2; p++)
        {
            string pivot = pivots[p];
            if(pivot == from || pivot == to || StringLen(pivot) == 0)
                continue;

            double leg1 = 0.0, leg2 = 0.0;
            if(!DirectRate(from, pivot, leg1))
                continue;
            if(!DirectRate(pivot, to, leg2))
                continue;

            double rate = leg1 * leg2;
            if(rate <= 0.0)
                continue;
            if(!found || rate < best)
            {
                best  = rate;
                found = true;
            }
        }
    }

    if(!found)
        return(false);

    result = amount * best;
    return(true);
}

//+------------------------------------------------------------------+
//| Format both directions of a conversion for the panel.             |
//+------------------------------------------------------------------+
bool CQuoteBook::RateText(const string from, const string to,
    string &forwardText, string &reverseText) const
{
    double forward = 0.0, reverse = 0.0;
    if(!Convert(1.0, from, to, true, forward))
        return(false);
    if(!Convert(1.0, to, from, true, reverse))
        return(false);

    forwardText = FxRateText(forward);
    reverseText = FxRateText(reverse);
    return(true);
}

//+------------------------------------------------------------------+
//| Cost of the current spread for `lots`, in account currency.       |
//+------------------------------------------------------------------+
double CQuoteBook::SpreadCost(const string symbol, const double lots,
    bool &ok) const
{
    ok = false;
    SFxQuote q;
    if(!GetBySymbol(symbol, q) || lots <= 0.0)
        return(0.0);

    double spreadPrice = q.ask - q.bid;
    if(spreadPrice < 0.0)
        spreadPrice = 0.0;

    double valueAcc = 0.0;
    if(FxIsForexSymbol(q.symbol) && q.contract > 0.0)
    {
        //--- price difference * contract = profit-currency amount
        double valueProfit = spreadPrice * q.contract * lots;
        if(!Convert(valueProfit, q.profitCcy, m_accountCcy, true, valueAcc))
            return(0.0);
    }
    else
    {
        //--- non-FX: tick value is already expressed in the deposit currency
        if(q.tickSize <= 0.0)
            return(0.0);
        valueAcc = (spreadPrice / q.tickSize) * q.tickValue * lots;
    }

    ok = true;
    return(valueAcc);
}

//+------------------------------------------------------------------+
//| Margin requirement in account currency.                           |
//+------------------------------------------------------------------+
double CQuoteBook::MarginFor(const string symbol, const double lots,
    const ENUM_ORDER_TYPE type, bool &ok) const
{
    ok = false;
    SFxQuote q;
    if(!GetBySymbol(symbol, q) || lots <= 0.0)
        return(0.0);

    double price = (type == ORDER_TYPE_BUY) ? q.ask : q.bid;
    double margin = 0.0;
    if(!OrderCalcMargin(type, symbol, lots, price, margin))
        return(0.0);

    ok = (margin >= 0.0);
    return(margin);
}

#endif // __FXEA_QUOTE_MQH__
