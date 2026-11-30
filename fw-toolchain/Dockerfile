# По умолчанию — digest индекса: Docker сам берёт из него манифест архитектуры,
# на которой идёт сборка. Собрать под чужую архитектуру можно, подставив сюда
# digest конкретного манифеста, — см. ARCH в Makefile.
ARG BASE=debian:trixie-20260803@sha256:34cd9e9fd437c0a095ec39cb2e73422c9f30821b0d0848ed74fd0d43bae4d958
FROM ${BASE}

LABEL org.opencontainers.image.authors="info@wirenboard.com"
LABEL org.opencontainers.image.vendor="Wiren Board team"
LABEL org.opencontainers.image.title="fw-toolchain"
LABEL org.opencontainers.image.description="Build environment for classic libwbmcu-based MCU firmware"
LABEL org.opencontainers.image.version="0.0.1"

ENV DEBIAN_FRONTEND=noninteractive

ARG SNAPSHOT=20261120T000000Z
RUN rm /etc/apt/sources.list.d/debian.sources && \
    echo "deb [check-valid-until=no] http://snapshot.debian.org/archive/debian/$SNAPSHOT/ trixie main" \
        > /etc/apt/sources.list.d/snapshot.list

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
        python3=3.13.5-1                         `# скрипты сборки libwbmcu-system` \
        git=1:2.47.3-0+deb13u1                   `# hash и ветка в имя артефакта, сабмодули` \
        openssh-client=1:10.0p1-7+deb13u4        `# сабмодули по git@github.com` \
# Анализ артефактов и отчёты
        python3-pyelftools=0.32-1                `# разбор ELF для func_graph` \
        gcovr=7.2+really-1.1                     `# отчёт покрытия, make coverage` \
# Линтер: стадия 02 Lint
        clang-tidy-22=1:22.1.8-1~deb13u4         `# свои правила (CustomChecks) — с clang-tidy 22` \
        bear=3.1.6-1                             `# compile_commands.json из сборки make` \
# Стадии CI
        s3cmd=2.4.0-3                            `# выгрузка карт регистров и прошивок в S3` \
        curl=8.14.1-2+deb13u5                    `# HTTP в стадиях CI` \
        gh=2.46.0-3                              `# комментарий покрытия в PR из reportCoverage` \
        python3-requests=2.32.3+dfsg-5+deb13u1   `# HTTP во вспомогательных скриптах` \
        ca-certificates=20250419                 `# корневые сертификаты для https` \
        7zip=25.01+dfsg-1~deb13u2                `# AES-256 архив комплекта для шифратора` \
        python3-ruamel.yaml=0.18.10+ds-1         `# чтение реестра ключей резолвером; дубликат ключа в yaml — ошибка` \
        python3-jsonschema=4.19.2-6              `# проверка реестра ключей и его среза по JSON Schema` \
# Интеграционные тесты wbfw_tests на агенте стендов: отчёт фаззинга и сбор тестов без стенда
        python3-markdown=3.7-2+deb13u1           `# отчёт фаззинга wbfw_tests в HTML` \
        python3-pytest=8.3.5-2                   `# pytest --collect-only: какие тесты есть у таргета` \
        python3-yaml=6.0.2-1+b2                  `# bench-конфиги wbfw_tests` \
        python3-serial=3.5-2                     `# импорты набора wbfw_tests при сборе тестов` \
        python3-paho-mqtt=2.1.0-1                `# импорты набора wbfw_tests при сборе тестов` \
        python3-smbus=4.4-2                      `# импорты набора wbfw_tests при сборе тестов` \
# Дополнительное для удобства ручной работы в образе:
        nano=8.4-1+deb13u1                       `# правка файлов на месте` \
        less=668-1                               `# пейджер для git log и diff` \
        jq=1.7.1-6+deb13u3                       `# смотреть targets_memory_report.json` \
        xxd=2:9.1.1230-2                         `# смотреть bin глазами` && \
    rm -rf /var/lib/apt/lists/*
