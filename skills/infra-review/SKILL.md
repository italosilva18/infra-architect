---
name: infra-review
description: "Use when reviewing existing infrastructure setup, auditing Docker Compose configurations, checking server health, or evaluating infrastructure best practices."
---

# Infrastructure Review Checklist

Use this checklist-based guide to systematically review and audit infrastructure for Go-based backend systems deployed on VPS with Docker Compose, Nginx, Cloudflare, and associated services.

For each section: identify what to check, run the verification commands, and classify findings as GOOD, WARNING, or CRITICAL.

---

## 1. Docker Compose Review

### Resource Limits
- [ ] Every service has `mem_limit` / `memswap_limit` defined
- [ ] Every service has `cpus` limit defined
- [ ] Limits are proportional to the service's actual needs

**How to check:**
```bash
# Show all services and their resource limits
docker compose config | grep -A5 -E "(mem_limit|cpus|memswap)"

# Check current resource usage vs limits
docker stats --no-stream --format "table {{.Name}}\t{{.CPUPerc}}\t{{.MemUsage}}\t{{.MemPerc}}"
```

**GOOD**: Every service has explicit limits. No container uses >80% of its limit under normal load.
**WARNING**: Some services missing limits, or usage regularly exceeds 70% of limit.
**CRITICAL**: No resource limits defined. A single runaway container can OOM-kill the host.

### Health Checks
- [ ] Every service has a `healthcheck` defined
- [ ] Health check intervals are appropriate (not too frequent, not too slow)
- [ ] `depends_on` uses `condition: service_healthy` where applicable

**How to check:**
```bash
# List health status of all containers
docker ps --format "table {{.Names}}\t{{.Status}}"

# Check healthcheck config per service
docker inspect --format='{{json .Config.Healthcheck}}' <container_name>
```

**GOOD**: All services have health checks. `depends_on` uses health conditions for startup ordering.
**WARNING**: Some services lack health checks, or intervals are misconfigured (e.g., 5s interval with 30s timeout).
**CRITICAL**: No health checks. Containers may be running but unresponsive without detection.

### Restart Policy
- [ ] All services use `restart: unless-stopped` or `restart: always`
- [ ] No service uses `restart: no` in production

**How to check:**
```bash
docker inspect --format='{{.HostConfig.RestartPolicy.Name}}' $(docker ps -q)
```

**GOOD**: All services restart automatically on failure.
**CRITICAL**: Services do not restart, requiring manual intervention after crashes.

### Volumes
- [ ] Named volumes used for all persistent data (databases, uploads, certs)
- [ ] No bind mounts to sensitive host directories
- [ ] Volume drivers and backup strategies defined

**How to check:**
```bash
# List all volumes and their mount points
docker volume ls
docker inspect --format='{{json .Mounts}}' <container_name> | jq .

# Check volume disk usage
docker system df -v | head -40
```

**GOOD**: Named volumes for all persistent data. Regular volume backups configured.
**WARNING**: Mix of named volumes and bind mounts without clear rationale.
**CRITICAL**: Important data on anonymous volumes (lost on `docker compose down`).

### Networks
- [ ] Custom bridge networks defined (not using `default`)
- [ ] Services only connected to networks they need
- [ ] No service uses `network_mode: host` unnecessarily

**How to check:**
```bash
docker network ls
docker network inspect <network_name> | jq '.[0].Containers'
```

**GOOD**: Isolated networks per logical group. Services only see what they need.
**WARNING**: All services on a single flat network.
**CRITICAL**: Using host networking or exposing internal services to the host network.

### Environment Variables
- [ ] Secrets loaded from `.env` file or Docker secrets, not hardcoded
- [ ] `.env` file is in `.gitignore`
- [ ] No sensitive values visible in `docker compose config` output in CI logs

**How to check:**
```bash
# Check if .env is gitignored
git check-ignore .env

# Check for hardcoded secrets in compose file (look for passwords, keys, tokens)
grep -iE "(password|secret|key|token):" docker-compose.yml | grep -v '${' 
```

