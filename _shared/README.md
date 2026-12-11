# Shared scripts

Reused by every demo that can run on AWS Emulator. Demos call these scripts; you rarely run them by hand.

| Script | Purpose |
|---|---|
| `emulator/start-emulator.sh [PORT]` | Builds the image on first use, starts an Emulator on `127.0.0.1:PORT`, waits for health |
| `emulator/stop-emulator.sh [PORT]` | Stops it cleanly (deletes its state) |
| `emulator/wait-health.sh [PORT] [SECONDS]` | Waits for `/__admin/health` |
| `source emulator/emulator-env.sh [PORT]` | Points the current shell at that Emulator and unsets the common credential environment variables (keys, profile, container and web-identity credentials). Your `~/.aws` files are not changed. |
| `lib/common.sh` | Logging, `cfg_get` config reader (flat `key: value` lines only; text after ` #` is a comment), `valid_port`, health check helpers |

Every script refuses a port that is not a number from 1 to 65535. In Docker mode the container runs with `--cap-drop=ALL --security-opt no-new-privileges`, on `127.0.0.1` only, as a non-root user.

The Dockerfile installs the newest Emulator package from `LTS/latest`, so a fresh build can differ from the version these demos were tested with.

## Modes

* `EMULATOR_MODE=auto` (default): the native Linux package if `aws-emulator` is installed, otherwise Docker.
* `EMULATOR_MODE=docker` or `native` to force one.
* `EMULATOR_TELEMETRY=off` (default) or `on`.
* `EMULATOR_DRY_RUN=1` prints the Docker commands instead of running them.

## The pattern every Emulator-first demo follows

1. Run with the Emulator by default. No account, no cost.
2. Before relying on an operation, check the per-service fidelity score (`R167-aws-emulator-local-sandbox/fidelity.sh`) and probe it against a running Emulator.
3. If an operation returns `HTTP 501 NotImplemented`, keep the step, mark it "real AWS only", and skip it in Emulator mode.
4. Offer a `--real-aws` mode that asks before creating anything and tears down after.
