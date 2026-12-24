FROM python:3.15.2-slim-trixie@sha256:08a4c22c92b79ec821a7ad49768480039ee5b7accac3955228e75366e30abc8e

ENV PYTHONDONTWRITEBYTECODE=1 PYTHONUNBUFFERED=1
WORKDIR /app

# The base image lags behind Debian security fixes.
RUN apt-get update \
  && apt-get upgrade --yes \
  && rm -rf /var/lib/apt/lists/*

COPY requirements.txt .
RUN pip install --no-cache-dir --no-compile -r requirements.txt \
  && pip uninstall --yes pip

COPY tracker tracker

USER 10001:10001
EXPOSE 8080
CMD ["uvicorn", "--factory", "tracker.main:create_app", "--host", "0.0.0.0", "--port", "8080", "--no-server-header"]
