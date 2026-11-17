FROM python:3.12-slim
ENV PYTHONUNBUFFERED=1 PYTHONDONTWRITEBYTECODE=1 PIP_NO_CACHE_DIR=1
RUN useradd -m -u 1000 movx
WORKDIR /app
COPY requirements.txt .
RUN pip install -r requirements.txt
COPY --chown=movx:movx . .
RUN mkdir -p /data/media && chown movx:movx /data/media
USER movx
ENV MOVX_MEDIA_DIR=/data/media
EXPOSE 8000
HEALTHCHECK --interval=30s --timeout=5s --retries=3 CMD python -c "import urllib.request,sys; sys.exit(0 if urllib.request.urlopen('http://127.0.0.1:8000/healthz').status==200 else 1)"
# Apply database migrations, then serve. One worker: the login rate limiter lives in process memory.
CMD ["sh", "-c", "alembic upgrade head && exec uvicorn movx_api.main:app --host 0.0.0.0 --port 8000 --proxy-headers --forwarded-allow-ips='*'"]
