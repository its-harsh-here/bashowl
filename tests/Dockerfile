# A Debian, Ubuntu or Fedora with git and sudo, for tests that delete files or need root, and with pyte and ps for the typing tests.
# tests/images.py builds it for --image bashowl-test:NAME and has the list of names. The scratch containers made from it have no network.
ARG BASE=debian:13
FROM $BASE
RUN if command -v apt-get; then \
        apt-get update && apt-get install -y --no-install-recommends git sudo procps python3-pyte bzip2 unzip xz-utils zip zstd && rm -rf /var/lib/apt/lists/*; \
    else \
        dnf install -y --setopt=install_weak_deps=False git sudo procps-ng util-linux diffutils python3-pyte bzip2 unzip xz zip zstd && dnf clean all; \
    fi
# sudo works only for users the system knows, so the person who runs the tests gets a name here.
ARG WHO=1000
RUN getent passwd "$WHO" || useradd --uid "$WHO" tester
RUN echo 'ALL ALL=(ALL:ALL) NOPASSWD: ALL' > /etc/sudoers.d/tests && chmod 440 /etc/sudoers.d/tests
