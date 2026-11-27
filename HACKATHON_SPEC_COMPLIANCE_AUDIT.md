# Flagsmith Toggle Wars 2026 (Track 1) — Specification Compliance Audit

Every requirement, rule, constraint, and acceptance criterion provided in the hackathon brief was audited against the current codebase and verified test outputs.

---

## 1. Project Objective & Core Investigation
| Requirement from Brief | Implementation & Proof | Status |
| :--- | :--- | :---: |
| Build a working Flutter payment sandbox for Flagsmith Toggle Wars 2026 Track 1 | Complete Flutter app with Android & Web support, Bloc architecture, SharedPreferences persistence. | **PASSED** |
| Investigate whether persistent, transaction-aware recovery improves recovery under unreliable network conditions vs conventional manual interface | Core hypothesis implemented and evaluated via Flagsmith experiment `#431`: synthetic `audit_v3` (`N=100` assigned, `52` exposed) showed **82.6%** (19/23) recovery in `resilient` vs **17.2%** (5/29) in `control`; Flagsmith Cloud cumulative (`as_of: 2026-11-25T18:16:16Z`) shows **52.4%** (54/103) vs **19.1%** (21/110). | **PASSED** |
| Simulation only. Never process real money or collect actual bank credentials | Completely simulated sandbox with mock payment generation and virtual wallet balance. No real banking APIs. | **PASSED** |

---

## 2. Technology Stack
| Stack Requirement | Implemented In | Status |
| :--- | :--- | :---: |
| Flutter Android and Web | Verified on both platforms; web-safe base URL detection (`10.0.2.2` vs `127.0.0.1`). | **PASSED** |
| Dart | Dart 3.11.x strict typing. | **PASSED** |
| Clean Architecture | Separated into Domain, Data/Core, and Presentation layers. | **PASSED** |
| Bloc / Cubit | `PaymentBloc` and `RecoveryBloc` handling all reactive state changes. | **PASSED** |
| Dio | `Dio 5.8.0+1` with unified timeout and error interceptors. | **PASSED** |
| get_it | Service locator configured in `lib/core/di/injection.dart`. | **PASSED** |
| go_router | Declarative routing in `lib/core/routing/app_router.dart`. | **PASSED** |
| Local persistence | `LocalStorage` backed by `SharedPreferences`. | **PASSED** |
| FastAPI & Python | FastAPI backend in `backend/app/main.py` using Python 3.14. | **PASSED** |
| SQLite and SQLAlchemy | Database schema in `backend/app/models.py` with `Transaction`, `IdempotencyRecord`, and `EventLog`. | **PASSED** |
| Official Flagsmith Flutter and Python SDKs | `flagsmith: ^6.4.0` in Flutter and `flagsmith==6.3.0` in Python backend. | **PASSED** |
| pytest and flutter_test | 13/13 backend pytest tests pass; 28/28 Flutter unit/widget tests pass (`flutter analyze`: 0 issues). | **PASSED** |
| Windows development environment | All paths, scripts, and commands tested and verified on Windows PowerShell. | **PASSED** |
| Avoid paid APIs and unnecessary infrastructure | 100% free open-source stack + free Flagsmith Cloud tier. | **PASSED** |

---

## 3. Application Modules

### A. Payment Sandbox
- Mock payment initiation, transaction reference generation (`ref_...`), payment amount selection ($10, $25, $50, $100, custom), transaction history, and transaction details screen. (**PASSED**)

### B. Transaction State Machine
- Backend states: `CREATED`, `PROCESSING`, `PENDING`, `SUCCESS`, `FAILED`, `CANCELLED` in `backend/app/models.py` and `lib/features/transaction/domain/models/transaction_state.dart`. (**PASSED**)
- Client-observed condition: `UNKNOWN` tracked separately from backend state in `ClientObservedCondition`. (**PASSED**)
- Golden Rule Enforced: *"Never treat a network timeout as proof that a payment failed."* State transitions strictly validated in `TransactionStateMachine`. (**PASSED**)

### C. Network Fault Injection Engine
- Deterministic scenarios: `normal`, `delayed`, `request_loss`, `response_loss`, `disconnection`, `provider_pending`, `provider_failed`. (**PASSED**)
- Reproducible using scenario IDs and seeds in `backend/app/fault_engine.py`. (**PASSED**)

### D. Conventional vs. Resilient Recovery Experiences
- **Conventional Screen**: Generic connection error, manual retry, no local state. (**PASSED**)
- **Resilient Screen**: Persists unfinished transaction, detects restored connectivity, auto-reconciles via idempotency key, guides user safely. (**PASSED**)
- **Identical Backend Safety**: Both variants enforce identical idempotency and double-charge prevention rules. (**PASSED**)

