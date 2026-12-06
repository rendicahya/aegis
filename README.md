# Aegis

Browser ujian aman untuk Android (dan iOS, menyusul), sejenis Safe Exam Browser.
Siswa memindai QR code dari pengawas, lalu Aegis membuka halaman ujian dalam
mode terkunci.

## Fitur (Android)

- **Kunci layar (screen pinning / lock task)**: siswa tidak bisa pindah
  aplikasi. Ujian baru dimuat setelah layar terkunci.
- **Blokir tangkapan & rekam layar** (`FLAG_SECURE`) di seluruh aplikasi, termasuk
  thumbnail di menu Recent dan casting. Layar tetap menyala selama ujian.
- **Quit password wajib**: sesi ujian hanya bisa diakhiri dengan quit password
  dari dosen. QR tanpa quit password ditolak.
- **Deteksi pelanggaran**: kunci layar dilepas, panel notifikasi ditarik, dialog
  sistem, atau aplikasi ditinggalkan. Muncul layar merah yang hanya bisa
  ditutup dengan quit password.
- **Batas pelanggaran** (`maxViolations`, default 3): pada pelanggaran ke-N
  ujian **dihentikan**. Halaman ujian tidak bisa dilanjutkan, HP tetap dalam
  sesi ujian, dan hanya quit password dosen yang bisa mengakhiri sesi. Ujian
  tidak berhenti otomatis, agar pelanggaran tidak bisa dipakai sebagai jalan
  keluar.
- Upaya screenshot **tidak bisa dideteksi**, hanya digagalkan: Android tidak
  memberi tahu aplikasi ber-`FLAG_SECURE` saat pengguna mencoba screenshot.
- **Sesi tahan tutup paksa**: sesi ujian disimpan di perangkat. Kalau aplikasi
  ditutup paksa, Aegis langsung kembali ke ujian saat dibuka lagi, dan
  kejadian itu dicatat sebagai pelanggaran.
- **Batas percobaan password**: setelah 3 kali salah, input dikunci 30 detik,
  dan durasinya berlipat dua untuk setiap kesalahan berikutnya.
- **Whitelist domain**: navigasi ke host di luar `allowedHosts` diblokir.
- **Sesi bersih**: cookie, cache, local storage, dan clipboard dibersihkan saat
  mulai dan selesai ujian.

- **Hanya keyboard bawaan HP, tanpa layanan aksesibilitas.** Keyboard pihak
  ketiga bisa punya pencarian internet, terjemahan, atau asisten AI sendiri,
  dan layanan aksesibilitas bisa membaca isi layar. Sebelum layar dikunci,
  Aegis memeriksa keyboard dan layanan aksesibilitas yang aktif. Kalau ada
  keyboard yang bukan bawaan HP (aplikasi sistem), atau layanan aksesibilitas
  apa pun (termasuk pembaca layar bawaan), ujian belum bisa dimulai, dan
  mahasiswa diarahkan ke pengaturan untuk mematikannya. Kalau ada yang
  diaktifkan saat ujian, misalnya lewat USB dari komputer, kejadian itu
  dicatat sebagai pelanggaran. Akibatnya mahasiswa yang memerlukan pembaca
  layar tidak bisa ujian lewat Aegis.
- **Isi layar hanya untuk alat aksesibilitas** (Android 14+): aplikasi lain
  tidak bisa membaca isi ujian lewat layanan aksesibilitas.
- **Jendela melayang aplikasi lain disembunyikan** (Android 12+), misalnya
  bubble chat.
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
  --password "kuda-lari-pagi-2026" \
  --max-violations 3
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
| `maxViolations`    | tidak | Pelanggaran ke berapa ujian dihentikan (0–99). Default `3`; `0` = tanpa batas |

Halaman ujian biasanya memuat aset dari host lain (CDN, font, login SSO).
Tambahkan host-host itu ke `allowedHosts`, lalu uji dulu sebelum ujian.

**Memverifikasi di server (opsional):** cocokkan user agent dengan
`AegisConfigKey/<ConfigKey>` yang dicetak oleh `make_qr.dart`.

## QR ujian terenkripsi (`AEGIS2:`)

Selain QR `aegis:` di atas, Aegis menerima QR yang dimulai dengan `AEGIS2:`.
Isinya **terenkripsi** (ECIES P-256 + AES-256-GCM, lalu base32): alamat halaman
ujian dan quit password (PBKDF2), yang hanya bisa dibuka oleh Aegis, sehingga
mahasiswa tidak bisa membaca dari mana soal diambil.

1. Mahasiswa memindai QR, lalu **masuk dengan akun Google** (selalu memilih akun,
   tidak memakai akun mahasiswa sebelumnya).
