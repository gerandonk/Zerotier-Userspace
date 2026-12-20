# ==========================================
# Stage 1: Build libzt di Alpine Linux
# ==========================================
FROM python:3.11-alpine AS builder

RUN apk add --no-cache \
    bash \
    swig \
    git \
    cmake \
    make \
    g++ \
    gcc \
    musl-dev \
    linux-headers \
    curl-dev \
    python3-dev \
    py3-setuptools \
    py3-wheel \
    py3-pip

WORKDIR /build

# Clone repository resmi libzt beserta semua nested submodules (shallow clone agar cepat & anti-timeout)
RUN git config --global http.postBuffer 524288000 && \
    git config --global http.lowSpeedLimit 1000 && \
    git config --global http.lowSpeedTime 60 && \
    git clone --depth 1 --recursive --shallow-submodules https://github.com/zerotier/libzt.git && \
    cd libzt && \
    git submodule update --init --recursive --depth 1

WORKDIR /build/libzt

# Patch musl libc (hapus execinfo & -Werror)
RUN find . -type f \( -name "*.c" -o -name "*.cpp" -o -name "*.h" \) -exec \
    sed -i 's/#include <execinfo.h>/\/\/ #include <execinfo.h>/g' {} + && \
    sed -i 's/backtrace(/0; \/\/ backtrace(/g' src/*.cpp 2>/dev/null || true && \
    find . -name "CMakeLists.txt" -exec sed -i 's/-Werror//g' {} +

# Compile wheel libzt dengan patch Python 3.11 C-API & GCC baru
RUN bash ./build.sh host-python "release" && \
    cd pkg/pypi && \
    PROM_INC=$(find /build/libzt/ext/ZeroTierOne/ext -type d -name "include" | sed 's/^/-I/' | tr '\n' ' ') && \
    CXXFLAGS="-Wno-error -fpermissive -include stdexcept -D_PyTime_AsTimeval_noraise=_PyTime_AsTimeval_clamp -D_GNU_SOURCE ${PROM_INC}" \
    CFLAGS="-Wno-error -D_GNU_SOURCE ${PROM_INC}" \
    python3 setup.py bdist_wheel

# ==========================================
# Stage 2: Runtime pypylon + redsocks
# ==========================================
FROM python:3.11-alpine

WORKDIR /app

# Install runtime dependencies + redsocks + iptables
RUN apk add --no-cache \
    git \
    libstdc++ \
    libcurl \
    redsocks \
    iptables

# Install wheel libzt dari Stage 1
COPY --from=builder /build/libzt/pkg/pypi/dist/*.whl /tmp/
RUN pip install --no-cache-dir /tmp/*.whl && \
    rm -rf /tmp/*.whl

# Clone pypylon & Zerotier-port-forward dengan URL lengkap
RUN git clone https://github.com/twisteroidambassador/pypylon.git /app/pypylon && \
    pip install --no-cache-dir -r /app/pypylon/requirements.txt 2>/dev/null || true && \
    git clone https://github.com/neoncloud/Zerotier-port-forward.git /app/forwarder

COPY entrypoint.sh /usr/local/bin/entrypoint.sh
RUN chmod +x /usr/local/bin/entrypoint.sh

RUN mkdir -p /var/lib/zerotier-id
VOLUME ["/var/lib/zerotier-id"]

ENTRYPOINT ["/usr/local/bin/entrypoint.sh"]
