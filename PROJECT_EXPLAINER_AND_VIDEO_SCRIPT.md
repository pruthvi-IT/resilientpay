# ResilientPay: Complete Project Guide & Video Pitch Script

---

## Part 1: What Problem Does This Project Solve?

### The Real-World Fintech Problem:
Imagine you are at an e-commerce checkout. You press **"Pay \$50"**.
The screen spins for 15 seconds, and suddenly you see:
> ❌ **"Network Connection Lost. Please try again."**

What do you do as a user?
- **Did the money leave your bank account?** You don’t know.
- If you hit **"Try Again"**, you might get **charged twice (\$100 total)**.
- If you close the app out of fear, the merchant loses a customer (**cart abandonment**).
- If you panic, you flood customer support asking for a refund.

This happens because of a classic distributed systems problem called **Response Loss / Split-Brain**:
1. Your app sent the payment request.
2. The payment gateway and bank **successfully processed the payment**.
3. But on the way back to your phone, the internet dropped.
4. The client app received a **504 Gateway Timeout**.

### The Golden Fintech Rule:
> **A network timeout is NEVER proof that a payment failed.**

### How ResilientPay Solves It:
We built an experiment comparing two user experiences during payment uncertainty:

1. **Control Variant (`control`) — Conventional Experience**:
   - Shows a generic error: *"Connection timed out."*
   - Gives a simple button: *"Try Again"*.
   - **Hazard**: When an impatient user clicks "Try Again", a second payment is sent without checking if the first one succeeded, causing **duplicate charges**.

2. **Treatment Variant (`resilient`) — Persistent Resilient Experience**:
   - Persists the unique transaction reference and state machine locally.
   - Shows: *"Payment Authorization Uncertain. Checking with your bank..."*
   - Detects when connection is restored, queries the backend using the same **Idempotency Key**, reconciles the state, and confirms the payment safely.
   - **Enforces backend `payment_intent_id` locking and guided reconciliation to prevent duplicate charges while recovering lost revenue.**

---

## Part 2: The Architecture & How Everything Connects

```mermaid
flowchart TD
    subgraph Client ["Flutter Client (Android & Web)"]
        UI["UI Screens\n(Material 3, Bloc/Cubit)"]
        SM["Transaction State Machine\n(Domain Entity & Safe Transitions)"]
        Local["Local Storage\n(SharedPreferences)"]
        SDK["Flagsmith Flutter SDK 6.4.0"]
    end

    subgraph Flagsmith ["Flagsmith Cloud Platform"]
        FF["Feature Flag: payment_resilience_experience"]
        EXP["Experiment: 50% Control / 50% Resilient"]
        MET1["Primary Metric: payment_recovery_completed"]
        MET2["Guardrail Metric: unsafe_retry_attempted"]
    end

    subgraph Backend ["FastAPI Backend & Fault Engine"]
        API["FastAPI REST Endpoints\n(/payments, /reconcile, /retry)"]
        Faults["Fault Engine\n(Injects: response_loss, request_loss, delays)"]
        DB[(SQLite & SQLAlchemy\nTransactions & Idempotency Records)]
    end

    UI --> SM
    UI --> Local
    UI --> SDK
    SDK <--> EXP
    UI --> API
    API --> Faults
    Faults --> DB
```

