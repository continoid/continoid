# Deploy Connect anywhere

Continoid builds with no hosted Connect anywhere service configured. LAN pairing works independently. To enable
the service, deploy a rendezvous server and optionally a TURN relay on infrastructure you control.

## Local test

On a Linux host with Docker Compose and Rust, run `server/local/live-test.sh [IPv4_ADDRESS]`. The default address
is loopback. Pass an address assigned to the host if another device needs to reach the test stack. The script
creates a temporary configuration, starts a rendezvous server and a TURN relay, tests both paths, and stops
the containers. The local test uses a five-minute steady-state health-check interval.

## Hosted service

1. Build `server/rendezvous/Dockerfile` with the repo root as the Docker build context. The rendezvous server
   listens on port 8080 and exposes `/health/ready`.
2. Mount a copy of `server/rendezvous/continoid-rendezvous.toml` at `/etc/continoid/continoid-rendezvous.toml`.
   In production, serve the public endpoint over HTTPS with WebSocket support. If you enable `trust_proxy`,
   set `public_host` to the public host the clients sign and have the proxy set `X-Real-IP`.
3. To add a TURN relay, configure `server/relay/compose.yml` with the relay host's addresses and a random
   `TURN_SECRET`. Add its matching entry to the rendezvous configuration and pass the same secret to
   the rendezvous server through the environment variable named by that relay’s `secret_env`. If upgrading an
   existing deployment, update the mounted TOML to match the current schema and keep its coturn relay entries.
4. For Compose deployments enable `init: true` and set a health-check interval with
   `interval: ${HEALTHCHECK_INTERVAL:-30s}`, a startup grace period and `start_interval: 5s`.
   The sample local stack gives rendezvous 5 seconds and coturn 10 seconds. Set
   `HEALTHCHECK_INTERVAL=5m` on testing and staging. The coturn check uses a local STUN request.
5. Verify `/health/ready` on your server. Set `CONNECT_CONTROL_URL=wss://YOUR_HOST/v1/ws` in
   `continoid-edition.properties`, then rebuild both apps.

### Relay configuration

The relay entrypoint checks `TURN_SECRET` as lowercase hex and `EXTERNAL_IP` as an IP literal
or public/private pair for a host behind NAT. Use literal addresses for `LISTENING_IP`.
Set `MIN_PORT` and `MAX_PORT` within 1 to 65535 with the minimum at or below the maximum.
`TOTAL_QUOTA` and `BPS_CAPACITY` accept non-negative integers. Keep the rendezvous relay entry
and coturn environment in sync. Rendezvous skips a relay whose secret is absent.

### Relay host firewall

Keep the relay's port range reachable for its own coturn traffic. Use the host firewall to
isolate other UDP services from relayed traffic. Check listening services locally before
deploying to a relay host. Keep `/v1/status` private at the reverse proxy. Leave the readiness
endpoint accessible to your health checks.

### Dokploy branch changes

For a Dokploy-managed instance, `server/deploy/switch-branch.sh BRANCH [--redeploy-relays]` takes
`DOKPLOY_URL`, `DOKPLOY_APP_ID`, `DOKPLOY_API_KEY_FILE` and optional space-separated
`DOKPLOY_RELAY_IDS` from your environment. In the development script the branch change queues a
rendezvous deployment. It also updates the branch settings of the listed relays. Pass
`--redeploy-relays` only when ready to roll those relay containers too.
