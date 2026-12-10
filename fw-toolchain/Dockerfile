# По умолчанию — digest индекса: Docker сам берёт из него манифест архитектуры,
# на которой идёт сборка. Собрать под чужую архитектуру можно, подставив сюда
# digest конкретного манифеста, — см. ARCH в Makefile.
ARG BASE=debian:trixie-20260803@sha256:34cd9e9fd437c0a095ec39cb2e73422c9f30821b0d0848ed74fd0d43bae4d958
FROM ${BASE} AS wbfw-tests

LABEL org.opencontainers.image.authors="info@wirenboard.com"
LABEL org.opencontainers.image.vendor="Wiren Board team"
LABEL org.opencontainers.image.version="0.0.1"

ENV DEBIAN_FRONTEND=noninteractive

ARG SNAPSHOT=20261120T000000Z
RUN rm /etc/apt/sources.list.d/debian.sources && \
    echo "deb [check-valid-until=no] http://snapshot.debian.org/archive/debian/$SNAPSHOT/ trixie main" \
        > /etc/apt/sources.list.d/snapshot.list

# Стадия wbfw-tests — образ агента стендов: из всего набора ему нужны только эти пакеты
RUN apt-get update && \
    apt-get install -y --no-install-recommends \
        python3=3.13.5-1                         `# скрипты сборки libwbmcu-system, набор wbfw_tests` \
        python3-requests=2.32.3+dfsg-5+deb13u1   `# HTTP во вспомогательных скриптах и в наборе wbfw_tests` \
