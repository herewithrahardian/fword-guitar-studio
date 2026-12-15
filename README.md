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
| `FWord.xcodeproj` | Project Xcode, digenerate dari `project.yml` dengan XcodeGen. |
| `backend/` | Server AI Node.js + TypeScript (`POST /v1/generate`, `GET /health`) yang memanggil Claude. 28 tes. |
| `tools/contract-fixtures/` | Menulis fixture JSON dari core Swift untuk tes kontrak backend. |
| `docs/` | Panduan instalasi, backend, kontrak AI, laporan tes, daftar fitur. |

## Mulai cepat

1. Buka `FWord.xcodeproj` di Xcode 16 atau lebih baru → pilih tim signing → Run di iPhone/simulator iOS 18. Detail: [docs/INSTALL.md](docs/INSTALL.md).
2. Tanpa server, aplikasi langsung bisa dipakai dengan Local Generator.
3. Untuk Cloud AI, jalankan `backend/` (lihat [docs/BACKEND.md](docs/BACKEND.md)), lalu isi alamat server di **Settings**.

Dokumen lain: [kontrak AI](docs/AI_CONTRACT.md) · [laporan tes](docs/TEST_REPORT.md) · [fitur yang sudah & belum terverifikasi](docs/FEATURES.md) · [lisensi](LICENSES.md).

> Catatan jujur: aplikasi iOS ini ditulis di lingkungan Linux tanpa Xcode. Mesin inti dan backend sudah dikompilasi dan dites; lapisan SwiftUI/AVFoundation **belum pernah dikompilasi atau dijalankan** — lihat [docs/FEATURES.md](docs/FEATURES.md).
