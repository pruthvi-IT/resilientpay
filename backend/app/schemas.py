from datetime import datetime
from typing import Optional, Dict, Any, List
from pydantic import BaseModel, Field


class PaymentInitiateRequest(BaseModel):
    amount: float = Field(..., gt=0, description="Payment amount")
    currency: str = Field(default="USD", max_length=8)
    idempotency_key: str = Field(..., description="Client-generated unique transaction UUID")
    user_id: Optional[str] = Field(default=None, description="Flagsmith anonymous identity")
    scenario_id: Optional[str] = Field(default=None, description="Optional override fault scenario")


class PaymentResponse(BaseModel):
    id: str
    reference_id: str
    idempotency_key: str
    amount: float
    currency: str
    status: str
    error_message: Optional[str] = None
    scenario_id: Optional[str] = None
    created_at: datetime
    updated_at: datetime


class ReconcileRequest(BaseModel):
    user_id: Optional[str] = None


class ReconcileResponse(BaseModel):
    transaction_id: str
    reference_id: str
    status: str
    is_settled: bool
    reconciled_at: datetime
    message: str


class RetryPaymentRequest(BaseModel):
    user_id: Optional[str] = None


class EventRecordRequest(BaseModel):
    event_name: str
    user_id: Optional[str] = None
    transaction_id: Optional[str] = None
    payload: Optional[Dict[str, Any]] = None


class FaultScenarioInfo(BaseModel):
    id: str
    name: str
    description: str
    expected_client_behavior: str


class AnalyticsSummaryResponse(BaseModel):
    total_transactions: int
    successful_transactions: int
    pending_transactions: int
    failed_transactions: int
    total_reconciliations: int
    unsafe_retries_blocked: int
    events_logged: int
