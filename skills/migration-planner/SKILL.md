---
name: migration-planner
description: "Use when planning database migrations, server migrations, moving between cloud providers, upgrading Go versions, migrating from one database to another, or scaling from single server to multi-server."
---

# Migration Planning Framework

Use this framework to plan and execute migrations safely. Every migration follows the same core principles: plan thoroughly, backup everything, test the rollback, execute with monitoring, verify after completion.

---

## Migration Types Overview

| Migration Type | Risk Level | Typical Downtime | Key Challenge |
|---------------|-----------|-----------------|---------------|
| Database schema migration | Low-Medium | Zero (if done right) | Backwards compatibility |
| Database engine migration (e.g., MySQL to PostgreSQL) | High | Hours | Data type mapping, query rewriting |
| Server migration (same provider) | Medium | Minutes | DNS propagation, data sync |
| Provider migration (e.g., Contabo to Hetzner) | High | Minutes-Hours | IP changes, config differences |
| Go version upgrade | Low | Minutes (redeploy) | Breaking API changes, dependency compat |
| Single server to multi-server | High | Minutes | State management, session handling |
| Docker Compose stack migration | Medium | Minutes | Volume data transfer, network config |

---

## Universal Pre-Migration Checklist

Complete ALL of these before starting ANY migration:

### 1. Backup Everything
- [ ] Full database dump (tested restoration)
- [ ] Docker volumes exported
- [ ] Configuration files copied (Nginx, Docker Compose, .env, crontabs)
- [ ] SSL certificates backed up
- [ ] Application code at known-good commit tagged in git
- [ ] Backup stored off-server (different machine or cloud storage)

```bash
# PostgreSQL full backup
pg_dump -Fc -h localhost -U <user> <db> > backup_$(date +%Y%m%d_%H%M%S).dump

# MongoDB full backup
mongodump --uri="mongodb://user:pass@localhost:27017/db" --archive=backup_$(date +%Y%m%d_%H%M%S).archive --gzip

# Redis backup
redis-cli BGSAVE
cp /var/lib/redis/dump.rdb backup_redis_$(date +%Y%m%d_%H%M%S).rdb

# Docker volumes
docker run --rm -v <volume_name>:/data -v $(pwd):/backup alpine tar czf /backup/volume_$(date +%Y%m%d).tar.gz /data

# Full config backup
tar czf config_backup_$(date +%Y%m%d).tar.gz docker-compose.yml .env nginx/ certs/
```

### 2. Define Rollback Plan
- [ ] Document exact rollback steps (not "just restore the backup")
- [ ] Estimate rollback time
- [ ] Define rollback trigger criteria (what failures trigger a rollback?)
- [ ] Test the rollback procedure before the migration
- [ ] Identify point of no return (after which rollback is not possible)

### 3. Communication Plan
- [ ] Stakeholders notified of maintenance window
- [ ] Status page or notification system ready
- [ ] Team members assigned roles (executor, monitor, communicator)
- [ ] Emergency contacts available

### 4. Maintenance Window
- [ ] Scheduled during lowest traffic period
- [ ] Window is 2x the estimated migration time (buffer)
- [ ] Calendar invites sent to involved team members

---

## Database Schema Migration (Zero-Downtime)

### The Expand-Contract Pattern

This is the gold standard for zero-downtime schema changes. Every change happens in two phases:

**Phase 1 - Expand**: Add new structures alongside old ones. Both old and new code work.
**Phase 2 - Contract**: Remove old structures after all code uses the new ones.

### Safe Operations (No Downtime)
These can be applied while the application is running:
- `ADD COLUMN` with a default value (PostgreSQL 11+ is instant)
- `ADD INDEX CONCURRENTLY` (PostgreSQL)
- `CREATE TABLE`
- `ADD COLUMN` that is nullable without default

### Dangerous Operations (Require Expand-Contract)
These CANNOT be applied directly in production:
- `DROP COLUMN` -- first stop reading it, then drop
- `RENAME COLUMN` -- use expand-contract: add new, copy, update code, drop old
- `ALTER COLUMN TYPE` -- depends on the type change; may lock table
- `ADD NOT NULL constraint` -- add as nullable first, backfill, then add constraint
- `DROP TABLE` -- ensure nothing references it

### Expand-Contract Example: Renaming a Column

```
Step 1 (Migration): ADD COLUMN new_name
Step 2 (Code change): Write to BOTH old_name and new_name
Step 3 (Migration): Backfill: UPDATE table SET new_name = old_name WHERE new_name IS NULL
Step 4 (Code change): Read from new_name, stop writing to old_name
Step 5 (Migration): DROP COLUMN old_name
```

Each step is a separate deployment. Never combine steps.

### Dual-Write Pattern (For Database Engine Migration)

