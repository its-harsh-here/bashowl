# A Debian, Ubuntu or Fedora with git, sudo, doas and pkexec, for tests that delete files or need root, and with pyte and ps for the typing tests.
# tests/images.py builds it for --image bashowl-test:NAME and has the list of names. The scratch containers made from it have no network.
ARG BASE=debian:13
FROM $BASE
RUN if command -v apt-get; then \
        apt-get update && doas=$(apt-cache show opendoas >/dev/null 2>&1 && echo opendoas || echo doas) && \
        apt-get install -y --no-install-recommends git sudo $doas pkexec polkitd dbus procps python3-pyte bzip2 unzip xz-utils zip zstd && rm -rf /var/lib/apt/lists/*; \
    else \
        dnf install -y --setopt=install_weak_deps=False git sudo opendoas polkit dbus-daemon procps-ng util-linux diffutils python3-pyte bzip2 unzip xz zip zstd && dnf clean all; \
    fi
# sudo works only for users the system knows, so the person who runs the tests gets a name here.
ARG WHO=1000
RUN getent passwd "$WHO" || useradd --uid "$WHO" tester
RUN echo 'ALL ALL=(ALL:ALL) NOPASSWD: ALL' > /etc/sudoers.d/tests && chmod 440 /etc/sudoers.d/tests
RUN echo 'permit nopass root' > /etc/doas.conf && getent passwd "$WHO" | sed 's/:.*//; s/^/permit nopass /' >> /etc/doas.conf && chmod 400 /etc/doas.conf
RUN for f in /etc/pam.d/su /etc/pam.d/su-l; do [ ! -f $f ] || sed -i '1i auth sufficient pam_permit.so' $f; done
RUN mkdir -p /etc/polkit-1/rules.d && echo 'polkit.addRule(function() { return polkit.Result.YES; });' > /etc/polkit-1/rules.d/00-tests.rules
RUN d=/etc/polkit-1/localauthority/50-local.d; [ ! -d $d ] || printf '%s\n' '[tests]' 'Identity=unix-user:*' 'Action=*' 'ResultAny=yes' 'ResultInactive=yes' 'ResultActive=yes' > $d/tests.pkla
# A user who is in other groups than the person, for sudo -u.
RUN useradd --uid 4321 --groups users --create-home --shell /bin/bash other
