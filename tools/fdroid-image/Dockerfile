# Build image for HoT Sync releases: Flutter 3.41.9 (+ Android SDK) + fdroidserver 2.4.5 from PyPI.
# (Ubuntu 24.04's fdroidserver 2.2.1 ships an androguard that can't parse current AGP APKs: "res1 must be zero".)
FROM ghcr.io/cirruslabs/flutter:3.41.9
RUN apt-get update && apt-get install -y --no-install-recommends python3-pip python3-venv && rm -rf /var/lib/apt/lists/* \
 && python3 -m venv /opt/fdroid && /opt/fdroid/bin/pip install --no-cache-dir fdroidserver==2.4.5 \
 && ln -s /opt/fdroid/bin/fdroid /usr/local/bin/fdroid
