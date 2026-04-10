---
name: system-design
description: "Use when designing a new system or service, planning how components interact, choosing technology stack, or creating architectural blueprints for Go-based backend systems."
---

# System Design Guide for Go-Based Backend Systems

Follow this structured framework when designing a new system or service. Work through each phase sequentially, asking clarifying questions when requirements are ambiguous.

---

## Phase 1: Requirements Gathering

### Functional Requirements
- What does the system need to do? List all core features.
- Who are the users? (end users, admins, other services, third-party integrations)
- What are the primary use cases and user flows?
- What data does the system consume, transform, and produce?
- What external systems does it integrate with? (payment gateways, email, SMS, third-party APIs)

### Non-Functional Requirements
- **Availability target**: 99.9%? 99.99%? Define acceptable downtime.
- **Latency**: What is the acceptable p95/p99 response time? (e.g., <200ms for API, <50ms for cache hits)
- **Consistency**: Strong consistency (financial data) vs eventual consistency (analytics, feeds)?
- **Security**: Authentication method (JWT, OAuth2, API keys), authorization model (RBAC, ABAC, row-level), data encryption requirements.
- **Compliance**: LGPD, GDPR, PCI-DSS, or industry-specific regulations?

### Constraints
- Budget (VPS cost, managed services budget)
- Team size and expertise
- Timeline and delivery milestones
- Existing infrastructure that must be reused
- Single server vs multi-server deployment

---

## Phase 2: Capacity Estimation

Estimate these numbers before making architectural decisions:

### Users and Traffic
- Total registered users (current and projected 12 months)
- Daily active users (DAU) and peak concurrent users
- Read-to-write ratio (e.g., 10:1 for a typical content platform)
- Requests per second (RPS) at peak: `DAU * avg_requests_per_session / seconds_in_peak_hours`

### Data Volume
- Average entity size (bytes per record)
- Number of new records per day
- Total storage needed at 1 year: `daily_new_records * avg_size * 365`
- Growth rate and retention policy

### Bandwidth
- Inbound: API request payloads, file uploads
- Outbound: API responses, file downloads, webhook deliveries
- CDN-offloadable traffic percentage

### Resource Sizing (Single VPS Starting Point)
| Metric | Small (starter) | Medium | Large |
|--------|-----------------|--------|-------|
| vCPU | 2-4 cores | 6-8 cores | 12-16 cores |
| RAM | 4-8 GB | 16-32 GB | 64+ GB |
| Storage | 50-100 GB SSD | 200-400 GB NVMe | 800+ GB NVMe |
| RPS capacity | ~500-1000 | ~2000-5000 | ~10000+ |

---

## Phase 3: API Design

### Endpoint Design Principles
- Use RESTful conventions: nouns for resources, HTTP verbs for actions.
- Version APIs: `/api/v1/resources`
- Use consistent naming: `snake_case` for JSON fields, plural resource names.
- Paginate list endpoints: `?page=1&per_page=20` or cursor-based `?cursor=abc&limit=20`
- Return consistent response envelopes:

```json
{
  "data": {},
  "meta": { "page": 1, "per_page": 20, "total": 100 },
  "error": null
}
```

### Authentication and Authorization
- JWT with short-lived access tokens (15min) + refresh tokens (7-30 days)
- Middleware chain: `RateLimit -> CORS -> Auth -> RBAC -> Handler`
- API key authentication for service-to-service or third-party integrations

### Request/Response Schema Design
- Define DTOs (Data Transfer Objects) separate from domain models
- Use request validation (go-playground/validator)
- Document with OpenAPI/Swagger (swaggo/swag for Go)

---

## Phase 4: Data Model Design

### Entity Identification
- List all core entities and their relationships (1:1, 1:N, M:N)
- Identify aggregate roots (DDD concept) for transactional boundaries
- Define which fields are indexed, unique, or have constraints

### Database Selection Guide

| Criteria | PostgreSQL | MongoDB | Redis |
|----------|-----------|---------|-------|
| Structured data with relations | Best choice | Avoid | N/A |
| Schema flexibility needed | Possible (JSONB) | Best choice | N/A |
| ACID transactions required | Best choice | Supported (4.0+) | Limited |
| Multi-tenant with isolation | RLS support | Per-DB/collection | N/A |
| High-speed key-value lookups | N/A | N/A | Best choice |
| Full-text search | Built-in (tsvector) | Built-in (Atlas Search) | N/A |
| Time-series data | TimescaleDB extension | Time-series collections | Sorted sets |
| Caching layer | N/A | N/A | Best choice |
| Message queue (lightweight) | LISTEN/NOTIFY | Change streams | Pub/Sub + Streams |

