import os
import json
import uuid
import threading
from pathlib import Path
from datetime import datetime, timezone
from typing import List, Optional, Dict, Any

import httpx
from fastapi import FastAPI, Depends, Header, HTTPException, Query, status
from fastapi.middleware.cors import CORSMiddleware
from sqlalchemy import text
from sqlalchemy.exc import IntegrityError
from sqlalchemy.orm import Session

from .database import engine, get_db, Base
from .models import Transaction, IdempotencyRecord, EventLog, TransactionStatus
from .schemas import (
    PaymentInitiateRequest,
    PaymentResponse,
    ReconcileRequest,
    ReconcileResponse,
    RetryPaymentRequest,
    EventRecordRequest,
    FaultScenarioInfo,
    AnalyticsSummaryResponse,
)
from .fault_engine import FaultEngine, SCENARIOS

# Auto-create tables on startup and ensure new columns exist in existing SQLite DBs
Base.metadata.create_all(bind=engine)


def _ensure_schema_columns():
    with engine.begin() as conn:
        tx_cols = {row[1] for row in conn.execute(text("PRAGMA table_info(transactions)"))}
        if "payment_intent_id" not in tx_cols:
            conn.execute(text("ALTER TABLE transactions ADD COLUMN payment_intent_id VARCHAR(128)"))
            conn.execute(text("UPDATE transactions SET payment_intent_id = idempotency_key WHERE payment_intent_id IS NULL"))
        if "traffic_source" not in tx_cols:
            conn.execute(text("ALTER TABLE transactions ADD COLUMN traffic_source VARCHAR(32) DEFAULT 'human' NOT NULL"))

        evt_cols = {row[1] for row in conn.execute(text("PRAGMA table_info(event_logs)"))}
        if "event_key" not in evt_cols:
            conn.execute(text("ALTER TABLE event_logs ADD COLUMN event_key VARCHAR(128)"))
        if "traffic_source" not in evt_cols:
            conn.execute(text("ALTER TABLE event_logs ADD COLUMN traffic_source VARCHAR(32) DEFAULT 'human' NOT NULL"))


_ensure_schema_columns()

app = FastAPI(
    title="ResilientPay Sandbox API",
    description="Flagsmith Toggle Wars 2026 Track 1: Experiment-Driven Payment Resilience Backend",
    version="1.1.0",
)

app.add_middleware(
    CORSMiddleware,
    allow_origins=["*"],
    allow_credentials=True,
    allow_methods=["*"],
    allow_headers=["*"],
)

# Concurrency-safe per-intent locking
_intent_locks_guard = threading.Lock()
_intent_locks: Dict[str, threading.Lock] = {}

NON_RETRYABLE_STATUSES = {
    TransactionStatus.CREATED,
    TransactionStatus.PROCESSING,
    TransactionStatus.PENDING,
    TransactionStatus.SUCCESS,
}


def _get_intent_lock(intent_id: str) -> threading.Lock:
    with _intent_locks_guard:
        if intent_id not in _intent_locks:
            _intent_locks[intent_id] = threading.Lock()
        return _intent_locks[intent_id]


def _to_payment_response(tx: Transaction) -> PaymentResponse:
    return PaymentResponse(
        id=tx.id,
        payment_intent_id=tx.payment_intent_id,
        reference_id=tx.reference_id,
        idempotency_key=tx.idempotency_key,
        amount=tx.amount,
        currency=tx.currency,
        status=tx.status.value,
        error_message=tx.error_message,
        scenario_id=tx.scenario_id,
        traffic_source=tx.traffic_source,
        created_at=tx.created_at,
        updated_at=tx.updated_at,
    )


def _lookup_transaction(db: Session, identifier: str) -> Optional[Transaction]:
    tx = db.query(Transaction).filter(
        (Transaction.id == identifier)
        | (Transaction.reference_id == identifier)
        | (Transaction.idempotency_key == identifier)
        | (Transaction.payment_intent_id == identifier)
    ).order_by(Transaction.created_at.desc()).first()

    if not tx:
        rec = db.query(IdempotencyRecord).filter(
            (IdempotencyRecord.idempotency_key == identifier)
            | (IdempotencyRecord.transaction_id == identifier)
        ).first()
        if rec:
            tx = db.query(Transaction).filter(Transaction.id == rec.transaction_id).first()
    return tx


