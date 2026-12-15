# F WORD — AI Guitar Melody Studio

Aplikasi iPhone (iOS 18+, Swift + SwiftUI) untuk membuat, mengedit, memainkan, melatih dan mengekspor **melodi gitar tunggal** (satu garis melodi monofonik, tanpa drum/bass/piano/vokal).

- **Generate** — semua parameter dari spesifikasi (genre, mood, style, key, scale, tempo, birama, panjang, tingkat kesulitan, jenis gitar, tuning, capo). Komposisi dibuat oleh **Claude** lewat server Anda sendiri, atau oleh **Local Generator** (offline, rule-based — selalu diberi label jelas, tidak pernah diklaim sebagai AI).
- **Studio** — notasi balok + TAB yang digambar dari satu sumber data, selalu sinkron. Ketuk not untuk mengubah pitch, senar/fret, durasi, teknik; tambah, hapus, geser; undo/redo.
- **Virtual guitar** — synthesizer gitar physical-model sendiri (Clean, Acoustic, Nylon, Overdrive, Distortion) di AVAudioEngine, highlight not & fret yang sedang berbunyi, auto-scroll, loop, count-in, metronom opsional.
- **Practice** — layar penuh, kecepatan 50–150 %, loop bagian/bar, count-in, mulai dari bar yang diketuk.
- **My Library** — SwiftData, offline: simpan, buka, putar, ganti nama, duplikat, hapus, cari.
- **Export** — MIDI, MusicXML, PDF (notasi + TAB), WAV (hanya gitar).

## Struktur

| Folder | Isi |
|---|---|
| `Packages/FWordCore/` | Mesin inti Swift murni (tanpa UIKit): model, teori musik, fretboard mapping, generator lokal, validator, editor + undo, layout notasi, synthesizer, eksportir MIDI/MusicXML/WAV, kontrak AI. Diuji dengan XCTest (44 tes). |
| `App/` | Aplikasi SwiftUI: 5 tab, renderer notasi (Canvas + font Bravura), PlaybackController (AVAudioEngine), SwiftData, ekspor PDF, layanan backend. |
| `AppTests/` | Tes aplikasi (klien backend & fallback lokal, dengan URLProtocol stub). |
| `UITests/` | Tes UI: menjalankan aplikasi di simulator melewati semua halaman dan menyimpan screenshot. |
| `.github/workflows/build.yml` | Build & tes otomatis di Mac milik GitHub Actions (tanpa Mac sendiri). |
| `FWord.xcodeproj` | Project Xcode, digenerate dari `project.yml` dengan XcodeGen. |
| `backend/` | Server AI Node.js + TypeScript (`POST /v1/generate`, `GET /health`) yang memanggil Claude. 28 tes. |
| `tools/contract-fixtures/` | Menulis fixture JSON dari core Swift untuk tes kontrak backend. |
| `docs/` | Panduan instalasi, backend, kontrak AI, laporan tes, daftar fitur. |

## Mulai cepat

1. **Tanpa Mac:** unduh `FWord.ipa` dari Releases (*latest-build*) dan pasang di iPhone dari PC Windows dengan Sideloadly — [docs/SIDELOAD.md](docs/SIDELOAD.md).
   **Dengan Mac:** buka `FWord.xcodeproj` di Xcode 16 atau lebih baru → pilih tim signing → Run di iPhone/simulator iOS 18. Detail: [docs/INSTALL.md](docs/INSTALL.md).
2. Tanpa server, aplikasi langsung bisa dipakai dengan Local Generator.
3. Untuk Cloud AI, jalankan `backend/` (lihat [docs/BACKEND.md](docs/BACKEND.md)), lalu isi alamat server di **Settings**.

Dokumen lain: [kontrak AI](docs/AI_CONTRACT.md) · [laporan tes](docs/TEST_REPORT.md) · [fitur yang sudah & belum terverifikasi](docs/FEATURES.md) · [lisensi](LICENSES.md).

## Build tanpa Mac

Setiap push ke `main` menjalankan [workflow GitHub Actions](.github/workflows/build.yml) di Mac milik GitHub (Xcode 16.4, SDK iOS 18.5): tes core, tes backend, build aplikasi, tes aplikasi dan tes UI di simulator iPhone. Hasilnya (laporan + screenshot) ditulis ke branch `ci-results`. Status terakhir: **51 tes di simulator lolos** (44 core + 6 app + 1 UI tour), 28 tes backend lolos — lihat [docs/TEST_REPORT.md](docs/TEST_REPORT.md).

| Home | Generate | Studio | Editor not | Practice | Library |
|---|---|---|---|---|---|
| ![Home](docs/screenshots/home.png) | ![Generate](docs/screenshots/generate.png) | ![Studio](docs/screenshots/studio.png) | ![Editor](docs/screenshots/note-editor.png) | ![Practice](docs/screenshots/practice.png) | ![Library](docs/screenshots/library.png) |

Screenshot diambil otomatis dari simulator iPhone 17 Pro (iOS 26.2) oleh tes UI.

> Catatan jujur: aplikasi sudah dikompilasi dan dijalankan di **simulator**, belum di iPhone fisik. Suara (AVAudioEngine) di simulator tidak didengar oleh siapa pun, dan Cloud AI belum pernah dicoba dengan Claude sungguhan — lihat [docs/FEATURES.md](docs/FEATURES.md).
