# One parameterised Dockerfile for every base image. Built by `sand build` with:
#   --build-arg BASE_IMAGE=<any image> --build-arg FAMILY=<apt|dnf|pacman|apk|byo|...>
#   --build-context families=<dir>   your own family scripts (~/.config/sand/families), may be empty
ARG BASE_IMAGE=ubuntu:26.04
FROM ${BASE_IMAGE}

ARG BASE_IMAGE
ARG FAMILY=apt
ARG USER_UID=1000
ARG USER_GID=1000

ENV LANG=C.UTF-8 \
    LC_ALL=C.UTF-8 \
    TZ=UTC \
    SAND_IMAGE=${BASE_IMAGE} \
    SAND_FAMILY=${FAMILY}

COPY build/ /opt/sand/build/
COPY --from=families . /opt/sand/build/families/
RUN /opt/sand/build/packages.sh "${FAMILY}"
RUN /opt/sand/build/tools.sh
COPY rootfs/ /
RUN /opt/sand/build/user.sh "${USER_UID}" "${USER_GID}"

ENV ZELLIJ_CONFIG_DIR=/etc/sand/zellij \
    MISE_YES=1 \
    PATH=/home/dev/.local/bin:/home/dev/.local/share/mise/shims:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin \
    SHELL=/bin/bash

USER dev
WORKDIR /home/dev/work
CMD ["sleep", "infinity"]
