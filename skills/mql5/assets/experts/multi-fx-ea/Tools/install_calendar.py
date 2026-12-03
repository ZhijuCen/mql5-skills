#!/usr/bin/env python3
"""Install the embedded tester calendar binaries into MQL5/Files.

`MultiFXEA.mq5` embeds, per currency:

    <CCY>_calendar_test_res.bin          MqlCalendarValue records
    <CCY>_calendar_events_test_res.bin   CalendarEventMeta records

The MetaEditor compiler resolves the `\\Files\\...` resource paths relative
to the terminal's MQL5 directory, so copy the checked-in binaries there before
compiling.

Usage:
    uv run python Tools/install_calendar.py
    uv run python Tools/install_calendar.py --mql5-dir "/path/to/MQL5"
"""

from __future__ import annotations

import argparse
import os
import shutil
from pathlib import Path


def ea_root() -> Path:
    # .../skills/mql5/assets/experts/multi-fx-ea/
    return Path(__file__).resolve().parents[1]


def project_root() -> Path:
    # .../skills/mql5/assets/experts/multi-fx-ea/Tools/install_calendar.py
    return Path(__file__).resolve().parents[6]


def read_env_value(key: str) -> str:
    for directory in [Path.cwd(), Path(__file__).resolve().parent, project_root()]:
        env_file = directory / ".env"
        if not env_file.is_file():
            continue
        for line in env_file.read_text(encoding="utf-8", errors="replace").splitlines():
            line = line.strip()
            if not line or line.startswith("#") or "=" not in line:
                continue
            name, value = line.split("=", 1)
            if name.strip() == key:
                return value.strip().strip('"').strip("'")
    return ""


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "--mql5-dir",
        default=os.environ.get("MQL5_DIR") or read_env_value("MQL5_DIR"),
        help="terminal MQL5 directory (default: $MQL5_DIR or project .env)",
    )
    parser.add_argument(
        "--source-dir",
        default=str(ea_root() / "Data"),
        help="directory with the calendar .bin files (default: Data)",
    )
    args = parser.parse_args()

    if not args.mql5_dir:
        raise SystemExit("pass --mql5-dir or set MQL5_DIR")
    mql5_dir = Path(args.mql5_dir).expanduser().resolve()
    if not mql5_dir.is_dir():
        raise SystemExit(f"MQL5 directory not found: {mql5_dir}")

    source_dir = Path(args.source_dir).expanduser().resolve()
    if not source_dir.is_dir():
        raise SystemExit(f"calendar source directory not found: {source_dir}")

    binaries = sorted(source_dir.glob("*_calendar*_test_res.bin"))
    if not binaries:
        raise SystemExit(
            f"no *_calendar*_test_res.bin in {source_dir}; "
            "run Tools/build_calendar_bins.py or the MQL5 exporter first"
        )

    files_dir = mql5_dir / "Files"
    files_dir.mkdir(parents=True, exist_ok=True)
    for source in binaries:
        destination = files_dir / source.name
        shutil.copy2(source, destination)
        print(f"installed {source.name} ({destination.stat().st_size:,} bytes)")

    print("Recompile MultiFXEA.mq5 so #resource embeds the calendar binaries.")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
