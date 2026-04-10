---
name: cost-optimizer
description: "Use when analyzing infrastructure costs, right-sizing VPS resources, optimizing Docker resource allocation, or planning cost-effective scaling strategies."
---

# Infrastructure Cost Optimization Guide

Use this guide to analyze, benchmark, and reduce infrastructure costs for Go-based backend systems running on VPS with Docker Compose.

---

## 1. VPS Right-Sizing

### Step 1: Measure Current Utilization

Collect at least 7 days of data (including peak periods) before making decisions.

```bash
# Snapshot of current resource usage
echo "=== CPU ==="
top -bn1 | head -5
echo -e "\n=== Memory ==="
free -h
echo -e "\n=== Disk ==="
df -h
echo -e "\n=== Load Average (1m, 5m, 15m) ==="
cat /proc/loadavg
echo -e "\n=== Container Resources ==="
docker stats --no-stream --format "table {{.Name}}\t{{.CPUPerc}}\t{{.MemUsage}}\t{{.MemPerc}}\t{{.NetIO}}\t{{.BlockIO}}"
```

### Step 2: Analyze the Bottleneck

| Metric | Under-provisioned | Right-sized | Over-provisioned |
|--------|-------------------|-------------|------------------|
| CPU (peak) | >80% sustained | 40-70% | <20% sustained |
| Memory (peak) | >85%, swap used | 50-75% | <30% |
| Disk usage | >85% | 40-70% | <20% |
| Disk I/O | iowait >20% | iowait <5% | iowait ~0% |
| Network | Packet drops | No drops | N/A |

### Step 3: Decision Matrix

| Situation | Action | Rationale |
|-----------|--------|-----------|
| CPU high, Memory OK | Upgrade CPU tier only (if provider allows) or optimize code | CPU-bound workload |
| CPU OK, Memory high | Add RAM or optimize memory usage (reduce cache sizes, fix leaks) | Memory-bound workload |
| Both high | Upgrade VPS tier or split services across servers | Outgrowing single server |
| Both low (<30%) | Downgrade VPS tier | Over-provisioned, wasting money |
| Disk high | Add storage, clean up, or move data to object storage (MinIO/S3) | Storage-bound |
| Disk I/O high | Upgrade to NVMe, add Redis caching, optimize queries | I/O-bound |

### When to Upgrade vs Add Servers

**Upgrade the VPS when:**
- Current utilization is consistently >70% on one resource
- You have headroom in other resources
- The cost of upgrading is less than adding + managing another server
- You don't need geographic distribution or HA

**Add a second server when:**
- You need to separate concerns (DB server vs app server)
- You need zero-downtime deployments
- Single server maxes out at the provider's largest tier
- You need geographic distribution
- Cost of a second small server < cost of one large server

---

## 2. Docker Resource Optimization

### Memory Limits Tuning

```bash
# Step 1: Measure actual memory usage over 24 hours
docker stats --no-stream --format "{{.Name}}: {{.MemUsage}}"

# Step 2: Set limits at actual_peak * 1.3 (30% headroom)
# In docker-compose.yml:
# mem_limit: <calculated_value>
```

**Go-specific memory tips:**
- Set `GOMEMLIMIT` environment variable (Go 1.19+) to ~90% of container memory limit
- This lets the GC be more aggressive before hitting the container limit
- Example: container `mem_limit: 512m` -> `GOMEMLIMIT=460MiB`

```yaml
# docker-compose.yml example
services:
  api:
    image: myapp:latest
    mem_limit: 512m
    cpus: 1.0
    environment:
      - GOMEMLIMIT=460MiB
      - GOMAXPROCS=1
```

### CPU Shares Tuning

- Set `GOMAXPROCS` to match `cpus` allocation (use uber-go/automaxprocs for auto-detection)
- Prioritize CPU for user-facing services over background workers

```yaml
services:
  api:
    cpus: 2.0          # User-facing: higher priority
  worker:
    cpus: 0.5          # Background: lower priority
  redis:
    cpus: 0.5          # Cache: usually low CPU
  postgres:
    cpus: 1.0          # Database: moderate CPU
```

### Image Size Reduction

