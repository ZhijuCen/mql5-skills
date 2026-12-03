#!/usr/bin/env python3
"""Offline reference checks for MultiFXEA using the exported M1 quotes.

This tool is deliberately a *reference implementation*, not a second EA:
it re-derives the H4 series from M1, applies the same EMA/RSI/ATR rules,
the same candle-pattern priority order, and the same account-currency
risk conversion. It prints a Markdown report that can be compared with
the MT5 Strategy Tester output.

Assumptions (documented in the report):
  * Standard FX contract: 100,000 units, min lot 0.01, step 0.01.
  * 5-digit EURUSD/USDCNH, 3-digit USDJPY/AUDJPY.
  * Account currency = USD.
  * The CSV `spread` column is in points and is charged once per trade.
  * Commission and swap are NOT modelled here.

Usage:
    uv run python skills/mql5/assets/experts/multi-fx-ea/Tools/analyze_quotes.py
    ... --quotes-dir .agents/quotes --out /tmp/report.md
"""

from __future__ import annotations

import argparse
import math
from dataclasses import dataclass
from pathlib import Path

import numpy as np
import pandas as pd

# ---------------------------------------------------------------------------
# Instrument assumptions
# ---------------------------------------------------------------------------


@dataclass(frozen=True)
class Instrument:
    symbol: str
    base: str
    profit: str
    digits: int
    contract: float = 100_000.0
    min_lot: float = 0.01
    lot_step: float = 0.01

    @property
    def point(self) -> float:
        return 10.0 ** (-self.digits)


INSTRUMENTS: dict[str, Instrument] = {
    "EURUSD": Instrument("EURUSD", "EUR", "USD", 5),
    "USDJPY": Instrument("USDJPY", "USD", "JPY", 3),
    "USDCNH": Instrument("USDCNH", "USD", "CNH", 5),
    "AUDJPY": Instrument("AUDJPY", "AUD", "JPY", 3),
}

PATTERN_NAMES = [
    "Doji",
    "Hammer",
    "Star",
    "BullEng",
    "BearEng",
    "Inside",
    "Outside",
    "None",
]
BULLISH = {"Hammer", "BullEng"}
BEARISH = {"Star", "BearEng"}


# ---------------------------------------------------------------------------
# Data loading / resampling
# ---------------------------------------------------------------------------


def find_quotes_dir(explicit: str | None) -> Path:
    if explicit:
        path = Path(explicit).expanduser().resolve()
        if not path.is_dir():
            raise SystemExit(f"quotes directory not found: {path}")
        return path

    cwd = Path.cwd() / ".agents" / "quotes"
    if cwd.is_dir():
        return cwd

    # .../skills/mql5/assets/experts/multi-fx-ea/Tools/analyze_quotes.py
    project_root = Path(__file__).resolve().parents[6]
    fallback = project_root / ".agents" / "quotes"
    if fallback.is_dir():
        return fallback
    raise SystemExit(
        "quotes directory not found; pass --quotes-dir (expected .agents/quotes)"
    )


def quote_file(quotes_dir: Path, symbol: str) -> Path:
    matches = sorted(quotes_dir.glob(f"{symbol}_M1_*.csv"))
    if not matches:
        raise SystemExit(f"no M1 CSV for {symbol} in {quotes_dir}")
    return matches[0]


def load_m1(path: Path) -> pd.DataFrame:
    df = pd.read_csv(path, sep="\t")
    df.columns = [c.strip("<>").lower() for c in df.columns]
    df["dt"] = pd.to_datetime(
        df["date"] + " " + df["time"], format="%Y.%m.%d %H:%M:%S"
    )
    df = df.set_index("dt").sort_index()
    return df[["open", "high", "low", "close", "tickvol", "spread"]]


def resample_ohlc(m1: pd.DataFrame, rule: str) -> pd.DataFrame:
    out = m1.resample(rule, label="left", closed="left").agg(
        {
            "open": "first",
            "high": "max",
            "low": "min",
            "close": "last",
            "tickvol": "sum",
            "spread": "max",
        }
    )
    return out.dropna(subset=["open", "high", "low", "close"])


# ---------------------------------------------------------------------------
# Indicators (Wilder smoothing, matching MQL5 defaults closely)
# ---------------------------------------------------------------------------


def ema(series: pd.Series, period: int) -> pd.Series:
    return series.ewm(span=period, adjust=False).mean()


