//+------------------------------------------------------------------+
//|                                                    MultiFXEA.mq5 |
//|  Multi-symbol FX swing EA — best-practice demonstration.          |
//|                                                                   |
//|  What this project demonstrates                                   |
//|  --------------------------------                                 |
//|  * One magic number, one position per symbol, no grid/martingale. |
//|  * Closed-bar signal evaluation (index 1), decisions on new bars. |
//|  * Account-currency risk budget converted per quote currency.     |
//|  * Same-snapshot bid/ask conversion for the panel.                |
//|  * Economic-calendar blackout with an explicit tester fallback.   |
//|  * Candle-pattern histogram as observability, not as entry logic. |
//|                                                                   |
//|  Default list deliberately covers four FX edge cases:             |
//|    EURUSD — liquid, zero-spread major; USD = profit currency      |
//|    USDJPY — USD = base/margin currency; JPY = profit currency     |
//|    USDCNH — wide-looking spread, higher margin ratio              |
//|    AUDJPY — USD is not in the pair (cross, needs USD pivot)       |
//|                                                                   |
//|  Companion doc: README.md in this folder.                         |
//+------------------------------------------------------------------+
#property copyright "mql5-skills — MultiFXEA example"
#property link      ""
#property version   "1.00"
#property description "Multi-symbol FX swing EA with risk-budget sizing,"
#property description "live FX conversion panel, candle-pattern histogram"
#property description "and economic-calendar blackout."

#include "Modules/Common.mqh"
#include "Modules/Quote.mqh"
#include "Modules/CandlePatterns.mqh"
#include "Modules/Signal.mqh"
#include "Modules/Risk.mqh"
#include "Modules/Calendar.mqh"
#include "Modules/Execution.mqh"
#include "Modules/Panel.mqh"

//--- Calendar resources exported by ExportCalendarForTester-S.mq5.
//--- Live trading ignores them and uses CalendarValueHistory().
#resource "\\Files\\USD_calendar_test_res.bin" as MqlCalendarValue g_usdValues[];
#resource "\\Files\\USD_calendar_events_test_res.bin" as CalendarEventMeta g_usdEvents[];
#resource "\\Files\\EUR_calendar_test_res.bin" as MqlCalendarValue g_eurValues[];
#resource "\\Files\\EUR_calendar_events_test_res.bin" as CalendarEventMeta g_eurEvents[];
#resource "\\Files\\JPY_calendar_test_res.bin" as MqlCalendarValue g_jpyValues[];
#resource "\\Files\\JPY_calendar_events_test_res.bin" as CalendarEventMeta g_jpyEvents[];
#resource "\\Files\\CNY_calendar_test_res.bin" as MqlCalendarValue g_cnyValues[];
#resource "\\Files\\CNY_calendar_events_test_res.bin" as CalendarEventMeta g_cnyEvents[];
#resource "\\Files\\AUD_calendar_test_res.bin" as MqlCalendarValue g_audValues[];
#resource "\\Files\\AUD_calendar_events_test_res.bin" as CalendarEventMeta g_audEvents[];

//+------------------------------------------------------------------+
//| Inputs                                                            |
//+------------------------------------------------------------------+
input group "=== Symbols & timeframe ==="
sinput string             InpSymbolList      = "EURUSD,USDJPY,USDCNH,AUDJPY"; // FX symbols, comma separated
input  ENUM_TIMEFRAMES    InpSignalTF        = PERIOD_H4;  // Signal timeframe

input group "=== Swing signal: RSI pullback in EMA regime ==="
input  int                InpEmaSlow         = 50;         // Slow EMA (regime)
input  int                InpEmaTrend        = 200;        // Trend EMA
input  int                InpRsiPeriod       = 2;          // RSI period
input  double             InpRsiBuyLevel     = 5.0;        // Long when RSI below
input  double             InpRsiSellLevel    = 95.0;       // Short when RSI above
input  double             InpRsiExitLong     = 70.0;       // Close long when RSI above
input  double             InpRsiExitShort    = 30.0;       // Close short when RSI below
input  int                InpAtrPeriod       = 14;         // ATR period

input group "=== Risk & order management ==="
input  double             InpRiskPerStep     = 10.00;      // Risk per volume step, account currency
input  int                InpSteps           = 1;          // Position size in volume steps
input  double             InpRewardRisk      = 0.0;        // TP = R x SL (0 = no fixed TP)
input  int                InpMaxHoldBars     = 12;         // Time stop in signal bars (0 = off)
input  bool               InpUseBreakeven    = true;       // Move SL to breakeven at +1R
input  double             InpBreakevenAtR    = 1.0;        // Breakeven trigger (R)
input  double             InpTrailAtrMult    = 0.0;        // ATR trail after entry (0 = off)
input  double             InpMaxSpreadPctRisk = 10.0;      // Max spread cost, % of risk (0 = off)
input  double             InpMaxMarginPctFree = 30.0;      // Max margin, % of free margin
input  int                InpMaxOpenPositions = 4;         // Max concurrent positions
input  int                InpCooldownBars     = 1;         // Bars to wait after a close
input  int                InpSlippagePoints   = 10;        // Max slippage, points
input  int                InpExecRetries      = 3;         // Requote/price-changed retries
input  long               InpMagic            = 20261203;  // Magic number

