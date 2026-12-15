# Status fitur

Legenda: ✅ dites otomatis (unit test) · 🟢 berjalan di simulator iPhone (tes UI / dilihat di screenshot) · 🟡 dikompilasi untuk iOS, belum dijalankan oleh tes · ❌ belum ada

Seluruh aplikasi dikompilasi untuk iOS 18 di GitHub Actions (Xcode 16.4). Belum ada yang diuji di iPhone fisik.

## Generator

| Fitur | Status |
|---|---|
| Semua parameter spesifikasi di layar Generate (genre, mood, style, key Major/Minor/Custom, scale, tempo 40–220, birama 4/4 3/4 6/8 2/4, panjang 4/8/16/32/custom, difficulty, guitar type, tuning preset/custom, capo) | 🟢 UI (tampil, Generate berjalan) · ✅ logika request & validasi |
| Local Generator (offline, rule-based, diberi label "Local Generator", tidak pernah disebut AI) | ✅ · 🟢 |
| Cloud AI lewat server sendiri + Claude, kunci API hanya di server | ✅ backend (dites dengan Claude palsu) · 🟡 panggilan Claude sungguhan belum pernah dijalankan |
| Fallback otomatis ke Local Generator bila server mati/error, dengan alasan ditampilkan | ✅ (tes app di simulator) |
| Struktur lagu (intro/verse/pre-chorus/chorus/bridge/solo/outro) | ✅ |
| Validasi range, durasi, posisi ketukan, tempo, key, tuning, playability (app & server) | ✅ |
| Orisinalitas | Prompt server melarang mengutip/meniru melodi yang ada; generator lokal menyusun dari aturan, bukan dari database lagu. Tidak ada pemeriksaan kemiripan otomatis terhadap lagu berhak cipta. |

## Notasi & TAB

| Fitur | Status |
|---|---|
| Satu sumber data → notasi balok + TAB | ✅ layout · 🟢 di layar |
| Kunci G (gitar, 8vb), key & time signature, tempo, bar, barline, rest, durasi, titik, triplet, tie, beam, accidental | ✅ layout · 🟢 renderer (triplet & accidental belum terlihat di screenshot) |
| TAB 6 senar: fret, hammer-on, pull-off, slide, bend (½, full, 1½), vibrato, palm mute, nama senar sesuai tuning, capo | ✅ data · 🟢 renderer (H, P, slide, bend full, vibrato terlihat) |
| Ketuk not/rest untuk memilih (bukan gambar statis) | 🟢 |
| Zoom notasi | 🟡 |
| Landscape | 🟢 berjalan, tetapi ruang vertikal sempit: di iPhone hanya paranada yang terlihat, TAB harus di-scroll |

## Editor

| Fitur | Status |
|---|---|
| Ubah pitch (semitone / langkah skala), senar, fret, durasi (+ titik), teknik, bend | ✅ core · 🟢 panel terbuka · 🟡 tombolnya belum diketuk oleh tes |
| Tambah (setelah not / di rest), hapus, geser (per 1/16) | ✅ core · 🟡 panel |
| Undo / redo (200 langkah) | ✅ |
| Edit di notasi ↔ TAB selalu sinkron | ✅ |
| Peringatan / penolakan posisi yang mustahil | ✅ |
| Ganti nama, tempo | ✅ core · 🟡 UI |
| Ubah tuning/capo, key, birama, velocity setelah generate | ❌ di UI (core punya `setTuning` dan `setVelocity`, belum ada tombol) |
| Drag-and-drop not | ❌ (geser memakai tombol ◀ ▶) |

## Playback

| Fitur | Status |
|---|---|
| Synthesizer gitar sendiri: Clean, Acoustic, Nylon, Overdrive, Distortion; bend/slide/vibrato/palm mute terdengar | ✅ render offline & pitch · 🟡 real-time di AVAudioEngine |
| Play, pause, stop, restart, tempo (±BPM), kecepatan, volume, loop bar/section, count-in, metronom opsional, auto-scroll | ✅ jadwal · 🟢 play/pause · 🟡 sisanya |
| Highlight not yang berbunyi di notasi dan fret di TAB, playhead | 🟢 |
| Hanya suara gitar (metronom terpisah & opsional) | ✅ |
| AVAudioUnitSampler + SoundFont | ❌ sengaja tidak dipakai; spesifikasi mengizinkan "teknologi audio native iOS yang sesuai" dan synth sendiri menghindari masalah lisensi sampel |

## Practice

| Fitur | Status |
|---|---|
| Layar penuh, kecepatan 50–150 % (slider + preset), loop section/bar, bar sebelum/berikutnya, count-in, metronom, ketuk bar untuk mulai di sana | 🟢 layar · 🟡 kontrol |
| Count-in saat mulai dari bar di tengah lagu | ❌ (count-in hanya dari awal lagu/awal loop) |

## Library (SwiftData)

| Fitur | Status |
|---|---|
| Simpan, buka, putar, ganti nama, duplikat, hapus, cari, offline | 🟢 simpan & tampil di daftar · 🟡 sisanya |

## Ekspor

| Format | Status |
|---|---|
| MIDI (tempo, birama, key, marker section, program gitar, pitch bend untuk bend/slide, vibrato) | ✅ (bend/slide lebih dari ±4 semitone dipotong di MIDI) |
| MusicXML 4.0 (staff notasi + staff TAB, teknik) | ✅ |
| WAV (gitar saja, 16-bit mono) | ✅ |
| PDF (judul, info, notasi + TAB, halaman Letter) | 🟡 |
| Guitar Pro | ❌ tidak ditampilkan di aplikasi |

## Pengaturan

| Fitur | Status |
|---|---|
| Alamat server, access token server di Keychain, tes koneksi, Cloud AI on/off | 🟢 tampil · ✅ tes koneksi (unit test) |
| Default voice, count-in, volume metronom, auto-scroll, ukuran notasi | 🟢 tampil |
| Halaman lisensi (Bravura OFL) dan cara kerja | 🟡 |

## Risiko yang diketahui

- Belum diuji di iPhone fisik; suara AVAudioEngine belum didengar oleh manusia.
- Kualitas musikal Cloud AI belum dinilai dengan permintaan Claude sungguhan.
- Synth physical-model terdengar wajar di render offline, tetapi belum dinilai di perangkat; karakter suaranya bukan rekaman gitar asli.
