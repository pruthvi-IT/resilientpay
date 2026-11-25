import pytest
import httpx
from sqlalchemy import create_engine
from sqlalchemy.orm import sessionmaker
from sqlalchemy.pool import StaticPool

from backend.app.database import Base, get_db
from backend.app.main import app

# In-memory SQLite for pytest with StaticPool so all sessions share the in-memory db
SQLALCHEMY_TEST_DATABASE_URL = "sqlite:///:memory:"

engine = create_engine(
    SQLALCHEMY_TEST_DATABASE_URL,
    connect_args={"check_same_thread": False},
    poolclass=StaticPool,
)
TestingSessionLocal = sessionmaker(autocommit=False, autoflush=False, bind=engine)

Base.metadata.create_all(bind=engine)


def override_get_db():
    db = TestingSessionLocal()
    try:
        yield db
    finally:
        db.close()


app.dependency_overrides[get_db] = override_get_db


@pytest.fixture
def anyio_backend():
    return "asyncio"


@pytest.fixture
async def async_client():
    transport = httpx.ASGITransport(app=app)
    async with httpx.AsyncClient(transport=transport, base_url="http://test") as client:
        yield client


@pytest.mark.anyio
async def test_health_check(async_client):
    res = await async_client.get("/health")
    assert res.status_code == 200
    data = res.json()
    assert data["status"] == "healthy"
    assert data["service"] == "ResilientPay Sandbox"


@pytest.mark.anyio
async def test_list_scenarios(async_client):
    res = await async_client.get("/api/v1/scenarios")
    assert res.status_code == 200
    scenarios = res.json()
    assert len(scenarios) >= 5
    ids = [s["id"] for s in scenarios]
    assert "normal" in ids
    assert "response_loss" in ids
    assert "request_loss" in ids


@pytest.mark.anyio
async def test_payment_initiation_normal(async_client):
    res = await async_client.post(
        "/api/v1/payments",
        json={
            "amount": 25.50,
            "currency": "USD",
            "idempotency_key": "test_idem_normal_1",
            "user_id": "test_user_1",
        },
        headers={"X-Fault-Scenario": "normal"},
    )
    assert res.status_code == 201
    data = res.json()
    assert data["status"] == "success"
    assert data["amount"] == 25.50
    assert data["id"].startswith("tx_")
    assert data["reference_id"].startswith("ref_")


@pytest.mark.anyio
async def test_idempotency_deduplication(async_client):
    # First attempt
    res1 = await async_client.post(
        "/api/v1/payments",
        json={
            "amount": 10.00,
            "currency": "USD",
            "idempotency_key": "test_idem_dedup_1",
            "user_id": "test_user_1",
        },
        headers={"X-Fault-Scenario": "normal"},
    )
    assert res1.status_code == 201
    tx_id_1 = res1.json()["id"]

    # Re-sending with same idempotency key returns exact same transaction
    res2 = await async_client.post(
        "/api/v1/payments",
        json={
            "amount": 10.00,
            "currency": "USD",
            "idempotency_key": "test_idem_dedup_1",
            "user_id": "test_user_1",
        },
        headers={"X-Fault-Scenario": "normal"},
    )
    assert res2.status_code in [200, 201]
    assert res2.json()["id"] == tx_id_1


@pytest.mark.anyio
async def test_request_loss_fault(async_client):
    res = await async_client.post(
        "/api/v1/payments",
        json={
            "amount": 15.00,
            "currency": "USD",
            "idempotency_key": "test_idem_req_loss",
        },
        headers={"X-Fault-Scenario": "request_loss"},
    )
    assert res.status_code == 503
    assert res.json()["detail"]["error_code"] == "REQUEST_LOSS_SIMULATED"


@pytest.mark.anyio
async def test_response_loss_split_brain_scenario(async_client):
    # Client experiences 504 Gateway Timeout
    res = await async_client.post(
        "/api/v1/payments",
        json={
            "amount": 30.00,
            "currency": "USD",
            "idempotency_key": "test_idem_resp_loss_1",
            "user_id": "test_user_split",
        },
        headers={"X-Fault-Scenario": "response_loss"},
    )
    assert res.status_code == 504
    assert res.json()["detail"]["error_code"] == "RESPONSE_LOSS_SIMULATED"

    # But backend has the transaction recorded as SUCCESS!
    # Query with idempotency key via normal call to reconcile:
    re_attempt = await async_client.post(
        "/api/v1/payments",
        json={
            "amount": 30.00,
            "currency": "USD",
            "idempotency_key": "test_idem_resp_loss_1",
            "user_id": "test_user_split",
        },
        headers={"X-Fault-Scenario": "normal"},
    )
    assert re_attempt.status_code in [200, 201]
    tx_data = re_attempt.json()
    assert tx_data["status"] == "success"
    assert tx_data["idempotency_key"] == "test_idem_resp_loss_1"


@pytest.mark.anyio
async def test_unsafe_retry_guardrail_blocked(async_client):
    # 1. Create a successful payment
    res = await async_client.post(
        "/api/v1/payments",
        json={
            "amount": 45.00,
            "currency": "USD",
            "idempotency_key": "test_idem_unsafe_1",
            "user_id": "test_user_guardrail",
        },
        headers={"X-Fault-Scenario": "normal"},
    )
    assert res.status_code == 201
    tx_id = res.json()["id"]

    # 2. Attempt retry on succeeded payment -> MUST BE BLOCKED!
    retry_res = await async_client.post(
        f"/api/v1/payments/{tx_id}/retry",
        json={"user_id": "test_user_guardrail"},
    )
    assert retry_res.status_code == 409
    detail = retry_res.json()["detail"]
    assert detail["error_code"] == "UNSAFE_RETRY_BLOCKED"

    # 3. Verify unsafe_retry_attempted event was recorded
    summary_res = await async_client.get("/api/v1/analytics/summary")
    summary = summary_res.json()
    assert summary["unsafe_retries_blocked"] >= 1


@pytest.mark.anyio
async def test_reconciliation_flow(async_client):
    # Create a pending payment
    res = await async_client.post(
        "/api/v1/payments",
        json={
            "amount": 50.00,
            "currency": "USD",
            "idempotency_key": "test_idem_pending_1",
            "user_id": "test_user_rec",
        },
        headers={"X-Fault-Scenario": "provider_pending"},
    )
    assert res.status_code == 201
    tx_id = res.json()["id"]
    assert res.json()["status"] == "pending"

    # Reconcile pending payment
    rec_res = await async_client.post(
        f"/api/v1/payments/{tx_id}/reconcile",
        json={"user_id": "test_user_rec"},
    )
    assert rec_res.status_code == 200
    data = rec_res.json()
    assert data["status"] == "success"
    assert data["is_settled"] is True
