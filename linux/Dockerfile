# What it takes to build Kiln for both kinds of Linux computer, on either.
FROM ubuntu:24.04
ARG TARGETARCH
RUN apt-get update && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
    ca-certificates curl git clang lld libvulkan-dev libgtk-4-dev libadwaita-1-dev \
    $([ "$TARGETARCH" = arm64 ] && echo gcc-x86-64-linux-gnu libc6-dev-amd64-cross || echo gcc-aarch64-linux-gnu libc6-dev-arm64-cross)
RUN set -e; v=0.0.20; \
    case "$TARGETARCH" in \
      arm64) a=arm64 other=x86_64 sum=0a743a752bc9577bb88f3b4a73ca159025f5397d893754c868adaec1799b280c ;; \
      *) a=x86_64 other=aarch64 sum=84c56ebaf9043debfb346ecb1e1463bfe58f95ad533884f2b26b890d7d7d91c7 ;; \
    esac; \
    curl -fsSL -o /blood.tar.gz https://github.com/anomalyco/blood/releases/download/v$v/blood-$v-linux-$a.tar.gz; \
    echo "$sum  /blood.tar.gz" | sha256sum -c; \
    mkdir /blood; tar xzf /blood.tar.gz -C /blood; \
    mkdir -p /usr/$other-linux-gnu/include; \
    cp -r /usr/include/vulkan /usr/include/vk_video /usr/$other-linux-gnu/include/
ENV PATH=/blood:$PATH