### E. Flagsmith Experimentation Module
- **Flag**: `payment_resilience_experience` (Feature ID: `302774`). (**PASSED**)
- **Control**: `control` (**PASSED**)
- **Treatment**: `resilient` (Option ID: `36576`). (**PASSED**)
- **Treatment Key**: `resilient` (**PASSED**)
- **Allocation**: 50/50 Rollout (**PASSED**)
- **Hypothesis**: *"Persistent recovery and guided reconciliation improve successful payment recovery within five minutes."* (**PASSED**)
- **Primary Conversion**: `payment_recovery_completed` (Metric ID: `385`). (**PASSED**)
- **Guardrail**: `unsafe_retry_attempted` (Metric ID: `386`). (**PASSED**)
- **Identities**: Persistent anonymous participant identities (`user_XXXX` and `sim_<run_id>_<seed>_XXXX`); `demo_*` identities are excluded from measured experiment exposures. (**PASSED**)
- **Attribution**: Exposure recorded only when recovery screen renders (`enabled`, valid variant key, and `in_experiment` validated); conversion recorded only upon verified `SUCCESS` within 5-minute attribution window with persistent deduplication and original exposed identity preservation. (**PASSED**)

### F. Synthetic Traffic Engine
- Built in `backend/simulate_traffic.py`. (**PASSED**)
- Personas: Cautious (30%), Impatient (30%), Experienced (25%), Disengaged (15%). (**PASSED**)
- Balanced scenario distribution for both variants. (**PASSED**)
- Live Flagsmith variant query per identity. (**PASSED**)
- Actual transactions executed through backend; conversions derived from real state transitions (no fabricated conversions). (**PASSED**)

---

## 4. Backend Endpoints (All 8 Implemented)
| Endpoint | Method | Implemented in `backend/app/main.py` | Status |
| :--- | :---: | :--- | :---: |
| `/health` | `GET` | Service status & UTC timestamp | **PASSED** |
| `/api/v1/payments` | `POST` | Idempotent payment dispatch & fault injection | **PASSED** |
| `/api/v1/payments/{id}` | `GET` | Lookup by ID, reference, or idempotency key | **PASSED** |
| `/api/v1/payments/{id}/reconcile` | `POST` | Reconciles pending/uncertain payments | **PASSED** |
| `/api/v1/payments/{id}/retry` | `POST` | Validates retry safety; blocks double charges | **PASSED** |
| `/api/v1/scenarios` | `GET` | Lists 7 fault scenarios & expected behaviors | **PASSED** |
| `/api/v1/events` | `POST` | Ingestion for client audit event logs | **PASSED** |
| `/api/v1/analytics/summary` | `GET` | Aggregated recovery rates & guardrail metrics | **PASSED** |

---

## 5. Flutter Screens (Implemented)
1. **Payment sandbox dashboard (Pay tab)**: `lib/features/sandbox/presentation/screens/dashboard_screen.dart` (**PASSED**)
2. **Conventional recovery screen**: `lib/features/recovery/presentation/screens/conventional_recovery_screen.dart` (**PASSED**)
3. **Resilient recovery screen**: `lib/features/recovery/presentation/screens/resilient_recovery_screen.dart` (**PASSED**)
4. **Transaction status screen**: `lib/features/transaction/presentation/screens/transaction_status_screen.dart` (**PASSED**)
5. **Transaction history screen (Activity tab)**: `lib/features/transaction/presentation/screens/transaction_history_screen.dart` (**PASSED**)
6. **Experiment Lab & Results screen (Experiment Lab tab)**: `lib/features/experiment/presentation/screens/experiment_results_screen.dart` (**PASSED**)

---

## 6. Acceptance Criteria (Section 7 from Brief)
| Acceptance Criterion | Verification | Status |
| :--- | :--- | :---: |
| A lost payment response can correspond to a successful backend transaction | Tested in `response_loss`: backend commits `SUCCESS` while HTTP returns 504 Timeout. | **PASSED** |
| A network failure must never be assumed to be a payment failure | State machine keeps condition as `UNKNOWN` and state as `PROCESSING`/`PENDING`. | **PASSED** |
| Attempting an unsafe retry on a successful transaction must be blocked and recorded as guardrail violation | Verified: Backend throws 409 Conflict, logs `unsafe_retry_attempted` in SQLite audit table and Flagsmith. | **PASSED** |
| Flagsmith experiment must use real feature flag and metrics, not local random numbers | Flagsmith Cloud feature `302774` and metrics `385`, `386` in running experiment `431`. | **PASSED** |
| Synthetic simulation must execute actual API workflows | `simulate_traffic.py` makes real HTTP calls to backend and real Flagsmith SDK telemetry calls. | **PASSED** |
| Zero unresolved flutter analyze errors | `flutter analyze` completed with **0 issues**. | **PASSED** |
| Both unit and API tests pass | 28/28 Flutter tests pass; 13/13 pytest backend tests pass. | **PASSED** |
| Comprehensive README with Mermaid diagrams and limitations disclosure | Complete `README.md` and `PROJECT_EXPLAINER_AND_VIDEO_SCRIPT.md`. | **PASSED** |

---

### Final Verdict: **VERIFIED SUBMISSION-READY FOR FLAGSMITH TOGGLE WARS 2026 TRACK 1**
