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
4. Tes: **Product → Test** (⌘U) menjalankan `FWordTests` (aplikasi) dan `FWordCoreTests` (mesin inti).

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

## Kemungkinan masalah saat build pertama

Lapisan aplikasi belum pernah dikompilasi (ditulis tanpa Xcode). Jika ada error compile, kemungkinan besar kecil (nama API SwiftUI, anotasi konkurensi). Mesin inti `FWordCore` sudah terkompilasi dan teruji, jadi perbaikan hanya di folder `App/`. Target aplikasi memakai mode bahasa Swift 5 untuk menghindari error strict-concurrency Swift 6.
