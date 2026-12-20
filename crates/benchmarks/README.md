# Benchmark protocol

Run on the same Mac, power state and browser version. Use a new disposable browser profile and synthetic local PDFs and test conversations. Never collect URLs, titles, account identifiers or draft text. Keep raw records outside Git.

## Workloads

* Relaxing: open four YouTube videos, play one, switch away and return. Record audio continuity and paused positions.
* Studying: open five local PDFs, three ChatGPT tabs and one YouTube page. Scroll and zoom a PDF, start a response and leave a separate prompt unsent. Return and check each state. Use a dedicated test account if available.

Repeat each three times per browser and configuration. Record OS, RAM, browser and engine versions, run order, Memory Saver setting, filtering configuration and account state. Test Chrome defaults and comparable filtering separately. Record active, 4:59, 5:01, ten-minute idle and revisit observations, peaks, reload counts and time until input works. Repeat recovery after window close, quit and simulated crash using disposable data only.

## macOS sampling

Identify the disposable browser's process tree including renderer, GPU and network helpers. Run `cargo run -p benchmarks --bin footprint -- PID ...` with explicitly verified process IDs. The output is PID and physical footprint bytes from vmmap. Permission failures are errors. Per-process footprints may overlap and vmmap rounding limits precision. Do not sum these as unique RAM. Use a validated system-wide physical attribution tool for comparable totals and flag unattributable shared memory. Sampling itself can perturb the workload.

Record numeric samples by run, workload, configuration, phase and timestamp outside Git. Report per-run medians, range and peak, plus compatibility failures and reload latency. If shared attribution or variation prevents a conclusion mark it inconclusive.

## Status

The [macOS study pilot](study-pilot.md) includes one full idle and revisit run and two shorter repeats with signed-out live sites. The [follow-up tests](study-followup.md) compare PDF surface retention, thumbnail requests and three new paired browser trials. Sustained savings remain unproven. Keep raw samples and disposable profiles out of Git.

The [webpage unloading check](web-idle-study.md) covers a five-minute live reading test and three paired study reruns.
