#!/usr/bin/env python3
"""
MQL5 development helper: compile, check, deploy, list, status,
init-ini (generate a Tester INI skeleton from .mq5 inputs),
tester (headless single test or Grid optimization via an INI file).

Supports Windows 10+ natively (PowerShell) and Linux/Wine.

Paths are NEVER auto-detected.  MT5_BASE / MQL5_DIR / WINE_DISK_ROOT
are resolved in this order:

1. the project ``.env`` file (walk-up from cwd, then from the script
   directory, e.g. ``$PROJECT_ROOT/.env``; ``--env-file PATH``
   overrides the search, ``--no-env`` disables .env loading entirely),
2. the real environment variables.

In other words ``.env`` WINS over a pre-existing ``$MT5_BASE`` /
``MQL5_DIR``: the project file is the single source of truth.
The MT5 programs are taken from that configuration only —
``MT5_BASE/MetaEditor64.exe`` and ``MT5_BASE/terminal64.exe``, never
from a directory scan.  A missing ``MT5_BASE`` directory or a missing
program inside it is a hard error (exit 1) naming what is missing,
instead of a confusing downstream compile/launch failure.  Wine itself
is simply the ``wine`` binary on PATH.  WINE_DISK_ROOT is required on
Unix (Linux/macOS) only and ignored on Windows.

Usage:
    python skills/mql5/scripts/mql5_helper.py compile FILE.mq5
    python skills/mql5/scripts/mql5_helper.py check FILE.mq5
    python skills/mql5/scripts/mql5_helper.py deploy FILE.mq5
    python skills/mql5/scripts/mql5_helper.py status
    python skills/mql5/scripts/mql5_helper.py list
    python skills/mql5/scripts/mql5_helper.py init-ini FILE.mq5 [OPTS]
    python skills/mql5/scripts/mql5_helper.py tester INI [OPTS]

deploy compiles the .mq5 first, then copies the resulting .ex5 into
the correct MQL5 sub-directory (Experts / Indicators / Scripts /
Services) based on event functions found in the source code.

init-ini parses every ``input`` / ``sinput`` declaration in the .mq5
source and emits a [Tester]/[TesterInputs] INI skeleton:

* ``input`` (optimizable) → ``name=default||start||step||stop||Y|N``
* ``string`` inputs and ``sinput`` (static input) declarations → a bare
  ``name=value`` with no optimizer tail.  MT5 passes the raw right-hand
  side of a ``[TesterInputs]`` line verbatim to string inputs, so a
  ``||start||step||stop||Y|N`` tail would leak into the runtime value;
  ``sinput`` is never enumerated by the optimizer (Grid or genetic), so
  it takes a single fixed value only.  MT5's own client export writes
  string inputs bare, and the MQL5 book documents that
  ``sinput`` cannot be included in optimization.

Inputs omitted from [TesterInputs] fall back to the expert's last-used
value when that expert already ran in this instance, else to the
compiled source default — history-dependent (GIGO trap), so the
skeleton lists ALL of them.

``color`` defaults are always emitted as their DECIMAL integer
(0x00BBGGRR packing), resolving every MQL5 literal form — named
constant (``clrRed`` → 255), colour literal (``C'0,128,255'`` →
16744448), hex (``0x0000FF`` → 255) and decimal (``255``).  MT5's INI
parser silently reads a non-decimal color value as 0 (black), so
passing any literal through verbatim would run the test with the wrong
colour.  Enum / datetime identifiers that cannot be resolved from
source are still kept verbatim with a ``; TODO:`` comment.

tester runs a Strategy Tester single test or optimization headlessly
(Optimization=0: single; 1: complete Grid; 2: genetic; 3: Market Watch).
It validates the INI, uses it **in place and unmodified** (the
``/config:`` path must be space-free), creates the deepest directory of
a relative ``Report=`` value under the terminal working directory,
launches ``MT5_BASE/terminal64.exe`` in place (nothing is copied or
cloned — the install named by MT5_BASE is the runner), polls process
exit + journal + report, copies the report artifacts to -o OUTDIR and
prints the parsed summary.  The report keeps its INI name by default;
``--timestamp`` appends a run timestamp to the collected copy and
retargets the HTML's PNG references.  Pitfall list and observed error
strings: references/quick-ref-tester-automation.md.
"""

import argparse
import json
import os
import re
import shlex
import shutil
import signal
import subprocess
import sys
import time
from datetime import date, timedelta
from pathlib import Path
from typing import Optional

# ---------------------------------------------------------------------------
# Constants
# ---------------------------------------------------------------------------

TYPE_DIRS: dict[str, str] = {
    "expert": "Experts",
    "indicator": "Indicators",
    "script": "Scripts",
    "service": "Services",
    "include": "Include",
}

IS_WINDOWS = sys.platform == "win32"

# Variables loaded from the environment / project-root .env.
# WINE_DISK_ROOT is required on Unix only (Windows ignores it);
# MetaEditor64.exe and terminal64.exe are resolved under MT5_BASE.
_ENV_KEYS = ("MT5_BASE", "MQL5_DIR", "WINE_DISK_ROOT")


def _load_env(env_path: Optional[Path] = None) -> None:
    """Load MT5_BASE / MQL5_DIR / WINE_DISK_ROOT from a ``.env`` file.

    *env_path* — optional explicit path (``--env-file``).  When given,
    that file must exist (raises ``SystemExit(1)`` on missing or
    unreadable).  When ``None`` (default), walks up from ``Path.cwd()``
    and, failing that, from this script's directory — so ``status`` /
    ``compile`` / ``tester`` read the project ``.env`` no matter which
    cwd invoked them.  A miss is silent: values may still come from the
    real environment.

    Supports ``KEY="VALUE" KEY2="VALUE2"`` on one line (space-separated),
    one-var-per-line, or mixes thereof, using ``shlex.split`` for quoting.
    ``#`` comment lines (and trailing ``#`` outside quotes) are ignored.

    Resolution order: the ``.env`` file wins.  A key present in the
    loaded file OVERWRITES the same variable already exported in the
    process environment; exported values are only used as a fallback
    for keys the file does not define.
    """
    candidates: list[Path] = []
    if env_path is not None:
        env_path = Path(env_path)
        if not env_path.is_file():
            print(f"Error: --env-file not found: {env_path}")
            sys.exit(1)
        candidates.append(env_path)
    else:
        # Walk up from cwd first (a project-local .env wins), then from
        # the script directory so the shipped project .env is found even
        # when the command is run from an unrelated cwd.
        for start in (Path.cwd(), Path(__file__).resolve().parent):
            d = start
            while True:
                ef = d / ".env"
                if ef.is_file():
                    candidates.append(ef)
                    break
                parent = d.parent
                if parent == d:
                    break
                d = parent
            if candidates:
                break

    for ef in candidates:
        try:
            text = ef.read_text(encoding="utf-8", errors="replace")
        except OSError as e:
            print(f"Error: cannot read {ef}: {e}")
            sys.exit(1)
        for line in text.splitlines():
            # Parse per line: a file without a trailing newline used to
            # glue the last two assignments into one token.  comments=True
            # drops a `#` line (and trailing `# ...`), so a commented-out
            # `# MQL5_DIR=/old/path` can never win over the active line.
            for token in shlex.split(line, comments=True):
                if "=" not in token:
                    continue
                idx = token.index("=")
                key = token[:idx].strip()
                val = token[idx + 1 :]
                if key in _ENV_KEYS:
                    # .env wins over a pre-exported variable (documented order).
                    os.environ[key] = val


# ---------------------------------------------------------------------------
# Path resolution  — STRICTLY from env / .env.  No directory guessing.
# ---------------------------------------------------------------------------


def _resolve_paths() -> tuple[Path, Path]:
    """Return (MT5_BASE, MQL5_DIR) resolved by ``_load_env`` + the environment.

    Both values are required — the script never scans Program Files or
    walks the cwd tree for an MQL5 installation.  When a value is
    missing it exits with an error naming the variable, instead of
    guessing: a guessed path surfaces much later as a confusing
    terminal/journal failure.
    """
    missing = [
        k for k in ("MT5_BASE", "MQL5_DIR") if not os.environ.get(k)
    ]
    if missing:
        print(
            "Error: required variable(s) not set: "
            + ", ".join(missing)
        )
        print(
            "  Define them in the project-root `.env` (preferred), or "
            "export them in the environment, e.g.:"
        )
        print('    MT5_BASE="C:/Program Files/MetaTrader 5"')
        print('    MQL5_DIR="C:/Program Files/MetaTrader 5/MQL5"')
        sys.exit(1)
    return Path(os.environ["MT5_BASE"]), Path(os.environ["MQL5_DIR"])


# ---------------------------------------------------------------------------
# Module-level defaults — see _apply_paths() / main() for actual logic.
# These placeholders exist only so `from mql5_helper import MT5_BASE` does
# not blow up; main() always re-resolves and assigns before any command.
# ---------------------------------------------------------------------------
MT5_BASE: Path = Path()
MQL5_DIR: Path = Path()


def _apply_paths(env_path: Optional[Path] = None) -> None:
    """Load ``.env`` (if needed) and re-resolve ``MT5_BASE`` / ``MQL5_DIR``.

    Updates module globals so all commands see the latest values.
    """
    _load_env(env_path)
    global MT5_BASE, MQL5_DIR
    MT5_BASE, MQL5_DIR = _resolve_paths()

# ---------------------------------------------------------------------------
# Path helpers
# ---------------------------------------------------------------------------


