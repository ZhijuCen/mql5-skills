//+------------------------------------------------------------------+
//| Calendar.mqh — economic-calendar blackout gate.                   |
//|                                                                   |
//| Live terminal: CalendarValueHistory() + CalendarEventById() are    |
//| queried for every currency in the trading list, cached for        |
//| InpNewsRefreshMin minutes, and filtered by importance.            |
//|                                                                   |
//| Strategy tester: no internet, so the EA embeds the two binaries     |
//| written by ExportCalendarForTester-S.mq5 (MqlCalendarValue +       |
//| CalendarEventMeta) and reads them at init. If the resources are     |
//| missing/empty, the gate fails OPEN and logs it.                     |
//|                                                                   |
//| All timestamps are MetaTrader server time, matching                |
//| CalendarValueHistory()'s documented time base.                    |
//+------------------------------------------------------------------+
#ifndef __FXEA_CALENDAR_MQH__
#define __FXEA_CALENDAR_MQH__

#include "Common.mqh"

//+------------------------------------------------------------------+
//| Layout written by ExportCalendarForTester-S.mq5 (156 bytes).      |
//| Keep this definition byte-identical to the exporter.              |
//+------------------------------------------------------------------+
struct CalendarEventMeta
{
    ulong id;
    int   type;
    ulong country_id;
    int   unit;
    int   importance;
    char  event_code[64];
    char  name[64];
};

//+------------------------------------------------------------------+
//| One high-impact calendar event.                                   |
//+------------------------------------------------------------------+
struct SFxNewsItem
{
    ulong    eventId;
    datetime time;
    string   currency;
    string   name;
    int      importance;
};

//+------------------------------------------------------------------+
//| CCalendarGate.                                                    |
//+------------------------------------------------------------------+
class CCalendarGate
{
    private:
        bool     m_enabled;
    bool     m_isTester;
    bool     m_available;
    bool     m_warned;
    bool     m_usingResource;
    int      m_resourceCount;
    int      m_minImportance;
    int      m_beforeMin;
    int      m_afterMin;
    int      m_refreshMin;
    datetime m_lastRefresh;
    string   m_currencies[];
    SFxNewsItem m_items[];

    string   CalendarCurrency(const string ccy) const;
    void     BuildCurrencies(string &symbols[]);
    void     AddItem(SFxNewsItem &items[], int &count,
        const string currency, const datetime when,
        const string name, const int importance,
        const ulong eventId);
    bool     MatchesSymbol(const SFxNewsItem &item,
        const string symbol) const;
    string   FixedChar(const char &buf[]) const;

    protected:
        public:
        CCalendarGate();
    void     Configure(const bool enabled, const int minImportance,
        const int beforeMinutes, const int afterMinutes,
        const int refreshMinutes);
    bool     Init(string &symbols[]);
    bool     LoadBinary(const string currency,
                        const MqlCalendarValue &values[],
                        const CalendarEventMeta &events[]);
    void     FinalizeEmbedded();
    bool     Refresh(const bool force);
    bool     IsBlocked(const string symbol, const datetime now) const;
    string   Status(const string symbol, const datetime now) const;
    string   StatusTooltip(const string symbol, const datetime now) const;
    string   HeaderStatus() const;
    int      CountNext(const int hours) const;
    bool     Available() const { return(m_available); }
    bool     Enabled() const { return(m_enabled); }
};

//+------------------------------------------------------------------+
//| Constructor.                                                      |
//+------------------------------------------------------------------+
CCalendarGate::CCalendarGate()
{
    m_enabled       = false;
    m_isTester      = false;
    m_available     = false;
    m_warned        = false;
    m_usingResource = false;
    m_resourceCount = 0;
    m_minImportance = CALENDAR_IMPORTANCE_HIGH;
    m_beforeMin     = 30;
    m_afterMin      = 30;
    m_refreshMin    = 15;
    m_lastRefresh   = 0;
}

//+------------------------------------------------------------------+
//| Configure.                                                        |
//+------------------------------------------------------------------+
void CCalendarGate::Configure(const bool enabled, const int minImportance,
    const int beforeMinutes, const int afterMinutes,
    const int refreshMinutes)
{
    m_enabled       = enabled;
    m_minImportance = minImportance;
    m_beforeMin     = MathMax(0, beforeMinutes);
    m_afterMin      = MathMax(0, afterMinutes);
    m_refreshMin    = MathMax(1, refreshMinutes);
}

