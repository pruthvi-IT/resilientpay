# ResilientPay: Experiment-Driven Payment Resilience Sandbox
**Flagsmith Toggle Wars 2026 — Track 1 (Experimentation)**

[![Flutter](https://img.shields.io/badge/Flutter-3.x-02569B?logo=flutter)](https://flutter.dev)
[![FastAPI](https://img.shields.io/badge/FastAPI-0.115+-009688?logo=fastapi)](https://fastapi.tiangolo.com)
[![Flagsmith](https://img.shields.io/badge/Flagsmith-Experimentation-red)](https://flagsmith.com)
[![Clean Architecture](https://img.shields.io/badge/Architecture-Clean%20Architecture-green)](https://blog.cleancoder.com/uncle-bob/2012/08/13/the-clean-architecture.html)

---

## 1. Executive Summary

In mission-critical fintech applications, network timeouts and intermittent connectivity present a classic **split-brain uncertainty problem**: *did the upstream bank or processor execute the debit before the response timed out?*

Traditional payment interfaces treat timeouts as failures or display generic connection errors with blunt "Try Again" buttons. This causes high customer abandonment, anxious support tickets, and worst of all, duplicate debit charges from unsafe blind retries.

**ResilientPay** investigates whether a **persistent, transaction-aware recovery experience** improves payment recovery under volatile network conditions while strictly eliminating unsafe duplicate charges.

### Core Experiment Configuration
- **Experiment Flag**: `payment_resilience_experience` (Feature ID: `302774`)
- **Control Variant (`control`)**: Conventional manual recovery screen. Generic timeout alert, no persisted unfinished state, manual retry button.
- **Treatment Variant (`resilient`)**: Persistent recovery screen. Local transaction state machine persistence, automatic connectivity restoration detection, background state reconciliation, and guided action.
- **Allocation**: 50% Control / 50% Resilient (Multivariate Option ID: `36576`).
- **Primary Metric**: `payment_recovery_completed` (Metric ID: `385`, Goal: Increase).
- **Guardrail Metric**: `unsafe_retry_attempted` (Metric ID: `386`, Goal: Decrease / 0).

---

## 2. Architecture & State Machine

ResilientPay strictly separates client-observed network phenomena from backend financial authority using **Clean Architecture** and immutable state transitions.

### The Golden Fintech Rule
> **A network timeout is never proof that a payment failed.**

```mermaid
stateDiagram-v2
    [*] --> CREATED
    CREATED --> PROCESSING : Gateway Dispatch
    PROCESSING --> PENDING : Provider Accepted
    PROCESSING --> SUCCESS : Confirmed Capture
    PROCESSING --> FAILED : Confirmed Terminal Failure
    PENDING --> SUCCESS : Reconciled / Captured
    PENDING --> FAILED : Provider Reversal / Decline
    SUCCESS --> [*]
    FAILED --> [*]
    CANCELLED --> [*]

    state ClientObservation {
        [*] --> CLEAR
        CLEAR --> UNKNOWN : Network Timeout / Response Loss
        UNKNOWN --> CLEAR : State Reconciled
    }
```

### Complete System Architecture

```mermaid
flowchart TD
    subgraph Client ["Flutter Client (Android & Web)"]
        UI["Presentation Layer\n(Bloc/Cubit, Material 3)"]
        SM["Domain Layer\nTransactionStateMachine"]
        Store["Local Persistence\n(SharedPreferences)"]
        FS_SDK["Flagsmith Flutter SDK 6.4.0\n(Events & Identity Evaluation)"]
    end

    subgraph Flagsmith ["Flagsmith Cloud Platform"]
        FF["Feature Flag:\npayment_resilience_experience"]
        EXP["Experiment Engine\n(50/50 Rollout, Bayesian Inference)"]
        WH["Metrics & Event Ingestion\n(payment_recovery_completed, unsafe_retry_attempted)"]
    end

    subgraph Backend ["FastAPI Resilience Backend"]
        API["REST Endpoints\n(/payments, /reconcile, /retry)"]
        FE["Network Fault Injection Engine\n(Loss, Delay, Split-Brain, Pending)"]
        DB[(SQLite / SQLAlchemy\nTransactions & Idempotency Records)]
    end

    UI --> SM
    UI --> Store
    UI --> FS_SDK
    FS_SDK --> FF
    FS_SDK --> WH
    UI --> API
    API --> FE
    FE --> DB
```

---

## 3. Network Fault Injection Engine

The backend simulates 7 deterministic network conditions reproducing real-world production payment failures:

| Scenario ID | Condition | Backend DB State | Client Observed State | Risk / Behavior |
| :--- | :--- | :--- | :--- | :--- |
| `normal` | Pristine Network | `SUCCESS` (201 Created) | `SUCCESS` | Normal instant checkout |
| `delayed` | High Latency (1.5s) | `SUCCESS` (201 Created) | `SUCCESS` (Delayed) | User impatience test |
| `request_loss` | Drop before Gateway | None (503 Dropped) | `UNKNOWN` (Timeout) | Safe to retry with same key |
| `response_loss` | Split-Brain Loss | `SUCCESS` (504 Timeout) | `UNKNOWN` (Timeout) | **Double-charge hazard!** Must NOT create new payment |
| `disconnection` | Broken Connection | None (504 Disconnected)| `UNKNOWN` | Requires reconnect reconciliation |
| `provider_pending` | Async Settlement | `PENDING` (201 Created) | `PENDING` | Requires polling or webhook reconciliation |
| `provider_failed` | Terminal Failure | `FAILED` (402 Declined) | `FAILED` | Terminal, safe to restart flow |

---

## 4. Experiment Results & Empirical Findings

The synthetic traffic simulation engine evaluated **150 participants** across four distinct behavioral personas:
1. **Cautious (30%)**: Waits, checks status, follows reconciliation steps.
2. **Impatient (30%)**: Retries immediately upon error, prone to duplicate charges.
3. **Experienced (25%)**: Distinguishes timeouts from declines.
4. **Disengaged (15%)**: Quits immediately upon seeing friction.

### Recorded Simulation Outcomes

| Metric | Control (Conventional Recovery) | Resilient (Persistent Recovery) | Impact / Delta |
| :--- | :--- | :--- | :--- |
| **Participants** | 77 | 73 | Balanced 50/50 split |
| **Successful Recoveries** (`payment_recovery_completed`) | **12 (15.6%)** | **34 (46.6%)** | **+198.7% Relative Lift** |
| **Unsafe Duplicate Retries** (`unsafe_retry_attempted`) | **7 (9.1%)** | **0 (0.0%)** | **100% Elimination of Double-Charge Risk** |
| **Flow Abandonment** | 68.8% | 23.3% | -66.1% Reduction in Abandonment |

### Key Insights
1. **Double-Charge Prevention**: Under `response_loss`, 9.1% of Control participants attempted blind duplicate payments. The Resilient variant's persistent idempotency anchor completely eliminated double charges (0 violations).
2. **Confidence-Driven Conversion**: By presenting a clear *"Checking authorization with your bank..."* message and auto-reconciling in the background, users did not panic or abandon the cart.

---

## 5. Technology Stack

- **Frontend**: Flutter 3.x (Android & Web), Dart, `flutter_bloc`, `get_it`, `go_router`, `shared_preferences`, `dio: 5.8.0+1`.
- **Flagsmith**: Official Flutter SDK (`flagsmith: ^6.4.0`) with live Flagsmith Cloud experiment rollout (`payment_resilience_experience`).
- **Backend**: FastAPI, Python 3.14, SQLAlchemy, SQLite, `httpx`, `pytest`, `anyio`.
- **Experimentation Engine**: Official Python SDK (`flagsmith: ^6.3.0`) + Flagsmith CLI v2.0.0.

---

## 6. How to Run Locally

### 1. Prerequisites
- Flutter SDK 3.x+
- Python 3.11+
- Flagsmith CLI v2.0.0+

### 2. Backend Setup & Tests
```powershell
# Navigate to backend
cd backend
python -m venv .venv
.\.venv\Scripts\activate
pip install fastapi uvicorn sqlalchemy pydantic pytest httpx flagsmith anyio

# Run backend unit & integration tests
pytest tests/test_api.py -v
```

### 3. Flutter Setup & Tests
```powershell
# In project root
flutter pub get
flutter test test/transaction_state_machine_test.dart test/widget_test.dart test/flagsmith_test.dart
```

### 4. Running the Flutter App
```powershell
flutter run -d chrome
# or for Android:
flutter run -d android
```

---

## 7. Limitations & Future Work

- **In-Memory Fault Injection**: Real production deployment would utilize distributed Redis locks and AWS EventBridge / Kafka webhooks for asynchronous settlement.
- **Warehouse Attribution Latency**: Flagsmith Cloud batch analysis pipeline refreshes on an hourly warehouse synchronization cadence. Live client metrics are streamed and verified via audit event logs.
- **Biometric Device Authentication**: Future iteration could integrate WebAuthn / FaceID verification during high-risk recovery flows.

---
*Created for Flagsmith Toggle Wars 2026 Track 1 (Experimentation).*
