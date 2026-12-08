# Repository Guidelines

## Architecture Overview
- This repository manages a self-hosted homelab with Docker Compose.
- Root `compose.home.yaml`, `compose.business.yaml`, and `compose.hermes.yaml` include per-service files. Each root targets a separate Docker host.
- Each service lives in its own directory with isolated config.
- Home and Business each have their own local external `homelab` network. Hermes UI uses host networking and loopback.
- Persistence is handled with service-specific volumes and bind mounts.

## Project Structure & Module Organization
- Root files: `compose.home.yaml`, `compose.business.yaml`, `compose.hermes.yaml`, `README.md`, `LICENSE`, `.gitignore`.
- Service layout:
  - `service-name/compose.yaml`
  - `service-name/example.env`
  - Optional `service-name/config/` and `service-name/cache/`
- Runtime secrets/config:
  - Copy `service-name/example.env` to `service-name/.env`
  - Keep `.env` untracked (`**/.env` is gitignored)

## Build, Test, and Development Commands
- Create network (first run): `docker network create homelab`
- Start Home services: `docker compose -f compose.home.yaml up -d` (use the corresponding root on Business or Hermes).
- Start one service: `docker compose -f compose.home.yaml up -d SERVICE` (use the intended root, avoiding a second project)
- Stop all services: `docker compose -f compose.home.yaml down`
- Stop one service: `docker compose -f compose.home.yaml stop SERVICE` (use the intended root)
- Validate full config: `docker compose -f compose.home.yaml config`
- Validate one service: `docker compose -f service-name/compose.yaml config`
- Inspect status: `docker compose -f compose.home.yaml ps`
- Tail logs (all stack): `docker compose -f compose.home.yaml logs -f`
- Tail logs (single service compose): `docker compose -f service-name/compose.yaml logs -f`

## Coding Style & Naming Conventions
- Compose files are named `compose.yaml` with 2-space indentation.
- Service folders use kebab-case (for example, `nginx-manager/`, `home-assistant/`).
- Environment variables use UPPER_SNAKE_CASE.
- Do not hardcode secrets in Compose files.
- Prefer explicit `container_name`, `volumes`, and `env_file` declarations.

## Testing Guidelines
- Lint syntax: `docker compose config` must pass with no warnings.
- Smoke test a service:
  - `docker compose -f service-name/compose.yaml up -d`
  - `docker compose -f service-name/compose.yaml logs -f`
- Verify persistence by restarting and confirming data under mounted `config/`/volume paths.

## Commit & Pull Request Guidelines
- Use Conventional Commits:
  - `feat(scope): ...`
  - `fix(compose): ...`
  - `docs(readme): ...`
- PRs should include:
  - Summary of changes and rationale
  - Affected services and exposed ports
  - Validation steps with expected outcomes
  - Screenshots for UI-facing services when applicable

## Security & Configuration Tips
- Never commit real secrets.
- Keep `.env` local and use `example.env` placeholders in git.
- Prefer the external `homelab` network over host networking unless justified.
- For new services:
  1. Create `service-name/`
  2. Add `service-name/compose.yaml` with `homelab` external network and persistent volumes
  3. Add `service-name/example.env`
  4. Add the service path under the intended deployment root `include:`

## Service Categories
- Core infrastructure: Cloudflared, Pi-hole, Nginx Proxy Manager, Watchtower
- Media management: Jellyfin, Radarr, Sonarr, Prowlarr, qBittorrent
- Monitoring: Homarr, Dash, Uptime Kuma, Diun, Scrutiny
- Home automation: Home Assistant
- Productivity: n8n, Excalidraw, BrainBro (Business); Hermes UI (Hermes VM)
- Retired from deployment: Postiz, pgAdmin

## Important Files
- `compose.home.yaml`, `compose.business.yaml`, `compose.hermes.yaml`: independent deployment roots
- `README.md`: setup and service documentation
- `.gitignore`: excludes runtime config and state (`**/.env`, `**/config/`, `**/cache/`)

## Personal Configuration Reference
If you are an AI assistant working in a fork or personal deployment of this repo, check for `custom/HOMELAB.md`. This file (gitignored, never committed) may contain instance-specific details such as IP addresses, domain names, hardware specs, and backup configuration. It does not exist in the public repo — each user can create their own by running an AI assistant and asking it to document their setup.
