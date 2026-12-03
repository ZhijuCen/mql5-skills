# Backtest window analysis

Generated from the MultiFXEA MT5 Strategy Tester run; the raw HTML/PNG
report is intentionally **not** committed. Reproduce with:

```bash
uv run python skills/mql5/scripts/parse_tester_report.py windows \
  /path/to/MultiFXEA_EURUSD.htm --count 32
```

## Method

- Backtest: EURUSD H4, 2024.03.27 – 2026.11.27, 4 symbols, 10,000 USD, 1:100.
- `--count 32`: 975 natural days / 30 ≈ 32 windows; each window is left-closed and right-open.
- A trade is attributed to the window where it **opens**; its P&L lands at exit, which may be in a later window.
- Metrics: Profit, Expected Payoff, Profit Factor, Recovery Factor, Balance DD Rel%, Sharpe Ratio, Trades.
- `▲2σ` = at least one metric has |z| ≥ 2 vs the other windows; `■EXT` = |z| ≥ 5. Lower-is-better metrics are not inverted.
- Exact in the N=1 validation: Profit, Expected Payoff, Profit Factor, Trades. Balance DD Rel%, Recovery Factor and Sharpe are approximations.

## Aggregate

- Windows: **32**; negative-profit windows: **12**.
- Mean profit: **+4.81 USD**; median: **+5.78 USD**.
- Windows with at least one |z|≥2 metric: **6/32**; extreme (|z|≥5): **0/32**.
- Worst window: **W13** 2025.04.27–2025.05.27, -53.35 USD.
- Best window: **W5** 2024.08.26–2024.09.25, +39.25 USD.

## Window detail

| Win | Start | End | Days | Trades | Profit | PF | Bal DD% | Flag |
|---:|---|---|---:|---:|---:|---:|---:|---|
| 0 | 2024.03.27 | 2024.04.26 | 30.5 | 9 | +7.89 | 1.75 | 0.10 |  |
| 1 | 2024.04.26 | 2024.05.26 | 30.5 | 12 | -5.22 | 0.76 | 0.18 |  |
| 2 | 2024.05.26 | 2024.06.26 | 30.5 | 10 | +9.40 | 2.72 | 0.03 |  |
| 3 | 2024.06.26 | 2024.07.26 | 30.5 | 14 | -17.46 | 0.30 | 0.21 |  |
| 4 | 2024.07.26 | 2024.08.26 | 30.5 | 14 | +31.09 | 6.68 | 0.02 | ▲2σ recovery_factor(+2.6σ) |
| 5 | 2024.08.26 | 2024.09.25 | 30.5 | 15 | +39.25 | 10.00 | 0.03 | ▲2σ profit_factor(+3.5σ), recovery_factor(+2.4σ), sharpe_ratio(+2.1σ) |
| 6 | 2024.09.25 | 2024.10.26 | 30.5 | 17 | -14.37 | 0.57 | 0.24 |  |
| 7 | 2024.10.26 | 2024.11.25 | 30.5 | 9 | +18.47 | 5.95 | 0.03 |  |
| 8 | 2024.11.25 | 2024.12.26 | 30.5 | 20 | +27.44 | 2.51 | 0.13 | ▲2σ trades(+2.2σ) |
| 9 | 2024.12.26 | 2025.01.25 | 30.5 | 17 | +1.59 | 1.05 | 0.11 |  |
| 10 | 2025.01.25 | 2025.02.25 | 30.5 | 8 | -7.79 | 0.62 | 0.19 |  |
| 11 | 2025.02.25 | 2025.03.27 | 30.5 | 12 | +19.97 | 2.53 | 0.10 |  |
| 12 | 2025.03.27 | 2025.04.27 | 30.5 | 12 | -0.42 | 0.97 | 0.12 |  |
| 13 | 2025.04.27 | 2025.05.27 | 30.5 | 14 | -53.35 | 0.18 | 0.56 | ▲2σ profit(-3.4σ), expected_payoff(-3.3σ), bal_dd_rel_pct(+4.2σ), sharpe_ratio(-2.3σ), growth(-3.4σ) |
| 14 | 2025.05.27 | 2025.06.27 | 30.5 | 16 | +14.00 | 1.61 | 0.10 |  |
| 15 | 2025.06.27 | 2025.07.27 | 30.5 | 17 | +24.53 | 2.84 | 0.10 |  |
| 16 | 2025.07.27 | 2025.08.26 | 30.5 | 15 | +7.39 | 1.58 | 0.09 |  |
| 17 | 2025.08.26 | 2025.09.26 | 30.5 | 17 | +20.56 | 3.93 | 0.04 |  |
| 18 | 2025.09.26 | 2025.10.26 | 30.5 | 12 | +6.59 | 1.53 | 0.07 |  |
| 19 | 2025.10.26 | 2025.11.26 | 30.5 | 13 | +17.78 | 2.93 | 0.06 |  |
| 20 | 2025.11.26 | 2025.12.26 | 30.5 | 7 | -2.77 | 0.51 | 0.05 |  |
| 21 | 2025.12.26 | 2026.01.26 | 30.5 | 12 | +9.46 | 5.46 | 0.01 | ▲2σ recovery_factor(+2.4σ) |
| 22 | 2026.01.26 | 2026.02.25 | 30.5 | 12 | -14.88 | 0.43 | 0.23 |  |
| 23 | 2026.02.25 | 2026.03.28 | 30.5 | 15 | -5.04 | 0.80 | 0.10 |  |
| 24 | 2026.03.28 | 2026.04.27 | 30.5 | 10 | -9.36 | 0.37 | 0.12 |  |
| 25 | 2026.04.27 | 2026.05.28 | 30.5 | 15 | +0.84 | 1.06 | 0.12 |  |
| 26 | 2026.05.28 | 2026.06.27 | 30.5 | 8 | +5.11 | 2.20 | 0.04 |  |
| 27 | 2026.06.27 | 2026.07.28 | 30.5 | 15 | +5.85 | 1.49 | 0.06 |  |
| 28 | 2026.07.28 | 2026.08.27 | 30.5 | 17 | -1.14 | 0.96 | 0.21 |  |
| 29 | 2026.08.27 | 2026.09.27 | 30.5 | 14 | -2.23 | 0.88 | 0.13 |  |
| 30 | 2026.09.27 | 2026.10.27 | 30.5 | 13 | +15.01 | 5.09 | 0.01 | ▲2σ recovery_factor(+2.3σ) |
| 31 | 2026.10.27 | 2026.11.27 | 30.5 | 10 | +5.70 | 2.28 | 0.02 |  |

## Notes

- The window split is a stability check, not an out-of-sample test; the strategy parameters were chosen on the same sample.
- W13 remains the only 5-metric outlier and the strongest drawdown burst; strong trending windows still dominate the upside.
- Full-period run: +153.89 USD, PF 1.30, max equity DD 0.81%, 421 trades (news + session filter).
- The session filter blocks Friday >= 20:00 and Monday < 01:00 server time; this is a risk choice, not a performance optimisation.
