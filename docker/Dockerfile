# urfd-reflector: urfd (multimode reflector) + tcd (transcoder, all modes by software with mbelib-neo)
# Multi-architecture, from the repository root:
#   docker buildx build --platform linux/amd64,linux/arm64,linux/arm/v7 docker/

ARG DEBIAN=debian:13-slim

# The build stage runs natively on the build machine and cross-compiles for the target
# (much faster than compiling under qemu); only the small final stages run emulated.
FROM --platform=$BUILDPLATFORM ${DEBIAN} AS build
SHELL ["/bin/bash", "-eo", "pipefail", "-c"]
ARG TARGETARCH
ARG TARGETVARIANT

# Pinned upstream sources
ARG OPENDHT_VERSION=v4.4.1
# urfd: nostar/urfd main + NXDN/P25 last-packet fix + M17 "M17-XXX X" destinations
#       + an Enable key for every protocol + YSF DG-ID module check (branch protocol-enable)
#       The GitHub workflow builds the commit that was pushed (--build-arg URFD_REF=<sha>)
ARG URFD_REPO=https://github.com/pyopower/urfd.git
ARG URFD_REF=4775465401246146b97f55a2794d76e97da4ac7d
# tcd: nostar/tcd main + optional mbelib-neo vocoders, one state per module (nostar/tcd PR #6)
ARG TCD_REPO=https://github.com/pyopower/tcd.git
ARG TCD_REF=5692151bcd5571be231d9e2a3e359be733546e0b
ARG MBELIB_REPO=https://github.com/arancormonk/mbelib-neo.git
ARG MBELIB_REF=2c67e24173963651e8e237c2032fa6c9714bbd9d
# false builds urfd without Ham-DHT (no opendht, smaller and faster build)
ARG URFD_DHT=true

# Debian architecture and GNU triplet of the target; the cross compiler and the target's -dev packages
RUN case "$TARGETARCH$TARGETVARIANT" in \
        amd64) echo "amd64 x86_64-linux-gnu x86_64" ;; \
        arm64) echo "arm64 aarch64-linux-gnu aarch64" ;; \
        armv7) echo "armhf arm-linux-gnueabihf arm" ;; \
        *) echo "unsupported platform $TARGETARCH$TARGETVARIANT" >&2; exit 1 ;; \
    esac > /etc/target \
    && read -r DA TRIPLET CPU < /etc/target \
    && dpkg --add-architecture "$DA" \
    && apt-get update && apt-get install -y --no-install-recommends \
        build-essential ca-certificates cmake git pkgconf \
        "g++-${TRIPLET//_/-}" "libc6-dev:$DA" \
        libasio-dev libmsgpack-cxx-dev nlohmann-json3-dev \
        "libargon2-dev:$DA" "libfmt-dev:$DA" "libgnutls28-dev:$DA" "nettle-dev:$DA" "libcurl4-gnutls-dev:$DA" \
    && rm -rf /var/lib/apt/lists/* \
    && { echo "set(CMAKE_SYSTEM_NAME Linux)"; echo "set(CMAKE_SYSTEM_PROCESSOR $CPU)"; \
         echo "set(CMAKE_C_COMPILER $TRIPLET-gcc)"; echo "set(CMAKE_CXX_COMPILER $TRIPLET-g++)"; \
         echo "set(CMAKE_LIBRARY_ARCHITECTURE $TRIPLET)"; \
         echo "set(PKG_CONFIG_EXECUTABLE /usr/bin/$TRIPLET-pkg-config)"; } > /etc/target.cmake

# OpenDHT (Debian 13 has no libopendht-dev)
RUN if [ "$URFD_DHT" = "true" ]; then \
        git clone --depth 1 --branch "$OPENDHT_VERSION" https://github.com/savoirfairelinux/opendht.git /src/opendht \
        && read -r DA TRIPLET CPU < /etc/target \
        && cmake -S /src/opendht -B /src/opendht/build -DCMAKE_TOOLCHAIN_FILE=/etc/target.cmake \
            -DCMAKE_BUILD_TYPE=Release -DCMAKE_INSTALL_PREFIX=/usr -DCMAKE_INSTALL_LIBDIR="lib/$TRIPLET" \
            -DOPENDHT_TOOLS=OFF -DOPENDHT_DOWNLOAD_DEPS=OFF -DBUILD_TESTING=OFF \
        && cmake --build /src/opendht/build -j"$(nproc)" \
        && cmake --install /src/opendht/build; \
    fi

# urfd
RUN git clone "$URFD_REPO" /src/urfd && cd /src/urfd && git checkout -q "$URFD_REF" \
    && cd reflector && read -r DA TRIPLET CPU < /etc/target \
    && sed -e "s/^DHT = .*/DHT = ${URFD_DHT}/" ../config/urfd.mk > urfd.mk \
    && make -j"$(nproc)" CXX="$TRIPLET-g++" \
    && install -D -m 755 urfd /out/usr/local/bin/urfd \
    && install -D -m 755 inicheck /out/usr/local/bin/inicheck \
    && install -D -m 755 dbutil /out/usr/local/bin/dbutil \
    && mkdir -p /out/opt/urfd/defaults /out/var/www \
    && cp ../config/urfd.whitelist ../config/urfd.blacklist ../config/urfd.interlink ../config/urfd.terminal /out/opt/urfd/defaults/ \
    && cp -r ../dashboard /out/var/www/html \
    && cp ../LICENSE /out/opt/urfd/LICENSE.urfd