//+------------------------------------------------------------------+
//| Map a broker/profit currency to the calendar's currency code.     |
//| Offshore CNH quotes are priced against the onshore CNY calendar;   |
//| asking CalendarValueHistory() for "CNH" returns no events.        |
//+------------------------------------------------------------------+
string CCalendarGate::CalendarCurrency(const string ccy) const
{
    if(ccy == "CNH")
        return("CNY");
    return(ccy);
}

//+------------------------------------------------------------------+
//| Collect the distinct currencies used by the trading list.         |
//+------------------------------------------------------------------+
void CCalendarGate::BuildCurrencies(string &symbols[])
{
    ArrayResize(m_currencies, 0);
    for(int i = 0; i < ArraySize(symbols); i++)
    {
        string ccy[2];
        ccy[0] = CalendarCurrency(SymbolInfoString(symbols[i], SYMBOL_CURRENCY_BASE));
        ccy[1] = CalendarCurrency(SymbolInfoString(symbols[i], SYMBOL_CURRENCY_PROFIT));

        for(int c = 0; c < 2; c++)
        {
            if(StringLen(ccy[c]) == 0)
                continue;
            bool seen = false;
            for(int j = 0; j < ArraySize(m_currencies); j++)
            {
                if(m_currencies[j] == ccy[c])
                {
                    seen = true;
                    break;
                }
            }
            if(seen)
                continue;
            if(ArraySize(m_currencies) >= FXEA_MAX_CURRENCIES)
                continue;
            int k = ArraySize(m_currencies);
            ArrayResize(m_currencies, k + 1);
            m_currencies[k] = ccy[c];
        }
    }
}

//+------------------------------------------------------------------+
//| Initialize; detects the tester before any calendar call.          |
//+------------------------------------------------------------------+
bool CCalendarGate::Init(string &symbols[])
{
    m_isTester = (MQLInfoInteger(MQL_TESTER) != 0);
    BuildCurrencies(symbols);

    if(!m_enabled)
    {
        m_available = false;
        return(true);
    }
    if(m_isTester)
        return(true);   // main() feeds the embedded resources, then Finalize

    if(ArraySize(m_currencies) == 0)
    {
        m_available = false;
        Print("[MultiFXEA] News filter enabled but no currencies could be derived.");
        return(false);
    }
    return(true);
}

//+------------------------------------------------------------------+
//| Convert a null-terminated fixed char buffer (exporter struct).    |
//+------------------------------------------------------------------+
string CCalendarGate::FixedChar(const char &buf[]) const
{
    int size = ArraySize(buf);
    int len = 0;
    while(len < size && buf[len] != 0)
        len++;
    if(len <= 0)
        return("");
    return(CharArrayToString(buf, 0, len, CP_UTF8));
}

//+------------------------------------------------------------------+
//| Load one currency's MqlCalendarValue + CalendarEventMeta arrays.  |
//| Arrays are embedded by #resource in MultiFXEA.mq5.                |
//+------------------------------------------------------------------+
bool CCalendarGate::LoadBinary(const string currency,
                               const MqlCalendarValue &values[],
                               const CalendarEventMeta &events[])
{
    if(!m_enabled)
        return(false);

    string ccy = CalendarCurrency(currency);
    bool used = false;
    for(int c = 0; c < ArraySize(m_currencies); c++)
    {
        if(m_currencies[c] == ccy)
        {
            used = true;
            break;
        }
    }
    if(!used)
        return(false);

    int valueCount = ArraySize(values);
    int eventCount = ArraySize(events);
    if(valueCount <= 0 || eventCount <= 0)
        return(false);

    //--- metadata lookup for this currency
    ulong  ids[];
    int    imps[];
    string names[];
    ArrayResize(ids, eventCount);
    ArrayResize(imps, eventCount);
    ArrayResize(names, eventCount);
    for(int e = 0; e < eventCount; e++)
    {
        ids[e]   = events[e].id;
        imps[e]  = events[e].importance;
        names[e] = FixedChar(events[e].name);
    }

    int added = 0;
    for(int i = 0; i < valueCount; i++)
    {
        if(values[i].time <= 0)
            continue;

        int meta = -1;
        for(int j = 0; j < eventCount; j++)
        {
            if(ids[j] == values[i].event_id)
            {
                meta = j;
                break;
            }
        }
        if(meta < 0 || imps[meta] < m_minImportance)
            continue;

        string name = names[meta];
        if(StringLen(name) == 0)
            name = "calendar event";

        int k = ArraySize(m_items);
        ArrayResize(m_items, k + 1);
        m_items[k].eventId    = values[i].id;
        m_items[k].time       = values[i].time;
        m_items[k].currency   = ccy;
        m_items[k].name       = name;
        m_items[k].importance = imps[meta];
        added++;
    }

    m_resourceCount += added;
    m_usingResource = (m_resourceCount > 0);
    m_available     = m_usingResource;
    return(added > 0);
}

