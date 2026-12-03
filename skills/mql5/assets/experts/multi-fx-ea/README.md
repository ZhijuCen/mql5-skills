# MultiFXEA — multi-symbol FX swing EA

A deliberately small, readable MetaTrader 5 Expert Advisor that demonstrates
how a multi-symbol FX robot should be assembled: risk expressed in account
currency, same-snapshot bid/ask conversion, a live dashboard, candle-pattern
observability, and an economic-calendar blackout.

It is a **teaching/reference project**, not a profit promise. The strategy is
kept intentionally simple and swing-oriented.

| | |
|---|---|
| Platform | MetaTrader 5, MQL5 |
| Timeframe | H4 (configurable) |
| Default symbols | `EURUSD,USDJPY,USDCNH,AUDJPY` |
| Risk model | **10.00 account-currency risk per `SYMBOL_VOLUME_STEP`**, 1 step by default (`InpRiskPerStep`, `InpSteps`) |
| Position sizing | `lots = InpSteps × volumeStep`; `SL points = InpRiskPerStep / (pointValue × volumeStep)` |
| Calendar | live `CalendarValueHistory()` gate, 30 min before/after high-impact events |
| Dashboard | per-symbol signal, spread, RSI/ATR, risk conversion, pattern histogram, news |
| Compile status | 0 errors, 0 warnings (MetaEditor 64-bit) |

---

## 1. Why this project exists

Most multi-symbol EA examples fail on one of these details:

1. **Money vs points.** A 10 USD stop is not “10 pips”. It depends on the
   contract size, the point size, the profit currency and the account currency.
2. **Quote-currency conversion.** `USDJPY` profits in JPY, `USDCNH` in CNH,
   `AUDJPY` in JPY. Sizing without converting the profit currency is wrong by
   two orders of magnitude.
3. **Live conversion consistency.** If the panel reads EURUSD at 10:00:00.100
   and USDJPY at 10:00:00.900, the displayed cross-rates are internally
   inconsistent. This project takes one snapshot timestamp and one bid/ask set
   per refresh.
4. **Tester reality.** The strategy tester has no internet, so the economic
   calendar is empty there. The EA detects this, logs it, and fails **open**
   instead of silently pretending to filter news.
5. **Broker instruments.** `USDCNH` often shows a spread of 40–100 *points*
   while being only a few *pips*. Filters must compare spread **cost** to the
   risk budget, not raw point counts.

Every module below addresses one of these points.

---

## 2. Project layout

```
multi-fx-ea/
├── README.md                       ← this file
├── MultiFXEA.mq5                   ← inputs, OnInit/OnTick/OnTimer, orchestration
├── Modules/
│   ├── Common.mqh                  ← enums, symbol parsing/resolution, formatting
│   ├── Quote.mqh                   ← snapshot, side-aware FX conversion, spread/margin
│   ├── Risk.mqh                    ← account-currency point value, SL, lots, gates
│   ├── Signal.mqh                  ← EMA regime + RSI pullback on closed bars
│   ├── CandlePatterns.mqh          ← mutually exclusive pattern histogram
│   ├── Calendar.mqh                ← cached high-impact news blackout
│   ├── Execution.mqh               ← CTrade wrapper with retcode checks
│   └── Panel.mqh                   ← chart-object dashboard
├── Tools/
│   ├── analyze_quotes.py           ← offline H4 reference implementation
│   ├── build_calendar_bins.py      ← regenerate the embedded calendar binaries
│   ├── install_calendar.py         ← copy them to MQL5/Files before compile
│   └── quotes-report.md            ← generated from `.agents/quotes/`
├── Data/
│   ├── README.md                   ← provenance, export recipe, caveats
│   └── <CCY>_calendar*_test_res.bin← MqlCalendarValue + CalendarEventMeta
└── Tester/
    └── MultiFXEA.EURUSD.H4.ini     ← reproducible Strategy Tester card
```

The EA uses `#include "Modules/..."`, so the folder can be copied under
`MQL5/Experts/multi-fx-ea/`. The embedded calendar binaries are resolved by
MetaEditor under `MQL5/Files/`; run `Tools/install_calendar.py` once before
compiling. The default tester INI expects `MultiFXEA.ex5` at the root
of `MQL5/Experts/`.

---

## 3. Quick start

