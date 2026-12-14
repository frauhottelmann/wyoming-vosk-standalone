# syntax=docker/dockerfile:1

ARG WYOMING_VOSK_VERSION=1.5.0

# -----------------------------------------------------------------------------
# Build stage: install wyoming-vosk into a virtualenv
# -----------------------------------------------------------------------------
# Pinned by digest; Dependabot keeps tag and digest up to date
FROM python:3.15-slim-trixie@sha256:08a4c22c92b79ec821a7ad49768480039ee5b7accac3955228e75366e30abc8e AS build

ARG WYOMING_VOSK_VERSION

RUN python3 -m venv /opt/venv
ENV PATH="/opt/venv/bin:${PATH}"

# wyoming-vosk pins rapidfuzz==3.3.1 for its "limited" extra, which has no
# wheels for Python >= 3.13 and would silently fall back to a slow pure-Python
# build. Install wyoming-vosk without its dependencies and pin them here, with
# a current rapidfuzz (same API, wheels for all supported Python versions).
# Keep these in sync with requirements*.txt of the wyoming-vosk release.
RUN --mount=type=cache,target=/root/.cache/pip \
    pip install --no-deps \
        "wyoming-vosk @ https://github.com/rhasspy/wyoming-vosk/archive/refs/tags/v${WYOMING_VOSK_VERSION}.tar.gz" \
    && pip install --only-binary=rapidfuzz,cffi,PyYAML \
        "vosk==0.3.45" \
        "wyoming==1.5.2" \
        "PyYAML>=6,<7" \
        "hassil==1.2.5" \
        "rapidfuzz==3.14.7" \
    && pip check \
    && pip uninstall -y pip

# -----------------------------------------------------------------------------
# Runtime stage
# -----------------------------------------------------------------------------
FROM python:3.15-slim-trixie@sha256:08a4c22c92b79ec821a7ad49768480039ee5b7accac3955228e75366e30abc8e

ARG WYOMING_VOSK_VERSION

# pip is not needed at runtime; its vendored libraries (urllib3, msgpack, ...)
# only add findings to the vulnerability scan
RUN python3 -m pip uninstall -y pip

# Pull in Debian security fixes that are not in the base image yet.
# CI passes the current date as APT_CACHE_BUST so this layer is rebuilt at
# least daily instead of being reused from the build cache indefinitely.
ARG APT_CACHE_BUST=none
RUN echo "apt cache bust: ${APT_CACHE_BUST}" \
    && apt-get update \
    && apt-get upgrade -y \
    && apt-get install -y --no-install-recommends libatomic1 \
    && rm -rf /var/lib/apt/lists/*

RUN groupadd --gid 1000 vosk \
    && useradd --uid 1000 --gid vosk --no-create-home --shell /usr/sbin/nologin vosk \
    && mkdir -p /data /share/vosk/models /share/vosk/sentences \
    && chown -R vosk:vosk /data /share/vosk

COPY --from=build /opt/venv /opt/venv
COPY --chmod=755 start.sh download_model.py healthcheck.py /

ENV PATH="/opt/venv/bin:${PATH}" \
    PYTHONUNBUFFERED=1 \
    WYOMING_VOSK_VERSION=${WYOMING_VOSK_VERSION}

VOLUME ["/data", "/share/vosk/models", "/share/vosk/sentences"]
EXPOSE 10300

# Python only exits cleanly on SIGINT when running as PID 1
STOPSIGNAL SIGINT

HEALTHCHECK --interval=30s --timeout=5s --start-period=60s --retries=3 \
    CMD ["python3", "/healthcheck.py"]

ENTRYPOINT ["/start.sh"]
