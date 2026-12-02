# AGENTS.md — mql5-skills Project

## Overview

MQL5 Agent Skills project. Creates and publishes Agent Skills conforming to the
[AgentSkills.io Specification](https://agentskills.io/specification).

- **Project version**: 0.1.0 (pinned during initial phase, not incremented per change)
- **SKILL.md version**: 0.1 (per-document, pinned during initial phase)
- **Language**: Python 3.14, uv-managed
- **Dependencies**: beautifulsoup4, requests

## Directory Structure

```
mql5-skills/
├── AGENTS.md              # This file — project conventions
├── LICENSE                # MIT license
├── README.md              # Public readme
├── pyproject.toml         # uv project config
├── .python-version        # Pins Python 3.14
├── uv.lock                # Locked dependencies
├── sitemaps/              # Source sitemaps from mql5.com
│   ├── sitemap_book_en.xml   # 581 URLs → programming book
│   └── sitemap_docs_en.xml   # 4135 URLs → API reference docs
├── html_cache/            # Downloaded HTML (lossless, gitignored)
│   ├── book/              #   581 .html files
│   └── docs/              #   4135 .html files
├── scripts/               # Extraction scripts (Python)
│   └── extract.py         # Main extraction: XML → HTML → Markdown
├── resources/             # Static resources
│   └── random-user-agents.csv
├── skills/
│   ├── mql5/              # The MQL5 development skill
│       ├── SKILL.md       # Skill definition (agentskills.io spec)
│       ├── assets/
│       │   ├── templates/     # EA/Indicator/Script skeletons
│       │   └── tester/        # complex-criterion-probe.mq5 (CC calibration probe)
│       ├── scripts/
│       │   ├── mql5_helper.py            # Compile/deploy/init-ini/tester/status via Wine
│       │   ├── parse_tester_report.py    # Backtest report parser + analysis
│       │   ├── parse_optimizer_report.py # Optimization report parser + analysis
│       │   ├── complex_criterion.py      # Complex Criterion (OptimizationCriterion=7) model
│       │   └── verify_sl_tp_formulas.py  # SL/TP risk formula verification
│       └── references/
│           ├── book/      # Programming book markdown (from sitemap_book_en.xml)
│           │   ├── 0000-book.md
│           │   ├── 00-intro/
│           │   │   ├── 0001-intro.md
│           │   │   └── pics/
│           │   └── ...
│           ├── docs/      # API reference markdown (from sitemap_docs_en.xml)
│           │   ├── 0000-docs.md
│           │   ├── 01-basis/
│           │   │   ├── 0001-basis.md
│           │   │   └── pics/
│           │   └── ...
│           └── symbol-spec/  # Broker symbol specifications (CSV)
│               ├── specs-XAUUSD.csv
│               └── specs-USDJPY.csv
│   └── mql5-ta/           # The MQL5 technical-analysis skill (TA-Lib)
│       ├── SKILL.md       # Skill definition (agentskills.io spec)
│       ├── scripts/
│       │   ├── align_quotes.py  # Quote loading, mixed-TF detection & alignment
│       │   └── parity_check.py  # MQL5 ↔ TA-Lib numeric parity checker
│       ├── assets/
│       │   ├── examples/using_talib_examples.py  # TA-Lib Function-API examples (4 classes)
│       │   ├── mql5-side/TAParity-S.mq5  # Live-terminal parity export script
│       │   └── quotes/    # Sample MT5 quote exports (XAUUSD M1/M15)
│       │       └── abnormals/    # Mixed-timeframe regression file
│       └── references/
│           ├── docs-talib/           # TA-Lib documentation (per-group)
│           └── indicator-mappings/   # MQL5 ↔ TA-Lib mapping tables (WIP)
│   └── mql-signals/      # The MQL5 copy-trading signal investigation skill
│       ├── SKILL.md      # Skill definition (agentskills.io spec)
│       ├── scripts/
│       │   └── analyze_signals_csv.py  # Positions CSV forensics (stdlib-only)
│       └── references/
│           └── signals-analysis.md  # Metric cheat sheet + red-flag taxonomy
│   ├── mql5-from-pinescript/  # Pine Script → MQL5 porting skill
│       ├── SKILL.md           # Skill definition (agentskills.io spec)
│       ├── scripts/
│       │   ├── extract_pine.py  # pine-facade source fetch/check CLI
│       │   └── fetch_pine_docs.py  # Pine docs excerpt fetcher (manual pages)
│       ├── references/
│       │   ├── pine-to-mql5.md               # Construct mapping + porting rules
│       │   ├── pine-script-docs/             # Curated Pine doc excerpts (14+6, README=index)
│       │   └── ports/                        # Port records 0001-0006 (D-numbered deviations)
│       └── assets/
│           ├── pine-scripts/   # Verbatim Pine sources ×6 (+PROVENANCE.md)
│           ├── mql5/           # Ports 0001-0003 indicators; 0004-0006 strategy EAs
│           │                   #   (+ strategy-common.mqh shared EA plumbing)
│           └── mql5-side/      # Tester INIs (author-recommended assets) +
│                               #   BufferDump-EA parity harness
│   └── mql5-code-review/     # Static EA source review skill
│       ├── SKILL.md           # 4-phase review process + severity labels + rule table
│       ├── scripts/
│       │   └── mql5_redflags.py  # Regex red-flag scanner (19 rules, --json/-o)
│       ├── references/        # 8 dimension guides (trading-logic, indicators,
│       │                       #   failure-modes, diagnostics-numeric, performance,
│       │                       #   tester-live-parity, gui-ux, common-bugs)
│       └── assets/
│           ├── review-checklist.md       # Quick per-dimension checklist
│           └── review-report-template.md # Copy-fill review report (EN)
├── jobs/                  # Backtest job folders
│   ├── 250013-job.md      # Job specification
│   └── ReportTester-250013/
│       ├── ReportTester-600xxxxx.html   # MT5 Strategy Tester HTML report
│       └── ReportTester-600xxxxx*.png   # Screenshots (equity, holding, MFE/MAE)
└── docs-dev/              # Development documentation
    ├── extraction.md      # Extraction workflow and script design
    ├── naming.md          # Folder/file naming conventions
    ├── skill-design.md    # SKILL.md content plan
    └── symbol-spec.md     # Symbol spec workflow
```

## SKILL.md Convention (skills/mql5/)

Per agentskills.io spec:
- Frontmatter: `name` (required, max 64 chars, lowercase+hyphens), `description` (required, max 1024 chars)
- Body: Markdown instructions for the agent
- Optional dirs: `scripts/`, `references/`, `assets/`
- Focus areas: positions, orders, indicators, ticks, bars
- Hard limits:
  - Any `SKILL.md` must not exceed **500 lines**.
  - MQL5 code templates (EA / Indicator / Script skeletons, OnInit/OnTick
    boilerplate, indicator handle patterns, etc.) MUST live under
    `skills/*/assets/templates/` and be referenced from `SKILL.md` by
    relative path. Do NOT paste full template code into `SKILL.md` body —
    keep body to instructions and link out to the template file.
  - Templates MUST follow MQL5 code style conventions: `C` prefix +
    PascalCase for classes, PascalCase for methods, `m_` prefix +
    camelCase for member variables. Full spec:
    `skills/mql5/references/quick-ref-code-style.md`.

## Scripts

### parse_tester_report.py

Parses MT5 Strategy Tester HTML reports. Four sub-commands:

```
# Default text report (env card + key statistics + trade summary)
python skills/mql5/scripts/parse_tester_report.py report <report.html>

# Full trade analysis (idle_time, monthly breakdown, re-entry detection, streaks)
python skills/mql5/scripts/parse_tester_report.py analyze <report.html>

# JSON dump (raw parsed data) — any sub-command accepts --json
python skills/mql5/scripts/parse_tester_report.py report <report.html> --json

# Split into N equal time windows for over-fitting / regime detection
python skills/mql5/scripts/parse_tester_report.py windows <report.html> --count N
```

Key analysis fields: `idle_time` (HH:MM:SS flat duration across backtest period),
`win_loss_ratio`, `breakeven_win_rate`, `monthly`, `reentries`, `lot_pattern`,
`eppl` (Expected Payoff Per Lot: per-trade net/volume stats),
`hour_dist`, `weekday_dist`, `month_dist` (exit-time distributions with
count/win_count/loss_count/win_sum/loss_sum per bucket).

#### `windows` subcommand

Splits a backtest into N equal time windows and computes the same 7
core metrics (Profit, Expected Payoff, Profit Factor, Recovery Factor,
Balance DD Rel%, Trades, Sharpe Ratio) per window. Use to detect
over-fitting / regime change.

```
# N=1: validation — should match the full report within tolerance
python skills/mql5/scripts/parse_tester_report.py <report.html> windows --count 1

# N: typical analysis — pick N so each window ≈ 30 natural days
# (i.e. N ≈ backtest_days // 30); if that yields N < 6, pick N so
# each window ≈ 14 natural days instead (i.e. N ≈ backtest_days // 14).
python skills/mql5/scripts/parse_tester_report.py <report.html> windows --count $N

# JSON output for further processing
python skills/mql5/scripts/parse_tester_report.py <report.html> windows --count $N --json
```

**Picking N (per 2026-07 over-fitting rule):**
1. Start with **≈ 30 natural days per window** → `N ≈ backtest_days // 30`.
2. If that gives `N < 6`, switch to **≈ 14 natural days per window**
   → `N ≈ backtest_days // 14`.

**Conventions:**
- Time boundaries are equal-length `[t_start, t_end)` slices,
  left-closed right-open. Window 0 starts at the backtest start;
  window N-1 ends at the backtest end. Adjacent windows do not overlap.
- A trade is assigned to the window where it OPENS (entry time).
  Its P&L lands at exit time, which may fall in a later window — we
  attribute the P&L to the opening window because that is the
  "decision moment" the user cares about.
- Balance DD Rel% computes MT5's STAT_BALANCE_DDREL_PERCENT (maximum
  relative drawdown, i.e. the largest (peak - trough) / peak % across
  the balance curve). For the full report this matches the HTML's
  Balance Drawdown Relative field exactly (44.60% vs 44.63% on
  246753; the 0.03% gap is from intra-trade floating P&L not in HTML).
  Per the user's rule "use Balance DD % when Equity DD % is unavailable",
  the script's `bal_dd_rel_pct` field is this balance-based relative
  DD.