def _to_editor_path(path: Path) -> str:
    """Return *path* in the format the MetaEditor CLI expects.

    On Windows native: the native path (backslashes).
    On Unix/Wine: prefix with ``WINE_DISK_ROOT`` (the drive letter
    that maps to ``/`` under Wine, e.g. ``Z``) and keep forward
    slashes, e.g. ``Z://home/USER/path/to/file.mq5``.  Requires
    WINE_DISK_ROOT to be set; missing it is an error (never guessed
    from the Wine prefix).
    """
    if IS_WINDOWS:
        return str(path)
    drive = os.environ.get("WINE_DISK_ROOT", "").strip()
    if not drive:
        print(
            "Error: WINE_DISK_ROOT is not set. "
            "Set it in the project-root `.env` (the drive letter that "
            "maps to `/` under Wine, e.g. `Z`)."
        )
        sys.exit(1)
    drive = drive.rstrip(":")  # tolerate "Z:" as well as "Z"
    # Absolute path with forward slashes, prefixed by the drive letter
    # and a double slash:  Z://home/user/...
    return f"{drive}://{path.as_posix().removeprefix('/')}"


def _require_mt5_dir() -> Optional[Path]:
    """Return ``MT5_BASE`` when it is an existing directory, else None.

    The message separates the two failure modes that need different
    fixes: the configured install directory is missing (fix ``.env``)
    versus a program missing inside it (install / deploy it).
    """
    if MT5_BASE.is_dir():
        return MT5_BASE
    print(f"Error: MT5_BASE does not exist: {MT5_BASE}")
    print("  Fix MT5_BASE in the project-root `.env`.")
    return None


def _build_editor_cmd(editor: Path, flags: list[str]) -> list[str]:
    """Return ``subprocess.run`` command args for the target platform."""
    if IS_WINDOWS:
        return [str(editor), *flags]
    return ["wine", str(editor), *flags]


# ---------------------------------------------------------------------------
# Type detection
# ---------------------------------------------------------------------------


def detect_type(file_path: Path) -> str:
    """Infer program type from path segments."""
    for p in file_path.parts:
        pl = p.lower()
        if pl in ("experts", "advisor", "advisors"):
            return "expert"
        if pl in ("indicators",):
            return "indicator"
        if pl in ("scripts",):
            return "script"
        if pl in ("services",):
            return "service"
        if pl in ("include",):
            return "include"
    return "expert"


# Event-function / property signatures that uniquely identify each MQL5
# program type.  A match in the source content takes priority over the
# path-based guess from detect_type().
#
# Detection order matters: services are checked FIRST because they also
# contain OnTimer (shared with experts) — the #property service directive
# is the decisive signal.

_SERVICE_MARKERS: list[str] = [
    r"#property\s+service",
]


def detect_type_from_source(file_path: Path) -> str:
    """Detect program type by analysing the ``.mq5`` source content.

    Reads the source file once and checks for event functions and
    preprocessor directives that are unique to each program type.

    Detection rules (in order of priority):

    1. **Service** — ``#property service`` present  →  ``service``
    2. **Service** — ``OnStart`` + ``OnTimer`` + ``OnDeinit``
       (no ``OnTick`` / ``OnCalculate``)  →  ``service``
    3. **Indicator** — ``OnCalculate`` present  →  ``indicator``
    4. **Expert** — ``OnTick`` present  →  ``expert``
    5. **Script** — ``OnStart`` present  →  ``script``
    6. Fallback: ``expert``

    Returns a key that maps to ``TYPE_DIRS`` (``expert``, ``indicator``,
    ``script``, ``service``).
    """
    import re

    try:
        text = file_path.read_text(encoding="utf-8", errors="replace")
    except OSError:
        return "expert"

    # --- service markers -------------------------------------------------
    for pat in _SERVICE_MARKERS:
        if re.search(pat, text):
            return "service"

    # Collect which named events appear in the source
    has = {name: False for name in (
        "OnStart", "OnTimer", "OnDeinit", "OnTick",
        "OnTrade", "OnChartEvent", "OnCalculate",
    )}
    for name in has:
        if re.search(rf"\b{name}\b", text):
            has[name] = True

    # Service heuristic: OnStart + OnTimer + OnDeinit, but no OnTick/OnCalculate
    if has["OnStart"] and has["OnTimer"] and has["OnDeinit"]:
        if not has["OnTick"] and not has["OnCalculate"]:
            return "service"

    # --- indicator (OnCalculate is unique to indicators) -----------------
    if has["OnCalculate"]:
        return "indicator"

    # --- expert (OnTick is unique to experts) ---------------------------
    if has["OnTick"]:
        return "expert"

    # --- script (OnStart only, no timer/service signals) ----------------
    if has["OnStart"]:
        return "script"

    return "expert"


def resolve_type(src: Path) -> str:
    """Return the program type, preferring source-content analysis.

    If *src* is a ``.mq5`` file, the content is scanned for event
    functions / ``#property service``.  Falls back to path-based
    ``detect_type()`` if the content scan cannot decide.
    """
    if src.suffix.lower() == ".mq5":
        return detect_type_from_source(src)
    return detect_type(src)


def _find_editor() -> Optional[Path]:
    """Return the MetaEditor executable under ``MT5_BASE``, or None."""
    for name in ("MetaEditor64.exe", "MetaEditor.exe"):
        p = MT5_BASE / name
        if p.is_file():
            return p
    return None


def _require_editor() -> Path:
    """Return MetaEditor from ``MT5_BASE`` or exit with an error.

    The editor is never searched for elsewhere: ``MT5_BASE`` (from the
    project ``.env`` or the environment) is the only source, and a
    missing install or executable is a hard error instead of a
    confusing downstream compile failure.
    """
    if _require_mt5_dir() is None:
        sys.exit(1)
    editor = _find_editor()
    if editor is None:
        print(f"Error: MetaEditor64.exe not found in MT5_BASE: {MT5_BASE}")
        print("  Check MT5_BASE in the project-root `.env`.")
        sys.exit(1)
    return editor


# ---------------------------------------------------------------------------
# Compile-freshness check
# ---------------------------------------------------------------------------


def _check_timestamps(
    t_before: float,
    ex5_path: Path,
    log_path: Path,
    *,
    expect_ex5: bool,
) -> bool:
    """Return True if expected outputs are fresher than *t_before*.

    *expect_ex5* — True for ``compile`` (must produce ``.ex5``);
    False for ``check`` (``.ex5`` optional, ``.log`` mandatory).

    Prints diagnostic messages on failure.
    """
    issues: list[str] = []

    if expect_ex5:
        if ex5_path.exists() and ex5_path.stat().st_mtime > t_before:
            print(f"  ✓ {ex5_path}  ({ex5_path.stat().st_mtime - t_before:.1f}s after start)")
        else:
            what = "not found" if not ex5_path.exists() else "stale (mtime before compile)"
            issues.append(f"  ✗ {ex5_path} — {what}")

    if log_path.exists() and log_path.stat().st_mtime > t_before:
        print(f"  ✓ {log_path}  ({log_path.stat().st_mtime - t_before:.1f}s after start)")
    else:
        what = "not found" if not log_path.exists() else "stale (mtime before compile)"
        issues.append(f"  ✗ {log_path} — {what}")

    if issues:
        print("\n".join(issues))
        return False
    return True


def _print_log(log_path: Path, label: str = "Compilation log") -> None:
    """Print last 30 lines of a MetaEditor ``.log`` file.

    MetaEditor logs are UTF-16LE on Windows; auto-detect encoding.
    """
    try:
        raw = log_path.read_bytes()
    except OSError:
        return
    # Detect UTF-16LE BOM (\xff\xfe) or null-byte pattern
    if raw[:2] == b"\xff\xfe" or b"\x00" in raw[: min(len(raw), 1024)]:
        log_text = raw.decode("utf-16-le", errors="replace")
    else:
        log_text = raw.decode("utf-8", errors="replace")
    lines = log_text.strip().splitlines()
    if lines:
        print(f"\n{label} ({len(lines)} lines):")
        for line in lines[-30:]:
            print(f"  {line}")


# ---------------------------------------------------------------------------
# Core: run editor on the SOURCE path + freshness check
# ---------------------------------------------------------------------------


