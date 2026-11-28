FROM rust:1.97-slim-bookworm AS build
WORKDIR /src
COPY Cargo.toml Cargo.lock ./
COPY src ./src
RUN cargo build --release --locked

FROM debian:bookworm-slim
COPY --from=build /src/target/release/pipeline /pipeline
ENV DATA_DIR=/data OUTPUT_DIR=/output
CMD ["/pipeline"]