def _log_unsafe_retry(db: Session, tx: Transaction, user_id: Optional[str], traffic_source: str, reason: str):
    unsafe_log = EventLog(
        id=f"evt_{uuid.uuid4().hex[:12]}",
        event_name="unsafe_retry_attempted",
        user_id=user_id or tx.user_id,
        transaction_id=tx.id,
        traffic_source=traffic_source,
        payload=json.dumps({
            "reason": reason,
            "payment_intent_id": tx.payment_intent_id,
            "status": tx.status.value,
        }),
    )
    db.add(unsafe_log)
    db.commit()


@app.get("/health", status_code=status.HTTP_200_OK)
def health_check():
    return {
        "status": "healthy",
        "service": "ResilientPay Sandbox",
        "timestamp": datetime.now(timezone.utc).isoformat(),
    }


@app.get("/api/v1/scenarios", response_model=List[FaultScenarioInfo])
def list_scenarios():
    return [
        FaultScenarioInfo(
            id=key,
            name=val["name"],
            description=val["description"],
            expected_client_behavior=val["expected_behavior"],
        )
        for key, val in SCENARIOS.items()
    ]


@app.post("/api/v1/payments", response_model=PaymentResponse, status_code=status.HTTP_201_CREATED)
def initiate_payment(
    request: PaymentInitiateRequest,
    x_fault_scenario: Optional[str] = Header(None),
    x_scenario_seed: Optional[int] = Header(None),
    db: Session = Depends(get_db),
):
    intent_id = request.payment_intent_id or f"intent_{request.idempotency_key}"
    lock = _get_intent_lock(intent_id)

    with lock:
        # 1. Exact idempotency-key replay check
        existing_record = (
            db.query(IdempotencyRecord)
            .filter(IdempotencyRecord.idempotency_key == request.idempotency_key)
            .first()
        )
        if existing_record:
            existing_tx = (
                db.query(Transaction)
                .filter(Transaction.id == existing_record.transaction_id)
                .first()
            )
            if existing_tx:
                return _to_payment_response(existing_tx)

        # 2. Intent-level safety: prevent duplicate payments even with a NEW idempotency_key
        active_intent_tx = (
            db.query(Transaction)
            .filter(
                Transaction.payment_intent_id == intent_id,
                Transaction.status.in_(list(NON_RETRYABLE_STATUSES)),
            )
            .first()
        )
        if active_intent_tx:
            _log_unsafe_retry(
                db,
                active_intent_tx,
                request.user_id,
                request.traffic_source,
                f"Duplicate initiation with new idempotency_key on {active_intent_tx.status.value} intent",
            )
            raise HTTPException(
                status_code=status.HTTP_409_CONFLICT,
                detail={
                    "error_code": "DUPLICATE_INTENT_BLOCKED",
                    "message": (
                        f"Payment intent {intent_id} already has an active/settled transaction "
                        f"({active_intent_tx.status.value}). Reconcile instead of creating a new payment."
                    ),
                    "transaction_id": active_intent_tx.id,
                    "payment_intent_id": intent_id,
                    "reference_id": active_intent_tx.reference_id,
                },
            )

        # 3. Resolve Fault Scenario
        scenario = request.scenario_id or x_fault_scenario or "normal"
        scenario = FaultEngine.resolve_scenario(scenario, x_scenario_seed)

        # 4. Pre-DB fault (e.g. Request Loss / Disconnection before DB record)
        FaultEngine.apply_pre_db_fault(scenario)

        # 5. Determine Outcome & Persist
        tx_status, error_msg = FaultEngine.determine_transaction_outcome(scenario)

        tx_id = f"tx_{uuid.uuid4().hex[:14]}"
        ref_id = f"ref_{uuid.uuid4().hex[:12]}"
        now = datetime.now(timezone.utc)

        new_tx = Transaction(
            id=tx_id,
            payment_intent_id=intent_id,
            reference_id=ref_id,
            idempotency_key=request.idempotency_key,
            amount=request.amount,
            currency=request.currency,
            status=tx_status,
            scenario_id=scenario,
            error_message=error_msg,
            user_id=request.user_id,
            traffic_source=request.traffic_source,
            created_at=now,
            updated_at=now,
        )
        idempotency_entry = IdempotencyRecord(
            idempotency_key=request.idempotency_key,
            transaction_id=tx_id,
            status_code="201",
            response_body=json.dumps({"id": tx_id, "payment_intent_id": intent_id, "status": tx_status.value}),
        )

        try:
            db.add(new_tx)
            db.add(idempotency_entry)
            db.commit()
            db.refresh(new_tx)
        except IntegrityError:
            db.rollback()
            existing = db.query(Transaction).filter(
                Transaction.idempotency_key == request.idempotency_key
            ).first()
            if existing:
                return _to_payment_response(existing)
            raise HTTPException(
                status_code=status.HTTP_409_CONFLICT,
                detail={"error_code": "CONCURRENT_DUPLICATE_BLOCKED", "message": "Concurrent duplicate request blocked."},
            )

    # 6. Post-DB fault (e.g. Response Loss: Transaction Succeeded in DB, but HTTP returns 504!)
    FaultEngine.apply_post_db_fault(scenario)
    return _to_payment_response(new_tx)