def _run_editor(src: Path, extra_flags: list[str], *, expect_ex5: bool) -> int:
    """Invoke MetaEditor on *src* directly (no deploy) and verify freshness.

    Compiles the source file in place — it does NOT copy *src* into the
    MQL5 tree.  Output artifacts (``.ex5`` / ``.log``) land next to the
    source, matching MetaEditor's CLI behaviour.  Use ``deploy`` if you
    want the file copied into the MQL5 directory first.

    *extra_flags* — additional CLI flags for the editor (e.g. ``/s``).
    *expect_ex5* — True for ``compile``, False for ``check``.

    On Windows, MetaEditor64.exe returns immediately and compiles in the
    background; we poll for the ``.log`` file with a 30 s timeout.
    On Wine, the GUI runs synchronously so ``subprocess.run`` blocks until
    the compile finishes.
    """
    src = src.resolve()
    if not src.is_file():
        print(f"Error: {src} not found")
        return 1

    editor = _require_editor()

    # Pre-remove stale outputs so they can't fake freshness
    t_before = time.time()
    ex5_path = src.with_suffix(".ex5")
    log_path = src.with_suffix(".log")
    for p in (ex5_path, log_path):
        if p.exists():
            p.unlink()

    # Build command — compile_arg points at the SOURCE file path.
    # NOTE: do NOT wrap the path in double quotes here.  With
    # subprocess we pass a pre-split argv list; wine (Linux/macOS)
    # and CreateProcess (Windows) receive each element as exactly one
    # argument, and literal `"` characters become part of the path
    # string MetaEditor sees, making it unresolvable.  Quoting is the
    # shell's job, and we are not going through a shell.
    compile_arg = f'/compile:{_to_editor_path(src)}'
    cmd = _build_editor_cmd(editor, [compile_arg, "/log", *extra_flags])
    print(f"Running: {' '.join(cmd)}")

    # Run editor
    try:
        if IS_WINDOWS:
            # MetaEditor outputs UTF-16 binary on Windows; don't capture.
            result = subprocess.run(
                cmd,
                capture_output=False,
                timeout=60,
                cwd=str(editor.parent),
            )
        else:
            # Wine serialises GUI apps; capturing is safe.
            result = subprocess.run(
                cmd,
                capture_output=True,
                text=True,
                timeout=60,
                cwd=str(editor.parent),
            )
    except FileNotFoundError:
        if IS_WINDOWS:
            print(f"Error: {cmd[0]} not found. Check MT5_BASE in the project `.env`.")
        else:
            print(f"Error: {cmd[0]} not found. Install Wine or run on Windows.")
        return 1
    except subprocess.TimeoutExpired:
        print("Compile timed out (60s).")
        return 1

    # On Wine: show raw output immediately
    if not IS_WINDOWS:
        if result.stdout.strip():
            print(f"\n--- Editor stdout ---\n{result.stdout.rstrip()}")
        if result.stderr.strip():
            print(f"--- Editor stderr ---\n{result.stderr.rstrip()}")

    # Wait for output files (Windows: compile is async, poll up to 30 s)
    if IS_WINDOWS:
        _wait_for_compile(log_path, timeout=30)

    # Show log
    if log_path.exists():
        _print_log(log_path, "Compilation log" if expect_ex5 else "Syntax-check log")

    # Freshness verification
    print("\nFile freshness check:")
    fresh = _check_timestamps(t_before, ex5_path, log_path, expect_ex5=expect_ex5)
    if not fresh:
        print("\nCompilation may not have succeeded.  Expected output file(s) are missing")
        print("or were not updated.  Check the editor log above for errors.")
        return 1 if expect_ex5 else result.returncode
    print("  ✓ All expected outputs updated — compile succeeded\n"
          if expect_ex5 else
          "  ✓ Log updated — syntax check completed\n")
    # Success is decided by the freshness check above, NOT by the
    # subprocess returncode: on Wine, MetaEditor is a GUI app and its
    # exit code is unreliable (it can be non-zero even on success).
    return 0


def _wait_for_compile(log_path: Path, timeout: int = 30) -> None:
    """Poll for the ``.log`` file up to *timeout* seconds.

    On Windows, MetaEditor compiles asynchronously in a background GUI
    process.  We block here so the caller can check freshness afterward.
    """
    deadline = time.time() + timeout
    polled = 0.0
    while time.time() < deadline:
        if log_path.exists():
            elapsed = time.time() - (deadline - timeout)
            if polled > 0.5:
                print(f"  (waited {elapsed:.1f}s for compile output)")
            return
        time.sleep(0.3)
        polled += 0.3
    print(f"  (timed out after {timeout}s waiting for {log_path.name})")


# ---------------------------------------------------------------------------
# Commands
# ---------------------------------------------------------------------------


def cmd_compile(args: argparse.Namespace) -> int:
    """Compile an MQ5 file (produces .ex5 + .log)."""
    return _run_editor(Path(args.file), extra_flags=[], expect_ex5=True)


def cmd_check(args: argparse.Namespace) -> int:
    """Syntax-check an MQ5 file without full compilation (/s flag)."""
    return _run_editor(Path(args.file), extra_flags=["/s"], expect_ex5=False)


def cmd_deploy(args: argparse.Namespace) -> int:
    """Compile an ``.mq5`` file then deploy the resulting ``.ex5`` to MQL5.

    Steps:

    1. Compile the source ``.mq5`` (via ``_run_editor``).
    2. Analyse the source content for event functions / ``#property service``
       to determine the correct MQL5 sub-directory.
    3. Copy the ``.ex5`` file into ``MQL5_DIR/<subdir>/``.

    The destination sub-directory is chosen by ``resolve_type()``, which
    inspects the source file for type-specific markers:

    * ``#property service``  →  ``Services/``
    * ``OnCalculate``       →  ``Indicators/``
    * ``OnTick``            →  ``Experts/``
    * ``OnStart``           →  ``Scripts/``
    * fallback              →  ``Experts/``
    """
    src = Path(args.file).resolve()
    if not src.is_file():
        print(f"Error: {src} not found")
        return 1

    # --- Step 1: compile -------------------------------------------------
    print(f"Compiling {src.name} …")
    rc = _run_editor(src, extra_flags=[], expect_ex5=True)
    if rc != 0:
        print("Error: compilation failed — aborting deploy.")
        return rc

    ex5 = src.with_suffix(".ex5")
    if not ex5.is_file():
        print(f"Error: compiled .ex5 not found: {ex5}")
        return 1

    # --- Step 2: detect type from source content -------------------------
    ptype = resolve_type(src)
    dest_dir = MQL5_DIR / TYPE_DIRS.get(ptype, "Experts")
    dest_dir.mkdir(parents=True, exist_ok=True)
    dest = dest_dir / ex5.name

    # --- Step 3: copy .ex5 -----------------------------------------------
    shutil.copy2(ex5, dest)
    print(f"\nDeployed: {ex5.name} → {dest}")
    print(f"Type:     {ptype}  (detected from source content)")
    return 0


def cmd_status(args: argparse.Namespace) -> int:
    """Show MT5 / MQL5 environment status."""
    platform_label = "Windows (native)" if IS_WINDOWS else "Linux (Wine)"
    print("MQL5 Helper — Status")
    print(f"  Platform:      {platform_label}")
    print(f"  MT5 Base:      {MT5_BASE}")
    print(f"  MQL5 Dir:      {MQL5_DIR}")
    print(f"  MQL5 exists:   {MQL5_DIR.exists()}")

    if MQL5_DIR.exists():
        for subdir in ("Experts", "Indicators", "Scripts", "Services", "Include"):
            d = MQL5_DIR / subdir
            if d.exists():
                mq5 = list(d.rglob("*.mq5"))
                ex5 = list(d.rglob("*.ex5"))
                print(f"    {subdir:12s}: {len(mq5)} .mq5, {len(ex5)} .ex5")

    editor = _find_editor()
    print(f"  Editor:        {editor or f'MISSING under {MT5_BASE}'}")
    terminal = MT5_BASE / "terminal64.exe"
    print(f"  Terminal:      {terminal}")
    print(f"    Exists:      {terminal.is_file()}")

    print()
    if IS_WINDOWS:
        print("  PowerShell compile template:")
        print(f'    & "{editor or MT5_BASE / "MetaEditor64.exe"}" /compile:"path\\to\\file.mq5" /log')
    else:
        drive = os.environ.get("WINE_DISK_ROOT", "").strip().rstrip(":") or "<WINE_DISK_ROOT>"
        print("  Wine compile template (WINE_DISK_ROOT drive letter + double forward slash):")
        print(f'    wine "{editor or MT5_BASE / "MetaEditor64.exe"}" /compile:"{drive}://home/USER/path/to/file.mq5" /log')
    return 0


def cmd_list(args: argparse.Namespace) -> int:
    """List MQ5 source files in the MQL5 directory."""
    if not MQL5_DIR.exists():
        print(f"MQL5 directory not found: {MQL5_DIR}")
        return 1

    for subdir in ("Experts", "Indicators", "Scripts", "Services"):
        d = MQL5_DIR / subdir
        if not d.is_dir():
            continue
        files = sorted(d.rglob("*.mq5"))
        if files:
            print(f"\n{subdir}/")
            for f in files:
                rel = f.relative_to(d)
                print(f"  {rel}")
    return 0


# ---------------------------------------------------------------------------
# Tester automation — terminal64.exe /portable /config:<INI>
#
# Pitfall list this code encodes (details + error strings:
# references/quick-ref-tester-automation.md):
#   1. [Tester] Report=<name> writes <name>.htm(l) + PNGs into the
#      TERMINAL WORKING DIRECTORY (install root for /portable), not
#      the process CWD / MQL5\Files / the INI's dir.  A relative
#      Report= value is resolved against the terminal working directory,
#      so its deepest subdirectory must exist BEFORE launch.
#   2. /config:<path> must be a Windows-style ABSOLUTE path and
#      SPACE-FREE — a quoted path with spaces makes the terminal log
#      `cannot load config "..."` and boot as a plain GUI.  The INI is
#      used in place; no normalized copy is staged.
#   3. Single-instance lock: the install named by MT5_BASE IS the
#      runner. Nothing is copied or cloned; close any GUI terminal on
#      that install before a headless run, or the lock makes the launch
#      hang/fail far from the cause.
#   4. UseLocal=1 is REQUIRED or no local agent spawns and the run
#      silently never starts.
#   5. [TesterInputs] lines are name=value||start||step||stop||Y|N, or a
#      bare name=value for string inputs and sinput (MT5-native form, no
#      optimizer tail). Omitted inputs fall back to the
#      expert's last-used value if it ran before, else the source default.
#   6. Launch detached; completion = process exit + journal
#      successful test/optimization journal + report file present.
#      Optimization writes XML rather than HTML + PNGs. Poll, never sleep.
#   7. Journal logs\YYYYMMDD.log is UTF-16LE — decode before parsing.
#   8. ForwardMode!=0 does NOT yield two-phase reports here: MT5 splits
#      the date range, but only one report file is collected, and which
#      phase it covers is not documented (warned up front).
# ---------------------------------------------------------------------------

