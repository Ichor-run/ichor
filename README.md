# Ichor

> **Early Alpha:** Ichor is under active development. Expect rough edges, evolving schemas, and breaking changes while we stabilize the forge, sync protocol, and hub.

**Self-hosted Git & LFS forge, hybrid local-first + cloud Spot CI orchestrator (macOS, Linux, and Windows), and server-owned agentic CI control plane.**

Written in [Blood](https://github.com/anomalyco/blood) (`v0.0.19`) with embedded SQLite, a zero-JavaScript web console, a signed macOS app (`Ichor.dmg`), and the `ichor.run` public snapshot accelerator.

[Website: ichor.run](https://ichor.run) | [Quickstart](#5-minute-quickstart) | [Screenshots](#visual-tour) | [CI Control Plane](#ci-control-plane) | [REST & MCP](#rest-and-mcp) | [Deploy on Coolify](#deploy-on-coolify)

---

![Ichor Overview Dashboard](docs/screenshots/overview.png)
*Live fleet overview: local Linux and macOS runner slots, automatic Azure/AWS Spot spillover, active jobs, and hard spend ceilings.*

## Why Ichor?

Agentic coding turns CI into a bottleneck: agents push at machine speed, burst past local hardware, burn cloud budgets, and quietly weaken tests or skip checks to get green builds. Ichor puts code hosting, hybrid compute, and CI policy under one roof:

- **Local-first compute with automatic Spot spillover:** Run macOS signing jobs on your own Mac and steady Linux workloads on local hosts with hard concurrency caps. When queues surge, Ichor spills automatically to **Azure Spot** (`eastus2`, `Standard_D*alds_v6` with Ephemeral NVMe OS disks) and fails over to **AWS Spot** (`us-east-1`, EC2 `CreateFleet`) or On-Demand under strict daily and monthly spend caps.
- **Self-hosted Git & LFS forge built for agents:** Bare reftable Git repositories, Smart HTTP v2, Git LFS storage (up to 256 MiB per HTTP transfer), repository- and branch-prefix-scoped `ich_agt_*` tokens, change requests (`-o cr.create`), and an adaptive parallel merge queue.
- **Server-owned CI Control Plane:** Check definitions live in Ichor rather than in branches agents can edit. Push-time `proc-receive` gates catch test tampering, suppression directives, overtesting bloat, unsafe SQL migrations, and compiler diagnostics before code lands, parking rejected pushes with structured diagnostics for the agent.
- **Tier-1 language adapters + Code Map:** First-class static push checks, impact analysis, and certificate reuse for **Blood**, **Strict TypeScript**, **Rust**, **Go**, and **Swift** (plus Tier-2 compatibility for existing projects), backed by nightly canary validation.
- **Dedicated AI CI Reviewer:** Automatically investigates test-vs-spec deadlocks (`needs_spec_fix`) and multi-branch failure outbreaks, presenting clear human ruling controls under strict per-review and daily USD caps.
- **Zero-config in-app connections (`/settings`):** Configure GitHub App, Azure, AWS, OIDC single sign-on, AI reviewer keys, and rotated cache/agent tokens straight from the browser with atomic `0600` secret storage and instant hot reload.
- **Drop-in GitHub Actions Cache v2 & Quota Manager:** `actions/cache@v4+` compatible cache server (Azure Blob SAS or local disk with LRU/TTL pruning) alongside a continuous background control loop (5-second dispatch/reap tick) and GitHub hosted-minute tracking.

Learn more at **[ichor.run](https://ichor.run)**.

## Visual Tour

### Server-Owned CI Checks & Policy Proposals

![Ichor CI Control Plane](docs/screenshots/ci-control-plane.png)
*Tier-1 language checks held in Ichor's database so branches cannot disable them, with human-only approval gates for policy changes.*

### Dedicated AI CI Reviewer & Spec-Conflict Rulings

![Ichor AI CI Reviewer](docs/screenshots/ai-reviewer.png)
*Budget-capped AI diagnoses for test-vs-spec conflicts and cross-branch outbreaks, with explicit operator rulings.*

### Unified Settings & Hot-Reloaded Connections

![Ichor Admin Settings](docs/screenshots/settings.png)
*Manage GitHub App, Azure Spot, AWS Spot, OIDC SSO, and rotated tokens in-app with atomic `0600` secret persistence.*

## 5-Minute Quickstart

### Option 1: Docker Compose (fastest)

Clone this repository, generate a persistent `.env` file with an admin token, and start Ichor (binds to `127.0.0.1:8080` by default):

```sh
git clone https://github.com/Ichor-run/ichor.git
cd ichor
TOKEN="$(openssl rand -hex 32)"
printf 'ICHOR_ADMIN_TOKEN=%s\nICHOR_PUBLIC_URL=http://localhost:8080\n' "$TOKEN" > .env
echo "Your Ichor admin token: $TOKEN"
docker compose up -d --build
```

Open `http://localhost:8080`, sign in with the printed admin token, and visit `/settings` to connect GitHub, Azure, AWS, or OIDC SSO. `.env` is ignored by Git and Docker so future `docker compose up` commands keep your token. Set `ICHOR_BIND=0.0.0.0` in `.env` only when publishing behind a reverse proxy or firewall.

### Option 2: Build from Source (Blood `v0.0.19`)

Ichor is written in [Blood](https://github.com/anomalyco/blood) (`v0.0.19`, currently pre-alpha). With the Blood toolchain installed (`~/.blood/bin` on `PATH`):

```sh
export PATH="$HOME/.blood/bin:$PATH"
blood check
blood test
blood build ichor.main -o ./ichor
blood build ichor_agent.main -o ./ichor-agent
PORT=8080 ICHOR_LOOPBACK=1 ICHOR_DB=./ichor.db ./ichor
```

When both `ICHOR_ADMIN_TOKEN` and OIDC SSO are unset, the browser console opens in local single-owner mode for fast evaluation. Always set `ICHOR_ADMIN_TOKEN` or OIDC SSO before exposing Ichor on a network.

### Connect a Local Linux or macOS Runner Host

Run the lightweight `ichor-agent` binary on any Linux workstation or macOS host (for Apple builds/signing), pointing `ICHOR_PORTAL_URL` at your Ichor server and `ICHOR_AGENT_ENDPOINT` at the address the server can reach this host on:

```sh
ICHOR_NODE_ID=node-local-linux \
ICHOR_PORTAL_URL=https://ci.example.com \
ICHOR_AGENT_ENDPOINT=http://linux-runner.local:9410 \
ICHOR_AGENT_PORT=9410 \
ICHOR_AGENT_TOKEN="<token-from-settings>" \
./ichor-agent
```

## Deploy on Coolify

1. Create a new Coolify Application pointing to this repository (`Dockerfile` build pack).
2. Mount a persistent volume at `/data` and expose port `8080`.
3. Set `ICHOR_ADMIN_TOKEN` and `ICHOR_PUBLIC_URL` (for example `https://ci.example.com`).
4. Sign in and configure GitHub, Azure, AWS, and OIDC SSO at `/settings`.
5. Point your GitHub App webhook URL to `https://<your-domain>/webhooks/github`.

### Traefik Timeout Configuration (for large Git/LFS transfers)

Leave buffering middleware off the Ichor route. In [Coolify dynamic configuration](https://coolify.io/docs/knowledge-base/proxy/traefik/dynamic-config), attach the following [servers transport](https://doc.traefik.io/traefik/reference/routing-configuration/http/load-balancing/serverstransport/) (`traefik.http.services.<service>.loadbalancer.serverstransport=ichor@file`):

```yaml
http:
  serversTransports:
    ichor:
      forwardingTimeouts:
        responseHeaderTimeout: 600s
        idleConnTimeout: 600s
```

Set matching client timeouts on the HTTPS [entry point](https://doc.traefik.io/traefik/reference/install-configuration/entrypoints/):

```yaml
entryPoints:
  https:
    transport:
      respondingTimeouts:
        readTimeout: 600s
        writeTimeout: 600s
        idleTimeout: 600s
```

## Settings, SSO & Connections

Admins configure GitHub, Azure, AWS, OIDC SSO, admin usernames, default repository owner, image builds, and cache/agent tokens at `/settings`. Changes take effect on the next request and control tick without restarting.

- **Persistence:** `settings.json` and `settings.secrets.json` are stored alongside `ICHOR_DB`. Secrets are written atomically with mode `0600`.
- **Overrides:** Each saved section overrides its environment defaults. Leaving a secret input blank preserves the existing secret; checking **Clear saved value** removes the override and falls back to the environment variable (if set).
- **OIDC SSO environment defaults:** `ICHOR_OIDC_ISSUER`, `ICHOR_OIDC_CLIENT_ID`, `ICHOR_OIDC_CLIENT_SECRET`, `ICHOR_OIDC_DISPLAY_NAME` (default `SSO`), `ICHOR_ADMINS` (comma-separated admin usernames), and `ICHOR_SESSION_SECRET`.
- **Token rotation:** Rotating a cache or agent token generates a fresh 64-character secret shown once on that response.
- **Lockout protection:** When using OIDC SSO without `ICHOR_ADMIN_TOKEN`, Ichor prevents removing your own username from Admins or disabling SSO.

### ichor-hub sign-in

Set `ICHOR_HUB_PUBLIC_URL` to the browser origin (default `https://ichor.run`). Email sign-in sends a six-digit code through AWS SES v2. Set `ICHOR_SES_ACCESS_KEY_ID`, `ICHOR_SES_SECRET_ACCESS_KEY`, `ICHOR_SES_REGION` (default `us-east-1`) and a verified `ICHOR_SES_FROM` (default `Ichor <auth@ichor.run>`). Temporary credentials also use `ICHOR_SES_SESSION_TOKEN`. The credentials and region fall back to `AWS_ACCESS_KEY_ID`, `AWS_SECRET_ACCESS_KEY`, `AWS_SESSION_TOKEN` and `AWS_REGION`.

For optional GitHub sign-in, set `ICHOR_GITHUB_CLIENT_ID` and `ICHOR_GITHUB_CLIENT_SECRET`. Register `/auth/github/callback` on the public origin as the callback URL. The endpoint overrides are `ICHOR_SES_ENDPOINT`, `ICHOR_GITHUB_AUTH_URL` and `ICHOR_GITHUB_API_URL`.

## Hosting Repositories & Agent Pushes

Ichor requires Git with reftable support, Git LFS on clients, `curl`, `awk`, and `zlib`. At startup, the server installs receive hooks that communicate over an ephemeral loopback listener (only expose the main HTTP port). Maximum HTTP request body size is 256 MiB.

- `ICHOR_DATA_DIR` defaults to `./ichor-data` locally and `/data` in Docker. Persist `repos`, `lfs`, `hooks`, and `logs` alongside `ICHOR_DB`.
- `ICHOR_PUBLIC_URL` sets clone and LFS transfer URLs.
- `ICHOR_DEFAULT_OWNER` defaults to `ichor`. Append `?anon=1` to preview a public repository as a guest.

Create a repository at `/repos`, mint a personal or agent token at `/tokens`, and push with any non-empty Git username and the token as password:

```sh
git clone https://ci.example.com/acme/demo.git
cd demo
git lfs install --local
git lfs track "*.bin"
git add .gitattributes
git commit -m "Track binary files with LFS"
git push -u origin main
```

With an agent token scoped to `t3/*`, open a change request directly on push:

```sh
git switch -c t3/update
git add README.md
git commit -m "Update docs"
git push -u origin HEAD -o cr.create -o "cr.title=Update docs"
```

The post-receive hook records the change at `/crs` and triggers matching workflows (`merge_group` for merge queue batches, falling back to `push` on the default branch).

## CI Control Plane

- `/ci`: Server-owned Tier-1 / Tier-2 check registry and pending policy proposals.
- `/ci/reviewer`: AI CI Reviewer settings, API key (`ci_reviewer.key`, mode `0600`), daily/per-review USD caps, and open ruling inbox.
- `/ci/flakes`: Multi-branch outbreak detection, flake quarantine, and test hygiene audit.
- `/ci/graph`: Tier-1 Code Map stats, certificate reuse, epoch resets, and nightly canary status.
- `/crs?state=needs_spec_fix`: Change requests held for human spec-vs-test rulings.

Persist `ci_control.db`, `ci_graph.db`, `ci_reviewer.json`, and `ci_reviewer.key` alongside `ICHOR_DB`. Environment defaults for the reviewer: `ICHOR_REVIEWER_ENABLED=1`, `ICHOR_REVIEWER_PROVIDER` (`openai_compat` or `anthropic`), `ICHOR_REVIEWER_URL`, `ICHOR_REVIEWER_MODEL`, `ICHOR_REVIEWER_API_KEY`, `ICHOR_REVIEWER_DAILY_CAP_USD` (default `5.00`), and `ICHOR_REVIEWER_PER_CAP_USD` (default `0.50`). Set `ICHOR_LOOPBACK=1` to bind only to `127.0.0.1`.

Authenticated CI API routes accept the admin token or a repository-scoped Bearer token with `check:read` (`GET /api/ci/checks`, `GET /api/ci/graph/stats`) or `check:write` (`POST /api/ci/observations`, `POST /api/ci/canary`).

## REST and MCP

Send JSON requests with `Authorization: Bearer <token>`. Example: mint a repository- and branch-scoped `ich_agt_*` token via `POST /api/v1/tokens`:

```json
{"kind":"agent","name":"CI worker","repos":["REPOSITORY_ID"],"branch_prefix":"t3/*","scopes":["git:read","git:write","cr:read","cr:write"]}
```

- **Repos:** `GET` / `POST /api/v1/repos`, `PATCH /api/v1/repos/{owner}/{repo}`, `GET .../read?ref=main&path=README.md`
- **Change Requests:** `GET /api/v1/crs`, `GET` / `POST .../crs`, `GET .../crs/{num}`, `GET .../crs/{num}/diff?rev=2&base_rev=1`, `GET .../crs/{num}/comments`, `POST .../crs/{num}/reviews`, `POST .../crs/{num}/queue`
- **Queue & Checks:** `GET .../queue`, `POST` / `GET .../checks/{sha}`, `GET .../checks/{id}/log`
- **Tokens:** `GET /api/v1/tokens`, `DELETE /api/v1/tokens/{id}?cascade=1`

Built-in MCP server at `POST /mcp` (JSON-RPC 2.0, start with `initialize` and `tools/list`), including `cr_diff`, `ichor_ci_diagnostics`, `ichor_speculative_verify`, `ichor_verify_status`, `ichor_verify_cancel`, and `ichor_flag_needs_spec_fix`:

```json
{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"cr_diff","arguments":{"owner":"acme","repo":"demo","number":1}}}
```

## Workspace Layout

| Package | Responsibility |
|---|---|
| `app/ichor` | Main control-plane & web portal binary |
| `app/ichor-agent` | Lightweight local Linux / macOS host agent binary |
| `pkg/core` | Domain models, embedded `bsqlite` SQLite store, cost ledger, spillover router |
| `pkg/portal` | `pkg/http` router, OIDC SSO, `/settings`, REST/webhook/cache endpoints, zero-JS HTML/CSS UI |
| `pkg/forge`, `pkg/forge_http` | Bare reftable Git repos, Smart HTTP v2, LFS storage, scoped tokens, `proc-receive` hooks |
| `pkg/forge_cr`, `pkg/forge_ci`, `pkg/forge_api` | Change requests, reviews, adaptive merge batches, workflow runner, mirroring, REST & MCP |
| `pkg/ci_control`, `pkg/ci_lang`, `pkg/ci_graph` | Server-owned CI policy, anti-tampering/hygiene, 5 Tier-1 adapters, SQL/TLA+ gates, Code Map |
| `pkg/ci_exec`, `pkg/ci_reviewer` | Merkle EnvFS sandboxes, action coalescer, batching, budget-capped AI CI Reviewer |
| `pkg/github`, `pkg/providers`, `pkg/cache`, `pkg/images` | GitHub App RS256 auth, Azure/AWS Spot & local dispatch, Cache v2, Packer/Docker/Tart builders |
| `pkg/netffi` | Thin C FFI (`libcurl`, Apple `Security.framework` / OpenSSL RS256) |
| `specs/tla` | Formal TLA+ models (`MergeQueue.tla`, `MirrorSync.tla`) verified with `everystate` |

## Links

- Project homepage: **[https://ichor.run](https://ichor.run)**
- Source code: **[github.com/Ichor-run/ichor](https://github.com/Ichor-run/ichor)**
- Blood programming language: **[github.com/anomalyco/blood](https://github.com/anomalyco/blood)**
- Third-party attributions: **[THIRD-PARTY-NOTICES.md](THIRD-PARTY-NOTICES.md)**

## License

MIT License. See [LICENSE](LICENSE) for details.