@app.get("/api/v1/payments/{payment_id}", response_model=PaymentResponse)
def get_payment(payment_id: str, db: Session = Depends(get_db)):
    tx = _lookup_transaction(db, payment_id)
    if not tx:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail={"error_code": "TRANSACTION_NOT_FOUND", "message": f"Transaction {payment_id} not found"},
        )
    return _to_payment_response(tx)


@app.post("/api/v1/payments/{payment_id}/reconcile", response_model=ReconcileResponse)
def reconcile_payment(
    payment_id: str,
    request: ReconcileRequest = None,
    db: Session = Depends(get_db),
):
    tx = _lookup_transaction(db, payment_id)
    if not tx:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail={"error_code": "TRANSACTION_NOT_FOUND", "message": f"Transaction {payment_id} not found"},
        )

    lock = _get_intent_lock(tx.payment_intent_id)
    with lock:
        db.refresh(tx)
        if tx.status in (TransactionStatus.PENDING, TransactionStatus.PROCESSING):
            tx.status = TransactionStatus.SUCCESS
            tx.error_message = None
            tx.updated_at = datetime.now(timezone.utc)
            db.commit()
            db.refresh(tx)

        log_event = EventLog(
            id=f"evt_{uuid.uuid4().hex[:12]}",
            event_key=f"reconcile_{tx.id}_{tx.status.value}",
            event_name="payment_reconciled",
            user_id=request.user_id if request else tx.user_id,
            transaction_id=tx.id,
            traffic_source=request.traffic_source if request else tx.traffic_source,
            payload=json.dumps({
                "status": tx.status.value,
                "reference_id": tx.reference_id,
                "payment_intent_id": tx.payment_intent_id,
            }),
        )
        try:
            db.add(log_event)
            db.commit()
        except IntegrityError:
            db.rollback()

    return ReconcileResponse(
        transaction_id=tx.id,
        payment_intent_id=tx.payment_intent_id,
        reference_id=tx.reference_id,
        status=tx.status.value,
        is_settled=tx.status in [TransactionStatus.SUCCESS, TransactionStatus.FAILED, TransactionStatus.CANCELLED],
        reconciled_at=datetime.now(timezone.utc),
        message=f"Transaction reconciled successfully. Verified state: {tx.status.value.upper()}.",
    )


