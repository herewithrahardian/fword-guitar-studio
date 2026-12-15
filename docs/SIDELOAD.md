# Memasang F WORD di iPhone dari PC Windows (Sideloadly)

Panduan ini untuk memasang F WORD di iPhone (iOS 18 atau lebih baru, misalnya iPhone XR dengan iOS 18.7.2) **tanpa Mac** dan **tanpa akun Apple Developer berbayar**.

## Yang dibutuhkan

- PC Windows 10/11 dan kabel USB/Lightning untuk iPhone.
- Apple ID (gratis). Disarankan memakai Apple ID cadangan, karena kata sandinya dimasukkan ke aplikasi pihak ketiga (Sideloadly).
- File `FWord.ipa` dari repo ini.

## 1. Unduh IPA

1. Buka repo di GitHub → bagian **Releases** (kanan halaman) → **F WORD – latest build (unsigned IPA)**.
2. Unduh `FWord.ipa`.

File ini dibuat otomatis oleh GitHub Actions setiap ada perubahan di `main`, dan hanya diterbitkan jika semua tes lolos. IPA ini **belum ditandatangani**; Sideloadly yang menandatanganinya dengan Apple ID Anda.

## 2. Siapkan Windows

1. Pasang **iTunes** dan **iCloud** versi dari situs Apple (apple.com), **bukan** dari Microsoft Store. Sideloadly membutuhkan driver dari versi ini.
2. Pasang **Sideloadly** dari situs resminya, `sideloadly.io`.
3. Sambungkan iPhone ke PC dengan kabel. Buka kunci iPhone dan tekan **Trust / Percayai** jika muncul pertanyaan.

## 3. Pasang dengan Sideloadly

1. Buka Sideloadly. iPhone Anda harus muncul di kolom *iDevice*.
2. Seret `FWord.ipa` ke ikon IPA di Sideloadly.
3. Isi Apple ID Anda di kolom *Apple account*.
4. Tekan **Start**. Masukkan kata sandi Apple ID dan, jika diminta, kode verifikasi dua langkah yang muncul di perangkat Apple Anda.
5. Tunggu sampai tertulis **Done**.

Sideloadly mengganti bundle ID secara otomatis agar cocok dengan Apple ID gratis; ini normal.

## 4. Izinkan aplikasi di iPhone

1. **Developer Mode** (wajib di iOS 16+): Settings → Privacy & Security → **Developer Mode** → nyalakan → iPhone akan restart → setelah restart pilih **Turn On**. Opsi ini baru muncul setelah ada aplikasi sideload yang terpasang.
2. **Percayai developer**: Settings → General → **VPN & Device Management** → pilih Apple ID Anda → **Trust**.
3. Buka **F WORD** dari Home Screen.

## Batasan Apple ID gratis

- Aplikasi **kedaluwarsa setelah 7 hari**: ikonnya tetap ada tetapi tidak bisa dibuka. Ulangi langkah 3 (pasang ulang dengan Sideloadly); lagu di My Library tetap tersimpan selama aplikasi tidak dihapus.
- Maksimal 3 aplikasi sideload aktif sekaligus per Apple ID, dan maksimal 10 App ID baru per minggu.
- Dengan Apple Developer Program berbayar (USD 99/tahun) masa berlakunya 1 tahun, atau bisa memakai TestFlight.

## Kalau ada masalah

| Gejala | Coba |
|---|---|
| iPhone tidak muncul di Sideloadly | Pastikan iTunes versi apple.com terpasang, iPhone tidak terkunci, sudah menekan *Trust*. Ganti kabel/port USB. |
| "Untrusted Developer" saat membuka aplikasi | Lakukan langkah 4.2. |
| "Developer Mode required" | Lakukan langkah 4.1. |
| Error terkait App ID / batas aplikasi | Hapus aplikasi sideload lain, atau tunggu seminggu (batas 10 App ID per minggu). |
| Aplikasi langsung tertutup setelah 7 hari | Masa berlaku habis; pasang ulang (langkah 3). |

## Yang perlu dicoba di iPhone

Aplikasi ini sudah lolos semua tes di **simulator**, tetapi belum pernah dijalankan di iPhone fisik. Hal yang paling perlu dicek, dan sangat membantu jika dilaporkan:

1. **Suara**: tekan Play di Studio. Apakah suara gitar terdengar, tanpa putus-putus? Coba voice lain (Clean, Acoustic, Nylon, Overdrive, Distortion) di pengaturan playback.
2. Highlight not dan auto-scroll mengikuti suara.
3. Edit not (pitch, fret, durasi, teknik), undo/redo.
4. Simpan ke My Library, tutup aplikasi, buka lagi.
5. Ekspor MIDI / MusicXML / PDF / WAV lewat share sheet.

Tanpa server AI, tombol Generate memakai **Local Generator** (offline, aturan musik, bukan AI). Untuk Cloud AI lihat [BACKEND.md](BACKEND.md).
