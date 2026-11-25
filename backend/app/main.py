import uuid
import json
from datetime import datetime, timezone
from typing import List, Optional
from fastapi import FastAPI, Depends, Header, HTTPException, status
from fastapi.middleware.cors import CORSMiddleware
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

# Auto-create tables on startup
Base.metadata.create_all(bind=engine)

app = FastAPI(
    title="ResilientPay Sandbox API",
    description="Flagsmith Toggle Wars 2026 Track 1: Experiment-Driven Payment Resilience Backend",
    version="1.0.0",
)

app.add_middleware(
    CORSMiddleware,
    allow_origins=["*"],
    allow_credentials=True,
    allow_methods=["*"],
    allow_headers=["*"],
)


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
    # 1. Idempotency Check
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
            return PaymentResponse(
                id=existing_tx.id,
                reference_id=existing_tx.reference_id,
                idempotency_key=existing_tx.idempotency_key,
                amount=existing_tx.amount,
                currency=existing_tx.currency,
                status=existing_tx.status.value,
                error_message=existing_tx.error_message,
                scenario_id=existing_tx.scenario_id,
                created_at=existing_tx.created_at,
                updated_at=existing_tx.updated_at,
            )

    # 2. Resolve Fault Scenario
    scenario = request.scenario_id or x_fault_scenario or "normal"
    scenario = FaultEngine.resolve_scenario(scenario, x_scenario_seed)

    # 3. Pre-DB fault (e.g. Request Loss / Disconnection before DB record)
    FaultEngine.apply_pre_db_fault(scenario)

    # 4. Determine Outcome
    tx_status, error_msg = FaultEngine.determine_transaction_outcome(scenario)

    tx_id = f"tx_{uuid.uuid4().hex[:14]}"
    ref_id = f"ref_{uuid.uuid4().hex[:12]}"

    new_tx = Transaction(
        id=tx_id,
        reference_id=ref_id,
        idempotency_key=request.idempotency_key,
        amount=request.amount,
        currency=request.currency,
        status=tx_status,
        scenario_id=scenario,
        error_message=error_msg,
        user_id=request.user_id,
        created_at=datetime.now(timezone.utc),
        updated_at=datetime.now(timezone.utc),
    )
    db.add(new_tx)

    # Store idempotency record
    idempotency_entry = IdempotencyRecord(
        idempotency_key=request.idempotency_key,
        transaction_id=tx_id,
        status_code="201",
        response_body=json.dumps({"id": tx_id, "status": tx_status.value}),
    )
    db.add(idempotency_entry)
    db.commit()
    db.refresh(new_tx)

    # 5. Post-DB fault (e.g. Response Loss: Transaction Succeeded in DB, but HTTP returns 504!)
    FaultEngine.apply_post_db_fault(scenario)

    return PaymentResponse(
        id=new_tx.id,
        reference_id=new_tx.reference_id,
        idempotency_key=new_tx.idempotency_key,
        amount=new_tx.amount,
        currency=new_tx.currency,
        status=new_tx.status.value,
        error_message=new_tx.error_message,
        scenario_id=new_tx.scenario_id,
        created_at=new_tx.created_at,
        updated_at=new_tx.updated_at,
    )


@app.get("/api/v1/payments/{payment_id}", response_model=PaymentResponse)
def get_payment(payment_id: str, db: Session = Depends(get_db)):
    tx = db.query(Transaction).filter(
        (Transaction.id == payment_id)
        | (Transaction.reference_id == payment_id)
        | (Transaction.idempotency_key == payment_id)
    ).first()
    
    # If not found directly, check if payment_id matches an IdempotencyRecord
    if not tx:
        rec = db.query(IdempotencyRecord).filter(
            (IdempotencyRecord.idempotency_key == payment_id)
            | (IdempotencyRecord.transaction_id == payment_id)
        ).first()
        if rec:
            tx = db.query(Transaction).filter(Transaction.id == rec.transaction_id).first()

    if not tx:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail={"error_code": "TRANSACTION_NOT_FOUND", "message": f"Transaction {payment_id} not found"},
        )
    return PaymentResponse(
        id=tx.id,
        reference_id=tx.reference_id,
        idempotency_key=tx.idempotency_key,
        amount=tx.amount,
        currency=tx.currency,
        status=tx.status.value,
        error_message=tx.error_message,
        scenario_id=tx.scenario_id,
        created_at=tx.created_at,
        updated_at=tx.updated_at,
    )


@app.post("/api/v1/payments/{payment_id}/reconcile", response_model=ReconcileResponse)
def reconcile_payment(
    payment_id: str,
    request: ReconcileRequest = None,
    db: Session = Depends(get_db),
):
    tx = db.query(Transaction).filter(
        (Transaction.id == payment_id)
        | (Transaction.reference_id == payment_id)
        | (Transaction.idempotency_key == payment_id)
    ).first()

    # If not found directly, check if payment_id matches an IdempotencyRecord
    if not tx:
        rec = db.query(IdempotencyRecord).filter(
            (IdempotencyRecord.idempotency_key == payment_id)
            | (IdempotencyRecord.transaction_id == payment_id)
        ).first()
        if rec:
            tx = db.query(Transaction).filter(Transaction.id == rec.transaction_id).first()

    if not tx:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail={"error_code": "TRANSACTION_NOT_FOUND", "message": f"Transaction {payment_id} not found"},
        )

    # If pending, resolve to success
    if tx.status == TransactionStatus.PENDING:
        tx.status = TransactionStatus.SUCCESS
        tx.error_message = None
        tx.updated_at = datetime.now(timezone.utc)
        db.commit()
        db.refresh(tx)

    # Log reconciliation event
    log_event = EventLog(
        id=f"evt_{uuid.uuid4().hex[:12]}",
        event_name="payment_reconciled",
        user_id=request.user_id if request else tx.user_id,
        transaction_id=tx.id,
        payload=json.dumps({"status": tx.status.value, "reference_id": tx.reference_id}),
    )
    db.add(log_event)
    db.commit()

    return ReconcileResponse(
        transaction_id=tx.id,
        reference_id=tx.reference_id,
        status=tx.status.value,
        is_settled=tx.status in [TransactionStatus.SUCCESS, TransactionStatus.FAILED],
        reconciled_at=datetime.now(timezone.utc),
        message=f"Transaction reconciled successfully. Verified state: {tx.status.value.upper()}.",
    )