@app.post("/api/v1/payments/{payment_id}/retry", response_model=PaymentResponse)
def retry_payment(
    payment_id: str,
    request: RetryPaymentRequest = None,
    db: Session = Depends(get_db),
):
    tx = _lookup_transaction(db, payment_id)
    if not tx:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail={"error_code": "TRANSACTION_NOT_FOUND", "message": f"Transaction {payment_id} not found"},
        )

    lock = _get_intent_lock(tx.payment_intent_id)
    with lock:
        db.refresh(tx)
        traffic_source = request.traffic_source if request else tx.traffic_source
        user_id = request.user_id if request else tx.user_id

        # Check all transactions for this payment intent
        blocking_tx = (
            db.query(Transaction)
            .filter(
                Transaction.payment_intent_id == tx.payment_intent_id,
                Transaction.status.in_(list(NON_RETRYABLE_STATUSES)),
            )
            .first()
        )
        if blocking_tx:
            _log_unsafe_retry(
                db,
                blocking_tx,
                user_id,
                traffic_source,
                f"Retry attempted on {blocking_tx.status.value.upper()} intent without terminal failure",
            )
            raise HTTPException(
                status_code=status.HTTP_409_CONFLICT,
                detail={
                    "error_code": "UNSAFE_RETRY_BLOCKED",
                    "message": (
                        f"Cannot retry payment intent {tx.payment_intent_id} while transaction is "
                        f"{blocking_tx.status.value.upper()}. Reconcile first."
                    ),
                    "transaction_id": blocking_tx.id,
                    "payment_intent_id": tx.payment_intent_id,
                    "reference_id": blocking_tx.reference_id,
                },
            )

        # Confirmed FAILED or CANCELLED: Safe to retry under the same payment_intent_id
        retry_idem = (request.idempotency_key if request and request.idempotency_key else None) or f"retry_{uuid.uuid4().hex}"
        existing_retry = db.query(Transaction).filter(Transaction.idempotency_key == retry_idem).first()
        if existing_retry:
            return _to_payment_response(existing_retry)

        new_tx_id = f"tx_{uuid.uuid4().hex[:14]}"
        new_ref_id = f"ref_{uuid.uuid4().hex[:12]}"
        now = datetime.now(timezone.utc)
        retry_tx = Transaction(
            id=new_tx_id,
            payment_intent_id=tx.payment_intent_id,
            reference_id=new_ref_id,
            idempotency_key=retry_idem,
            amount=tx.amount,
            currency=tx.currency,
            status=TransactionStatus.SUCCESS,
            scenario_id="normal",
            error_message=None,
            user_id=user_id,
            traffic_source=traffic_source,
            created_at=now,
            updated_at=now,
        )
        idempotency_entry = IdempotencyRecord(
            idempotency_key=retry_idem,
            transaction_id=new_tx_id,
            status_code="201",
            response_body=json.dumps({"id": new_tx_id, "payment_intent_id": tx.payment_intent_id, "status": "success"}),
        )
        db.add(retry_tx)
        db.add(idempotency_entry)
        db.commit()
        db.refresh(retry_tx)
        return _to_payment_response(retry_tx)


@app.post("/api/v1/events", status_code=status.HTTP_201_CREATED)
def record_event(request: EventRecordRequest, db: Session = Depends(get_db)):
    if request.event_key:
        existing = db.query(EventLog).filter(EventLog.event_key == request.event_key).first()
        if existing:
            return {"status": "duplicate_ignored", "event_id": existing.id}

    event = EventLog(
        id=f"evt_{uuid.uuid4().hex[:12]}",
        event_key=request.event_key,
        event_name=request.event_name,
        user_id=request.user_id,
        transaction_id=request.transaction_id,
        traffic_source=request.traffic_source,
        payload=json.dumps(request.payload) if request.payload else None,
        created_at=datetime.now(timezone.utc),
    )
    db.add(event)
    db.commit()
    return {"status": "recorded", "event_id": event.id}


