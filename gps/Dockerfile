# Imagen única para rastreo-gps y worker-gps; el rol lo define WORKER_ROLE.
FROM python:3.12-slim

WORKDIR /app

RUN pip install --no-cache-dir boto3==1.35.90 \
    && useradd --no-create-home --uid 10001 appuser

COPY app.py .

USER appuser
EXPOSE 80

CMD ["python", "app.py"]