input group "=== Economic calendar ==="
input  bool               InpUseNewsFilter   = true;       // Block entries around news
input  ENUM_CALENDAR_EVENT_IMPORTANCE InpMinNewsImportance = CALENDAR_IMPORTANCE_HIGH; // Minimum importance
input  int                InpNewsBeforeMin   = 30;         // Minutes before event
input  int                InpNewsAfterMin    = 30;         // Minutes after event
input  int                InpNewsRefreshMin  = 15;         // Calendar cache refresh, minutes

input group "=== Session & weekend protection ==="
input  bool               InpUseSessionFilter = true;       // Enable Friday/weekend entry filter
input  int                InpFridayCutoffHour = 20;         // Friday: no new entries at/after (server hour, -1=off)
input  int                InpMondayStartHour  = 1;          // Monday: no new entries before (server hour)
input  bool               InpCloseBeforeWeekend = false;    // Close open positions at Friday cutoff

input group "=== Panel ==="
input  bool               InpShowPanel       = true;       // Show dashboard (live only)
input  int                InpPanelX          = 12;         // Panel X
input  int                InpPanelY          = 24;         // Panel Y
input  int                InpPanelWidth      = 1240;       // Panel width, px
input  int                InpPanelFontSize   = 9;          // Panel font size
input  int                InpPatternLookback = 100;        // Candle-pattern histogram bars
input  bool               InpVerboseLog      = false;      // Verbose journal

//+------------------------------------------------------------------+
//| Globals                                                           |
//+------------------------------------------------------------------+
CQuoteBook          g_quotes;
CSwingSignal        g_signals[FXEA_MAX_SYMBOLS];
CRiskManager        g_risk;
CCalendarGate       g_calendar;
CExecution          g_exec;
CPanel              g_panel;

string              g_symbols[];
bool                g_active[FXEA_MAX_SYMBOLS];
SSwingSignal        g_sig[FXEA_MAX_SYMBOLS];
SPatternStats       g_patterns[FXEA_MAX_SYMBOLS];
datetime            g_lastBar[FXEA_MAX_SYMBOLS];
datetime            g_lastExit[FXEA_MAX_SYMBOLS];
bool                g_pendingClose[FXEA_MAX_SYMBOLS];
datetime            g_pendingCloseAt[FXEA_MAX_SYMBOLS];
datetime            g_pendingSince[FXEA_MAX_SYMBOLS];

int                 g_symbolCount = 0;
datetime            g_lastPanel   = 0;
bool                g_panelOn     = false;
bool                g_tester      = false;

//+------------------------------------------------------------------+
//| Forward declarations                                              |
//+------------------------------------------------------------------+
int  SetupSymbols();
void ProcessNewBars();
void ProcessSymbol(const int index);
bool TryOpen(const int index);
void ManagePosition(const int index, const ulong ticket,
    const double openPrice, const double sl, const double tp,
    const long type, const datetime openTime,
    const double volume);
void CloseAtIndex(const int index, const ulong ticket, const string reason);
void RetryPendingCloses();
void UpdatePanel(const bool force);
void BuildConversions(string &lines[]);
string AccountHeader();
void LogConfiguration();
void ReconcilePositions();
bool EntryTimeAllowed(const datetime now);
bool WeekendCloseTime(const datetime now);

