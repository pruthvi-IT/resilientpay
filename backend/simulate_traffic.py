"""
ResilientPay Synthetic Traffic Engine (Flagsmith Toggle Wars 2026 Track 1)

Reproducible simulation harness supporting:
- Deterministic participant IDs derived from run_id + seed + index
- Equivalent scenario distributions across Control and Resilient variants
- Configurable persona weights and behavioral probabilities + sensitivity analysis
- Strict exposure integrity (exposure recorded ONLY when entering recovery)
- Strict conversion integrity (emitted ONLY on authoritative backend SUCCESS after recovery)
- Observable Flagsmith event flushing and JSON/CSV export
"""

import argparse
import asyncio
import csv
import json
import os
import random
import sys
from datetime import datetime, timezone
from pathlib import Path
from typing import Any, Dict, List

# Add project root to sys.path
root_dir = str(Path(__file__).resolve().parent.parent)
if root_dir not in sys.path:
    sys.path.insert(0, root_dir)

import httpx
from flagsmith import Flagsmith
from backend.app.main import app

EXPERIMENT_FLAG_KEY = "payment_resilience_experience"
EVENT_RECOVERY_COMPLETED = "payment_recovery_completed"
EVENT_UNSAFE_RETRY = "unsafe_retry_attempted"

# Documented Persona & Behavioral Assumptions (Configurable)
DEFAULT_CONFIG: Dict[str, Any] = {
    "persona_weights": {
        "cautious": 0.30,      # Waits and verifies status carefully
        "impatient": 0.30,     # Attempts immediate retry on error
        "experienced": 0.25,   # Understands timeouts vs declines
        "disengaged": 0.15,    # Likely to abandon on friction
    },
    "scenario_weights": {
        "normal": 0.40,
        "response_loss": 0.25,
        "provider_pending": 0.15,
        "request_loss": 0.10,
        "provider_failed": 0.10,
    },
    "behavior_probabilities": {
        # Control: probability a cautious/experienced user manually locates & reconciles status
        "control_manual_reconcile_prob": 0.35,
        # Control: probability an impatient user attempts a blind retry
        "control_impatient_retry_prob": 0.85,
        # Resilient: probability an engaged user (cautious/experienced/impatient) completes guided recovery
        "resilient_guided_recovery_prob": 0.85,
        # Resilient: probability a disengaged user still completes guided recovery
        "resilient_disengaged_recovery_prob": 0.45,
    },
}


def build_stratified_schedule(total: int, weights: Dict[str, float], rng: random.Random) -> List[str]:
    """Builds a deterministic, balanced list of labels matching [weights] for [total] items."""
    items = list(weights.keys())
    counts = [int(round(total * weights[k])) for k in items]
    diff = total - sum(counts)
    counts[0] += diff
    schedule: List[str] = []
    for item, count in zip(items, counts):
        schedule.extend([item] * max(0, count))
    rng.shuffle(schedule)
    return schedule[:total]


