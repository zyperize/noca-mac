# Built-in browser benchmark · 21 December 2026

Apple M3, eight logical CPUs, 8 GB unified memory. Three repeats in the same running NOCA WebKit session with consent already resolved. Sample request for one adult from London to Amsterdam, 28 December to 4 January. All three returned three displayed fare options. The page reported 41 results. No booking or sign-in. These measurements cover the native flight workflow. No Qwen worker or remote inference ran in the app.

| Run | NOCA search to parsed reply | Click to observed reply | Peak group footprint |
|---|---:|---:|---:|
| 1 | 3.31 s | 4.079 s | 518 MiB |
| 2 | 2.18 s | 2.719 s | 593 MiB |
| 3 | 1.81 s | 2.716 s | 698 MiB |

NOCA’s internal stopwatch starts after form submission. Read fares on the loaded page took 80, 20, 20, 20 and 20 ms internally, rounded to 10 ms. The same clicks including external UI automation and accessibility checks took 826, 889, 802, 878 and 887 ms. Opening and closing the Stops filter three times took 663, 784, 986, 1166, 967 and 1178 ms including automation. Neither series measures autonomous model decisions.

Across 57.76 s of interactions and pauses, the app’s resource coalition averaged 490 MiB physical footprint and peaked at 698 MiB. Sampled via macOS proc_pid_rusage about every 100 ms, including associated WebKit processes. CPU time divided by wall time averaged 34.5% of one core and peaked near 161% over about one second. On eight logical CPUs those are roughly 4.3% and 20.2% of total CPU time capacity. The three click-to-observation search windows averaged approximately 10–11% of total CPU capacity. CPU percentages exclude the external test harness.

System memory pressure was normal through all three searches. It entered warning during the final filter clicks. System swap usage stayed at 1956 MiB with no new swap-outs during the timed window. Other running programs contributed to system pressure. The test did not isolate the cause.