//+------------------------------------------------------------------+
//| OnInit                                                            |
//+------------------------------------------------------------------+
int OnInit()
{
    g_tester = (MQLInfoInteger(MQL_TESTER) != 0);

    //--- parameter sanity
    if(InpRiskPerStep <= 0.0 || InpSteps < 1)
    {
        Print("[MultiFXEA] InpRiskPerStep must be > 0 and InpSteps >= 1");
        return(INIT_PARAMETERS_INCORRECT);
    }
    if(InpRsiBuyLevel >= InpRsiSellLevel)
    {
        Print("[MultiFXEA] RSI buy level must be below the sell level");
        return(INIT_PARAMETERS_INCORRECT);
    }
    if(InpMaxOpenPositions < 1)
    {
        Print("[MultiFXEA] InpMaxOpenPositions must be >= 1");
        return(INIT_PARAMETERS_INCORRECT);
    }
    if(InpMagic <= 0)
    {
        Print("[MultiFXEA] InpMagic must be positive");
        return(INIT_PARAMETERS_INCORRECT);
    }
    if(InpEmaSlow < 2 || InpEmaTrend < 2 ||
        InpRsiPeriod < 1 || InpAtrPeriod < 1)
    {
        Print("[MultiFXEA] EMA/RSI/ATR periods are out of range");
        return(INIT_PARAMETERS_INCORRECT);
    }
    if(InpRsiBuyLevel <= 0.0 || InpRsiSellLevel >= 100.0)
    {
        Print("[MultiFXEA] RSI trigger levels must be inside (0, 100)");
        return(INIT_PARAMETERS_INCORRECT);
    }
    if(InpRsiExitLong <= InpRsiBuyLevel || InpRsiExitShort >= InpRsiSellLevel)
    {
        Print("[MultiFXEA] RSI exit levels must sit between the entry levels");
        return(INIT_PARAMETERS_INCORRECT);
    }
    if(InpMaxHoldBars < 0 || InpPatternLookback < 10)
    {
        Print("[MultiFXEA] InpMaxHoldBars/InpPatternLookback are out of range");
        return(INIT_PARAMETERS_INCORRECT);
    }
    if(InpFridayCutoffHour < -1 || InpFridayCutoffHour > 23 ||
       InpMondayStartHour < 0 || InpMondayStartHour > 23)
    {
        Print("[MultiFXEA] session hours are out of range");
        return(INIT_PARAMETERS_INCORRECT);
    }

    //--- symbols
    g_symbolCount = SetupSymbols();
    if(g_symbolCount <= 0)
    {
        PrintFormat("[MultiFXEA] no valid FX symbols in \"%s\"", InpSymbolList);
        return(INIT_FAILED);
    }

    //--- quote snapshot and signal handles
    g_quotes.Init(g_symbols);
    g_quotes.Refresh();

    int activeCount = 0;
    for(int i = 0; i < g_symbolCount; i++)
    {
        g_active[i]    = false;
        g_lastBar[i]   = iTime(g_symbols[i], InpSignalTF, 0);
        g_lastExit[i]  = 0;
        g_pendingClose[i]   = false;
        g_pendingCloseAt[i] = 0;
        g_pendingSince[i]   = 0;

        SFxQuote q;
        if(!g_quotes.Get(i, q))
            PrintFormat("[MultiFXEA] %s has no quote yet (will retry)", g_symbols[i]);

        g_active[i] = g_signals[i].Init(g_symbols[i], InpSignalTF,
            InpEmaSlow, InpEmaTrend,
            InpRsiPeriod, InpAtrPeriod,
            InpRsiBuyLevel, InpRsiSellLevel,
            InpRsiExitLong, InpRsiExitShort);
        if(g_active[i])
            activeCount++;
    }

    if(activeCount <= 0)
    {
        Print("[MultiFXEA] no symbol could initialize indicator handles");
        for(int i = 0; i < g_symbolCount; i++)
            g_signals[i].Release();
        return(INIT_FAILED);
    }

    //--- risk, calendar, execution
    g_risk.Init(&g_quotes, InpRiskPerStep, InpSteps,
        InpMaxSpreadPctRisk, InpMaxMarginPctFree, InpRewardRisk);

    g_calendar.Configure(InpUseNewsFilter, (int)InpMinNewsImportance,
        InpNewsBeforeMin, InpNewsAfterMin,
        InpNewsRefreshMin);
    g_calendar.Init(g_symbols);
    if(g_tester && InpUseNewsFilter)
    {
        //--- functions run only in the tester; live uses CalendarValueHistory
        g_calendar.LoadBinary("USD", g_usdValues, g_usdEvents);
        g_calendar.LoadBinary("EUR", g_eurValues, g_eurEvents);
        g_calendar.LoadBinary("JPY", g_jpyValues, g_jpyEvents);
        g_calendar.LoadBinary("CNY", g_cnyValues, g_cnyEvents);
        g_calendar.LoadBinary("AUD", g_audValues, g_audEvents);
        g_calendar.FinalizeEmbedded();
    }
    else if(!g_tester && InpUseNewsFilter)
        g_calendar.Refresh(true);

    g_exec.Init(InpMagic, InpSlippagePoints, InpExecRetries);
    ReconcilePositions();

    //--- dashboard (live only; the tester runs headless and fast)
    if(InpShowPanel && !g_tester)
    {
        g_panelOn = g_panel.Create(InpPanelX, InpPanelY,
            MathMax(1100, InpPanelWidth),
            InpPanelFontSize, "MFX_PANEL_");
    }

    if(!g_tester)
        EventSetTimer(1);

    LogConfiguration();

    if(!TerminalInfoInteger(TERMINAL_TRADE_ALLOWED) && !g_tester)
        Print("[MultiFXEA] WARNING: terminal trading is disabled (AutoTrading off)");

    return(INIT_SUCCEEDED);
}

//+------------------------------------------------------------------+
//| OnDeinit                                                          |
//+------------------------------------------------------------------+
void OnDeinit(const int reason)
{
    EventKillTimer();

    for(int i = 0; i < g_symbolCount; i++)
        g_signals[i].Release();

    g_panel.Destroy();
    PrintFormat("[MultiFXEA] stopped (reason=%d)", reason);
}

//+------------------------------------------------------------------+
//| OnTick — runs on chart-symbol ticks only. OnTimer covers the      |
//| other symbols in live trading; ProcessNewBars is idempotent.       |
//+------------------------------------------------------------------+
void OnTick()
{
    if(g_symbolCount <= 0)
        return;

    RetryPendingCloses();
    ProcessNewBars();

    if(g_panelOn && !g_tester)
    {
        datetime now = FxNow();
        if(now != g_lastPanel)
        {
            g_quotes.Refresh();
            UpdatePanel(true);
        }
    }
}

//+------------------------------------------------------------------+
//| OnTimer — live only.                                             |
//+------------------------------------------------------------------+
void OnTimer()
{
    if(g_tester || g_symbolCount <= 0)
        return;

    g_quotes.Refresh();
    g_calendar.Refresh(false);
    RetryPendingCloses();
    ProcessNewBars();

    if(g_panelOn)
        UpdatePanel(true);
}

