#!/bin/bash
set -u -e

cmd=user
root=
shell_cmd=

echo "$DEV_TERM" >/.term
export TERM="$DEV_TERM"

if [ $# -gt 0 ]; then
    cmd="$1"
    shift
fi

case "$cmd" in
    user|chuser|root|chroot)
        if [[ $# -eq 0 ]]; then
            shell_cmd="/bin/bash -l"
        fi
        ;;
esac

DEV_UID="${DEV_UID:-1000}"
DEV_USER="${DEV_USER:-user}"
DEV_GID="${DEV_GID:-$DEV_UID}"
DEV_GROUP="${DEV_GROUP:-$DEV_USER}"
DEB_BUILD_OPTIONS="${DEB_BUILD_OPTIONS:-}"

WBDEV_BUILD_METHOD=${WBDEV_BUILD_METHOD:-}
WBDEV_USE_UNSTABLE_DEPS=${WBDEV_USE_UNSTABLE_DEPS:-""}
WBDEV_CCACHE_DIR=${WBDEV_CCACHE_DIR:-""}
WBDEV_CCACHE_MAX_SIZE=${WBDEV_CCACHE_MAX_SIZE:-"10G"}

WBDEV_TARGET_BOARD=${WBDEV_TARGET_BOARD:-wb6}
WBDEV_TARGET_ARCH=${WBDEV_TARGET_ARCH:-armhf}
WBDEV_INSTALL_DEPS=${WBDEV_INSTALL_DEPS:-no}
WBDEV_TARGET_RELEASE=${WBDEV_TARGET_RELEASE:-"trixie"}
WBDEV_TARGET=${WBDEV_TARGET:-""}
WBDEV_TESTING_SETS=${WBDEV_TESTING_SETS:-""}
WBDEV_DEBIAN_MIRROR=${WBDEV_DEBIAN_MIRROR:-""}
WBDEV_PYPI_INDEX_URL=${WBDEV_PYPI_INDEX_URL:-""}

PYBUILD_TEST_ARGS="${WBDEV_PYBUILD_TEST_ARGS:-}"

QEMU_ARCH=${QEMU_ARCH:-"arm"}

# Parse parameters supplied via env variables
case "$WBDEV_BUILD_METHOD" in
sbuild|qemuchroot)
    ;;
*)
    echo "Warning: sbuild+multiarch will be used. Set WBDEV_BUILD_METHOD=qemuchroot for legacy virtualized build." >&2
    WBDEV_BUILD_METHOD="sbuild"
esac

# current-<arch> targets are (or should be) used by CI (jenkins)

case "$WBDEV_TARGET" in
trixie-armhf|current-armhf)
    WBDEV_TARGET_BOARD="wb6"
    WBDEV_TARGET_ARCH="armhf"
    WBDEV_TARGET_RELEASE="trixie"
    ROOTFS_PKG_CONFIG_PATH="/rootfs/trixie-armhf/usr/lib/arm-linux-gnueabihf/pkgconfig"
    ;;
trixie-arm64|current-arm64|wb8)
    WBDEV_TARGET_BOARD="wb8"
    WBDEV_TARGET_ARCH="arm64"
    WBDEV_TARGET_RELEASE="trixie"
    QEMU_ARCH="aarch64"
    export QEMU_CPU="cortex-a53"
    ROOTFS_PKG_CONFIG_PATH="/rootfs/trixie-arm64/usr/lib/aarch64-linux-gnu/pkgconfig"
    ;;
trixie-host|trixie-amd64|current-host|current-amd64)
    WBDEV_TARGET_BOARD="host"
    WBDEV_TARGET_ARCH="amd64"
    WBDEV_TARGET_RELEASE="trixie"
    ;;
esac

WBDEV_TARGET_REPO_RELEASE=${WBDEV_TARGET_REPO_RELEASE:-"stable"}
WBDEV_TARGET_REPO_PREFIX=${WBDEV_TARGET_REPO_PREFIX:-""}

ROOTFS="/rootfs/${WBDEV_TARGET_RELEASE}-${WBDEV_TARGET_ARCH}"

