# fw-toolchain

Docker image with the build environment for classic libwbmcu-based MCU
firmware (WB-MR, WB-MSW, WB-MAP, …, and the bootloader): one and the same
environment on developer machines and on CI.

The image is published to the internal registry (a multi-arch
linux/amd64 + linux/arm64 manifest is the goal; see *Publishing*):

```
registry.wirenboard.com/wirenboard/fw-toolchain:latest
```

The registry is reachable from the office network / VPN. The `wirenboard`
project in Harbor is public, so **pulling needs no `docker login`** — an
anonymous pull from inside the network just works. Credentials are only
needed to push, and pushing happens from a Jenkins runner (see *Publishing*).

## What is inside

All versions are pinned (see the Dockerfile):

| Tool | Version | Used for |
|------|---------|----------|
| gcc-arm-none-eabi | `15:14.2.rel1-1` — Arm GNU Toolchain 14.2.Rel1, GCC 14.2.1 | firmware cross-compilation |
| libnewlib-arm-none-eabi | 4.5.0 | cross libc (newlib, `nano.specs` / `rdimon.specs` / `nosys.specs`) |
| gcc (host) | GCC 14.2.0 (gcc-14 from Debian trixie) | unit tests (Unity) |
| python3 | 3.13.5-1 | libwbmcu-system build scripts |
| libc6-dev | 2.41-12+deb13u3 | host libc headers for the unit tests |
| gdb | 16.3-1 | debugging unit tests: `fwdev gdb …`, VSCode via `pipeTransport` |
| gcovr | 7.2+really-1.1 | `make coverage` |
| python3-pyelftools, python3-requests | pinned | ELF artifact analysis, scripting |
| clang-tidy-22, jq | `1:22.1.8-1~deb13u4`, 1.7.1 | the Lint stage of firmware CI: our own clang-tidy checks (`CustomChecks`, available since clang-tidy 22); jq merges the per-model `compile_commands.jsonl` the make build writes into their `compile_commands.json` |
| python3-ruamel.yaml, python3-jsonschema | pinned | key registry: resolver input and its JSON Schema check |
| python3-markdown, python3-pytest, python3-yaml, python3-serial, python3-paho-mqtt, python3-smbus | pinned | wbfw_tests on the stand agent (the `wbfw-tests` stage, with python3 and python3-requests): the fuzz report and `pytest --collect-only` of the suite without a stand |
| procps | pinned | `ps` and `kill` in the `wbfw-tests` stage: Jenkins stops an `sh` step in the container with them |
| renode | 1.17.0, the portable release from GitHub (own .NET 8 runtime) | running firmware in emulation with wb-mcu-simulator: the simulation tests and the web lab |
| python3-aiohttp | 3.11.16-1+deb13u1 | the HTTP and WebSocket server of the wb-mcu-simulator lab and its tests |
| make, git, openssh-client, s3cmd, curl, 7zip | pinned | build and CI stages (submodule fetch over ssh, uploads, encryptor handoff packing) |
| nano, less, xxd | pinned | convenience only, for a human in `fwdev bash` — the build never uses them |

Everything is installed with `--no-install-recommends`, so the image holds
only what the Dockerfile names. Two packages that would otherwise arrive as
recommendations are therefore listed explicitly: `libc6-dev` (without it the
host gcc finds no `stdio.h` and the unit tests do not compile) and
`openssh-client` (firmware submodules use `git@github.com:` URLs).

`gcovr` comes from apt like the rest of the toolchain, not from pip, so it
moves with the snapshot date. That
means gcovr `7.2+really-1.1` rather than upstream 8.x: every option
`build_common_coverage.mk` uses is present in 7.2, `make coverage` passes on it,
no repo sets `COVERAGE_FAIL_UNDER`, and the HTML report is the same. The one
thing 7.2 lacks is `--markdown`, which the HTML report makes redundant.

