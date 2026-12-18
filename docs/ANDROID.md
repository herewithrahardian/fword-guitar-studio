# F WORD untuk Android

Versi Android (Kotlin + Jetpack Compose, Android 8.0 / API 26 ke atas) memakai mesin yang sama dengan versi iPhone: kode inti Swift di-port ke Kotlin (`android/core/`) dan diuji dengan tes yang sama. Lima halaman: **Home, Generate, Studio, My Library, Settings**.

| Home | Studio | Editor not | Practice | Rekam / impor audio | Link | Library |
|---|---|---|---|---|---|---|
| ![](screenshots/android/home.png) | ![](screenshots/android/studio.png) | ![](screenshots/android/note-editor.png) | ![](screenshots/android/practice.png) | ![](screenshots/android/generate-audio.png) | ![](screenshots/android/generate-link.png) | ![](screenshots/android/library.png) |

Screenshot diambil otomatis oleh CI di emulator Pixel 6 (Android 13).

## Memasang di HP (tanpa komputer)

1. Di HP Android, buka browser (repo ini publik, tidak perlu login GitHub).
2. Buka `https://github.com/herewithrahardian/fword-guitar-studio/releases/tag/android-latest`.
3. Di bagian **Assets**, ketuk **`fword-studio.apk`** untuk mengunduh (sekitar 2 MB).
4. Buka file yang terunduh. Android akan meminta izin **"Instal aplikasi tidak dikenal"** untuk browser itu → **Setelan** → aktifkan **Izinkan dari sumber ini** → kembali → **Instal**.
5. Jika **Play Protect** memperingatkan "aplikasi tidak dikenal", pilih **Detail lainnya → Tetap instal**. Peringatan ini muncul karena aplikasi tidak berasal dari Play Store, bukan karena ada masalah yang terdeteksi.
6. Buka **F WORD** dari laci aplikasi.

`fword-studio-debug.apk` (sekitar 18 MB) adalah build debug untuk pengembangan; untuk dipakai cukup `fword-studio.apk`.

### Memperbarui

Setiap push ke `main` yang mengubah `android/` membuat build baru di release yang sama. Unduh lagi `fword-studio.apk` lalu instal; aplikasi diperbarui dan **library tetap ada**.

> Build pertama di release ini (sebelum 16 Desember 2026) ditandatangani dengan kunci lain. Jika Anda sempat memasangnya, hapus dulu sekali, lalu pasang yang baru. Setelah itu pembaruan berjalan normal.

APK ditandatangani dengan satu kunci tetap milik CI. Kunci itu dibuat sekali dan disimpan di cache GitHub Actions repo ini (tidak pernah di-commit ke git). Cache GitHub dihapus bila tidak dipakai selama 7 hari. Jika itu terjadi, build berikutnya memakai kunci baru, dan Android akan menolak pembaruan dengan pesan "Aplikasi tidak terpasang" atau "konflik paket". Hapus dulu aplikasi lama (lagu di library ikut terhapus; ekspor MusicXML dulu jika ingin menyimpannya), lalu instal yang baru. Untuk kunci yang benar-benar permanen, simpan kunci sendiri sebagai secret repo `ANDROID_KEYSTORE_B64` (keystore PKCS12 dalam base64, alias `fword`) dan `ANDROID_KEYSTORE_PASSWORD` di **Settings → Secrets and variables → Actions**. Workflow akan memakainya otomatis.

Sidik jari sertifikat setiap build tertulis di `REPORT.md` pada branch `ci-results-android`.

## Yang bisa dilakukan

