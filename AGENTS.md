# AGENTS.md

## Local macOS builds

- Run `./build-app.sh` from `macos/` and hand off the local development app at `macos/.build/debug/Continoid.app` each time. Keep this path stable for LuLu. Avoid launching or handing off copies from versioned directories.

## Containers and health checks

- Every container reaps its children: set `init: true` on every long-running compose service to prevent zombie processes.
- Health check intervals come from env: `interval: ${HEALTHCHECK_INTERVAL:-30s}`, with a `start_period` and `start_interval: 5s` so first readiness is quick. Testing and staging set `HEALTHCHECK_INTERVAL=5m` so frequent probes do not starve small servers.