_TESTER_REQUIRED_KEYS = ("Expert", "Symbol", "Period", "FromDate", "ToDate")

MODEL_ENUM = {
    "0": "every tick (generated)",
    "1": "1-minute OHLC",
    "2": "open prices only",
    "4": "every tick based on real ticks (falls back to generated ticks "
         "when the broker history has none)",
}

OPTIMIZATION_ENUM = {
    "0": "disabled (single test)",
    "1": "slow complete algorithm (Grid / exhaustive parameter combinations)",
    "2": "fast genetic algorithm",
    "3": "all symbols selected in Market Watch",
}

# Artifact suffixes MT5 writes next to the report .htm(l) (pitfall #1).
_REPORT_PNG_SUFFIXES = (".png", "-hst.png", "-mfemae.png", "-holding.png")


def _posix_to_win(path: Path) -> str:
    """Convert a POSIX path to a Windows path for MT5 CLI flags.

    Strategy 1: if *path* lives under a ``<prefix>/drive_X`` directory,
    map it to ``X:\\...`` (deterministic, no wine call).
    Strategy 2 (fallback): ask ``winepath -w``.
    The result must be absolute and SPACE-FREE for /config: (pitfall #2).
    """
    path = path.resolve()
    for parent in (path, *path.parents):
        m = re.fullmatch(r"drive_([A-Za-z])", parent.name)
        if m:
            rel = path.relative_to(parent)
            return f"{m.group(1).upper()}:\\{rel.as_posix().replace('/', chr(92))}"
    try:
        r = subprocess.run(
            ["winepath", "-w", str(path)],
            capture_output=True, text=True, timeout=30,
        )
        if r.returncode == 0 and r.stdout.strip():
            return r.stdout.strip().splitlines()[0]
    except (OSError, subprocess.TimeoutExpired):
        pass
    return str(path)  # last resort; caller validates


def _win_to_posix(win_path: str) -> Optional[Path]:
    """Map an absolute Windows path from the INI to a host path.

    Used only for an absolute ``[Tester] Report=`` value.  On Wine,
    ``winepath -u`` handles any drive mapping; on Windows the path is
    already native.
    """
    if IS_WINDOWS:
        return Path(win_path)
    try:
        r = subprocess.run(
            ["winepath", "-u", win_path],
            capture_output=True, text=True, timeout=30,
        )
        if r.returncode == 0 and r.stdout.strip():
            return Path(r.stdout.strip().splitlines()[0])
    except (OSError, subprocess.TimeoutExpired):
        pass
    return None


def _resolve_report_target(
    tester: dict[str, str], run_dir: Path
) -> tuple[Path, str]:
    """Resolve ``[Tester] Report=`` to (host report dir, file basename).

    A relative value is resolved against *run_dir* — the terminal
    working directory (pitfall #1) — not the process CWD or the INI's
    directory.  The directory is NOT created here; the caller does that
    before launching.  A missing ``Report=`` falls back to *run_dir*
    with an empty basename (MT5's ``ReportTester-*`` fallback).
    """
    raw = (tester.get("Report") or "").strip().strip('"')
    if not raw:
        return run_dir, ""
    norm = raw.replace("\\", "/")
    base = norm.rsplit("/", 1)[-1]
    if re.match(r"^[A-Za-z]:/", norm) or norm.startswith("/"):
        abs_dir = norm.rsplit("/", 1)[0] if "/" in norm else norm
        host = _win_to_posix(abs_dir)
        if host is not None:
            return host, base
        print(f"Warn: cannot map absolute Report dir {abs_dir!r} to a host path; "
              "searching the terminal working directory instead")
        return run_dir, base
    rel_dir = Path(norm).parent
    return (run_dir / rel_dir) if str(rel_dir) != "." else run_dir, base


def _parse_ini_sections(text: str) -> dict[str, dict[str, str]]:
    """Parse INI text into {section: {key: value}} (comments skipped)."""
    sections: dict[str, dict[str, str]] = {}
    cur: Optional[dict[str, str]] = None
    for raw in text.splitlines():
        line = raw.strip()
        if not line or line.startswith(";") or line.startswith("#"):
            continue
        if line.startswith("[") and line.endswith("]"):
            cur = sections.setdefault(line[1:-1].strip(), {})
            continue
        if cur is None or "=" not in line:
            continue
        k, _, v = line.partition("=")
        cur[k.strip()] = v.strip()
    return sections


def _read_ini_text(path: Path) -> str:
    """Read an INI text, sniffing a UTF-16 BOM.

    The MT5 GUI exports configs as UTF-16LE + BOM while this helper
    historically decoded UTF-8 only, so a native export failed with
    ``no [Tester] section found``.  Both encodings are accepted on
    read, and the original file is passed to MT5 untouched.
    """
    raw = path.read_bytes()
    if raw[:2] in (b"\xff\xfe", b"\xfe\xff"):
        return raw.decode("utf-16", errors="replace")
    return raw.decode("utf-8-sig", errors="replace")


def _validate_tester_inputs_lines(lines: list[str]) -> list[str]:
    """Return error strings for malformed [TesterInputs] lines (pitfall #5).

    Two shapes are legal: the 5-segment optimizer form
    ``name=value||start||step||stop||Y|N`` and the bare ``name=value``
    form MT5 itself writes for ``string`` inputs (and this helper for
    ``sinput``) — no range, never optimized.
    """
    errors: list[str] = []
    in_inputs = False
    for i, raw in enumerate(lines, 1):
        s = raw.strip()
        if s.lower().startswith("[testerinputs]"):
            in_inputs = True
            continue
        if s.startswith("["):
            in_inputs = False
            continue
        if not in_inputs or not s or s.startswith(";"):
            continue
        parts = s.split("||")
        if len(parts) == 5:
            # Optimizer form: name=value||start||step||stop||Y|N
            if parts[4].strip().upper() not in ("Y", "N"):
                errors.append(
                    f"  [TesterInputs] line {i}: {s!r} — must be "
                    f"name=value||start||step||stop||Y|N or bare name=value"
                )
            continue
        # Bare name=value (MT5-native for string inputs / sinput).  The
        # value may itself contain "||", so only the 5-segment shape is
        # held to the optimizer grammar.  Empty value is legal (empty
        # string input); an empty name is not.
        if "=" not in s or not s.partition("=")[0].strip():
            errors.append(
                f"  [TesterInputs] line {i}: {s!r} — must be "
                f"name=value||start||step||stop||Y|N or bare name=value"
            )
    return errors


def _resolve_expert_host(expert_value: str) -> Optional[Path]:
    """Resolve [Tester] Expert= to an existing .ex5 under host MQL5/Experts."""
    rel = expert_value.replace("\\", "/").lstrip("/")
    p = MQL5_DIR / "Experts" / rel
    if p.is_file():
        return p
    experts = MQL5_DIR / "Experts"
    if experts.is_dir():
        hits = sorted(experts.rglob(Path(rel).name))
        if hits:
            return hits[0]
    return None


def _validate_tester_ini(
    ini_path: Path, sections: dict[str, dict[str, str]]
) -> tuple[list[str], list[str]]:
    """Validate a tester INI. Returns (errors, warnings)."""
    errors: list[str] = []
    warnings: list[str] = []
    tester = sections.get("Tester")
    if tester is None:
        return (["  no [Tester] section found"], warnings)
    for key in _TESTER_REQUIRED_KEYS:
        if not tester.get(key):
            errors.append(f"  [Tester] missing required key: {key}")
    if tester.get("UseLocal") == "0":
        errors.append(
            "  [Tester] UseLocal=0 — no local agent will spawn and the run "
            "silently never starts; set UseLocal=1"
        )
    elif "UseLocal" not in tester:
        warnings.append(
            "  [Tester] UseLocal missing — add UseLocal=1 to the INI, or the "
            "run may never spawn a local agent (the INI is used as-is)"
        )
    if "ReplaceReport" not in tester:
        warnings.append(
            "  [Tester] ReplaceReport missing — an existing report of the same "
            "name may not be overwritten; add ReplaceReport=1 to the INI"
        )
    if "ShutdownTerminal" not in tester:
        warnings.append(
            "  [Tester] ShutdownTerminal missing — the terminal may stay open "
            "after the test and the helper waits for --timeout; add "
            "ShutdownTerminal=1 to the INI"
        )
    if not tester.get("Report"):
        warnings.append(
            "  [Tester] Report missing — MT5 may save no report at all; add "
            "Report=<base name> to the INI"
        )
    forward = (tester.get("ForwardMode") or "0").strip()
    if forward not in ("", "0"):
        warnings.append(
            f"  [Tester] ForwardMode={forward} — you will NOT get both phases as "
            "two reports: MT5 splits FromDate..ToDate and the helper collects a "
            "single report file. Which phase that file describes is not "
            "documented (observed runs wrote one report only). Use "
            "ForwardMode=0 for one unambiguous phase."
        )
    model = tester.get("Model", "0")
    if model not in MODEL_ENUM:
        errors.append(
            f"  [Tester] Model={model} unsupported (expected 0, 1, 2, 4: "
            + "; ".join(f"{k}={v}" for k, v in MODEL_ENUM.items()) + ")"
        )
    elif model == "4":
        warnings.append(
            "  Model=4 — every tick based on real ticks; falls back to generated "
            "ticks when the broker history has none (report's 'History Quality: "
            "0% real ticks' is the tell)"
        )
    optimization = tester.get("Optimization", "0")
    if optimization not in OPTIMIZATION_ENUM:
        errors.append(
            f"  [Tester] Optimization={optimization} invalid (expected 0-3: "
            + "; ".join(f"{k}={v}" for k, v in OPTIMIZATION_ENUM.items()) + ")"
        )
    expert = tester.get("Expert", "")
    if expert:
        host_ex5 = _resolve_expert_host(expert)
        if host_ex5 is None:
            errors.append(
                f"  [Tester] Expert={expert!r} — no such .ex5 under "
                f"{MQL5_DIR / 'Experts'} (deploy first: mql5_helper.py deploy)"
            )
    errors.extend(_validate_tester_inputs_lines(
        _read_ini_text(ini_path).splitlines()))
    return (errors, warnings)