When migrating from one database to another (e.g., MySQL to MongoDB):

```
Phase 1: Set up new database alongside old
Phase 2: Implement dual-write (write to both databases)
Phase 3: Backfill historical data to new database
Phase 4: Shadow reads (read from both, compare results, serve from old)
Phase 5: Switch reads to new database (serve from new, still dual-write)
Phase 6: Stop writing to old database
Phase 7: Decommission old database (after observation period)
```

### Shadow Reads Pattern

Read from both old and new database simultaneously. Compare results. Log discrepancies. Only serve from the trusted source. This validates data consistency before switching.

```go
// Pseudocode for shadow reads
func GetUser(id string) (*User, error) {
    primary, err := oldDB.GetUser(id)     // Serve this result
    shadow, _ := newDB.GetUser(id)        // Compare only

    if !reflect.DeepEqual(primary, shadow) {
        log.Warn("shadow read mismatch", "id", id, "primary", primary, "shadow", shadow)
    }

    return primary, err
}
```

---

## Server Migration Steps

### Same Provider (e.g., Contabo VPS upgrade)

```
1. Provision new server
   - Same OS version
   - Install Docker, Docker Compose, Nginx
   - Configure firewall (ufw) identically
   - Set up SSH keys (disable password auth)

2. Sync application stack
   - Clone repositories
   - Copy Docker Compose files and .env files
   - Copy Nginx configurations
   - Copy SSL certificates

3. Sync data
   - Database dump from old -> restore on new
   - rsync Docker volumes (if direct copy needed)
   - rsync upload directories / MinIO data

4. Test on new server
   - Start all services
   - Verify health endpoints
   - Test critical user flows against new server IP directly
   - Compare response payloads between old and new

5. DNS switch
   - If using Cloudflare: Update A record to new IP (proxied)
   - Reduce TTL to 60s before migration, restore after
   - Monitor for any requests still hitting old server

6. Post-migration monitoring (48 hours)
   - Watch error rates
   - Monitor performance metrics
   - Keep old server running as fallback

7. Decommission old server (after 7 days)
   - Final backup from old server
   - Cancel/destroy old instance
```

### Different Provider

Same as above, plus:
- Different IP ranges (update any IP-based firewall rules)
- Different disk layouts (adjust volume paths)
- Different network characteristics (test latency)
- Update monitoring/alerting endpoints
- Update any hardcoded IPs in configurations
- Update DNS records for all domains hosted on the server
- Update any external services that whitelist server IP

---

## Go Version Upgrade

### Pre-Upgrade Checklist
- [ ] Read the Go release notes for ALL versions between current and target
- [ ] Check `go.mod` for minimum Go version compatibility
- [ ] Run `go vet ./...` on current version (baseline)
- [ ] Check all dependencies support target Go version
- [ ] Review deprecated API usage with `staticcheck`

### Upgrade Steps

```bash
# 1. Update Go installation
sudo rm -rf /usr/local/go
wget https://go.dev/dl/go<version>.linux-amd64.tar.gz
sudo tar -C /usr/local -xzf go<version>.linux-amd64.tar.gz

# 2. Update go.mod
go mod edit -go=<version>

# 3. Update and tidy dependencies
go get -u ./...
go mod tidy

# 4. Run full test suite
go test ./...

# 5. Run linters
golangci-lint run ./...

# 6. Build and verify
go build ./...

# 7. Update Dockerfile base image
# FROM golang:<version>-alpine AS builder
```

### Common Breaking Changes Between Go Versions
- `go 1.21+`: `log/slog` added, `slices`/`maps` packages
- `go 1.22+`: Range over integers, enhanced routing in `net/http`
- `go 1.23+`: Iterator functions, `unique` package
- Always check: loop variable semantics, standard library changes

---

## golang-migrate Best Practices

### Directory Structure
```
migrations/
  000001_create_users_table.up.sql
  000001_create_users_table.down.sql
  000002_add_email_index.up.sql
  000002_add_email_index.down.sql
```

### Naming Convention
- Sequential numbering with leading zeros (6 digits)
- Descriptive name using snake_case
- Always create both `up` and `down` files

### Rules
1. **Never modify a deployed migration.** Create a new one instead.
2. **Each migration does one thing.** Don't mix schema changes with data migrations.
3. **Test down migrations.** Run `migrate down 1` then `migrate up 1` to verify reversibility.
4. **Use transactions** where the database supports it (PostgreSQL: yes, MySQL: limited).
5. **Data migrations in Go code**, not SQL. Complex data transformations deserve proper error handling.

### Migration Testing Pattern
```bash
# In CI/CD pipeline
migrate -path ./migrations -database "$DATABASE_URL" up       # Apply all
migrate -path ./migrations -database "$DATABASE_URL" down 1   # Rollback last
migrate -path ./migrations -database "$DATABASE_URL" up        # Re-apply
go test ./...                                                   # Run tests
```