| Technique | Typical Savings | How |
|-----------|----------------|-----|
| Multi-stage builds | 50-90% | Build in golang image, copy binary to alpine/scratch |
| Alpine base | 80-90% vs debian | `FROM alpine:3.19` instead of `FROM ubuntu:22.04` |
| Scratch base | 95%+ | `FROM scratch` for pure Go binaries (no shell, no debug) |
| Distroless | 90%+ | `FROM gcr.io/distroless/static` (minimal attack surface) |
| .dockerignore | Varies | Exclude .git, node_modules, test files from context |
| Layer caching | Build time | Order Dockerfile: deps first, code last |

```dockerfile
# Optimized multi-stage Dockerfile for Go
FROM golang:1.23-alpine AS builder
WORKDIR /app
COPY go.mod go.sum ./
RUN go mod download
COPY . .
RUN CGO_ENABLED=0 GOOS=linux go build -ldflags="-s -w" -o /app/server ./cmd/api

FROM alpine:3.19
RUN apk --no-cache add ca-certificates tzdata
RUN adduser -D -u 1000 appuser
COPY --from=builder /app/server /usr/local/bin/server
USER appuser
EXPOSE 8080
ENTRYPOINT ["server"]
```

```bash
# Check image sizes
docker images --format "table {{.Repository}}\t{{.Tag}}\t{{.Size}}" | sort -k3 -h

# Clean up unused images
docker image prune -a --filter "until=168h"   # Remove images older than 7 days
```

---

## 3. Database Optimization

### Connection Pooling Impact

Each database connection consumes memory. Excessive connections waste RAM on both the application and the database.

| Database | Memory per Connection | Recommended Pool Size |
|----------|----------------------|----------------------|
| PostgreSQL | ~5-10 MB | `(2 * CPU_cores) + disk_spindles` (typical: 20-50) |
| MongoDB | ~1 MB | 100 (default, usually fine) |
| Redis | ~1 KB | Minimal overhead, but still limit to prevent fd exhaustion |

```bash
# PostgreSQL: Check current connections vs max
docker exec <pg> psql -U <user> -c "
SELECT max_conn, used, max_conn - used AS available
FROM (SELECT count(*) AS used FROM pg_stat_activity) t1,
     (SELECT setting::int AS max_conn FROM pg_settings WHERE name='max_connections') t2;"

# Recommendation: If used < 30% of max_connections consistently, reduce max_connections
# If using pgbouncer, set PostgreSQL max_connections = pgbouncer_max + 10 (admin buffer)
```

### Index Efficiency

```bash
# PostgreSQL: Find indexes that cost writes but are never used
docker exec <pg> psql -U <user> -d <db> -c "
SELECT relname AS table, indexrelname AS index,
       pg_size_pretty(pg_relation_size(indexrelid)) AS size,
       idx_scan AS times_used
FROM pg_stat_user_indexes
WHERE idx_scan < 10
ORDER BY pg_relation_size(indexrelid) DESC
LIMIT 20;"

# Each unused index:
# - Slows down every INSERT, UPDATE, DELETE on that table
# - Consumes disk space and memory (index pages in shared_buffers)
# - Action: DROP unused indexes to save write performance and storage
```

### Query Optimization ROI

Focus optimization effort where it matters most:

```bash
# PostgreSQL: Top 10 slowest queries
docker exec <pg> psql -U <user> -d <db> -c "
SELECT round(total_exec_time::numeric, 2) AS total_ms,
       calls,
       round(mean_exec_time::numeric, 2) AS avg_ms,
       query
FROM pg_stat_statements
ORDER BY total_exec_time DESC
LIMIT 10;"

# MongoDB: Slow queries
docker exec <mongo> mongosh --eval "
db.setProfilingLevel(1, { slowms: 100 });
db.system.profile.find().sort({ ts: -1 }).limit(10).pretty();"
```

**ROI Prioritization:**
1. Queries with high total_exec_time (called frequently AND slow)
2. Queries causing sequential scans on large tables (add indexes)
3. N+1 queries (batch into single queries)
4. Queries returning too much data (add pagination, projections)

---

## 4. Storage Optimization

### Log Rotation

Unmanaged logs are the #1 cause of unexpected disk full situations.