**GOOD**: All secrets externalized to `.env` or Docker secrets. `.env` is gitignored.
**CRITICAL**: Passwords hardcoded in compose file or committed to git.

---

## 2. Nginx Review

### SSL Configuration
- [ ] TLS 1.2+ only (no SSLv3, TLS 1.0, TLS 1.1)
- [ ] Strong cipher suite configured
- [ ] OCSP stapling enabled
- [ ] SSL certificate is valid and not expiring within 30 days

**How to check:**
```bash
# Check SSL certificate expiry
echo | openssl s_client -servername <domain> -connect <domain>:443 2>/dev/null | openssl x509 -noout -dates

# Test SSL configuration
curl -sI https://<domain> | head -20

# Check TLS versions accepted (from server)
grep -r "ssl_protocols" /etc/nginx/
```

**GOOD**: TLS 1.2+, strong ciphers, valid cert with >30 days remaining, OCSP stapling on.
**WARNING**: Certificate expiring within 30 days, or TLS 1.1 still enabled.
**CRITICAL**: SSLv3 or TLS 1.0 enabled, expired certificate, or no SSL at all.

### Security Headers
- [ ] `Strict-Transport-Security` (HSTS) with `max-age >= 31536000`
- [ ] `X-Content-Type-Options: nosniff`
- [ ] `X-Frame-Options: DENY` or `SAMEORIGIN`
- [ ] `X-XSS-Protection: 1; mode=block`
- [ ] `Content-Security-Policy` defined
- [ ] `Referrer-Policy` defined

**How to check:**
```bash
curl -sI https://<domain> | grep -iE "(strict-transport|x-content-type|x-frame|x-xss|content-security|referrer-policy)"
```

**GOOD**: All security headers present with appropriate values.
**WARNING**: Missing 1-2 non-critical headers.
**CRITICAL**: No HSTS, no X-Frame-Options, or no CSP on a user-facing application.

### Rate Limiting
- [ ] Rate limiting configured for API endpoints
- [ ] Login/auth endpoints have stricter rate limits
- [ ] Rate limit zones defined with appropriate burst values

**How to check:**
```bash
grep -r "limit_req" /etc/nginx/
grep -r "limit_req_zone" /etc/nginx/
```

**GOOD**: Rate limiting on all API endpoints, stricter on auth. Burst values tuned.
**WARNING**: Rate limiting exists but only on some endpoints.
**CRITICAL**: No rate limiting at all. Server is vulnerable to brute force and abuse.

### Upstream Health and Load Balancing
- [ ] Upstream blocks define `max_fails` and `fail_timeout`
- [ ] Upstream blocks use `keepalive` connections
- [ ] Proxy timeouts are configured (`proxy_read_timeout`, `proxy_connect_timeout`)

**How to check:**
```bash
grep -rA5 "upstream" /etc/nginx/conf.d/
grep -r "proxy_read_timeout\|proxy_connect_timeout\|proxy_send_timeout" /etc/nginx/
```

**GOOD**: Health parameters set, keepalive enabled, timeouts appropriate for service SLAs.
**WARNING**: Default timeouts (60s) which may be too long for API endpoints.
**CRITICAL**: No upstream health checks, no timeouts configured.

### Compression and Caching
- [ ] Gzip enabled for text-based responses (JSON, HTML, CSS, JS)
- [ ] `gzip_min_length` set (typically 256 or 1024)
- [ ] Static asset caching headers configured (`Cache-Control`, `Expires`)
- [ ] Proxy cache configured for cacheable API responses (optional)

**How to check:**
```bash
grep -r "gzip" /etc/nginx/nginx.conf
grep -r "expires\|Cache-Control" /etc/nginx/
curl -sI -H "Accept-Encoding: gzip" https://<domain>/api/v1/health | grep -i "content-encoding"
```

**GOOD**: Gzip on for API/text responses, static assets cached with long TTL.
**WARNING**: Gzip enabled but missing some MIME types, or no static caching.
**CRITICAL**: No compression. Wasting bandwidth on every response.

---

## 3. Database Review