//+------------------------------------------------------------------+
//| Called after all embedded currency packs have been loaded.       |
//+------------------------------------------------------------------+
void CCalendarGate::FinalizeEmbedded()
{
    if(!m_enabled || !m_isTester)
        return;

    if(m_usingResource)
    {
        PrintFormat("[MultiFXEA] embedded calendar loaded: %d events "
                    "(importance>=%d)",
                    m_resourceCount, m_minImportance);
    }
    else
    {
        Print("[MultiFXEA] No embedded calendar resources (or they are empty); ",
              "the tester news gate fails OPEN. Export calendar bins with ",
              "ExportCalendarForTester-S.mq5, install them, and recompile.");
    }
    m_lastRefresh = FxNow();
}

//+------------------------------------------------------------------+
//| Add an item if it is new.                                         |
//+------------------------------------------------------------------+
void CCalendarGate::AddItem(SFxNewsItem &items[], int &count,
    const string currency, const datetime when,
    const string name, const int importance,
    const ulong eventId)
{
    for(int i = 0; i < count; i++)
    {
        if(items[i].eventId == eventId && items[i].time == when &&
            items[i].currency == currency)
            return;
    }
    ArrayResize(items, count + 1);
    items[count].eventId    = eventId;
    items[count].time       = when;
    items[count].currency   = currency;
    items[count].name       = name;
    items[count].importance = importance;
    count++;
}

//+------------------------------------------------------------------+
//| Refresh the cached event list.                                    |
//+------------------------------------------------------------------+
bool CCalendarGate::Refresh(const bool force)
{
    if(!m_enabled)
        return(false);
    if(m_usingResource)
        return(true);       // tester resource is static
    if(m_isTester)
        return(false);

    datetime now = FxNow();
    if(!force && m_lastRefresh > 0 &&
        (now - m_lastRefresh) < (long)m_refreshMin * 60)
        return(m_available);

    SFxNewsItem fresh[];
    int freshCount = 0;
    bool anyOk = false;

    datetime from = now - (datetime)m_afterMin * 60;
    datetime to   = now + 86400;   // keep 24h of forward events for the panel

    for(int c = 0; c < ArraySize(m_currencies); c++)
    {
        MqlCalendarValue values[];
        int n = CalendarValueHistory(values, from, to, "", m_currencies[c]);
        if(n < 0)
        {
            if(!m_warned)
            {
                PrintFormat("[MultiFXEA] CalendarValueHistory failed for %s (err=%d); ",
                    m_currencies[c], GetLastError());
                Print("[MultiFXEA] news gate will fail OPEN until the next refresh.");
                m_warned = true;
            }
            continue;
        }

        anyOk = true;
        for(int i = 0; i < n; i++)
        {
            if(values[i].time < from || values[i].time > to)
                continue;

            MqlCalendarEvent ev;
            if(!CalendarEventById(values[i].event_id, ev))
                continue;
            if((int)ev.importance < m_minImportance)
                continue;

            string nm = ev.name;
            if(StringLen(nm) == 0)
                nm = "calendar event";
            AddItem(fresh, freshCount, m_currencies[c], values[i].time,
                nm, (int)ev.importance, values[i].event_id);
        }
    }

    if(anyOk)
    {
        ArrayResize(m_items, freshCount);
        for(int i = 0; i < freshCount; i++)
            m_items[i] = fresh[i];
        m_available  = true;
        m_lastRefresh = now;
    }
    else
    {
        //--- keep the previous cache (if any) instead of forgetting events,
        //--- but still throttle retries to the configured refresh period
        m_available    = (ArraySize(m_items) > 0);
        m_lastRefresh  = now;
    }

    return(m_available);
}

//+------------------------------------------------------------------+
//| Does the item belong to one of the symbol's two currencies?       |
//+------------------------------------------------------------------+
bool CCalendarGate::MatchesSymbol(const SFxNewsItem &item,
    const string symbol) const
{
    string base   = CalendarCurrency(SymbolInfoString(symbol, SYMBOL_CURRENCY_BASE));
    string profit = CalendarCurrency(SymbolInfoString(symbol, SYMBOL_CURRENCY_PROFIT));
    return(item.currency == base || item.currency == profit);
}

