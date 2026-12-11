# Menonaktifkan nginx (tetap mati setelah restart)

Caddy depan harus jadi satu-satunya yang memakai port 80 dan 443. Kalau nginx masih menyala,
`docker compose up` di folder ini gagal dengan error `address already in use`.

Langkah di bawah mematikan nginx sekarang **dan** mencegahnya menyala lagi setelah server restart.

**Cara cepat:** `./stop-nginx.sh` menjalankan langkah 2, 3 (tanpa `mask`), 4, dan 5 sekaligus, lalu
Caddy langsung memakai port 80/443. Sebelumnya skrip itu mengecek Caddyfile dulu. Untuk kembali
ke nginx: `./start-nginx.sh`. Langkah manual di bawah tetap berguna untuk memahami apa yang
dilakukan skrip, dan untuk nginx di Docker (tidak ditangani skrip).

## 1. Cek dulu

```bash
systemctl is-active nginx                          # active = sedang jalan
ls /etc/nginx/sites-enabled                        # situs yang dilayani nginx
sudo ss -ltnp '( sport = :80 or sport = :443 )'    # proses yang memakai port 80/443
```

Semua situs di `sites-enabled` ikut mati. Kalau masih dipakai, pindahkan dulu ke Caddy
(lihat "Menambah app baru" di `README.md`).

Kalau kolom proses di hasil `ss` berisi `docker-proxy`, port itu dipakai container Docker,
bukan nginx di sistem. Lihat bagian [nginx di Docker](#nginx-di-docker).

## 2. Matikan dan nonaktifkan

```bash
sudo systemctl disable --now nginx
```

- `disable`: nginx tidak dinyalakan lagi saat boot.
- `--now`: nginx langsung dimatikan, tanpa menunggu restart.

## 3. Opsional: kunci supaya tidak bisa menyala sama sekali

```bash
sudo systemctl mask nginx
```

`disable` sudah cukup supaya nginx tetap mati setelah restart. `mask` lebih ketat: nginx tidak
bisa dinyalakan dengan cara apa pun, termasuk `systemctl start nginx` manual atau service lain
yang membutuhkannya. Pakai ini kalau nginx ternyata masih menyala setelah reboot.

## 4. Pastikan hasilnya

```bash
systemctl is-enabled nginx                         # disabled (atau masked)
systemctl is-active nginx                          # inactive
sudo ss -ltnp '( sport = :80 or sport = :443 )'    # kosong, atau hanya caddy
```

Untuk benar-benar memastikan, reboot (`sudo reboot`) lalu jalankan tiga perintah di atas lagi.

## 5. Matikan perpanjangan otomatis certbot

Kalau sertifikat lama dibuat dengan certbot, matikan juga timer perpanjangannya. Sertifikat sekarang
diurus Caddy, jadi certbot tidak dipakai lagi. Kalau dibiarkan, certbot mencoba memperpanjang
sertifikat lama lewat nginx: gagal dan memenuhi log, dan plugin nginx-nya bisa mencoba menyalakan
nginx lagi.

```bash
sudo systemctl disable --now certbot.timer               # certbot dari apt
sudo systemctl disable --now snap.certbot.renew.timer    # kalau certbot dari snap
```

Cek tidak ada timer certbot yang tersisa (hasilnya harus kosong):

```bash
systemctl list-timers | grep -i certbot
```

Kalau salah satu perintah di atas menjawab `Unit ... does not exist`, berarti certbot memang tidak
dipasang dengan cara itu. Abaikan saja.

## Apache

Kalau port 80/443 dipakai Apache, caranya sama:

```bash
sudo systemctl disable --now apache2
```

## nginx di Docker

Perintah `systemctl` di atas tidak berlaku untuk nginx yang jalan sebagai container. Cari container
yang memakai port 80/443:

```bash
docker ps --format '{{.Names}}\t{{.Ports}}' | grep -E ':(80|443)->'
```

- **Dijalankan lewat docker compose**: di folder compose-nya, jalankan `docker compose down`.
  Container dihapus, jadi tidak menyala lagi saat reboot.
- **Dijalankan lewat `docker run`**: matikan restart otomatisnya dulu, baru hentikan:
  ```bash
  docker update --restart=no <nama-container>
  docker stop <nama-container>
  ```
  Tanpa `docker update`, container dengan `--restart always` menyala lagi setelah reboot.

## Menyalakan nginx lagi

Matikan Caddy depan dulu supaya port 80/443 kosong:

```bash
cd ~/proxy && docker compose down       # jangan pakai -v: volume sertifikat ikut terhapus
sudo systemctl unmask nginx             # hanya kalau tadi di-mask
sudo systemctl enable --now nginx
sudo systemctl enable --now certbot.timer               # atau snap.certbot.renew.timer
```