//+------------------------------------------------------------------+
//| Panel clicks: symbol -> new chart, [D]/[L] -> theme, [-]/[+] ->  |
//| collapse.                                                         |
//+------------------------------------------------------------------+
void OnChartEvent(const int id, const long &lparam, const double &dparam,
                  const string &sparam)
{
    if(id != CHARTEVENT_OBJECT_CLICK || !g_panelOn || g_tester)
        return;

    string symbol = "";
    if(!g_panel.HandleClick(sparam, symbol))
        return;

    if(StringLen(symbol) > 0)
    {
        long chart = ChartOpen(symbol, InpSignalTF);
        if(chart == 0)
            PrintFormat("[MultiFXEA] ChartOpen(%s,%s) failed: %d",
                        symbol, FxTimeframeText(InpSignalTF), GetLastError());
    }

    g_quotes.Refresh();
    UpdatePanel(true);
    ChartRedraw(0);
}

//+------------------------------------------------------------------+
//| Parse, resolve and de-duplicate the requested symbol list.        |
//+------------------------------------------------------------------+
int SetupSymbols()
{
    string requested[];
    int n = FxParseSymbolList(InpSymbolList, requested);
    if(n <= 0)
        return(0);

    ArrayResize(g_symbols, 0);
    for(int i = 0; i < n; i++)
    {
        string resolved = "";
        if(!FxResolveSymbol(requested[i], resolved))
        {
            PrintFormat("[MultiFXEA] symbol \"%s\" not found at this broker", requested[i]);
            continue;
        }

        bool duplicate = false;
        for(int j = 0; j < ArraySize(g_symbols); j++)
        {
            if(FxEqualNoCase(g_symbols[j], resolved))
            {
                duplicate = true;
                break;
            }
        }
        if(duplicate)
            continue;

        if(ArraySize(g_symbols) >= FXEA_MAX_SYMBOLS)
        {
            PrintFormat("[MultiFXEA] symbol limit %d reached; ignoring %s",
                FXEA_MAX_SYMBOLS, resolved);
            break;
        }

        int k = ArraySize(g_symbols);
        ArrayResize(g_symbols, k + 1);
        g_symbols[k] = resolved;

        if(!FxIsForexSymbol(resolved))
            PrintFormat("[MultiFXEA] note: %s is not a Forex-calculated symbol", resolved);
    }
    return(ArraySize(g_symbols));
}

//+------------------------------------------------------------------+
//| Process every symbol whose signal bar has just closed.            |
//+------------------------------------------------------------------+
void ProcessNewBars()
{
    bool anyNew = false;

    for(int i = 0; i < g_symbolCount; i++)
    {
        if(!g_active[i])
            continue;
        datetime bt = iTime(g_symbols[i], InpSignalTF, 0);
        if(bt <= 0)
            continue;

        if(g_lastBar[i] == 0)
        {
            //--- first sighting: record the current bar, do not trade it
            g_lastBar[i] = bt;
            continue;
        }
        if(bt != g_lastBar[i])
            anyNew = true;
    }

    if(!anyNew)
        return;

    //--- one snapshot for all symbols in this bar batch
    g_quotes.Refresh();

    for(int i = 0; i < g_symbolCount; i++)
    {
        if(!g_active[i])
            continue;
        datetime bt = iTime(g_symbols[i], InpSignalTF, 0);
        if(bt <= 0 || bt == g_lastBar[i])
            continue;

        g_lastBar[i] = bt;
        ProcessSymbol(i);
    }
}

//+------------------------------------------------------------------+
//| One symbol: refresh signal/histogram, then manage or enter.       |
//+------------------------------------------------------------------+
void ProcessSymbol(const int index)
{
    const string symbol = g_symbols[index];

    g_signals[index].Update(g_sig[index]);
    CCandlePatterns::Analyze(symbol, InpSignalTF, InpPatternLookback,
        g_patterns[index]);

    ulong    ticket = 0;
    double   openPrice = 0.0, sl = 0.0, tp = 0.0, volume = 0.0;
    long     type = -1;
    datetime openTime = 0;

    if(g_exec.GetPosition(symbol, ticket, openPrice, sl, tp, type, openTime, volume))
    {
        ManagePosition(index, ticket, openPrice, sl, tp, type, openTime, volume);
        return;
    }

    if(!g_sig[index].ready || g_sig[index].dir == FX_SIGNAL_NONE)
        return;

    TryOpen(index);
}

