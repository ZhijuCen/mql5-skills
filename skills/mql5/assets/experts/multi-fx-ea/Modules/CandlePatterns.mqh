//+------------------------------------------------------------------+
//| CandlePatterns.mqh — price-action histogram for the panel.        |
//|                                                                   |
//| Patterns are deliberately simple, deterministic and mutually      |
//| exclusive (priority order below). They are observability data,    |
//| not an entry filter: the swing signal is trend + RSI pullback.    |
//|                                                                   |
//| Priority: Doji > Engulfing > Hammer / Shooting Star > Inside >    |
//|           Outside > None.                                         |
//+------------------------------------------------------------------+
#ifndef __FXEA_CANDLE_PATTERNS_MQH__
#define __FXEA_CANDLE_PATTERNS_MQH__

#include "Common.mqh"

//+------------------------------------------------------------------+
//| Pattern distribution over a lookback window.                      |
//+------------------------------------------------------------------+
struct SPatternStats
{
    int                  counts[CANDLE_PATTERN_COUNT];
    int                  total;
    int                  bull;
    int                  bear;
    int                  neutral;
    ENUM_CANDLE_PATTERN  last;
    datetime             lastTime;
    bool                 ready;
};

//+------------------------------------------------------------------+
//| Stateless detector / histogram builder.                           |
//+------------------------------------------------------------------+
class CCandlePatterns
{
    private:
        protected:
        public:
        static ENUM_CANDLE_PATTERN  Detect(const MqlRates &bar, const MqlRates &prev);
    static int                  Bias(const ENUM_CANDLE_PATTERN pattern);
    static string               Name(const ENUM_CANDLE_PATTERN pattern);
    static bool                 Analyze(const string symbol,
        const ENUM_TIMEFRAMES timeframe,
        const int lookback,
        SPatternStats &stats);
    static string               DistributionText(const SPatternStats &stats,
        const bool compact);
    static string               LastText(const SPatternStats &stats);
};

//+------------------------------------------------------------------+
//| Classify one closed bar against the previous closed bar.          |
//+------------------------------------------------------------------+
ENUM_CANDLE_PATTERN CCandlePatterns::Detect(const MqlRates &bar,
    const MqlRates &prev)
{
    double range = bar.high - bar.low;
    if(range <= 0.0)
        return(CANDLE_NONE);

    double body   = MathAbs(bar.close - bar.open);
    double upper  = bar.high - MathMax(bar.open, bar.close);
    double lower  = MathMin(bar.open, bar.close) - bar.low;
    double pBody  = MathAbs(prev.close - prev.open);

    //--- 1. Doji: tiny body relative to the whole range
    if(body <= 0.10 * range)
        return(CANDLE_DOJI);

    //--- 2. Engulfing: two-bar reversal, bodies must engulf
    if(pBody > 0.0)
    {
        if(prev.close < prev.open && bar.close > bar.open &&
            bar.close >= prev.open && bar.open <= prev.close)
            return(CANDLE_BULL_ENGULF);
        if(prev.close > prev.open && bar.close < bar.open &&
            bar.close <= prev.open && bar.open >= prev.close)
            return(CANDLE_BEAR_ENGULF);
    }

    //--- 3. Hammer / shooting star: long rejection wick, small body
    if(body > 0.0 && lower >= 2.0 * body && upper <= 0.30 * range)
        return(CANDLE_HAMMER);
    if(body > 0.0 && upper >= 2.0 * body && lower <= 0.30 * range)
        return(CANDLE_SHOOTING_STAR);

    //--- 4. Inside / outside bar (range containment)
    if(bar.high <= prev.high && bar.low >= prev.low)
        return(CANDLE_INSIDE);
    if(bar.high >= prev.high && bar.low <= prev.low)
        return(CANDLE_OUTSIDE);

    return(CANDLE_NONE);
}

//+------------------------------------------------------------------+
//| Directional bias: +1 bullish, -1 bearish, 0 neutral.              |
//+------------------------------------------------------------------+
int CCandlePatterns::Bias(const ENUM_CANDLE_PATTERN pattern)
{
    switch(pattern)
    {
        case CANDLE_HAMMER:
        case CANDLE_BULL_ENGULF:
        return(+1);
        case CANDLE_SHOOTING_STAR:
        case CANDLE_BEAR_ENGULF:
        return(-1);
        default:
        return(0);
    }
}

