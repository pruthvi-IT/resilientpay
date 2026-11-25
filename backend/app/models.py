import enum
from datetime import datetime
from sqlalchemy import Column, String, Float, DateTime, Text, Enum
from .database import Base


class TransactionStatus(str, enum.Enum):
    CREATED = "created"
    PROCESSING = "processing"
    PENDING = "pending"
    SUCCESS = "success"
    FAILED = "failed"
    CANCELLED = "cancelled"


class Transaction(Base):
    __tablename__ = "transactions"

    id = Column(String(64), primary_key=True, index=True)
    reference_id = Column(String(64), unique=True, index=True, nullable=False)
    idempotency_key = Column(String(128), unique=True, index=True, nullable=False)
    amount = Column(Float, nullable=False)
    currency = Column(String(8), default="USD", nullable=False)
    status = Column(Enum(TransactionStatus), default=TransactionStatus.CREATED, nullable=False)
    scenario_id = Column(String(64), nullable=True)
    error_message = Column(Text, nullable=True)
    user_id = Column(String(64), index=True, nullable=True)
    created_at = Column(DateTime, default=datetime.utcnow, nullable=False)
    updated_at = Column(DateTime, default=datetime.utcnow, onupdate=datetime.utcnow, nullable=False)


class IdempotencyRecord(Base):
    __tablename__ = "idempotency_records"

    idempotency_key = Column(String(128), primary_key=True, index=True)
    transaction_id = Column(String(64), nullable=False)
    status_code = Column(String(8), nullable=False)
    response_body = Column(Text, nullable=False)
    created_at = Column(DateTime, default=datetime.utcnow, nullable=False)


class EventLog(Base):
    __tablename__ = "event_logs"

    id = Column(String(64), primary_key=True, index=True)
    event_name = Column(String(64), index=True, nullable=False)
    user_id = Column(String(64), index=True, nullable=True)
    transaction_id = Column(String(64), index=True, nullable=True)
    payload = Column(Text, nullable=True)
    created_at = Column(DateTime, default=datetime.utcnow, nullable=False)