def rsi(series: pd.Series, period: int) -> pd.Series:
    delta = series.diff()
    gain = delta.clip(lower=0.0)
    loss = -delta.clip(upper=0.0)
    avg_gain = gain.ewm(alpha=1.0 / period, adjust=False, min_periods=period).mean()
    avg_loss = loss.ewm(alpha=1.0 / period, adjust=False, min_periods=period).mean()
    rs = avg_gain / avg_loss.replace(0.0, np.nan)
    out = 100.0 - 100.0 / (1.0 + rs)
    out = out.where(avg_loss != 0.0, 100.0)
    out = out.where(~((avg_gain == 0.0) & (avg_loss == 0.0)), 50.0)
    return out


def atr(df: pd.DataFrame, period: int) -> pd.Series:
    prev_close = df["close"].shift(1)
    tr = pd.concat(
        [
            df["high"] - df["low"],
            (df["high"] - prev_close).abs(),
            (df["low"] - prev_close).abs(),
        ],
        axis=1,
    ).max(axis=1)
    return tr.ewm(alpha=1.0 / period, adjust=False, min_periods=period).mean()


# ---------------------------------------------------------------------------
# Candle patterns — mirror of Modules/CandlePatterns.mqh
# ---------------------------------------------------------------------------


def classify_patterns(df: pd.DataFrame) -> pd.Series:
    o = df["open"].to_numpy(dtype=float)
    h = df["high"].to_numpy(dtype=float)
    low = df["low"].to_numpy(dtype=float)
    c = df["close"].to_numpy(dtype=float)

    body = np.abs(c - o)
    rng = h - low
    upper = h - np.maximum(o, c)
    lower = np.minimum(o, c) - low

    po = np.roll(o, 1)
    pc = np.roll(c, 1)
    ph = np.roll(h, 1)
    pl = np.roll(low, 1)
    pbody = np.abs(pc - po)
    po[0] = np.nan
    pc[0] = np.nan
    ph[0] = np.nan
    pl[0] = np.nan
    pbody[0] = np.nan

    valid = rng > 0
    doji = valid & (body <= 0.10 * rng)
    bull_engulf = (
        valid
        & (pbody > 0)
        & (pc < po)
        & (c > o)
        & (c >= po)
        & (o <= pc)
    )
    bear_engulf = (
        valid
        & (pbody > 0)
        & (pc > po)
        & (c < o)
        & (c <= po)
        & (o >= pc)
    )
    hammer = valid & (body > 0) & (lower >= 2.0 * body) & (upper <= 0.30 * rng)
    star = valid & (body > 0) & (upper >= 2.0 * body) & (lower <= 0.30 * rng)
    inside = valid & (h <= ph) & (low >= pl)
    outside = valid & (h >= ph) & (low <= pl)

    conditions = [doji, bull_engulf, bear_engulf, hammer, star, inside, outside]
    choices = ["Doji", "BullEng", "BearEng", "Hammer", "Star", "Inside", "Outside"]
    return pd.Series(np.select(conditions, choices, default="None"), index=df.index)


# ---------------------------------------------------------------------------
# Signal / trade simulation — mirror of Signal.mqh + EA management
# ---------------------------------------------------------------------------


@dataclass
class SimConfig:
    ema_slow: int = 50
    ema_trend: int = 200
    rsi_period: int = 2
    buy_level: float = 5.0
    sell_level: float = 95.0
    exit_long: float = 70.0
    exit_short: float = 30.0
    atr_period: int = 14
    steps: int = 1
    max_hold_bars: int = 12
    risk_per_step: float = 10.0


