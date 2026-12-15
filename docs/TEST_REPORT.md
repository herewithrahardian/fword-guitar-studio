# Laporan tes

Tanggal: 15 Desember 2026.

Dua lingkungan dipakai:

- **Container Linux** (Ubuntu 24.04, Swift 6.0.3, Node 22) — untuk menulis kode, tes core dan tes backend.
- **GitHub Actions `macos-15`** — Xcode 16.4 (Swift 6.1.2, SDK iOS 18.5), simulator **iPhone 17 Pro, iOS 26.2**. Workflow: [`.github/workflows/build.yml`](../.github/workflows/build.yml). Hasil tiap run ada di branch `ci-results`.

## Ringkasan

| Bagian | Cara dites | Hasil |
|---|---|---|
| Mesin inti `FWordCore` | `swift test` di Linux **dan** di macOS (CI), plus di simulator iOS lewat skema Xcode | **44 tes, 0 gagal** di ketiganya |
| Backend (Node 22 + TypeScript) | `npm test` (`tsc` + `node --test`) di Linux dan CI | **28 tes, 0 gagal** |
| Request ke API Anthropic | Panggilan SDK ditangkap dengan `fetch` palsu (tanpa memanggil API) | Body sesuai: `claude-opus-5-5`, streaming, `thinking: adaptive`, `effort: high`, `fallbacks: "default"` + header beta, `output_config.format` = skema JSON lagu |
| Aplikasi iOS (`App/`) | `xcodebuild test` di CI, SDK iOS 18.5, target iOS 18.0 | **Build berhasil**, 0 error. Sisa 1 warning dari asset catalog untuk model simulator baru (tidak berpengaruh). |
| Tes aplikasi `FWordTests` | Simulator | **6 tes, 0 gagal** |
| Tes UI `FWordUITests` | Simulator, aplikasi sungguhan dijalankan | **1 tes (tur semua halaman), 0 gagal** |
| **Total di simulator** | | **51 tes, 0 gagal** |

## Riwayat build CI

| Commit | Hasil | Yang diperbaiki |
|---|---|---|
| `faad204` | Gagal compile | `AppModel` memanggil initializer `@MainActor` di argumen default. |
| `2a54f6a` | Gagal compile | Renderer mencampur `Double?` dan `CGFloat` di operator `??`. |
| `a854c33` | **Lolos** (50 tes) | — |
| `1ba7e17` | Tes UI gagal di langkah menu | XCUITest di iOS 26 tidak bisa "scroll to visible" ke menu toolbar; sekarang diketuk lewat koordinat. Screenshot pertama menunjukkan 3 bug tampilan (di bawah). |
| `6b4b61c` | **Lolos** (51 tes) | Bug tampilan diperbaiki. |

## Bug yang ditemukan lewat screenshot simulator (sudah diperbaiki)

1. Tombol durasi di editor not menampilkan kotak "?" — font sistem tidak punya simbol Unicode not 1/32, 1/16, 1/2 dan 1. Sekarang memakai label teks `1/32 … 1`.
2. Not yang dipilih tidak diberi highlight di notasi (hanya rest yang di-highlight).
3. Not yang sangat tinggi menabrak label section (mis. "CHORUS") dan bisa keluar dari batas sistem. Sekarang tiap baris notasi menambah ruang di atas paranada sesuai not tertingginya.
4. Placeholder alamat server di Settings tampil sebagai link biru (SwiftUI mengubah URL di teks menjadi link). Sekarang memakai teks verbatim.

## Tur UI (`UITests/ScreenshotTourTests.swift`)

Tes ini menjalankan aplikasi sungguhan dan memeriksa alur utama dari awal sampai akhir:

1. Home tampil; Studio kosong menampilkan "No melody open".
2. Generate → **GENERATE MELODY** (Local Generator, karena simulator tidak punya server AI) → aplikasi pindah ke Studio, notasi + TAB tampil.
3. **Play** → tombol berubah menjadi **Pause** (playback berjalan); highlight not dan playhead terlihat di screenshot.
4. Ketuk not di notasi → panel editor terbuka untuk not itu.
5. Practice mode terbuka dan tertutup.
6. Menu lagu → **Save to Library** → lagu muncul di My Library.
7. Settings tampil (atas dan bawah); Studio diputar ke landscape.

Screenshot pilihan disimpan di [`docs/screenshots/`](screenshots/); set lengkap dari run terakhir ada di branch `ci-results`.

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

## Tes aplikasi (6)

Klien backend dengan `URLProtocol` stub: request membawa token bearer dan kontrak yang benar; lagu dari server diberi label Cloud AI; error server → fallback ke Local Generator dengan alasan; offline → fallback; lagu rusak dari server → fallback; `GET /health` memeriksa versi kontrak.

## Tes backend (28)

- **Validator (13)** — 4 fixture yang dibuat oleh core Swift aplikasi (4/4, 6/8 + capo, Drop D solo blues, 3/4 Eb Standard 32 bar) lolos validasi server; penolakan bar/tempo/birama salah, nada di luar jangkauan, chord & tumpang tindih, timing di luar grid, not melewati akhir, aturan teknik, section; triplet desimal diterima; nada di luar key hanya peringatan.
- **Composer (7)** — lagu valid dikembalikan dengan model yang menjawab; lagu rusak dikirim kembali ke Claude sekali (giliran assistant dipertahankan); menyerah setelah satu perbaikan gagal; `refusal` dan `max_tokens` ditangani; error SDK dipetakan tanpa membocorkan kredensial; normalisasi; prompt memuat semua parameter dan aturan orisinalitas.
- **Server HTTP (8)** — `/health`; `/v1/generate` sukses; token salah → 401; request tidak valid, JSON rusak, body terlalu besar ditolak sebelum memanggil Claude; error diteruskan sebagai JSON; rate limit; reset jendela rate limit; 404/405.

## Pemeriksaan manual

- Melodi lokal dicetak sebagai TAB ASCII dan diperiksa: bisa dimainkan, teknik masuk akal.
- File WAV, MIDI dan MusicXML contoh dihasilkan dari core dan diperiksa strukturnya.
- Cakupan glyph font Bravura untuk semua simbol yang dipakai renderer diperiksa dengan fontTools.
- Screenshot simulator diperiksa satu per satu: posisi not di paranada cocok dengan fret di TAB (mis. senar B fret 8 = G4, ditulis G5 dengan kunci G 8vb).

## Belum dites

1. **iPhone fisik** — semua tes berjalan di simulator. Belum ada yang memasang aplikasi di perangkat sungguhan.
2. **Suara** — playback berjalan di simulator (tombol berubah, playhead bergerak), tetapi suaranya tidak didengar oleh manusia; latensi dan interupsi audio (telepon, headphone dicabut) belum dicoba.
3. **Simulator iOS 18** — CI memakai simulator iOS 26.2 dengan SDK iOS 18.5 dan target iOS 18.0; belum dijalankan di simulator iOS 18.x.
4. **Ekspor dari UI** — MIDI/MusicXML/WAV dites di core; render PDF dan share sheet belum dijalankan oleh tes.
5. **Generate sungguhan lewat Claude** — butuh server dengan kredensial Anthropic.
6. Edit lanjutan dari UI (ganti pitch/fret/teknik lewat tombol panel) — panel terbuka di tes UI, tetapi tombolnya belum diketuk oleh tes; logikanya dites di core.
