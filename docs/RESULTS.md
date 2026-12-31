# Benchmark results

Built by `docs/make_report.py` from `bench-results/`. Timings are from a 4-CPU Linux machine, not a Mac.

| Run | Tuning half | Unseen half | Original test | Wrong actions | Median, commands | Median, web |
|---|---|---|---|---|---|---|
| Before · 1.7B | 23/176 | 13/176 | 207/218 | 4 | 418 ms | 4,950 ms |
| After · 1.7B | 149/176 | 128/176 | 202/218 | 6 | 398 ms | 433 ms |
| After · 4B | 149/176 | 121/176 | 198/218 | 4 | 1,051 ms | 1,071 ms |