def _rewrite_html_image_refs(path: Path, rename: dict[str, str]) -> None:
    """Retarget ``<img src="...">`` references after renaming PNG copies.

    MT5's report .htm is UTF-16LE with a BOM and points at its sibling
    PNGs by bare relative name (``src="NAME-hst.png"`` etc.), so a
    renamed report copy would show broken graphs unless the HTML is
    rewritten in place.  The original encoding/BOM is preserved.
    """
    raw = path.read_bytes()
    if raw[:2] == b"\xff\xfe":
        text = raw[2:].decode("utf-16-le", errors="replace")
        enc, bom = "utf-16-le", b"\xff\xfe"
    elif raw[:2] == b"\xfe\xff":
        text = raw[2:].decode("utf-16-be", errors="replace")
        enc, bom = "utf-16-be", b"\xfe\xff"
    else:
        text = raw.decode("utf-8-sig", errors="replace")
        enc = "utf-8"
        bom = b"\xef\xbb\xbf" if raw[:3] == b"\xef\xbb\xbf" else b""
    changed = False
    for old, new in rename.items():
        if old in text:
            text = text.replace(old, new)
            changed = True
    if changed:
        path.write_bytes(bom + text.encode(enc))


def _collect_report(
    report: Path, outdir: Path, stem: str, *, optimization: bool
) -> tuple[Path, list[str]]:
    """Copy *report* (+ its PNG siblings) into *outdir*; return (dest, files).

    *stem* is the collected base name — normally the report's own stem,
    so the INI's ``Report=`` name is preserved.  MT5 writes the PNGs next
    to the report and the .htm references them by bare relative name, so
    a renamed copy renames the PNGs too and retargets the HTML.
    """
    outdir.mkdir(parents=True, exist_ok=True)
    dest = outdir / f"{stem}{report.suffix}"
    shutil.copy2(report, dest)
    artifacts = [str(dest)]
    if not optimization:
        rename_map: dict[str, str] = {}
        for suf in _REPORT_PNG_SUFFIXES:
            src = report.parent / f"{report.stem}{suf}"
            if not src.is_file():
                continue
            new_name = f"{stem}{src.name[len(report.stem):]}"
            shutil.copy2(src, outdir / new_name)
            artifacts.append(str(outdir / new_name))
            rename_map[src.name] = new_name
        if report.suffix.lower() in (".htm", ".html") and stem != report.stem:
            _rewrite_html_image_refs(dest, rename_map)
    return dest, artifacts


def _read_maybe_utf16(path: Path) -> str:
    """Read a log file, decoding UTF-16LE when BOM/NUL pattern present."""
    return _read_journal_since(path, 0)


