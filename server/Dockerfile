FROM python:3.12-slim

ENV PYTHONUNBUFFERED=1 PYTHONDONTWRITEBYTECODE=1 PIP_NO_CACHE_DIR=1
WORKDIR /app

COPY requirements.txt ./
RUN pip install --no-cache-dir -r requirements.txt \
    && groupadd --gid 10001 stratum \
    && useradd --uid 10001 --gid stratum --no-create-home --shell /usr/sbin/nologin stratum

COPY --chown=stratum:stratum app.py auth.py schemas.py db.py storage.py ./
RUN mkdir -p /app/data/audio && chown -R stratum:stratum /app/data
USER stratum

EXPOSE 8080
HEALTHCHECK --interval=30s --timeout=5s --start-period=10s --retries=3 \
  CMD python -c "import urllib.request; urllib.request.urlopen('http://127.0.0.1:8080/health', timeout=3)" || exit 1
CMD ["uvicorn", "app:app", "--host", "0.0.0.0", "--port", "8080"]
