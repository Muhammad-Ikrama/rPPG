"""
Comprehensive Phase 1 Backend Authentication & Multi-Device Integration Test Suite.

Verifies:
1. Successful registration
2. Duplicate email rejection (including case-insensitive emails)
3. Successful login
4. Incorrect password rejection
5. Invalid email rejection (malformed email & unregistered email)
6. JWT verification & decoding
7. Expired token handling (X-Token-Status: EXPIRED header)
8. Protected endpoint access control
9. Multi-device login & shared backend research record synchronization across Device A and Device B
10. Single-device logout and logout-all behavior
"""

from datetime import timedelta
import pytest
from httpx import AsyncClient, ASGITransport
from sqlalchemy.ext.asyncio import create_async_engine, async_sessionmaker, AsyncSession

from app.main import app as fastapi_app
from app.db.session import Base, get_db
from app.core.security import create_access_token, decode_access_token_detailed
import app.models  # noqa: F401


@pytest.fixture
def anyio_backend():
    return "asyncio"


@pytest.fixture
async def client(tmp_path):
    db_path = tmp_path / "phase1_auth.db"
    engine = create_async_engine(f"sqlite+aiosqlite:///{db_path.as_posix()}", future=True)
    session_factory = async_sessionmaker(bind=engine, class_=AsyncSession, expire_on_commit=False)

    async with engine.begin() as conn:
        await conn.run_sync(Base.metadata.create_all)

    async def override_get_db():
        async with session_factory() as session:
            yield session

    fastapi_app.dependency_overrides[get_db] = override_get_db
    transport = ASGITransport(app=fastapi_app)
    async with AsyncClient(transport=transport, base_url="http://test") as ac:
        yield ac
    fastapi_app.dependency_overrides.clear()
    await engine.dispose()


@pytest.mark.anyio
async def test_registration_and_duplicate_email_rejection(client: AsyncClient):
    payload = {
        "email": "Researcher.One@FYP.edu",
        "password": "StrongPassword123!",
        "full_name": "Dr. Researcher One",
        "consent_accepted": True,
        "device_id": "android-device-a",
        "device_name": "Samsung Galaxy S23",
        "platform": "android",
    }
    resp = await client.post("/api/v1/auth/register", json=payload)
    assert resp.status_code == 200
    body = resp.json()
    assert body["access_token"]
    assert body["refresh_token"]
    assert body["user"]["email"] == "researcher.one@fyp.edu"
    assert body["user"]["full_name"] == "Dr. Researcher One"

    # Case-insensitive duplicate email must be rejected
    dup = await client.post(
        "/api/v1/auth/register",
        json={**payload, "email": "researcher.one@fyp.edu"},
    )
    assert dup.status_code == 400
    assert "already exists" in dup.json()["detail"].lower()


@pytest.mark.anyio
async def test_login_and_credential_validation(client: AsyncClient):
    await client.post(
        "/api/v1/auth/register",
        json={
            "email": "user@fyp.edu",
            "password": "ValidPassword123!",
            "full_name": "QA Researcher",
            "consent_accepted": True,
            "device_id": "dev-1",
        },
    )

    # Successful login
    ok = await client.post(
        "/api/v1/auth/login",
        json={"email": "USER@fyp.edu", "password": "ValidPassword123!", "device_id": "dev-1"},
    )
    assert ok.status_code == 200
    assert ok.json()["access_token"]

    # Incorrect password rejection
    bad_pw = await client.post(
        "/api/v1/auth/login",
        json={"email": "user@fyp.edu", "password": "WrongPassword999", "device_id": "dev-1"},
    )
    assert bad_pw.status_code == 401

    # Invalid / malformed email rejection
    bad_fmt = await client.post(
        "/api/v1/auth/login",
        json={"email": "not-an-email", "password": "ValidPassword123!"},
    )
    assert bad_fmt.status_code == 422

    # Non-existent valid email rejection
    unknown = await client.post(
        "/api/v1/auth/login",
        json={"email": "nonexistent@fyp.edu", "password": "ValidPassword123!"},
    )
    assert unknown.status_code == 401


