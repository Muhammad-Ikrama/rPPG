# Cloud Production Deployment & Android Distribution Guide

## 1. Architecture Overview & Multi-Device Operation

In development, mobile clients connecting to `localhost`, `127.0.0.1`, or LAN IPs (`192.168.x.x`) fail when installed on physical Android devices because:
1. `localhost` on Android refers to the **phone's own loopback interface**.
2. LAN IPs require devices to remain on the same private Wi-Fi network and keep a developer laptop continuously running.
3. Researcher field trials require multiple physical devices (Device A, Device B, Device C) to operate independently over cellular data (4G/5G) or remote Wi-Fi networks.

To satisfy undergraduate biomedical research rigor and data protection standards, the system is architected as:
- **Cloud Backend:** FastAPI with async ASGI pipeline, running in a Docker container on Render or Docker-compatible cloud hosts.
- **Persistent Relational Database:** Managed PostgreSQL (`rppg-postgres-db`) storing user credentials, active device refresh tokens, subject demographics, measurement sessions, and vital sign estimates.
- **Persistent Media & Data Disk:** 10GB persistent storage disk mounted at `/app/storage` ensuring raw videos, extracted ROIs, monitor images, generated PDF reports, and models survive container restarts and redeployments.
- **Zero-Secret Client:** Mobile APK binaries contain zero database credentials, zero JWT secrets, and zero Google OAuth credentials.
- **Multi-Device Concurrency:** Distinct `device_id` tracking per device allows simultaneous logins under the same researcher account with independent JWT refresh token rotation.

---

## 2. Render Production Deployment Instructions

### Method 1: Render Blueprint (Recommended — 1-Click Provisioning)

Render Blueprint automatically provisions both the Docker Web Service and the PostgreSQL Database using [`render.yaml`](render.yaml):

1. **Commit and Push to GitHub:**
   Ensure all changes in `d:\BME\FYP` are pushed to your GitHub repository:
   ```bash
   git add .
   git commit -m "feat: prepare production FastAPI backend for Render deployment"
   git push origin main
   ```