### 1. Flutter Client (`lib/`)
- **[lib/features/transaction/domain/state_machine/transaction_state_machine.dart](file:///c:/Users/pruth/flagsmith_demo/lib/features/transaction/domain/state_machine/transaction_state_machine.dart)**: The core financial domain. It enforces that a transaction cannot jump from `UNKNOWN` to `FAILED` without an explicit provider decline.
- **3-Tab Fintech Shell & Recovery Screens**:
  - [DashboardScreen](file:///c:/Users/pruth/flagsmith_demo/lib/features/sandbox/presentation/screens/dashboard_screen.dart): Pay tab for initiating mock payments with the selected fault scenario.
  - [ConventionalRecoveryScreen](file:///c:/Users/pruth/flagsmith_demo/lib/features/recovery/presentation/screens/conventional_recovery_screen.dart): The Control group screen with the manual retry button.
  - [ResilientRecoveryScreen](file:///c:/Users/pruth/flagsmith_demo/lib/features/recovery/presentation/screens/resilient_recovery_screen.dart): The Resilient group screen with persistent transaction tracking and guided reconciliation.
  - [ExperimentResultsScreen](file:///c:/Users/pruth/flagsmith_demo/lib/features/experiment/presentation/screens/experiment_results_screen.dart): Experiment Lab displaying Flagsmith Cloud results, synthetic simulation benchmark, demo switcher, and fault simulator.

### 2. FastAPI Backend (`backend/app/`)
- **[backend/app/fault_engine.py](file:///c:/Users/pruth/flagsmith_demo/backend/app/fault_engine.py)**: Simulates 7 deterministic failure modes (e.g., `response_loss`, `request_loss`, `delayed`, `provider_pending`).
- **[backend/app/main.py](file:///c:/Users/pruth/flagsmith_demo/backend/app/main.py)**: Strictly enforces idempotency. If a request with the same `idempotency_key` arrives, it returns the existing transaction rather than charging again. If an unsafe retry is attempted on a successful payment, it logs a guardrail violation and blocks it.

### 3. Flagsmith Experimentation
- **Feature Flag**: `payment_resilience_experience` (50% assigned to `control`, 50% assigned to `resilient`).
- **Primary Metric**: `payment_recovery_completed` — Tracks when a payment in an uncertain state is successfully resolved and captured.
- **Guardrail Metric**: `unsafe_retry_attempted` — Tracks when a user or client attempts a blind duplicate charge on an already settled transaction.

---

## Part 3: Observed Simulation & Experiment Results

We built a reproducible synthetic traffic engine ([backend/simulate_traffic.py](file:///c:/Users/pruth/flagsmith_demo/backend/simulate_traffic.py)) that simulated **100 participants** (`run_id=audit_v3`, `seed=2026`, `52` exposed to recovery) across 4 behavioral personas (Cautious, Impatient, Experienced, Disengaged).

### Verified `audit_v3` Synthetic Results (Exposed Participants):
| Metric | Control (Conventional) | Resilient (Persistent) | Observed Difference |
| :--- | :---: | :---: | :--- |
| **Recovery Rate (Exposed)** | **17.2%** (5/29) | **82.6%** (19/23) | **+65.4 percentage points** in synthetic recovery |
| **Unsafe Retry Attempts (`unsafe_retry_attempted`)** | **17.2%** (5/29) | **0.0%** (0/23) | **0 unsafe retry attempts** observed in `resilient` |
| **Abandonment** | **65.5%** (19/29) | **17.4%** (4/23) | Lower abandonment under guided recovery |

> **Flagsmith Cloud Cumulative (`as_of: 2026-11-25T18:16:16Z`, includes earlier pre-audit runs):** `resilient` `54/103` (`52.4%`) vs `control` `21/110` (`19.1%`), Relative Lift `+174.6%` (`95% CI: [+57.0%, +292.3%]`), Win Probability `99.82%`. Note: synthetic probabilities are configurable assumptions and must be validated with real user traffic before generalizing revenue impact.

---

## Part 4: Word-for-Word Video Presentation Guide (3 Minutes)

Use this script when recording your hackathon demo video. It tells you exactly **what to say** and **what screen to show**.

---

### Segment 1: The Hook & The Problem (0:00 – 0:40)
**What to show on screen:**
- Show the app running: Start on the [Payment Sandbox Dashboard](file:///c:/Users/pruth/flagsmith_demo/lib/features/sandbox/presentation/screens/dashboard_screen.dart).
- Show the Flagsmith Cloud dashboard showing the `Payment Resilience Experience Experiment` in the `running` state.

**What you say:**
> *"Hello judges! Welcome to **ResilientPay**, built for Flagsmith Toggle Wars 2026 Track 1.
> In payment systems, network timeouts present a high-stakes dilemma: **did the bank process the transaction before the network dropped?**
> Traditional apps show a generic 'Connection Error' with a 'Pay Again' button. Panicked or impatient users click it, leading to duplicate charges, merchant chargebacks, and high cart abandonment.
> In fintech, the cardinal rule is: **A network timeout is never proof that a payment failed.**
> We used Flagsmith Experimentation to test whether a persistent, transaction-aware recovery experience outperforms the conventional interface in recovering payments while protecting users from double charges."*

---

### Segment 2: Testing the Control Group (0:40 – 1:20)
**What to show on screen:**
- Open the **Experiment Lab** tab, tap **Demo Control**, and select **"Response Loss (Split-Brain 504)"** in the Network Fault Simulator.
- Switch to the **Pay** tab, select **\$50.00**, and tap **Pay Now**.
- The screen shows the [Conventional Recovery Screen](file:///c:/Users/pruth/flagsmith_demo/lib/features/recovery/presentation/screens/conventional_recovery_screen.dart).

**What you say:**
> *"Here, our participant is in the **Control** group.
> I will simulate a 'Response Loss' fault scenario where the backend successfully charges the account, but the network drops before the confirmation reaches the phone.
> Look at what the Control user sees: A generic red error screen that says 'Payment May Have Failed' with a blunt 'Try Again' button.
> The user doesn't know what happened. If an impatient user clicks 'Try Again', a new transaction request is sent without reconciling the previous one.
> In our Flagsmith telemetry, this immediately triggers our guardrail metric: `unsafe_retry_attempted`."*

---

### Segment 3: Testing the Resilient Group (1:20 – 2:05)
**What to show on screen:**
- Open **Experiment Lab**, tap **Demo Resilient**, and keep **"Response Loss (Split-Brain 504)"** selected.
- Switch to the **Pay** tab, select **\$100.00**, and tap **Pay Now**.
- Watch the [Resilient Recovery Screen](file:///c:/Users/pruth/flagsmith_demo/lib/features/recovery/presentation/screens/resilient_recovery_screen.dart) appear:
  - It shows an amber warning: *"Persistent Recovery Active"*.
  - It shows the persistent Transaction Reference and **"Behind the Scenes: Client vs. Bank"** inspector.
  - Tap **"Reconcile & Settle Transaction"** — it queries the backend with the original `idempotency_key` and transitions smoothly to green **SUCCESS**.

**What you say:**
> *"Now, let's switch to a participant in the **Resilient** treatment group and trigger the exact same response loss.
> Notice the difference! The client persisted the transaction reference and state machine locally. 
> Instead of a scary error, the app informs the user: 'Payment Authorization Uncertain. We are checking with your bank.'
> It blocks blind retries. As soon as connectivity is restored, it automatically calls the backend reconciliation endpoint with the exact same idempotency key.
> The backend verifies the charge succeeded, returns the confirmed state, and transitions the UI to Success. 
> This fires our Flagsmith primary conversion event: `payment_recovery_completed` — with zero risk of a double charge."*

---

### Segment 4: Statistical Results & Conclusion (2:05 – 2:50)
**What to show on screen:**
- Navigate to the **"Experiment Results & Limitations"** screen in the Flutter app (or show the table in the [README.md](file:///c:/Users/pruth/flagsmith_demo/README.md)).
- Show the backend code and test suite passing (`pytest backend/tests/test_api.py`).

**What you say:**
> *"To evaluate this systematically, we built a reproducible synthetic traffic engine simulating 100 participants across four behavioral personas: Cautious, Impatient, Experienced, and Disengaged (`audit_v3`, seed `2026`).
> Flagsmith handled the 50/50 randomized variant assignment and telemetry.
> In our verified `audit_v3` run across 52 exposed synthetic participants:
> 1. **Successful Payment Recovery**: The Resilient experience achieved an **82.6% recovery rate** (19/23), compared to **17.2% in Control** (5/29) — a **+65.4 percentage point** lift in synthetic recovery.
> 2. **Double-Charge Safety**: Control users triggered **17.2% unsafe retry attempts** (5/29), while the Resilient group had **0 unsafe retry attempts** (0/23), and backend `payment_intent_id` locking blocked duplicate charges in both variants.
> 3. **Abandonment** dropped from **65.5%** down to **17.4%** under guided recovery.
> 
> By uniting Clean Architecture in Flutter, a FastAPI idempotency engine, and Flagsmith Experimentation, ResilientPay demonstrates how transaction-aware recovery can improve payment recovery safely.
> Thank you!"*

---

## Part 5: Cheat Sheet for Judging Q&A

If the hackathon judges ask technical questions, here are your quick answers:

1. **"Why use Flagsmith instead of just hardcoding an A/B test?"**
   > *"Flagsmith gives us centralized feature flag control, Bayesian inference on conversions, real-time exposure tracking when the recovery screen renders, and the ability to instantly roll out the winning variant to 100% of users without re-deploying code."*

2. **"How does the backend prevent double charging?"**
   > *"Every payment generates a unique client-side `idempotency_key` (UUID). The backend stores this key in an `IdempotencyRecord` table before charging. If the same key arrives again due to a retry, the backend returns the existing transaction result rather than creating a second charge."*

3. **"What if the network drops before the request ever reaches the server (Request Loss)?"**
   > *"Because the client persisted the unfinished workflow state, when connectivity returns, it resubmits using the same idempotency key. Since the server never received it the first time, it processes it cleanly as the first and only charge."*