def simulate(
    df: pd.DataFrame, inst: Instrument, cfg: SimConfig,
    conv_to_usd: pd.Series,
) -> pd.DataFrame:
    """Return one row per simulated trade (entry/exit in R units).

    The stop is NOT ATR-based: at the fixed lot, the configured account-
    currency budget is converted to a point distance using the same
    profit-currency conversion as the EA. `conv_to_usd` is a per-bar
    series because USDJPY/USDCNH move over the sample.
    """
    close = df["close"]
    fast = ema(close, cfg.ema_slow)
    trend = ema(close, cfg.ema_trend)
    rsi_v = rsi(close, cfg.rsi_period)

    o = df["open"].to_numpy(dtype=float)
    h = df["high"].to_numpy(dtype=float)
    low = df["low"].to_numpy(dtype=float)
    c = close.to_numpy(dtype=float)
    spread = df["spread"].to_numpy(dtype=float)

    up = (fast > trend).to_numpy()
    down = (fast < trend).to_numpy()
    rsi_arr = rsi_v.to_numpy(dtype=float)

    long_sig = up & (rsi_arr < cfg.buy_level)
    short_sig = down & (rsi_arr > cfg.sell_level)

    #--- account-currency value of one point at the fixed lot, per bar
    conv_arr = conv_to_usd.reindex(df.index).ffill().to_numpy(dtype=float)
    point_value_per_lot = inst.point * inst.contract * conv_arr
    with np.errstate(divide="ignore", invalid="ignore"):
        sl_points_by_bar = cfg.risk_per_step / (
            point_value_per_lot * inst.lot_step
        )

    n = len(df)
    trades: list[dict[str, object]] = []
    i = max(cfg.ema_trend, cfg.atr_period) + 2

    while i < n - 1:
        side = 0
        if long_sig[i]:
            side = 1
        elif short_sig[i]:
            side = -1
        if side == 0:
            i += 1
            continue

        sl_points = sl_points_by_bar[i]
        if not math.isfinite(sl_points) or sl_points <= 0.0:
            i += 1
            continue

        entry_bar = i + 1
        entry = o[entry_bar]
        if not math.isfinite(entry) or entry <= 0.0:
            i += 1
            continue

        sl_dist = sl_points * inst.point
        sl = entry - side * sl_dist
        spread_cost_r = (spread[entry_bar] * inst.point) / sl_dist

        exit_price = np.nan
        exit_bar = entry_bar
        reason = "eod"
        j = entry_bar

        while j < n:
            # Broker-side stop can trigger intrabar.
            if side > 0 and low[j] <= sl:
                exit_price = sl
                exit_bar = j
                reason = "SL"
                break
            if side < 0 and h[j] >= sl:
                exit_price = sl
                exit_bar = j
                reason = "SL"
                break

            if j == n - 1:
                exit_price = c[j]
                exit_bar = j
                reason = "eod"
                break

            # The EA acts on the NEXT bar after the closed signal bar.
            if cfg.max_hold_bars > 0 and (j + 1 - entry_bar) >= cfg.max_hold_bars:
                exit_price = o[j + 1]
                exit_bar = j + 1
                reason = "time"
                break

            if side > 0 and rsi_arr[j] > cfg.exit_long:
                exit_price = o[j + 1]
                exit_bar = j + 1
                reason = "RSI"
                break
            if side < 0 and rsi_arr[j] < cfg.exit_short:
                exit_price = o[j + 1]
                exit_bar = j + 1
                reason = "RSI"
                break
            j += 1

        if not math.isfinite(exit_price):
            break

        r = side * (exit_price - entry) / sl_dist - spread_cost_r
        trades.append(
            {
                "symbol": inst.symbol,
                "entry_time": df.index[entry_bar],
                "exit_time": df.index[exit_bar],
                "side": "LONG" if side > 0 else "SHORT",
                "entry": entry,
                "exit": exit_price,
                "sl_points": sl_points,
                "lots": cfg.steps * inst.lot_step,
                "bars": exit_bar - entry_bar,
                "R": r,
                "reason": reason,
            }
        )

        # One bar of cooldown: the earliest next signal bar is the exit bar.
        i = max(i + 1, exit_bar)

    return pd.DataFrame(trades)


def usd_conversion(inst: Instrument, h4: dict[str, pd.DataFrame]) -> pd.Series:
    """USD value of one profit-currency unit, per H4 bar."""
    idx = h4[inst.symbol].index
    if inst.profit == "USD":
        return pd.Series(1.0, index=idx)
    if inst.profit == "JPY":
        return (1.0 / h4["USDJPY"]["close"]).reindex(idx).ffill()
    if inst.profit == "CNH":
        return (1.0 / h4["USDCNH"]["close"]).reindex(idx).ffill()
    raise ValueError(f"no conversion rule for profit currency {inst.profit}")


# ---------------------------------------------------------------------------
# Statistics
# ---------------------------------------------------------------------------