Everything, the cross-toolchain included, comes from apt, with one
exception: Renode is not packaged in Debian, so it is the only tarball
fetched from a third-party host — the portable release from
[github.com/renode/renode](https://github.com/renode/renode/releases).
The portable build carries its own .NET runtime and needs no extra
packages. Reproducibility is fixed on three levels: the base image is
pinned by a dated tag plus sha256 digest (Docker pulls by the digest; the
tag is a human-readable name for the same image), apt sources point to
snapshot.debian.org at a fixed date with every installed package at an
explicit version, and the Renode archive is pinned by its version and by
its sha256 for each architecture (`RENODE_VERSION`, `RENODE_SHA256_*` in
the Dockerfile) — a changed archive fails the build. Rebuilding the image
from the same Dockerfile yields the same tool versions.

The cross-compiler version is pinned deliberately: firmware flash/RAM
limits are sensitive to it. Do not bump it casually.

The base is Debian trixie (stable). Its host compiler (gcc-14, 14.2.0)
is the same GCC 14.2 branch as the cross-compiler (14.2.1), so unit
tests and firmware see identical compiler diagnostics.

## Cross-compiler library variants

Debian ships `gcc-arm-none-eabi` and `libnewlib-arm-none-eabi` with libgcc
and newlib built 39 times, once per ARM variant
(`arm-none-eabi-gcc -print-multi-lib`), 0.8 GB of the unpacked image. The
firmware links against three of them, and the Dockerfile removes the other
36, the default ARM-mode one included:

| `-mcpu` | Variant kept |
|---------|--------------|
| `cortex-m0`, `cortex-m0plus` | `thumb/v6-m/nofp` |
| `cortex-m23` | `thumb/v8-m.base/nofp` |
| `cortex-m4` (AT32F422, built without the FPU) | `thumb/v7e-m/nofp` |

A firmware for another core, or one built with an FPU (`-mfloat-abi=hard`
or `softfp`), fails at link time with `cannot find -lgcc` and
`cannot find -lc`. To add its variant, run
`arm-none-eabi-gcc -print-multi-directory` with the MCU flags of the
firmware (`-mcpu=… -mthumb` plus `-mfpu` and `-mfloat-abi` if it sets
them). The second component of the printed path (`v7e-m+fp` of
`thumb/v7e-m+fp/hard`) goes into the `find` in the Dockerfile as one more
`! -name`. The loop after it gets the `-mcpu` of a new core; for an FPU
variant it gets the float flags too, quoted as one word
(`"cortex-m4 -mfloat-abi=hard"`), since it passes only `-mcpu` and `-mthumb`.

## Image of the stand agent

The stand agent (`bench-fw-1`) runs two wbfw_tests stages in a container:
the collection of fuzz tests and the fuzz report. They need python3 and a
few packages, not the compilers, and the agent's disk is 11 GB. So the
Dockerfile has two stages: `wbfw-tests` holds those packages only, and the
full image is built on top of it. Built on its own, the stage takes 278 MB
of the agent's disk against 2.1 GB of the full image:

```
make -C fw-toolchain TARGET=wbfw-tests WBDEV_IMAGE=wirenboard/fw-toolchain-wbfw-tests:latest
```

The stage is not published yet: the `docker-image-build` job
has no parameter that passes `TARGET` to make.

## Docker setup

Linux: install Docker Engine following
[docs.docker.com/engine/install](https://docs.docker.com/engine/install/)
(on Debian/Ubuntu `apt-get install docker.io` also works), then add
yourself to the `docker` group and re-login:
`sudo usermod -aG docker $USER`. Under WSL2 either use Docker Desktop
for Windows or install the engine inside the WSL distro the same way.

macOS: install
[Docker Desktop](https://docs.docker.com/desktop/setup/install/mac-install/)
or [OrbStack](https://orbstack.dev/) (lighter). On Apple Silicon the
image runs natively (the arm64 variant is picked automatically) — no
emulation, no extra settings.

## Using the image locally

Pull once (office network / VPN):

```
docker pull registry.wirenboard.com/wirenboard/fw-toolchain:latest
```

Build all firmware models in a firmware repo checkout (clone with
`--recurse-submodules`):

```
cd wb-mr    # any classic libwbmcu firmware repo
docker run --rm -u "$(id -u):$(id -g)" -e HOME=/tmp \
    -e GIT_CONFIG_COUNT=1 \
    -e GIT_CONFIG_KEY_0=safe.directory -e GIT_CONFIG_VALUE_0="$PWD" \
    -v "$PWD":"$PWD" -w "$PWD" \
    registry.wirenboard.com/wirenboard/fw-toolchain:latest make
```

The checkout is mounted at the same path as on the host, so the paths
the build prints (e.g. the `file://` links of the coverage reports) are
valid on the host too.

The same way run any other make target: one model
(`make MODEL_MR6C_GD32E230K8`), unit tests (`make unittests`),
coverage (`make coverage`).

Build artifacts (`build/<MODEL>/<MODEL>.elf` / `.bin`) appear in the
checkout on the host as usual — point your debugger at the ELF directly,
nothing needs to be copied out of the container.

The bundled `fwdev` wrapper hides the boilerplate: a docker build
differs from a local one only by the `fwdev` prefix. Nothing is copied
anywhere — the checkout is bind-mounted into the container, artifacts
appear in place as usual. Standalone, like `wbdev` — can be downloaded
separately:

```
wget https://raw.githubusercontent.com/wirenboard/wirenboard/master/fw-toolchain/fwdev
chmod +x fwdev

cd wb-mr
fwdev make MODEL_MR6C_GD32E230K8   # instead of: make MODEL_MR6C_GD32E230K8
fwdev make unittests               # instead of: make unittests
fwdev bash                         # interactive shell in the environment
```

Notes:

* Nothing accumulates over time: `docker pull` downloads the image once
  and it stays in the local docker cache indefinitely, surviving
  reboots. `fwdev`/`docker run` never rebuild or re-download anything —
  they only start a disposable container from the cached image (~100 ms
  of overhead), which lives for the duration of one `make` and removes
  itself afterwards (`--rm`). The image changes only when you explicitly
  run `docker pull` again.
* Parallel work needs no setup: every `fwdev` invocation gets its own
  isolated container, so build firmware and run unit tests at the same
  time, in one checkout or several. Within a single checkout the usual
  make rules apply — the same as running two `make` commands side by
  side without docker.
* `-u "$(id -u):$(id -g)"` keeps build artifacts owned by you, not root.
* `GIT_CONFIG_*` marks the mounted checkout as a directory git may
  trust. Docker presents the bind-mount root itself as owned by root
  while everything inside it carries your uid; git checks the owner of
  the worktree root and otherwise refuses the repository ("detected
  dubious ownership in repository at `/w`"). Without it `$(shell git
  ...)` in a Makefile silently returns an empty string and artifact
  names and the firmware lose their branch and commit.
* On ARM machines (Apple Silicon and the like) docker picks the arm64
  variant of the image automatically — everything runs natively, without
  emulation. Firmware binaries built on amd64 and arm64 are identical.
* The image has no 32-bit host environment, so legacy unit tests that
  build with `gcc -m32` always fail on their first `-m32` compile: on
  amd64 with `bits/libc-header-start.h: No such file or directory`, on
  arm64 with `unrecognized command-line option '-m32'`. This is
  deliberate — `-m32` has no arm64 equivalent; migrate such tests
  instead of relying on it.
* `fwdev` passes its stdin to the container, so a command can read piped
  input — VSCode talks to gdb in the image over pipes. Like `ssh` without
  `-n`, it then also reads the caller's stdin: inside a `while read` loop
  call it as `fwdev … </dev/null`.
* gdb in the container prints `warning: Error disabling address space
  randomization: Operation not permitted` when it starts a program: the
  docker seccomp profile does not allow turning ASLR off. The warning is
  harmless; `set disable-randomization off` silences it.
* For library development in the project layout (a library's unit tests
  reference sibling repos), mount the workspace root instead of the
  library checkout and set `-w` to the library directory.
* The container gets its own network, so a server started in it is not
  reachable from the host. To open one in a browser on the host, such as
  the Renode simulation lab on port 8080, publish just its port on the
  host's loopback: `FWDEV_PUBLISH=127.0.0.1:8080:8080 fwdev …`. The server
  must listen on `0.0.0.0` inside the container; it is still reachable only
  through that port. Don't use `--network=host` for this: the Renode
  monitor listens on all interfaces and runs any command it receives, and
  with the host network it would be open to the whole LAN. Builds and tests
  don't need either.

## Old compiler

The build environment of the previous build machine (stretch, gcc 7.3.1,
make 4.1) is a separate image, `fw-toolchain-legacy`; see
[../fw-toolchain-legacy/README.md](../fw-toolchain-legacy/README.md).

## Building the image yourself

If you have no registry access, the image builds locally from this
directory in a few minutes:

```
make -C fw-toolchain WBDEV_IMAGE=wirenboard/fw-toolchain:latest
```

To build for the other architecture, add `ARCH=amd64` or `ARCH=arm64`.
That needs qemu binfmt registered on the host (`docker run --privileged
--rm tonistiigi/binfmt --install arm64`), and it is slow — emulated apt
takes minutes, not seconds. Note that `docker build --platform` does
**not** do this: the legacy builder ignores the flag without a word, so
the Makefile selects the platform through the base image digest instead.

## Updating the environment

Base image: pick a fresh dated tag of `debian:trixie` on Docker Hub,
read its manifest digest
(`docker manifest inspect debian:trixie-YYYYMMDD`), and update the tag
and the digest in `ARG BASE` together. That digest is the **index**, out
of which docker takes the right architecture on its own. `ARCH=` builds
need the digest of a single architecture instead, so the same index is
also spelled out per architecture in the Makefile (`BASE_amd64`,
`BASE_arm64`) — update those two at the same time. `make check-base`
verifies both are members of the index pinned in the Dockerfile, and an
`ARCH=` build runs it first: a stale one would silently build the halves
of a single image from two different bases. With buildx none of this
would exist — one `--platform` flag replaces the three digests and the
check.

Debian packages: bump the `SNAPSHOT` date and the package versions
together, in one PR — set the new date, drop the `=version` pins, build
the image, read the actually installed versions back with
`dpkg-query -W`, and write them into the Dockerfile as the new pins.

Cross-toolchain: it is an apt package like the rest, so it moves with
the snapshot date — bump `gcc-arm-none-eabi` and
`libnewlib-arm-none-eabi` the same way. `binutils-arm-none-eabi` is
left unpinned on purpose: its binNMU revision differs per architecture
(`+b1` on amd64, `+b2` on arm64 at the current snapshot), and a single
`pkg=version` has to satisfy both halves of a multi-arch build; the
snapshot date still determines it unambiguously. A compiler bump must
be verified against the flash/RAM limits of all firmware repos before
merging.

gcovr: an apt package like the rest — it moves with the snapshot date.

Renode: set `RENODE_VERSION` and both `RENODE_SHA256_*` from the same
release; GitHub lists the sha256 of every asset:
`gh api repos/renode/renode/releases/tags/v<version> --jq '.assets[] | "\(.name) \(.digest)"'`.
Every firmware repo pins its own wb-mcu-simulator commit, and its Renode
models and the repo's board files are written for one Renode version
(`RENODE_VERSION` in the simulator's `src/wb_mcu_simulator/runner.py`).
A published image switches all repos to the new Renode at once, so first
make the simulator commits the repos pin work with the new version.

## Publishing (maintainers)

The image is published **only from a Jenkins runner** — the registry push
credentials (`registry-wirenboard-robot-push-account`) live there, not on
developer machines. There is no supported way to push this image by hand.

The job is `docker-image-build` (`docker/buildImage.groovy` in
jenkins-pipeline-lib): it checks out this repo on the `devenv-image-builder`
node, runs `make` in a directory of the repo and pushes the result to
`registry.wirenboard.com`. Two things are still missing before it can publish
`fw-toolchain`:

* the job hardcodes `make -C devenv`, so it needs the `MAKE_DIR` parameter
  (prepared in jenkins-pipeline-lib, not merged yet);
* multi-arch has no first-class support on the node. There is no buildx —
  the build log carries Docker's legacy-builder notice, *"Install the buildx
  component to build images with BuildKit"* — and Jenkins has no arm64 agent
  at all (no such label on any node), so a native second half is not an
  option either. The `ARCHES` parameter prepared in jenkins-pipeline-lib
  works around it: one emulated build per architecture, each pushed under a
  `:<tag>-<arch>` tag, then `docker manifest create` and `push`. It relies on
  the qemu binfmt already installed on that node by the `wb_buildagent` role.
  A single `docker-buildx-plugin` package would replace the whole workaround
  with one `--platform` flag; that is an infra decision, and the workaround
  exists so the image can ship either way.

Until both are merged the image can be built locally for your own use (see
*Building the image yourself*), but not published.