//+------------------------------------------------------------------+
//| Entry gate + bracket + market order.                              |
//+------------------------------------------------------------------+
bool TryOpen(const int index)
{
    const string symbol = g_symbols[index];
    datetime now = FxNow();

    if(!EntryTimeAllowed(now))
    {
        if(InpVerboseLog)
            PrintFormat("[MultiFXEA] %s entry skipped: session/weekend filter", symbol);
        return(false);
    }

    if(g_calendar.IsBlocked(symbol, now))
    {
        if(InpVerboseLog)
            PrintFormat("[MultiFXEA] %s entry skipped: news blackout (%s)",
                symbol, g_calendar.Status(symbol, now));
        return(false);
    }

    if(g_exec.CountAll() >= InpMaxOpenPositions)
        return(false);

    //--- hard rule: one position per symbol (the management path is per-symbol)
    if(g_exec.CountSymbol(symbol) > 0)
        return(false);

    if(InpCooldownBars > 0 && g_lastExit[index] > 0)
    {
        int barsSince = iBarShift(symbol, InpSignalTF, g_lastExit[index], false);
        if(barsSince >= 0 && barsSince < InpCooldownBars)
            return(false);
    }

    SFxQuote q;
    if(!g_quotes.GetBySymbol(symbol, q))
    {
        if(InpVerboseLog)
            PrintFormat("[MultiFXEA] %s entry skipped: no quote", symbol);
        return(false);
    }

    SBracket bracket;
    if(!g_risk.Build(symbol, g_sig[index].dir, bracket, true))
    {
        if(InpVerboseLog)
            PrintFormat("[MultiFXEA] %s bracket failed: %s", symbol, bracket.error);
        return(false);
    }
    if(!bracket.tradeable)
    {
        if(InpVerboseLog)
            PrintFormat("[MultiFXEA] %s not tradeable: %s", symbol, bracket.error);
        return(false);
    }

    if(InpVerboseLog)
        PrintFormat("[MultiFXEA] %s %s: SL=%.0fpt lots=%.2f risk=%.2f spread=%.2f",
            symbol, FxSignalText(g_sig[index].dir),
            bracket.slPoints, bracket.lots, bracket.riskMoney,
            bracket.spreadCost);

    string comment = StringFormat("MultiFXEA %s RSI%.1f",
        FxSignalText(g_sig[index].dir),
        g_sig[index].rsi);
    return(g_exec.Open(q, g_sig[index].dir, bracket.lots,
        bracket.sl, bracket.tp, comment));
}

//+------------------------------------------------------------------+
//| Exit / stop management on a closed bar.                           |
//+------------------------------------------------------------------+
void ManagePosition(const int index, const ulong ticket,
    const double openPrice, const double sl, const double tp,
    const long type, const datetime openTime,
    const double volume)
{
    const string symbol = g_symbols[index];
    const bool isLong = (type == POSITION_TYPE_BUY);

    //--- 0. optional Friday close to avoid the weekend gap
    if(InpCloseBeforeWeekend && WeekendCloseTime(FxNow()))
    {
        CloseAtIndex(index, ticket, "weekend close");
        return;
    }

    //--- 1. mean-reversion exit
    if(g_sig[index].ready)
    {
        if((isLong && g_signals[index].ExitLong(g_sig[index])) ||
            (!isLong && g_signals[index].ExitShort(g_sig[index])))
        {
            CloseAtIndex(index, ticket, "RSI exit");
            return;
        }
    }

    //--- 2. time stop
    if(InpMaxHoldBars > 0 && openTime > 0)
    {
        int barsHeld = iBarShift(symbol, InpSignalTF, openTime, false);
        if(barsHeld >= InpMaxHoldBars)
        {
            CloseAtIndex(index, ticket, "time stop");
            return;
        }
    }

    //--- 3. breakeven / ATR trail (modify only when it improves the stop)
    if(!g_sig[index].ready)
        return;

    SFxQuote q;
    if(!g_quotes.GetBySymbol(symbol, q))
        return;

    double point = q.point;
    double stops = MathMax(1.0,
                           (double)MathMax(q.stopsLevel, q.freezeLevel));
    double newSL = sl;

    if(InpUseBreakeven && InpBreakevenAtR > 0.0 && sl > 0.0)
    {
        double riskDist = (isLong ? openPrice - sl : sl - openPrice);
        if(riskDist > 0.0)
        {
            double rMultiple = (isLong ? (q.bid - openPrice) / riskDist
                : (openPrice - q.ask) / riskDist);
            if(rMultiple >= InpBreakevenAtR)
            {
                if(isLong && openPrice > newSL)
                    newSL = openPrice;
                if(!isLong && (newSL <= 0.0 || openPrice < newSL))
                    newSL = openPrice;
            }
        }
    }

    if(InpTrailAtrMult > 0.0 && g_sig[index].atr > 0.0)
    {
        double trail = (isLong
            ? g_sig[index].close - InpTrailAtrMult * g_sig[index].atr
            : g_sig[index].close + InpTrailAtrMult * g_sig[index].atr);
        if(isLong && trail > newSL)
            newSL = trail;
        if(!isLong && (newSL <= 0.0 || trail < newSL))
            newSL = trail;
    }

    if(newSL <= 0.0)
        return;

    newSL = NormalizeDouble(newSL, q.digits);

    //--- never let a trailing/breakeven stop cross an existing take-profit
    if(tp > 0.0)
    {
        if(isLong && newSL >= tp - point * 0.5)
            return;
        if(!isLong && newSL <= tp + point * 0.5)
            return;
    }

    bool stopValid = (isLong ? (q.bid - newSL) >= stops * point
        : (newSL - q.ask) >= stops * point);
    if(!stopValid)
        return;
    if(MathAbs(newSL - sl) <= point * 0.5)
        return;

    if(g_exec.Modify(ticket, newSL, tp))
    {
        if(InpVerboseLog)
            PrintFormat("[MultiFXEA] %s SL moved %.5f -> %.5f",
                symbol, sl, newSL);
    }
}