def trade_stats(trades: pd.DataFrame) -> dict[str, float]:
    if trades.empty:
        return {
            "trades": 0,
            "win_rate": 0.0,
            "avg_r": 0.0,
            "sum_r": 0.0,
            "pf": 0.0,
            "max_dd_r": 0.0,
            "avg_bars": 0.0,
        }
    r = trades["R"].to_numpy()
    gross_win = r[r > 0].sum()
    gross_loss = -r[r <= 0].sum()
    eq = np.cumsum(r)
    peak = np.maximum.accumulate(np.concatenate([[0.0], eq]))
    dd = peak[1:] - eq
    return {
        "trades": int(len(r)),
        "win_rate": float((r > 0).mean() * 100.0),
        "avg_r": float(r.mean()),
        "sum_r": float(r.sum()),
        "pf": float(gross_win / gross_loss) if gross_loss > 0 else float("inf"),
        "max_dd_r": float(dd.max()) if len(dd) else 0.0,
        "avg_bars": float(trades["bars"].mean()),
    }


def fmt(value: float, digits: int = 2) -> str:
    if not math.isfinite(value):
        return "inf"
    return f"{value:.{digits}f}"


# ---------------------------------------------------------------------------
# Report
# ---------------------------------------------------------------------------


def build_report(
    quotes_dir: Path,
    h4: dict[str, pd.DataFrame],
    m1: dict[str, pd.DataFrame],
    patterns: dict[str, pd.Series],
    trades: pd.DataFrame,
    cfg: SimConfig,
    lookback: int,
) -> str:
    lines: list[str] = []
    lines.append("# MultiFXEA — offline quote reference report")
    lines.append("")
    lines.append(
        "Generated by `Tools/analyze_quotes.py`. This is a **reference "
        "implementation** of the EA's H4 signal and candle-pattern rules, "
        "not a replacement for the MT5 Strategy Tester."
    )
    lines.append("")
    project_root = Path(__file__).resolve().parents[6]
    try:
        display_dir = quotes_dir.relative_to(project_root)
    except ValueError:
        display_dir = quotes_dir
    lines.append(f"- Quotes directory: `{display_dir}`")
    lines.append(f"- Signal timeframe: H4 (synthesised from M1)")
    lines.append(f"- Pattern lookback shown: last {lookback} closed H4 bars")
    lines.append(
        f"- Risk model: {cfg.risk_per_step:.2f} USD per volume step, "
        f"{cfg.steps} step(s); SL points are derived from the per-step budget, "
        f"max hold {cfg.max_hold_bars} H4 bars"
    )
    lines.append("")

    # --- data coverage ---------------------------------------------------
    lines.append("## 1. Data coverage")
    lines.append("")
    lines.append("| Symbol | M1 rows | M1 first | M1 last | H4 bars | H4 first | H4 last |")
    lines.append("|---|---:|---|---|---:|---|---|")
    for symbol in INSTRUMENTS:
        df = m1[symbol]
        h = h4[symbol]
        lines.append(
            f"| {symbol} | {len(df):,} | {df.index[0]:%Y-%m-%d %H:%M} | "
            f"{df.index[-1]:%Y-%m-%d %H:%M} | {len(h):,} | "
            f"{h.index[0]:%Y-%m-%d %H:%M} | {h.index[-1]:%Y-%m-%d %H:%M} |"
        )
    lines.append("")

    # --- patterns --------------------------------------------------------
    lines.append("## 2. Candle-pattern distribution (H4)")
    lines.append("")
    lines.append(
        "Priority: Doji > Engulfing > Hammer / Shooting Star > Inside > "
        "Outside > None. A bar is counted once."
    )
    lines.append("")
    header = "| Symbol | " + " | ".join(PATTERN_NAMES) + " | Bull | Bear | Latest |"
    sep = "|---|" + "---:|" * (len(PATTERN_NAMES) + 2) + "---|"
    lines.append(header)
    lines.append(sep)
    for symbol in INSTRUMENTS:
        p = patterns[symbol].iloc[-lookback:]
        counts = p.value_counts().reindex(PATTERN_NAMES, fill_value=0)
        bull = int(p.isin(BULLISH).sum())
        bear = int(p.isin(BEARISH).sum())
        latest = patterns[symbol].iloc[-1]
        row = (
            f"| {symbol} | "
            + " | ".join(str(int(counts[name])) for name in PATTERN_NAMES)
            + f" | {bull} | {bear} | {latest} |"
        )
        lines.append(row)
    lines.append("")

    # --- strategy --------------------------------------------------------
    stats = trade_stats(trades)
    lines.append("## 3. Signal / trade simulation (H4)")
    lines.append("")
    lines.append(
        "Rules: long when `EMA50 > EMA200` and `RSI(2) < 5`; short when "
        "`EMA50 < EMA200` and `RSI(2) > 95`. The position is "
        f"{cfg.steps} volume step(s); the stop is the point distance that "
        f"loses {cfg.risk_per_step:.2f} USD per step. Exit when RSI(2) "
        "reaches 70/30, when the 12-bar time stop fires, or on the stop. "
        "Entries are filled at the next bar open; the CSV spread is charged "
        "once per trade. No commission/swap."
    )
    lines.append("")
    lines.append(
        f"**All symbols:** {stats['trades']} trades, "
        f"win rate {stats['win_rate']:.1f}%, "
        f"average {stats['avg_r']:+.3f} R, "
        f"total {stats['sum_r']:+.1f} R, "
        f"PF {fmt(stats['pf'])}, "
        f"max R drawdown {stats['max_dd_r']:.1f} R."
    )
    lines.append("")
    lines.append("| Symbol | Trades | Win % | Avg R | Total R | PF | Max DD R | Avg bars |")
    lines.append("|---|---:|---:|---:|---:|---:|---:|---:|")
    for symbol in INSTRUMENTS:
        s = trade_stats(trades[trades["symbol"] == symbol])
        lines.append(
            f"| {symbol} | {s['trades']} | {s['win_rate']:.1f} | "
            f"{s['avg_r']:+.3f} | {s['sum_r']:+.1f} | {fmt(s['pf'])} | "
            f"{s['max_dd_r']:.1f} | {s['avg_bars']:.1f} |"
        )
    lines.append("")

    if not trades.empty:
        lines.append("### Per-year total R")
        lines.append("")
        lines.append("| Year | Trades | Win % | Total R | PF |")
        lines.append("|---:|---:|---:|---:|---:|")
        yearly = trades.assign(year=trades["entry_time"].dt.year)
        for year, group in yearly.groupby("year"):
            s = trade_stats(group)
            lines.append(
                f"| {year} | {s['trades']} | {s['win_rate']:.1f} | "
                f"{s['sum_r']:+.1f} | {fmt(s['pf'])} |"
            )
        lines.append("")
        lines.append("### Exit reasons")
        lines.append("")
        lines.append("| Reason | Count | Share | Total R |")
        lines.append("|---|---:|---:|---:|")
        for reason, group in trades.groupby("reason"):
            lines.append(
                f"| {reason} | {len(group)} | "
                f"{100.0 * len(group) / len(trades):.1f}% | "
                f"{group['R'].sum():+.1f} |"
            )
        lines.append("")

    # --- risk conversion -------------------------------------------------
    lines.append("## 4. Account-currency risk conversion (`InpRiskPerStep`)")
    lines.append("")
    lines.append(
        f"The EA trades **{cfg.steps} volume step(s)** and budgets "
        f"**{cfg.risk_per_step:.2f} USD per step**. The SL distance is the "
        "point distance that produces that per-step loss."
    )
    lines.append("")
    lines.append("| Symbol | Profit ccy | Last H4 close | 1 step @ lot | 10 USD/step = SL points | ATR(14) points | Steps | Lots | Total risk |")
    lines.append("|---|---|---:|---:|---:|---:|---:|---:|---:|")

    last = {symbol: h4[symbol]["close"].iloc[-1] for symbol in INSTRUMENTS}
    usdjpy = last["USDJPY"]
    usdcnh = last["USDCNH"]
    conv = {"USD": 1.0, "JPY": 1.0 / usdjpy, "CNH": 1.0 / usdcnh}

    for symbol, inst in INSTRUMENTS.items():
        h = h4[symbol]
        atr_now = float(atr(h, cfg.atr_period).iloc[-1])
        point = inst.point
        pv_per_lot = point * inst.contract * conv[inst.profit]
        per_step = pv_per_lot * inst.lot_step
        sl_points = cfg.risk_per_step / per_step if per_step > 0 else 0.0
        lots = cfg.steps * inst.lot_step
        total_risk = cfg.steps * cfg.risk_per_step
        lines.append(
            f"| {symbol} | {inst.profit} | {last[symbol]:.5f} | "
            f"{per_step:.5f} USD | {sl_points:,.0f} | "
            f"{atr_now / point:,.0f} | {cfg.steps} | {lots:.2f} | "
            f"{total_risk:.2f} USD |"
        )
    lines.append("")
    lines.append(
        "Conversion used: 1 JPY = 1/USDJPY USD, 1 CNH = 1/USDCNH USD. "
        "The EA does the same conversion with the same-snapshot bid/ask, "
        "not with a mid close. The 10 USD/step column is the SL distance, not "
        "an ATR multiple."
    )
    lines.append("")
    lines.append("## 5. Notes and limits")
    lines.append("")
    lines.append(
        "- MQL5 `iRSI`/`iATR` may differ from the pandas Wilder seeds by a "
        "few decimals on the first bars; results are for sanity checking, "
        "not bit-exact parity."
    )
    lines.append(
        "- The simulation charges the CSV spread once. The MT5 tester also "
        "charges commission, swap and slippage."
    )
    lines.append(
        "- The economic-calendar gate is disabled in the strategy tester; "
        "these offline stats are therefore *without* news filtering."
    )
    lines.append("")
    return "\n".join(lines)