### Connection Management
- [ ] Connection pool size configured in application (not unlimited)
- [ ] `max_connections` set appropriately on database server
- [ ] Connection pooler used for PostgreSQL (pgbouncer) if >100 connections needed
- [ ] Idle connection timeout configured

**How to check:**
```bash
# PostgreSQL
docker exec <pg_container> psql -U <user> -d <db> -c "SHOW max_connections;"
docker exec <pg_container> psql -U <user> -d <db> -c "SELECT count(*) FROM pg_stat_activity;"

# MongoDB
docker exec <mongo_container> mongosh --eval "db.serverStatus().connections"

# Redis
docker exec <redis_container> redis-cli INFO clients | grep connected
```

**GOOD**: Pool size matches expected concurrency. Active connections well below max.
**WARNING**: Active connections >70% of max during normal load.
**CRITICAL**: No pool limit, or connections regularly maxing out.

### Indexes
- [ ] All frequently queried fields are indexed
- [ ] No unused indexes consuming write overhead
- [ ] Compound indexes match query patterns
- [ ] Index sizes are reasonable relative to data size

**How to check:**
```bash
# PostgreSQL - unused indexes
docker exec <pg_container> psql -U <user> -d <db> -c "
SELECT schemaname, relname, indexrelname, idx_scan
FROM pg_stat_user_indexes
WHERE idx_scan = 0 AND indexrelname NOT LIKE '%pkey%'
ORDER BY pg_relation_size(indexrelid) DESC;"

# PostgreSQL - missing indexes (seq scans on large tables)
docker exec <pg_container> psql -U <user> -d <db> -c "
SELECT relname, seq_scan, seq_tup_read, idx_scan
FROM pg_stat_user_tables
WHERE seq_scan > 100 AND seq_tup_read > 10000
ORDER BY seq_tup_read DESC;"

# MongoDB - index usage
docker exec <mongo_container> mongosh --eval "db.getCollectionNames().forEach(function(c) { print(c); printjson(db[c].getIndexes()); })"
```

**GOOD**: All query patterns covered by indexes. No unused indexes.
**WARNING**: Some slow queries doing sequential scans on medium tables.
**CRITICAL**: Large tables (>100K rows) with no indexes on filtered/sorted columns.

### Backup Schedule
- [ ] Automated daily backups configured
- [ ] Backup retention policy defined (e.g., 7 daily, 4 weekly, 3 monthly)
- [ ] Backups stored off-server (different disk, remote location)
- [ ] Backup restoration tested within the last 30 days

**How to check:**
```bash
# Check for backup cron jobs
crontab -l | grep -i "backup\|dump\|pg_dump\|mongodump"

# Check recent backup files
ls -lah /path/to/backups/ | tail -10

# Verify backup file integrity
pg_restore --list /path/to/latest_backup.dump | head -5
# or
mongorestore --dryRun --archive=/path/to/latest_backup.archive
```

**GOOD**: Daily automated backups, off-server storage, tested restoration.
**WARNING**: Backups exist but not tested, or stored on same disk.
**CRITICAL**: No automated backups, or backups have not run successfully in >7 days.

### Replication and HA
- [ ] Read replicas configured for read-heavy workloads
- [ ] Replication lag monitored
- [ ] Failover procedure documented and tested

**How to check:**
```bash
# PostgreSQL replication status
docker exec <pg_container> psql -U <user> -c "SELECT * FROM pg_stat_replication;"

# MongoDB replica set status
docker exec <mongo_container> mongosh --eval "rs.status()"
```

**GOOD**: Replication active, lag <1s, failover documented.
**WARNING**: Replication configured but not monitored, or lag >5s.
**CRITICAL**: Single database instance with no replication for production workloads.

---

## 4. Security Review

### Firewall Rules
- [ ] Only necessary ports exposed (22, 80, 443)
- [ ] SSH on non-default port or behind VPN
- [ ] Database ports NOT exposed to the internet
- [ ] Docker daemon socket not exposed

**How to check:**
```bash
# Check listening ports
ss -tlnp | grep -v "127.0.0.1"

# Check firewall rules
sudo ufw status verbose
# or
sudo iptables -L -n | head -40

# Check if Docker ports are exposed externally
docker ps --format "table {{.Names}}\t{{.Ports}}" | grep "0.0.0.0"
```

