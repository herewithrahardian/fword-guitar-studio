# Laporan tes

Tanggal: 15 Desember 2026. Lingkungan: container Linux (Ubuntu 24.04) di cloud, **tanpa macOS/Xcode**.

## Ringkasan

| Bagian | Cara dites | Hasil |
|---|---|---|
| Mesin inti `FWordCore` (Swift) | `swift test` dengan Swift 6.0.3 di Linux | **44 tes, 0 gagal** |
| Backend (Node 22 + TypeScript) | `npm test` (`tsc` + `node --test`) | **28 tes, 0 gagal** |
| Request ke API Anthropic | Panggilan SDK ditangkap dengan `fetch` palsu (tanpa memanggil API) | Body sesuai: `claude-opus-5-5`, streaming, `thinking: adaptive`, `effort: high`, `fallbacks: "default"` + header beta, `output_config.format` = skema JSON lagu |
| Aplikasi iOS (`App/`, 3.300 baris SwiftUI) | `swiftc -parse` per file | Sintaks valid. **Belum dikompilasi atau dijalankan** (butuh SDK iOS / Xcode). |
| Tes aplikasi (`AppTests/`) | — | Ditulis, **belum dijalankan**. |
| Project Xcode | XcodeGen 2.42.0 | Berhasil digenerate; resources (font, lisensi, asset catalog) dan paket lokal terhubung; skema menjalankan `FWordTests` + `FWordCoreTests`. Belum dibuka di Xcode. |

## Tes mesin inti (44)

| Kelompok | Tes |
|---|---|
| Teori (4) | key signature, ejaan nada per key, skala, birama |
| Fretboard mapper (9) | setiap kandidat menghasilkan pitch yang benar; senar standar; capo + Drop D + Eb; nada di luar jangkauan dipindah oktaf; run skala tetap dalam satu posisi (rentang fret ≤ 4); run dua oktaf dengan sedikit perpindahan posisi; legato tetap di satu senar; teknik mustahil dihapus; beginner di posisi rendah |
| Generator lokal (9) | semua kombinasi genre × mood × style menghasilkan lagu valid & bisa dimainkan; panjang custom dan tempo ekstrem; capo 0–12 dan tuning custom; seed deterministik; label "Local Generator" (bukan AI); ≥ 90 % nada dalam skala; beginner lebih sederhana; struktur section; validasi request |
| Editor (8) | edit di notasi mengubah TAB; edit di TAB mengubah pitch; fret tidak valid ditolak; tambah/hapus/geser; monofoni dipaksakan; aturan teknik; ganti tuning memetakan ulang; undo/redo |
| Layout notasi (4) | setiap bar penuh & setiap not tampil dengan durasi benar; tie melewati barline; accidental & triplet; posisi playhead monoton |
| Audio (3) | render offline semua voice terdengar & tanpa clipping/NaN; pitch not sintetis A3 = 220 Hz ±4; jadwal loop, count-in, hanya gitar (+ klik metronom opsional) |
| Ekspor (3) | MIDI round-trip (jumlah not, tempo, birama, program gitar); MusicXML well-formed, jumlah not dan total durasi per staff cocok; header & panjang WAV |
| Kontrak AI (4) | round-trip lagu ↔ kontrak; contoh event dari spesifikasi; output AI buruk diperbaiki atau ditolak; request membawa rentang yang bisa dimainkan |

## Tes backend (28)

- **Validator (13)** — 4 fixture yang dibuat oleh core Swift aplikasi (4/4, 6/8 + capo, Drop D solo blues, 3/4 Eb Standard 32 bar) lolos validasi server; penolakan bar/tempo/birama salah, nada di luar jangkauan, chord & tumpang tindih, timing di luar grid, not melewati akhir, aturan teknik, section; triplet desimal diterima; nada di luar key hanya peringatan.
- **Composer (7)** — lagu valid dikembalikan dengan model yang menjawab; lagu rusak dikirim kembali ke Claude sekali (giliran assistant dipertahankan); menyerah setelah satu perbaikan gagal; `refusal` dan `max_tokens` ditangani; error SDK dipetakan tanpa membocorkan kredensial; normalisasi; prompt memuat semua parameter dan aturan orisinalitas.
- **Server HTTP (8)** — `/health`; `/v1/generate` sukses; token salah → 401; request tidak valid, JSON rusak, body terlalu besar ditolak sebelum memanggil Claude; error diteruskan sebagai JSON; rate limit; reset jendela rate limit; 404/405.

## Pemeriksaan manual

- Melodi lokal dicetak sebagai TAB ASCII dan diperiksa: bisa dimainkan, teknik masuk akal.
- File WAV, MIDI dan MusicXML contoh dihasilkan dari core dan diperiksa strukturnya.
- Cakupan glyph font Bravura untuk semua simbol yang dipakai renderer diperiksa dengan fontTools.

## Belum dites (perlu Mac dengan Xcode)

1. Kompilasi dan jalankan aplikasi di simulator/iPhone iOS 18.
2. `FWordTests` (klien backend dengan URLProtocol stub, fallback lokal).
3. Tampilan notasi/TAB di layar, highlight saat playback, auto-scroll, landscape.
4. Audio nyata lewat AVAudioEngine (latensi, sinkronisasi visual, interupsi audio).
5. SwiftData (simpan/buka/hapus), share sheet, render PDF.
6. Generate sungguhan lewat Claude (butuh kredensial Anthropic di server).