### Migration Strategy
- Use golang-migrate or atlas for schema versioning
- Every migration must have an `up` and `down`
- Never modify a deployed migration; create a new one

---

## Phase 5: High-Level Architecture

### Component Design
Define these layers for each service:

```
cmd/
  api/          -- Application entry point
  worker/       -- Background job workers
internal/
  handler/      -- HTTP handlers (Gin/Fiber/Echo)
  middleware/   -- Auth, logging, rate limiting, recovery
  service/      -- Business logic layer
  repository/   -- Data access layer (interfaces)
  model/        -- Domain models
  dto/          -- Request/response DTOs
  config/       -- Configuration loading
  errors/       -- Custom error types
pkg/
  logger/       -- Structured logging (slog/zerolog)
  validator/    -- Custom validation rules
  httputil/     -- HTTP client helpers
```

### Communication Patterns

| Pattern | Use Case | Implementation |
|---------|----------|----------------|
| Synchronous REST | Client-facing APIs, CRUD operations | Go HTTP handlers |
| Async messaging | Event-driven processing, decoupled services | RabbitMQ (AMQP) |
| Pub/Sub | Real-time notifications, cache invalidation | Redis Pub/Sub |
| WebSocket | Live updates, chat, real-time dashboards | gorilla/websocket or nhooyr/websocket |
| gRPC | Internal service-to-service (low latency) | google.golang.org/grpc |

### Data Flow Diagram
For each major flow, document:
1. Entry point (API endpoint or message consumer)
2. Validation and authentication steps
3. Business logic processing
4. Data persistence operations
5. Side effects (notifications, events published, cache updates)
6. Response construction

---

## Phase 6: Deep Dive on Critical Components

### Caching Strategy
- **L1 (in-process)**: Go sync.Map or groupcache for hot data (e.g., config, permissions)
- **L2 (Redis)**: Session data, computed results, rate limit counters, frequently accessed queries
- Cache invalidation: TTL-based (simple) or event-driven (RabbitMQ message triggers cache delete)
- Cache-aside pattern: check cache -> miss -> query DB -> write cache -> return
- Cache key naming convention: `{service}:{entity}:{id}:{field}` (e.g., `auth:user:123:permissions`)

### Messaging (RabbitMQ)
- Use topic exchanges for flexible routing
- Define dead-letter exchanges for failed messages
- Implement retry with exponential backoff (3 retries: 1s, 5s, 30s)
- Idempotent consumers: use message ID to prevent duplicate processing
- Prefetch count: start at 10, tune based on consumer processing time

### File Storage (MinIO)
- Use presigned URLs for direct client uploads (bypass API server)
- Organize buckets by domain: `{project}-{env}-{type}` (e.g., `myapp-prod-uploads`)
- Set lifecycle policies for temporary files
- Generate thumbnails asynchronously via worker

### Search
- For simple search: PostgreSQL `tsvector` / MongoDB text indexes
- For advanced search: consider Meilisearch or Typesense (lighter than Elasticsearch)

---

## Phase 7: Scalability Considerations

### Horizontal Scaling Strategies
- **Stateless API servers**: Scale by adding more containers behind Nginx load balancer
- **Database read replicas**: Route read queries to replicas, writes to primary
- **Worker scaling**: Add more RabbitMQ consumers (increase container replicas)
- **Connection pooling**: Use pgbouncer for PostgreSQL, connection pool settings in Go driver for MongoDB

### Sharding Strategies (When Single DB Is Not Enough)
- PostgreSQL: Citus extension or application-level sharding by tenant_id
- MongoDB: Native sharding with shard key selection (tenant_id or compound key)
- Redis: Redis Cluster with hash slots

### Rate Limiting
- Per-user rate limiting with Redis sliding window
- API key tier-based limits
- Implement at Nginx level (basic) and application level (granular)

---

## Phase 8: Monitoring and Alerting Strategy

