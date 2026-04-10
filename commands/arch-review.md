---
description: Review software architecture of the current Go project
argument-hint: [api|data|patterns|all]
allowed-tools: Read, Glob, Grep
model: sonnet
---

# Go Architecture Review Command

You are reviewing the software architecture of the current Go project. Follow the steps below based on the argument provided. If no argument is given, treat it as "all".

## Determine Scope

- If argument is "api" -> perform only the API Layer Review section
- If argument is "data" -> perform only the Data Layer Review section
- If argument is "patterns" -> perform only the Design Patterns Review section
- If argument is "all" or no argument -> perform all sections

## Step 0: Project Identification

Read `go.mod` to identify:
- Module name
- Go version
- Key dependencies (frameworks: gin, fiber, echo, chi; databases: pgx, mongo-driver, go-redis; messaging: amqp091-go; etc.)

Then analyze the top-level directory structure. Identify the layout pattern:
- **Standard Go layout**: `cmd/`, `internal/`, `pkg/`
- **Flat layout**: all packages at root level
- **Domain-driven**: organized by domain/feature
- **Framework-driven**: organized by technical layer (handlers/, models/, etc.)

Report the layout pattern identified and note deviations from Go community conventions.

## Section 1: API Layer Review

### 1.1 Route Organization

Find the file(s) where routes are defined. Look for:
- Router setup (e.g., `gin.Default()`, `fiber.New()`, `echo.New()`, `chi.NewRouter()`)
- Route registration patterns (e.g., `r.GET(...)`, `app.Get(...)`, `e.GET(...)`)

Check for:
- **Route grouping**: Are routes grouped by resource/domain? (e.g., `/api/v1/users`, `/api/v1/orders`). Flag flat route registration as WARNING.
- **API versioning**: Is there a version prefix (`/api/v1/`, `/v1/`)? Flag missing versioning as WARNING.
- **Consistent naming**: Are routes using plural nouns for resources? Are URL paths `kebab-case` or `snake_case` (should be consistent)? Flag inconsistency as INFO.
- **Route count**: Count total routes. If >50 in a single file, flag as WARNING (should be split by domain).
- **Route file separation**: Are routes defined in a single file or split by domain? Note the pattern.

### 1.2 Handler Analysis

Find handler files (typically in `handler/`, `handlers/`, `controller/`, `api/`, or similar directories).

Check for:
- **Handler responsibility**: Do handlers only handle HTTP concerns (parse request, validate, call service, format response)? Flag handlers that contain business logic (database queries, complex calculations, external API calls) as WARNING.
- **Request validation**: Is input validation performed? Look for validator tags (`binding:"required"`, `validate:"required"`) or explicit validation code. Flag missing validation as WARNING.
- **Error handling**: Do handlers return appropriate HTTP status codes? Look for proper error responses with error messages. Flag handlers that always return 200 or use generic 500 as WARNING.
- **Response format**: Is there a consistent response structure? Look for a common response wrapper/envelope. Flag inconsistent response formats as INFO.
- **Handler size**: If any handler function exceeds 50 lines, flag as INFO (may be doing too much).

### 1.3 Middleware Chain

Find middleware definitions and registration.

Check for:
- **Recovery/panic handler**: Is there a recovery middleware? Flag missing recovery as CRITICAL (panics will crash the server).
- **CORS**: Is CORS configured? Note the configuration. Flag `AllowAll` or `*` origins in production-intended code as WARNING.
- **Authentication**: Is there auth middleware? Note the auth method (JWT, API key, session).
- **Logging**: Is request logging middleware present? Note the logger used. Flag missing request logging as WARNING.
- **Rate limiting**: Is there rate limiting middleware? Note as INFO if missing.
- **Request ID / Correlation ID**: Is there middleware that assigns a request ID for tracing? Note as INFO if missing.
- **Timeout**: Is there a request timeout middleware? Note as INFO if missing.
- **Middleware order**: Is the order logical? (Recovery -> Logger -> CORS -> RateLimit -> Auth -> Handler). Flag incorrect ordering as WARNING.

## Section 2: Data Layer Review

### 2.1 Repository Pattern

Search for repository interfaces and implementations. Look in `repository/`, `repo/`, `store/`, `storage/`, `dal/`, or `internal/*/repository/`.

Check for:
- **Interface definition**: Are repository interfaces defined? Flag missing interfaces as WARNING (makes testing and swapping implementations difficult).
- **Interface location**: Are interfaces defined in the package that USES them (service layer), not the package that implements them? This is Go best practice. Note the pattern used.
- **Implementation separation**: Are implementations in their own package (e.g., `postgres/`, `mongo/`)? Or mixed with interface definitions? Note the pattern.
- **Method signatures**: Do repository methods accept `context.Context` as the first parameter? Flag missing context as WARNING.
- **Error handling**: Do repositories return domain errors or database-specific errors? Flag leaking database errors (e.g., returning `pgx.ErrNoRows` directly) as WARNING.
- **Transaction support**: Is there a transaction abstraction? How are multi-repository transactions handled? Note the pattern.

### 2.2 Database Client Management

Find where database connections are initialized.

Check for:
- **Connection pooling**: Are pool settings configured (max open connections, max idle, connection lifetime)? Flag using defaults without explicit configuration as INFO.
- **Connection health**: Is there a ping/health check on startup? Flag missing connection verification as WARNING.
- **Graceful shutdown**: Is the database connection closed on application shutdown? Look for `defer db.Close()` or shutdown hooks. Flag missing cleanup as WARNING.
- **Connection string**: Is the connection string loaded from environment variables? Flag hardcoded connection strings as CRITICAL.

### 2.3 Data Models

Find model/entity definitions. Look in `model/`, `models/`, `entity/`, `domain/`, or `internal/*/model/`.