async def run_simulation(
    total_users: int = 100,
    seed: int = 2026,
    run_id: str = "run1",
    config: Dict[str, Any] | None = None,
    emit_to_flagsmith: bool = True,
    export_reports: bool = True,
) -> Dict[str, Any]:
    cfg = config or DEFAULT_CONFIG
    rng = random.Random(seed)

    env_key = os.environ.get("FLAGSMITH_ENV_KEY", "").strip()
    if emit_to_flagsmith and not env_key:
        raise RuntimeError(
            "FLAGSMITH_ENV_KEY environment variable is required when emit_to_flagsmith=True."
        )

    flagsmith = (
        Flagsmith(
            environment_key=env_key,
            enable_events=True,
            enable_analytics=False,
        )
        if emit_to_flagsmith
        else None
    )

    personas_schedule = build_stratified_schedule(total_users, cfg["persona_weights"], rng)
    # Build identical per-variant scenario decks so Control & Resilient receive equivalent scenario distributions
    half = (total_users + 1) // 2
    variant_decks = {
        "control": build_stratified_schedule(half, cfg["scenario_weights"], random.Random(seed + 1)),
        "resilient": build_stratified_schedule(half, cfg["scenario_weights"], random.Random(seed + 2)),
    }
    variant_idx = {"control": 0, "resilient": 0}

    stats: Dict[str, Any] = {
        "run_id": run_id,
        "seed": seed,
        "started_at": datetime.now(timezone.utc).isoformat(),
        "total_participants": total_users,
        "emit_to_flagsmith": emit_to_flagsmith,
        "config": cfg,
        "variants_assigned": {"control": 0, "resilient": 0},
        "exposed": {"control": 0, "resilient": 0},
        "unenrolled_excluded": 0,
        "conversions": {"control": 0, "resilient": 0},
        "unsafe_retries": {"control": 0, "resilient": 0},
        "abandoned": {"control": 0, "resilient": 0},
        "scenarios_by_variant": {"control": {}, "resilient": {}},
        "flagsmith_flush_verified": False,
        "flagsmith_errors": [],
    }
    emitted_conversion_intents: set[str] = set()
    attribution_window_seconds = 300

    transport = httpx.ASGITransport(app=app)
    async with httpx.AsyncClient(transport=transport, base_url="http://testserver", timeout=30.0) as client:
        health = await client.get("/health")
        if health.status_code != 200:
            raise RuntimeError(f"Backend health check failed: {health.status_code}")

        for i in range(total_users):
            user_id = f"sim_{run_id}_{seed}_{i+1:04d}"
            persona = personas_schedule[i]

            # 1. Preview variant assignment without recording premature exposure
            if flagsmith is not None:
                try:
                    id_flags = flagsmith.get_identity_flags(identifier=user_id)
                    flag = id_flags.get_flag(EXPERIMENT_FLAG_KEY)
                    variant = (flag.value or "control").lower() if flag else "control"
                except Exception as exc:
                    stats["flagsmith_errors"].append(f"{user_id} preview error: {exc}")
                    continue
            else:
                variant = "resilient" if (i % 2 == 1) else "control"

            if variant not in ("control", "resilient"):
                variant = "control"

            deck = variant_decks[variant]
            v_pos = variant_idx[variant]
            scenario = deck[v_pos % len(deck)]
            variant_idx[variant] = v_pos + 1

            stats["variants_assigned"][variant] += 1
            stats["scenarios_by_variant"][variant][scenario] = (
                stats["scenarios_by_variant"][variant].get(scenario, 0) + 1
            )

            # 2. Initiate actual payment with stable logical payment_intent_id
            amount = rng.choice([10.0, 25.0, 50.0, 100.0, 250.0])
            intent_id = f"intent_{run_id}_{seed}_{i+1:04d}"
            idempotency_key = f"idem_{run_id}_{seed}_{i+1:04d}"

            pay_payload = {
                "amount": amount,
                "currency": "USD",
                "idempotency_key": idempotency_key,
                "payment_intent_id": intent_id,
                "user_id": user_id,
                "traffic_source": "synthetic",
                "scenario_id": scenario,
            }

            try:
                pay_resp = await client.post("/api/v1/payments", json=pay_payload)
                status_code = pay_resp.status_code
            except Exception:
                pay_resp = None
                status_code = 504

            # Normal immediate SUCCESS, terminal FAILED, or 503 request_loss (dropped before bank):
            # Participant never encounters the uncertain recovery experiment -> NO exposure recorded!
            if status_code == 503:
                requires_recovery = False
            elif status_code in (200, 201):
                tx_data = pay_resp.json()
                tx_status = (tx_data.get("status") or "").lower()
                if tx_status in ("success", "failed"):
                    continue
                requires_recovery = tx_status in ("pending", "processing")
            else:
                # 504 response_loss / disconnection -> participant enters recovery!
                requires_recovery = True

            if not requires_recovery:
                continue

            # 3. Participant enters eligible recovery experience -> record Flagsmith exposure NOW
            # Validate enabled state, valid variant key, and in_experiment status.
            exp_variant = variant
            is_enrolled = True
            if flagsmith is not None:
                try:
                    exp_flag = flagsmith.get_experiment_flag(EXPERIMENT_FLAG_KEY, identifier=user_id)
                    exp_obj = getattr(exp_flag, "experiment", None) if exp_flag is not None else None
                    raw_variant = (
                        getattr(exp_flag, "variant", None) or getattr(exp_flag, "value", None) or ""
                    ).lower()
                    if (
                        exp_flag is None
                        or not getattr(exp_flag, "enabled", False)
                        or raw_variant not in ("control", "resilient")
                        or exp_obj is None
                        or not getattr(exp_obj, "in_experiment", False)
                    ):
                        is_enrolled = False
                    else:
                        exp_variant = raw_variant
                except Exception as exc:
                    stats["flagsmith_errors"].append(f"{user_id} exposure error: {exc}")
                    is_enrolled = False

            if not is_enrolled:
                stats["unenrolled_excluded"] += 1
                continue

            exposure_recorded_at = datetime.now(timezone.utc)
            stats["exposed"][exp_variant] += 1
            beh = cfg["behavior_probabilities"]
            converted = False

            if exp_variant == "control":
                if persona == "impatient" and rng.random() < beh["control_impatient_retry_prob"]:
                    # Impatient user attempts blind retry with NEW idempotency key on SAME intent
                    # Count unsafe_retry_attempted only when backend actually blocks it (409)
                    retry_resp = await client.post(
                        "/api/v1/payments",
                        json={
                            "amount": amount,
                            "currency": "USD",
                            "idempotency_key": f"idem_blind_retry_{run_id}_{seed}_{i+1:04d}",
                            "payment_intent_id": intent_id,
                            "user_id": user_id,
                            "traffic_source": "synthetic",
                            "scenario_id": "normal",
                        },
                    )
                    if retry_resp.status_code == 409:
                        stats["unsafe_retries"]["control"] += 1
                        if flagsmith is not None:
                            flagsmith.track_event(event=EVENT_UNSAFE_RETRY, identifier=user_id)
                elif persona in ("cautious", "experienced") and rng.random() < beh["control_manual_reconcile_prob"]:
                    rec_resp = await _perform_recovery(client, intent_id, idempotency_key, amount, user_id, scenario)
                    if rec_resp == "success":
                        converted = True
                else:
                    stats["abandoned"]["control"] += 1
            else:
                # RESILIENT VARIANT
                rec_prob = (
                    beh["resilient_disengaged_recovery_prob"]
                    if persona == "disengaged"
                    else beh["resilient_guided_recovery_prob"]
                )
                if rng.random() < rec_prob:
                    rec_resp = await _perform_recovery(client, intent_id, idempotency_key, amount, user_id, scenario)
                    if rec_resp == "success":
                        converted = True
                else:
                    stats["abandoned"]["resilient"] += 1

            # 4. Emit conversion ONLY if authoritative backend status is SUCCESS,
            # within 5-minute attribution window, and not already emitted for this intent.
            within_window = (
                datetime.now(timezone.utc) - exposure_recorded_at
            ).total_seconds() <= attribution_window_seconds
            if converted and within_window and intent_id not in emitted_conversion_intents:
                emitted_conversion_intents.add(intent_id)
                stats["conversions"][exp_variant] += 1
                if flagsmith is not None:
                    flagsmith.track_event(event=EVENT_RECOVERY_COMPLETED, identifier=user_id)

    # 5. Observable Flagsmith flush
    if flagsmith is not None:
        try:
            flagsmith.flush_events()
            flagsmith.close()
            stats["flagsmith_flush_verified"] = True
        except Exception as exc:
            stats["flagsmith_errors"].append(f"Flush/close failed: {exc}")
            stats["flagsmith_flush_verified"] = False

    stats["completed_at"] = datetime.now(timezone.utc).isoformat()
    report = _build_summary_report(stats)

    if export_reports:
        _export_report(report)

    return report


