# Data — embedded tester calendar binaries

These are the two binary files per currency produced by
`ExportCalendarForTester-S.mq5` (MQL5 article 22196):

| File | Struct | Record size |
|---|---|---:|
| `<CCY>_calendar_test_res.bin` | `MqlCalendarValue` | 128 bytes |
| `<CCY>_calendar_events_test_res.bin` | `CalendarEventMeta` | 156 bytes |

`MultiFXEA.mq5` embeds them with `#resource` and uses them **only in the
strategy tester**, where the live calendar API is unavailable. Live trading
still calls `CalendarValueHistory()`.

## Scope of the checked-in sample

- currencies: `USD`, `EUR`, `JPY`, `CNY`, `AUD` (`CNH` maps to `CNY`);
- date range: `2024.01.01` … `2026.12.31`;
- importance: high only (3).

The event times are **server time**, so they align with the tester's bars and
`TimeTradeServer()`.

## Regenerate with the MQL5 exporter (preferred)

Run `ExportCalendarForTester-S.mq5` on a **live** terminal with:

```text
InpCurrencies       = USD,EUR,JPY,CNY,AUD
InpDateFrom         = 2024.01.01
InpDateTo           = 2026.12.31
InpMinImportance    = CALENDAR_IMPORTANCE_HIGH
InpUseCommonDir     = false
```

Copy the resulting `<CCY>_calendar_test_res.bin` and
`<CCY>_calendar_events_test_res.bin` into this directory.

## Regenerate from the CSV export (offline convenience)

```bash
uv run python Tools/build_calendar_bins.py \
  --calendar-dir "$MQL5_DIR/Files" \
  --out Data
```

This mirrors the exporter's binary layout and filters the CSV exports to the
same range/importance.

## Install before compiling

```bash
uv run python Tools/install_calendar.py
```

MetaEditor resolves `\\Files\\...` relative to the terminal's `MQL5` directory,
so the binaries must be in `MQL5/Files` at compile time. The resulting `.ex5`
carries them; the tester does not read these files at runtime.

## Caveats

- This is a **snapshot**, not a live feed. Outside 2024-01-01 … 2026-12-31 the
  embedded gate sees no events.
- Only high-importance events are in the checked-in sample. Export with
  `InpMinImportance = CALENDAR_IMPORTANCE_MODERATE` if you want to test lower
  thresholds.
- Re-export when the broker/server time zone or the backtest range changes.
- Event names are stored in the 64-byte fixed field, so long names are
  truncated at the source.
