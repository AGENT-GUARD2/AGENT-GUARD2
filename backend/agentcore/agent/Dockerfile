FROM ghcr.io/astral-sh/uv:0.8.17@sha256:e4644cb5bd56fdc2c5ea3ee0525d9d21eed1603bccd6a21f887a938be7e85be1 AS uv
FROM cgr.dev/chainguard/wolfi-base:latest@sha256:0832f44406b8c9adac5783a829e2cae1daa7a7f32f56e61135f13151995385fc AS python

# Discard the linker's machine-specific cache so identical inputs give the same image.
RUN apk add --no-cache python-3.14=3.14.11_git20261216-r0 \
    && rm -f /var/cache/ldconfig/aux-cache

FROM python AS builder
COPY --from=uv /uv /usr/local/bin/uv
WORKDIR /app
COPY pyproject.toml uv.lock ./
RUN uv sync --locked --no-dev --no-install-project --no-cache --no-python-downloads

FROM python
WORKDIR /app
COPY --from=builder /app/.venv /app/.venv
COPY src/ ./src/

# DOCKER_CONTAINER makes the AgentCore SDK listen on every interface instead of localhost.
ENV PATH="/app/.venv/bin:$PATH" PYTHONUNBUFFERED=1 DOCKER_CONTAINER=1
USER 65532:65532
EXPOSE 8080
HEALTHCHECK --interval=30s --timeout=3s CMD ["python", "-c", "import urllib.request; urllib.request.urlopen('http://127.0.0.1:8080/ping', timeout=2).close()"]
CMD ["opentelemetry-instrument", "python", "src/main.py"]
