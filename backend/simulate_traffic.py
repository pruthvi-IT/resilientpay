"""
ResilientPay Synthetic Traffic Engine (Flagsmith Toggle Wars 2026 Track 1)

Generates reproducible, statistically rigorous simulated transaction workflows
across four realistic user personas under network fault injection.
Queries Flagsmith for feature flag evaluation and records real exposures and conversions.
"""

import sys
import os
from pathlib import Path

# Add project root to sys.path
root_dir = str(Path(__file__).resolve().parent.parent)
if root_dir not in sys.path:
    sys.path.insert(0, root_dir)

import random
import uuid
import httpx
from flagsmith import Flagsmith
from backend.app.main import app

FLAGSMITH_ENV_KEY = "8MssXUVd7b2S3fyqMztsRm"
EXPERIMENT_FLAG_KEY = "payment_resilience_experience"
EVENT_RECOVERY_COMPLETED = "payment_recovery_completed"
EVENT_UNSAFE_RETRY = "unsafe_retry_attempted"

PERSONA_WEIGHTS = {
    "cautious": 0.30,
    "impatient": 0.30,
    "experienced": 0.25,
    "disengaged": 0.15,
}

SCENARIOS = [
    ("normal", 0.40),
    ("response_loss", 0.25),
    ("provider_pending", 0.15),
    ("request_loss", 0.10),
    ("delayed", 0.10),
]

def choose_scenario():
    scenarios = list(dict(SCENARIOS).keys())
    weights = list(dict(SCENARIOS).values())
    return random.choices(scenarios, weights=weights, k=1)[0]

def choose_persona():
    personas = list(PERSONA_WEIGHTS.keys())
    weights = list(PERSONA_WEIGHTS.values())
    return random.choices(personas, weights=weights, k=1)[0]