| Halaman | Isi |
|---|---|
| **Home** | Tombol NEW MELODY, kartu **New Blank Sheet** (lembar kosong, langsung di mode Edit), Chord Finder, mode generate yang aktif (Cloud AI atau Local Generator), lagu terakhir. |
| **Generate → Parameters** | Genre, mood, style, key, scale, tempo, birama, panjang, difficulty, jenis gitar, tuning, capo. Tanpa server memakai **Local Generator** (offline, rule-based, diberi label jelas, tidak disebut AI). Dengan server memakai **Cloud AI** (Claude, di server Anda). Bagian **Chords**: *Auto* (lihat dan putar chord yang akan dipakai) atau *Choose chords* (pad keyboard, preset progresi, ketik chord); melodi ditulis di atas chord itu. |
| **Generate → Audio** | **Guitar / Voice**: rekam dari mikrofon (maks. 3 menit) atau impor file audio (MP3, M4A, WAV, FLAC, OGG; maks. 10 menit). Nada dibaca **di HP**, tanpa internet. **Full band**: rekam atau impor lagu dengan banyak instrumen; **di HP** garis lead gitar diikuti (drum disaring, bass diabaikan; bukan pemisahan stem), atau **di server** Demucs memisahkan stem gitar lalu basic-pitch membaca nadanya (lebih akurat). |
| **Generate → Link** | Tempel link YouTube, TikTok, Spotify, SoundCloud, Vimeo atau Instagram, dan (opsional) deskripsi singkat ("slow sad blues", "lagu galau akustik"). **Tanpa server:** HP membaca **metadata publik** (judul, artis) dari oEmbed platform, lalu daftar kata kunci & artis bawaan (**bukan AI**) menyarankan setting dan menunjukkan alasannya. Instagram tidak membagikan judul ke aplikasi tanpa kunci, jadi pakai deskripsi. **Dengan server:** *Ask the AI instead* meminta saran dari Claude. Audio dari link **tidak pernah diunduh**; melodi yang Anda generate tetap baru. |
| **Studio** | Notasi balok + TAB (font Bravura), selalu sinkron. Play/pause/stop, voice gitar, volume, kecepatan, loop bar, count-in, metronom. Ketuk not untuk mengubah pitch, fret, senar, durasi, teknik, bend; tambah, hapus, geser; undo/redo. Chord tampil di atas paranada dan dimainkan pad keyboard (bisa dimatikan); ketuk simbol chord → **Change Chord** (melodi pindah ke nada chord baru yang terdekat, atau *Keep notes*); menu → **Chords…** untuk daftar, tambah/hapus, dan ganti seluruh progresi. Ekspor **MIDI, MusicXML, PDF, WAV** lewat menu bagikan Android. |
| **Practice** | Layar penuh: loop bagian atau bar, bar sebelum/berikutnya, kecepatan 50–150 %, klik metronom. |
| **My Library** | Simpan, buka, putar, ganti nama, duplikat, hapus. Disimpan offline di HP. |
| **Settings** | Alamat server, token server (dienkripsi dengan Android Keystore), tes koneksi, Cloud AI on/off, default voice, count-in, volume metronom, auto-scroll, ukuran notasi, lisensi. |

Ekspor Guitar Pro tidak ada dan tidak ditampilkan.

## Server (opsional)

Generate offline, rekam/impor audio di HP, editor, playback, practice, library dan ekspor berjalan **tanpa server**. Server dibutuhkan untuk tiga hal: **Cloud AI**, **Full band mode server** dan saran link dari **AI** (saran link di HP tidak butuh server). Cara menjalankannya ada di [BACKEND.md](BACKEND.md). Setelah server berjalan, isi alamatnya di **Settings → F WORD server address** (contoh: `http://192.168.1.20:8787` di Wi-Fi yang sama, dengan server dijalankan memakai `HOST=0.0.0.0`, atau alamat HTTPS jika di-deploy), lalu ketuk **Test connection**.

API key Anthropic hanya ada di server. Aplikasi hanya menyimpan token akses opsional untuk server Anda sendiri.

## Build sendiri

Butuh JDK 17 atau lebih baru dan Android SDK (platform 35).

```bash
cd android
```

```bash
./gradlew :core:test :app:testDebugUnitTest :app:assembleRelease
```

APK ada di `android/app/build/outputs/apk/release/app-release.apk`. Tanpa variabel `FWORD_KEYSTORE`, build lokal ditandatangani dengan kunci debug Anda sendiri.

## Struktur

| Folder | Isi |
|---|---|
| `android/core/` | Port Kotlin dari `FWordCore`: model, teori, fretboard mapper, generator lokal, validator, editor + undo, layout notasi, synth gitar, eksportir MIDI/MusicXML/WAV, transkripsi audio (YIN + segmentasi not), kontrak AI. JVM murni, diuji dengan JUnit. |
| `android/app/` | Aplikasi Compose: 5 tab, renderer notasi (Canvas + Bravura, dipakai juga untuk PDF), playback (AudioTrack), rekam (AudioRecord), dekode file (MediaCodec), library (file JSON), klien server, ekspor/bagikan (FileProvider). |
| `android/app/src/test/` | Tes JVM aplikasi: saran dari link, penyimpanan library, klien server terhadap server tiruan. |
| `android/app/src/androidTest/` | Tur UI di emulator: generate, play, ketuk not di TAB, edit + undo, practice, simpan, rekam mikrofon + transkripsi, panel full song & link, settings. Menyimpan screenshot. |
| `android/ci/` | Skrip emulator CI dan smoke test build release dengan UiAutomator. |
| `.github/workflows/android.yml` | Workflow build + tes + emulator + publikasi APK. |