```bash
# 0. Copy the embedded tester calendar to MQL5/Files (once, before compile)
uv run python skills/mql5/assets/experts/multi-fx-ea/Tools/install_calendar.py

# 1. Compile in place (MetaEditor via Wine)
uv run python skills/mql5/scripts/mql5_helper.py compile \
  skills/mql5/assets/experts/multi-fx-ea/MultiFXEA.mq5

# 2. Deploy the .ex5 to the terminal
uv run python skills/mql5/scripts/mql5_helper.py deploy \
  skills/mql5/assets/experts/multi-fx-ea/MultiFXEA.mq5

# 3. Optional: reproduce the example backtest
uv run python skills/mql5/scripts/mql5_helper.py tester \
  skills/mql5/assets/experts/multi-fx-ea/Tester/MultiFXEA.EURUSD.H4.ini \
  -o /tmp/mfx-backtest
```

Live use:

1. Open an H4 chart of any symbol (the chart symbol is irrelevant; the EA trades
   the `InpSymbolList`).
2. Attach `MultiFXEA` and enable **AutoTrading**.
3. Symbols are added to Market Watch automatically; missing symbols are logged
   and skipped.
4. The dashboard appears in the top-left corner (live terminal only).

> **Broker suffixes:** if your broker quotes `EURUSD.r`, keep `InpSymbolList`
> as `EURUSD` — `FxResolveSymbol()` first tries the exact name, then a
> case-insensitive prefix match. If several prefixed symbols exist, use the
> full broker name in the list.

---

## 4. Default symbol list — four deliberate edge cases

| Symbol | Edge case | What it exercises |
|---|---|---|
| `EURUSD` | Liquid major, tight/zero spread, **USD = profit currency** | Baseline: 1 point = 1 USD per lot; no conversion needed for a USD account |
| `USDJPY` | **USD = base/margin currency**, **JPY = profit currency** | JPY→USD conversion; 3-digit point size; margin in USD |
| `USDCNH` | Wide-looking spread, **higher margin ratio**, **CNH = profit currency** | Spread shown in points vs cost as % of risk; CNH→USD conversion |
| `AUDJPY` | **USD is in neither leg** | Cross conversion via a USD pivot (AUD→JPY→USD) |

The list is a test matrix, not a recommendation. `InpSymbolList` accepts any
comma-separated FX names.

---

## 5. Strategy — simple, swing-oriented, closed-bar only

### 5.1 Rules

On every **closed** H4 bar:

1. **Regime**
   - `EMA(50) > EMA(200)` → long-only regime.
   - `EMA(50) < EMA(200)` → short-only regime.
2. **Entry (pullback against the short-term move)**
   - Long: `RSI(2) < 5.0`.
   - Short: `RSI(2) > 95.0`.
3. **Stop (per-step money, derived points)**
   - Position size is `InpSteps` volume steps: `lots = InpSteps × volumeStep`.
   - `SL_points = InpRiskPerStep / (pointValuePerLot × volumeStep)`.
   - `SL_price = entry ∓ SL_points × point`.
   - Total risk = `InpSteps × InpRiskPerStep`.
   - Never closer than the broker's `SYMBOL_TRADE_STOPS_LEVEL`.
   - ATR is **not** used for the stop; it is only used by the optional trailing
     stop and the panel.
4. **Exit**
   - Long: `RSI(2) > 70`; short: `RSI(2) < 30`.
   - Time stop: 12 H4 bars (48 hours).
   - Broker-side SL.
   - Optional fixed TP via `InpRewardRisk` (default `0` = no fixed TP).
   - If the broker rejects a close because the market is momentarily closed
     (`TRADE_RETCODE_MARKET_CLOSED`, 10018), the close is queued and retried
     after 60 s instead of waiting for the next H4 bar.
5. **Management**
   - Move SL to breakeven when price reaches +1R (`InpUseBreakeven`).
   - Optional ATR trail (`InpTrailAtrMult`, default off).
6. **Portfolio limits**
   - One position per symbol (hard rule; the management path is per symbol).
   - Max 4 concurrent positions.
   - One magic number; no grid, no averaging, no martingale.
   - After a close, one bar of cooldown.
7. **Session/weekend guard**
   - No new entries Friday at/after `InpFridayCutoffHour` (default 20:00
     server time).
   - No new entries Monday before `InpMondayStartHour` (default 01:00).
   - Weekends are blocked.
   - `InpCloseBeforeWeekend = true` flattens existing positions at the Friday
     cutoff instead of carrying the gap.