# mbelib-neo, built without the TETRA ACELP decoder (only AMBE/AMBE+2/IMBE are needed)
RUN git clone "$MBELIB_REPO" /src/mbelib-neo && cd /src/mbelib-neo && git checkout -q "$MBELIB_REF" \
    && sed -i '\#src/tetra/#d' CMakeLists.txt && rm -rf src/tetra \
    && read -r DA TRIPLET CPU < /etc/target \
    && cmake -S . -B build -DCMAKE_TOOLCHAIN_FILE=/etc/target.cmake \
        -DCMAKE_BUILD_TYPE=Release -DCMAKE_INSTALL_PREFIX=/usr -DCMAKE_INSTALL_LIBDIR="lib/$TRIPLET" \
        -DMBELIB_BUILD_TESTS=OFF -DMBELIB_BUILD_EXAMPLES=OFF -DMBELIB_ENABLE_NATIVE=OFF -DMBELIB_WARNINGS_AS_ERRORS=OFF \
    && cmake --build build -j"$(nproc)" \
    && cmake --install build \
    && cp LICENSE /out/opt/urfd/LICENSE.mbelib-neo

# tcd with the mbelib-neo vocoders (D-Star, DMR/YSF/NXDN and P25 by software; Codec2 built in)
RUN git clone "$TCD_REPO" /src/tcd && cd /src/tcd && git checkout -q "$TCD_REF" \
    && sed -e "s/^neo = .*/neo = true/" config/tcd.mk > tcd.mk \
    && read -r DA TRIPLET CPU < /etc/target \
    && make -j"$(nproc)" GCC="$TRIPLET-g++" \
    && install -D -m 755 tcd /out/usr/local/bin/tcd \
    && cp LICENSE /out/opt/urfd/LICENSE.tcd

# Collect the shared libraries the programs need that the runtime image doesn't have
# (this stage runs on the target platform, so ldd works)
FROM ${DEBIAN} AS collect
SHELL ["/bin/bash", "-eo", "pipefail", "-c"]
COPY --from=build /etc/target /etc/target
COPY --from=build /out/ /out/
COPY --from=build /usr/lib/ /cross/usr/lib/
RUN read -r DA TRIPLET CPU < /etc/target \
    && for exe in /out/usr/local/bin/*; do \
        LD_LIBRARY_PATH="/cross/usr/lib/$TRIPLET" ldd "$exe" | awk '$2 == "=>" {print $3}'; \
    done | sort -u | while read -r lib; do \
        name="$(basename "$lib")"; \
        [ -e "/usr/lib/$TRIPLET/$name" ] || [ -e "/lib/$TRIPLET/$name" ] \
            || { mkdir -p "/out/usr/lib/$TRIPLET" && cp -L "$lib" "/out/usr/lib/$TRIPLET/"; }; \
    done

FROM ${DEBIAN}
RUN apt-get update && apt-get install -y --no-install-recommends \
        ca-certificates tzdata php-cli procps \
    && rm -rf /var/lib/apt/lists/*
COPY --from=collect /out/ /
COPY entrypoint.sh /usr/local/bin/entrypoint.sh
RUN ldconfig && chmod 755 /usr/local/bin/entrypoint.sh && mkdir -p /app/config /app/data

# See docker-compose.yml for the port of each mode
EXPOSE 80/tcp 8880/udp 10002/udp 10017/udp 12345/udp 12346/udp 17000/udp 17171/udp 20001/udp 30001/udp \
       30051/udp 32000/udp 34000/udp 40000/udp 41000/udp 41400/udp 42000/udp 62030/udp
ENTRYPOINT ["/usr/local/bin/entrypoint.sh"]
