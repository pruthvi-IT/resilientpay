import time
import random
from typing import Dict, Optional, Tuple
from fastapi import HTTPException
from .models import TransactionStatus

SCENARIOS: Dict[str, Dict[str, str]] = {
    "normal": {
        "name": "Normal Execution",
        "description": "Standard low-latency payment processing resulting in immediate SUCCESS.",
        "expected_behavior": "Immediate confirmation on client.",
    },
    "delayed": {
        "name": "High Network Latency",
        "description": "Payment experiences 2.5s simulated network lag before SUCCESS.",
        "expected_behavior": "Client displays extended processing animation before confirming.",
    },
    "request_loss": {
        "name": "Request Dropped / Network Loss",
        "description": "Request dropped before reaching backend. No transaction is recorded.",
        "expected_behavior": "Client receives network timeout or 503. Safe to retry.",
    },
    "response_loss": {
        "name": "Split-Brain / Response Dropped",
        "description": "Backend executes payment to SUCCESS, but the HTTP response is dropped (504 Gateway Timeout).",
        "expected_behavior": "Client observes timeout/unknown state. MUST reconcile before retrying to prevent double charge!",
    },
    "disconnection": {
        "name": "Abrupt Disconnection",
        "description": "TCP connection interrupted during authorization handshake (502 Bad Gateway).",
        "expected_behavior": "Client enters UNKNOWN state, requiring connectivity detection and reconciliation.",
    },
    "provider_pending": {
        "name": "Async Gateway PENDING",
        "description": "Bank returns asynchronous processing status. Transaction remains PENDING.",
        "expected_behavior": "Client shows Pending state. Auto-polls or prompts reconciliation.",
    },
    "provider_failed": {
        "name": "Legitimate Bank Decline",
        "description": "Bank explicitly rejects the transaction (e.g. Insufficient funds). Status is FAILED.",
        "expected_behavior": "Client shows explicit payment failure. Safe to retry with alternative payment method.",
    },
}


class FaultEngine:
    @staticmethod
    def resolve_scenario(
        scenario_id: Optional[str] = None,
        seed: Optional[int] = None,
    ) -> str:
        if scenario_id and scenario_id.lower() in SCENARIOS:
            return scenario_id.lower()
        if seed is not None:
            rng = random.Random(seed)
            return rng.choice(list(SCENARIOS.keys()))
        return "normal"

    @staticmethod
    def apply_pre_db_fault(scenario: str) -> None:
        """Executed before database record creation."""
        if scenario == "request_loss":
            raise HTTPException(
                status_code=503,
                detail={
                    "error_code": "REQUEST_LOSS_SIMULATED",
                    "message": "Gateway connection lost before transaction was accepted. Request dropped.",
                },
            )
        elif scenario == "disconnection":
            raise HTTPException(
                status_code=502,
                detail={
                    "error_code": "DISCONNECTION_SIMULATED",
                    "message": "Upstream bank pipe terminated abruptly.",
                },
            )

    @staticmethod
    def determine_transaction_outcome(scenario: str) -> Tuple[TransactionStatus, Optional[str]]:
        """Determines the status stored in the database."""
        if scenario in ["normal", "delayed", "response_loss"]:
            return TransactionStatus.SUCCESS, None
        elif scenario == "provider_pending":
            return TransactionStatus.PENDING, "Awaiting async confirmation from card network"
        elif scenario == "provider_failed":
            return TransactionStatus.FAILED, "Card rejected by issuing bank: Insufficient funds"
        return TransactionStatus.SUCCESS, None

    @staticmethod
    def apply_post_db_fault(scenario: str) -> None:
        """Executed after transaction is committed to DB, before response is sent."""
        if scenario == "delayed":
            time.sleep(2.0)
        elif scenario == "response_loss":
            # The backend transaction succeeded in the DB, but the response drops!
            raise HTTPException(
                status_code=504,
                detail={
                    "error_code": "RESPONSE_LOSS_SIMULATED",
                    "message": "Gateway timed out waiting for upstream acknowledgement. Response lost.",
                },
            )
