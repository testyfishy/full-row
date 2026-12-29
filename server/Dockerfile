FROM python:3.13-alpine
WORKDIR /srv
RUN apk add --no-cache tzdata
COPY requirements.txt .
RUN pip install --no-cache-dir -r requirements.txt
COPY app app
# Synced folders can hand over files only their owner may read; the server runs as another user.
RUN chmod -R a+rX app && adduser -D -u 1000 library && mkdir -p /data /backups && chown library /data /backups
USER library
EXPOSE 8080
HEALTHCHECK --interval=60s --timeout=5s CMD wget -qO- http://127.0.0.1:8080/api/health || exit 1
CMD ["uvicorn", "app.main:app", "--host", "0.0.0.0", "--port", "8080", "--no-access-log"]