Entries are evaluated on bar index 1 (last closed bar). Orders are sent on the
first tick of the next bar. The forming bar (index 0) is never used for a
decision.

### 5.2 Why this rule set

- It is **mean-reverting within a trend** — a classic swing profile with a high
  win rate and small average win, rather than a breakout system with a low win
  rate.
- It needs only two EMAs and RSI for entries; ATR is used only for the optional
  trail and the panel.
- The stop is **money-consistent across quote currencies**: 10 USD per step
  (step 0.01) is ≈1,000 points on EURUSD, ≈1,596 on USDJPY/AUDJPY and ≈6,655
  on USDCNH. A naive “50-pip stop everywhere” would risk very different amounts.
- Because the stop is deliberately wide (the budget is small), most exits come
  from the RSI or 12-bar time rule; the stop is the tail-risk backstop.
- The 12-bar time stop prevents “dead” positions from occupying a slot forever.
- It is **not optimized** for this sample. See §9 for the honest in-sample
  caveat.

### 5.3 Candle patterns are observability, not an entry filter

The dashboard shows the distribution of Doji, Hammer, Shooting Star, Bullish /
Bearish Engulfing, Inside and Outside bars over the last
`InpPatternLookback` (default 100) closed H4 bars. The patterns are **not** used
to enter trades. This is deliberate: the entry logic stays explainable, and the
histogram helps a human see whether the market is currently dominated by
indecision (doji/inside) or rejection (hammer/star).

Priority is mutually exclusive:
`Doji > Engulfing > Hammer/Star > Inside > Outside > None`.

---

## 6. Risk: per-step budget → SL points

### 6.1 Formulas

The EA does **not** vary the stop with ATR. It trades a whole number of volume
steps and derives the stop distance from the per-step loss budget:

```
lots     = InpSteps × SYMBOL_VOLUME_STEP
slPoints = InpRiskPerStep / (pointValuePerLot × SYMBOL_VOLUME_STEP)
total risk = InpSteps × InpRiskPerStep
```

For a symbol with point `P`, contract size `C`, profit currency `Q`, account
currency `A`:

```
value of 1 point for 1 lot, in Q   = P × C
value of 1 point for 1 lot, in A   = Convert(Q → A) at the snapshot bid/ask
```

Then:

```
SL_price = entry - slPoints × point      (buy)
SL_price = entry + slPoints × point      (sell)
TP_price = entry ± InpRewardRisk × slPoints × point   (0 = no fixed TP)
```

Note that `slPoints` is **independent of `InpSteps`**: total risk and lots scale
together, so each step carries the same money distance. If the broker's volume
step is 0.1, one step means 0.1 lots and `slPoints` is computed from that step.

The resulting SL is pushed outside `SYMBOL_TRADE_STOPS_LEVEL` if necessary. The
lot must be within `[SYMBOL_VOLUME_MIN, SYMBOL_VOLUME_MAX]`; otherwise the trade
is skipped (enable `InpVerboseLog` for the reason). It is never silently resized.

Before sending the order, `Risk.mqh` verifies:

- `OrderCalcProfit()` — the intended loss is within 110% of the total budget.
- `OrderCalcMargin()` — margin is below `InpMaxMarginPctFree` of free margin.
- Spread cost is below `InpMaxSpreadPctRisk` of the total budget.
- SL is outside `SYMBOL_TRADE_STOPS_LEVEL`.

### 6.2 Worked example (USD account, 10.00 USD per step, 1 step)

Using the last H4 closes from the sample quotes (2026-11-27):

| Symbol | Profit ccy | 1 step @ step=0.01 | 10 USD/step → SL points | ATR(14) for context | Steps | Lots | Total risk |
|---|---|---:|---:|---:|---:|---:|---:|
| EURUSD | USD | 0.01000 USD | **1,000 pts** (100 pips) | 212 pts | 1 | 0.01 | 10.00 USD |
| USDJPY | JPY | 0.00627 USD | **1,596 pts** (160 pips) | 256 pts | 1 | 0.01 | 10.00 USD |
| USDCNH | CNH | 0.00150 USD | **6,655 pts** (665 pips) | 502 pts | 1 | 0.01 | 10.00 USD |
| AUDJPY | JPY | 0.00627 USD | **1,596 pts** (160 pips) | 380 pts | 1 | 0.01 | 10.00 USD |

