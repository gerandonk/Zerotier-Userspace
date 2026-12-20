# ZeroTier Userspace Transparent Proxy (`zt-redsock`)

Solusi menjalankan jaringan **ZeroTier** di dalam Docker **tanpa memerlukan `/dev/net/tun` maupun modul kernel TUN/TAP**. 

Image berbasis Alpine Linux (multi-arch: `linux/arm/v7` dan `linux/arm64`) ini menggabungkan:
* **`libzt` + `pypylon`**: Menjalankan stack jaringan ZeroTier sepenuhnya di *userspace* sebagai SOCKS5 proxy untuk akses **outbound dinamis** ke seluruh IP & port di jaringan ZeroTier.
* **`redsocks` + `iptables`**: Mencegat trafik TCP menuju subnet ZeroTier secara transparan sehingga aplikasi di host maupun container Docker lain dapat mengakses IP ZeroTier secara langsung tanpa konfigurasi proxy manual.
* **`Zerotier-port-forward`** *(Opsional)*: Mengekspos port lokal host ke jaringan ZeroTier untuk akses **inbound**.

---

## Fitur Utama
* **Tanpa `/dev/net/tun`**: Cocok untuk unprivileged LXC, RouterOS container, SBC dengan custom kernel, atau VPS yang tidak mengaktifkan `CONFIG_TUN`.
* **Outbound Transparan & Dinamis**: Langsung jalankan `ssh`, `curl`, atau koneksi aplikasi ke IP ZeroTier mana pun (`10.147.x.x`) dari host maupun container Docker lain.
* **Inbound Port Forwarding**: Dapat meneruskan port dari jaringan ZeroTier ke port lokal host.
* **Ringan & Multi-Arch**: Dibangun di atas `python:3.11-alpine` dan mendukung arsitektur **ARMv7** serta **ARM64/v8**.

---

## Prasyarat
1. **Docker & Docker Compose** (mendukung format Compose v2.4+).
2. **Kernel Host** mendukung `iptables` NAT (`iptable_nat` dan `xt_REDIRECT`).
3. **Parameter Kernel `route_localnet=1`** (dibutuhkan jika ingin container Docker lain di host yang sama ikut mengakses jaringan ZeroTier).

---

## Cara Penggunaan (Docker Compose v2.4)

1. Simpan konfigurasi berikut sebagai `docker-compose.yml`:

```yaml
version: "2.4"

services:
  zt-redsock:
    image: gerandonk/zt-redsock:latest
    container_name: zt-redsock
    restart: unless-stopped
    network_mode: host
    cap_add:
      - NET_ADMIN
    sysctls:
      - net.ipv4.conf.all.route_localnet=1
      - net.ipv4.conf.default.route_localnet=1
    environment:
      - ZT_NETWORK_ID=8056c2e21c000001
      - ZT_SUBNET=10.147.17.0/24
      # Opsional: format <PORT_DI_ZEROTIER>:<PORT_LOKAL> (pisahkan dengan spasi atau koma)
      - ZT_INBOUND_FORWARDS=2222:22 8080:80
    volumes:
      - zt_identity:/var/lib/zerotier-id

volumes:
  zt_identity:
```

2. Jalankan container:
```bash
docker-compose up -d
```

3. Cek log untuk melihat **Node ID** ZeroTier yang terbuat, lalu buka dashboard **ZeroTier Central** dan centang **Auth** pada node baru tersebut:
```bash
docker logs -f zt-redsock
```

> **Catatan tentang `sysctls`:** Jika versi Docker daemon di mesin Anda menolak opsi `sysctls` saat menggunakan `network_mode: host`, hapus blok `sysctls` dari `docker-compose.yml` dan jalankan perintah ini di host:
> ```bash
> echo -e "net.ipv4.conf.all.route_localnet=1\nnet.ipv4.conf.default.route_localnet=1" | sudo tee /etc/sysctl.d/99-zt-redsocks.conf && sudo sysctl --system
> ```

---

## Konfigurasi Environment Variables

| Variabel | Wajib | Default | Keterangan |
| :--- | :---: | :---: | :--- |
| `ZT_NETWORK_ID` | **Ya** | - | ID Jaringan ZeroTier (16 karakter hex). |
| `ZT_SUBNET` | **Ya** | - | Subnet CIDR jaringan ZeroTier Anda (misal `10.147.17.0/24`). |
| `ZT_INBOUND_FORWARDS` | Tidak | *(kosong)* | Daftar port inbound dengan format `<PORT_ZT>:<PORT_LOKAL>`, dipisah spasi atau koma. |
| `SOCKS_PORT` | Tidak | `1080` | Port lokal untuk SOCKS5 proxy internal (`pypylon`). |
| `REDSOCKS_PORT` | Tidak | `12345` | Port lokal untuk transparent redirector (`redsocks`). |

---

## Pengujian Koneksi

Karena mekanisme ini bekerja di level soket TCP (`redsocks` + `libzt`), pengujian harus menggunakan protokol TCP (bukan ICMP `ping`):

* **Dari Host:**
  ```bash
  # Cek port terbuka
  nc -zv 10.147.17.50 22

  # Langsung SSH atau akses HTTP tanpa setting proxy
  ssh user@10.147.17.50
  curl -I http://10.147.17.50:8080
  ```

* **Dari Container Docker Lain (Bridge Network):**
  ```bash
  docker run --rm alpine sh -c "apk add -q curl && curl -I http://10.147.17.50:8080"
  ```

---

## Build Multi-Arch Sendiri (Opsional)

Jika Anda ingin membangun image sendiri untuk `linux/arm/v7` dan `linux/arm64`:

```bash
docker buildx build \
  --platform linux/arm/v7,linux/arm64 \
  -t gerandonk/zt-redsock:latest \
  --push .
```

---

## Batasan yang Perlu Diketahui
* **Hanya Mendukung Protokol TCP:** Perintah `ping` (ICMP) dan trafik berbasis UDP tidak akan diteruskan melalui transparent proxy ini.
* **Managed Routes:** `libzt` hanya merutekan trafik ke subnet utama jaringan ZeroTier (tidak mendukung *Managed Routes* ke subnet LAN fisik di balik node lain).
* **Keamanan Port `redsocks`:** Secara default `redsocks` mendengarkan di `0.0.0.0:12345` agar dapat menerima trafik dari bridge container Docker. Jika host terhubung langsung ke IP publik/WAN tanpa firewall eksternal, pastikan port `12345` diblokir dari interface WAN.
