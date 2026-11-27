# ResilientPay — Experiment-Driven Payment Resilience Sandbox
**Flagsmith Toggle Wars 2026 — Track 1 (Experimentation)**

---

## 1. Problem Statement & Hypothesis

In payment systems, network timeouts and dropped responses create a **split-brain uncertainty problem**: the payment provider may have already processed the charge while the client only receives a `504 Gateway Timeout` or connection drop.

Conventional error screens display a generic network error and a manual **"Retry"** action, which encourages impatient users to re-submit payments without knowing whether the first attempt succeeded—driving abandonment and unsafe duplicate-retry attempts.

### Hypothesis
> A persistent, transaction-aware recovery experience (`resilient`) that preserves unfinished state locally, disables blind retries, and guides reconciliation will improve successful payment recovery within a 5-minute attribution window compared with a conventional manual recovery interface (`control`), without increasing unsafe retry attempts.

---

## 2. User Experiences (Control vs. Resilient)

| Control Variant (`control`) | Resilient Variant (`resilient`) |
| :--- | :--- |
| Generic *"Connection Problem"* screen | *"Persistent Recovery Active"* screen with saved transaction reference |
| Offers both manual status check and direct **"Retry Payment Directly"** button | Disables blind retries; enforces reconciliation before any retry |
| Includes **"Behind the Scenes: Client vs. Bank"** Split-Brain inspector | Includes **"Behind the Scenes: Client vs. Bank"** Split-Brain inspector |

> **Screenshots**:
> - *Control Experience (`ConventionalRecoveryScreen`)*: Add screenshot `docs/screenshots/control_recovery.png` before final submission.
> - *Resilient Experience (`ResilientRecoveryScreen`)*: Add screenshot `docs/screenshots/resilient_recovery.png` before final submission.
> - *Experiment Lab (`ExperimentResultsScreen`)*: Add screenshot `docs/screenshots/experiment_lab.png` before final submission.

---

## 3. Architecture & Transaction State Machine

**Golden Fintech Rule:** *A network timeout is never proof that a payment failed.*

```mermaid
stateDiagram-v2
    [*] --> CREATED
    CREATED --> PROCESSING : Gateway Dispatch
    PROCESSING --> PENDING : Provider Accepted
    PROCESSING --> SUCCESS : Confirmed Capture
    PROCESSING --> FAILED : Confirmed Decline
    PENDING --> SUCCESS : Reconciled / Captured
    PENDING --> FAILED : Provider Decline
    SUCCESS --> [*]
    FAILED --> [*]
    CANCELLED --> [*]
```

```mermaid
flowchart TD
    subgraph Client ["Flutter Client (Android & Web)"]
        UI["3-Tab Fintech Shell\n(Pay | Activity | Experiment Lab)"]
        Bloc["PaymentBloc & RecoveryBloc\n(Attribution Window & Dedup)"]
        SM["TransactionStateMachine"]
        SDK["Flagsmith Flutter SDK 6.4.0"]
    end

    subgraph Flagsmith ["Flagsmith Cloud"]
        FF["Multivariate Flag:\npayment_resilience_experience"]
        EXP["Experiment #431 (50/50)"]
        MET["Metrics:\npayment_recovery_completed (385)\nunsafe_retry_attempted (386)"]
    end

    subgraph Backend ["FastAPI + SQLite Backend"]
        API["REST API (/payments, /reconcile, /retry, /experiments/results)"]
        Lock["Per-Intent Lock + Idempotency Guard"]
        FE["Deterministic Fault Engine"]
        DB[(SQLite / SQLAlchemy)]
    end

    UI --> Bloc --> SM
    Bloc --> SDK <--> EXP
    EXP --> FF
    SDK --> MET
    Bloc --> API --> Lock --> FE --> DB
```

---

## 4. Windows Setup & Startup Instructions

### Prerequisites
- Flutter SDK 3.x+
- Python 3.11+
- Flagsmith CLI v2.0.0+

### Environment Configuration
1. Copy `.env.example` to `.env` and fill in your keys:
   - `FLAGSMITH_ENV_KEY`: Client-side environment key
   - `FLAGSMITH_API_KEY`: Server-side Master/Admin API key *(optional; used only by backend `/api/v1/experiments/results` proxy—never commit to source control)*
   - `FLAGSMITH_EXPERIMENT_ID`: `431`

### Backend Setup & Startup (Windows PowerShell, from repo root)
```powershell
python -m venv backend\.venv
.\backend\.venv\Scripts\pip install fastapi uvicorn sqlalchemy pydantic pytest httpx flagsmith anyio

# Optional: enable Flagsmith Cloud results proxy in Experiment Lab
$env:FLAGSMITH_API_KEY="your_master_api_key"
$env:FLAGSMITH_ENV_KEY="your_environment_key"
$env:FLAGSMITH_EXPERIMENT_ID="431"

# Start FastAPI server (from repository root)
.\backend\.venv\Scripts\uvicorn.exe backend.app.main:app --host 127.0.0.1 --port 8000
```

