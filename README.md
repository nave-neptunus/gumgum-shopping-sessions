# Gumgum: Shopping Sessions Pipeline

**A multithreaded Rust pipeline that turns raw shopping event logs into session and campaign tables, built to win on run time.**

We built it in one weekend at the Builders Buildathon 2026 (Ohio State, Nov 20 to 22) for the Databricks "Shopping Sessions" track, where every entry was scored on how fast it processed the same data. Gumgum held **4th of 400+ teams on the live leaderboard** and finished in the **top 27%**.

Team: Evan Arumbaka ([@nave-neptunus](https://github.com/nave-neptunus)) and Aarav Kolgaonkar ([@arv20](https://github.com/arv20)).

| | |
|---|---|
| **Language** | Rust 2024, about 3,900 lines, no async runtime |
| **Input** | Event, click, link, product and campaign CSVs (tens of millions of rows) |
| **Output** | `user_daily` and `campaign_daily` Parquet tables |
| **Speed** | 20M rows in 1.12 s; the 92 MB dev set end to end in 0.18 s (laptop, Docker) |
| **Runs on** | Linux (it uses Linux-only memory calls), natively or in Docker |

## The hardest problem: threads waiting on one kernel lock

At 20 million rows, threads spent too much time blocked: 26,800 context switches per run.

**Diagnosis.** A 20M-row run made about 11,000 small `mprotect` calls. glibc gives each thread its own heap and grows it 4 to 16 KiB at a time. Every one of those growths takes the kernel's memory-map lock for writing. On kernels without per-VMA locks (such as Linux 6.1 on the GCP VMs we tested), any page fault from any thread has to wait behind that lock. So one thread allocating a little memory froze every other thread that touched a new page.

**Fix.** Before any thread starts, the program sets glibc to one shared heap that grows in 64 MiB steps and is never trimmed ([`src/main.rs`](src/main.rs), the start of `main`). That turns 11,000 lock-taking calls into a handful, and the threads stop queuing.

**Result,** measured on a GCP n2 (Cascade Lake) VM:

| | Before | After |
|---|---|---|
| Context switches per 20M-row run | 26.8k | 7.1k (**3.8x fewer**) |
| 20M-row run time | 1.39 s | 1.12 s (**19% faster**) |
| 60M-row run time (with the related heap thresholds) | 3.47 s | 3.22 s |

The output is unchanged. The fix is four lines of code; finding it was the work.

## Other optimizations

The numbers come from the measurements recorded in comments next to the code.

| Problem | Approach | Result | Code |
|---|---|---|---|
| Page faults on large partition buffers | Large allocations get their own 2 MiB-aligned mapping with transparent huge pages, grown in place with `mremap` | about **500x fewer** page faults | [`hugealloc.rs`](src/hugealloc.rs) |
| Deduplication slowing down at 60M rows | Pick the partition count from the input size so each partition fits in L2 cache (1,024 below about 30M events, 4,096 above) | dedup 0.81 → 0.69 s, sessions 0.71 → 0.64 s | [`main.rs`](src/main.rs) |
| Memory bandwidth spent reading lines that are about to be overwritten | Write each 64-byte event with a non-temporal store, skipping the read (AVX-512 machines) | event parsing 0.77 → 0.655 s at 20M | [`scatter.rs`](src/scatter.rs) |
| Choosing a click batch size by guess | Swept 16, 32, 64 and 128 and kept the fastest | 0.125 → 0.116 s | [`main.rs`](src/main.rs) |
| Copying input before parsing | Memory-map every input file and parse it in place from all threads at once | no copy of the input | [`csv.rs`](src/csv.rs) |

## How it works

```mermaid
flowchart LR
    CSV["Input CSVs<br/>memory-mapped"] --> P["Parallel parse<br/>byte chunks per thread"]
    L["links.csv"] --> U["Union-find<br/>identity resolution"]
    U --> P
    P --> D["Deduplicate<br/>earliest ingest wins"]
    D --> S["Sessions and<br/>last-click attribution"]
    S --> O["Parquet writers<br/>one per thread"]
```

1. **Identity resolution.** Linked user IDs are merged with union-find, so one person's activity is grouped under one key.
2. **Parallel parsing.** Every input file is cut into byte chunks aligned to line starts. Threads parse and validate each line once, then route events by event ID and clicks by person.
3. **Deduplication.** For each event ID, the copy with the earliest ingest timestamp is kept.
4. **Sessions and attribution.** Each person's events are sorted and split into sessions, purchases are credited to the last click, and campaign assists are counted.
5. **Output.** Each thread writes its own `user_daily` Parquet file, plus one `campaign_daily` file.

## Run it

Gumgum uses Linux-only memory calls, so on macOS or Windows run it with Docker:

```sh
docker build -t gumgum .
docker run --rm -v /path/to/data:/data -v /path/to/output:/output gumgum
```

On Linux you can build it directly:

```sh
cargo build --release
DATA_DIR=/path/to/data OUTPUT_DIR=/path/to/output NCPU=8 ./target/release/pipeline
```

Set `TIMING=1` to print the time of each stage to stderr.

## License

MIT