These are the numbers the panel shows live in the `RISK@STEP`, `SL p`, `LOTS`
and `RISK` columns. The panel recomputes them every second from the current
snapshot, not from a hard-coded table. Because the budget is small, the derived
stop is wide; the RSI/time exits usually fire long before the stop.

With `InpSteps = 2` on these symbols, lots become 0.02, SL stays at the same
points, and the total risk becomes 20.00 USD.

The full derivation, including per-symbol trade statistics and pattern
distributions, is in [`Tools/quotes-report.md`](Tools/quotes-report.md).

---

## 7. Live FX conversion — one snapshot, two sides

`CQuoteBook::Refresh()` samples the server time **once**, then reads
`SymbolInfoDouble(symbol, SYMBOL_BID)` and `SYMBOL_ASK` for every configured
symbol. Every conversion in that frame uses those same values.

Conversion is side-aware:

```
BASE → QUOTE : sell BASE at BID       rate = bid
QUOTE → BASE : buy  BASE at ASK        rate = 1 / ask
```

A one-pivot path (normally USD) handles crosses:

```
AUD → JPY  = AUDJPY.bid
JPY → USD  = 1 / USDJPY.ask
AUD → USD  = AUDJPY.bid / USDJPY.ask
```

The panel footer prints both directions, so the bid/ask spread is visible:

```
1 EUR = 1.08765 USD      |      1 USD = 0.91945 EUR
1 JPY = 0.006267 USD     |      1 USD = 159.567 JPY
1 CNH = 0.150271 USD     |      1 USD = 6.654830 CNH
```

Only the configured symbol list participates in conversion. For a non-USD
account, include the pairs needed to reach the account currency (for example
`EURUSD` and `USDJPY` for a EUR account). If no path exists, the risk module
refuses to size the trade rather than guessing a rate.

---

## 8. Economic calendar

### 8.1 Live terminal

`CCalendarGate`:

1. Collects the distinct currencies of the symbol list (e.g. EUR, USD, JPY, CNH).
2. Calls `CalendarValueHistory(values, now-30m, now+24h, "", currency)`.
3. Resolves each `event_id` with `CalendarEventById()`.
4. Keeps events with `importance >= InpMinNewsImportance`
   (default `CALENDAR_IMPORTANCE_HIGH`).
5. Caches the list for `InpNewsRefreshMin` (default 15 minutes).
6. Blocks **new entries** for a symbol when either of its currencies has an
   event in `[event - InpNewsBeforeMin, event + InpNewsAfterMin]`.
7. Shows `BLOCK USD Nonfarm~ 12m` / `USD CPI m~m 2h` in the panel's `NEWS`
   column (event names are truncated to keep the row width stable).

`CNH` is mapped to the calendar's `CNY` code: `CalendarValueHistory()` has no
offshore-yuan feed, and querying `CNH` would silently return zero events.

Existing positions are not force-closed; the filter is an entry gate. All
calendar times are MetaTrader **server time**, matching the documented
`CalendarValueHistory()` time base.

### 8.2 Strategy tester — embedded resource

The tester has no internet access and `CalendarValueHistory()` returns no data.
Instead of failing open silently, the EA embeds a compact calendar slice:

```mql5
#resource "\\Files\\USD_calendar_test_res.bin" as MqlCalendarValue g_usdValues[];
#resource "\\Files\\USD_calendar_events_test_res.bin" as CalendarEventMeta g_usdEvents[];
// ... EUR / JPY / CNY / AUD
```

`CCalendarGate::LoadBinary()` joins the two arrays per currency when
`MQL_TESTER` is set, keeps only the currencies in the symbol list (with
`CNH → CNY`), and applies the same `InpMinNewsImportance` / before/after window
as live trading. The journal shows:

```text
[MultiFXEA] embedded calendar loaded: 2168 events (importance>=3)
```

The tester panel is off, but the gate still runs on every entry decision, so
the backtest is genuinely news-filtered. `HeaderStatus()` reports
`news: N in 24h (emb)` when the panel is used in a visual run.

**Build step:** MetaEditor resolves `\Files\...` relative to the terminal's
`MQL5` directory, so copy the checked-in binaries there before compiling:

```bash
uv run python skills/mql5/assets/experts/multi-fx-ea/Tools/install_calendar.py
```

The `.ex5` then carries the data; the tester does not need the file at runtime.
If the resource is missing or empty, the EA logs the fail-open message and
trades without a news gate.

