"""
Verification Suite for Objectives 1–7:
- APK Distribution Portal (/download, /download/info)
- Simultaneous 3-Device Login (Device A, Device B, Device C) & Synchronized Records
- Cross-User Data Isolation & Duplicate Session/Upload Prevention
- Participant Delete-Request Workflow (DELETE /api/v1/subjects/{id})
- Privacy-Preserving ROI Masking (background_blur & roi_only) with 100% Bit-Exact ROI Pixel & rPPG Signal Preservation
"""

import uuid
import numpy as np
import pytest
import httpx
from sqlalchemy.ext.asyncio import create_async_engine, async_sessionmaker

from app.db.session import Base, get_db
from app.main import app as fastapi_app
from app.rppg.face_roi import FaceROIExtractor
from app.rppg.pos_algorithm import compute_pos_rppg
from app.rppg.hr_estimation import estimate_heart_rate
import app.models  # noqa: F401


@pytest.fixture
def anyio_backend():
    return "asyncio"


@pytest.fixture
async def async_client(tmp_path):
    db_path = tmp_path / "test_objectives.db"
    engine = create_async_engine(f"sqlite+aiosqlite:///{db_path.as_posix()}", future=True)
    async with engine.begin() as conn:
        await conn.run_sync(Base.metadata.create_all)

    TestSessionLocal = async_sessionmaker(bind=engine, expire_on_commit=False)

    async def override_get_db():
        async with TestSessionLocal() as session:
            yield session

    fastapi_app.dependency_overrides[get_db] = override_get_db

    transport = httpx.ASGITransport(app=fastapi_app)
    async with httpx.AsyncClient(transport=transport, base_url="http://test") as client:
        yield client

    fastapi_app.dependency_overrides.clear()
    await engine.dispose()


@pytest.mark.anyio
async def test_apk_distribution_portal_and_metadata(async_client: httpx.AsyncClient):
    info_resp = await async_client.get("/download/info")
    assert info_resp.status_code == 200
    info = info_resp.json()
    assert info["app_name"] == "rPPG Vital Signs Monitoring System"
    assert info["min_android_sdk"] == 21
    assert info["download_url"] == "/download/apk"

    page_resp = await async_client.get("/download")
    assert page_resp.status_code == 200
    html = page_resp.text
    assert "rPPG Vital Signs Monitoring System" in html
    assert "Step-by-Step Android Installation Guide" in html
    assert "Android does not permit silent APK installation" in html
    assert "/download/apk" in html