# apt sources written into the rootfs by write_rootfs_apt_sources
ROOTFS_WB_REPO_LIST=/etc/apt/sources.list.d/wirenboard.list
ROOTFS_TESTING_SETS_LIST=/etc/apt/sources.list.d/wirenboard-testing-sets.list
# Must sort before the rootfs' own wb pins (20wb-release, 40wb-experimental): the first matching pin wins
ROOTFS_WB_REPO_PREF=/etc/apt/preferences.d/05wbdev-target-release

if [ -n "$WBDEV_DEBIAN_MIRROR" ]; then
    sed -i "s#http://deb.debian.org#${WBDEV_DEBIAN_MIRROR%/}#" /etc/apt/sources.list.d/debian.sources
fi
if [ -n "$WBDEV_PYPI_INDEX_URL" ]; then
    printf '[global]\nindex-url = %s\n' "$WBDEV_PYPI_INDEX_URL" >/etc/pip.conf
fi

if [ -n "$WBDEV_CCACHE_DIR" ]; then
    cat <<EOF >/etc/ccache.conf
cache_dir = $WBDEV_CCACHE_DIR
max_size = $WBDEV_CCACHE_MAX_SIZE
compression = true
compression_level = 6
hard_link = false
umask = 000
EOF
    export PATH="/usr/lib/ccache:$PATH"

    if [ -d "$ROOTFS" ]; then
        cp /etc/ccache.conf $ROOTFS/etc/ccache.conf
        cp /usr/local/bin/ccache-setup $ROOTFS/usr/local/bin/ccache-setup
        mkdir -p $ROOTFS/var/cache/ccache && chmod 777 $ROOTFS/var/cache/ccache
    fi
fi

rm -f /.devdir $ROOTFS/.devdir
if [ -n "$DEV_DIR" ]; then
    if [ -n "$shell_cmd" ]; then
        echo "$DEV_DIR" >/.devdir
        if [[ -d "$ROOTFS" ]]; then
            echo "$DEV_DIR" >"$ROOTFS/.devdir"
        fi
    elif ! cd "$DEV_DIR"; then
        echo "WARNING: can't chdir to $DEV_DIR"
    fi
fi

if ! getent group "$DEV_GROUP" >& /dev/null; then
    addgroup --gid "$DEV_GID" "$DEV_GROUP" >& /dev/null
fi

if ! getent passwd "$DEV_USER" >& /dev/null; then
    adduser --uid "$DEV_UID" --gecos "" --gid "$DEV_GID" --disabled-password --no-create-home "$DEV_USER" >& /dev/null
fi

# setup Go environment (for non-login shell cases)
. /etc/profile.d/wbdev_profile.sh

devsudo () {
    # Note: here we use sudo because
    # 1 - current debian su doesn't support --session-command flag
    #     thus causing 'no job control' errors in subshell
    # 2 - su -c causes argument expansion problems with "$@"
    # Also we use 'env' here because without it (i.e. when
    # utilizing sudo's own environment passing mechanism)
    # PATH gets overridden in the subshell
    sudo -E -u "$DEV_USER" env HOME="/home/$DEV_USER" PATH="$PATH" "$@"
}