**Data scope:** 2024-01-01 … 2026-12-31, high-importance events for USD, EUR,
JPY, CNY and AUD. Re-export with `CALENDAR_IMPORTANCE_MODERATE` if you want to
test a lower threshold. Regenerate with
[`Tools/build_calendar_bins.py`](Tools/build_calendar_bins.py) or the MQL5
exporter; provenance and caveats are in [`Data/README.md`](Data/README.md).

---

## 9. Verification

### 9.1 Compile

```text
Result: 0 errors, 0 warnings, cpu='X64 Regular'
```

The MQL5 red-flag scanner's only blocking item is a false positive in
`Panel.mqh`: the scanner does not follow the call from `OnDeinit()` to
`CPanel::Destroy()`, which calls `ObjectsDeleteAll()` with the panel prefix.

### 9.2 MT5 Strategy Tester — example single run

This is a **single in-sample run with default inputs**, not an optimization:

| | |
|---|---|
| Company | TradeMax Global Limited |
| Chart symbol / period | EURUSD H4 |
| Period | 2024.03.27 – 2026.11.27 |
| Model | M1 OHLC (`Model=1`) and real ticks (`Model=4`) |
| Deposit / leverage | 10,000 USD / 1:100 |
| Symbols traded | 4 |
| History quality | 100% (M1 OHLC model); 33% real ticks (real-tick model) |
| Trades | 421 / 418 |
| Net profit | **+153.89 / +157.91 USD** (+1.54% / +1.58%) |
| Profit factor | 1.30 / 1.31 |
| Win rate | 66.51% / 66.27% |
| Max equity drawdown | 0.81% / 0.82% |
| Average win / loss | 2.38 / −3.43 USD (M1 model) |
| Largest loss | −10.37 / −10.39 USD (≈ the 10 USD budget + commission) |
| Max consecutive losses | 5 |

The full card is reproducible with
[`Tester/MultiFXEA.EURUSD.H4.ini`](Tester/MultiFXEA.EURUSD.H4.ini). The same
period was also executed with `Model=4` (real ticks); the near-identical
result across models is a useful plumbing check, not a claim of robustness.
The real-tick run reports 33% real ticks because the broker history mixes real
and generated ticks.

### 9.3 Window stability

`parse_tester_report.py` already provides the window split; no custom
re-implementation is needed. The result for this run is summarised in
[`Tester/RESULTS.md`](Tester/RESULTS.md):

```bash
uv run python skills/mql5/scripts/parse_tester_report.py windows \
  /path/to/MultiFXEA_EURUSD.htm --count 32
```

32 windows of ≈30 days: 12 negative windows, 6/32 with at least one |z| ≥ 2,
0/32 extreme, worst window W13 (2025.04.27–2025.05.27, −53.35 USD). The raw
HTML/PNG report is deliberately not versioned; only the markdown method and
summary are.

The session filter is **on by default** and lowers the in-sample result versus
the unfiltered run (unfiltered: 442 trades, +206.72 USD, PF 1.40). That is the
expected cost of not opening into the Friday/Monday gap; it is a risk choice,
not a performance optimisation. Set `InpUseSessionFilter = false` to reproduce
the unfiltered numbers.

**Caveat:** the signal parameters were chosen while looking at the same sample
quotes. Treat the numbers as a *sanity check that the plumbing works*, not as
evidence of a live edge. A real evaluation needs walk-forward / out-of-sample
data and the broker's real tick history.

### 9.4 Offline quote reference report

`Tools/analyze_quotes.py` resamples the provided M1 exports to H4, re-implements
the pattern priority and the signal rules, and writes
[`Tools/quotes-report.md`](Tools/quotes-report.md). Summary over the same
2024-03-27 → 2026-11-27 window:

| Symbol | Trades | Win % | Total R | PF |
|---|---:|---:|---:|---:|
| EURUSD | 122 | 76.2 | +17.4 | 2.76 |
| USDJPY | 136 | 68.4 | +6.7 | 1.31 |
| USDCNH | 113 | 63.7 | +2.2 | 1.37 |
| AUDJPY | 119 | 66.4 | +4.8 | 1.34 |
| **All** | **490** | **68.8** | **+31.1** | **1.60** |

The offline model charges the CSV spread once, excludes commission/swap, and
does **not** apply the news gate, so it differs from the MT5 run. It exists to
explain *why* the EA behaves as it does, not to replace the tester.