//+------------------------------------------------------------------+
//| Close and start the per-symbol cooldown.                          |
//+------------------------------------------------------------------+
void CloseAtIndex(const int index, const ulong ticket, const string reason)
{
    if(g_exec.CloseTicket(ticket, reason))
    {
        g_lastExit[index]     = FxNow();
        g_pendingClose[index] = false;
        g_pendingSince[index] = 0;
        return;
    }

    //--- A market that is briefly closed at the 00:00 server break must
    //--- not strand a position on an exit signal. Queue a throttled retry.
    if(g_exec.LastRetcode() == TRADE_RETCODE_MARKET_CLOSED)
    {
        if(!g_pendingClose[index])
                g_pendingSince[index] = FxNow();
        g_pendingClose[index]   = true;
        g_pendingCloseAt[index] = FxNow();
        PrintFormat("[MultiFXEA] %s close deferred: market closed (retry queued)",
                    g_symbols[index]);
    }
}

//+------------------------------------------------------------------+
//| Retry deferred closes, at most once per minute per symbol.        |
//+------------------------------------------------------------------+
void RetryPendingCloses()
{
    datetime now = FxNow();
    for(int i = 0; i < g_symbolCount; i++)
    {
        if(!g_pendingClose[i])
                continue;

        ulong    ticket = 0;
        double   openPrice = 0.0, sl = 0.0, tp = 0.0, volume = 0.0;
        long     type = -1;
        datetime openTime = 0;
        if(!g_exec.GetPosition(g_symbols[i], ticket, openPrice, sl, tp,
                               type, openTime, volume))
        {
            g_pendingClose[i] = false;   // closed by SL/TP or manually
            continue;
        }

        //--- retry every minute across the daily break; once the closure
        //--- has lasted an hour (weekend/holiday), back off to 15 minutes
        long delay = ((now - g_pendingSince[i]) > 3600 ? 900 : 60);
        if(now - g_pendingCloseAt[i] < delay)
                continue;
        g_pendingCloseAt[i] = now;

        if(g_exec.CloseTicket(ticket, "deferred exit", true))
        {
            g_lastExit[i]     = now;
            g_pendingClose[i] = false;
            g_pendingSince[i] = 0;
        }
    }
}

//+------------------------------------------------------------------+
//| Panel data assembly.                                              |
//+------------------------------------------------------------------+
void UpdatePanel(const bool force)
{
    if(!g_panelOn)
        return;

    datetime now = FxNow();
    if(!force && now == g_lastPanel)
        return;
    g_lastPanel = now;

    string accCcy = g_quotes.AccountCurrency();
    int    rowCount = g_symbolCount;

    SPanelRow rows[];
    ArrayResize(rows, rowCount);

    for(int i = 0; i < rowCount; i++)
    {
        const string symbol = g_symbols[i];
        SFxQuote q;
        bool hasQuote = g_quotes.Get(i, q);

        rows[i].symbol = symbol;
        rows[i].bid    = (hasQuote ? FxPriceText(symbol, q.bid) : "n/a");
        rows[i].ask    = (hasQuote ? FxPriceText(symbol, q.ask) : "n/a");
        rows[i].spread = (hasQuote ? StringFormat("%d pt", q.spreadPoints) : "-");
        rows[i].signalColor = FxSignalColor(FX_SIGNAL_NONE);

        //--- signal / trend / indicator columns
        if(g_sig[i].ready)
        {
            rows[i].trend = (g_sig[i].trend > 0 ? "UP" :
                (g_sig[i].trend < 0 ? "DOWN" : "--"));
            rows[i].rsi   = DoubleToString(g_sig[i].rsi, 1);
            rows[i].atr   = (hasQuote
                ? DoubleToString(g_sig[i].atr /
                (q.point * FxPipPoints(symbol)), 1)
                : "-");
        }
        else
        {
            rows[i].trend = "--";
            rows[i].rsi   = "-";
            rows[i].atr   = "-";
        }

        //--- position overrides signal column; otherwise show live signal
        ulong    ticket = 0;
        double   openPrice = 0.0, sl = 0.0, tp = 0.0, volume = 0.0;
        long     type = -1;
        datetime openTime = 0;
        bool hasPosition = g_exec.GetPosition(symbol, ticket, openPrice, sl, tp,
            type, openTime, volume);

        if(hasPosition)
        {
            bool isLong = (type == POSITION_TYPE_BUY);
            rows[i].signal      = (isLong ? "LONG" : "SHORT");
            rows[i].signalColor = (isLong ? FxSignalColor(FX_SIGNAL_BUY)
                : FxSignalColor(FX_SIGNAL_SELL));
            rows[i].lots = DoubleToString(volume, 2);
            if(sl > 0.0 && hasQuote)
            {
                rows[i].slPts = StringFormat("%.0f",
                    MathAbs(openPrice - sl) / q.point);
                double riskNow = MathAbs(openPrice - sl) *
                    g_risk.PointValueForLots(symbol, volume);
                rows[i].riskMoney = StringFormat("%.2f", riskNow);
            }
            else
            {
                rows[i].slPts = "none";
                rows[i].riskMoney = "0.00";
            }
        }
        else
        {
            rows[i].signal      = (g_sig[i].ready ? FxSignalText(g_sig[i].dir) : "--");
            rows[i].signalColor = FxSignalColor(g_sig[i].dir);

            rows[i].slPts = "-";
            rows[i].lots = "-";
            rows[i].riskMoney = "-";

            SBracket preview;
            if(g_risk.Preview(symbol, preview) && preview.valid)
            {
                rows[i].slPts = StringFormat("%.0f", preview.slPoints);
                rows[i].lots  = DoubleToString(preview.lots, 2);
                rows[i].riskMoney = StringFormat("%.2f", preview.riskMoney);
            }
        }

        //--- per-volume-step risk -> points (the documented conversion)
        double stepPoints = g_risk.StopPointsPerStep(symbol);
        rows[i].riskAtMin = (stepPoints > 0.0
            ? StringFormat("%.2f%s=%dp", InpRiskPerStep, accCcy,
            (int)stepPoints)
            : "n/a");

        rows[i].patterns = CCandlePatterns::DistributionText(g_patterns[i], true) +
        "   " + CCandlePatterns::LastText(g_patterns[i]);
        rows[i].news = g_calendar.Status(symbol, now);
        rows[i].newsTooltip = g_calendar.StatusTooltip(symbol, now);
    }

    string conversions[];
    BuildConversions(conversions);

    string title = StringFormat("MultiFXEA v%s  |  multi-symbol swing dashboard",
        FXEA_VERSION);
    string header = AccountHeader();
    g_panel.Render(rows, conversions, title, header);
}