# We used to enter the foreign-arch rootfs with proot, but proot is unmaintained
# and its syscall table predates syscalls that trixie's toolchain relies on
# (statx, fchmodat2, ...). proot does not translate the path arguments of the
# syscalls it does not know, so apt/dpkg/tar fail inside the rootfs ("Splitting
# up ... into data and signature failed", "double free or corruption",
# "Cannot change mode: No such file or directory"). The container runs
# --privileged, so we use a real chroot instead and let qemu-user emulate the
# foreign binaries via binfmt_misc.
setup_chroot () {
    [ -d "$ROOTFS" ] || die "rootfs $ROOTFS not found"

    # Make qemu available inside the rootfs and register the binfmt handler.
    # Best-effort: on Docker Desktop the host already emulates foreign binaries,
    # and re-registering an existing handler just fails harmlessly.
    cp -f "/usr/bin/qemu-${QEMU_ARCH}-static" "$ROOTFS/usr/bin/" 2>/dev/null || true
    if [ ! -e "/proc/sys/fs/binfmt_misc/qemu-${QEMU_ARCH}" ]; then
        mountpoint -q /proc/sys/fs/binfmt_misc || \
            mount -t binfmt_misc binfmt_misc /proc/sys/fs/binfmt_misc 2>/dev/null || true
        local magic=""
        case "$QEMU_ARCH" in
            arm)     magic='\x7fELF\x01\x01\x01\x00\x00\x00\x00\x00\x00\x00\x00\x00\x02\x00\x28\x00' ;;
            aarch64) magic='\x7fELF\x02\x01\x01\x00\x00\x00\x00\x00\x00\x00\x00\x00\x02\x00\xb7\x00' ;;
        esac
        if [ -n "$magic" ] && [ -w /proc/sys/fs/binfmt_misc/register ]; then
            printf ':qemu-%s:M::%s:\xff\xff\xff\xff\xff\xff\xff\x00\xff\xff\xff\xff\xff\xff\xff\xff\xfe\xff\xff\xff:/usr/bin/qemu-%s-static:F' \
                "$QEMU_ARCH" "$magic" "$QEMU_ARCH" > /proc/sys/fs/binfmt_misc/register 2>/dev/null || true
        fi
    fi

    # Bind-mount the host paths proot used to expose: the kernel filesystems,
    # /tmp, and the developer home which holds the source tree (docker volume).
    local b
    for b in /proc /sys /dev /dev/pts /dev/shm /tmp /run; do
        [ -e "$b" ] || continue
        mkdir -p "$ROOTFS$b"
        mountpoint -q "$ROOTFS$b" || mount --rbind "$b" "$ROOTFS$b" 2>/dev/null || true
    done
    if [ -d "/home/$DEV_USER" ]; then
        mkdir -p "$ROOTFS/home/$DEV_USER"
        mountpoint -q "$ROOTFS/home/$DEV_USER" || \
            mount --rbind "/home/$DEV_USER" "$ROOTFS/home/$DEV_USER" 2>/dev/null || true
    fi
    # Source dir mounted outside the home (e.g. DEV_VOLUME) needs its own bind.
    case "$DEV_DIR" in
        ""|/home/"$DEV_USER"|/home/"$DEV_USER"/*) ;;
        *) if [ -d "$DEV_DIR" ]; then
               mkdir -p "$ROOTFS$DEV_DIR"
               mountpoint -q "$ROOTFS$DEV_DIR" || \
                   mount --rbind "$DEV_DIR" "$ROOTFS$DEV_DIR" 2>/dev/null || true
           fi ;;
    esac
    cp -f /etc/resolv.conf "$ROOTFS/etc/resolv.conf" 2>/dev/null || true
}

# chu: run as the developer user inside the rootfs (was: proot -R via devsudo).
chu () {
    setup_chroot
    chroot --userspec="$DEV_UID:$DEV_GID" "$ROOTFS" /bin/sh -c \
        'HOME="$1"; PATH="$3"; export HOME PATH; cd "$2" 2>/dev/null || cd /; shift 3; exec "$@"' \
        sh "/home/$DEV_USER" "$PWD" "$PATH" $shell_cmd "$@"
}

# chr: run as root inside the rootfs (was: proot -S).
chr () {
    setup_chroot
    chroot "$ROOTFS" /bin/sh -c \
        'cd "$1" 2>/dev/null || cd /; shift; exec "$@"' \
        sh "$PWD" $shell_cmd "$@"
}

die() {
    echo "$@" >&2
    exit 1
}

target_triple() {
    case "$WBDEV_TARGET_ARCH" in
        armhf) echo "arm-linux-gnueabihf" ;;
        arm64) echo "aarch64-linux-gnu" ;;
    esac
}

add_target_to_compiledb() {
    local db="compile_commands.json"
    local triple
    triple=$(target_triple)

    [ -n "$triple" ] || return 0
    [ -f "$db" ] || return 0

    echo "Adding --target=$triple --sysroot=$ROOTFS to $db"
    jq --arg target "--target=$triple" --arg sysroot "--sysroot=$ROOTFS" \
       'map(if has("arguments") then .arguments += [$target, $sysroot]
            else .command += " " + $target + " " + $sysroot end)' \
       "$db" | sponge "$db"
}

wb_repo_path() {
    PLATFORM=$1
    PREFIX=${2:-$WBDEV_TARGET_REPO_PREFIX}

    if [[ -n "${PREFIX}" ]]; then
        echo "${PREFIX}/${PLATFORM}"
    else
        echo "${PLATFORM}"
    fi
}

platform_has_suite() {
    local SUITE=$1
    local PLATFORM=$2

    local URL="http://deb.wirenboard.com/$(wb_repo_path $PLATFORM)/dists/${SUITE}/Release"
    local HTTP_CODE
    echo "Checking $URL..." >&2
    HTTP_CODE=`curl --silent --head --location --output /dev/null --write-out '%{http_code}\n' $URL`
    local CURL_STATUS=$?

    if [[ "$CURL_STATUS" != "0" ]]; then
        die "Failed to retrieve $URL, curl returned $CURL_STATUS"
    fi

    # logic is the following:
    #  - code=404 -> no such suite
    #  - 200<=code<400 -> ok
    #  - else -> failure
    echo "Server returned $HTTP_CODE" >&2
    if [[ $HTTP_CODE -eq 404 ]]; then
        return 1  # no such suite
    elif [[ $HTTP_CODE -ge 200 ]] && [[ $HTTP_CODE -lt 400 ]]; then
        return 0  # suite found
    else
        die "Failed to retrieve $URL, server returned $HTTP_CODE"
    fi
}

has_arch_all() {
    grep -q '^Architecture: all$' debian/control
}

has_arch_any() {
    grep '^Architecture:' debian/control | grep -vq '^Architecture: all$'
}

get_stable_repo_spec() {
    local STABLE_REPO_SPEC=""

    if [ "${WBDEV_TARGET_BOARD}" == "host" ]; then
        # dev-tools is not split by WB releases: it has only the stable suite,
        # so WBDEV_TARGET_REPO_RELEASE (testing, wb-XXXX) does not apply to it
        echo "host target selected, using dev-tools stable repo" >&2
        STABLE_REPO_SPEC="deb http://deb.wirenboard.com/dev-tools stable main"
    else
        local WB_REPO_PLATFORM="${WBDEV_TARGET_BOARD}/${WBDEV_TARGET_RELEASE}"

        if platform_has_suite "${WBDEV_TARGET_REPO_RELEASE}" "${WB_REPO_PLATFORM}"; then
            echo "Platform $WB_REPO_PLATFORM has ${WBDEV_TARGET_REPO_RELEASE} suite, add it to build" >&2
            STABLE_REPO_SPEC="deb [arch=armhf,arm64,amd64] http://deb.wirenboard.com/$(wb_repo_path $WB_REPO_PLATFORM) ${WBDEV_TARGET_REPO_RELEASE} main"
        else
            echo "WARNING: Platform ${WB_REPO_PLATFORM} doesn't have ${WBDEV_TARGET_REPO_RELEASE} suite! (building for pre-production?)" >&2
        fi
    fi

    echo "$STABLE_REPO_SPEC"
}

get_unstable_repo_spec() {
    local UNSTABLE_REPO_SPEC=""
    local WB_REPO_PLATFORM="${WBDEV_TARGET_BOARD}/${WBDEV_TARGET_RELEASE}"

    if [ "${WBDEV_TARGET_BOARD}" != "host" ]; then
        if platform_has_suite unstable $WB_REPO_PLATFORM; then
            echo "Platform ${WB_REPO_PLATFORM} has unstable suite, add it to build" >&2
            UNSTABLE_REPO_SPEC="deb [arch=armhf,amd64,arm64] http://deb.wirenboard.com/$(wb_repo_path $WB_REPO_PLATFORM) unstable main"
        else
            echo "Platform ${WB_REPO_PLATFORM} doesn't have unstable suite" >&2
        fi
    fi

    echo "$UNSTABLE_REPO_SPEC"
}

# Apt line of one testing set: the experimental.<name> suite of the "all" repository.
# Unlike stable and unstable, a missing suite stops the command: the set was asked for by name.
get_testing_set_repo_spec() {
    local name=$1
    local repo_url="http://deb.wirenboard.com/all"

    # The name goes into a URL for curl, which expands {} and [], and into an apt line
    if [[ ! "$name" =~ ^[A-Za-z0-9._-]+$ ]]; then
        die "Testing set '${name}' from WBDEV_TESTING_SETS: only letters, digits, '.', '_' and '-' are allowed"
    fi

    # platform_has_suite prepends WBDEV_TARGET_REPO_PREFIX; the "all" repository has none
    if ! WBDEV_TARGET_REPO_PREFIX="" platform_has_suite "experimental.${name}" all; then
        die "Testing set '${name}' from WBDEV_TESTING_SETS not found: no experimental.${name} suite at ${repo_url}"
    fi
    echo "deb [arch=armhf,amd64,arm64] ${repo_url} experimental.${name} main"
}

# WBDEV_TESTING_SETS="foo, bar" -> an apt line per set; spaces and empty items are skipped
get_testing_sets_repo_specs() {
    local name
    local -a names
    IFS=',' read -ra names <<< "$WBDEV_TESTING_SETS"
    for name in "${names[@]}"; do
        name=${name// /}
        [ -n "$name" ] || continue
        get_testing_set_repo_spec "$name"
    done
}

# apt sources of the rootfs for commands that run apt inside the chroot rather than in sbuild
write_rootfs_apt_sources() {
    local repo_spec
    if [ -n "$WBDEV_USE_UNSTABLE_DEPS" ]; then
        repo_spec=$(get_unstable_repo_spec)
    else
        repo_spec=$(get_stable_repo_spec)
    fi
    if [ -n "$repo_spec" ]; then
        chr sh -c "echo '$repo_spec' > $ROOTFS_WB_REPO_LIST"
    fi

    # The rootfs is built from WB testing with WB packages installed (libwbmqtt1-5 and others),
    # so stable or wb-XXXX may have older versions of them. A -dev package depending on its
    # runtime library by exact version then can't be installed: apt does not downgrade by itself.
    # Pin priority above 1000 lets it downgrade to the target release; testing sets still win.
    if [ -n "$repo_spec" ] && [ -z "$WBDEV_USE_UNSTABLE_DEPS" ] && [ "$WBDEV_TARGET_BOARD" != "host" ]; then
        cat > "${ROOTFS}${ROOTFS_WB_REPO_PREF}" <<EOF
Package: *
Pin: release o=wirenboard, a=experimental.*
Pin-Priority: 1002

Package: *
Pin: release o=wirenboard, a=${WBDEV_TARGET_REPO_RELEASE}
Pin-Priority: 1001
EOF
    fi

    # Nothing to remove when no sets are given: every wbdev call starts from the rootfs in the image
    local testing_sets_specs
    testing_sets_specs=$(get_testing_sets_repo_specs)
    if [ -n "$testing_sets_specs" ]; then
        chr sh -c "echo '$testing_sets_specs' > $ROOTFS_TESTING_SETS_LIST"
    fi
}

sbuild_buildpackage() {
    local ARCH=$1
    shift

    export _DEB_BUILD_OPTIONS=${DEB_BUILD_OPTIONS}
    export _PYBUILD_TEST_ARGS=${PYBUILD_TEST_ARGS}

    local build_profiles=()
    local profile
    for profile in ${DEB_BUILD_PROFILES:-}; do
        if [ "$profile" != "cross" ]; then
            build_profiles+=("$profile")
        fi
    done

    SBUILD_ARGS=(-c "${WBDEV_TARGET_RELEASE}-amd64-sbuild")
    SBUILD_ARGS+=(--bd-uninstallable-explainer="apt")
    if [ -n "$WBDEV_USE_UNSTABLE_DEPS" ]; then
        local unstable_repo_spec=$(get_unstable_repo_spec)
        if [ -n "$unstable_repo_spec" ]; then
            SBUILD_ARGS+=(--extra-repository="$unstable_repo_spec")
        fi
    fi
    local stable_repo_spec=$(get_stable_repo_spec)
    if [ -n "$stable_repo_spec" ]; then
        SBUILD_ARGS+=(--extra-repository="$stable_repo_spec")
    fi
    local testing_sets_specs
    local testing_set_spec
    testing_sets_specs=$(get_testing_sets_repo_specs)
    if [ -n "$testing_sets_specs" ]; then
        while IFS= read -r testing_set_spec; do
            SBUILD_ARGS+=(--extra-repository="$testing_set_spec")
        done <<< "$testing_sets_specs"
    fi
    SBUILD_ARGS+=(--no-apt-upgrade --no-apt-distupgrade)
    SBUILD_ARGS+=(-d "${WBDEV_TARGET_RELEASE}")
    SBUILD_ARGS+=(--no-clean-source)
    SBUILD_ARGS+=("$@")

    if has_arch_all; then
        echo "Build packages for Architecture: all"
        DEB_BUILD_PROFILES="${build_profiles[*]}" \
            sbuild --arch-all --no-arch-any "${SBUILD_ARGS[@]}"
    else
        echo "No Architecture: all packages in this source"
    fi

    if has_arch_any; then
        echo "Build packages for binary architectures"
        if [ "$ARCH" != "$(dpkg --print-architecture)" ]; then
            build_profiles+=("cross")
        fi
        DEB_BUILD_PROFILES="${build_profiles[*]}" \
            sbuild --no-arch-all --arch-any --host="$ARCH" "${SBUILD_ARGS[@]}"
    else
        echo "No binary architecture packages in this source"
    fi
}

print_target_info() {
    echo "Build target: ${WBDEV_TARGET_RELEASE}-${WBDEV_TARGET_ARCH} (board ${WBDEV_TARGET_BOARD})"
    echo "You can change it by setting WBDEV_TARGET variable (e.g. 'trixie-armhf'/'trixie-arm64')"
}

case "$cmd" in
    user)
        if [ -n "$shell_cmd" ]; then
            su - "$DEV_USER"
        else
            devsudo "$@"
        fi
        ;;
    ndeb)
        if [ "$WBDEV_BUILD_METHOD" = "sbuild" ]; then
            echo "WARNING: wbdev ndeb with sbuild is deprecated."
            echo "  To build arch-all package for Wiren Board, use wbdev cdeb instead."
            echo "  To build for dev machine, use wbdev cdeb with WBDEV_TARGET=trixie-host."
            echo ""

            sbuild_buildpackage amd64 "$@"
        else
            if [ "$WBDEV_INSTALL_DEPS" = "yes" ]; then
                apt-get update || apt-get update # workaround for missing apt diff files
                mk-build-deps -ir -t "apt-get --force-yes -y"
            fi
            devsudo dpkg-buildpackage -us -uc "$@"
        fi
        ;;
    gdeb)
        print_target_info
        case "$WBDEV_TARGET_ARCH" in
            armhf)
                devsudo CC=arm-linux-gnueabihf-gcc dpkg-buildpackage -b -aarmhf -us -uc "$@"
                ;;
            arm64)
                devsudo CC=aarch64-linux-gnu-gcc dpkg-buildpackage -b -aarm64 -us -uc "$@"
                ;;
            *)
                echo "Unsupported target arch: $WBDEV_TARGET_ARCH"
                exit 1
                ;;
        esac
        ;;
    hmake)
        if [ "$WBDEV_INSTALL_DEPS" = "yes" ]; then
            apt-get update
            mk-build-deps -ir -t "apt-get --force-yes -y"
        fi
        devsudo make "$@"
        ;;
    root)
        $shell_cmd "$@"
        ;;
    chuser)
        print_target_info
        chu "$@"
        ;;
    make)
        print_target_info
        if [ "$WBDEV_INSTALL_DEPS" = "yes" ]; then
            chr apt-get update
            chr mk-build-deps -ir -t "apt-get --force-yes -y"
        fi
        chu make "$@"
        ;;
    compiledb)
        print_target_info
        write_rootfs_apt_sources
        chr apt-get update
        chr mk-build-deps -ir -t "apt-get --force-yes -y -o Dpkg::Options::=--force-confdef"
        if [ -f CMakeLists.txt ]; then
            chu mkdir -p build; ( cd build && PKG_CONFIG_PATH=$ROOTFS_PKG_CONFIG_PATH cmake -DCMAKE_EXPORT_COMPILE_COMMANDS=ON .. )
            mv build/compile_commands.json compile_commands.json
        elif [ -f Makefile ]; then
            chu make -Bnwk | compiledb -o compile_commands.json
        fi
        add_target_to_compiledb
        $shell_cmd "$@"
        ;;
    cdeb)
        print_target_info
        if [ "$WBDEV_BUILD_METHOD" = "sbuild" ]; then
            sbuild_buildpackage ${WBDEV_TARGET_ARCH} "$@"
        else
            if [ "$WBDEV_INSTALL_DEPS" = "yes" ]; then
                write_rootfs_apt_sources
                chr apt-get update
                chr mk-build-deps -ir -t "apt-get --force-yes -y"
            fi
            chu ccache-setup dpkg-buildpackage -us -uc "$@"
        fi
        ;;
    chroot)
        print_target_info
        write_rootfs_apt_sources
        chr "$@"
        ;;
    *)
        echo "Unknown command '$cmd'" 1>&2
        exit 1
esac
