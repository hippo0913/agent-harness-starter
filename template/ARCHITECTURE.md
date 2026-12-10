# ARCHITECTURE.md

Define module boundaries here so coding agents and custom linters share one contract.

## 1. Six-Layer One-Way Dependency Order

Every business domain follows a strict left-to-right import direction:

```text
Types ──▶ Config ──▶ Repo ──▶ Service ──▶ Runtime ──▶ UI
```

| Layer | Responsibility | Allowed Dependencies |
| :--- | :--- | :--- |
| `Types` | Shared domain models, schemas, error types | None (stdlib / pure types only) |
| `Config` | Environment parsing, feature flags, static settings | `Types` |
| `Repo` | Storage, database queries, external API adapters | `Types`, `Config` |
| `Service` | Business rules, transactions, orchestration | `Types`, `Config`, `Repo`, `Providers` |
| `Runtime` | CLI entrypoints, HTTP handlers, background workers | `Types`, `Config`, `Repo`, `Service`, `Providers` |
| `UI` | Views, components, presentation logic | `Types`, `Config`, `Service`, `Runtime` |

## 2. Cross-Cutting Boundary: `Providers`

Cross-cutting concerns—logging, authentication, telemetry, rate limiters, and clock/ID generators—live under `Providers` and are injected into `Service` or `Runtime` through interfaces.

- `Types`, `Config`, and `Repo` must not import `Service`, `Runtime`, `UI`, or concrete `Providers` implementations.
- `Providers` may depend on `Types` and `Config`, never on `Service`, `Runtime`, or `UI`.

## 3. Remediation-Oriented Linter Errors

When adding a custom dependency linter, include the fix path directly in the error output so an agent can correct violations in one turn:

```text
[ARCH-001] Dependency violation: src/repo/user_repo.ts imports src/service/auth.ts
Allowed order: Types -> Config -> Repo -> Service -> Runtime -> UI
Remediation: Move shared types into src/types/, or inject the dependency via Providers into Service.
```
