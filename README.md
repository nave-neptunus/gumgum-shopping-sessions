# Gumgum: Shopping Sessions Pipeline

A multithreaded Rust pipeline that turns raw shopping event logs into clean session data. We built it at the Builders Buildathon 2026 (Ohio State, Nov 20 to 22) for the Databricks "Shopping Sessions" track, where entries were ranked on run time.

**Team:** Evan Arumbaka and Aarav Kolgaonkar

## What it does

It reads the event, click, link, product and campaign CSVs from `DATA_DIR` and writes two Parquet tables (`user_daily` and `campaign_daily`) to `OUTPUT_DIR`.

1. **Identity resolution.** Linked user IDs are merged with union-find, so one person's activity is grouped under one key.
2. **Parallel parsing.** Every input file is cut into byte chunks aligned to line starts. Threads parse and validate each line once, then route events by event ID and clicks by person.
3. **Deduplication.** For each event ID, the copy with the earliest ingest timestamp is kept.
4. **Sessions and attribution.** Each person's events are sorted and split into sessions, purchases are credited to the last click, and campaign assists are counted.
5. **Output.** Each thread writes its own `user_daily` Parquet file, plus one `campaign_daily` file.

## Performance work

- Input files are memory-mapped and parsed in place by all threads at once.
- One malloc arena grown in large steps, which avoids lock contention from many small heap growths across threads.
- Release build with fat LTO, one codegen unit, and `panic = "abort"`.

## Run it

```sh
cargo build --release
DATA_DIR=/path/to/data OUTPUT_DIR=/path/to/output NCPU=8 ./target/release/pipeline
```

Set `TIMING=1` to print the time of each stage to stderr.

Or with Docker:

```sh
docker build -t gumgum .
docker run --rm -v /path/to/data:/data -v /path/to/output:/output gumgum
```

## License

MIT
