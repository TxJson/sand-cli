# One parameterised Dockerfile for every supported distro.
# Built by ./sandlada with: --build-arg BASE_IMAGE=<image> --build-arg OS=<ubuntu|debian|fedora|arch>
ARG BASE_IMAGE=ubuntu:26.04
FROM ${BASE_IMAGE}

ARG OS=ubuntu
ARG USER_UID=1000
ARG USER_GID=1000

ENV LANG=C.UTF-8 \
    LC_ALL=C.UTF-8 \
    TZ=UTC \
    SANDLADA_OS=${OS}

COPY build/ /opt/sandlada/build/
RUN /opt/sandlada/build/packages.sh "${OS}"
RUN /opt/sandlada/build/tools.sh
COPY rootfs/ /
RUN /opt/sandlada/build/user.sh "${USER_UID}" "${USER_GID}"

ENV ZELLIJ_CONFIG_DIR=/etc/sandlada/zellij \
    MISE_YES=1 \
    PATH=/home/dev/.local/bin:/home/dev/.local/share/mise/shims:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin \
    SHELL=/bin/bash

USER dev
WORKDIR /home/dev/work
CMD ["sleep", "infinity"]
