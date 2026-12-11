# Caddy reverse proxy: subdomain -> app Docker (HTTPS otomatis)

```
Internet ──HTTPS──► Caddy depan (container, port 80/443 server, sertifikat otomatis)
                     ├── web.nama.domain ──► 127.0.0.1:8080 ──HTTP──► app web
                     ├── acc.nama.domain ──► 127.0.0.1:8081 ──HTTP──► app acc
                     └── IP VPS / subdomain tak terdaftar ──► koneksi HTTPS ditolak
```

Hanya Caddy depan yang memegang HTTPS. App di belakangnya (termasuk Caddy di dalam
app seperti accounting dan pipk) cukup melayani HTTP biasa di `127.0.0.1`.
Tidak perlu nginx maupun certbot.

## Struktur file

```
docker-compose.yml              # container Caddy depan (network_mode: host)
etc/caddy/Caddyfile.example     # template daftar domain -> port app (masuk git)
etc/caddy/Caddyfile             # config asli per server, salinan template (di-.gitignore)
```

Caddy hanya membaca `etc/caddy/Caddyfile`. File itu tidak masuk git karena domain dan port
tiap server berbeda. Template-nya tetap aman di `Caddyfile.example`.

## Langkah pasang di VPS

### 1. DNS
Di panel domain, buat **A record** (dan AAAA kalau pakai IPv6) ke IP VPS:

| Name | Type | Value      |
|------|------|------------|
| web  | A    | IP_VPS     |
| acc  | A    | IP_VPS     |

Atau satu wildcard: `*  A  IP_VPS`. Cek dengan `dig +short acc.domainku.com`.
Hasilnya harus IP VPS sebelum Caddy dinyalakan: kalau belum, pengambilan sertifikat gagal.

### 2. Kosongkan port 80 dan 443
Caddy depan harus jadi satu-satunya yang memakai port 80/443 di server.
```bash
sudo ss -ltnp '( sport = :80 or sport = :443 )'   # siapa yang sedang pakai
sudo systemctl disable --now nginx                # kalau ada nginx / apache2
```
App Docker yang sebelumnya memakai 80/443 sendiri diubah di langkah 3.

### 3. Atur `.env` tiap app, lalu jalankan
Untuk app yang punya Caddy di dalamnya (accounting, pipk, dst.):

```env
SITE_ADDRESS=:80                     # Caddy app hanya HTTP
APP_URL=https://acc.domainku.com     # tetap https://, sama persis dengan alamat di browser
HTTP_PORT=8081                       # port yang dituju Caddy depan, beda per app
HTTPS_PORT=8444                      # tidak dipakai, tapi tetap dibuka: jangan 443, beda per app
BIND_ADDRESS=127.0.0.1               # WAJIB, lihat catatan di bawah
TRUSTED_PROXIES=private_ranges       # app membaca IP asli pengguna dari Caddy depan
```

Pembagian port:

| App | Domain              | HTTP_PORT | HTTPS_PORT |
|-----|---------------------|-----------|------------|
| web | web.domainku.com    | 8080      | 8443       |
| acc | acc.domainku.com    | 8081      | 8444       |
| ... | ...                 | 8082      | 8445       |

```bash
docker compose up -d                  # di folder app
curl -I http://127.0.0.1:8081         # harus ada respon
```

Kenapa nilainya begitu:
- **`SITE_ADDRESS=:80`**: kalau masih diisi domain, Caddy app ikut mengalihkan ke HTTPS
  dan browser kena *too many redirects*.
- **`BIND_ADDRESS=127.0.0.1`**: port app hanya bisa dicapai dari server ini. Tanpa ini Docker
  membuka port ke internet (menembus UFW), dan karena `TRUSTED_PROXIES=private_ranges`,
  siapa pun yang mengakses port itu langsung bisa memalsukan IP lewat header `X-Forwarded-For`
  (sudah dites). Lewat Caddy depan, header palsu itu dibuang dan diganti IP asli.

Untuk app Node biasa (tanpa Caddy di dalamnya), bind port ke `127.0.0.1` di `docker-compose.yml` app:
```yaml
    ports:
      - "127.0.0.1:3000:3000"   # JANGAN "3000:3000": port terbuka ke internet
```
Lalu arahkan Caddyfile ke `127.0.0.1:3000`. Kalau pakai Express dan butuh IP asli atau
`req.protocol` = https: `app.set('trust proxy', 1)`.

