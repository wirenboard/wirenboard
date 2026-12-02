FROM debian:trixie-slim
ARG WBDEV_DEBIAN_MIRROR=""
ARG WBDEV_PYPI_INDEX_URL=""
LABEL org.opencontainers.image.authors="info@wirenboard.com"
LABEL org.opencontainers.image.vendor="Wiren Board team"

ENV DEBIAN_FRONTEND noninteractive
ENV PIP_BREAK_SYSTEM_PACKAGES 1

RUN if [ -n "$WBDEV_DEBIAN_MIRROR" ]; then \
        sed -i "s#http://deb.debian.org#${WBDEV_DEBIAN_MIRROR%/}#" /etc/apt/sources.list.d/debian.sources && \
        echo "Acquire { https::Verify-Peer false }" > /etc/apt/apt.conf.d/99verify-peer.conf; \
    fi && \
    sed -i 's#^Suites: trixie trixie-updates$#& trixie-backports#' /etc/apt/sources.list.d/debian.sources && \
    apt update && apt install -y curl wget gnupg && \
    echo 'APT::Key::gpgvcommand "/usr/bin/gpgv";' > /etc/apt/apt.conf.d/99use-gpgv && \
    curl -fsSL https://deb.wirenboard.com/wirenboard-keyring.gpg > \
       /usr/share/keyrings/contactless-keyring.gpg && \
    echo "deb [arch=amd64 signed-by=/usr/share/keyrings/contactless-keyring.gpg] http://deb.wirenboard.com/dev-tools stable main" > \
       /etc/apt/sources.list.d/wirenboard-dev-tools.list && \
    apt-get install -y --allow-unauthenticated gnupg1 ca-certificates && \
    # TODO: add llvm dependencies to our own repository \
    curl -fsSL https://apt.llvm.org/llvm-snapshot.gpg.key | gpg --dearmor -o /usr/share/keyrings/apt.llvm.org.gpg && \
    echo "deb [arch=amd64 signed-by=/usr/share/keyrings/apt.llvm.org.gpg] http://apt.llvm.org/trixie/ llvm-toolchain-trixie-22 main" > \
       /etc/apt/sources.list.d/llvm-trixie-22.list && \
    apt update && \
    apt install -y --force-yes git gpg debootstrap build-essential pkg-config debhelper \
       nodejs bash-completion nano gcc-arm-linux-gnueabihf gcc-aarch64-linux-gnu sudo locales \
       devscripts python3-virtualenv python3-pip equivs qemu-user-static binfmt-support \
       debian-archive-keyring \
       sbuild kpartx zip device-tree-compiler \
       valgrind cmake bc lzip lzop \
       python3-netaddr python3-pyparsing jq moreutils \
       python3-smbus python3-setuptools bison flex kmod dh-python \
       clang-format-22 clang-tidy-22 lintian ccache \
    # for image building \
    fdisk u-boot-tools-wb fit-aligner cpio \
    # legacy requirement for kernel building \
    rsync \
    # for Jenkins deployments \
    python3-wbci s3cmd \
    # to install fpm later for simple package building \
    ruby-rubygems && gem install --no-document fpm && \
    # for clang-tidy checks
    pip3 install compiledb ${WBDEV_PYPI_INDEX_URL:+-i "$WBDEV_PYPI_INDEX_URL"} && \
    # set as defauls
    update-alternatives --install /usr/bin/clang-format clang-format /usr/bin/clang-format-22 100 && \
    update-alternatives --install /usr/bin/clang-tidy clang-tidy /usr/bin/clang-tidy-22 100 && \
    apt clean

# install common build-dependencies
# TODO: remove it after full migration to sbuild
COPY common-deps.sh /root/
RUN bash -e -c 'source /root/common-deps.sh; \
    apt-get update && \
    apt-get install -y "${KNOWN_BUILD_DEPS[@]}" && \
    apt clean'

# FIXME: we should not install anything with --force-yes

# clang-format was previously installed from LLVM nighly repository,
# but we switched to fixed version 15.0.0-++20220704093357+5f0a054f8954-1~exp1~20220704093409.365
# to avoid unexpected changes in our source code because of new bugs/fixes in llvm.
#
# In order to make it work with wbci scripts (which treat ~exp substring in version
# as a branch version and does not add it to the staging) ~exp was repaced with ~llvmexp
# (manually using dpkg-dev and sed :) ) before uploading to WB dev-tools repo.
#
# It would be nice to update llvm from time to time though.

COPY wbdev_second_half.sh /
COPY build.sh /root/
COPY rootfs /root/rootfs
COPY boards /root/boards
COPY prep.sh /root/
COPY entrypoint.sh /sbin/
COPY chr /usr/local/bin/
RUN chmod +x /root/*.sh /usr/local/bin/chr

RUN mkdir -p /var/cache/ccache && chmod 777 /var/cache/ccache
RUN mkdir -p /var/cache/go && chmod 777 /var/cache/go
COPY schroot/fstab /etc/schroot/sbuild/fstab
COPY schroot/copyfiles /etc/schroot/sbuild/copyfiles
COPY schroot/ccache-setup /usr/local/bin/ccache-setup

RUN echo "en_GB.UTF-8 UTF-8" > /etc/locale.gen
RUN echo "en_US.UTF-8 UTF-8" >> /etc/locale.gen
RUN echo "ru_RU.UTF-8 UTF-8" >> /etc/locale.gen

RUN locale-gen && update-locale
ENV LANG en_US.UTF-8
ENV LANGUAGE en_US:en
ENV LC_ALL en_US.UTF-8

COPY wbdev_profile.sh /etc/profile.d/wbdev_profile.sh

RUN if [ -n "$WBDEV_DEBIAN_MIRROR" ]; then \
        sed -i "s#${WBDEV_DEBIAN_MIRROR%/}#http://deb.debian.org#" /etc/apt/sources.list.d/debian.sources; \
    fi && \
    rm -f /etc/apt/apt.conf.d/99verify-peer.conf

RUN find /var/lib/apt/lists/ -type f -not -path "*/partial" -delete