### Flutter Startup (Windows PowerShell)
```powershell
flutter pub get
$env:FLAGSMITH_ENV_KEY="your_environment_key"
flutter run -d chrome --dart-define=FLAGSMITH_ENV_KEY=$env:FLAGSMITH_ENV_KEY

# Or Android emulator:
flutter run -d android --dart-define=FLAGSMITH_ENV_KEY=$env:FLAGSMITH_ENV_KEY
```

---

## 5. Flagsmith Configuration

1. **Multivariate Feature Flag**: `payment_resilience_experience` (`control` default, `resilient` variation with key `resilient`).
2. **Metrics**:
   - Primary (`385`): `payment_recovery_completed` (occurrence, direction `up`). Emitted **only** when authoritative backend state is `SUCCESS`, original transaction required recovery, participant is enrolled, outcome occurs within the 5-minute attribution window, and conversion has not already been emitted.
   - Guardrail (`386`): `unsafe_retry_attempted` (occurrence, direction `down`).
3. **Exposure Integrity**:
   - Read-only UI previews and demo identity switching use `getFeatureFlags` (no exposure recorded).
   - Experiment exposure (`getExperimentFlag`) is recorded **only** when an eligible non-demo participant enters the recovery experience.
   - Failed Flagsmith evaluations return `unassigned` and are never silently enrolled as `control`.

---

## 6. Simulation & Verification Instructions

```powershell
# 1. Run backend safety & API regression tests
.\backend\.venv\Scripts\pytest backend\tests\test_api.py -v

# 2. Run Flutter static analysis and unit/widget tests
flutter analyze
flutter test --dart-define=FLAGSMITH_ENV_KEY=your_environment_key

# 3. Run local sensitivity analysis (no Flagsmith events emitted)
.\backend\.venv\Scripts\python.exe backend\simulate_traffic.py --users 60 --seed 2026 --local-only --sensitivity

# 4. Run reproducible synthetic experiment against Flagsmith Cloud (exports JSON & CSV to backend/reports/)
$env:FLAGSMITH_ENV_KEY="your_environment_key"
.\backend\.venv\Scripts\python.exe backend\simulate_traffic.py --users 100 --seed 2026 --run-id audit_v3
```

---

## 7. Experiment Methodology & Observed Results

### Methodology
- **Stratified Equivalent Scenarios**: Both `control` and `resilient` receive equivalent scenario distributions (`normal` 40%, `response_loss` 25%, `provider_pending` 15%, `request_loss` 10%, `provider_failed` 10%).
- **Personas**: Cautious (30%), Impatient (30%), Experienced (25%), Disengaged (15%) with configurable probabilities in `DEFAULT_CONFIG`.
- **Backend Payment Safety**: Both variants enforce identical backend `payment_intent_id` locking and idempotency rules—duplicate successful charges are blocked at the backend regardless of variant.

### Verified Run `audit_v3` (Seed `2026`, `N=100` assigned, `52` exposed to recovery)
Recorded on `2026-11-25T18:08:44Z` – `18:09:46Z`, exported to `backend/reports/latest_simulation.json` and reconciled 1:1 with Flagsmith Cloud's `2026-11-25T18:00:00Z` hourly bucket:

| Variant | Assigned | Exposed to Recovery | `payment_recovery_completed` | Recovery Rate (Exposed) | `unsafe_retry_attempted` |
| :--- | :---: | :---: | :---: | :---: | :---: |
| **Control** | 55 | 29 | 5 | **17.2%** | 5 (17.2%) |
| **Resilient** | 45 | 23 | 19 | **82.6%** | 0 (0.0%) |

- **Observed Absolute Lift (`audit_v3`)**: **+65.4 percentage points** among exposed synthetic participants.
- **Flagsmith Cloud Cumulative Results** (`as_of: 2026-11-25T18:16:16Z`, includes earlier pre-audit runs):
  - `control`: `21 / 110` (19.1%), `unsafe_retry_attempted`: `10 / 110` (9.1%)
  - `resilient`: `54 / 103` (52.4%), `unsafe_retry_attempted`: `0 / 103` (0.0%)
  - Relative Lift: **+174.6%** (95% CI: `[+57.0%, +292.3%]`), Win Probability: **99.82%**
- **Verified Automated Checks**: `13/13` backend `pytest` tests, `28/28` Flutter unit/widget tests, `flutter analyze` (`0` issues), and `flutter build web` passing.

---

## 8. Known Limitations

- **Synthetic Behavioral Model**: Quantitative lift depends on simulated persona probabilities (`DEFAULT_CONFIG`); real human recovery behavior must be validated with live user traffic before generalizing revenue impact.
- **Local Single-Process Concurrency**: Backend per-intent locks (`threading.Lock`) and SQLite are designed for single-node sandbox execution; production deployment requires distributed locking (e.g., Redis/PostgreSQL `SELECT FOR UPDATE`).
- **Flagsmith Warehouse Latency**: Flagsmith Cloud experiment inference updates on batch refresh schedules rather than instantaneously.
- **Demo Video**: *[Add Demo Video Link Here]*