@pytest.mark.anyio
async def test_jwt_verification_expired_tokens_and_protected_routes(client: AsyncClient):
    # Unauthenticated protected access must fail
    assert (await client.get("/api/v1/auth/me")).status_code == 401
    assert (await client.get("/api/v1/measurements/history")).status_code == 401

    reg = await client.post(
        "/api/v1/auth/register",
        json={
            "email": "jwt_user@fyp.edu",
            "password": "JwtPassword123!",
            "full_name": "JWT Tester",
            "consent_accepted": True,
            "device_id": "dev-jwt",
        },
    )
    token = reg.json()["access_token"]
    user_id = reg.json()["user"]["id"]

    # JWT cryptographic decode verification
    decoded_uid, payload, token_status = decode_access_token_detailed(token)
    assert token_status == "VALID"
    assert decoded_uid == user_id
    assert payload["device_id"] == "dev-jwt"

    # Protected route succeeds with valid token
    me_ok = await client.get("/api/v1/auth/me", headers={"Authorization": f"Bearer {token}"})
    assert me_ok.status_code == 200
    assert me_ok.json()["email"] == "jwt_user@fyp.edu"

    # Expired token returns 401 + X-Token-Status: EXPIRED
    expired_tok = create_access_token(user_id, expires_delta=timedelta(seconds=-10), device_id="dev-jwt")
    me_exp = await client.get("/api/v1/auth/me", headers={"Authorization": f"Bearer {expired_tok}"})
    assert me_exp.status_code == 401
    assert me_exp.headers.get("X-Token-Status") == "EXPIRED"


@pytest.mark.anyio
async def test_multi_device_login_shared_records_and_logout(client: AsyncClient):
    # 1. Register researcher account on Device A
    reg_a = await client.post(
        "/api/v1/auth/register",
        json={
            "email": "shared_researcher@fyp.edu",
            "password": "SharedPassword123!",
            "full_name": "Dr. Multi Device",
            "consent_accepted": True,
            "device_id": "phone-device-A",
            "device_name": "Redmi Note 12",
            "platform": "android",
        },
    )
    assert reg_a.status_code == 200
    tok_a = reg_a.json()

    # 2. Device A creates a measurement session in backend DB
    sess_a = await client.post(
        "/api/v1/measurements/session",
        json={"camera_type": "front_camera", "experimental_condition": "Normal Resting"},
        headers={"Authorization": f"Bearer {tok_a['access_token']}"},
    )
    assert sess_a.status_code == 200
    created_session_id = sess_a.json()["session_id"]

    # 3. Same account logs in on Device B
    login_b = await client.post(
        "/api/v1/auth/login",
        json={
            "email": "shared_researcher@fyp.edu",
            "password": "SharedPassword123!",
            "device_id": "phone-device-B",
            "device_name": "Pixel 7",
            "platform": "android",
        },
    )
    assert login_b.status_code == 200
    tok_b = login_b.json()
    assert tok_b["user"]["id"] == tok_a["user"]["id"]

    # 4. Device B fetches /measurements/history and sees Device A's backend session
    hist_b = await client.get(
        "/api/v1/measurements/history",
        headers={"Authorization": f"Bearer {tok_b['access_token']}"},
    )
    assert hist_b.status_code == 200
    session_ids_b = [s["id"] for s in hist_b.json()["sessions"]]
    assert created_session_id in session_ids_b

    # 5. Logout Device A only — Device B refresh MUST remain active!
    out_a = await client.post(
        "/api/v1/auth/logout",
        headers={"Authorization": f"Bearer {tok_a['access_token']}"},
        json={"refresh_token": tok_a["refresh_token"]},
    )
    assert out_a.status_code == 200
    assert out_a.json()["revoked_sessions"] == 1

    # Device A refresh fails after logout
    ref_a = await client.post(
        "/api/v1/auth/refresh",
        json={"refresh_token": tok_a["refresh_token"], "device_id": "phone-device-A"},
    )
    assert ref_a.status_code == 401

    # Device B refresh succeeds cleanly
    ref_b = await client.post(
        "/api/v1/auth/refresh",
        json={"refresh_token": tok_b["refresh_token"], "device_id": "phone-device-B"},
    )
    assert ref_b.status_code == 200
    new_tok_b = ref_b.json()

    # 6. Logout-all revokes Device B as well
    out_all = await client.post(
        "/api/v1/auth/logout-all",
        headers={"Authorization": f"Bearer {new_tok_b['access_token']}"},
    )
    assert out_all.status_code == 200
    ref_b_after = await client.post(
        "/api/v1/auth/refresh",
        json={"refresh_token": new_tok_b["refresh_token"], "device_id": "phone-device-B"},
    )
    assert ref_b_after.status_code == 401