# ---------------------------------------------------------------------------
# Main
# ---------------------------------------------------------------------------


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--quotes-dir", help="directory with *_M1_*.csv files")
    parser.add_argument(
        "--out",
        default=str(Path(__file__).with_name("quotes-report.md")),
        help="Markdown output path (default: Tools/quotes-report.md)",
    )
    parser.add_argument("--lookback", type=int, default=100)
    parser.add_argument("--ema-slow", type=int, default=50)
    parser.add_argument("--ema-trend", type=int, default=200)
    parser.add_argument("--rsi-period", type=int, default=2)
    parser.add_argument("--buy-level", type=float, default=5.0)
    parser.add_argument("--sell-level", type=float, default=95.0)
    parser.add_argument("--exit-long", type=float, default=70.0)
    parser.add_argument("--exit-short", type=float, default=30.0)
    parser.add_argument("--atr-period", type=int, default=14)
    parser.add_argument("--steps", type=int, default=1)
    parser.add_argument("--max-hold-bars", type=int, default=12)
    parser.add_argument("--risk-per-step", type=float, default=10.0)
    args = parser.parse_args()

    quotes_dir = find_quotes_dir(args.quotes_dir)
    cfg = SimConfig(
        ema_slow=args.ema_slow,
        ema_trend=args.ema_trend,
        rsi_period=args.rsi_period,
        buy_level=args.buy_level,
        sell_level=args.sell_level,
        exit_long=args.exit_long,
        exit_short=args.exit_short,
        atr_period=args.atr_period,
        steps=args.steps,
        max_hold_bars=args.max_hold_bars,
        risk_per_step=args.risk_per_step,
    )

    m1: dict[str, pd.DataFrame] = {}
    h4: dict[str, pd.DataFrame] = {}
    patterns: dict[str, pd.Series] = {}
    all_trades: list[pd.DataFrame] = []

    #--- load + resample first: USDJPY is the pivot for AUDJPY
    for symbol in INSTRUMENTS:
        path = quote_file(quotes_dir, symbol)
        raw = load_m1(path)
        m1[symbol] = raw
        bars = resample_ohlc(raw, "4h")
        h4[symbol] = bars
        patterns[symbol] = classify_patterns(bars)

    for symbol, inst in INSTRUMENTS.items():
        conv = usd_conversion(inst, h4)
        trades = simulate(h4[symbol], inst, cfg, conv)
        if not trades.empty:
            all_trades.append(trades)
        print(
            f"{symbol}: M1={len(m1[symbol]):,} H4={len(h4[symbol]):,} "
            f"trades={len(trades)} sumR={trades['R'].sum():+.1f}"
        )

    combined = (
        pd.concat(all_trades, ignore_index=True)
        if all_trades
        else pd.DataFrame(columns=["symbol", "R", "bars", "entry_time", "exit_time"])
    )
    report = build_report(
        quotes_dir, h4, m1, patterns, combined, cfg, args.lookback
    )
    out_path = Path(args.out).expanduser().resolve()
    out_path.parent.mkdir(parents=True, exist_ok=True)
    out_path.write_text(report, encoding="utf-8")
    print(f"\nWrote {out_path}")
    print(
        f"Combined: {len(combined)} trades, win {100 * (combined['R'] > 0).mean():.1f}%, "
        f"sum {combined['R'].sum():+.1f} R"
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
