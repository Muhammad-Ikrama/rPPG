"""
FastAPI Cloud Backend Entrypoint for rPPG Vital Signs Monitoring System.
"""

from contextlib import asynccontextmanager
from datetime import datetime, timezone
import hashlib
import os
from fastapi import FastAPI, HTTPException
from fastapi.middleware.cors import CORSMiddleware
from fastapi.staticfiles import StaticFiles
from fastapi.responses import FileResponse, HTMLResponse, RedirectResponse

from app.core.config import settings
from app.db.session import init_db
from app.api.auth import router as auth_router
from app.api.subjects import router as subjects_router
from app.api.measurements import router as measurements_router
from app.api.stream import router as stream_router
from app.api.reports import router as reports_router
from app.api.datasets import router as datasets_router
from app.api.dl_models import router as dl_models_router
from app.api.cohort import router as cohort_router
from app.api.sync import router as sync_router


@asynccontextmanager
async def lifespan(app: FastAPI):
    # Startup: Initialize DB tables
    await init_db()
    yield
    # Shutdown logic if any


app = FastAPI(
    title=settings.PROJECT_NAME,
    version=settings.VERSION,
    description=(
        "Cloud-connected biomedical backend for non-contact vital sign monitoring "
        "via facial video and Remote Photoplethysmography (rPPG). "
        "Supports Heart Rate (HR), Respiratory Rate (RR), SpO2, and Experimental Blood Pressure."
    ),
    lifespan=lifespan,
    docs_url="/docs",
    redoc_url="/redoc",
)

# CORS middleware
app.add_middleware(
    CORSMiddleware,
    allow_origins=settings.CORS_ORIGINS,
    allow_credentials=True,
    allow_methods=["*"],
    allow_headers=["*"],
)

# Mount API Routers
app.include_router(auth_router, prefix=settings.API_V1_PREFIX)
app.include_router(subjects_router, prefix=settings.API_V1_PREFIX)
app.include_router(measurements_router, prefix=settings.API_V1_PREFIX)
app.include_router(stream_router, prefix=settings.API_V1_PREFIX)
app.include_router(reports_router, prefix=settings.API_V1_PREFIX)
app.include_router(datasets_router, prefix=settings.API_V1_PREFIX)
app.include_router(dl_models_router, prefix=settings.API_V1_PREFIX)
app.include_router(cohort_router, prefix=settings.API_V1_PREFIX)
app.include_router(sync_router, prefix=settings.API_V1_PREFIX)

# Healthcheck
@app.get("/health", tags=["Health"])
async def health_check():
    db_status = "connected"
    try:
        from app.db.session import engine
        from sqlalchemy import text
        async with engine.connect() as conn:
            await conn.execute(text("SELECT 1"))
    except Exception as exc:
        db_status = f"unhealthy: {exc}"

    storage_writable = os.access(settings.STORAGE_DIR, os.W_OK)
    status_str = "HEALTHY" if db_status == "connected" and storage_writable else "DEGRADED"

    return {
        "status": status_str,
        "database": db_status,
        "storage_writable": storage_writable,
        "service": settings.PROJECT_NAME,
        "version": settings.VERSION,
        "environment": settings.ENVIRONMENT,
        "engine": "POS (Wang et al. 2017)",
    }


def _resolve_apk_path() -> str:
    candidates = [
        os.path.abspath(os.path.join(os.path.dirname(__file__), "..", "..", "rppg-mobile-release.apk")),
        os.path.abspath(os.path.join(os.path.dirname(__file__), "..", "..", "mobile", "build", "app", "outputs", "flutter-apk", "app-release.apk")),
    ]
    for p in candidates:
        if os.path.exists(p):
            return p
    return ""


@app.get("/download/info", tags=["Downloads"])
async def download_apk_info():
    """Returns release metadata for the latest approved Android APK."""
    apk_path = _resolve_apk_path()
    if not apk_path:
        return {
            "app_name": settings.PROJECT_NAME,
            "version": settings.VERSION,
            "apk_available": False,
            "min_android_sdk": 21,
            "download_url": "/download/apk",
        }
    stat = os.stat(apk_path)
    sha256_hash = hashlib.sha256()
    with open(apk_path, "rb") as f:
        for block in iter(lambda: f.read(65536), b""):
            sha256_hash.update(block)
    return {
        "app_name": settings.PROJECT_NAME,
        "version": settings.VERSION,
        "apk_available": True,
        "filename": "rppg-mobile-release.apk",
        "size_bytes": stat.st_size,
        "size_mb": round(stat.st_size / (1024 * 1024), 2),
        "sha256": sha256_hash.hexdigest(),
        "released_at": datetime.fromtimestamp(stat.st_mtime, tz=timezone.utc).isoformat(),
        "min_android_sdk": 21,
        "target_android_sdk": 35,
        "download_url": "/download/apk",
    }