---

## 10. Inputs

### Symbols and timeframe

| Input | Default | Meaning |
|---|---|---|
| `InpSymbolList` | `EURUSD,USDJPY,USDCNH,AUDJPY` | Comma-separated FX symbols (static input) |
| `InpSignalTF` | `PERIOD_H4` | Signal timeframe; H4 is the intended swing horizon |

### Signal

| Input | Default | Meaning |
|---|---:|---|
| `InpEmaSlow` | 50 | Regime EMA |
| `InpEmaTrend` | 200 | Trend EMA |
| `InpRsiPeriod` | 2 | Short-term RSI period |
| `InpRsiBuyLevel` | 5.0 | Long when RSI is below this |
| `InpRsiSellLevel` | 95.0 | Short when RSI is above this |
| `InpRsiExitLong` | 70.0 | Close long above this |
| `InpRsiExitShort` | 30.0 | Close short below this |
| `InpAtrPeriod` | 14 | ATR period |

### Risk and orders

| Input | Default | Meaning |
|---|---:|---|
| `InpRiskPerStep` | 10.00 | **Loss budget per `SYMBOL_VOLUME_STEP`**, in account currency |
| `InpSteps` | 1 | Position size in volume steps (`lots = steps × volumeStep`) |
| `InpRewardRisk` | 0.0 | TP = R × SL; 0 = no fixed TP |
| `InpMaxHoldBars` | 12 | Time stop in signal bars; 0 = off |
| `InpUseBreakeven` | true | Move SL to entry at +1R |
| `InpBreakevenAtR` | 1.0 | Breakeven trigger in R |
| `InpTrailAtrMult` | 0.0 | ATR trailing after entry; 0 = off |
| `InpMaxSpreadPctRisk` | 10.0 | Skip if spread cost > this % of the budget; 0 = off |
| `InpMaxMarginPctFree` | 30.0 | Skip if margin > this % of free margin |
| `InpMaxOpenPositions` | 4 | Global position cap |
| `InpCooldownBars` | 1 | Bars to wait after a close |
| `InpSlippagePoints` | 10 | Max deviation |
| `InpExecRetries` | 3 | Requote/price-changed retries |
| `InpMagic` | 20261203 | Magic number |

`InpRiskPerStep` is the per-step budget; the panel labels it with the actual
account currency (USD, EUR, CNY, …). The SL distance depends only on the
per-step budget and the symbol's volume step. `InpSteps` scales lots and total
risk together: 2 steps = 0.02 lots, same SL distance, 20 USD total risk.

### Session & weekend protection

| Input | Default | Meaning |
|---|---:|---|
| `InpUseSessionFilter` | true | Enable Friday/weekend entry filter |
| `InpFridayCutoffHour` | 20 | Friday: no new entries at/after this server hour (−1 = off) |
| `InpMondayStartHour` | 1 | Monday: no new entries before this server hour |
| `InpCloseBeforeWeekend` | false | Flatten positions at the Friday cutoff |

The cutoff uses **server time** (`TimeTradeServer`), not local time. The default
blocks Friday 20:00+ and Monday before 01:00; it is a gap-risk choice, not a
performance optimisation. The backtest with this filter is lower than the
unfiltered run; that tradeoff is intentional and documented in §9.

### Calendar

| Input | Default | Meaning |
|---|---:|---|
| `InpUseNewsFilter` | true | Enable the calendar gate |
| `InpMinNewsImportance` | `CALENDAR_IMPORTANCE_HIGH` | Minimum importance |
| `InpNewsBeforeMin` | 30 | Blackout minutes before |
| `InpNewsAfterMin` | 30 | Blackout minutes after |
| `InpNewsRefreshMin` | 15 | Calendar cache lifetime |

### Panel

| Input | Default | Meaning |
|---|---:|---|
| `InpShowPanel` | true | Dashboard (live only) |
| `InpPanelX` / `InpPanelY` | 12 / 24 | Top-left offset |
| `InpPanelWidth` | 1240 | Width in pixels (clamped to ≥ 1100) |
| `InpPanelFontSize` | 9 | Font size 7–12 |
| `InpPatternLookback` | 100 | Closed H4 bars in the histogram |
| `InpVerboseLog` | false | Per-bar entry/skip diagnostics |

---

## 11. Dashboard

