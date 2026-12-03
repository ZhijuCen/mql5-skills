#!/usr/bin/env python3
"""Build the binary calendar resources embedded by MultiFXEA.

The MQL5 article 22196 exporter writes two files per currency:

    <CCY>_calendar_test_res.bin          MqlCalendarValue records (128 B)
    <CCY>_calendar_events_test_res.bin   CalendarEventMeta records (156 B)

This script produces the same two files from the CSV export of that script,
so the checked-in sample can be regenerated without a live terminal:

    <CCY>_calendar_test_res.csv

Usage:
    uv run python Tools/build_calendar_bins.py \
        --calendar-dir "$MQL5_DIR/Files" \
        --out Data

The output names deliberately match the exporter, so the EA can embed them
with #resource and the installer can copy them to MQL5/Files.
"""

from __future__ import annotations

import argparse
import csv
import os
import struct
from datetime import datetime, timezone
from pathlib import Path

CURRENCIES = ["USD", "EUR", "JPY", "CNY", "AUD"]
LONG_MIN = -(2**63)
VALUE_RECORD = 128
EVENT_RECORD = 156
META_FIELDS = ("id", "type", "country_id", "unit", "importance",
               "event_code", "name")


def parse_args() -> argparse.Namespace:
    root = Path(__file__).resolve().parents[1]
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "--calendar-dir",
        default=os.environ.get("MQL5_CALENDAR_DIR", ""),
        help="directory with <CCY>_calendar_test_res.csv "
        "(default: $MQL5_CALENDAR_DIR)",
    )
    parser.add_argument(
        "--out", default=str(root / "Data"),
        help="output directory for the .bin files (default: Data)",
    )
    parser.add_argument("--from", dest="date_from", default="2024.01.01")
    parser.add_argument("--to", dest="date_to", default="2026.12.31")
    parser.add_argument("--min-importance", type=int, default=3)
    parser.add_argument("--currencies", default=",".join(CURRENCIES))
    return parser.parse_args()


def epoch(text: str) -> int:
    """Server-time string -> MQL5 datetime seconds (timezone-naive epoch)."""
    if not text:
        return 0
    dt = datetime.strptime(text, "%Y.%m.%d %H:%M:%S")
    return int(dt.replace(tzinfo=timezone.utc).timestamp())


def scaled(value: str) -> int:
    if value is None or value.strip() == "":
        return LONG_MIN
    return int(round(float(value) * 1_000_000))


def fixed(text: str, size: int) -> bytes:
    raw = (text or "").encode("utf-8", errors="replace")[: size - 1]
    return raw + b"\x00" * (size - len(raw))


def value_record(row: dict[str, str]) -> bytes:
    # Layout from quick-ref-mql5-economic-calendar.md (128 bytes/record).
    return struct.pack(
        "<QQqqiqqqqi56x",
        int(row["id"]),
        int(row["event_id"]),
        epoch(row["time"]),
        epoch(row["period"]),
        int(row.get("revision") or 0),
        scaled(row.get("actual_value")),
        scaled(row.get("prev_value")),
        scaled(row.get("revised_prev_value")),
        scaled(row.get("forecast_value")),
        int(row.get("impact_type") or 0),
    )


def event_record(row: dict[str, str]) -> bytes:
    # CalendarEventMeta: ulong id, int type, ulong country_id, int unit,
    # int importance, char event_code[64], char name[64] => 156 bytes.
    return struct.pack(
        "<QiQiI",
        int(row["event_id"]),
        int(row.get("event_type") or 0),
        int(row.get("country_id") or 0),
        int(row.get("unit") or 0),
        int(row.get("importance") or 0),
    ) + fixed(row.get("event_code", ""), 64) + fixed(
        (row.get("event_name") or "").replace("\t", " ").replace("\n", " "),
        64,
    )


def main() -> int:
    args = parse_args()
    if not args.calendar_dir:
        raise SystemExit(
            "pass --calendar-dir or set MQL5_CALENDAR_DIR to MQL5/Files"
        )
    calendar_dir = Path(args.calendar_dir).expanduser().resolve()
    out_dir = Path(args.out).expanduser().resolve()
    out_dir.mkdir(parents=True, exist_ok=True)

    for currency in [c.strip().upper() for c in args.currencies.split(",") if c.strip()]:
        source = calendar_dir / f"{currency}_calendar_test_res.csv"
        if not source.is_file():
            print(f"skip {currency}: {source} not found")
            continue

        values: list[dict[str, str]] = []
        events: dict[int, dict[str, str]] = {}

        with source.open(newline="", encoding="utf-8", errors="replace") as handle:
            for row in csv.DictReader(handle):
                when = (row.get("time") or "").strip()
                if not (args.date_from <= when[:10] <= args.date_to):
                    continue
                try:
                    importance = int(row.get("importance") or 0)
                except ValueError:
                    continue
                if importance < args.min_importance:
                    continue
                values.append(row)
                events.setdefault(int(row["event_id"]), row)

        values.sort(key=lambda row: (row["time"], int(row["id"])))
        value_path = out_dir / f"{currency}_calendar_test_res.bin"
        event_path = out_dir / f"{currency}_calendar_events_test_res.bin"

        with value_path.open("wb") as handle:
            for row in values:
                handle.write(value_record(row))
        with event_path.open("wb") as handle:
            for event_id in sorted(events):
                handle.write(event_record(events[event_id]))

        print(
            f"{currency}: values={len(values)} "
            f"({value_path.stat().st_size:,} B), "
            f"events={len(events)} ({event_path.stat().st_size:,} B)"
        )

    return 0


if __name__ == "__main__":
    raise SystemExit(main())