```bash
# Check Docker log sizes
du -sh /var/lib/docker/containers/*/  2>/dev/null | sort -h | tail -10

# Check application log sizes
du -sh /var/log/* | sort -h | tail -10
```

**Configure Docker log rotation in `/etc/docker/daemon.json`:**
```json
{
  "log-driver": "json-file",
  "log-opts": {
    "max-size": "10m",
    "max-file": "3"
  }
}
```

Or per-service in docker-compose.yml:
```yaml
services:
  api:
    logging:
      driver: json-file
      options:
        max-size: "10m"
        max-file: "3"
```

### Docker Cleanup

```bash
# Show disk usage by Docker component
docker system df

# Safe cleanup (removes stopped containers, unused networks, dangling images)
docker system prune -f

# Aggressive cleanup (also removes unused images and build cache)
docker system prune -a -f --volumes

# Schedule weekly cleanup via cron
# 0 3 * * 0 /usr/bin/docker system prune -f >> /var/log/docker-cleanup.log 2>&1
```

### Old Backup Pruning

Define a retention policy and enforce it:

```bash
# Example retention: 7 daily, 4 weekly, 3 monthly

# Delete daily backups older than 7 days
find /backups/daily/ -name "*.dump" -mtime +7 -delete

# Delete weekly backups older than 28 days
find /backups/weekly/ -name "*.dump" -mtime +28 -delete

# Delete monthly backups older than 90 days
find /backups/monthly/ -name "*.dump" -mtime +90 -delete
```

### Move Cold Data to Object Storage

If disk is filling up with infrequently accessed files:
- Move old uploads to MinIO/S3 (keep only recent 30 days on fast storage)
- Archive old logs to compressed object storage
- Move old database backups to object storage with lifecycle policies

---

## 5. CDN / Cloudflare Optimization

### Caching Hit Ratio

Target: >80% cache hit ratio for static assets, >50% for cacheable API responses.

```bash
# Check current cache status via Cloudflare API
curl -s "https://api.cloudflare.com/client/v4/zones/<zone_id>/analytics/dashboard?since=-1440" \
  -H "Authorization: Bearer <api_token>" | jq '.result.totals.requests'
```

### Cloudflare Optimization Checklist

| Setting | Recommended Value | Impact |
|---------|-------------------|--------|
| SSL Mode | Full (Strict) | Security - prevents MITM |
| Always Use HTTPS | On | Security - no plaintext traffic |
| Minimum TLS | 1.2 | Security - disable old protocols |
| Auto Minify | CSS + JS + HTML | Bandwidth - 10-20% reduction |
| Brotli | On | Bandwidth - better compression than gzip |
| Browser Cache TTL | 4 hours (static), 1 hour (API) | Reduces origin requests |
| Edge Cache TTL | 2 hours (Page Rules) | Reduces origin requests |
| Polish (Pro+) | Lossy for photos, Lossless for graphics | Bandwidth - image optimization |
| Rocket Loader (Pro+) | Test before enabling | Performance - async JS loading |

### Bandwidth Savings Estimation

| Content Type | Cloudflare Caching | Estimated Savings |
|-------------|-------------------|-------------------|
| Static assets (JS, CSS, fonts) | Cached by default | 90-95% bandwidth |
| Images | Cached + Polish | 80-90% bandwidth |
| API responses (cacheable) | Page Rules needed | 50-80% bandwidth |
| API responses (dynamic) | Cannot cache | 0% (pass through) |
| WebSocket | Cannot cache | 0% (proxied only) |

---

## 6. Cost Metrics to Track

### Per-Request Cost

```
Monthly server cost / Monthly total requests = Cost per request

Example: $15/month VPS, 5M requests/month = $0.000003/request
```

### Per-User Cost

```
Monthly infrastructure cost / Monthly active users = Cost per user

Example: $50/month total infra, 1000 MAU = $0.05/user/month
```

### Resource Utilization Efficiency

```
Useful work % = (Time spent processing requests / Total CPU time) * 100

Target: >40% during peak hours
If <20%: server is significantly over-provisioned
```

### Cost Tracking Dashboard Metrics