@pytest.mark.anyio
async def test_three_device_simultaneous_login_cross_user_isolation_and_delete_workflow(
    async_client: httpx.AsyncClient,
):
    email = f"researcher_{uuid.uuid4().hex[:6]}@example.com"
    password = "SecureResearchPassword123!"

    # 1. Register on Device A
    reg_a = await async_client.post(
        "/api/v1/auth/register",
        json={
            "email": email,
            "password": password,
            "full_name": "Lead Researcher",
            "consent_accepted": True,
            "device_id": "device-a",
            "device_name": "Samsung Galaxy S23 (Device A)",
        },
    )
    assert reg_a.status_code in (200, 201)
    tok_a = reg_a.json()["access_token"]
    ref_a = reg_a.json()["refresh_token"]
    headers_a = {"Authorization": f"Bearer {tok_a}"}

    # 2. Login with same account on Device B
    login_b = await async_client.post(
        "/api/v1/auth/login",
        json={
            "email": email,
            "password": password,
            "device_id": "device-b",
            "device_name": "Pixel 8 Pro (Device B)",
        },
    )
    assert login_b.status_code == 200
    tok_b = login_b.json()["access_token"]
    ref_b = login_b.json()["refresh_token"]
    headers_b = {"Authorization": f"Bearer {tok_b}"}

    # 3. Login with same account on Device C
    login_c = await async_client.post(
        "/api/v1/auth/login",
        json={
            "email": email,
            "password": password,
            "device_id": "device-c",
            "device_name": "Xiaomi 13 (Device C)",
        },
    )
    assert login_c.status_code == 200
    tok_c = login_c.json()["access_token"]
    headers_c = {"Authorization": f"Bearer {tok_c}"}

    # Verify all 3 devices are simultaneously active
    devs = await async_client.get("/api/v1/auth/devices", headers=headers_a)
    assert devs.status_code == 200
    active_ids = {d["device_id"] for d in devs.json()}
    assert {"device-a", "device-b", "device-c"}.issubset(active_ids)

    # 4. Device A creates SUBJECT_001 and SESSION_001
    subj_resp = await async_client.post(
        "/api/v1/subjects",
        json={"age": 25, "gender": "Female", "fitzpatrick_skin_type": 3, "consent_signed": True},
        headers=headers_a,
    )
    assert subj_resp.status_code == 201
    subject_code = subj_resp.json()["subject_code"]

    client_session_id = str(uuid.uuid4())
    sess_resp = await async_client.post(
        "/api/v1/measurements/session",
        json={
            "subject_id": subject_code,
            "client_session_id": client_session_id,
            "experimental_condition": "Normal Resting",
            "consent_verified": True,
        },
        headers=headers_a,
    )
    assert sess_resp.status_code == 200
    session_id = sess_resp.json()["session_id"]

    # 5. Device B and Device C both see synchronized subject and session
    hist_b = await async_client.get("/api/v1/measurements/history", headers=headers_b)
    hist_c = await async_client.get("/api/v1/measurements/history", headers=headers_c)
    assert any(s["id"] == session_id for s in hist_b.json()["sessions"])
    assert any(s["id"] == session_id for s in hist_c.json()["sessions"])

    # 6. Another researcher account (Intruder) cannot access Researcher A's subject or session
    reg_intruder = await async_client.post(
        "/api/v1/auth/register",
        json={
            "email": f"other_{uuid.uuid4().hex[:6]}@example.com",
            "password": password,
            "full_name": "Other User",
            "consent_accepted": True,
            "device_id": "device-x",
        },
    )
    headers_intruder = {"Authorization": f"Bearer {reg_intruder.json()['access_token']}"}

    cross_subj = await async_client.get(f"/api/v1/subjects/{subject_code}", headers=headers_intruder)
    assert cross_subj.status_code == 404

    cross_sess = await async_client.get(f"/api/v1/measurements/status/{session_id}", headers=headers_intruder)
    assert cross_sess.status_code == 404

    cross_idemp = await async_client.post(
        "/api/v1/measurements/session",
        json={"client_session_id": client_session_id, "experimental_condition": "Normal Resting"},
        headers=headers_intruder,
    )
    assert cross_idemp.status_code == 403

    # 7. Device B logs out individually; Device A and Device C remain active
    logout_b = await async_client.post(
        "/api/v1/auth/logout",
        json={"refresh_token": ref_b, "device_id": "device-b"},
        headers=headers_b,
    )
    assert logout_b.status_code == 200

    refresh_b_fail = await async_client.post("/api/v1/auth/refresh", json={"refresh_token": ref_b})
    assert refresh_b_fail.status_code == 401

    refresh_a_ok = await async_client.post("/api/v1/auth/refresh", json={"refresh_token": ref_a})
    assert refresh_a_ok.status_code == 200

    # 8. Participant Delete-Request Workflow purges subject and linked sessions
    del_resp = await async_client.delete(f"/api/v1/subjects/{subject_code}", headers=headers_c)
    assert del_resp.status_code == 200
    assert del_resp.json()["deleted"] is True
    assert del_resp.json()["purged_sessions"] == 1