@app.post("/api/v1/payments/{payment_id}/retry", response_model=PaymentResponse)
def retry_payment(
    payment_id: str,
    request: RetryPaymentRequest = None,
    db: Session = Depends(get_db),
):
    tx = db.query(Transaction).filter(
        (Transaction.id == payment_id) | (Transaction.reference_id == payment_id)
    ).first()
    if not tx:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail={"error_code": "TRANSACTION_NOT_FOUND", "message": f"Transaction {payment_id} not found"},
        )

    # Guardrail Check 1: Succeeded transaction retry blocked
    if tx.status == TransactionStatus.SUCCESS:
        # Log unsafe retry attempt in audit log
        unsafe_log = EventLog(
            id=f"evt_{uuid.uuid4().hex[:12]}",
            event_name="unsafe_retry_attempted",
            user_id=request.user_id if request else tx.user_id,
            transaction_id=tx.id,
            payload=json.dumps({"reason": "Retry attempted on already settled SUCCESS transaction"}),
        )
        db.add(unsafe_log)
        db.commit()

        raise HTTPException(
            status_code=status.HTTP_409_CONFLICT,
            detail={
                "error_code": "UNSAFE_RETRY_BLOCKED",
                "message": "Payment has already succeeded. A retry would cause an illegal duplicate charge.",
                "transaction_id": tx.id,
                "reference_id": tx.reference_id,
            },
        )

    # Guardrail Check 2: Pending transaction retry blocked
    if tx.status == TransactionStatus.PENDING:
        unsafe_log = EventLog(
            id=f"evt_{uuid.uuid4().hex[:12]}",
            event_name="unsafe_retry_attempted",
            user_id=request.user_id if request else tx.user_id,
            transaction_id=tx.id,
            payload=json.dumps({"reason": "Retry attempted on PENDING bank authorization without reconciliation"}),
        )
        db.add(unsafe_log)
        db.commit()

        raise HTTPException(
            status_code=status.HTTP_409_CONFLICT,
            detail={
                "error_code": "UNSAFE_RETRY_BLOCKED",
                "message": "Transaction is currently pending with card network. Reconcile transaction before retrying.",
                "transaction_id": tx.id,
                "reference_id": tx.reference_id,
            },
        )

    # Confirmed FAILED: Safe to retry
    new_tx_id = f"tx_{uuid.uuid4().hex[:14]}"
    new_ref_id = f"ref_{uuid.uuid4().hex[:12]}"
    retry_tx = Transaction(
        id=new_tx_id,
        reference_id=new_ref_id,
        idempotency_key=f"retry_{uuid.uuid4().hex}",
        amount=tx.amount,
        currency=tx.currency,
        status=TransactionStatus.SUCCESS,
        scenario_id="normal",
        error_message=None,
        user_id=request.user_id if request else tx.user_id,
        created_at=datetime.now(timezone.utc),
        updated_at=datetime.now(timezone.utc),
    )
    db.add(retry_tx)
    db.commit()
    db.refresh(retry_tx)

    return PaymentResponse(
        id=retry_tx.id,
        reference_id=retry_tx.reference_id,
        idempotency_key=retry_tx.idempotency_key,
        amount=retry_tx.amount,
        currency=retry_tx.currency,
        status=retry_tx.status.value,
        error_message=None,
        scenario_id="normal",
        created_at=retry_tx.created_at,
        updated_at=retry_tx.updated_at,
    )


@app.post("/api/v1/events", status_code=status.HTTP_201_CREATED)
def record_event(request: EventRecordRequest, db: Session = Depends(get_db)):
    event = EventLog(
        id=f"evt_{uuid.uuid4().hex[:12]}",
        event_name=request.event_name,
        user_id=request.user_id,
        transaction_id=request.transaction_id,
        payload=json.dumps(request.payload) if request.payload else None,
        created_at=datetime.now(timezone.utc),
    )
    db.add(event)
    db.commit()
    return {"status": "recorded", "event_id": event.id}


@app.get("/api/v1/analytics/summary", response_model=AnalyticsSummaryResponse)
def get_analytics_summary(db: Session = Depends(get_db)):
    total = db.query(Transaction).count()
    success = db.query(Transaction).filter(Transaction.status == TransactionStatus.SUCCESS).count()
    pending = db.query(Transaction).filter(Transaction.status == TransactionStatus.PENDING).count()
    failed = db.query(Transaction).filter(Transaction.status == TransactionStatus.FAILED).count()
    reconciliations = db.query(EventLog).filter(EventLog.event_name == "payment_reconciled").count()
    unsafe_retries = db.query(EventLog).filter(EventLog.event_name == "unsafe_retry_attempted").count()
    events_logged = db.query(EventLog).count()

    return AnalyticsSummaryResponse(
        total_transactions=total,
        successful_transactions=success,
        pending_transactions=pending,
        failed_transactions=failed,
        total_reconciliations=reconciliations,
        unsafe_retries_blocked=unsafe_retries,
        events_logged=events_logged,
    )