### Atlas Schema-as-Code (Alternative)
```bash
# Generate migration from schema diff
atlas migrate diff --dir "file://migrations" --to "file://schema.hcl" --dev-url "docker://postgres/16"

# Apply migrations
atlas migrate apply --dir "file://migrations" --url "$DATABASE_URL"

# Lint migrations for safety
atlas migrate lint --dir "file://migrations" --dev-url "docker://postgres/16"
```

---

## Docker Compose Stack Migration Between Servers

### Export Phase (On Old Server)
```bash
# 1. List all volumes to migrate
docker volume ls --format '{{.Name}}'

# 2. Stop services gracefully
docker compose down

# 3. Export each volume
for vol in $(docker volume ls -q); do
  docker run --rm -v ${vol}:/data -v /tmp/exports:/backup alpine \
    tar czf /backup/${vol}.tar.gz -C /data .
done

# 4. Copy everything to new server
rsync -avz --progress /tmp/exports/ user@new-server:/tmp/imports/
rsync -avz --progress ./docker-compose.yml ./env user@new-server:/opt/app/
rsync -avz --progress ./nginx/ user@new-server:/etc/nginx/
```

### Import Phase (On New Server)
```bash
# 1. Create volumes
for archive in /tmp/imports/*.tar.gz; do
  vol=$(basename "$archive" .tar.gz)
  docker volume create "$vol"
  docker run --rm -v ${vol}:/data -v /tmp/imports:/backup alpine \
    tar xzf /backup/${vol}.tar.gz -C /data
done

# 2. Start services
cd /opt/app && docker compose up -d

# 3. Verify health
docker compose ps
docker compose logs --tail=50
```

---

## Single Server to Multi-Server Scaling

### When to Scale Out
- CPU consistently >70% during peak
- Memory consistently >80%
- Need geographic distribution
- Need zero-downtime deployments
- Compliance requires separation (DB on different server)

### Architecture Patterns

**Pattern 1: Separate DB Server**
```
Server A (App):  Nginx + Go API + Redis (cache) + RabbitMQ
Server B (Data): PostgreSQL/MongoDB + Redis (persistent) + MinIO
```

**Pattern 2: Load-Balanced API Servers**
```
Server A (LB):    Nginx (load balancer) + Certbot
Server B (App 1): Go API + Redis (local cache)
Server C (App 2): Go API + Redis (local cache)
Server D (Data):  PostgreSQL + MongoDB + Redis (shared) + RabbitMQ + MinIO
```

**Pattern 3: Full Separation**
```
Server A (Edge):   Nginx + Certbot (or Cloudflare)
Server B (App):    Go API containers
Server C (Queue):  RabbitMQ + Worker containers
Server D (DB):     PostgreSQL + MongoDB
Server E (Cache):  Redis + MinIO
```

### Key Considerations When Splitting
- **Sessions**: Must be stored in Redis (not in-memory) for shared access
- **File uploads**: Must use MinIO/S3 (not local filesystem)
- **Configuration**: All servers need access to shared config (env vars)
- **Networking**: Private network between servers (VPN or provider's private network)
- **Latency**: Database queries now have network latency (use connection pooling)
- **Monitoring**: Centralized logging becomes mandatory
- **Deployments**: Need orchestration (even simple scripts) to deploy to multiple servers

---

## Post-Migration Verification

### Immediate Checks (First 15 Minutes)
- [ ] All containers are running and healthy
- [ ] Health endpoints return 200
- [ ] DNS resolves to correct IP
- [ ] SSL certificates are valid and serving correctly
- [ ] Can log in and perform basic operations
- [ ] No errors in application logs

### Short-Term Monitoring (First 24 Hours)
- [ ] Error rate is same or lower than before migration
- [ ] Response latency is same or lower
- [ ] No data inconsistencies reported
- [ ] All cron jobs / scheduled tasks ran successfully
- [ ] Background workers processing normally
- [ ] Email/notification delivery working

### Validation Queries
```bash
# Compare record counts (run on both old and new)
# PostgreSQL
psql -c "SELECT table_name, n_live_tup FROM pg_stat_user_tables ORDER BY table_name;"

# MongoDB
mongosh --eval "db.getCollectionNames().forEach(function(c) { print(c + ': ' + db[c].countDocuments({})); })"

# Compare a sample of records
# Pick 10 random IDs and compare full records between old and new
```

### Long-Term Monitoring (First Week)
- [ ] Performance trends stable
- [ ] No gradual memory leaks
- [ ] Disk usage growing at expected rate
- [ ] No customer-reported issues related to migration
- [ ] Old server decommission date confirmed