**GOOD**: Only 80/443 (and SSH) exposed. All internal services on Docker internal networks.
**WARNING**: Some non-essential ports exposed but firewalled.
**CRITICAL**: Database ports (5432, 27017, 6379) exposed to 0.0.0.0. Docker socket mounted in containers.

### SSH Configuration
- [ ] Password authentication disabled (key-only)
- [ ] Root login disabled
- [ ] SSH port changed from 22 (optional but recommended)
- [ ] Fail2ban or similar installed and active

**How to check:**
```bash
grep -E "^(PasswordAuthentication|PermitRootLogin|Port)" /etc/ssh/sshd_config
systemctl status fail2ban
fail2ban-client status sshd 2>/dev/null
```

**GOOD**: Key-only auth, no root login, fail2ban active with reasonable ban time.
**WARNING**: Password auth enabled but with strong passwords and fail2ban.
**CRITICAL**: Root login with password enabled. No brute-force protection.

### Docker Security
- [ ] Containers run as non-root user
- [ ] No `--privileged` containers unless absolutely necessary
- [ ] Docker socket not mounted into containers
- [ ] Images from trusted registries, pinned to specific versions (not `latest`)
- [ ] Docker content trust enabled (optional)

**How to check:**
```bash
# Check for privileged containers
docker inspect --format='{{.Name}} privileged={{.HostConfig.Privileged}}' $(docker ps -q)

# Check user running inside containers
docker inspect --format='{{.Name}} user={{.Config.User}}' $(docker ps -q)

# Check for Docker socket mounts
docker inspect --format='{{.Name}} {{range .Mounts}}{{.Source}}{{end}}' $(docker ps -q) | grep docker.sock

# Check image tags
docker ps --format "{{.Image}}" | sort | uniq
```

**GOOD**: Non-root containers, no privileged mode, pinned image versions.
**WARNING**: Some containers running as root but without privileged mode.
**CRITICAL**: Privileged containers, Docker socket exposed, using `latest` tags in production.

### Secrets Management
- [ ] No secrets in code repositories
- [ ] No secrets in Docker image layers
- [ ] Secrets rotated on a schedule
- [ ] Different credentials for each environment

**How to check:**
```bash
# Search for potential secrets in git history
git log --all -p | grep -iE "(password|secret|api.?key|token)\s*[:=]" | head -20

# Check Docker image history for leaked secrets
docker history --no-trunc <image_name> | grep -iE "(password|secret|key)"
```

**GOOD**: Secrets in `.env` files (gitignored), different per environment, rotated quarterly.
**CRITICAL**: Secrets committed to git, baked into Docker images, or shared across environments.

### TLS / Encryption
- [ ] All external traffic over HTTPS
- [ ] Internal service communication encrypted (or on isolated Docker network)
- [ ] Database connections encrypted (if not on localhost/Docker network)
- [ ] Sensitive data encrypted at rest where required

**How to check:**
```bash
# Check if any service accepts HTTP without redirect
curl -sI http://<domain> | head -5  # Should show 301/302 to HTTPS

# Check internal service connections
docker exec <api_container> env | grep -i "ssl\|tls"
```

**GOOD**: HTTPS everywhere, HTTP redirects to HTTPS, internal traffic on isolated networks.
**CRITICAL**: API endpoints accessible over plain HTTP, database connections unencrypted over public network.

---

## 5. Performance Review

### System Resources
- [ ] CPU usage: sustained <70% at peak
- [ ] Memory usage: <80% of total (leaving headroom for spikes)
- [ ] Disk I/O: no sustained high iowait
- [ ] Swap usage: ideally 0 or very low
- [ ] Network: no packet drops, reasonable bandwidth usage

**How to check:**
```bash
# CPU and memory overview
top -bn1 | head -5

# Disk usage
df -h

# Disk I/O
iostat -x 1 3 2>/dev/null || cat /proc/diskstats

# Swap usage
free -h

# Network stats
ss -s

# Container resource usage
docker stats --no-stream
```