Live, refreshed once per second by `OnTimer()` (object-based, no chart churn).
The top-right buttons are `[L]` (theme) and `[-]` (collapse); clicking a symbol
cell opens that symbol on a new chart; the `NEWS` cell tooltip shows the full
event name and timestamp.

```
MultiFXEA v1.00  |  multi-symbol swing dashboard                    [L] [-]
Acct USD  bal 10000.00  eq 10000.00  lev 1:100  |  H4  |  pos 0/4  |  news: 1 in 24h  |  snap 2026.11.27 23:54

SYMBOL   BID       ASK       SPRD  SIGNAL TREND RSI  ATR p  RISK@STEP      SL p  LOTS  RISK  NEWS
EURUSD   1.09322   1.09326   0 pt  BUY    UP    3.1  21     10.00USD=1000p 1000  0.01  10.00 -
  PAT(100) Doji 6 | Ham 5 | Star 3 | BEng 12 | SEng 11 | In 12 | Out 3 | None 48  (B 17 / S 14)  last: None
USDJPY   159.567   159.579   6 pt  --     DOWN  72.4 26     10.00USD=1596p 1596  0.01  10.00 USD NFP~ 2h
  PAT(100) Doji 14 | Ham 6 | Star 3 | BEng 16 | SEng 11 | In 11 | Out 3 | None 36  (B 22 / S 14)  last: BullEng
...

FX CONVERSION — same snapshot bid/ask
1 EUR = 1.09322 USD      |      1 USD = 0.91473 EUR
1 JPY = 0.006267 USD     |      1 USD = 159.567 JPY
1 CNH = 0.150271 USD     |      1 USD = 6.654830 CNH
```

Pattern abbreviations: `Ham` = Hammer, `Star` = Shooting Star,
`BEng` / `SEng` = Bullish / Bearish Engulfing, `In` = Inside, `Out` = Outside,
`None` = ordinary bar. `RISK@STEP` is the `InpRiskPerStep` budget converted to
points **at one `SYMBOL_VOLUME_STEP`**; `SL p`, `LOTS`, `RISK` show the resulting
bracket (or the actual position if one is open). `SL p` and `RISK@STEP` coincide
by design; the adjacent columns make that easy to verify visually.

The panel is disabled in the strategy tester: it would add chart work to every
simulated tick for no analytical value.

---

## 12. Best practices demonstrated

1. **New-bar engine.** Each symbol has its own last-bar timestamp; `OnTick`
   and `OnTimer` both call the idempotent `ProcessNewBars()`. This works for a
   multi-symbol EA whose chart symbol is not the only one receiving ticks.
2. **Closed-bar decisions.** Indicators and patterns use index 1; the forming
   bar is ignored.
3. **One magic, explicit ownership.** Every position query filters by symbol
   and magic; closing never touches another EA's trades.
4. **Risk in money, not points.** The per-step budget is resolved through the
   profit currency and the current snapshot, then the stop distance is derived
   from it.
5. **Volume-step validation.** `InpSteps × volumeStep` must be inside the
   broker's min/max and on its step; otherwise the trade is skipped, never
   silently resized.
6. **Broker-side verification.** `OrderCalcProfit`, `OrderCalcMargin`,
   `SYMBOL_TRADE_STOPS_LEVEL` and volume step are all checked before sending.
7. **Retcode checks.** `CTrade` results are checked against
   `TRADE_RETCODE_DONE`; failures are logged.
8. **Spread as cost.** The filter compares spread cost to the risk budget, so
   `USDCNH`'s numerically large point spread is judged correctly.
9. **Calendar cache.** The calendar is queried on a 15-minute cadence, not every
   tick, and failures are throttled.
10. **Tester-safe.** No timer, no panel, no live calendar calls in the tester;
    the multi-symbol engine is driven by chart-symbol ticks and the news gate
    uses the exported calendar binaries instead of an empty API.
11. **No toxic recovery.** No grid, no averaging down, no martingale, no
    “recover the last loss” logic.
12. **Deferred-close retry.** A close rejected by the daily 00:00 server break
    is retried after 60 s; after an hour of closure the retry backs off to 15
    minutes. This prevents an exit signal from being stranded for four hours
    and avoids spamming the server over a weekend.
13. **Reproducible tester news.** The same before/after/importance gate runs in
    the tester from embedded `MqlCalendarValue` + `CalendarEventMeta` arrays,
    instead of silently failing open. The binaries are produced by the
    article's exporter and can be regenerated offline by a script.