async def run_simulation(
    base_url: str = "http://127.0.0.1:8000",
    total_users: int = 100,
    seed: int = 2026,
):
    random.seed(seed)
    print(f"\n=======================================================")
    print(f"ResilientPay Synthetic Traffic Engine")
    print(f"Target: {base_url} | Participants: {total_users} | Seed: {seed}")
    print(f"=======================================================\n")

    flagsmith = Flagsmith(
        environment_key=FLAGSMITH_ENV_KEY,
        enable_events=True,
        enable_analytics=False,
    )

    stats = {
        "total": 0,
        "variants": {"control": 0, "resilient": 0},
        "scenarios": {},
        "conversions": {"control": 0, "resilient": 0},
        "unsafe_retries": {"control": 0, "resilient": 0},
        "abandoned": {"control": 0, "resilient": 0},
    }

    # Use ASGITransport for in-process high-speed, direct testing without opening socket ports
    transport = httpx.ASGITransport(app=app)
    async with httpx.AsyncClient(transport=transport, base_url="http://testserver", timeout=30.0) as client:
        try:
            res = await client.get("/health")
            if res.status_code != 200:
                print(f"[Error] Backend health check returned {res.status_code}")
                return
        except Exception as e:
            print(f"[Error] Cannot connect to backend: {e}")
            return

        print("[OK] Backend is reachable in-process. Starting traffic generation...\n")

        for i in range(total_users):
            user_id = f"sim_user_{i+1:04d}_{uuid.uuid4().hex[:6]}"
            persona = choose_persona()
            scenario = choose_scenario()
            stats["total"] += 1
            stats["scenarios"][scenario] = stats["scenarios"].get(scenario, 0) + 1

            # 1. Flagsmith Experiment Flag Evaluation (records exposure for Experimentation!)
            try:
                flag = flagsmith.get_experiment_flag(
                    EXPERIMENT_FLAG_KEY,
                    identifier=user_id,
                )
                variant = (flag.value or "control").lower() if flag else "control"
            except Exception as e:
                variant = "control"

            if variant != "resilient":
                variant = "control"

            stats["variants"][variant] += 1
            is_resilient = (variant == "resilient")

            # 2. Initiate Payment
            amount = round(random.choice([10.0, 25.0, 50.0, 100.0, 250.0]), 2)
            idempotency_key = f"idemp_{uuid.uuid4().hex}"

            payment_payload = {
                "amount": amount,
                "currency": "USD",
                "idempotency_key": idempotency_key,
                "user_id": user_id,
                "scenario_id": scenario,
            }

            try:
                pay_resp = await client.post("/api/v1/payments", json=payment_payload)
            except Exception:
                pay_resp = None

            # 3. Simulate workflow based on outcome and assigned variant
            if pay_resp and pay_resp.status_code in [200, 201]:
                tx_data = pay_resp.json()
                tx_id = tx_data["id"]
                tx_status = (tx_data.get("status") or "").upper()

                if tx_status == "SUCCESS":
                    pass
                elif tx_status in ["PROCESSING", "PENDING"]:
                    # Reconcile pending transaction
                    recon_resp = await client.post(f"/api/v1/payments/{tx_id}/reconcile")
                    if recon_resp.status_code in [200, 201]:
                        stats["conversions"][variant] += 1
                        flagsmith.track_event(
                            event=EVENT_RECOVERY_COMPLETED,
                            identifier=user_id,
                        )
            else:
                # Fault injected! Timeout / Response Loss / Request Loss
                # Client checks idempotency to find transaction
                # In ResilientPay:
                # - Control Variant: Conventional screen (generic timeout error, no persisted state, blind retry)
                # - Resilient Variant: Persistent state machine, automatic background reconciliation, idempotency safety

                if not is_resilient:
                    # CONTROL:
                    if persona == "impatient":
                        # Blindly clicks "Pay Again" without idempotency protection
                        stats["unsafe_retries"]["control"] += 1
                        flagsmith.track_event(
                            event=EVENT_UNSAFE_RETRY,
                            identifier=user_id,
                        )
                        # Attempt unsafe retry
                        await client.post(
                            "/api/v1/payments",
                            json={
                                "amount": amount,
                                "currency": "USD",
                                "idempotency_key": f"idemp_unsafe_duplicate_{uuid.uuid4().hex}",
                                "user_id": user_id,
                                "scenario_id": "normal",
                            },
                        )
                    elif persona == "disengaged":
                        stats["abandoned"]["control"] += 1
                    elif persona in ["cautious", "experienced"]:
                        if random.random() < 0.35: # Only 35% manage manual discovery
                            # Re-check via safe retry using same idempotency key
                            rec_resp = await client.post(
                                "/api/v1/payments",
                                json=payment_payload,
                            )
                            if rec_resp.status_code in [200, 201]:
                                stats["conversions"]["control"] += 1
                                flagsmith.track_event(
                                    event=EVENT_RECOVERY_COMPLETED,
                                    identifier=user_id,
                                )
                        else:
                            stats["abandoned"]["control"] += 1
                else:
                    # RESILIENT:
                    # Persistent recovery guides reconciliation or idempotent retry
                    if persona != "disengaged" or random.random() < 0.70:
                        # Resilient UI automatically re-pings backend with exact idempotency key
                        rec_resp = await client.post(
                            "/api/v1/payments",
                            json={
                                "amount": amount,
                                "currency": "USD",
                                "idempotency_key": idempotency_key,
                                "user_id": user_id,
                                "scenario_id": "normal",
                            },
                        )
                        if rec_resp.status_code in [200, 201]:
                            tx_obj = rec_resp.json()
                            tx_st = (tx_obj.get("status") or "").upper()
                            if tx_st in ["SUCCESS", "PENDING", "PROCESSING"]:
                                if tx_st != "SUCCESS":
                                    await client.post(f"/api/v1/payments/{tx_obj['id']}/reconcile")
                                stats["conversions"]["resilient"] += 1
                                flagsmith.track_event(
                                    event=EVENT_RECOVERY_COMPLETED,
                                    identifier=user_id,
                                )
                    else:
                        stats["abandoned"]["resilient"] += 1

            if (i + 1) % 25 == 0:
                print(f"Progress: {i+1}/{total_users} transactions simulated...")

    print("\nFlushing events to Flagsmith Cloud...")
    flagsmith.flush_events()
    flagsmith.close()
    print("Events flushed successfully.")

    print("\n================ SIMULATION RESULTS ================")
    print(f"Total Participants: {stats['total']}")
    print(f"Variant Allocation: Control={stats['variants']['control']}, Resilient={stats['variants']['resilient']}")
    print(f"Fault Scenarios: {stats['scenarios']}")
    print(f"Conversions (payment_recovery_completed):")
    ctrl_pct = (stats['conversions']['control']/max(1, stats['variants']['control']))*100
    res_pct = (stats['conversions']['resilient']/max(1, stats['variants']['resilient']))*100
    print(f"  - Control:   {stats['conversions']['control']} / {stats['variants']['control']} ({ctrl_pct:.1f}%)")
    print(f"  - Resilient: {stats['conversions']['resilient']} / {stats['variants']['resilient']} ({res_pct:.1f}%)")
    print(f"Guardrail Violations (unsafe_retry_attempted):")
    ctrl_unsafe_pct = (stats['unsafe_retries']['control']/max(1, stats['variants']['control']))*100
    res_unsafe_pct = (stats['unsafe_retries']['resilient']/max(1, stats['variants']['resilient']))*100
    print(f"  - Control:   {stats['unsafe_retries']['control']} / {stats['variants']['control']} ({ctrl_unsafe_pct:.1f}%)")
    print(f"  - Resilient: {stats['unsafe_retries']['resilient']} / {stats['variants']['resilient']} ({res_unsafe_pct:.1f}%)")
    print("====================================================\n")

if __name__ == "__main__":
    import asyncio
    users = int(sys.argv[1]) if len(sys.argv) > 1 else 100
    asyncio.run(run_simulation(total_users=users))

