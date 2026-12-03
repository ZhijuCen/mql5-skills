//+------------------------------------------------------------------+
//| Common.mqh — shared types and small helpers for MultiFXEA.         |
//|                                                                   |
//| Kept free of trading/indicator dependencies so every other module |
//| can include it safely.                                            |
//+------------------------------------------------------------------+
#ifndef __FXEA_COMMON_MQH__
#define __FXEA_COMMON_MQH__

#define FXEA_VERSION          "1.00"
#define FXEA_MAX_SYMBOLS      16
#define FXEA_MAX_CURRENCIES   8

//+------------------------------------------------------------------+
//| Direction of the swing signal.                                    |
//+------------------------------------------------------------------+
enum ENUM_FX_SIGNAL
{
    FX_SIGNAL_NONE = 0,   // No signal
    FX_SIGNAL_BUY  = 1,   // Buy / long
    FX_SIGNAL_SELL = -1   // Sell / short
};

//+------------------------------------------------------------------+
//| Mutually exclusive candle patterns tracked by the panel.           |
//| CANDLE_NONE is "no pattern" (ordinary bar), not "unknown".         |
//+------------------------------------------------------------------+
enum ENUM_CANDLE_PATTERN
{
    CANDLE_NONE = 0,
    CANDLE_DOJI,
    CANDLE_HAMMER,
    CANDLE_SHOOTING_STAR,
    CANDLE_BULL_ENGULF,
    CANDLE_BEAR_ENGULF,
    CANDLE_INSIDE,
    CANDLE_OUTSIDE,
    CANDLE_PATTERN_COUNT
};

//+------------------------------------------------------------------+
//| Trim leading/trailing spaces (MQL5 trims in place).               |
//+------------------------------------------------------------------+
string FxTrim(string value)
{
    StringTrimLeft(value);
    StringTrimRight(value);
    return(value);
}

//+------------------------------------------------------------------+
//| Case-insensitive string equality.                                 |
//+------------------------------------------------------------------+
bool FxEqualNoCase(const string a, const string b)
{
    return(StringCompare(a, b, false) == 0);
}

//+------------------------------------------------------------------+
//| Parse a comma-separated symbol list, trimming and de-duplicating.  |
//+------------------------------------------------------------------+
int FxParseSymbolList(const string csv, string &symbols[])
{
    ArrayResize(symbols, 0);
    string parts[];
    int n = StringSplit(csv, (ushort)',', parts);
    if(n <= 0)
        return(0);

    for(int i = 0; i < n; i++)
    {
        string s = FxTrim(parts[i]);
        if(StringLen(s) == 0)
            continue;

        bool seen = false;
        for(int j = 0; j < ArraySize(symbols); j++)
        {
            if(FxEqualNoCase(symbols[j], s))
            {
                seen = true;
                break;
            }
        }
        if(seen)
            continue;

        int k = ArraySize(symbols);
        ArrayResize(symbols, k + 1);
        symbols[k] = s;
    }
    return(ArraySize(symbols));
}

//+------------------------------------------------------------------+
//| Resolve a user-supplied symbol name against the broker's list.     |
//| Handles broker suffixes such as "EURUSD.r" when the input is       |
//| "EURUSD". Exact matches always win; prefix matches are second.     |
//+------------------------------------------------------------------+
bool FxResolveSymbol(const string wanted, string &resolved)
{
    resolved = "";

    if(SymbolSelect(wanted, true) &&
        SymbolInfoDouble(wanted, SYMBOL_BID) > 0.0)
    {
        resolved = wanted;
        return(true);
    }

    int total = SymbolsTotal(false);
    for(int i = 0; i < total; i++)
    {
        string s = SymbolName(i, false);
        if(StringLen(s) < StringLen(wanted))
            continue;
        if(!FxEqualNoCase(StringSubstr(s, 0, StringLen(wanted)), wanted))
            continue;
        if(!SymbolSelect(s, true))
            continue;
        resolved = s;
        return(true);
    }
    return(false);
}