2. **Open Render Dashboard:**
   - Navigate to [dashboard.render.com](https://dashboard.render.com).
   - Click **New +** in the top navigation bar and select **Blueprint**.
   - Connect your GitHub repository (`Muhammad-Ikrama/rPPG`).
   - Render detects `render.yaml` and displays the Blueprint resource plan:
     - **Web Service:** `rppg-vital-signs-backend` (Docker runtime, Starter plan)
     - **Database:** `rppg-postgres-db` (PostgreSQL 16, Basic 256MB plan)
     - **Persistent Disk:** `rppg-media-storage` (10 GB mounted at `/app/storage`)
   - Click **Apply**.

3. **Wait for Build & Initialization:**
   Render will:
   - Build the Docker container via [`backend/Dockerfile`](backend/Dockerfile).
   - Install system OpenCV/FFmpeg libraries and Python dependencies via `uv`.
   - Provision the PostgreSQL database and link `DATABASE_URL`.
   - Mount the persistent disk at `/app/storage`.
   - Automatically generate a cryptographically strong 32-character `JWT_SECRET_KEY`.
   - Start Uvicorn: `uvicorn app.main:app --host 0.0.0.0 --port ${PORT} --proxy-headers --forwarded-allow-ips='*'`.
   - Execute `init_db()`, creating all 7 required database tables automatically.
   - Run the health check at `/health`.

---

### Method 2: Manual Web Service & PostgreSQL Provisioning

If you prefer configuring resources manually in the Render dashboard:

1. **Create PostgreSQL Database:**
   - In Render Dashboard, click **New + -> PostgreSQL**.
   - Name: `rppg-postgres-db`.
   - Database: `rppg_db`.
   - User: `rppg_user`.
   - Region: Select nearest region (e.g., `Oregon (US West)` or `Frankfurt (EU Central)`).
   - Click **Create Database**.
   - Once provisioned, copy the **Internal Database URL** (e.g. `postgres://rppg_user:password@dpg-xxx-a/rppg_db`).

2. **Create Web Service:**
   - Click **New + -> Web Service**.
   - Connect repository `Muhammad-Ikrama/rPPG`.
   - **Runtime:** `Docker`.
   - **Dockerfile Path:** `./backend/Dockerfile`.
   - **Docker Context:** `./backend`.
   - **Health Check Path:** `/health`.

3. **Attach Persistent Disk:**
   - Under **Disks**, click **Add Disk**.
   - Name: `rppg-media-storage`.
   - Mount Path: `/app/storage`.
   - Size: `10 GB`.

4. **Add Environment Variables:**
   Add the variables detailed in Section 3 below.

---

## 3. Required & Optional Environment Variables

| Variable Name | Required | Default Value | Purpose & Example |
| :--- | :---: | :--- | :--- |
| `ENVIRONMENT` | **Yes** | `development` | Set to `production` in Render. Enforces strict JWT key validation. |
| `DATABASE_URL` | **Yes** | Auto-injected or SQLite | Render PostgreSQL URL (`postgresql+asyncpg://...` or `postgres://...`). Engine normalizes dialect and SSL mode automatically. |
| `JWT_SECRET_KEY` | **Yes** | Dev fallback (rejected in prod) | 64+ char random hexadecimal secret for signing JWT tokens. Auto-generated by Render Blueprint (`generateValue: true`). |
| `ACCESS_TOKEN_EXPIRE_MINUTES` | No | `60` | JWT access token lifespan in minutes. |
| `REFRESH_TOKEN_EXPIRE_DAYS` | No | `30` | Refresh token lifespan in days before re-authentication is required. |
| `STORAGE_DIR` | No | `/app/storage/videos` | Target directory on persistent disk for privacy-masked face videos. |
| `MONITOR_IMAGES_DIR` | No | `/app/storage/monitor_images` | Target directory on persistent disk for patient monitor reference photos. |
| `REPORTS_DIR` | No | `/app/storage/reports` | Target directory on persistent disk for generated biomedical validation PDFs. |
| `EXPERIMENTS_DIR` | No | `/app/storage/experiments` | Target directory on persistent disk for training logs and metric curves. |
| `CHECKPOINTS_DIR` | No | `/app/storage/checkpoints` | Target directory on persistent disk for deep learning model weights. |
| `MODELS_CACHE_DIR` | No | `/app/storage/models` | Cache directory on persistent disk for downloaded neural network models. |
| `CORS_ORIGINS_LIST` | No | `*` | Comma-separated list of allowed origins. Defaults to `*` for mobile and dashboard access. |
| `PUBLIC_BASE_URL` | No | Empty | Public HTTPS domain (e.g. `https://rppg-vital-signs.onrender.com`). Used for OAuth callbacks and share links. |
| `GOOGLE_CLIENT_ID` | Optional | Empty | Server-side Google Cloud OAuth Client ID for automated Drive/Sheets sync. |
| `GOOGLE_CLIENT_SECRET` | Optional | Empty | Server-side Google Cloud OAuth Client Secret. Never exposed to mobile APK. |
| `GOOGLE_TOKEN_FILE` | Optional | `/app/storage/secrets/google_oauth_token.json` | Path on persistent disk where authorized Google tokens are stored. |
| `GOOGLE_DRIVE_ROOT_FOLDER` | Optional | `RPPG_FYP` | Root folder name in Google Drive for dataset exports. |
| `GOOGLE_SHEETS_SPREADSHEET_ID`| Optional | Empty | Master validation spreadsheet ID for cohort metric rows. |

---

## 4. Production Database Configuration & Schema Migrations

### Dialect Normalization & SSL Handling
Render provides connection strings with prefix `postgres://` or `postgresql://` and often appends `?sslmode=require`.
- Python's SQLAlchemy async engine requires `postgresql+asyncpg://`.
- `asyncpg` does not recognize `sslmode=require` as a query parameter (which throws `TypeError: connect() got an unexpected keyword argument 'sslmode'`).
- The backend's `session.py` automatically normalizes:
  1. `postgres://` -> `postgresql+asyncpg://`
  2. `sslmode=require` -> `ssl=require`
- Connection pool resilience:
  - `pool_pre_ping=True`: Verifies that database connections are alive before handing them to requests, avoiding stale connection drops.
  - `pool_recycle=300`: Periodically recycles connections every 5 minutes.
  - `pool_size=10`, `max_overflow=20`: Handles concurrent multi-device spikes.

### Schema Initialization & Data Safety
- On startup, `init_db()` executes `Base.metadata.create_all` safely.
- All 7 relational tables are created idempotently:
  1. `users` (researcher accounts, bcrypt passwords, consent flags)
  2. `refresh_tokens` (hashed tokens, device IDs, expiration, revocation status)
  3. `subjects` (anonymized participant codes, age, gender, Fitzpatrick skin type)
  4. `measurement_sessions` (conditions, SQI scores, timestamps, Drive status)
  5. `vital_sign_estimates` (HR, RR, SpO2, BP estimates with confidence)
  6. `cohort_participants` (cohort management)
  7. `paired_recordings` (gold-standard reference data)
- **Zero Data Loss Guarantee:** Existing records and tables are never dropped or truncated during startup or redeployment.

---

## 5. Storage Persistence & File Retention

Render web containers have ephemeral root filesystems. Without a persistent disk, files saved to `/app` are erased on every deploy or restart.
- In `render.yaml`, a persistent disk is mounted at `/app/storage` (10 GB).
- All research media paths are anchored to this disk:
  - `/app/storage/videos/`
  - `/app/storage/monitor_images/`
  - `/app/storage/reports/`
  - `/app/storage/secrets/`
- When the container redeploys, previously uploaded videos and reports remain intact and accessible to researchers across all logged-in devices.

---

## 6. Verification Endpoint (Health Check)

Once deployed, the backend exposes:
```
GET https://<YOUR_RENDER_SERVICE_NAME>.onrender.com/health
```

Expected JSON response:
```json
{
  "status": "HEALTHY",
  "database": "connected",
  "storage_writable": true,
  "service": "rPPG Vital Signs Monitoring System",
  "version": "1.1.0",
  "environment": "production",
  "engine": "POS (Wang et al. 2017)"
}
```

---

## 7. Rebuilding Flutter Release APK with Production Cloud URL

Once your live Render URL is ready (e.g. `https://rppg-vital-signs.onrender.com`):

### PowerShell Rebuild Command:
```powershell
cd mobile
flutter build apk --release --no-tree-shake-icons --android-skip-build-dependency-validation `
  --dart-define=RPPG_ENV=production `
  --dart-define=RPPG_API_URL=https://<YOUR_RENDER_SERVICE_NAME>.onrender.com
```

### Resulting Binary:
The compiled universal release APK will be located at:
`mobile/build/app/outputs/flutter-apk/app-release.apk` (and copied to repository root as `rppg-mobile-release.apk`).

### Server APK Distribution Portal:
When deployed, researchers can download the latest APK directly from the server:
- Portal Web Page: `https://<YOUR_RENDER_SERVICE_NAME>.onrender.com/download`
- Release Info API: `https://<YOUR_RENDER_SERVICE_NAME>.onrender.com/download/info`
- Direct APK Stream: `https://<YOUR_RENDER_SERVICE_NAME>.onrender.com/download/apk`

---

## 8. Production Verification Checklist

1. [ ] **Cloud Backend Live:** Access `https://<YOUR_RENDER_SERVICE_NAME>.onrender.com/health` in browser or curl. Verify `"status": "HEALTHY"` and `"database": "connected"`.
2. [ ] **Swagger Documentation:** Access `https://<YOUR_RENDER_SERVICE_NAME>.onrender.com/docs` to verify OpenAPI schemas.
3. [ ] **APK Distribution Portal:** Open `https://<YOUR_RENDER_SERVICE_NAME>.onrender.com/download` on mobile browser. Verify APK download link and SHA-256 checksum.
4. [ ] **Device A Authentication:** Install APK on first physical Android device. Register a researcher account or log in. Verify successful token retrieval.
5. [ ] **Device B Authentication:** Install APK on second physical Android device. Log in using the same researcher credentials. Verify Device A is NOT logged out.
6. [ ] **Synchronized Data Recording:** Perform a vital signs measurement on Device A with Channel B monitor photo. Verify measurement appears in the cloud database.
7. [ ] **History Verification:** Open History screen on Device B. Verify that Device A's measurement record is immediately visible and synchronized.
8. [ ] **Persistence Across Redeploy:** Trigger a redeploy or manual restart in Render Dashboard. Recheck `/health` and verify all existing user accounts, sessions, and files are preserved.