| Metric | How to Measure | Target |
|--------|---------------|--------|
| Cost per request | Total cost / total requests | Decreasing over time |
| Cost per user | Total cost / MAU | <$0.10 for most apps |
| CPU utilization | Average CPU% during business hours | 40-70% |
| Memory utilization | Average MEM% | 50-75% |
| Storage growth rate | Monthly disk delta | Predictable, within budget |
| Bandwidth cost | CDN offload percentage | >80% from CDN |

---

## 7. VPS Provider Comparison

Prices are approximate and should be verified at time of decision. All prices in USD/month.

### Comparison Table (4 vCPU, 8GB RAM, 200GB SSD tier)

| Provider | Monthly Price | CPU Type | Network | Storage Type | Locations | Best For |
|----------|-------------|----------|---------|-------------|-----------|----------|
| **Contabo** | $7-12 | Shared (AMD EPYC) | 32 TB | SSD/NVMe | EU, US, Asia, AU | Budget. Best price/specs ratio |
| **Hetzner** | $15-20 | Shared/Dedicated (AMD) | 20 TB | NVMe | EU (DE, FI), US (VA, OR) | Performance/price. Excellent network |
| **DigitalOcean** | $48 | Shared (Intel/AMD) | 4 TB | NVMe | US, EU, Asia | Simplicity. Good UI, managed services |
| **Vultr** | $48 | Shared (AMD/Intel) | 4 TB | NVMe | 32 locations | Global presence. Hourly billing |
| **Linode (Akamai)** | $48 | Shared (AMD) | 4 TB | NVMe | US, EU, Asia | Reliable. Good support |
| **OVH** | $12-18 | Shared (Intel) | Unlimited | NVMe | EU, US, CA, Asia | EU data sovereignty. Unmetered bandwidth |

### Price/Performance Ranking

| Rank | Provider | Value Score | Notes |
|------|----------|------------|-------|
| 1 | Contabo | Best $/specs | CPU can be inconsistent. Support is slow. Good enough for most projects |
| 2 | Hetzner | Best $/perf | Consistent performance. Great API. Limited locations |
| 3 | OVH | Good for EU | Unmetered bandwidth is great. Complex pricing |
| 4 | Vultr | Flexible | Hourly billing useful for testing. Many locations |
| 5 | DigitalOcean | Premium | Easy to use. Managed databases/K8s available. Expensive for raw compute |
| 6 | Linode | Premium | Reliable. Now part of Akamai CDN ecosystem |

### When to Choose Each

- **Bootstrapping / side project**: Contabo (cheapest per spec)
- **Production with EU audience**: Hetzner (best performance/price in Europe)
- **Need managed services (DB, K8s)**: DigitalOcean (simplest managed offerings)
- **Need global edge presence**: Vultr (32 locations) or Linode/Akamai
- **EU data compliance (GDPR)**: OVH or Hetzner (EU-headquartered)
- **Already on Contabo and scaling**: Stay on Contabo, add Hetzner for second server

### Total Cost Estimation Template

```
Base VPS cost:                    $XX/month
Additional storage (if needed):   $XX/month
Backup storage:                   $XX/month
Domain names:                     $XX/year / 12
Cloudflare (Free/Pro):           $0-20/month
SSL certificates:                 $0 (Let's Encrypt or Cloudflare)
Monitoring (if paid):             $XX/month
Email service (transactional):    $XX/month
---
Total monthly infrastructure:     $XX/month
Total annual infrastructure:      $XX/year
```

---

## Optimization Action Plan Template

After analysis, produce a prioritized action plan:

```
## Cost Optimization Report
Date: YYYY-MM-DD
Current monthly cost: $XX

### Quick Wins (< 1 hour, immediate savings)
1. [Action] - Estimated savings: $X/month or Y% improvement
   - How: specific steps

### Medium Effort (1-4 hours)
1. [Action] - Estimated savings: $X/month or Y% improvement
   - How: specific steps

### Significant Changes (> 4 hours, plan required)
1. [Action] - Estimated savings: $X/month or Y% improvement
   - How: specific steps
   - Risk: what could go wrong

### Projected Monthly Cost After Optimization: $XX
### Projected Annual Savings: $XX
```