- Gross Profit / Gross Loss use MT5's split: each trade's exit-leg
  P&L goes to GP if positive or GL if non-positive; entry costs always
  go to GL. Matches the report exactly for window=1.
- Sharpe Ratio uses the standard per-trade HPR formula
  (mean/std × sqrt(N_per_year)). MT5's reported value uses a
  different (undocumented) annualization; the value differs from the
  report for window=1, but the formula is consistent across all
  sub-windows, so the relative ranking is still meaningful.

**Outlier flags per window (z-score vs window mean):**
- `▲2σ` — at least one metric has |z| ≥ 2 (notable — this
  window's value is far from the rest of the windows).
- `■EXT` — at least one metric has |z| ≥ 5 (extreme outlier).
- The marker is followed by `k=N` (count of outlier metrics) and
  the metric abbreviations with their signed z (e.g.
  `prof(+2.3σ),reco(+2.3σ)`).

z = (this window's value − mean across all windows) / std.
Direction is sign-bearing (+/-); the threshold is on |z|.
Lower-is-better metrics (bal_dd_rel_pct) are NOT inverted — a
negative z means "this window's DD is unusually low" (good for
safety, neutral for consistency), a positive z means "unusually
high DD" (a red flag). For all other metrics, the natural sign
applies (high profit, high PF, etc. = good).

A single window with a strong outlier is a regime signal.
Multiple windows each with their own outliers point to a
high-variance strategy — harder to predict live performance.

**Tolerances (N=1 vs report):**
- 4 of 7 metrics are **exact**: Profit, Expected Payoff, Profit
  Factor, Trades.
- 3 are documented approximations:
  - **Balance DD Rel%** — MT5's STAT_BALANCE_DDREL_PERCENT (max
    relative drawdown). Our value matches the HTML's Balance
    Drawdown Relative field within 0.03%. Per the user's rule
    "use Balance DD % when Equity DD % is unavailable" — this is what
    we do.
  - **Recovery Factor** — downstream of bal_dd_rel_abs.
  - **Sharpe Ratio** — MT5's reported value is inconsistent with the
    textbook formula `(AHPR - 1) / std_HPR × sqrt(N/year)` that the
    MQL5 community reverse-engineers agree on (forum thread 337071).
    For 246753 the textbook formula gives 2.49 vs the report's
    22.92 — a 9.2× gap. MT5 does not publish the actual computation.
    The per-trade Sharpe (`sharpe_ratio_raw` in the JSON output) is
    still a useful per-window signal.

### parse_optimizer_report.py

Parses MT5 Strategy Tester Optimization XML reports (SpreadsheetML format
— XML-tagged Excel workbook, also openable in LibreOffice Calc). Companion
to `parse_tester_report.py`; four sub-commands:

```
# Default text report (env card + parameter cardinalities + orthogonality)
python skills/mql5/scripts/parse_optimizer_report.py report <ReportOptimizer-*.xml>

# Full analysis (parameter effect, duplicates, best passes, trade distribution)
python skills/mql5/scripts/parse_optimizer_report.py analyze <report.xml>

# Per-pass z-score outlier scan (8 perf metrics)
python skills/mql5/scripts/parse_optimizer_report.py outliers <report.xml> [--sigma K] [--top-outliers N] [--top-normal M] [--sort ABBR_LIST]

# Failure-set analysis: per-parameter value distribution over deployable failures
python skills/mql5/scripts/parse_optimizer_report.py failures <report.xml>

# All sub-commands accept --json and -o OUTPUT_FILE
python skills/mql5/scripts/parse_optimizer_report.py analyze <report.xml> --json -o analysis.json
```

Reads `<DocumentProperties>` for the strategy environment card
(EA / Symbol / Period / Date range from `Title`, plus Deposit / Leverage /
Server / MT5 build / run timestamp) and the single "Tester Optimizator
Results" worksheet for one row per parameter pass. `--analyze` adds:

- **Orthogonality**: actual pass count vs expected cartesian product
- **Parameter effect**: which Inp* parameters actually move the result
  (vs. dead parameters that should be removed from optimization)
- **Dead boolean parameters**: bit-for-bit identical true/false groups
  on key metrics — cleanest signal of a parameter not wired into the EA
- **Duplicate metric vectors**: high count (>30%) usually points to a
  dead parameter
- **Best passes** by Profit / Profit Factor / Recovery Factor / Custom
- **Trade count distribution** with daily rate and correlations vs
  profit / drawdown (overtrading detection)

Use alongside `parse_tester_report.py` for the same EA: the latter
explains *why* a specific pass performs, the former explains *which*
pass performs and *which* parameters are even worth tuning.

#### `outliers` subcommand

Per-pass z-score scan over the 8 performance metrics
(Result, Profit, Expected Payoff, Profit Factor, Recovery Factor,
Sharpe Ratio, Custom, Equity DD %). Two disjoint sets:

- **Set A** — passes with AT LEAST ONE performance metric crossing
  ±σ in the favourable direction (higher-is-better metrics: z >= +σ;
  Equity DD % uses z <= -σ because low DD is good). Sorted by
  the configured priority chain (default: `R↓, EP↓, PF↓, RF↓, SR↓, …`),
  top `--top-outliers` (default 10) shown.
- **Set B** — passes with NO performance-metric outlier. Sorted by
  the same priority chain, top `--top-normal` (default 5) shown.

Both sets EXCLUDE passes whose `Trades` count is itself a low-side
outlier (z <= -σ) — those have too few trades to trust, and the
excluded list is shown separately.

Output: header card (includes `Sort priority: …` line) + per-metric
reference table (mean, std, ±σ threshold) + Set A records (each split
into Metrics group and Params group, with the outlier σ values
annotated) + Set B records + the Excluded list.

```
# Default (σ=2, top 10 outliers, top 5 normal)
python skills/mql5/scripts/parse_optimizer_report.py report.xml outliers

# Custom sort priority (abbreviations: R P EP PF RF SR C DD T)
python skills/mql5/scripts/parse_optimizer_report.py report.xml outliers --sort EP,RF,R,P

# Single priority metric; rest in default order
python skills/mql5/scripts/parse_optimizer_report.py report.xml outliers --sort DD

# Tighter threshold + custom counts
python skills/mql5/scripts/parse_optimizer_report.py report.xml outliers --sigma 2.5 --top-outliers 5 --top-normal 3

# JSON output for further processing
python skills/mql5/scripts/parse_optimizer_report.py report.xml outliers --json
```

**Sort abbreviations:**
| Code | Full metric        | Direction |
|------|--------------------|-----------|
| R    | Result             | ↓ (desc)  |
| P    | Profit             | ↓ (desc)  |
| EP   | Expected Payoff    | ↓ (desc)  |
| PF   | Profit Factor      | ↓ (desc)  |
| RF   | Recovery Factor    | ↓ (desc)  |
| SR   | Sharpe Ratio       | ↓ (desc)  |
| C    | Custom             | ↓ (desc)  |
| DD   | Equity DD %        | ↑ (asc)   |
| T    | Trades             | ↓ (desc)  |

Default order: `R↓, EP↓, PF↓, RF↓, SR↓, P↓, DD↑, C↓, T↓`.
`DD↑` sorts ascending (lower drawdown is better); everything else
descending (higher values rank first). Supply `--sort ABBR_LIST` as a
comma-separated list to reorder; unmentioned metrics append at the
end in their default positional order.

**EA-agnostic by design**: the script does not hardcode any input
parameter name. Type inference reads `<Data ss:Type="String">` from
the SpreadsheetML header (boolean Inp* rendered as "true"/"false"
stays a string; everything else is numeric). Input parameters are
detected by **column position** — every column after `Trades` is an
optimization input, regardless of whether its name starts with
`Inp`. So an EA naming its params `StopLoss` / `TakeProfit` /
`UseNewsFilter` parses correctly without script changes.

**Forward phase**: a forward-test optimization writes a second XML
(`ReportOptimizer-forward-<id>.xml`) whose header is
`Pass, Forward Result, Back Result, Profit, …` — no plain `Result`.
The parser aliases `Forward Result` → `Result` **in place**, so every
sub-command (`report`, `analyze`, `outliers`, `failures`) works on the
backtest and the forward phase file unchanged; the phase-1 value is
kept as `Back Result`.

### complex_criterion.py

Computes MT5's Strategy Tester **Complex Criterion**
(`OptimizationCriterion=7`, the `Result` column of an optimization) from a
report. MetaQuotes does not publish the formula; this script implements the
reverse-engineered model documented in
`skills/mql5/references/quick-ref-complex-criterion.md`:

```
cc = 100 * sigma((T-40)/5) * (0.2*sigma((20-DD_eq_pct)/2.5) + Qo)
Qo = 0.0335 + G_rf(RF) + G_sr(SR) + G_pf(PF) + G_wr(win_rate)
```

Three sub-commands:

```
# single-test HTML report -> one number (2 decimals, rounded)
python skills/mql5/scripts/complex_criterion.py report ReportTester-1234567.html

# optimizer XML -> per-pass table (the XML has no win/loss counts)
python skills/mql5/scripts/complex_criterion.py xml ReportOptimizer-*.xml [--limit N]

# model accuracy against MT5's own Result column
python skills/mql5/scripts/complex_criterion.py validate ReportOptimizer-*.xml

# all sub-commands accept --json and -o FILE
```

Measured accuracy (2026-11-12, MT5 build 6230): single-test reports with
win/loss counts → median |error| **0.21** points (p90 0.76); optimizer XML,
which lacks the win/loss split → median **0.77** (p90 4.6). The trades and
equity-drawdown factors are exact; the four quality tables are calibrated.
`assets/tester/complex-criterion-probe.mq5` dumps
`STAT_COMPLEX_CRITERION` at full precision for re-calibration or when an
exact value is required.

### analyze_signals_csv.py

Forensics for mql5.com copy-trading signal positions exports (trade
history). Downloads from the signal page: *Trading history* tab →
*Export to CSV: History* → `/en/signals/<ID>/export/positions` (login
required, subscription NOT required). One sub-command:

```
python skills/mql-signals/scripts/analyze_signals_csv.py <positions.csv> [--page-trades N] [--page-profit X] [--page-win N] [--min-held-days N] [--recent-days N] [--from-month M] [--json] [-o FILE]
```

Parses the UTF-8-BOM, `;`-separated 11-column format
(`Time;Type;Volume;Symbol;Price;Volume;Time;Price;Commission;Swap;Profit`);
`Profit` excludes commission/swap, so net = Profit + Commission + Swap.
`--page-*` values come from the detail page and produce a reconciliation
line (hidden trades, profit delta vs page). Output sections: summary +
reconciliation, funding ops, per-year profile (count / avg lot / median
holding / sum lot / net → detects **strategy shifts**), per-symbol net,
monthly net, tail risk (worst-k sums, worst-1% share of losses),
chronological losing streak, holding pattern (≥N days — the "winners cut,
losers held" dead-hang signature), recent window, and an auto `-- flagged --`
block. Verified against signal 2271402 (1,860 deals, net within 0.2 of the
page's 7,120.51) — see `references/signals-analysis.md` in `skills/mql-signals/`.

### extract_pine.py

Fetches the Pine Script source of a TradingView **open-source** script
over plain HTTP (no login, no browser): the publication page HTML
embeds `"script_id_part":"PUB;<hex>"`, and the `pine-facade` endpoint
serves JSON with the raw `source`. CLI convention:

```
python skills/mql5-from-pinescript/scripts/extract_pine.py fetch PAGE_URL [-o FILE] [--json]
python skills/mql5-from-pinescript/scripts/extract_pine.py fetch PAGE_URL --check FILE
```

`--check` LF-normalizes both sides and exits 0 (match) / 3 (mismatch) —
use it to prove an archived `assets/pine-scripts/*.pine` still equals the
published source. **Never** extract from the rendered code viewer: it
renders spaces as U+00A0 and silently corrupts the file. Provenance for
every archived source lives in a `PROVENANCE.md` next to it.

Numeric parity harness (indicator ports): `assets/mql5-side/BufferDump-EA.mq5`
exports OHLC + all buffers of a port via a headless tester run, and
`scripts/check_0002_parity.py` recomputes the Pine semantics in Python
column-by-column (see port record0002 for the report format).

### fetch_pine_docs.py

Re-fetches the **user-manual** half of `references/pine-script-docs/`
(14 curated `/pine-script-docs/<section>/<page>/` HTML pages →
markdown-ish excerpts via bs4). The API-reference half
(`reference-*.md`, anchors `fun_*`/`var_*`/`const_*`) lives behind the
JS-only `/pine-script-reference/v6/` shell and cannot be curled — those
files are committed one-time browser-DOM extractions; the script only
verifies their presence and documents the rebuild path (see the
directory's `README.md`). Curation rule: excerpts are added only when a
port actually needed them — never mirror the full doc set.

### mql5_helper.py

MT5 development helper for compile/deploy/init-ini/tester/status via Wine:

```
python skills/mql5/scripts/mql5_helper.py compile FILE.mq5
python skills/mql5/scripts/mql5_helper.py check FILE.mq5     # syntax only (/s flag)
python skills/mql5/scripts/mql5_helper.py deploy FILE.mq5
python skills/mql5/scripts/mql5_helper.py status
python skills/mql5/scripts/mql5_helper.py list
python skills/mql5/scripts/mql5_helper.py init-ini FILE.mq5 [OPTS]
python skills/mql5/scripts/mql5_helper.py tester INI [OPTS]
```

**init-ini** parses every `input`/`sinput` declaration in the `.mq5`
source and writes a `[Tester]`/`[TesterInputs]` INI skeleton. Each
optimizable `input` line is `name=default||start||step||stop||Y|N`;
`string` inputs and `sinput` (static input — never Grid/genetic
optimized) are emitted as a BARE `name=value`, the MT5-native form
(a `||tail` leaks into runtime string values). All inputs
are listed — omitted ones fall back to the expert's last-used value if
it ran before, else to the compiled source default (history-dependent).
`--symbol/--period/--from/--to/--model/…` fill the `[Tester]` card;
`--json` prints the parsed inputs; `color` defaults are resolved from
every MQL5 literal form (named constant, `C'…'`, hex, decimal) to the
decimal 0x00BBGGRR integer the INI parser requires; unresolvable
enum/datetime defaults are kept verbatim with a `; TODO:` comment.

**tester** runs a headless single Strategy Tester test **or Grid/genetic optimization**
via `MT5_BASE/terminal64.exe /portable /config:<INI>`: validates the INI
(required `[Tester]` keys, `UseLocal=1`, `[TesterInputs]` line format
(5-segment optimizer form or bare `name=value`), `Expert=`
resolves to an existing `.ex5`), uses the INI **in place and unmodified**
(its Windows path must be SPACE-FREE; there is no staged copy), creates
the deepest subdirectory of a relative `Report=` value under the terminal
working directory before launch, launches detached **in place** — nothing
is copied or cloned, the install named by `MT5_BASE` is the runner, so no
GUI terminal may be running on it — polls process
exit + UTF-16LE journal (only `logs/YYYYMMDD.log` bytes appended after
launch) + report
file, copies the report artifacts to `-o OUTDIR`, and prints the
summary. The collected report keeps the INI's `Report=` name by default;
`--timestamp` appends the run timestamp to the copy and retargets the
HTML's PNG `src` references (MT5's `.htm` points at sibling PNGs by bare
relative name). Optimization mode is controlled by `Optimization=` in the INI
(0=single, 1=Grid, 2=genetic, 3=Market Watch); output format differs:
single test produces HTML+PNGs, optimization produces SpreadsheetML XML.
Exit: 0 pass, 1 fail, 2 timeout. On timeout/interrupt it also reaps
orphan `metatester64.exe` agents (`wine taskkill`), which otherwise make
later runs stall after `automatic testing started`. `--dry-run` stops
before launch.

Forward testing is **not automated** by `tester`. Setting
`ForwardMode`/`ForwardDate` in the INI is passed through to MT5, but the
helper only locates/parses one report: with `ForwardMode` ≠ 0 it warns
up front that both phases will NOT arrive as two reports, and which
phase the single file covers is not documented (a single test writes no
forward report at all; an optimization forward XML must be handled
manually). The observed pitfalls (single-test pass behaviour, cache
reruns, orphan `metatester64.exe` agents, `ForwardMode=4` stalls) are
documented in
`skills/mql5/references/quick-ref-tester-automation.md` §2.1.
Pitfall list with observed error strings:
`skills/mql5/references/quick-ref-tester-automation.md`.

Paths are **never auto-detected**. `MT5_BASE`, `MQL5_DIR`, and
`WINE_DISK_ROOT` are resolved **`.env` first, then environment
variables**: the project-root `.env` (walk-up from cwd, then from the
script directory; `--env-file PATH` names one explicitly, `--no-env`
skips file loading) overrides an already-exported `$MT5_BASE` /
`$MQL5_DIR` / `$WINE_DISK_ROOT`; the variables are only the fallback
for keys the file omits. A key missing from both is a hard error naming
the variable — no guessed path.
The MT5 programs come from that configuration only:
`MT5_BASE/MetaEditor64.exe` for compile/check/deploy and
`MT5_BASE/terminal64.exe` for `tester` — no directory scanning. A
missing `MT5_BASE` directory, or a missing program inside it, is a
hard error (exit 1) naming what is missing, never a silent fallback.
Wine itself is just the `wine` binary on PATH (no extra config).
`WINE_DISK_ROOT` (e.g. `Z`) is the drive
letter that maps to `/` under Wine on Unix (Linux/macOS); ignored on
Windows. Wine paths are written `Z://home/USER/...` (drive letter +
double forward slash). `compile`/`check` run MetaEditor directly on
the source file path (no deploy) — `.ex5`/`.log` land next to the
source.

**deploy** first compiles the `.mq5` via MetaEditor, then copies the
resulting `.ex5` file into the correct MQL5 sub-directory. Type
detection is done by analysing the source content for event functions
and `#property service`:

| Source marker          | Destination    |
|------------------------|----------------|
| `#property service`    | `Services/`    |
| `OnCalculate`          | `Indicators/`  |
| `OnTick`               | `Experts/`     |
| `OnStart` (only)       | `Scripts/`     |
| fallback               | `Experts/`     |

## Extraction Workflow

Two-phase pipeline (network only needed for Phase 1):

```
Phase 1: download  — sitemap → fetch HTML → html_cache/
Phase 2: convert   — html_cache/ → parse HTML → download images → .md files
```

- Script: `scripts/extract.py` with `download`, `convert`, `debug` subcommands
- HTML cache: `html_cache/book/`, `html_cache/docs/` (lossless, gitignored)
- Output: `skills/mql5/references/book/`, `skills/mql5/references/docs/`
- Each sitemap URL → one .md file + corresponding .html in cache
- Images → `pics/` subfolder within chapter dir
- Debug target: TesterStatistics page (mixed content: tables, images, code, console output)

## Naming Convention

See `docs-dev/naming.md` for full specification. Key rules:
- 4-digit sequential prefix per file within a chapter folder
- 2-digit prefix on chapter folder names
- Chapter folder names derived from URL path segments
- Max one level of subfolder under `book/` or `docs/`
- Each chapter folder contains a `pics/` subfolder

## Ad-hoc Verification

No formal test suite. Scripts are verified via temporary scripts under `/tmp` with
`agent-verify-` filename prefix. Pattern:

1. Write a focused verification script to `/tmp/agent-verify-<topic>.py`
2. Import the changed functions, exercise them with known inputs
3. Run via `uv run python /tmp/agent-verify-<topic>.py` (requires project venv for deps)
4. Clean up the temp file after passing

Example (from `parse_tester_report.py` changes):
```bash
# Create /tmp/agent-verify-parse-tester.py with test cases
# Run:
uv run python /tmp/agent-verify-parse-tester.py
# Clean up:
rm /tmp/agent-verify-parse-tester.py
```

## Git Workflow

- Conventional commits
- Do not commit .venv, __pycache__
- Tag releases per semver
