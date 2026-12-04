# Aegis

Browser ujian aman untuk Android (dan iOS, menyusul), sejenis Safe Exam Browser.
Siswa memindai QR code dari pengawas, lalu Aegis membuka halaman ujian dalam
mode terkunci.

## Fitur (Android)

- **Screen pinning (lock task)**: siswa tidak bisa pindah aplikasi. Ujian baru
  dimuat setelah layar tersemat.
- **Blokir tangkapan & rekam layar** (`FLAG_SECURE`) di seluruh aplikasi, termasuk
  thumbnail di menu Recent dan casting. Layar tetap menyala selama ujian.
- **Quit password wajib**: sesi ujian hanya bisa diakhiri dengan quit password
  dari dosen. QR tanpa quit password ditolak.
- **Deteksi pelanggaran**: sematan dilepas, panel notifikasi ditarik, dialog
  sistem, atau aplikasi ditinggalkan. Muncul layar merah yang hanya bisa
  ditutup dengan quit password.
- **Sesi tahan tutup paksa**: sesi ujian disimpan di perangkat. Kalau aplikasi
  ditutup paksa, Aegis langsung kembali ke ujian saat dibuka lagi, dan
  kejadian itu dicatat sebagai pelanggaran.
- **Batas percobaan password**: setelah 3 kali salah, input dikunci 30 detik,
  dan durasinya berlipat dua untuk setiap kesalahan berikutnya.
- **Whitelist domain**: navigasi ke host di luar `allowedHosts` diblokir.
- **Sesi bersih**: cookie, cache, local storage, dan clipboard dibersihkan saat
  mulai dan selesai ujian.

- **Config key di user agent**: setiap request membawa
  `Aegis/1.0 AegisConfigKey/<sha256>`, sehingga server ujian bisa menolak akses
  dari browser biasa atau dari konfigurasi palsu.
- Aksi teks "Terjemahkan/Telusuri" ke aplikasi lain dinonaktifkan, dan
  split-screen/PiP dimatikan.

## Membuat QR ujian (untuk pengawas)

```sh
dart run tool/make_qr.dart --name "UTS Kalkulus" \
  --url "https://lms.example.ac.id/mod/quiz/view.php?id=42" \
  --hosts "lms.example.ac.id,*.gstatic.com" \
  --password "kuda-lari-pagi-2026"
```

`--password` wajib diisi, minimal 8 karakter, dan **disarankan 12+ karakter**.
QR ditampilkan ke semua siswa, jadi siapa pun bisa membaca hash password dari
QR dan mencoba menebaknya di komputer. Hash memakai PBKDF2-SHA256 dengan salt
dan 100.000 iterasi, sehingga menebak password panjang tidak praktis, tetapi
password pendek atau umum tetap berisiko. Pakai password baru untuk setiap ujian.

Baris terakhir yang dicetak (`aegis:...`) dimasukkan ke generator QR mana pun.
Format QR: `aegis:` + base64url dari JSON berikut:

| Field              | Wajib | Keterangan                                                    |
|--------------------|-------|---------------------------------------------------------------|
| `v`                | ya    | Versi format, saat ini `1`                                     |
| `url`              | ya    | URL awal ujian, harus `https://`                               |
| `name`             | tidak | Nama ujian di bilah atas                                       |
| `allowedHosts`     | tidak | Host yang boleh dibuka; `*.domain` = domain + subdomain. Default: host dari `url` |
| `quitPassword`     | ya    | `{"alg":"pbkdf2-sha256","iter":…,"salt":…,"hash":…}` (base64url), quit password untuk keluar/melanjutkan |

Halaman ujian biasanya memuat aset dari host lain (CDN, font, login SSO).
Tambahkan host-host itu ke `allowedHosts`, lalu uji dulu sebelum ujian.

**Memverifikasi di server (opsional):** cocokkan user agent dengan
`AegisConfigKey/<ConfigKey>` yang dicetak oleh `make_qr.dart`.

## Pengembangan

Prasyarat (sudah terpasang di PC ini): Flutter SDK (`%USERPROFILE%\dev\flutter`),
JDK 17 dan Android SDK command-line tools (via scoop).

```sh
flutter pub get
flutter test          # unit test parser konfigurasi
flutter analyze
flutter run           # dengan HP Android tersambung via USB (USB debugging aktif)
flutter build apk --release
```

Di HP uji, aktifkan **Sematkan aplikasi / App pinning** (Pengaturan > Keamanan)
bila dialog sematkan tidak muncul.

### Struktur

- `lib/models/exam_config.dart`: format QR, validasi, whitelist host
- `lib/models/quit_password.dart`: hash PBKDF2 quit password
- `lib/services/session_store.dart`: penyimpanan sesi ujian aktif + log pelanggaran
- `lib/services/lockdown_service.dart`: channel `aegis/lockdown` ke native
- `lib/screens/`: beranda, pemindai QR, layar ujian
- `android/app/src/main/kotlin/.../MainActivity.kt`: pinning, FLAG_SECURE, deteksi fokus
- `tool/make_qr.dart`: pembuat isi QR untuk pengawas

## Keterbatasan & rencana

- **iOS belum dikunci.** Butuh Mac + Xcode untuk build, Apple Developer Program,
  dan entitlement *Automatic Assessment Configuration* (`AEAssessmentSession`)
  yang harus diminta ke Apple. Saat ini aplikasi iOS hanya menampilkan pesan
  "belum tersedia".
- Screen pinning tanpa *device owner* bisa dilepas oleh siswa (tahan Back +
  Overview). Aegis mendeteksi hal ini sebagai pelanggaran, tetapi tidak bisa
  mencegahnya. Penguncian penuh butuh perangkat yang di-provision (MDM/device owner).
- Whitelist hanya memeriksa navigasi halaman utama, bukan iframe atau sub-resource.
- Belum ada pelaporan pelanggaran ke server; sejauh ini hanya ditampilkan di perangkat.
- Tanpa *device owner*, siswa tetap bisa menghapus (uninstall) aplikasi atau
  menghapus datanya lewat Pengaturan, sehingga sesi tersimpan ikut hilang.
- Blokir screenshot belum berlaku di iOS (iOS tidak menyediakan pemblokiran
  screenshot yang setara).