### 4. Copy folder ini ke VPS dan buat Caddyfile
`git clone` repo ini ke `~/proxy`, atau copy manual:
```bash
ssh user@IP_VPS 'mkdir -p ~/proxy/etc/caddy'
scp docker-compose.yml user@IP_VPS:~/proxy/
scp etc/caddy/Caddyfile.example user@IP_VPS:~/proxy/etc/caddy/
```
Di VPS, salin template, ganti `nama.domain` dengan domain asli, lalu sesuaikan port dengan
`HTTP_PORT` tiap app:
```bash
cd ~/proxy
cp etc/caddy/Caddyfile.example etc/caddy/Caddyfile
sed -i 's/nama\.domain/domainku.com/g' etc/caddy/Caddyfile
nano etc/caddy/Caddyfile
```
Opsional: isi `email` di blok paling atas Caddyfile (akun Let's Encrypt).

### 5. Firewall
```bash
sudo ufw allow OpenSSH
sudo ufw allow 80/tcp       # wajib: verifikasi Let's Encrypt + redirect ke HTTPS
sudo ufw allow 443/tcp
sudo ufw allow 443/udp      # opsional: HTTP/3
sudo ufw enable
```
Port app (8080, 8081, ...) **tidak perlu** dibuka. Kalau VPS punya firewall dari provider
(security group), buka juga 80 dan 443 di sana.

### 6. Jalankan Caddy depan
```bash
cd ~/proxy
docker compose up -d
docker compose logs -f caddy     # tunggu "certificate obtained successfully" per domain
curl -I https://acc.domainku.com
```

## Menambah app baru (misal `api.domainku.com` -> port 8082)

1. DNS: tambah A record `api` ke IP VPS (lewati kalau sudah pakai wildcard).
2. `.env` app: `HTTP_PORT=8082`, `HTTPS_PORT=8445`, sisanya seperti langkah 3. Lalu `docker compose up -d`.
3. Tambah di `etc/caddy/Caddyfile`:
   ```
   api.domainku.com {
   	reverse_proxy 127.0.0.1:8082
   }
   ```
4. Reload, tanpa downtime. Sertifikat domain baru diambil otomatis:
   ```bash
   cd ~/proxy
   docker compose exec caddy caddy reload --config /etc/caddy/Caddyfile
   ```

## Yang sudah otomatis (tidak perlu diatur)
- **HTTP -> HTTPS**: redirect 308.
- **Sertifikat**: diambil saat start/reload dan diperpanjang sendiri sebelum habis. Disimpan di
  volume `caddy-data`. Jangan jalankan `docker compose down -v`: volume terhapus dan semua
  sertifikat diminta ulang (bisa kena batas Let's Encrypt).
- **WebSocket**: jalan tanpa setting tambahan.
- **Ukuran upload dan timeout**: Caddy depan tidak membatasi. Batas yang berlaku adalah milik
  app itu sendiri (misal Caddy di app accounting: 12 MB).
- **Host tak dikenal**: akses lewat IP VPS atau subdomain yang tidak ada di Caddyfile diarahkan ke
  HTTPS lalu koneksinya ditolak, jadi tidak nyasar ke salah satu app.
- **IP asli**: `X-Forwarded-For` dari browser dibuang dan diganti IP pengguna.

## Kalau ada masalah
- Lihat log: `docker compose logs -f caddy` (dari folder `~/proxy`).
- **Container caddy restart terus, log `no such file or directory`**: `etc/caddy/Caddyfile`
  belum dibuat. Salin dari `Caddyfile.example` (langkah 4).
- **502 Bad Gateway**: app mati atau port di Caddyfile salah. Cek `docker ps` dan
  `curl -I http://127.0.0.1:<HTTP_PORT>`.
- **Sertifikat gagal**: DNS belum mengarah ke VPS, atau port 80/443 diblokir (UFW / firewall
  provider). Setelah diperbaiki Caddy mencoba ulang sendiri.
- **Too many redirects**: `SITE_ADDRESS` app masih berisi domain. Ubah ke `:80` lalu
  `docker compose up -d` di folder app.
- **`address already in use` saat `docker compose up`**: port 80/443 masih dipakai proses lain
  (langkah 2), atau `HTTPS_PORT` app masih 443.
- **Semua IP di log app terlihat sebagai 172.x.x.x**: `TRUSTED_PROXIES` app belum `private_ranges`.

Folder ini boleh diganti nama atau dipindah: nama project sudah dikunci `name: proxy` di
`docker-compose.yml`, jadi volume sertifikat tetap terpakai.