2. Aegis membuka halaman ujian dalam mode terkunci dan memberi tahu halaman itu
   siapa mahasiswanya dan ID HP ini (hash dari `ANDROID_ID`), lewat
   `window.__aegis`.
3. Setiap HP hanya bisa dipakai oleh satu mahasiswa per ujian.
4. Pelanggaran juga dikirim ke halaman (`window.aegisViolation(alasan)`). Saat
   batas pelanggaran tercapai, Aegis memanggil `window.aegisStopped(alasan)`.
   Halaman tetap dimuat di bawah layar "Ujian dihentikan", supaya jawaban yang
   belum terkirim masih bisa dikirim. Batasnya diambil dari field opsional `m`
   di QR (default 3, 0 = tanpa batas), dan halaman bisa membacanya di
   `window.__aegis.maxViolations`.
5. **Domain email.** QR bisa membatasi akun yang boleh ikut ujian (field
   opsional `d`: satu domain, misalnya `"kampus.ac.id"`, atau daftar domain;
   alamat email lengkap juga boleh, misalnya email dosen untuk mencoba ujian).
   Aegis menolak akun lain di layar login, sebelum HP dikunci, sehingga
   mahasiswa bisa memilih akun lagi. Server ujian juga harus menolaknya.
6. **Kunci ujian.** QR bisa membawa kunci rahasia per ujian (field opsional `k`,
   16–128 karakter base64url). Aegis meneruskannya ke halaman sebagai
   `window.__aegis.examKey`. Server ujian hanya mengizinkan mahasiswa memulai
   ujian dengan kunci itu, jadi alamat ujian yang bocor saja tidak bisa
   dipakai di browser biasa. Kunci itu hanya bisa dibaca dengan kunci privat QR
   di dalam Aegis.
7. Halaman melaporkan statusnya lewat channel `AegisBridge`. Saat keluar, Aegis
   memperingatkan bila masih ada jawaban yang belum terkirim ke server.

**Kunci privat QR** ada di `secrets.json` (tidak di-commit; ada di `.gitignore`) dan
dimasukkan saat build:

```sh
flutter run --dart-define-from-file=secrets.json
flutter build apk --release --dart-define-from-file=secrets.json
```

Tanpa itu, Aegis tetap jalan tetapi menolak QR `AEGIS2:`. Bila `secrets.json`
hilang, buat pasangan kunci baru dan ganti kunci publik di pembuat QR-nya. Kunci
itu ikut terbawa di dalam APK, jadi orang yang sangat niat bisa membongkarnya.

**Login Google.** Aplikasi Android `com.aegisexam.aegis` terdaftar di proyek
Firebase server ujian dengan SHA-1 kunci debug di PC ini (build release saat ini juga
ditandatangani dengan kunci debug). Bila APK ditandatangani dengan kunci lain,
tambahkan SHA-1-nya:
`npx firebase-tools apps:android:sha:create <app id> <sha1>`.

## Pengembangan
Prasyarat (sudah terpasang di PC ini): Flutter SDK (`%USERPROFILE%\dev\flutter`),
JDK 17 dan Android SDK command-line tools (via scoop).

```sh
flutter pub get
flutter test          # unit test parser konfigurasi
flutter analyze
flutter run --dart-define-from-file=secrets.json   # HP Android via USB
flutter build apk --release --dart-define-from-file=secrets.json
```

Di HP uji, aktifkan **Sematkan aplikasi / App pinning** (Pengaturan > Keamanan)
bila dialog kunci layar tidak muncul.

### Struktur

- `lib/models/exam_config.dart`: format QR, validasi, whitelist host
- `lib/models/quit_password.dart`: hash PBKDF2 quit password
- `lib/models/qr_crypto.dart`: dekripsi QR `AEGIS2:`
- `lib/services/google_auth.dart`: login Google untuk QR `AEGIS2:`
- `lib/services/session_store.dart`: penyimpanan sesi ujian aktif + log pelanggaran
- `lib/services/lockdown_service.dart`: channel `aegis/lockdown` ke native
- `lib/screens/`: beranda, pemindai QR, login, layar ujian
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
- Pelanggaran dilaporkan ke server hanya untuk QR `AEGIS2:`; QR lain hanya menampilkannya di perangkat.
- Tanpa *device owner*, siswa tetap bisa menghapus (uninstall) aplikasi atau
  menghapus datanya lewat Pengaturan, sehingga sesi tersimpan ikut hilang.
- Keyboard bawaan HP tetap diizinkan, termasuk fitur bawaannya (misalnya
  terjemahan di Gboard). Di bawah Android 12, jendela melayang aplikasi lain
  tidak bisa disembunyikan.
- Blokir screenshot belum berlaku di iOS (iOS tidak menyediakan pemblokiran
  screenshot yang setara).