//+------------------------------------------------------------------+
//| Short, panel-friendly name.                                       |
//+------------------------------------------------------------------+
string CCandlePatterns::Name(const ENUM_CANDLE_PATTERN pattern)
{
    switch(pattern)
    {
        case CANDLE_DOJI:          return("Doji");
        case CANDLE_HAMMER:        return("Hammer");
        case CANDLE_SHOOTING_STAR: return("Star");
        case CANDLE_BULL_ENGULF:   return("BullEng");
        case CANDLE_BEAR_ENGULF:   return("BearEng");
        case CANDLE_INSIDE:        return("Inside");
        case CANDLE_OUTSIDE:       return("Outside");
        default:                   return("None");
    }
}

//+------------------------------------------------------------------+
//| Build the histogram over the last `lookback` CLOSED bars.         |
//| Index 0 is the forming bar and is intentionally excluded.         |
//+------------------------------------------------------------------+
bool CCandlePatterns::Analyze(const string symbol,
    const ENUM_TIMEFRAMES timeframe,
    const int lookback,
    SPatternStats &stats)
{
    ArrayInitialize(stats.counts, 0);
    stats.total   = 0;
    stats.bull    = 0;
    stats.bear    = 0;
    stats.neutral = 0;
    stats.last    = CANDLE_NONE;
    stats.lastTime = 0;
    stats.ready   = false;

    if(lookback < 2)
        return(false);

    MqlRates rates[];
    int copied = CopyRates(symbol, timeframe, 0, lookback + 2, rates);
    if(copied < 4)
        return(false);
    ArraySetAsSeries(rates, true);

    int limit = MathMin(lookback, copied - 2);
    for(int i = 1; i <= limit; i++)
    {
        ENUM_CANDLE_PATTERN p = Detect(rates[i], rates[i + 1]);
        stats.counts[(int)p]++;
        stats.total++;
        int bias = Bias(p);
        if(bias > 0)
            stats.bull++;
        else if(bias < 0)
            stats.bear++;
        else
            stats.neutral++;
    }

    stats.last     = Detect(rates[1], rates[2]);
    stats.lastTime = rates[1].time;
    stats.ready    = (stats.total > 0);
    return(stats.ready);
}

//+------------------------------------------------------------------+
//| Compact histogram text, e.g.                                      |
//|   Doji 6 | Ham 5 | Star 3 | BEng 12 | SEng 11 | In 12 | Out 3 |   |
//|   None 48  (B 22 / S 18)                                          |
//+------------------------------------------------------------------+
string CCandlePatterns::DistributionText(const SPatternStats &stats,
    const bool compact)
{
    if(!stats.ready)
        return("patterns: warming up");

    string text = StringFormat(
        "Doji %d | Ham %d | Star %d | BEng %d | SEng %d | In %d | Out %d | None %d  (B %d / S %d)",
        stats.counts[CANDLE_DOJI],
        stats.counts[CANDLE_HAMMER],
        stats.counts[CANDLE_SHOOTING_STAR],
        stats.counts[CANDLE_BULL_ENGULF],
        stats.counts[CANDLE_BEAR_ENGULF],
        stats.counts[CANDLE_INSIDE],
        stats.counts[CANDLE_OUTSIDE],
        stats.counts[CANDLE_NONE],
        stats.bull,
        stats.bear);

    if(!compact)
    {
        text = StringFormat("Last %d bars @ %s: %s",
            stats.total,
            TimeToString(stats.lastTime, TIME_DATE | TIME_MINUTES),
            text);
    }
    return(text);
}

//+------------------------------------------------------------------+
//| "last: Inside" text for the panel.                                |
//+------------------------------------------------------------------+
string CCandlePatterns::LastText(const SPatternStats &stats)
{
    if(!stats.ready)
        return("last: -");
    return("last: " + Name(stats.last));
}

#endif // __FXEA_CANDLE_PATTERNS_MQH__