//+------------------------------------------------------------------+
//| Unique currency conversions at the same snapshot bid/ask.         |
//+------------------------------------------------------------------+
void BuildConversions(string &lines[])
{
    ArrayResize(lines, 0);

    string acc = g_quotes.AccountCurrency();
    if(StringLen(acc) == 0)
        return;

    string currencies[];
    for(int i = 0; i < g_quotes.Count(); i++)
    {
        SFxQuote q;
        if(!g_quotes.Get(i, q))
            continue;

        string ccy[2] = { q.baseCcy, q.profitCcy };
        for(int c = 0; c < 2; c++)
        {
            if(StringLen(ccy[c]) == 0 || ccy[c] == acc)
                continue;
            bool seen = false;
            for(int j = 0; j < ArraySize(currencies); j++)
            {
                if(currencies[j] == ccy[c])
                {
                    seen = true;
                    break;
                }
            }
            if(seen)
                continue;
            if(ArraySize(currencies) >= 6)
                continue;
            int k = ArraySize(currencies);
            ArrayResize(currencies, k + 1);
            currencies[k] = ccy[c];
        }
    }

    for(int i = 0; i < ArraySize(currencies); i++)
    {
        string fwd = "", rev = "";
        if(!g_quotes.RateText(currencies[i], acc, fwd, rev))
            continue;
        int k = ArraySize(lines);
        ArrayResize(lines, k + 1);
        lines[k] = StringFormat("1 %s = %s %s      |      1 %s = %s %s",
            currencies[i], fwd, acc,
            acc, rev, currencies[i]);
    }

    if(ArraySize(lines) == 0)
    {
        ArrayResize(lines, 1);
        lines[0] = StringFormat("account currency %s — no cross-currency conversion needed", acc);
    }
}

//+------------------------------------------------------------------+
//| Account summary line under the panel title.                       |
//+------------------------------------------------------------------+
string AccountHeader()
{
    return(StringFormat(
        "Acct %s  bal %.2f  eq %.2f  lev 1:%d   |   %s   |   pos %d/%d   |   %s   |   snap %s",
        AccountInfoString(ACCOUNT_CURRENCY),
        AccountInfoDouble(ACCOUNT_BALANCE),
        AccountInfoDouble(ACCOUNT_EQUITY),
        (int)AccountInfoInteger(ACCOUNT_LEVERAGE),
        FxTimeframeText(InpSignalTF),
        g_exec.CountAll(),
        InpMaxOpenPositions,
        g_calendar.HeaderStatus(),
        TimeToString(g_quotes.SnapshotTime(), TIME_DATE | TIME_MINUTES)));
}