def _read_journal_since(path: Path, byte_offset: int = 0) -> str:
    """Read a journal from *byte_offset*, returning text appended after it.

    UTF-16LE stores 2 bytes per character, so the byte offset is divided
    by 2 to get the character offset before slicing.
    """
    try:
        raw = path.read_bytes()
    except OSError:
        return ""
    if raw[:2] == b"\xff\xfe" or b"\x00" in raw[: min(len(raw), 1024)]:
        text = raw.decode("utf-16-le", errors="replace")
        return text[byte_offset // 2:]
    text = raw.decode("utf-8", errors="replace")
    return text[byte_offset:]


# Terminal journal names are YYYYMMDD.log.  Anything else in logs/ (e.g.
# metaeditor.log, written when the EA is compiled) is NOT a terminal
# journal: mistaking it for one throws away the byte baseline and makes
# the day's stale journal lines look like this run's evidence.
_JOURNAL_RE = re.compile(r"\d{8}\.log", re.IGNORECASE)


def _journal_files(run_dir: Path) -> list[Path]:
    """Return the terminal journals (``YYYYMMDD.log``) under run_dir/logs."""
    logs = run_dir / "logs"
    if not logs.is_dir():
        return []
    return [p for p in logs.glob("*.log") if _JOURNAL_RE.fullmatch(p.name)]


def _newest_journal(run_dir: Path, since: float) -> Optional[Path]:
    """Newest terminal journal modified after *since* (epoch sec)."""
    hits = [p for p in _journal_files(run_dir) if p.stat().st_mtime >= since - 5]
    return max(hits, key=lambda p: p.stat().st_mtime) if hits else None


def _journal_key_lines(text: str) -> list[str]:
    """Extract the decision-relevant journal lines (pitfall #7)."""
    markers = (
        "automatic testing started",
        "last test passed",
        "automatic optimization started",
        "complete optimization started",
        "genetic optimization started",
        "optimization finished",
        "optimization done",
        "optimization stopped",
        "optimization cancelled",
        "new records saved to cache",
        "cannot load config",
        "exit with code",
        "no history",
        "tester agent",
    )
    return [
        ln.strip()
        for ln in text.splitlines()
        if any(m in ln for m in markers)
    ]


def _locate_report(
    run_dir: Path,
    report_dir: Path,
    report_name: str,
    since: float,
    *,
    optimization: bool = False,
) -> Optional[Path]:
    """Find HTML (single test) or XML (optimization) for this run.

    *report_dir* is where ``[Tester] Report=`` puts the file (the
    terminal working directory by default, or a subdirectory of it —
    pitfall #1).  Prefer the Report= stem, then MT5's
    ReportTester-/ReportOptimizer- fallback; never collect an unrelated
    file or a forward report.
    """
    def _newer(p: Path) -> bool:
        try:
            return p.stat().st_mtime >= since
        except OSError:
            return False

    def _search(directory: Path) -> Optional[Path]:
        if not directory.is_dir():
            return None
        suffixes = {".xml"} if optimization else {".htm", ".html"}
        stem = re.sub(r"\.(?:xml|html?)$", "", report_name, flags=re.IGNORECASE)
        cands = [p for p in directory.iterdir()
                 if p.is_file() and p.suffix.lower() in suffixes and _newer(p)]
        named = [p for p in cands if p.stem == stem]
        prefix = "ReportOptimizer-" if optimization else "ReportTester-"
        pool = named or [
            p for p in cands
            if p.stem.lower().startswith(prefix.lower())
            and not p.stem.lower().endswith(".forward")
            and "-forward-" not in p.stem.lower()
        ]
        return max(pool, key=lambda p: p.stat().st_mtime) if pool else None

    found = _search(report_dir)
    if found is None and report_dir != run_dir:
        # Defensive: a Report= subdirectory was expected, but MT5 wrote
        # into the working directory anyway.
        found = _search(run_dir)
    return found


def _kill_tester_agents() -> None:
    """Kill orphan ``metatester64.exe`` agents left by a killed terminal.

    On Wine the Windows test agent is spawned through wineserver, so
    ``killpg`` on the wine client does NOT reap it.  A surviving agent
    keeps the tester IPC busy and makes later runs stop at
    ``automatic testing started`` without saving a report (observed
    build 6230).  This helper only runs with no GUI terminal on the
    install, so killing all agents in the prefix is safe here.
    """
    cmd = (["taskkill", "/F", "/IM", "metatester64.exe"]
           if IS_WINDOWS
           else ["wine", "taskkill", "/F", "/IM", "metatester64.exe"])
    try:
        subprocess.run(
            cmd, stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL, timeout=20,
        )
    except (OSError, subprocess.TimeoutExpired):
        pass


def _kill_tree(popen: subprocess.Popen) -> None:
    """Terminate the detached terminal process group (POSIX: killpg)."""
    if IS_WINDOWS:
        popen.terminate()
        _kill_tester_agents()
        return
    try:
        os.killpg(os.getpgid(popen.pid), signal.SIGTERM)
    except (ProcessLookupError, PermissionError):
        _kill_tester_agents()
        return
    time.sleep(3)
    try:
        os.killpg(os.getpgid(popen.pid), signal.SIGKILL)
    except (ProcessLookupError, PermissionError):
        pass
    _kill_tester_agents()


def cmd_tester(args: argparse.Namespace) -> int:
    """Headless test/optimization: validate → prepare → launch → poll → collect."""
    ini = Path(args.ini).resolve()
    if not ini.is_file():
        print(f"Error: INI not found: {ini}")
        return 1
    text = _read_ini_text(ini)
    sections = _parse_ini_sections(text)
    errors, warnings = _validate_tester_ini(ini, sections)
    for w in warnings:
        print(f"Warn:{w}")
    if errors:
        print("Error: INI validation failed:")
        print("\n".join(errors))
        return 1

    tester = sections["Tester"]
    optimization_mode = tester.get("Optimization", "0")
    optimization = optimization_mode != "0"
    print(f"Tester mode: {OPTIMIZATION_ENUM[optimization_mode]}")
    expert_rel = tester["Expert"].replace("\\", "/")
    ea_stem = Path(expert_rel).stem
    ts = time.strftime("%Y%m%d-%H%M%S")

    # --- runner: the MT5 install named by MT5_BASE (no copy) ------------
    # The install IS the runner: nothing is cloned or copied.  Its paths
    # come from the project `.env` / environment only — a missing
    # terminal is a hard error, never a search.
    if _require_mt5_dir() is None:
        return 1
    run_dir = MT5_BASE.resolve()
    terminal = run_dir / "terminal64.exe"
    if not terminal.is_file():
        print(f"Error: terminal64.exe not found in MT5_BASE: {run_dir}")
        print("  Check MT5_BASE in the project-root `.env`.")
        return 1

    # --- use the original INI in place, unmodified ----------------------
    # No normalized copy is staged: the INI's own Report= (and every other
    # key) is what MT5 sees.  /config: still needs a Windows-style ABSOLUTE
    # SPACE-FREE path (pitfall #2) — that constraint now applies to the
    # caller's INI location.
    report_dir, report_base = _resolve_report_target(tester, run_dir)
    try:
        report_dir.mkdir(parents=True, exist_ok=True)
    except OSError as e:
        print(f"Error: cannot create report directory {report_dir}: {e}")
        return 1
    print(f"INI (used in place, unmodified): {ini}")
    if report_dir != run_dir:
        print(f"Report dir (pitfall #1): {report_dir}")
    win_cfg = _posix_to_win(ini)
    if " " in win_cfg:
        print(
            f"Error: INI path contains spaces: {win_cfg}\n"
            "  MT5 cannot load a /config: path with spaces even when quoted "
            "(pitfall #2). Move the INI to a space-free directory and re-run."
        )
        return 1

    # --- launch command ---------------------------------------------------
    cmd = [str(terminal)] if IS_WINDOWS else ["wine", str(terminal)]
    cmd += ["/portable", f"/config:{win_cfg}"]
    print(f"Launch: {' '.join(cmd)}")
    print(f"Working dir (pitfall #1): {run_dir}")
    if args.dry_run:
        print("Dry run — stopping before launch.")
        return 0

    # --- launch detached (pitfall #6) -------------------------------------
    # Snapshot BEFORE launch so fast runs cannot hide their first journal lines.
    t_launch = time.time()
    # Baseline is per journal FILE: logs/YYYYMMDD.log is cumulative for the
    # day, so only bytes appended after the snapshot count as evidence.
    journal_offsets = {p.name: p.stat().st_size for p in _journal_files(run_dir)}
    # Optimization completion is in tester/logs, not the terminal journal.
    tester_log_dirs = [run_dir / "tester" / "logs", run_dir / "Tester" / "logs"]

    def _tester_journals() -> list[Path]:
        return sorted(
            p for d in tester_log_dirs for p in d.glob("*.log")
            if _JOURNAL_RE.fullmatch(p.name)
        )

    tester_offsets = {p: p.stat().st_size for p in _tester_journals()}
    try:
        proc = subprocess.Popen(
            cmd,
            cwd=str(run_dir),
            stdin=subprocess.DEVNULL,
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
            start_new_session=not IS_WINDOWS,
        )
    except OSError as e:
        print(f"Error: launch failed: {e}")
        return 1
    print(f"Launched pid={proc.pid}; polling (timeout {args.timeout}s) …")

    status = "timeout"
    seen_events: set[str] = set()
    journal_path: Optional[Path] = None
    # Journal baseline: logs/YYYYMMDD.log is CUMULATIVE for the day, so a
    # naive full-file grep sees this morning's stale `cannot load config`
    # lines and aborts a healthy launch. Only content appended after the
    # launch (bytes past the baseline offset, or a newly-created file)
    # counts as evidence.
    try:
        deadline = t_launch + args.timeout
        while time.time() < deadline:
            if proc.poll() is not None:
                status = "exited"
                break
            time.sleep(2)
            jp = _newest_journal(run_dir, t_launch)
            if jp is not None:
                jtext = _read_journal_since(jp, journal_offsets.get(jp.name, 0))
                if "cannot load config" in jtext and "config-load-error" not in seen_events:
                    seen_events.add("config-load-error")
                    print("FAIL: journal reports 'cannot load config' — aborting (pitfall #2)")
                    _kill_tree(proc)
                    status = "config-load-error"
                    journal_path = jp
                    break
                if "automatic testing started" in jtext and "started" not in seen_events:
                    seen_events.add("started")
                    print("Journal: automatic testing started")
                journal_path = jp
        else:
            print(f"Timeout after {args.timeout}s — killing terminal")
            _kill_tree(proc)
    except KeyboardInterrupt:
        print("\nInterrupted — killing terminal")
        _kill_tree(proc)
        return 130

    # --- post-mortem: journal + report ------------------------------------
    time.sleep(1.5)
    if journal_path is None:
        journal_path = _newest_journal(run_dir, t_launch)
    key_lines: list[str] = []
    if journal_path is not None:
        jtext = _read_journal_since(
            journal_path, journal_offsets.get(journal_path.name, 0)
        )
        key_lines = _journal_key_lines(jtext)
        print(f"\nJournal: {journal_path}")
        for ln in key_lines:
            print(f"  {ln}")
    else:
        print(f"\nWarn: no journal found under {run_dir / 'logs'}")

    tester_journals: list[str] = []
    optimization_lines: list[str] = []
    if optimization:
        for jp in _tester_journals():
            new_text = _read_journal_since(jp, tester_offsets.get(jp, 0))
            if not new_text:
                continue
            tester_journals.append(str(jp))
            lines = _journal_key_lines(new_text)
            optimization_lines.extend(lines)
            print(f"\nTester journal: {jp}")
            for ln in lines:
                print(f"  {ln}")
        key_lines.extend(optimization_lines)
        passed = any(re.search(r"optimization finished, total passes [1-9]\d*\b", ln)
                     for ln in optimization_lines)
        passed = passed and not any(
            marker in ln for ln in optimization_lines
            for marker in ("optimization stopped", "optimization cancelled")
        )
    else:
        passed = any('last test passed with result "successfully finished"' in ln
                     for ln in key_lines)
    report = _locate_report(
        run_dir, report_dir, report_base, t_launch, optimization=optimization
    )

    outdir = (
        Path(args.out).resolve() if args.out
        else Path.cwd() / f"tester-report-{ea_stem}-{ts}"
    )
    artifacts: list[str] = []
    dest_report: Optional[Path] = None
    if report is not None:
        # Report name: the INI's own name unless --report-name/--timestamp
        # asks for a different collected copy.  The INI itself is never
        # modified, so MT5 keeps writing <Report= name> in its directory.
        collect_stem = re.sub(
            r"\.(?:xml|html?)$", "",
            Path(args.report_name).name if args.report_name else report.stem,
            flags=re.IGNORECASE,
        )
        if args.timestamp:
            collect_stem = f"{collect_stem}-{ts}"
        dest_report, artifacts = _collect_report(
            report, outdir, collect_stem, optimization=optimization
        )
        print(f"\nReport: {report.name} → {dest_report}")
    elif status == "exited":
        print(
            f"\nError: no report found in {report_dir} newer than launch "
            f"(pitfall #1 — Report= lands in the terminal working dir)"
        )

    if args.json:
        print(json.dumps({
            "status": status,
            "passed": passed,
            "ea": expert_rel,
            "optimization": optimization_mode,
            "run_dir": str(run_dir),
            "ini": str(ini),
            "report_dir": str(report_dir),
            "timestamp": args.timestamp,
            "journal": str(journal_path) if journal_path else None,
            "journal_key_lines": key_lines,
            "tester_journals": tester_journals,
            "report": str(report) if report else None,
            "outdir": str(outdir) if artifacts else None,
            "artifacts": artifacts,
            "elapsed_s": round(time.time() - t_launch, 1),
        }, indent=2))
    elif passed and artifacts and dest_report is not None and not args.no_summary:
        # XML optimization vs HTML single-test summary (same interpreter).
        parser = Path(__file__).with_name(
            "parse_optimizer_report.py" if optimization else "parse_tester_report.py"
        )
        try:
            r = subprocess.run(
                [sys.executable, str(parser), "report", str(dest_report)],
                timeout=120,
            )
            if r.returncode != 0:
                print(
                    "\nWarn: summary parser failed — open the report manually: "
                    f"{dest_report}"
                )
        except (OSError, subprocess.TimeoutExpired):
            print(f"\nNote: parse the report with: {parser.name} report {dest_report}")

    if status == "timeout":
        return 2
    if status != "exited":
        return 1
    if not passed:
        return 1
    if report is None:
        return 1
    print("\nTester OK.")
    return 0


# ---------------------------------------------------------------------------
# init-ini — generate a [Tester]/[TesterInputs] skeleton from .mq5 inputs
# ---------------------------------------------------------------------------

_INPUT_RE = re.compile(
    r"^\s*(s?input)\s+([A-Za-z_]\w*)\s+([A-Za-z_]\w*)\s*=\s*(.*)$"
)
_GROUP_RE = re.compile(r'^\s*input\s+group\s+(.+?)\s*$')

_INT_TYPES = {"int", "uint", "long", "ulong", "short", "ushort", "char", "uchar"}

# MQL5 named colors (MetaEditor Help → Web colors), each value being the
# MQL5 ``color`` integer written as 0x00BBGGRR — the same order MQL5 uses
# in source (``clrRed`` = 0x0000FF = 255, ``clrBlue`` = 0xFF0000).
# Verified against MT5 build 6230 by printing (int)clrNAME for all 137
# names below; every one equals the CSS3 palette.  ``clrNONE`` is -1
# (0xFFFFFFFF), not a web color, and is added in _COLOR_VALUES.
_COLOR_BGR_HEX = """
    AliceBlue=FFF8F0         AntiqueWhite=D7EBFA      Aqua=FFFF00              Aquamarine=D4FF7F
    Beige=DCF5F5             Bisque=C4E4FF            Black=000000             BlanchedAlmond=CDEBFF
    Blue=FF0000              BlueViolet=E22B8A        Brown=2A2AA5             BurlyWood=87B8DE
    CadetBlue=A09E5F         Chartreuse=00FF7F        Chocolate=1E69D2         Coral=507FFF
    CornflowerBlue=ED9564    Cornsilk=DCF8FF          Crimson=3C14DC           Cyan=FFFF00
    DarkBlue=8B0000          DarkCyan=8B8B00          DarkGoldenrod=0B86B8     DarkGray=A9A9A9
    DarkGreen=006400         DarkKhaki=6BB7BD         DarkMagenta=8B008B       DarkOliveGreen=2F6B55
    DarkOrange=008CFF        DarkOrchid=CC3299        DarkRed=00008B           DarkSalmon=7A96E9
    DarkSeaGreen=8FBC8F      DarkSlateBlue=8B3D48     DarkSlateGray=4F4F2F     DarkTurquoise=D1CE00
    DarkViolet=D30094        DeepPink=9314FF          DeepSkyBlue=FFBF00       DimGray=696969
    DodgerBlue=FF901E        FireBrick=2222B2         ForestGreen=228B22       Fuchsia=FF00FF
    Gainsboro=DCDCDC         Gold=00D7FF              Goldenrod=20A5DA         Gray=808080
    Green=008000             GreenYellow=2FFFAD       Honeydew=F0FFF0          HotPink=B469FF
    IndianRed=5C5CCD         Indigo=82004B            Ivory=F0FFFF             Khaki=8CE6F0
    Lavender=FAE6E6          LavenderBlush=F5F0FF     LawnGreen=00FC7C         LemonChiffon=CDFAFF
    LightBlue=E6D8AD         LightCoral=8080F0        LightCyan=FFFFE0         LightGoldenrod=D2FAFA
    LightGray=D3D3D3         LightGreen=90EE90        LightPink=C1B6FF         LightSalmon=7AA0FF
    LightSeaGreen=AAB220     LightSkyBlue=FACE87      LightSlateGray=998877    LightSteelBlue=DEC4B0
    LightYellow=E0FFFF       Lime=00FF00              LimeGreen=32CD32         Linen=E6F0FA
    Magenta=FF00FF           Maroon=000080            MediumAquamarine=AACD66  MediumBlue=CD0000
    MediumOrchid=D355BA      MediumPurple=DB7093      MediumSeaGreen=71B33C    MediumSlateBlue=EE687B
    MediumSpringGreen=9AFA00 MediumTurquoise=CCD148   MediumVioletRed=8515C7   MidnightBlue=701919
    MintCream=FAFFF5         MistyRose=E1E4FF         Moccasin=B5E4FF          NavajoWhite=ADDEFF
    Navy=800000              OldLace=E6F5FD           Olive=008080             OliveDrab=238E6B
    Orange=00A5FF            OrangeRed=0045FF         Orchid=D670DA            PaleGoldenrod=AAE8EE
    PaleGreen=98FB98         PaleTurquoise=EEEEAF     PaleVioletRed=9370DB     PapayaWhip=D5EFFF
    PeachPuff=B9DAFF         Peru=3F85CD              Pink=CBC0FF              Plum=DDA0DD
    PowderBlue=E6E0B0        Purple=800080            Red=0000FF               RosyBrown=8F8FBC
    RoyalBlue=E16941         SaddleBrown=13458B       Salmon=7280FA            SandyBrown=60A4F4
    SeaGreen=578B2E          Seashell=EEF5FF          Sienna=2D52A0            Silver=C0C0C0
    SkyBlue=EBCE87           SlateBlue=CD5A6A         SlateGray=908070         Snow=FAFAFF
    SpringGreen=7FFF00       SteelBlue=B48246         Tan=8CB4D2               Teal=808000
    Thistle=D8BFD8           Tomato=4763FF            Turquoise=D0E040         Violet=EE82EE
    Wheat=B3DEF5             White=FFFFFF             WhiteSmoke=F5F5F5        Yellow=00FFFF
    YellowGreen=32CD9A
"""


def _build_color_values() -> dict[str, int]:
    """Map every ``clr*`` constant to its MQL5 color integer."""
    out: dict[str, int] = {"clrNONE": -1}
    for tok in _COLOR_BGR_HEX.split():
        name, bgr = tok.split("=")
        out["clr" + name] = int(bgr, 16)
    return out


_COLOR_VALUES = _build_color_values()


def _int32(n: int) -> Optional[int]:
    """Normalize an unsigned 32-bit color to MQL5's signed ``int`` range."""
    if n < 0:
        return n if n >= -(1 << 31) else None
    if n > 0xFFFFFFFF:
        return None
    return n - (1 << 32) if n > 0x7FFFFFFF else n


def _resolve_color(value: str) -> Optional[int]:
    """Resolve an MQL5 color literal to the decimal integer an INI/SET wants.

    Accepted forms (all verified against MT5 build 6230):

    * named constant — ``clrRed`` (case-sensitive, 137 names + ``clrNONE``)
    * colour literal — ``C'255,0,0'`` / ``C'0x00,0x80,0xFF'``
    * hex integer — ``0x0000FF``
    * decimal integer — ``255``

    A leading ``(color)`` cast is stripped first, so ``(color)0x14FF39``
    resolves too. MT5's INI parser accepts **only** the decimal integer
    for a color input: ``clrRed``, ``0x0000FF`` and ``C'255,0,0'`` are all
    read as 0 (black) without an error, so every form above is converted
    here. Returns ``None`` when the value is not one of these forms.
    """
    v = value.strip()
    cast = re.fullmatch(r"\(\s*color\s*\)\s*(.+)", v)
    if cast:
        return _resolve_color(cast.group(1))
    if v in _COLOR_VALUES:
        return _COLOR_VALUES[v]
    m = re.fullmatch(r"[Cc]'([^']*)'", v)
    if m:
        parts = [p.strip() for p in m.group(1).split(",")]
        if len(parts) != 3:
            return None
        comps: list[int] = []
        for p in parts:
            if re.fullmatch(r"0[xX][0-9A-Fa-f]+", p):
                comps.append(int(p, 16))
            elif re.fullmatch(r"\d+", p):
                comps.append(int(p))
            else:
                return None
        if any(c > 255 for c in comps):
            return None
        r, g, b = comps
        return (b << 16) | (g << 8) | r
    if re.fullmatch(r"[+-]?0[xX][0-9A-Fa-f]+", v):
        n = int(v, 16)
        return _int32(n if n >= 0 else n + (1 << 32))
    if re.fullmatch(r"[+-]?\d+", v):
        return _int32(int(v))
    return None


def _cut_value(rest: str) -> tuple[str, str]:
    """Split ``value; // comment`` respecting quotes. Returns (value, comment)."""
    q: Optional[str] = None
    end: Optional[int] = None
    i = 0
    while i < len(rest):
        ch = rest[i]
        if q:
            if ch == q:
                q = None
        elif ch in "'\"":
            q = ch
        elif ch == ";":
            end = i
            break
        elif ch == "/" and rest[i:i + 2] == "//":
            end = i
            break
        i += 1
    if end is None:
        value, tail = rest, ""
    else:
        value, tail = rest[:end], rest[end:]
    cmt = ""
    idx = tail.find("//")
    if idx >= 0:
        cmt = tail[idx + 2:].strip()
    return value.strip(), cmt


def _ini_value_step(typ: str, value: str) -> tuple[str, str, bool]:
    """Return (ini_value, step, needs_manual_check) for an input default.

    Step convention (SKILL.md §6 / pitfall #5): booleans and enums use
    step=0 (only start/stop matter); doubles 0.1; ints 1. A color default
    is resolved from every MQL5 literal form (name / C'...' / hex /
    decimal) to the decimal 0x00BBGGRR integer the INI parser requires.
    Enum identifiers can't be resolved from source — kept verbatim +
    flagged.
    """
    v = value.strip()
    m = re.fullmatch(r"[Dd]'([^']*)'", v)
    if m:
        # D'yyyy.mm.dd' → MT5 INI expects the plain date text
        return m.group(1), "0", False
    t = typ.lower()
    if t == "bool":
        return v.lower(), "0", False
    if t == "string":
        return v.strip('"'), "0", False
    if t in ("double", "float"):
        return v, "0.1", not re.fullmatch(r"-?\d+(\.\d+)?", v)
    if t in _INT_TYPES:
        return v, "1", not re.fullmatch(r"-?\d+", v)
    if t == "color":
        resolved = _resolve_color(v)
        if resolved is not None:
            return str(resolved), "0", False
        return v, "0", True
    # enum / datetime / other identifiers
    return v, "0", not re.fullmatch(r"-?\d+", v)


def _scan_mq5_inputs(src: Path) -> list[dict]:
    """Extract every input/sinput declaration from an .mq5 source."""
    try:
        text = src.read_text(encoding="utf-8", errors="replace")
    except OSError as e:
        print(f"Error: cannot read {src}: {e}")
        sys.exit(1)
    inputs: list[dict] = []
    group: Optional[str] = None
    for ln, raw in enumerate(text.splitlines(), 1):
        g = _GROUP_RE.match(raw)
        if g:
            group = g.group(1).strip().strip('"')
            continue
        m = _INPUT_RE.match(raw)
        if not m:
            continue
        kw, typ, name, rest = m.groups()
        value, comment = _cut_value(rest)
        ini_value, step, todo = _ini_value_step(typ, value)
        inputs.append({
            "name": name,
            "type": typ,
            "value": ini_value,
            "step": step,
            "comment": comment,
            "group": group,
            "sinput": kw == "sinput",
            "todo": todo,
            "line": ln,
        })
    return inputs


def cmd_init_ini(args: argparse.Namespace) -> int:
    """Generate a Tester INI skeleton listing ALL inputs of an .mq5."""
    src = Path(args.file).resolve()
    if not src.is_file():
        print(f"Error: {src} not found")
        return 1
    inputs = _scan_mq5_inputs(src)
    if not inputs:
        print(f"Error: no input declarations found in {src.name}")
        return 1

    if args.json:
        print(json.dumps(inputs, indent=2))
        return 0

    ea_stem = src.stem
    today = date.today()
    date_from = args.date_from or (today - timedelta(days=730)).strftime("%Y.%m.%d")
    date_to = args.date_to or today.strftime("%Y.%m.%d")
    report = args.report or f"{ea_stem}"
    expert = args.expert or f"{ea_stem}.ex5"

    out = Path(args.out).resolve() if args.out else src.with_suffix(".ini")
    if out.exists() and not args.force:
        print(f"Error: output exists: {out} (use --force to overwrite)")
        return 1

    lines = [
        f"; Generated by mql5_helper.py init-ini from {src.name} "
        f"at {time.strftime('%Y-%m-%d %H:%M:%S')}",
        "; Optimizable input: name=value||start||step||stop||Y|N. string",
        "; inputs and sinput (static input) are emitted BARE as name=value —",
        "; no optimizer tail (MT5-native form: a tail would leak into a",
        "; string value, and sinput is never optimized).",
        "; Inputs OMITTED from [TesterInputs] fall back to the expert's",
        "; last-used value if it ran before in this instance, else to the",
        "; compiled source default (GIGO trap), so ALL are listed here.",
        "; Color inputs are DECIMAL integers: MQL5 packs a color as",
        "; 0x00BBGGRR, so clrRed=255, clrGreen=32768, C'0,128,255'=16744448.",
        "; (MT5's INI parser reads clrRed / 0x... / C'...' as 0, silently.)",
        "; To optimize a parameter: set start/step/stop and flip the",
        "; trailing N → Y, then set Optimization=1 for complete Grid.",
        "",
        "[Tester]",
        f"Expert={expert}",
        f"Symbol={args.symbol}",
        f"Period={args.period}",
        "Optimization=0",
        f"Model={args.model}",
        f"FromDate={date_from}",
        f"ToDate={date_to}",
        "ForwardMode=0",
        f"Deposit={args.deposit}",
        f"Currency={args.currency}",
        "ProfitInPips=0",
        f"Leverage={args.leverage}",
        "ExecutionMode=500",
        "OptimizationCriterion=1",
        f"Report={report}",
        "ReplaceReport=1",
        "UseLocal=1",
        "ShutdownTerminal=1",
        "",
        "[TesterInputs]",
    ]
    cur_group: Optional[str] = None
    todos = 0
    for inp in inputs:
        if inp["group"] != cur_group:
            cur_group = inp["group"]
            if cur_group:
                lines.append(f"; --- {cur_group} ---")
        if inp["comment"]:
            lines.append(f"; {inp['comment']}")
        val, step = inp["value"], inp["step"]
        if inp["type"].lower() == "string" or inp["sinput"]:
            # Bare name=value — no start/step/stop and no Y|N flag:
            #  * string: MT5 passes the raw RHS to the EA verbatim, so a
            #    ||tail would leak into the runtime value; MT5's own
            #    client export writes strings bare.
            #  * sinput (static input): never enumerated by Grid/genetic
            #    optimization — a single fixed value is all it takes.
            lines.append(f"{inp['name']}={val}")
        else:
            lines.append(f"{inp['name']}={val}||{val}||{step}||{val}||N")
        if inp["todo"]:
            todos += 1
            if inp["type"].lower() == "color":
                hint = ("decimal color — 0x00BBGGRR integer, e.g. clrRed=255, "
                        "clrGreen=32768")
            else:
                hint = "numeric enum/datetime value"
            lines.append(
                f"; TODO: {inp['name']} ({inp['type']}) — value {val!r} cannot "
                f"be resolved; replace it with the {hint}"
            )
        if inp["sinput"]:
            lines.append(
                f"; note: {inp['name']} is sinput (static input) — bare "
                "name=value, never optimized (no Grid range)"
            )
    out.write_bytes(("\r\n".join(lines) + "\r\n").encode("utf-8"))

    print(f"Inputs parsed: {len(inputs)}  →  {out}")
    if todos:
        print(
            f"Warn: {todos} value(s) are unresolved enum/datetime/color "
            "literals — replace them with numeric values before running "
            "(see TODO comments)"
        )
    print("Next: review Symbol/Period/dates/Optimization, then run: mql5_helper.py tester " + str(out))
    return 0


# ---------------------------------------------------------------------------
# CLI entry point
# ---------------------------------------------------------------------------


def main(argv: Optional[list[str]] = None) -> int:
    global MT5_BASE, MQL5_DIR
    parser = argparse.ArgumentParser(
        description="MQL5 development helper: compile, check, deploy, "
                    "init-ini, tester (paths/executables from .env or env)"
    )
    # Global option — must be parsed before the subcommand so .env is
    # applied before resolving MT5_BASE / MQL5_DIR.  When omitted, the
    # script walks up from cwd, then from its own directory, for the
    # project-root ``.env`` (the default).
    parser.add_argument(
        "--env-file",
        type=Path,
        metavar="PATH",
        help="Explicit .env file (overrides walk-up search for .env).",
    )
    parser.add_argument(
        "--no-env",
        action="store_true",
        help="Skip .env loading entirely; rely on env vars only.",
    )
    sub = parser.add_subparsers(dest="command", required=True)

    sub.add_parser("status", help="Show MT5 installation status")
    sub.add_parser("list", help="List MQ5 source files in MQL5 directory")

    compile_p = sub.add_parser("compile", help="Compile MQ5 → EX5")
    compile_p.add_argument("file", help="Path to .mq5 file")

    check_p = sub.add_parser("check", help="Syntax-check only (no .ex5 output)")
    check_p.add_argument("file", help="Path to .mq5 file")

    deploy_p = sub.add_parser("deploy", help="Compile .mq5 then deploy .ex5 to MQL5 tree")
    deploy_p.add_argument("file", help="Path to .mq5 file")

    init_p = sub.add_parser(
        "init-ini",
        help="Generate a [Tester]/[TesterInputs] INI skeleton from .mq5 inputs",
    )
    init_p.add_argument("file", help="Path to .mq5 source")
    init_p.add_argument("-o", "--out", metavar="FILE", help="Output .ini (default: <source>.ini)")
    init_p.add_argument("--expert", help="[Tester] Expert= value (default: <stem>.ex5)")
    init_p.add_argument("--symbol", default="XAUUSD")
    init_p.add_argument("--period", default="M15")
    init_p.add_argument("--from", dest="date_from", metavar="YYYY.MM.DD",
                        help="FromDate (default: today-2y)")
    init_p.add_argument("--to", dest="date_to", metavar="YYYY.MM.DD",
                        help="ToDate (default: today)")
    init_p.add_argument("--model", choices=MODEL_ENUM, default="4",
                        help="0=every tick, 1=M1 OHLC, 2=open prices, 4=real ticks (default)")
    init_p.add_argument("--deposit", default="10000")
    init_p.add_argument("--currency", default="USD")
    init_p.add_argument("--leverage", default="100")
    init_p.add_argument("--report", help="[Tester] Report= base name (default: <stem>)")
    init_p.add_argument("--force", action="store_true", help="Overwrite existing output")
    init_p.add_argument("--json", action="store_true", help="Print parsed inputs as JSON, no INI")

    bt = sub.add_parser(
        "tester",
        help="Headless single test or Grid optimization via INI: terminal64.exe /portable /config:<INI>",
    )
    bt.add_argument("ini", help="Tester config .ini (used in place, unmodified; "
                                "see references/quick-ref-tester-automation.md)")
    bt.add_argument("--timestamp", action="store_true",
                    help="Append the run timestamp to the collected report copy "
                         "(default: keep the INI's Report= name; the INI is never modified)")
    bt.add_argument("-o", "--out", metavar="DIR",
                    help="Dir to receive single-test HTML + PNGs or optimization XML "
                         "(default: ./tester-report-<EA>-<ts>)")
    bt.add_argument("--report-name",
                    help="Rename the collected report copy (does not modify the INI)")
    bt.add_argument("--timeout", type=int, default=3600, help="Seconds (default 3600)")
    bt.add_argument("--dry-run", action="store_true",
                    help="Validate, create the report dir, print launch command; do NOT launch")
    bt.add_argument("--json", action="store_true", help="Emit result as JSON")
    bt.add_argument("--no-summary", action="store_true",
                    help="Skip the single-test/optimization report summary print")

    args = parser.parse_args(argv)

    # Resolve paths (.env first, then env vars) before ANY command runs, so
    # every subcommand reads the same configuration.  --no-env skips the
    # file and uses the exported variables only.
    if args.no_env:
        MT5_BASE, MQL5_DIR = _resolve_paths()
    else:
        _apply_paths(args.env_file)

    commands = {
        "status": cmd_status,
        "list": cmd_list,
        "compile": cmd_compile,
        "check": cmd_check,
        "deploy": cmd_deploy,
        "init-ini": cmd_init_ini,
        "tester": cmd_tester,
    }
    return commands[args.command](args)


if __name__ == "__main__":
    sys.exit(main())
