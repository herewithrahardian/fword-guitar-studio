# Instalasi & menjalankan F WORD (iOS)

## Kebutuhan

- Mac dengan **Xcode 16 atau lebih baru** (SDK iOS 18).
- iPhone dengan iOS 18+ atau simulator iOS 18.
- Akun Apple (gratis cukup untuk menjalankan di perangkat sendiri).
- Opsional: [XcodeGen](https://github.com/yonaskolb/XcodeGen) jika ingin membuat ulang project dari `project.yml`.

Tidak ada dependensi Swift pihak ketiga, jadi tidak perlu CocoaPods atau resolusi paket dari internet. Satu-satunya paket adalah `Packages/FWordCore` (lokal).

## Langkah

1. Clone repo, lalu buka `FWord.xcodeproj`.
   - Atau buat ulang project: `brew install xcodegen` lalu `xcodegen generate` di folder repo.
2. Pilih target **FWord** → tab *Signing & Capabilities* → pilih *Team* Anda. Jika bundle ID `app.fword.studio` sudah dipakai, ganti dengan milik Anda (mis. `com.namaanda.fword`).
3. Pilih iPhone atau simulator iOS 18, tekan **Run** (⌘R).
4. Tes: **Product → Test** (⌘U) menjalankan `FWordTests` (aplikasi), `FWordUITests` (tur UI dengan screenshot) dan `FWordCoreTests` (mesin inti).

Tes mesin inti juga bisa dijalankan tanpa Xcode, di macOS atau Linux:

```bash
cd Packages/FWordCore
```

```bash
swift test
```

## Pertama kali dipakai

- Tanpa konfigurasi apa pun, **Generate** memakai *Local Generator* (offline). Lagu diberi label "Local Generator".
- Untuk Cloud AI: jalankan server di `backend/` ([BACKEND.md](BACKEND.md)), lalu di **Settings** isi alamat server, (opsional) access token server, aktifkan *Use Cloud AI*, tekan *Test connection*.
- Server lokal di Mac untuk simulator: `http://127.0.0.1:8787`. Untuk iPhone fisik di Wi-Fi yang sama: `http://<IP-Mac>:8787` (jalankan server dengan `HOST=0.0.0.0`); iOS akan meminta izin *Local Network*. Untuk produksi gunakan `https://`.

## Build tanpa Mac (GitHub Actions)

Workflow `.github/workflows/build.yml` berjalan otomatis di setiap push ke `main` (atau manual: tab **Actions** → *Build & Test* → *Run workflow*). Ia memakai Mac milik GitHub, gratis untuk menit Actions yang termasuk paket akun Anda, dan tidak butuh akun Apple Developer karena build simulator tidak perlu signing.

Hasil setiap run ditulis ke branch `ci-results`: `REPORT.md` (ringkasan), `app.log`, `test-summary.json` dan folder `screenshots/` (satu screenshot per halaman dari tes UI).

Build ini **tidak** menghasilkan aplikasi yang bisa dipasang di iPhone fisik; untuk itu tetap dibutuhkan signing: Xcode di Mac (langkah di atas), TestFlight (Apple Developer Program berbayar), atau sideload. Workflow juga membuat `FWord.ipa` (build iPhone tanpa tanda tangan) dan menerbitkannya di Releases sebagai *latest-build*; pasang dengan Sideloadly dari Windows — lihat [SIDELOAD.md](SIDELOAD.md).

Target aplikasi memakai mode bahasa Swift 5 untuk menghindari error strict-concurrency Swift 6.