async def _perform_recovery(
    client: httpx.AsyncClient,
    intent_id: str,
    idempotency_key: str,
    amount: float,
    user_id: str,
    scenario: str,
) -> str:
    """Executes safe recovery: reconcile existing intent, or safely re-initiate on request_loss."""
    if scenario == "request_loss":
        retry_resp = await client.post(
            "/api/v1/payments",
            json={
                "amount": amount,
                "currency": "USD",
                "idempotency_key": idempotency_key,
                "payment_intent_id": intent_id,
                "user_id": user_id,
                "traffic_source": "synthetic",
                "scenario_id": "normal",
            },
        )
        if retry_resp.status_code in (200, 201):
            return (retry_resp.json().get("status") or "").lower()
        return "failed"

    rec_resp = await client.post(
        f"/api/v1/payments/{idempotency_key}/reconcile",
        json={"user_id": user_id, "traffic_source": "synthetic"},
    )
    if rec_resp.status_code == 200:
        return (rec_resp.json().get("status") or "").lower()
    return "failed"


def _build_summary_report(stats: Dict[str, Any]) -> Dict[str, Any]:
    ctrl_exp = max(1, stats["exposed"]["control"])
    res_exp = max(1, stats["exposed"]["resilient"])
    ctrl_rate = stats["conversions"]["control"] / ctrl_exp
    res_rate = stats["conversions"]["resilient"] / res_exp
    return {
        "run_id": stats["run_id"],
        "seed": stats["seed"],
        "started_at": stats["started_at"],
        "completed_at": stats["completed_at"],
        "total_participants": stats["total_participants"],
        "unenrolled_excluded": stats["unenrolled_excluded"],
        "emit_to_flagsmith": stats["emit_to_flagsmith"],
        "flagsmith_flush_verified": stats["flagsmith_flush_verified"],
        "flagsmith_errors": stats["flagsmith_errors"],
        "control": {
            "assigned": stats["variants_assigned"]["control"],
            "exposed": stats["exposed"]["control"],
            "conversions": stats["conversions"]["control"],
            "recovery_rate": round(ctrl_rate, 4),
            "unsafe_retries": stats["unsafe_retries"]["control"],
            "unsafe_retry_rate": round(stats["unsafe_retries"]["control"] / ctrl_exp, 4),
            "abandoned": stats["abandoned"]["control"],
            "scenarios": stats["scenarios_by_variant"]["control"],
        },
        "resilient": {
            "assigned": stats["variants_assigned"]["resilient"],
            "exposed": stats["exposed"]["resilient"],
            "conversions": stats["conversions"]["resilient"],
            "recovery_rate": round(res_rate, 4),
            "unsafe_retries": stats["unsafe_retries"]["resilient"],
            "unsafe_retry_rate": round(stats["unsafe_retries"]["resilient"] / res_exp, 4),
            "abandoned": stats["abandoned"]["resilient"],
            "scenarios": stats["scenarios_by_variant"]["resilient"],
        },
        "absolute_lift": round(res_rate - ctrl_rate, 4),
        "config": stats["config"],
    }


