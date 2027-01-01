ARG BASE=ghcr.io/eclipse-score/devcontainer:v1.16.0@sha256:d35b115dd8f4437527ac06579383df79d8c28483cbf475a92b4487ac1aee1e25
FROM ${BASE}

RUN apt-get update && apt-get install -y --no-install-recommends \
  git python3 python3-setuptools build-essential clang lld cmake ninja-build ccache \
  autoconf automake libtool pkg-config bison flex texinfo time bc tzdata \
  libglib2.0-dev libpixman-1-dev libarchive-dev libarchive-tools libbz2-dev \
  libattr1-dev libcap-ng-dev libexpat1-dev libgmp-dev libssl-dev \
  libxml2-dev liblzma-dev libzstd-dev zlib1g-dev \
  device-tree-compiler samba mercurial rsync cpio \
  && rm -rf /var/lib/apt/lists/*
