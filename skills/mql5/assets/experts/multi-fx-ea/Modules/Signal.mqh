//+------------------------------------------------------------------+
//| Signal.mqh — simple, explainable swing signal.                    |
//|                                                                   |
//| Regime : EMA(slow) vs EMA(trend) on the closed bar.               |
//| Entry  : RSI(period) pullback against the regime.                 |
//|   * long  when EMA(slow) > EMA(trend) and RSI < buyLevel          |
//|   * short when EMA(slow) < EMA(trend) and RSI > sellLevel         |
//| Exit   : RSI crosses back through the exit levels, or the EA's    |
//|          time stop (max holding bars).                            |
//|                                                                   |
//| Everything is evaluated on bar index 1 (the last CLOSED bar);     |
//| index 0 is the forming bar and is never used for decisions.       |
//+------------------------------------------------------------------+
#ifndef __FXEA_SIGNAL_MQH__
#define __FXEA_SIGNAL_MQH__

#include "Common.mqh"

//+------------------------------------------------------------------+
//| Signal snapshot for one symbol.                                   |
//+------------------------------------------------------------------+
struct SSwingSignal
{
    ENUM_FX_SIGNAL dir;
    bool           ready;
    int            trend;         // +1 up, -1 down, 0 undecided
    double         rsi;
    double         atr;
    double         close;
    double         emaSlow;
    double         emaTrend;
    datetime       barTime;
    string         reason;
};

//+------------------------------------------------------------------+
//| Per-symbol indicator bundle.                                      |
//+------------------------------------------------------------------+
class CSwingSignal
{
    private:
        string           m_symbol;
    ENUM_TIMEFRAMES  m_tf;
    int              m_emaSlowPeriod;
    int              m_emaTrendPeriod;
    int              m_rsiPeriod;
    int              m_atrPeriod;
    double           m_buyLevel;
    double           m_sellLevel;
    double           m_exitLong;
    double           m_exitShort;
    int              m_warmup;
    int              m_hEmaSlow;
    int              m_hEmaTrend;
    int              m_hRsi;
    int              m_hAtr;
    bool             m_initialized;

    protected:
        public:
        CSwingSignal();
    bool             Init(const string symbol, const ENUM_TIMEFRAMES timeframe,
        const int emaSlowPeriod, const int emaTrendPeriod,
        const int rsiPeriod, const int atrPeriod,
        const double buyLevel, const double sellLevel,
        const double exitLong, const double exitShort);
    void             Release();
    bool             Update(SSwingSignal &signal);
    bool             ExitLong(const SSwingSignal &signal) const;
    bool             ExitShort(const SSwingSignal &signal) const;
    int              WarmupBars() const { return(m_warmup); }
    string           Symbol() const { return(m_symbol); }
};

//+------------------------------------------------------------------+
//| Constructor.                                                      |
//+------------------------------------------------------------------+
CSwingSignal::CSwingSignal()
{
    m_symbol         = "";
    m_tf             = PERIOD_H4;
    m_emaSlowPeriod  = 50;
    m_emaTrendPeriod = 200;
    m_rsiPeriod      = 2;
    m_atrPeriod      = 14;
    m_buyLevel       = 5.0;
    m_sellLevel      = 95.0;
    m_exitLong       = 70.0;
    m_exitShort      = 30.0;
    m_warmup         = 220;
    m_hEmaSlow       = INVALID_HANDLE;
    m_hEmaTrend      = INVALID_HANDLE;
    m_hRsi           = INVALID_HANDLE;
    m_hAtr           = INVALID_HANDLE;
    m_initialized    = false;
}

//+------------------------------------------------------------------+
//| Create the indicator handles.                                     |
//+------------------------------------------------------------------+
bool CSwingSignal::Init(const string symbol, const ENUM_TIMEFRAMES timeframe,
    const int emaSlowPeriod, const int emaTrendPeriod,
    const int rsiPeriod, const int atrPeriod,
    const double buyLevel, const double sellLevel,
    const double exitLong, const double exitShort)
{
    m_symbol         = symbol;
    m_tf             = timeframe;
    m_emaSlowPeriod  = MathMax(2, emaSlowPeriod);
    m_emaTrendPeriod = MathMax(2, emaTrendPeriod);
    m_rsiPeriod      = MathMax(1, rsiPeriod);
    m_atrPeriod      = MathMax(1, atrPeriod);
    m_buyLevel       = buyLevel;
    m_sellLevel      = sellLevel;
    m_exitLong       = exitLong;
    m_exitShort      = exitShort;
    m_warmup         = MathMax(m_emaTrendPeriod, m_atrPeriod) + 20;

    m_hEmaSlow  = iMA(symbol, timeframe, m_emaSlowPeriod, 0, MODE_EMA, PRICE_CLOSE);
    m_hEmaTrend = iMA(symbol, timeframe, m_emaTrendPeriod, 0, MODE_EMA, PRICE_CLOSE);
    m_hRsi      = iRSI(symbol, timeframe, m_rsiPeriod, PRICE_CLOSE);
    m_hAtr      = iATR(symbol, timeframe, m_atrPeriod);

    m_initialized = (m_hEmaSlow != INVALID_HANDLE &&
        m_hEmaTrend != INVALID_HANDLE &&
        m_hRsi != INVALID_HANDLE &&
        m_hAtr != INVALID_HANDLE);
    if(!m_initialized)
    {
        PrintFormat("[MultiFXEA] indicator handles failed for %s (err=%d)",
                    symbol, GetLastError());
    }
    return(m_initialized);
}