14. **Session/weekend guard.** Friday cutoff and Monday-open delay block new
    entries around the weekend gap; `InpCloseBeforeWeekend` can flatten instead.
15. **Execution resilience.** Requote/price-changed retries refresh the price;
    partial fills are logged and the actual position volume is managed; restart
    reconciliation logs adopted/orphan positions. Stop changes respect
    `SYMBOL_TRADE_FREEZE_LEVEL` as well as the stops level.
16. **Interactive panel.** Click a symbol to open its chart, toggle light/dark,
    collapse the body, and hover the NEWS cell for the full event name. The
    chart objects are still reused and prefix-scoped for cleanup.

---

## 13. Customizing

- **Add a symbol:** append it to `InpSymbolList`. Make sure a conversion path to
  the account currency is available; e.g. for `EURGBP` on a USD account you
  need `EURUSD` and/or `GBPUSD` in the list.
- **Change the horizon:** set `InpSignalTF` to `PERIOD_H1` or `PERIOD_D1`; keep
  `InpMaxHoldBars` proportional (e.g. 24 H1 bars or 5 D1 bars).
- **Change the risk:** set `InpRiskPerStep` to the account-currency amount you
  are willing to lose per step (e.g. `25.00`), and `InpSteps` to the number of
  volume steps. Total risk = steps × per-step risk; the SL distance is set by
  the per-step amount only.
- **Make news stricter:** raise `InpNewsBeforeMin` / `InpNewsAfterMin`, or set
  `InpMinNewsImportance` to `CALENDAR_IMPORTANCE_MODERATE`.
- **Turn the dashboard off:** `InpShowPanel = false` (recommended for VPS).

---

## 14. Known limitations

- The tester calendar is a **snapshot**, not a live feed: 2024-01-01 …
  2026-12-31, high-importance events. Outside that range, or for a lower
  `InpMinNewsImportance`, the embedded gate sees fewer/no events. Re-export it
  for another broker/time zone with `ExportCalendarForTester-S.mq5` (or
  `Tools/build_calendar_bins.py`), then reinstall and recompile.
- The embedded calendar requires `Tools/install_calendar.py` before compiling
  because MetaEditor resolves `\\Files\\...` relative to the terminal's MQL5
  directory. The `.ex5` is self-contained after that.
- The session filter uses **server time**. A broker with a different server
  time zone needs different cutoff hours; set `InpFridayCutoffHour = -1` to
  disable it. `InpCloseBeforeWeekend` defaults to `false`, so positions still
  carry weekend gap risk unless you enable it.
- On restart, positions on symbols no longer in `InpSymbolList` are logged as
  orphans but not managed or closed by this run.
- Raw Strategy Tester HTML/PNG reports are not versioned. Only the markdown
  method/summary in `Tester/RESULTS.md` is kept.
- The sample backtest is **in-sample**. The strategy is a demo, not a validated
  edge; run walk-forward tests on your broker's real ticks before risking money.
- The derived stop can be very wide because the budget is small: 10 USD per
  0.01 step is ≈1,000 points on EURUSD and ≈6,655 on USDCNH. This is intentional;
  the RSI and time exits usually fire first, and the stop is tail-risk cover,
  not an ATR-sized stop.
- Commission and swap are not included in the risk budget. `OrderCalcProfit`
  covers price P&L, not broker fees; set the budget slightly below the true
  risk tolerance if commissions are material.
- The breakeven rule moves the stop to the entry **price**, not to
  entry + commission; a breakeven exit can still be slightly negative.
- There is no Friday/weekend gap guard. Swing positions can be held over the
  weekend, and `USDCNH`/crosses can gap at the weekly open.
- The position must be valid for every symbol: `InpSteps × volumeStep` must be
  at least the broker's minimum. On a 0.1-step symbol, one step is 0.1 lots and
  the SL distance adjusts to keep the same per-step budget.
- The panel is chart-object based and intentionally non-interactive (no
  buttons). It is a monitor, not a trading GUI.
- The conversion graph supports a direct pair or one pivot. If your account
  currency needs a rarer path, add the corresponding pair to the symbol list.
- No daily-loss circuit breaker is included, to keep the demo small.

---

## 15. License

MIT, consistent with the repository. The code is provided for educational use;
trading FX involves substantial risk of loss.