//+------------------------------------------------------------------+
//| Is the symbol a Forex instrument?                                 |
//+------------------------------------------------------------------+
bool FxIsForexSymbol(const string symbol)
{
    ENUM_SYMBOL_CALC_MODE mode =
    (ENUM_SYMBOL_CALC_MODE)SymbolInfoInteger(symbol, SYMBOL_TRADE_CALC_MODE);
    return(mode == SYMBOL_CALC_MODE_FOREX ||
        mode == SYMBOL_CALC_MODE_FOREX_NO_LEVERAGE);
}

//+------------------------------------------------------------------+
//| Points in one pip: 10 for 3/5-digit forex quotes, 1 otherwise.     |
//+------------------------------------------------------------------+
int FxPipPoints(const string symbol)
{
    int digits = (int)SymbolInfoInteger(symbol, SYMBOL_DIGITS);
    return((digits == 3 || digits == 5) ? 10 : 1);
}

//+------------------------------------------------------------------+
//| Server time with a safe fallback.                                 |
//+------------------------------------------------------------------+
datetime FxNow()
{
    datetime t = TimeTradeServer();
    if(t <= 0)
        t = TimeCurrent();
    return(t);
}

//+------------------------------------------------------------------+
//| Human-readable timeframe: PERIOD_H4 -> H4.                        |
//+------------------------------------------------------------------+
string FxTimeframeText(const ENUM_TIMEFRAMES tf)
{
    string s = EnumToString(tf);
    if(StringFind(s, "PERIOD_") == 0)
        s = StringSubstr(s, 7);
    return(s);
}

//+------------------------------------------------------------------+
//| Short signal text.                                                |
//+------------------------------------------------------------------+
string FxSignalText(const ENUM_FX_SIGNAL signal)
{
    switch(signal)
    {
        case FX_SIGNAL_BUY:  return("BUY");
        case FX_SIGNAL_SELL: return("SELL");
        default:             return("--");
    }
}

//+------------------------------------------------------------------+
//| Color of a signal (dark-theme friendly).                          |
//+------------------------------------------------------------------+
color FxSignalColor(const ENUM_FX_SIGNAL signal)
{
    switch(signal)
    {
        case FX_SIGNAL_BUY:  return(C' 90,210,130');
        case FX_SIGNAL_SELL: return(C'240, 95, 95');
        default:             return(C'150,155,165');
    }
}

//+------------------------------------------------------------------+
//| Shorten a label for the fixed-width panel.                        |
//+------------------------------------------------------------------+
string FxShortText(const string text, const int maxChars)
{
    if(maxChars <= 0 || StringLen(text) <= maxChars)
        return(text);
    if(maxChars <= 3)
        return(StringSubstr(text, 0, maxChars));
    return(StringSubstr(text, 0, maxChars - 1) + "~");
}

//+------------------------------------------------------------------+
//| Human-readable duration from seconds.                             |
//+------------------------------------------------------------------+
string FxDuration(const long seconds)
{
    long s = (seconds < 0) ? -seconds : seconds;
    if(s < 60)
        return(IntegerToString((int)s) + "s");
    if(s < 3600)
        return(IntegerToString((int)(s / 60)) + "m");
    if(s < 86400)
        return(IntegerToString((int)(s / 3600)) + "h");
    return(IntegerToString((int)(s / 86400)) + "d");
}

//+------------------------------------------------------------------+
//| Price text with the symbol's own digits.                          |
//+------------------------------------------------------------------+
string FxPriceText(const string symbol, const double price)
{
    int digits = (int)SymbolInfoInteger(symbol, SYMBOL_DIGITS);
    return(DoubleToString(price, digits));
}

//+------------------------------------------------------------------+
//| Rate text with enough significant digits for both 150.12 and      |
//| 0.006267.                                                         |
//+------------------------------------------------------------------+
string FxRateText(const double rate)
{
    if(rate >= 100.0)
        return(DoubleToString(rate, 3));
    if(rate >= 1.0)
        return(DoubleToString(rate, 5));
    if(rate >= 0.01)
        return(DoubleToString(rate, 6));
    return(DoubleToString(rate, 8));
}

#endif // __FXEA_COMMON_MQH__
