---
description: Audit infrastructure health of the current project
argument-hint: [docker|nginx|security|all]
allowed-tools: Read, Bash, Glob, Grep
model: sonnet
---

# Infrastructure Audit Command

You are performing an infrastructure audit on the current project. Follow the steps below based on the argument provided. If no argument is given, treat it as "all".

## Determine Scope

- If argument is "docker" -> perform only the Docker Analysis section
- If argument is "nginx" -> perform only the Nginx Analysis section
- If argument is "security" -> perform only the Security Analysis section
- If argument is "all" or no argument -> perform all sections

## Section 1: Docker Analysis

### 1.1 Find and Read Compose Files

Search for `docker-compose.yml`, `docker-compose.yaml`, `compose.yml`, or `compose.yaml` in the project root and subdirectories. Read each file found.

Check for:
- **Resource limits**: Does every service define `mem_limit` and `cpus`? Flag any service missing limits as WARNING.
- **Health checks**: Does every service have a `healthcheck` block? Flag missing health checks as WARNING.
- **Restart policy**: Every service should have `restart: unless-stopped` or `restart: always`. Flag `restart: no` or missing restart as WARNING.
- **Volumes**: Are named volumes used for persistent data (databases, uploads)? Flag anonymous volumes or bind mounts to data directories as WARNING.
- **Networks**: Are custom networks defined? Flag use of default network for multi-service stacks as INFO.
- **Environment variables**: Are secrets hardcoded in the compose file? Look for lines containing password, secret, key, or token values that are NOT using `${VAR}` syntax. Flag hardcoded secrets as CRITICAL.
- **Image tags**: Are images pinned to specific versions? Flag use of `:latest` tag as WARNING.
- **Logging**: Is log rotation configured (`logging` block with `max-size` and `max-file`)? Flag missing log rotation as WARNING.

### 1.2 Analyze Dockerfiles

Search for `Dockerfile`, `Dockerfile.*`, or `*.Dockerfile` in the project.

Check for:
- **Multi-stage builds**: Is there a builder stage and a runtime stage? Flag single-stage builds for Go projects as WARNING.
- **Non-root user**: Does the Dockerfile create and switch to a non-root user (`USER` instruction)? Flag running as root as WARNING.
- **Health check**: Is `HEALTHCHECK` defined in the Dockerfile? (This is secondary to compose healthcheck but good practice.) Note as INFO if missing.
- **Layer optimization**: Is `go mod download` run before copying source code (to leverage Docker layer caching)? Flag if all code is copied before dependency download as INFO.
- **Base image**: Is alpine, distroless, or scratch used for the runtime stage? Note the base image and its approximate size.
- **Build flags**: For Go, check if `-ldflags="-s -w"` is used to strip debug info. Note as INFO.
- **.dockerignore**: Does a `.dockerignore` file exist? Flag missing .dockerignore as WARNING.

## Section 2: Nginx Analysis

### 2.1 Find Nginx Configurations

Search for Nginx config files: `nginx.conf`, `nginx/*.conf`, `nginx/**/*.conf`, `conf.d/*.conf`, or any `.conf` file in directories named `nginx`.

If no Nginx configs are found in the project, check if there is a reference to Nginx in docker-compose files (as an image or service name). Report "No Nginx configuration found in project" and skip this section.

### 2.2 Check Configurations

For each Nginx config file found:

- **SSL configuration**: Check for `ssl_protocols` directive. Flag if TLS 1.0 or 1.1 is enabled as CRITICAL. Check for `ssl_certificate` and `ssl_certificate_key` directives.
- **Security headers**: Search for these headers in the config:
  - `Strict-Transport-Security` (HSTS) -> CRITICAL if missing on HTTPS servers
  - `X-Content-Type-Options` -> WARNING if missing
  - `X-Frame-Options` -> WARNING if missing
  - `Content-Security-Policy` -> INFO if missing
- **Rate limiting**: Check for `limit_req_zone` and `limit_req` directives. Flag absence as WARNING.
- **Gzip compression**: Check for `gzip on` and `gzip_types`. Flag missing compression as WARNING.
- **Upstream configuration**: Check for `upstream` blocks. If present, verify `keepalive`, `max_fails`, and `fail_timeout` parameters. Flag missing health parameters as INFO.
- **Proxy timeouts**: Check for `proxy_read_timeout`, `proxy_connect_timeout`, `proxy_send_timeout`. Flag if all use defaults (missing) as INFO.
- **HTTP to HTTPS redirect**: Check if there is a server block on port 80 that redirects to HTTPS. Flag missing redirect as WARNING.
- **Server tokens**: Check for `server_tokens off`. Flag if missing as INFO (exposes Nginx version).

## Section 3: Security Analysis

### 3.1 Environment Files

Search for `.env`, `.env.*`, `*.env` files in the project.

- Report the EXISTENCE of each .env file found but DO NOT read or display their contents.
- Check if `.env` is listed in `.gitignore`. Flag if NOT gitignored as CRITICAL.
- Check if any `.env.example` or `.env.sample` exists (good practice). Note as INFO if missing.

### 3.2 Secrets in Code

Search for potential hardcoded secrets in compose files, config files, and source code:
- Search for patterns like `password:`, `secret:`, `api_key:`, `token:` with literal values (not variable references).
- DO NOT search inside `.env` files (those are expected to contain secrets).
- Flag any hardcoded secrets found as CRITICAL.

### 3.3 Docker Security

From compose files already analyzed:
- Check for `privileged: true` on any service. Flag as CRITICAL.
- Check for Docker socket mounts (`/var/run/docker.sock`). Flag as CRITICAL unless it is a monitoring tool (like Portainer, Traefik).
- Check for `network_mode: host`. Flag as WARNING.
- Check for exposed ports that should be internal only (database ports 5432, 27017, 6379, 5672, 15672, 9000 bound to `0.0.0.0`). Flag as CRITICAL.

### 3.4 Dockerfile Security

From Dockerfiles already analyzed:
- Running as root (no USER instruction). Flag as WARNING.
- Using `:latest` tag for base images. Flag as WARNING (unpinned dependencies).
- COPY or ADD of sensitive files. Flag `.env`, credentials, or key files being copied as CRITICAL.

## Output Format

Produce a structured report with the following format:

```
## Infrastructure Audit Report
Project: <project name or directory>
Scope: <docker|nginx|security|all>
Date: <current date>

### Summary
- Critical issues: N
- Warnings: N
- Info items: N

### Critical Issues (Fix Immediately)
1. [Category] Description
   File: <file path>
   Line: <line number if applicable>
   Fix: <recommended action>

### Warnings (Should Fix)
1. [Category] Description
   File: <file path>
   Fix: <recommended action>

### Informational
1. [Category] Description
   Note: <explanation>

### Recommendations (Priority Order)
1. <Most impactful recommendation>
2. <Second most impactful>
...
```

Sort issues by severity (CRITICAL first), then by category. Be specific about file paths and line numbers. Provide actionable fix recommendations, not just descriptions of problems.
