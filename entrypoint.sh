#!/bin/sh
set -e

ID_DIR="/var/lib/zerotier-id"
SOCKS_PORT="${SOCKS_PORT:-1080}"
REDSOCKS_PORT="${REDSOCKS_PORT:-12345}"

if [ -z "$ZT_NETWORK_ID" ] || [ -z "$ZT_SUBNET" ]; then
    echo "ERROR: ZT_NETWORK_ID dan ZT_SUBNET (misal 10.147.17.0/24) wajib diisi!"
    exit 1
fi

mkdir -p "$ID_DIR"
PIDS=""

# 1. Buat konfigurasi redsocks (listen di 0.0.0.0 agar bisa menerima trafik dari bridge container lain)
cat <<EOF > /etc/redsocks.conf
base {
    log_debug = off;
    log_info = on;
    log = "stderr";
    daemon = off;
    redirector = iptables;
}

redsocks {
    local_ip = 0.0.0.0;
    local_port = ${REDSOCKS_PORT};
    ip = 127.0.0.1;
    port = ${SOCKS_PORT};
    type = socks5;
}
EOF

# Fungsi pembersihan iptables & proses saat container berhenti
cleanup() {
    echo "Membersihkan aturan iptables dan menghentikan proses..."
    iptables -t nat -D OUTPUT -p tcp -d "$ZT_SUBNET" -j REDSOCKS 2>/dev/null || true
    iptables -t nat -D PREROUTING -p tcp -d "$ZT_SUBNET" -j REDSOCKS 2>/dev/null || true
    iptables -D INPUT -p tcp --dport "$REDSOCKS_PORT" -j ACCEPT 2>/dev/null || true
    iptables -t nat -F REDSOCKS 2>/dev/null || true
    iptables -t nat -X REDSOCKS 2>/dev/null || true

    for pid in $PIDS; do
        kill -TERM "$pid" 2>/dev/null || true
    done
    wait
    exit 0
}
trap cleanup INT TERM

# 2. Jalankan SOCKS5 Proxy (pypylon) untuk Outbound Dinamis
echo "[START] pypylon SOCKS5 pada 127.0.0.1:${SOCKS_PORT}..."
python3 -u /app/pypylon/pylon.py refract "$ZT_NETWORK_ID" \
    --identity-dir "$ID_DIR" \
    --listen-addr 127.0.0.1 \
    --listen-port "$SOCKS_PORT" &
PIDS="$PIDS $!"
sleep 3

# 3. Jalankan Redsocks
echo "[START] redsocks transparent redirector pada 0.0.0.0:${REDSOCKS_PORT}..."
redsocks -c /etc/redsocks.conf &
PIDS="$PIDS $!"
sleep 1

# 4. Opsional: Jalankan Inbound Port Forwarding
if [ -n "$ZT_INBOUND_FORWARDS" ]; then
    FORWARDS_CLEAN=$(echo "$ZT_INBOUND_FORWARDS" | tr ',' ' ')
    for rule in $FORWARDS_CLEAN; do
        ZT_PORT=$(echo "$rule" | cut -d':' -f1)
        LOCAL_PORT=$(echo "$rule" | cut -d':' -f2)
        echo "[START] Inbound Forward: ZeroTier :${ZT_PORT} -> Localhost :${LOCAL_PORT}"
        python3 -u /app/forwarder/zt.py server "$ID_DIR" "$ZT_NETWORK_ID" "$ZT_PORT" "$LOCAL_PORT" &
        PIDS="$PIDS $!"
        sleep 2
    done
fi

# 5. Pasang aturan iptables NAT & Filter
echo "[IPTABLES] Mengarahkan trafik TCP host & container tujuan ${ZT_SUBNET} ke redsocks..."

# Izinkan trafik bridge container masuk ke port redsocks di host
iptables -C INPUT -p tcp --dport "$REDSOCKS_PORT" -j ACCEPT 2>/dev/null || \
    iptables -I INPUT 1 -p tcp --dport "$REDSOCKS_PORT" -j ACCEPT

iptables -t nat -N REDSOCKS 2>/dev/null || iptables -t nat -F REDSOCKS
iptables -t nat -A REDSOCKS -p tcp -j REDIRECT --to-ports "$REDSOCKS_PORT"

# Cegat trafik dari host (OUTPUT)
iptables -t nat -C OUTPUT -p tcp -d "$ZT_SUBNET" -j REDSOCKS 2>/dev/null || \
    iptables -t nat -A OUTPUT -p tcp -d "$ZT_SUBNET" -j REDSOCKS

# Cegat trafik dari container Docker lain (PREROUTING)
iptables -t nat -C PREROUTING -p tcp -d "$ZT_SUBNET" -j REDSOCKS 2>/dev/null || \
    iptables -t nat -A PREROUTING -p tcp -d "$ZT_SUBNET" -j REDSOCKS

echo "[READY] ZeroTier Transparent Proxy aktif untuk host dan container lokal"
wait
