# Production Dockerfile for rPPG Vital Signs Cloud Backend
FROM python:3.11-slim

# Prevent Python from writing .pyc files and enable unbuffered logging
ENV PYTHONDONTWRITEBYTECODE=1
ENV PYTHONUNBUFFERED=1

WORKDIR /app

# Install system libraries for OpenCV and video decoding
RUN apt-get update && apt-get install -y --no-install-recommends \
    build-essential \
    libgl1 \
    libglib2.0-0 \
    libgomp1 \
    ffmpeg \
    && rm -rf /var/lib/apt/lists/*

# Install uv for fast, reliable package management
COPY --from=ghcr.io/astral-sh/uv:latest /uv /bin/uv

# Copy requirements and install CPU-only PyTorch first (lightweight for cloud CPU containers)
COPY requirements.txt .
RUN uv pip install --system --no-cache torch --index-url https://download.pytorch.org/whl/cpu \
    && uv pip install --system --no-cache -r requirements.txt greenlet email-validator --extra-index-url https://download.pytorch.org/whl/cpu

# Copy backend application source
COPY . .

# Preserve trained unified checkpoints outside any mounted /app/storage volume
RUN mkdir -p /app/bundled_checkpoints storage/videos storage/monitor_images storage/reports storage/experiments storage/checkpoints storage/models storage/secrets \
    && cp -r storage/checkpoints/* /app/bundled_checkpoints/ 2>/dev/null || true

EXPOSE 8000

CMD ["sh", "-c", "uvicorn app.main:app --host 0.0.0.0 --port ${PORT:-8000} --proxy-headers --forwarded-allow-ips='*'"]