@app.get("/api/v1/analytics/summary", response_model=AnalyticsSummaryResponse)
def get_analytics_summary(
    traffic_source: Optional[str] = Query(default=None, description="Filter by human | synthetic | demo"),
    db: Session = Depends(get_db),
):
    tx_query = db.query(Transaction)
    evt_query = db.query(EventLog)
    if traffic_source:
        tx_query = tx_query.filter(Transaction.traffic_source == traffic_source)
        evt_query = evt_query.filter(EventLog.traffic_source == traffic_source)

    total_tx = tx_query.count()
    success_tx = tx_query.filter(Transaction.status == TransactionStatus.SUCCESS).count()
    pending_tx = tx_query.filter(Transaction.status == TransactionStatus.PENDING).count()
    failed_tx = tx_query.filter(Transaction.status == TransactionStatus.FAILED).count()

    reconciliations = evt_query.filter(EventLog.event_name == "payment_reconciled").count()
    unsafe_retries = evt_query.filter(EventLog.event_name == "unsafe_retry_attempted").count()
    total_events = evt_query.count()

    by_source: Dict[str, Dict[str, int]] = {}
    for src in ("human", "synthetic", "demo"):
        src_tx = db.query(Transaction).filter(Transaction.traffic_source == src)
        src_evt = db.query(EventLog).filter(EventLog.traffic_source == src)
        by_source[src] = {
            "transactions": src_tx.count(),
            "successful": src_tx.filter(Transaction.status == TransactionStatus.SUCCESS).count(),
            "reconciliations": src_evt.filter(EventLog.event_name == "payment_reconciled").count(),
            "unsafe_retries": src_evt.filter(EventLog.event_name == "unsafe_retry_attempted").count(),
        }

    return AnalyticsSummaryResponse(
        total_transactions=total_tx,
        successful_transactions=success_tx,
        pending_transactions=pending_tx,
        failed_transactions=failed_tx,
        total_reconciliations=reconciliations,
        unsafe_retries_blocked=unsafe_retries,
        events_logged=total_events,
        by_traffic_source=by_source,
    )


@app.get("/api/v1/experiments/results")
async def get_experiment_results() -> Dict[str, Any]:
    """
    Returns:
      - simulation_report: latest exported synthetic simulation JSON if available (never fabricated)
      - flagsmith_results: live Flagsmith Experimentation results via protected server-side API key if configured
    """
    report_path = Path(__file__).resolve().parent.parent / "reports" / "latest_simulation.json"
    simulation_report = None
    if report_path.exists():
        try:
            simulation_report = json.loads(report_path.read_text(encoding="utf-8"))
        except Exception as exc:
            simulation_report = {"status": "error", "error": str(exc)}

    api_key = os.environ.get("FLAGSMITH_API_KEY", "").strip()
    env_key = os.environ.get("FLAGSMITH_ENV_KEY", "").strip()
    exp_id = os.environ.get("FLAGSMITH_EXPERIMENT_ID", "").strip()

    if not api_key or not env_key or not exp_id:
        return {
            "simulation_report": simulation_report,
            "flagsmith_results": {
                "status": "unavailable",
                "reason": "FLAGSMITH_API_KEY, FLAGSMITH_ENV_KEY, or FLAGSMITH_EXPERIMENT_ID is not configured on backend.",
            },
        }

    url = f"https://api.flagsmith.com/api/v1/environments/{env_key}/experiments/{exp_id}/results/"
    try:
        async with httpx.AsyncClient(timeout=10.0) as client:
            resp = await client.get(url, headers={"Authorization": f"Api-Key {api_key}"})
            if resp.status_code != 200:
                return {
                    "simulation_report": simulation_report,
                    "flagsmith_results": {
                        "status": "error",
                        "http_status": resp.status_code,
                        "reason": resp.text[:300],
                    },
                }
            data = resp.json()
            results_obj = data.get("results", {})
            return {
                "simulation_report": simulation_report,
                "flagsmith_results": {
                    "status": "available",
                    "experiment_id": exp_id,
                    "as_of": results_obj.get("as_of"),
                    "is_final": results_obj.get("is_final"),
                    "payload": results_obj.get("payload"),
                },
            }
    except Exception as exc:
        return {
            "simulation_report": simulation_report,
            "flagsmith_results": {
                "status": "error",
                "reason": str(exc),
            },
        }
