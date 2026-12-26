FROM python:3.12-slim AS builder
WORKDIR /build
ENV PYTHONDONTWRITEBYTECODE=1
ENV PYTHONUNBUFFERED=1
COPY requirements.txt .
RUN pip install --no-cache-dir --prefix=/install -r requirements.txt gunicorn

FROM python:3.12-slim AS runtime
WORKDIR /app
ENV PYTHONDONTWRITEBYTECODE=1
ENV PYTHONUNBUFFERED=1
ENV PATH="/install/bin:${PATH}"
RUN apt-get update && apt-get install -y --no-install-recommends curl && rm -rf /var/lib/apt/lists/*
RUN groupadd -r appgroup && useradd -r -g appgroup -u 10001 appuser
COPY --from=builder /install /install
COPY --chown=appuser:appgroup requirements.txt .
COPY --chown=appuser:appgroup app.py .
COPY --chown=appuser:appgroup static ./static
USER appuser
EXPOSE 5000
HEALTHCHECK --interval=10s --timeout=3s --start-period=10s --retries=3 CMD curl -fsS http://127.0.0.1:5000/api/notes >/dev/null || exit 1
CMD ["sh","-c","python -c 'import app; app.init_db()' && exec gunicorn --bind 0.0.0.0:5000 --workers 2 app:app"]
