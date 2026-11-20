#!/usr/bin/env bash
# Create the unprivileged 'dev' user (password-less sudo; disabled at runtime via no-new-privileges).
set -euo pipefail
uid="$1"; gid="$2"

# Remove any pre-existing user/group occupying the uid/gid (e.g. 'ubuntu' on Ubuntu images)
if existing="$(getent passwd "$uid" | cut -d: -f1)" && [ -n "$existing" ]; then userdel -r "$existing" 2>/dev/null || userdel "$existing"; fi
if existing="$(getent group "$gid" | cut -d: -f1)" && [ -n "$existing" ]; then groupdel "$existing" 2>/dev/null || true; fi

groupadd -g "$gid" dev
useradd -m -u "$uid" -g "$gid" -s /bin/bash dev
echo 'dev ALL=(ALL) NOPASSWD:ALL' > /etc/sudoers.d/dev
chmod 0440 /etc/sudoers.d/dev

# Seed the home directory (copied into the named volume the first time it is mounted)
install -d -o dev -g dev /home/dev/work /home/dev/.local/bin /home/dev/.config
cp /etc/sandlada/skel/.bashrc /home/dev/.bashrc
cp /etc/sandlada/skel/.bash_profile /home/dev/.bash_profile
chown dev:dev /home/dev/.bashrc /home/dev/.bash_profile

chown -R dev:dev /home/dev
mkdir -p /run/sshd && chmod 0755 /run/sshd   # sshd refuses to start without it on Debian/Ubuntu
chmod 0755 /usr/local/bin/* /opt/sandlada/*.sh
