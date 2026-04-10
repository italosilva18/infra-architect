# infra-architect

Claude Code plugin with specialized agents for **Cloud Infrastructure Architecture** and **Software Architecture**, tailored for Go/Docker/VPS/Cloudflare stacks.

## Agents (6)

| Agent | Model | Description |
|-------|-------|-------------|
| **cloud-architect** | opus | VPS architecture, Nginx, Cloudflare, Docker Compose topology, monitoring |
| **software-architect** | opus | Clean Architecture, DDD, API design, microservices patterns in Go |
| **database-architect** | sonnet | PostgreSQL, MongoDB, Redis schema design, indexing, query optimization |
| **security-auditor** | opus | OWASP, Docker hardening, Nginx headers, SSH, firewall, secrets |
| **deployment-strategist** | sonnet | CI/CD, zero-downtime deploys, rollback, GitHub Actions, Makefile workflows |
| **infra-auditor** | sonnet | Audit Docker configs, port allocation, disk usage, container health |

## Skills (4)

| Skill | Trigger |
|-------|---------|
| **system-design** | Designing new systems, choosing tech stack, capacity planning |
| **infra-review** | Reviewing infrastructure health, Docker/Nginx/DB best practices |
| **migration-planner** | Database migrations, server moves, scaling strategies |
| **cost-optimizer** | VPS right-sizing, Docker resource optimization, provider comparison |

## Commands (2)

| Command | Description |
|---------|-------------|
| `/infra-audit [docker\|nginx\|security\|all]` | Audit current project infrastructure |
| `/arch-review [api\|data\|patterns\|all]` | Review Go project architecture |

## Hooks

- **PreToolUse:Bash** - Safety check for destructive commands (rm -rf, DROP DATABASE, docker prune, etc.)
- **SessionStart** - Auto-detects project type (Go, Docker, Node) and outputs context

## Target Stack

- **Backend**: Go (Gin, Fiber, Echo)
- **Databases**: PostgreSQL, MongoDB, Redis
- **Messaging**: RabbitMQ
- **Storage**: MinIO (S3-compatible)
- **Infrastructure**: Docker Compose, Nginx, VPS (Contabo/Hetzner)
- **CDN/DNS**: Cloudflare

## Installation

```bash
claude plugins add costalopes71/infra-architect
```

Or clone manually:

```bash
git clone https://github.com/costalopes71/infra-architect.git ~/.claude/plugins/cache/infra-architect/1.0.0
```

## License

MIT
