FROM python:3.13.17-slim-trixie@sha256:d98cc29d3266e535dd9da1099688d9cb3ca4753813571e071763d17725460962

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