# Интеграционные тесты wbfw_tests на агенте стендов: отчёт фаззинга и сбор тестов без стенда
        python3-markdown=3.7-2+deb13u1           `# отчёт фаззинга wbfw_tests в HTML` \
        python3-pytest=8.3.5-2                   `# pytest --collect-only: какие тесты есть у таргета` \
        python3-yaml=6.0.2-1+b2                  `# bench-конфиги wbfw_tests` \
        python3-serial=3.5-2                     `# импорты набора wbfw_tests при сборе тестов` \
        python3-paho-mqtt=2.1.0-1                `# импорты набора wbfw_tests при сборе тестов` \
        python3-smbus=4.4-2                      `# импорты набора wbfw_tests при сборе тестов` \
        procps=2:4.0.4-9                         `# ps и kill: ими Jenkins останавливает шаг sh в контейнере` && \
    rm -rf /var/lib/apt/lists/*

FROM wbfw-tests

LABEL org.opencontainers.image.title="fw-toolchain"
LABEL org.opencontainers.image.description="Build environment for classic libwbmcu-based MCU firmware"

RUN apt-get update && \
    apt-get install -y --no-install-recommends \
# Кросс-компилятор прошивок и его libc
        gcc-arm-none-eabi=15:14.2.rel1-1         `# дебиановская сборка Arm GNU Toolchain 14.2.Rel1` \
        libnewlib-arm-none-eabi=4.5.0.20241231-1 `# newlib + nano/rdimon/nosys specs` \
# Host-компилятор, заголовки его libc и отладчик — юнит-тесты Unity
        gcc=4:14.2.0-1                           `# та же ветка GCC 14.2, что и кросс` \
        gcc-14=14.2.0-19                         `# пин конкретной версии под метапакетом` \
        libc6-dev=2.41-12+deb13u4                `# без него нет stdio.h и тесты не собрать` \
        gdb=16.3-1                               `# отладка юнит-тестов: fwdev gdb и VSCode (pipeTransport)` \
# Сборка
        make=4.4.1-2                             `# сборка` \
        git=1:2.47.3-0+deb13u1                   `# hash и ветка в имя артефакта, сабмодули` \
        openssh-client=1:10.0p1-7+deb13u4        `# сабмодули по git@github.com` \
# Анализ артефактов и отчёты
        python3-pyelftools=0.32-1                `# разбор ELF для func_graph` \
        gcovr=7.2+really-1.1                     `# отчёт покрытия, make coverage` \
# Линтер: стадия Lint
        clang-tidy-22=1:22.1.8-1~deb13u4         `# свои правила (CustomChecks) — с clang-tidy 22` \
        jq=1.7.1-6+deb13u3                       `# склейка базы компиляции в стадии Lint` \
# Стадии CI
        s3cmd=2.4.0-3                            `# выгрузка карт регистров и прошивок в S3` \
        curl=8.14.1-2+deb13u5                    `# HTTP в стадиях CI; скачивание Renode при сборке образа` \
        gh=2.46.0-3                              `# комментарий покрытия в PR из reportCoverage` \
        ca-certificates=20250419                 `# корневые сертификаты для https` \
        7zip=25.01+dfsg-1~deb13u2                `# AES-256 архив комплекта для шифратора` \
        python3-ruamel.yaml=0.18.10+ds-1         `# чтение реестра ключей резолвером; дубликат ключа в yaml — ошибка` \
        python3-jsonschema=4.19.2-6              `# проверка реестра ключей и его среза по JSON Schema` \
# Симуляция прошивок в Renode (wb-mcu-simulator): веб-лаборатория и тесты
        python3-aiohttp=3.11.16-1+deb13u1        `# HTTP и WebSocket лаборатории, её тесты` \
# Дополнительное для удобства ручной работы в образе:
        nano=8.4-1+deb13u1                       `# правка файлов на месте` \
        less=668-1                               `# пейджер для git log и diff` \
        xxd=2:9.1.1230-2                         `# смотреть bin глазами` && \
    rm -rf /var/lib/apt/lists/* && \
# Остаются три набора библиотек из 39 (cortex-m0/m0+, m23, m4 без FPU); с набором по умолчанию gcc молча линкует чужое ядро
    cd /usr/lib/gcc/arm-none-eabi/* && \
    newlib=/usr/lib/arm-none-eabi/newlib && \
    rm -rf arm $newlib/arm *.a *.o $newlib/*.a $newlib/*.o && \
    find thumb $newlib/thumb -mindepth 1 -maxdepth 1 ! -name v6-m ! -name v8-m.base ! -name v7e-m \
        -exec rm -rf {} + && \
# find не замечает, что оставляемого каталога нет: сверяем по ядрам прошивок
    for cpu in cortex-m0 cortex-m0plus cortex-m23 cortex-m4; do \
        test -f "$(arm-none-eabi-gcc -mcpu=$cpu -mthumb -print-file-name=libc.a)" || \
            { echo "no libc.a for -mcpu=$cpu: check the find above" >&2; exit 1; }; \
    done

# Renode — эмулятор MCU, в котором wb-mcu-simulator запускает прошивки. В Debian
# его нет, поэтому это единственное, что ставится не из apt: portable-сборка с
# GitHub, закреплённая версией и sha256 под каждую архитектуру. .NET у неё свой,
# системных зависимостей сверх базы не нужно.
ARG RENODE_VERSION=1.17.0
ARG RENODE_SHA256_amd64=4ba7c68b59e2447f188ef4b4b112fcccd2802582c460beedceb63b84e5605a5f
ARG RENODE_SHA256_arm64=e9051578411441bfb47b77de0381cfba3badce03663367fab561472fd7807f1f
RUN arch=$(dpkg --print-architecture) && \
    case $arch in \
        amd64) suffix=linux-portable; sha256=$RENODE_SHA256_amd64 ;; \
        arm64) suffix=linux-arm64-portable; sha256=$RENODE_SHA256_arm64 ;; \
        *) echo "Renode has no portable build for $arch" >&2; exit 1 ;; \
    esac && \
    curl -fsSL --retry 5 --retry-all-errors -o /tmp/renode.tar.gz \
        https://github.com/renode/renode/releases/download/v$RENODE_VERSION/renode-$RENODE_VERSION.$suffix.tar.gz && \
    echo "$sha256  /tmp/renode.tar.gz" | sha256sum -c --quiet && \
    mkdir /opt/renode && \
    tar -xzf /tmp/renode.tar.gz -C /opt/renode --strip-components=1 && \
    rm /tmp/renode.tar.gz && \
    ln -s /opt/renode/renode /usr/local/bin/renode && \
# Без запуска: .NET под qemu, на котором собирается arm64-половина, не работает
    test -x /usr/local/bin/renode