def _export_report(report: Dict[str, Any]) -> None:
    reports_dir = Path(__file__).resolve().parent / "reports"
    reports_dir.mkdir(parents=True, exist_ok=True)

    json_path = reports_dir / "latest_simulation.json"
    json_path.write_text(json.dumps(report, indent=2), encoding="utf-8")

    csv_path = reports_dir / "latest_simulation.csv"
    with csv_path.open("w", newline="", encoding="utf-8") as f:
        writer = csv.writer(f)
        writer.writerow([
            "run_id", "seed", "variant", "assigned", "exposed",
            "conversions", "recovery_rate", "unsafe_retries", "unsafe_retry_rate", "abandoned",
        ])
        for v in ("control", "resilient"):
            row = report[v]
            writer.writerow([
                report["run_id"], report["seed"], v, row["assigned"], row["exposed"],
                row["conversions"], row["recovery_rate"], row["unsafe_retries"],
                row["unsafe_retry_rate"], row["abandoned"],
            ])


async def run_sensitivity_analysis(total_users: int, seed: int) -> List[Dict[str, Any]]:
    """Evaluates pessimistic, baseline, and optimistic behavior assumptions locally."""
    presets = {
        "pessimistic_resilient": {
            **DEFAULT_CONFIG,
            "behavior_probabilities": {
                **DEFAULT_CONFIG["behavior_probabilities"],
                "control_manual_reconcile_prob": 0.50,
                "resilient_guided_recovery_prob": 0.65,
                "resilient_disengaged_recovery_prob": 0.25,
            },
        },
        "baseline": DEFAULT_CONFIG,
        "optimistic_resilient": {
            **DEFAULT_CONFIG,
            "behavior_probabilities": {
                **DEFAULT_CONFIG["behavior_probabilities"],
                "control_manual_reconcile_prob": 0.25,
                "resilient_guided_recovery_prob": 0.90,
                "resilient_disengaged_recovery_prob": 0.55,
            },
        },
    }
    reports = []
    for name, cfg in presets.items():
        rep = await run_simulation(
            total_users=total_users,
            seed=seed,
            run_id=f"sens_{name}",
            config=cfg,
            emit_to_flagsmith=False,
            export_reports=False,
        )
        reports.append(rep)
    return reports


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description="ResilientPay Synthetic Traffic Engine")
    parser.add_argument("--users", type=int, default=100, help="Number of participants")
    parser.add_argument("--seed", type=int, default=2026, help="Random seed")
    parser.add_argument("--run-id", type=str, default="v2", help="Experiment run identifier")
    parser.add_argument("--local-only", action="store_true", help="Skip Flagsmith API calls")
    parser.add_argument("--sensitivity", action="store_true", help="Run sensitivity analysis")
    args = parser.parse_args()

    if args.sensitivity:
        results = asyncio.run(run_sensitivity_analysis(args.users, args.seed))
        print(json.dumps(results, indent=2))
    else:
        result = asyncio.run(
            run_simulation(
                total_users=args.users,
                seed=args.seed,
                run_id=args.run_id,
                emit_to_flagsmith=not args.local_only,
                export_reports=True,
            )
        )
        print(json.dumps(result, indent=2))