//+------------------------------------------------------------------+
//| Blackout test for a symbol at `now`.                              |
//+------------------------------------------------------------------+
bool CCalendarGate::IsBlocked(const string symbol, const datetime now) const
{
    if(!m_enabled || !m_available)
        return(false);

    for(int i = 0; i < ArraySize(m_items); i++)
    {
        if(!MatchesSymbol(m_items[i], symbol))
            continue;
        datetime openTime  = m_items[i].time - (datetime)m_beforeMin * 60;
        datetime closeTime = m_items[i].time + (datetime)m_afterMin * 60;
        if(now >= openTime && now <= closeTime)
            return(true);
    }
    return(false);
}

//+------------------------------------------------------------------+
//| Compact panel status: BLOCK USD 12m / USD 2h / -                  |
//+------------------------------------------------------------------+
string CCalendarGate::Status(const string symbol, const datetime now) const
{
    if(!m_enabled)
        return("off");
    if(m_isTester && !m_usingResource)
        return("off:test");
    if(!m_available)
        return("n/a");

    long bestDelta = LONG_MAX;
    string bestText = "-";

    for(int i = 0; i < ArraySize(m_items); i++)
    {
        if(!MatchesSymbol(m_items[i], symbol))
            continue;

        datetime openTime  = m_items[i].time - (datetime)m_beforeMin * 60;
        datetime closeTime = m_items[i].time + (datetime)m_afterMin * 60;
        if(now >= openTime && now <= closeTime)
            return("BLOCK " + m_items[i].currency + " " +
                FxShortText(m_items[i].name, 16) + " " +
                FxDuration((long)m_items[i].time - (long)now));

        long delta = (long)m_items[i].time - (long)now;
        if(delta >= 0 && delta < bestDelta)
        {
            bestDelta = delta;
            bestText  = m_items[i].currency + " " +
                        FxShortText(m_items[i].name, 16) + " " +
                        FxDuration(delta);
        }
    }
    return(bestText);
}

//+------------------------------------------------------------------+
//| Full event text for the panel NEWS tooltip.                      |
//+------------------------------------------------------------------+
string CCalendarGate::StatusTooltip(const string symbol,
                                    const datetime now) const
{
    if(!m_enabled || !m_available)
        return("");

    long bestDelta = LONG_MAX;
    string bestText = "";

    for(int i = 0; i < ArraySize(m_items); i++)
    {
        if(!MatchesSymbol(m_items[i], symbol))
            continue;

        datetime openTime  = m_items[i].time - (datetime)m_beforeMin * 60;
        datetime closeTime = m_items[i].time + (datetime)m_afterMin * 60;
        long delta = (long)m_items[i].time - (long)now;

        if(now >= openTime && now <= closeTime)
            return(m_items[i].currency + " " + m_items[i].name + " @ " +
                   TimeToString(m_items[i].time, TIME_DATE | TIME_MINUTES) +
                   " (blocked)");

        if(delta >= 0 && delta < bestDelta)
        {
            bestDelta = delta;
            bestText = m_items[i].currency + " " + m_items[i].name + " @ " +
                       TimeToString(m_items[i].time, TIME_DATE | TIME_MINUTES);
        }
    }
    return(bestText);
}

//+------------------------------------------------------------------+
//| Header status: news: 3 high/24h.                                  |
//+------------------------------------------------------------------+
string CCalendarGate::HeaderStatus() const
{
    if(!m_enabled)
        return("news: off");
    if(m_isTester && !m_usingResource)
        return("news: off(tester)");
    if(!m_available)
        return("news: n/a");
    if(m_usingResource)
        return(StringFormat("news: %d in 24h (emb)", CountNext(24)));
    return(StringFormat("news: %d in 24h", CountNext(24)));
}

//+------------------------------------------------------------------+
//| Count cached high-impact events within the next N hours.          |
//+------------------------------------------------------------------+
int CCalendarGate::CountNext(const int hours) const
{
    datetime now = FxNow();
    datetime to  = now + (datetime)hours * 3600;
    int count = 0;
    for(int i = 0; i < ArraySize(m_items); i++)
    {
        if(m_items[i].time >= now && m_items[i].time <= to)
            count++;
    }
    return(count);
}

#endif // __FXEA_CALENDAR_MQH__