//+------------------------------------------------------------------+
//| Adopt/restart reconciliation: log every position owned by magic.  |
//+------------------------------------------------------------------+
void ReconcilePositions()
{
    int total = 0, adopted = 0, orphan = 0;

    for(int i = 0; i < PositionsTotal(); i++)
    {
        ulong ticket = PositionGetTicket(i);
        if(ticket == 0)
            continue;
        if((long)PositionGetInteger(POSITION_MAGIC) != InpMagic)
            continue;

        total++;
        string symbol = PositionGetString(POSITION_SYMBOL);

        bool configured = false;
        for(int s = 0; s < g_symbolCount; s++)
        {
            if(g_symbols[s] == symbol)
            {
                configured = true;
                break;
            }
        }
        if(!configured)
        {
            orphan++;
            PrintFormat("[MultiFXEA] restart: orphan #%I64u %s is not in "
                        "InpSymbolList; it will not be managed by this run",
                        ticket, symbol);
            continue;
        }

        adopted++;
        PrintFormat("[MultiFXEA] restart: adopted #%I64u %s vol=%.2f "
                    "type=%s open=%.5f SL=%.5f TP=%.5f",
                    ticket, symbol,
                    PositionGetDouble(POSITION_VOLUME),
                    (PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY
                     ? "BUY" : "SELL"),
                    PositionGetDouble(POSITION_PRICE_OPEN),
                    PositionGetDouble(POSITION_SL),
                    PositionGetDouble(POSITION_TP));
    }

    if(total > 0)
        PrintFormat("[MultiFXEA] restart reconciliation: %d magic position(s), "
                    "%d adopted, %d orphan", total, adopted, orphan);
}

//+------------------------------------------------------------------+
//| Session filter: server-time Friday cutoff / weekend / Monday open.|
//+------------------------------------------------------------------+
bool EntryTimeAllowed(const datetime now)
{
    if(!InpUseSessionFilter)
        return(true);

    MqlDateTime dt;
    TimeToStruct(now, dt);
    const int dow  = dt.day_of_week;   // 0 Sun ... 6 Sat
    const int hour = dt.hour;

    if(dow == 6 || dow == 0)
        return(false);                 // weekend
    if(dow == 5 && InpFridayCutoffHour >= 0 && hour >= InpFridayCutoffHour)
        return(false);                 // Friday cutoff
    if(dow == 1 && hour < InpMondayStartHour)
        return(false);                 // let the Monday gap settle
    return(true);
}

//+------------------------------------------------------------------+
//| Is it time to flatten before the weekend?                         |
//+------------------------------------------------------------------+
bool WeekendCloseTime(const datetime now)
{
    if(!InpUseSessionFilter || InpFridayCutoffHour < 0)
        return(false);

    MqlDateTime dt;
    TimeToStruct(now, dt);
    return(dt.day_of_week == 5 && dt.hour >= InpFridayCutoffHour);
}

//+------------------------------------------------------------------+
//| Startup configuration card.                                       |
//+------------------------------------------------------------------+
void LogConfiguration()
{
    if(MQLInfoInteger(MQL_OPTIMIZATION))
            return;   // one line per pass would flood the optimization journal

    PrintFormat("[MultiFXEA] v%s start | acct=%s balance=%.2f leverage=1:%d tester=%s",
        FXEA_VERSION,
        AccountInfoString(ACCOUNT_CURRENCY),
        AccountInfoDouble(ACCOUNT_BALANCE),
        (int)AccountInfoInteger(ACCOUNT_LEVERAGE),
        (g_tester ? "yes" : "no"));
    PrintFormat("[MultiFXEA] TF=%s symbols=%d steps=%d risk=%.2f %s/step total=%.2f maxPos=%d",
        FxTimeframeText(InpSignalTF), g_symbolCount, InpSteps,
        InpRiskPerStep, AccountInfoString(ACCOUNT_CURRENCY),
        InpRiskPerStep * InpSteps, InpMaxOpenPositions);
    PrintFormat("[MultiFXEA] session filter=%s FriCutoff=%d MonStart=%d closeBeforeWknd=%s",
        (InpUseSessionFilter ? "on" : "off"), InpFridayCutoffHour,
        InpMondayStartHour, (InpCloseBeforeWeekend ? "yes" : "no"));
    double balance = AccountInfoDouble(ACCOUNT_BALANCE);
    if(balance > 0.0 && InpRiskPerStep * InpSteps > balance * 0.02)
        PrintFormat("[MultiFXEA] WARNING: total risk %.2f is > 2%% of balance %.2f",
                    InpRiskPerStep * InpSteps, balance);

    for(int i = 0; i < g_symbolCount; i++)
    {
        SFxQuote q;
        if(g_quotes.Get(i, q))
            PrintFormat("[MultiFXEA]   %-10s %s/%s  bid=%.5f ask=%.5f spread=%dpt minLot=%.2f step=%.2f",
                g_symbols[i], q.baseCcy, q.profitCcy, q.bid, q.ask,
                q.spreadPoints, q.volumeMin, q.volumeStep);
        else
            PrintFormat("[MultiFXEA]   %-10s no quote at init", g_symbols[i]);
    }
}

//+------------------------------------------------------------------+
//| Custom optimization criterion: reward PF, penalise drawdown.      |
//+------------------------------------------------------------------+
double OnTester()
{
    if(!MQLInfoInteger(MQL_TESTER))
        return(0.0);

    double trades = TesterStatistics(STAT_TRADES);
    if(trades < 30.0)
        return(0.0);

    double profit = TesterStatistics(STAT_PROFIT);
    if(profit <= 0.0)
        return(0.0);

    double pf = TesterStatistics(STAT_PROFIT_FACTOR);
    double dd = TesterStatistics(STAT_EQUITY_DDREL_PERCENT);
    if(dd <= 0.0)
        dd = 1.0;

    return(pf * MathMin(1.0, 20.0 / dd));
}
//+------------------------------------------------------------------+