### The Four Golden Signals
1. **Latency**: p50, p95, p99 response times per endpoint
2. **Traffic**: Requests per second, active connections
3. **Errors**: 5xx rate, 4xx rate, error categorization
4. **Saturation**: CPU%, memory%, disk I/O, connection pool usage

### Logging
- Structured JSON logging (zerolog or slog)
- Log levels: DEBUG (dev only), INFO (request lifecycle), WARN (degraded), ERROR (failures)
- Correlation ID in every log line (propagated via middleware)
- Ship logs to a central location (Loki, or file-based with rotation)

### Health Checks
- `/health/live` -- process is running (for container orchestration)
- `/health/ready` -- dependencies are connected (DB, Redis, RabbitMQ)
- Implement in Docker Compose as HEALTHCHECK

### Alerting Rules
- API error rate > 5% for 5 minutes
- p99 latency > 2s for 10 minutes
- Disk usage > 85%
- Container restart count > 3 in 10 minutes
- Database connection pool exhaustion
- RabbitMQ queue depth > 10,000 messages

---

## Phase 9: Deployment Architecture

### Docker Compose Topology
Design the compose stack with these principles:
- One service per container (no multi-process containers)
- Named volumes for persistent data (databases, MinIO)
- Internal Docker network for service-to-service communication
- Only expose ports that need external access (API, Nginx)
- Use `.env` file for environment-specific configuration
- Health checks on every service
- Resource limits (memory, CPU) on every container
- Restart policy: `unless-stopped` for all services

### Nginx Routing
- Reverse proxy to Go API containers
- SSL termination (Let's Encrypt or Cloudflare origin certs)
- Security headers (HSTS, X-Frame-Options, CSP, X-Content-Type-Options)
- Gzip compression for API responses
- Rate limiting at the edge
- Serve static frontend assets directly
- Upstream health checks with `max_fails` and `fail_timeout`

### Cloudflare Integration
- DNS proxy (orange cloud) for DDoS protection
- Page rules for caching static assets
- SSL mode: Full (Strict) with origin certificates
- Firewall rules for geo-blocking or bot mitigation
- Cache TTL configuration per path pattern

---

## Quick Reference: Stack Selection by System Type

| System Type | Framework | Primary DB | Cache | Messaging | Storage | Notes |
|-------------|-----------|-----------|-------|-----------|---------|-------|
| REST API (CRUD) | Go/Gin | PostgreSQL | Redis | -- | -- | Clean arch, swagger docs |
| Real-time app | Go/Fiber | MongoDB | Redis Pub/Sub | -- | -- | WebSocket connections |
| Event-driven | Go/Gin or Echo | MongoDB | Redis | RabbitMQ | -- | Async processing, workers |
| Multi-tenant SaaS | Go/Gin | PostgreSQL (RLS) | Redis | RabbitMQ | MinIO | Tenant isolation, file storage |
| Analytics/Dashboard | Go/Echo | MongoDB + PostgreSQL | Redis | -- | -- | Mongo for events, PG for aggregates |
| File-heavy platform | Go/Fiber | PostgreSQL | Redis | RabbitMQ | MinIO | Presigned uploads, async processing |
| API Gateway | Go/Echo | -- | Redis | -- | -- | Rate limiting, auth, routing |
| Background jobs | Go (no framework) | PostgreSQL or MongoDB | Redis | RabbitMQ | -- | Worker pool, retry logic |

---

## Design Document Template

When producing the final system design, structure it as:

1. **Overview**: One-paragraph description of the system
2. **Requirements**: Functional and non-functional (from Phase 1)
3. **Capacity Estimates**: Key numbers (from Phase 2)
4. **API Surface**: Endpoint list with methods and descriptions (from Phase 3)
5. **Data Model**: Entity diagram and database choice rationale (from Phase 4)
6. **Architecture Diagram**: Component diagram with data flow (from Phase 5)
7. **Critical Component Details**: Caching, messaging, storage decisions (from Phase 6)
8. **Scaling Plan**: How to grow from day-1 to 10x traffic (from Phase 7)
9. **Monitoring Plan**: What to measure and alert on (from Phase 8)
10. **Deployment Plan**: Docker Compose structure and Nginx config (from Phase 9)
11. **Risk Register**: Known risks and mitigation strategies
12. **Decision Log**: Key architectural decisions with rationale (ADRs)