**GOOD**: All metrics within healthy ranges. Swap at 0. No container near its limits.
**WARNING**: Some metrics at 70-85% during peak hours.
**CRITICAL**: CPU >90% sustained, memory >90%, swap heavily used, disk >90% full.

### Container Resource Allocation
- [ ] Container memory limits reflect actual usage + 30% headroom
- [ ] No container is OOM-killed (check `docker inspect` for OomKilledCount)
- [ ] Go services have `GOMAXPROCS` set appropriately for allocated CPUs

**How to check:**
```bash
# Check for OOM kills
docker inspect --format='{{.Name}} OOMKilled={{.State.OOMKilled}}' $(docker ps -q)

# Check container restart counts
docker inspect --format='{{.Name}} Restarts={{.RestartCount}}' $(docker ps -q)

# Check GOMAXPROCS in Go containers
docker exec <go_container> env | grep GOMAXPROCS
```

**GOOD**: No OOM kills, restarts near 0, GOMAXPROCS matches CPU allocation.
**CRITICAL**: Frequent OOM kills, high restart counts, Go services spawning too many OS threads.

---

## 6. Backup Review

### What Is Backed Up
- [ ] All databases (PostgreSQL, MongoDB, Redis if persistent)
- [ ] Upload/file storage (MinIO buckets)
- [ ] Configuration files (Nginx, Docker Compose, .env)
- [ ] SSL certificates (if not auto-renewed)
- [ ] Application-specific state

### Backup Verification
- [ ] Backup file sizes are consistent (not suspiciously small)
- [ ] Backup completion is logged and monitored
- [ ] Restoration has been tested in the last 30 days
- [ ] Time to restore is documented and acceptable

**How to check:**
```bash
# Check backup sizes over time
ls -lah /path/to/backups/ | tail -30

# Verify backup integrity
pg_restore --list /path/to/backup.dump > /dev/null 2>&1 && echo "Valid" || echo "Corrupt"

# Check backup logs
grep -i "backup" /var/log/syslog | tail -20
```

**GOOD**: All critical data backed up, sizes consistent, restoration tested recently.
**CRITICAL**: Missing backups for any database, untested restoration, no off-site copies.

---

## 7. Monitoring Review

### What Is Monitored
- [ ] Host metrics (CPU, memory, disk, network)
- [ ] Container metrics (per-container CPU, memory, restarts)
- [ ] Application metrics (request rate, error rate, latency)
- [ ] Database metrics (connections, query performance, replication lag)
- [ ] SSL certificate expiry
- [ ] Disk space trending

### Alerting Rules
- [ ] Alerts configured for critical conditions
- [ ] Alert notification channel works (tested recently)
- [ ] No alert fatigue (alerts are actionable, not noisy)
- [ ] Escalation path defined

**How to check:**
```bash
# Check if monitoring stack is running
docker ps | grep -iE "(prometheus|grafana|loki|node.exporter|cadvisor|uptime.kuma)"

# Check if any monitoring cron jobs exist
crontab -l | grep -iE "(monitor|alert|check|health)"

# Check if container metrics are being collected
curl -s http://localhost:9090/api/v1/targets 2>/dev/null | jq '.data.activeTargets | length'
```

**GOOD**: Comprehensive monitoring with alerting on all golden signals. Dashboard coverage for all services.
**WARNING**: Basic monitoring exists but gaps in coverage or alerting.
**CRITICAL**: No monitoring at all. Issues are only discovered when users report them.

---

## Review Report Template

After completing the audit, produce a report structured as:

```
## Infrastructure Review Report
Date: YYYY-MM-DD
Server: <hostname/IP>
Project: <project name>

### Summary
- Total checks: N
- GOOD: N | WARNING: N | CRITICAL: N

### Critical Issues (Fix Immediately)
1. [Category] Description - Impact - Remediation

### Warnings (Fix Soon)
1. [Category] Description - Impact - Remediation

### Strengths
1. [Category] What is done well

### Recommendations (Priority Order)
1. Description - Effort estimate - Impact
```