//+------------------------------------------------------------------+
//| Release all handles.                                              |
//+------------------------------------------------------------------+
void CSwingSignal::Release()
{
    if(m_hEmaSlow != INVALID_HANDLE)
        IndicatorRelease(m_hEmaSlow);
    if(m_hEmaTrend != INVALID_HANDLE)
        IndicatorRelease(m_hEmaTrend);
    if(m_hRsi != INVALID_HANDLE)
        IndicatorRelease(m_hRsi);
    if(m_hAtr != INVALID_HANDLE)
        IndicatorRelease(m_hAtr);

    m_hEmaSlow  = INVALID_HANDLE;
    m_hEmaTrend = INVALID_HANDLE;
    m_hRsi      = INVALID_HANDLE;
    m_hAtr      = INVALID_HANDLE;
    m_initialized = false;
}

//+------------------------------------------------------------------+
//| Refresh the signal snapshot from the last closed bar.             |
//+------------------------------------------------------------------+
bool CSwingSignal::Update(SSwingSignal &signal)
{
    signal.dir      = FX_SIGNAL_NONE;
    signal.ready    = false;
    signal.trend    = 0;
    signal.rsi      = 0.0;
    signal.atr      = 0.0;
    signal.close    = 0.0;
    signal.emaSlow  = 0.0;
    signal.emaTrend = 0.0;
    signal.barTime  = 0;
    signal.reason   = "";

    if(!m_initialized)
    {
        signal.reason = "no handles";
        return(false);
    }

    if(Bars(m_symbol, m_tf) < m_warmup)
    {
        signal.reason = "warming up";
        return(false);
    }

    double slow[], trend[], rsi[], atr[];
    ArraySetAsSeries(slow, true);
    ArraySetAsSeries(trend, true);
    ArraySetAsSeries(rsi, true);
    ArraySetAsSeries(atr, true);

    if(CopyBuffer(m_hEmaSlow, 0, 0, 3, slow) < 3 ||
        CopyBuffer(m_hEmaTrend, 0, 0, 3, trend) < 3 ||
        CopyBuffer(m_hRsi, 0, 0, 3, rsi) < 3 ||
        CopyBuffer(m_hAtr, 0, 0, 3, atr) < 3)
    {
        signal.reason = "no buffer";
        return(false);
    }

    double close1 = iClose(m_symbol, m_tf, 1);
    datetime bar1 = iTime(m_symbol, m_tf, 1);
    if(close1 <= 0.0 || bar1 <= 0 || atr[1] <= 0.0)
    {
        signal.reason = "no bars";
        return(false);
    }

    signal.close    = close1;
    signal.emaSlow  = slow[1];
    signal.emaTrend = trend[1];
    signal.rsi      = rsi[1];
    signal.atr      = atr[1];
    signal.barTime  = bar1;

    if(signal.emaSlow > signal.emaTrend)
        signal.trend = +1;
    else if(signal.emaSlow < signal.emaTrend)
        signal.trend = -1;

    if(signal.trend > 0 && signal.rsi < m_buyLevel)
    {
        signal.dir    = FX_SIGNAL_BUY;
        signal.reason = StringFormat("EMA%d>EMA%d, RSI%d=%.1f<%.1f",
            m_emaSlowPeriod, m_emaTrendPeriod,
            m_rsiPeriod, signal.rsi, m_buyLevel);
    }
    else if(signal.trend < 0 && signal.rsi > m_sellLevel)
    {
        signal.dir    = FX_SIGNAL_SELL;
        signal.reason = StringFormat("EMA%d<EMA%d, RSI%d=%.1f>%.1f",
            m_emaSlowPeriod, m_emaTrendPeriod,
            m_rsiPeriod, signal.rsi, m_sellLevel);
    }
    else
    {
        signal.reason = StringFormat("EMA%d %s EMA%d, RSI%d=%.1f",
            m_emaSlowPeriod,
            (signal.trend > 0 ? ">" :
            (signal.trend < 0 ? "<" : "=")),
            m_emaTrendPeriod, m_rsiPeriod, signal.rsi);
    }

    signal.ready = true;
    return(true);
}

//+------------------------------------------------------------------+
//| Mean-reversion exit for a long position.                          |
//+------------------------------------------------------------------+
bool CSwingSignal::ExitLong(const SSwingSignal &signal) const
{
    return(signal.ready && signal.rsi > m_exitLong);
}

//+------------------------------------------------------------------+
//| Mean-reversion exit for a short position.                         |
//+------------------------------------------------------------------+
bool CSwingSignal::ExitShort(const SSwingSignal &signal) const
{
    return(signal.ready && signal.rsi < m_exitShort);
}

#endif // __FXEA_SIGNAL_MQH__