Check for:
- **Model vs DTO separation**: Are there separate types for database models and API request/response DTOs? Flag using the same struct for both database and API as WARNING (tight coupling, security risk of exposing internal fields).
- **JSON tags**: Are JSON tags present and using `snake_case` or `camelCase` consistently? Flag inconsistency as INFO.
- **Database tags**: Are appropriate database tags present (e.g., `gorm:"..."`, `bson:"..."`, `db:"..."`)? Note the ORM/driver used.
- **Validation tags**: Are validation tags present on models or DTOs? Note the validation library used.
- **Sensitive fields**: Are sensitive fields (password, token, secret) excluded from JSON serialization (`json:"-"`)? Flag exposed sensitive fields as CRITICAL.

## Section 3: Design Patterns Review

### 3.1 Clean Architecture Layers

Verify the separation of concerns across layers:

```
Handler (HTTP) -> Service (Business Logic) -> Repository (Data Access)
```

Check for:
- **Layer existence**: Do all three layers exist as separate packages? Flag missing layers as WARNING.
- **Dependency direction**: Do dependencies flow inward? (Handler depends on Service, Service depends on Repository interface, Repository implements the interface). Flag circular dependencies or handlers importing repository packages directly as WARNING.
- **Service layer**: Does a service/usecase layer exist between handlers and repositories? Flag handlers calling repositories directly as WARNING (missing business logic layer).

### 3.2 Dependency Injection

Check how dependencies are wired together.

Check for:
- **Constructor functions**: Are there `NewXxxService(repo Repository) *Service` constructor functions? Flag direct struct initialization with public fields as INFO.
- **Interface usage**: Are dependencies injected as interfaces, not concrete types? Flag concrete type dependencies as WARNING (makes testing difficult).
- **Wire/dig/fx**: Is a DI framework used? Note which one. (Manual DI is fine and often preferred in Go.)
- **Global state**: Are there package-level variables used for shared state (global DB connection, global logger)? Flag global mutable state as WARNING.

### 3.3 Error Handling Patterns

Analyze error handling across the codebase.

Check for:
- **Custom error types**: Are there domain-specific error types (e.g., `ErrNotFound`, `ErrConflict`, `ErrValidation`)? Flag using only raw `errors.New()` strings as INFO.
- **Error wrapping**: Is `fmt.Errorf("...: %w", err)` used to wrap errors with context? Flag bare error returns without context as WARNING.
- **Sentinel errors**: Are sentinel errors defined and checked with `errors.Is()`? Note the pattern.
- **Error-to-HTTP mapping**: Is there a centralized error-to-HTTP-status mapping? Flag ad-hoc status code selection scattered across handlers as INFO.
- **Panic usage**: Search for `panic()` calls outside of initialization code. Flag panics in request handling code as CRITICAL.

### 3.4 Configuration Management

Find configuration loading code.

Check for:
- **Struct-based config**: Is configuration loaded into a typed struct? Flag scattered `os.Getenv()` calls throughout the codebase as WARNING.
- **Validation**: Is configuration validated on startup (required fields, valid ranges)? Flag missing validation as WARNING (silent misconfiguration).
- **Environment-based**: Is config loaded from environment variables (12-factor app)? Note the config library used (viper, envconfig, cleanenv, etc.).
- **Defaults**: Are sensible defaults defined for optional configuration? Note as INFO.

### 3.5 Testing Patterns

Analyze test coverage and patterns.

Check for:
- **Test files existence**: Do test files exist? Search for `*_test.go` files. Count them relative to source files. Flag <20% test file ratio as WARNING.
- **Test location**: Are tests in the same package (white-box) or `_test` package (black-box)? Note the pattern.
- **Mocks/Fakes**: Are there mock implementations for repository interfaces? Look for `mock_*.go`, `*_mock.go`, or files in a `mocks/` directory. Note the mocking approach (manual, mockgen, testify/mock).
- **Table-driven tests**: Are table-driven tests used? Note as a strength if present.
- **Integration tests**: Are there integration tests (tests that hit a real database or external service)? Look for build tags like `//go:build integration`. Note the pattern.
- **Test helpers**: Is there a `testutil/` or `testhelper/` package? Note as a strength if present.

## Output Format

Produce a structured report with the following format:

```
## Go Architecture Review
Project: <module name from go.mod>
Go Version: <version from go.mod>
Framework: <detected framework>
Layout: <Standard Go / Flat / Domain-driven / Framework-driven>
Scope: <api|data|patterns|all>

### Architecture Score: X/10

Scoring criteria:
- 9-10: Exemplary. Clean separation, comprehensive testing, follows Go idioms.
- 7-8: Good. Minor issues, mostly well-structured.
- 5-6: Acceptable. Some architectural debt, missing patterns.
- 3-4: Needs work. Significant issues, tight coupling, poor separation.
- 1-2: Major refactor needed. No clear architecture.

### Strengths
1. <What the project does well>
2. <Good patterns found>

### Weaknesses
1. [Severity] Description
   Location: <file path or package>
   Impact: <why this matters>
   Recommendation: <specific action to take>

2. [Severity] Description
   Location: <file path or package>
   Impact: <why this matters>
   Recommendation: <specific action to take>

### Recommendations (Priority Order)
1. **High Impact / Low Effort**: <recommendation>
2. **High Impact / Medium Effort**: <recommendation>
3. **Medium Impact**: <recommendation>

### Dependency Graph
<Describe the dependency flow between main packages>
Example: cmd/api -> internal/handler -> internal/service -> internal/repository (interface)
                                                         -> internal/model
         internal/repository/postgres implements internal/repository interface
```

Be specific with file paths and package names. Reference actual code patterns found, not hypotheticals. Focus on actionable recommendations that improve maintainability, testability, and reliability.