@app.get("/download", response_class=HTMLResponse, tags=["Downloads"])
@app.get("/distribution", response_class=HTMLResponse, tags=["Downloads"])
async def apk_distribution_portal():
    """Shareable Researcher APK Distribution & Installation Portal."""
    info = await download_apk_info()
    avail = info.get("apk_available", False)
    size_str = f"{info.get('size_mb', 0)} MB ({info.get('size_bytes', 0):,} bytes)" if avail else "Build not found on server"
    sha_str = info.get("sha256", "N/A")
    released_str = info.get("released_at", "N/A")
    html = f"""<!DOCTYPE html>
<html lang="en">
<head>
  <meta charset="UTF-8" />
  <meta name="viewport" content="width=device-width, initial-scale=1.0" />
  <title>{settings.PROJECT_NAME} — Android APK Distribution</title>
  <style>
    body {{
      margin: 0; font-family: -apple-system, BlinkMacSystemFont, 'Segoe UI', Roboto, sans-serif;
      background: #0B192C; color: #FFFFFF; line-height: 1.6;
    }}
    .container {{ max-width: 760px; margin: 32px auto; padding: 0 20px; }}
    .card {{
      background: #132238; border: 1px solid rgba(0, 173, 181, 0.35);
      border-radius: 14px; padding: 24px; margin-bottom: 20px;
    }}
    h1 {{ margin-top: 0; font-size: 24px; color: #FFFFFF; }}
    h2 {{ font-size: 18px; color: #00ADB5; margin-top: 0; }}
    .badge {{
      display: inline-block; background: rgba(0, 173, 181, 0.18); color: #00ADB5;
      padding: 4px 12px; border-radius: 999px; font-size: 12px; font-weight: 700;
    }}
    .btn {{
      display: inline-block; background: #00ADB5; color: #0B192C; font-weight: 700;
      text-decoration: none; padding: 14px 28px; border-radius: 10px; margin-top: 12px;
      font-size: 16px;
    }}
    .meta {{ font-size: 13px; color: #94A3B8; word-break: break-all; }}
    ol li {{ margin-bottom: 8px; color: #E2E8F0; }}
    .notice {{
      background: rgba(245, 158, 11, 0.12); border-left: 4px solid #F59E0B;
      padding: 12px 16px; border-radius: 6px; font-size: 13px; color: #FDE68A;
    }}
  </style>
</head>
<body>
  <div class="container">
    <div class="card">
      <span class="badge">LATEST APPROVED RESEARCH RELEASE • v{settings.VERSION}</span>
      <h1>{settings.PROJECT_NAME}</h1>
      <p>Non-Contact Optical Vital Sign Monitoring (HR, RR, Experimental SpO2 &amp; BP) with Multi-Device Researcher Sync &amp; Privacy-Preserving ROI Recording.</p>
      <p class="meta">
        <strong>Package:</strong> com.fyp.rppg.rppg_mobile &bull;
        <strong>Android Requirement:</strong> Android 5.0+ (API 21 – 35)<br/>
        <strong>File Size:</strong> {size_str}<br/>
        <strong>Release Timestamp:</strong> {released_str}<br/>
        <strong>SHA-256 Checksum:</strong> <code>{sha_str}</code>
      </p>
      <a class="btn" href="/download/apk">&#x2B07; Download Universal Release APK</a>
    </div>

    <div class="card">
      <h2>Step-by-Step Android Installation Guide</h2>
      <div class="notice">
        <strong>Android Security Notice:</strong> Android does not permit silent APK installation through a shared web link. You must explicitly approve the download and any Android security prompts on your device. For large cohorts, Google Play Internal Testing is recommended.
      </div>
      <ol>
        <li>Tap <strong>Download Universal Release APK</strong> above on your Android phone.</li>
        <li>When your browser asks for confirmation, approve downloading <code>rppg-mobile-release.apk</code>.</li>
        <li>Open the downloaded file from your notification bar or <strong>Downloads</strong> app.</li>
        <li>If prompted with <em>"For your security, your phone currently isn't allowed to install unknown apps from this source"</em>, tap <strong>Settings</strong> and toggle <strong>Allow from this source</strong>, then tap <strong>Install</strong>.</li>
        <li>Launch <strong>rPPG Vital Signs Monitor</strong>, grant <strong>Camera</strong> permission when starting a session, and sign in with your researcher account.</li>
      </ol>
    </div>
  </div>
</body>
</html>"""
    return HTMLResponse(content=html)


# Direct APK Download Endpoint
@app.get("/download/apk", tags=["Downloads"])
async def download_apk():
    apk_path = _resolve_apk_path()
    if not apk_path:
        raise HTTPException(status_code=404, detail="APK file not found on server")
    return FileResponse(
        path=apk_path,
        filename="rppg-mobile-release.apk",
        media_type="application/vnd.android.package-archive",
    )

# Mount Web Application Static Files if web directory exists
web_dir = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", "..", "web"))
if os.path.exists(web_dir):
    app.mount("/app", StaticFiles(directory=web_dir, html=True), name="web_app")

    @app.get("/", include_in_schema=False)
    async def root_redirect():
        return RedirectResponse(url="/app/index.html")
else:
    @app.get("/", include_in_schema=False)
    async def root_portal_redirect():
        return RedirectResponse(url="/download")