def test_privacy_masking_preserves_exact_roi_pixels_and_rppg_hr():
    """
    Verifies that 'background_blur' and 'roi_only' privacy modes modify/remove
    background surroundings while keeping Forehead, Left Cheek, and Right Cheek
    pixels 100% bit-for-bit identical and preserving exact rPPG HR estimation.
    """
    extractor = FaceROIExtractor()
    fps = 30.0
    num_frames = 300  # 10 seconds at 30 FPS
    target_hr_bpm = 72.0
    freq_hz = target_hr_bpm / 60.0

    h, w = 240, 320
    fh_rect = (110, 50, 100, 30)
    lc_rect = (95, 115, 45, 35)
    rc_rect = (180, 115, 45, 35)
    face_bbox = [80, 35, 160, 160]

    raw_frames = []
    synthetic_diags = []
    raw_rgb_means = []

    for i in range(num_frames):
        t = i / fps
        pulse = 4.0 * np.sin(2.0 * np.pi * freq_hz * t)

        # Create textured background with checkerboard pattern so blur noticeably alters background
        yy, xx = np.indices((h, w))
        bg_pattern = (((xx // 8 + yy // 8) % 2) * 180 + 30).astype(np.uint8)
        frame = np.stack([bg_pattern, bg_pattern, bg_pattern], axis=-1)

        # Populate skin-colored pixels with physiological pulse modulation inside the 3 ROIs
        b_val = int(np.clip(95 + pulse * 0.5, 0, 255))
        g_val = int(np.clip(135 + pulse * 1.5, 0, 255))
        r_val = int(np.clip(185 + pulse * 0.8, 0, 255))

        for rx, ry, rw, rh in (fh_rect, lc_rect, rc_rect):
            frame[ry : ry + rh, rx : rx + rw] = [b_val, g_val, r_val]

        raw_frames.append(frame)
        raw_rgb_means.append([float(r_val), float(g_val), float(b_val)])
        synthetic_diags.append(
            {
                "face_detected": True,
                "rgb_mean": [float(r_val), float(g_val), float(b_val)],
                "bbox": face_bbox,
                "zones": {
                    "forehead": fh_rect,
                    "left_cheek": lc_rect,
                    "right_cheek": rc_rect,
                },
            }
        )

    # Test single-frame bit-exact ROI preservation under background_blur and roi_only
    sample_raw = raw_frames[0]
    sample_diag = synthetic_diags[0]

    blurred_frame, _ = extractor.apply_privacy_mask_to_frame(
        sample_raw, mode="background_blur", blur_ksize=31, frame_diag=sample_diag
    )
    roi_only_frame, _ = extractor.apply_privacy_mask_to_frame(
        sample_raw, mode="roi_only", frame_diag=sample_diag
    )

    # 1. Exterior background (top-left corner 0:25, 0:25) must be blurred / zeroed
    assert not np.array_equal(blurred_frame[0:25, 0:25], sample_raw[0:25, 0:25])
    assert np.all(roi_only_frame[0:25, 0:25] == 0)

    # 2. Every ROI zone (Forehead, Left Cheek, Right Cheek) must be 100% bit-exact identical
    for rx, ry, rw, rh in (fh_rect, lc_rect, rc_rect):
        assert np.array_equal(
            blurred_frame[ry : ry + rh, rx : rx + rw],
            sample_raw[ry : ry + rh, rx : rx + rw],
        )
        assert np.array_equal(
            roi_only_frame[ry : ry + rh, rx : rx + rw],
            sample_raw[ry : ry + rh, rx : rx + rw],
        )

    # 3. Extract RGB trace from ROI pixels of blurred & roi_only sequences and verify 0.0 BPM HR drift
    blurred_frames = extractor.apply_privacy_to_frames(
        raw_frames, mode="background_blur", blur_ksize=21, diagnostics=synthetic_diags
    )

    def _extract_roi_rgb_trace(seq):
        traces = []
        for f in seq:
            vals = []
            for rx, ry, rw, rh in (fh_rect, lc_rect, rc_rect):
                patch = f[ry : ry + rh, rx : rx + rw]
                # BGR -> RGB mean
                vals.append([float(np.mean(patch[:, :, 2])), float(np.mean(patch[:, :, 1])), float(np.mean(patch[:, :, 0]))])
            traces.append(np.mean(vals, axis=0))
        return np.array(traces, dtype=np.float64)

    rgb_raw = _extract_roi_rgb_trace(raw_frames)
    rgb_priv = _extract_roi_rgb_trace(blurred_frames)
    assert np.allclose(rgb_raw, rgb_priv, atol=1e-12)

    filt_raw, _, _ = compute_pos_rppg(rgb_raw, fps=fps)
    filt_priv, _, _ = compute_pos_rppg(rgb_priv, fps=fps)

    hr_raw = estimate_heart_rate(filt_raw, fps=fps)["heart_rate_bpm"]
    hr_priv = estimate_heart_rate(filt_priv, fps=fps)["heart_rate_bpm"]

    assert hr_raw == hr_priv
    assert abs(hr_priv - target_hr_bpm) <= 2.0
