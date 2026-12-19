# Status fitur

Legenda: ✅ dites otomatis (unit test) · 🟢 berjalan di simulator iPhone (tes UI / dilihat di screenshot) · 🟡 dikompilasi untuk iOS, belum dijalankan oleh tes · ❌ belum ada

Seluruh aplikasi dikompilasi untuk iOS 18 di GitHub Actions (Xcode 16.4). Belum ada yang diuji di iPhone fisik. Status versi Android ada di bagian [Android](#android) di bawah.

## Generator

| Fitur | Status |
|---|---|
| Semua parameter spesifikasi di layar Generate (genre, mood, style, key Major/Minor/Custom, scale, tempo 40–220, birama 4/4 3/4 6/8 2/4, panjang 4/8/16/32/custom, difficulty, guitar type, tuning preset/custom, capo) | 🟢 UI (tampil, Generate berjalan) · ✅ logika request & validasi |
| Local Generator (offline, rule-based, diberi label "Local Generator", tidak pernah disebut AI) | ✅ · 🟢 |
| Bahasa melodi Local Generator: skala default natural minor (bukan pentatonik); pilihan pentatonik berjalan lewat skala induknya dengan *passing tone* pendek di ketukan lemah; leading tone (nada ke-7 dinaikkan) di akor V pada minor; motif diulang sebagai sekuens; *chromatic approach* ke nada akor | ✅ (tes: passing tone tidak pernah di ketukan 1 dan < 25 % nada; leading tone muncul) · kesan "terdengar seperti apa" belum dinilai pendengar selain Anda |
| **Player Influence** (preset frasa): Blues-Pop Soul (ref. John Mayer), Neo-Soul Legato (Mateus Asato), Cascading Pentatonic (Eric Johnson), Prog Shred (John Petrucci), Jazz-Gospel Chromatic (Jack Jezzro), Psychedelic Blues (Jimi Hendrix), Modern Blues-Rock (Joe Bonamassa), Classic Blues-Rock (Eric Clapton). Preset mengubah aturan generator: nada warna (blue note, terts mayor di atas minor), ruang/istirahat, sel ritme (triplet, sekstuplet, sinkopasi), pola run (sekuens 4 nada, kaskade turun, pola berulang 3 nada), enclosure kromatik, peluang bend (sampai 1½ nada)/slide/legato/vibrato. Memilih preset juga mengisi genre, mood, style, scale, gitar dan tempo yang cocok (bisa diubah). Ke server AI hanya dikirim id preset; server memakai deskripsi ciri umum tanpa nama pemain | ✅ (9 tes per platform: semua preset × difficulty × scale valid; setiap preset terukur mengubah frasa ke arah yang dijanjikan; tanpa preset hasilnya identik bit-per-bit dengan sebelumnya) · 🟢 picker di iPhone & Android (tes UI) · 🟡 belum dinilai pendengar. Ini aturan, bukan model yang belajar dari rekaman pemain itu; tidak ada lick atau lagu mereka di dalam aplikasi, dan para pemain tidak terkait dengan F WORD |
| **Genre Dangdut** (12 genre sekarang): progresi orkes Melayu i–iv–V7–i (Am Dm E7 Am), chorus mulai dari iv, bridge dari VI; minor harmonis dengan interval khas nada ke-6 → leading tone (F → G# di A minor); **cengkok** (nada tahan dipecah jadi nada–tetangga–nada sebagai hammer-on + pull-off, mulai level intermediate); slide ke nada, bend setengah nada, vibrato lebar; ritme pickup (8 + dua 16, triplet, masuk setelah ketukan). Aturan umum genre, bukan lagu tertentu | ✅ core Swift & Kotlin (7 tes masing-masing) · ✅ server (Claude diberi ciri genre yang sama) · 🟡 belum didengar di HP |
| Cloud AI lewat server sendiri + Claude, kunci API hanya di server | ✅ backend (dites dengan Claude palsu) · 🟡 panggilan Claude sungguhan belum pernah dijalankan |
| Fallback otomatis ke Local Generator bila server mati/error, dengan alasan ditampilkan | ✅ (tes app di simulator) |
| Struktur lagu (intro/verse/pre-chorus/chorus/bridge/solo/outro) | ✅ |
| Validasi range, durasi, posisi ketukan, tempo, key, tuning, playability (app & server) | ✅ |
| Orisinalitas | Prompt server melarang mengutip/meniru melodi yang ada; generator lokal menyusun dari aturan, bukan dari database lagu. Tidak ada pemeriksaan kemiripan otomatis terhadap lagu berhak cipta. |

## Audio → melodi

| Fitur | Status |
|---|---|
| Rekam dari mikrofon (gitar atau suara, maks. 3 menit) dengan level dan nada yang sedang terdengar | 🟢 tombol & izin mikrofon · 🟡 rekaman sungguhan belum dilakukan di simulator |
| Impor file audio (MP3, M4A, WAV, AIFF, FLAC, CAF; maks. 10 menit) dan transkripsi di perangkat | ✅ WAV diimpor & ditranskripsi (tes app) |
| Deteksi pitch (YIN), segmentasi not, perkiraan tempo & key, kuantisasi, suara dipindah ke rentang gitar, pemetaan senar/fret | ✅ (lagu sintetis dengan not yang diketahui; diam & noise → "tidak ada not") |
| Full band **di perangkat** (tanpa server): **Open-Unmix** (`umxhq` vokal, MIT, 16 MB, Swift/Kotlin murni) membuang penyanyi → basic-pitch menemukan semua not → satu garis melodi dipilih (program dinamis; nada bass dan overtone dibuang, strum dihitung lebih ringan, nada tinggi menang bila tipis). Drum, bass dan keyboard tidak dipisahkan. Bila bobot Open-Unmix tidak bisa dibuka, seluruh mix dipakai dan keterangan hasilnya mengatakan "no separation". | ✅ sama dengan rujukan numpy (fixture bersama, selisih ±5·10⁻⁷) · ✅ 100 campuran rekaman sungguhan (lead GuitarSet + MUSDB18): **F1 60,0% → 76,8% dengan penyanyi**, 49,6% → 56,1% dengan band lengkap; Swift = Kotlin · ✅ lagu uji kebocoran: not penyanyi 62% → 24% · 🟡 kecepatan dan memori di iPhone/HP sungguhan belum diukur (di Linux: 16× real time Swift, 8,6× Kotlin) |
| Full band **di server**: Demucs `htdemucs_6s` memisahkan stem gitar → basic-pitch → not bocoran dari stem lain (10 dB lebih kuat di vokal/piano/other/bass) dibuang → register bass (di bawah E3) dibuang → garis melodi dipilih dengan cara yang sama seperti aplikasi (program dinamis pada aktivasi basic-pitch; not dalam strum dihitung lebih ringan, jadi strum tidak memotong nada lead) → aplikasi menyusun notasi + TAB. Mode **Lead guitar tidak pernah pindah ke vokal** (dulu pilihan *Auto* bisa memilih stem vokal bila gitar pelan); lagu tanpa gitar → pesan "No guitar was found… choose Vocals". Tanpa Demucs, penyanyi dibuang dengan Open-Unmix (model, bobot dan rujukan numpy yang sama dengan aplikasi) dan hasil diberi peringatan bahwa drum, bass dan keyboard masih ada. Tanpa bobot Open-Unmix, seluruh mix ditranskripsi dengan peringatan bahwa vokal tidak dibuang. HPSS, yang dulu dipakai, terukur lebih buruk daripada tanpa pemisahan pada rekaman sungguhan. | ✅ alur app (server tiruan) · ✅ pipeline dengan lagu sintetis + akor strum · ✅ tanpa Demucs pada 100 campuran rekaman sungguhan: F1 60,0% → 76,4% (penyanyi), 51,0% → 56,4% (band) · ✅ end-to-end dengan Demucs sungguhan di CI · ✅ Demucs pada 100 campuran rekaman sungguhan: F1 85,5% (penyanyi), 67,1% (band lengkap); dibandingkan dengan 8 pemisah lain, termasuk RoFormer (lihat [perbandingan](TEST_REPORT.md#perbandingan-pemisah-audio-rekaman-sungguhan)) |
| **Tes kebocoran** (audit transkripsi, langkah 2): lagu uji 12,5 detik yang sama di server, iPhone dan Android; lead gitar dicampur satu per satu dengan vokal, drum, bass dan rhythm gitar; dihitung recall lead dan persentase not hasil yang berasal dari instrumen lain | ✅ Python, Swift, Kotlin (angka di [TEST_REPORT](TEST_REPORT.md#tes-kebocoran-leakage-benchmark)). **Di HP, not vokal pada lagu uji dengan penyanyi turun dari 62 % ke 24 %** sejak Open-Unmix membuang penyanyi (0 % di lagu lengkap). 42 % not pada lagu dengan rhythm gitar tetap not rhythm. Bass dan drum tidak bocor. |
| Hasil diberi label "Transcription" (di perangkat / server), bukan AI | ✅ |
| Akurasi pada rekaman nyata | ✅ **Gitar saja: diukur pada 180 rekaman solo GuitarSet** (91 menit, 6 pemain, senar asli tiap not). Di HP: F1 nada 85,0% (±50 ms, nada tepat). Senar sama dengan pemain 67,3% (sebelum perbaikan posisi tangan: 60,2%). F1 TAB 57,2%. Lihat [laporan tes](TEST_REPORT.md#akurasi-tab-pada-rekaman-gitar-sungguhan-guitarset). Full band: diukur pada 100 campuran rekaman sungguhan (lead GuitarSet + penyanyi/band MUSDB18). Di HP: F1 76,8% dengan penyanyi, 56,1% dengan band lengkap. Di server dengan Demucs: 85,5% dan 67,1%. Batas atas (lead saja): 87,8%. Lihat [Pembuangan vokal](TEST_REPORT.md#pembuangan-vokal-di-perangkat-open-unmix). Lagu yang direkam utuh dengan TAB acuan belum ada. Lagu sintetis: recall ≥ 0,9 (melodi solo), 0,85 (lead di atas band, di perangkat); lagu uji kebocoran dengan Demucs sungguhan: recall 0,87 dengan penyanyi, 0,67 full band (Demucs menaruh melodi sintetis lain di stem piano, jadi mode gitar menjawab "tidak ada gitar"). **Batasan mode di perangkat:** hanya penyanyi yang dibuang. Bila keyboard atau gitar lain lebih keras dari lead di register yang sama, garis itu yang diikuti; saat gitar istirahat, nada iringan bisa masuk; lead yang dimainkan serendah akor rhythm sering terlewat (tes sintetis: P 0,66 / R 0,51). Di server, gitar rhythm dan lead ada di satu stem, jadi lead dipilih dari register dan kerasnya. Hasil selalu perkiraan dan bisa diedit. |

## Link → inspirasi gaya

| Fitur | Status |
|---|---|
| **Tanpa server:** HP membaca judul & artis dari oEmbed resmi YouTube, TikTok, Spotify, SoundCloud, Vimeo | ✅ core (pengenalan link, URL oEmbed, parsing) · 🟢 tur UI iPhone (CI `8e17859`) · 🟩 tur UI Android (link tanpa detail + deskripsi) · 🟡 oEmbed sungguhan dengan judul asli belum diuji otomatis |
| **Tanpa server:** daftar kata kunci (Inggris & Indonesia: genre termasuk dangdut/koplo/orkes Melayu, mood, style, scale, tempo, key, birama) dan ±200 nama artis (termasuk ±40 artis dangdut, mis. Evi Tamala, Rhoma Irama, Via Vallen) → setting, setiap setting dengan alasannya, label "not AI" | ✅ core Swift & Kotlin (kasus yang sama di kedua platform) |
| Hanya setting yang disebut teks yang berubah; yang lain tetap "(unchanged)"; tanpa petunjuk sama sekali → tidak ada yang diubah dan aplikasi bilang begitu | ✅ |
| Instagram | Instagram tidak membagikan judul ke aplikasi tanpa kunci aplikasi Meta: di HP pakai deskripsi; server bisa memakai token Meta oEmbed |
| **Dengan server:** Claude menyarankan genre, mood, style, key, scale, tempo, birama dari metadata (*Ask the AI instead*) | ✅ (Claude tiruan) · 🟡 Claude sungguhan |
| Mengenali lagu atau mendengar audionya | ❌ tidak; aturan hanya membaca kata di judul, nama artis/channel dan deskripsi Anda |
| Mengunduh atau menganalisis audio dari link | ❌ sengaja tidak dilakukan (ketentuan platform & hak cipta) |
| Host lain / alamat internal ditolak (SSRF) | ✅ |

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

Dua cara mengedit di Studio:

- **Mode baca** (default): ketuk not → panel not (pitch, senar/fret, durasi, teknik, tambah, hapus, geser).
- **Mode Edit** (ikon pensil di toolbar): seperti editor TAB. Ketuk senar di TAB untuk menaruh kursor, pilih durasi, lalu ketik fret dengan keypad. Ketuk garis/spasi paranada untuk menulis nada itu.

| Fitur | Status |
|---|---|
| Kursor edit: ketuk TAB → waktu + senar; ◀ ▶ (ke not berikut/sebelumnya), ▲ ▼ (senar) | ✅ geometri ketukan (core) · 🟡 iPhone · 🟩 Android (tur UI) |
| Keypad fret 0–24 (0–9, tombol **10+** / **20+**), auto-advance, akhir lagu → bar baru otomatis | ✅ core · 🟡 iPhone · 🟩 Android |
| Ketuk paranada → tulis nada di garis/spasi itu (mengikuti key signature), atau ganti pitch not di posisi itu | ✅ core · 🟡 iPhone · 🟩 Android (tur UI menulis B3 di garis tengah) |
| Palet durasi 1/32 … 1, titik, triplet; mengubah not di kursor (menimpa not berikutnya bila perlu) | ✅ core |
| Rest, hapus, ±½ semitone, teknik untuk not di kursor | ✅ core · 🟡 UI |
| Pilih banyak not (mode Select, satu bar, semua) → copy, cut, paste di kursor, hapus, duplikat, transpose (½, oktaf, langkah skala), geser 1/16 | ✅ core · 🟩 Android: pilih + copy · 🟡 sisanya |
| Bar: sisipkan sebelum/sesudah, duplikat, hapus, copy bar | ✅ core · 🟡 UI |
| **Song Settings**: judul, tempo, panjang (bar), key + scale (opsi transpose semua not), birama, jenis gitar, tuning, capo — diterapkan sebagai satu langkah undo | ✅ core · 🟡 iPhone (sheet dibuka & ditutup oleh tes UI) · 🟩 Android (dialog dibuka & Apply) |
| Lembar kosong (**New Blank Sheet**) untuk menulis dari nol, dari kartu di **Home** atau dari **+** di Library | 🟢 iPhone · 🟩 Android (tur UI `sheetEditor`: lewat Library sejak `a0f84b0`/`fd051b6`; kartu Home lolos di CI `af23485` (iPhone) dan `eacf8d1` (Android)) |
| Ubah pitch / senar / fret / durasi / teknik dari panel not (mode baca) | ✅ core · 🟢 panel terbuka |
| Undo / redo (200 langkah); edit di notasi ↔ TAB selalu sinkron; posisi mustahil ditolak | ✅ |
| Drag-and-drop not (geser dengan jari) | ❌ belum ada: bentrok dengan scroll. Ganti pitch dengan mengetuk paranada atau tombol ±½, geser waktu dengan ◀ ▶ |
| Velocity per not | ❌ di UI (core punya `setVelocity`) |

## Sheet reader (impor partitur)

Membuka partitur sebagai lagu yang bisa diedit, diputar dan diekspor lagi. Tombol: **My Library → + → Import Sheet** (iPhone) / **Import sheet** (Android), atau menu lagu di Studio.

| Format | Status |
|---|---|
| MusicXML `.musicxml` / `.xml` (partwise), termasuk staff TAB (senar/fret dipakai), tuning dari staff TAB, capo, transpose, tie, triplet, pickup, tempo, key, birama, rehearsal mark → section, hammer-on/pull-off/slide/bend/vibrato/P.M. | ✅ core (Swift + Kotlin, fixture gaya MuseScore & TAB) |
| MusicXML terkompresi `.mxl` (ZIP, dekoder deflate sendiri) | ✅ core |
| MIDI `.mid` (format 0/1/2): pilih track/channel, drum dilewati, kuantisasi rekaman yang dimainkan langsung | ✅ core |
| Pilih part bila file punya beberapa instrumen (gitar / TAB disarankan) | ✅ core · 🟡 dialog UI |
| Akor → nada teratas saja; suara bawah yang berbunyi di bawah melodi dibuang; grace note dilewati. Semua perubahan ditulis di **Generation notes** | ✅ core |
| Impor dari UI Android (MusicXML hasil ekspor → lagu baru berlabel "Imported") | 🟩 tur UI (lewat ViewModel; pemilih file sistem tidak bisa dikendalikan tes) |
| Pemilih file iPhone (`fileImporter`) | 🟡 |
| Guitar Pro (`.gp`, `.gp5`, `.gpx` …), MuseScore (`.mscz`) | ❌ tidak dibaca; aplikasi menjelaskan cara ekspor ke MusicXML |
| PDF / foto partitur (OMR) | ❌ tidak ada; aplikasi menjelaskan bahwa perlu MusicXML |
| Repeat / volta dibuka menjadi bar berulang | ❌ dibaca linear (peringatan ditampilkan) |
| Partwise multi-suara: akor/polifoni dipertahankan | ❌ aplikasi ini hanya menyunting satu garis melodi |

## Chord pad & Chord Change

| Fitur | Status |
|---|---|
| Generate → Chords: **Auto** menampilkan chord yang akan dipakai generator per bar, bisa diputar | ✅ core (chord yang direncanakan = chord yang ditulis) · 🟢🟩 tes UI |
| **Choose chords**: pad keyboard per key (diatonik + angka Romawi, chord pinjaman bVI/bVII/V7…), opsi 7th, preset progresi, chord diketik bebas, bar per chord, maks. 16 chord; ketuk pad = berbunyi; progresi bisa diputar | ✅ core · 🟢🟩 tes UI (Em, C, Am, B7 + `Dsus4`) |
| Generator lokal mengikuti chord pilihan (nada panjang di ketukan kuat = nada chord; nada pinjaman tidak dianggap salah) | ✅ |
| Cloud AI menerima chord pilihan (kontrak + prompt server) | ✅ kontrak & tes backend · 🟡 Claude sungguhan |
| Chord di atas paranada (iPhone & Android; PDF memakai renderer yang sama); disimpan di library; MusicXML `<harmony>` dan MIDI (track "Chords") ekspor + impor | ✅ posisi simbol, round-trip MusicXML/MIDI · 🟢🟩 tampil di screenshot · 🟡 PDF belum diperiksa |
| Pad keyboard sederhana (synth sendiri) di bawah gitar saat playback; on/off dan volume | ✅ render · 🟢🟩 tombol |
| **Chord Change** di Studio: ketuk simbol chord → chord baru → not pindah ke nada terdekat chord baru, atau *Keep notes*; ganti semua chord yang sama; tambah/hapus chord; ganti seluruh progresi (preset/pad); satu langkah undo; laporan jumlah not yang pindah | ✅ core (31 tes per platform) · 🟢🟩 tes UI (iPhone CI `4923fb1`: Em → G, "3 notes moved"; ganti progresi) |
| Edit bar (sisip/hapus/duplikat), ganti key (transpose), ganti birama menjaga chord track | ✅ |
| Kualitas musik hasil pindah chord | 🟡 belum dinilai pendengar; aturannya: nada chord → nada chord baru terdekat, nada skala tetap kecuali bentrok |

## Chord Finder

**Home → Chord Finder** (iPhone dan Android). Semua dihitung di perangkat dari aturan teori musik: tabel ±50 jenis chord, bukan AI dan bukan daftar chord yang dihafal. Tuning (Standard, Drop D, Eb, D Standard, …) dan capo ikut dihitung.

| Fitur | Status |
|---|---|
| **Mode Frets**: ketuk fret 1–15 per senar, kolom kiri untuk mute/open → nama chord terbaik + nama lain untuk nada yang sama (mis. `x02010` Am7 = C6/A), nada + interval, dan bentuk shape (`x20003`) | ✅ 55 bentuk di fixture (Swift + Kotlin) · 🟢🟩 tur UI |
| Slash chord / bass lain: `x20003` → **G/B**, dibaca "G on B"; `2x0003` → G/F#; `3x2210` → Am/G | ✅ · 🟢🟩 tur UI (G/B) |
| Capo: chord yang berbunyi + nama bentuk tanpa capo (capo 2 + bentuk Am = **Bm**) | ✅ |
| **Mode Name**: ketik nama → nada chord, interval, bentuk yang bisa dimainkan (diagram), ketuk bentuk = dibunyikan, "Open on fretboard" | ✅ 81 nama di fixture · 🟢🟩 tur UI |
| Penulisan yang dibaca: `Asus9`, `B11add9`, `G on B`, `G/B`, `g/b`, `Cmaj7`, `CΔ7`, `C^7`, `CM7`, `Cm7b5`, `Cø`, `C°7`, `Cdim7`, `C+`, `Caug7`, `C7#5`, `C7#9`, `C6/9`, `C69`, `Cmadd9`, `Csus`, `Csus2sus4`, `C7sus`, `C9sus4`, `C13`, `C7b9`, `C5`, `C(add9)`, `Cmin7`, `C-7`, `Cdom7`, `C7(omit3)` (→ C7(no3)) … | ✅ |
| Nama yang ambigu dijelaskan, bukan ditebak diam-diam: **Asus9** dibaca **A9sus4** (A D E G B, paling umum) *dan* **Asus2** (A B E); **B11add9** = **B11** (B11 sudah berisi 9) dengan catatan, ditambah bacaan **Badd9add11** tanpa 7 | ✅ |
| Nama yang tidak bisa dibaca → pesan jelas yang menunjuk bagian yang salah (mis. `H`, `Cfoo`, `C/H` → "After / comes one bass note", `Cadd8`, `Cm7x`) | ✅ · 🟢🟩 tur UI |
| Bentuk chord: bass yang benar di senar terendah yang dibunyikan, bentuk open dan barre yang umum didahulukan (C `x32010`, G `320003`, F `133211`, Bm `x24432`, D/F# `200232` …), maksimal 4 jari | ✅ 31 bentuk pertama diperiksa + > 2000 bentuk diperiksa nadanya + setiap bentuk dinamai kembali ke chord yang sama |
| Strum: dibunyikan dengan suara pilihan (Acoustic, Clean, Nylon, Overdrive, Distortion), semua senar dibiarkan berbunyi bersama | ✅ tes render (senar rendah masih berbunyi saat senar atas dipetik) · 🟡 belum didengar di perangkat |
| Hasil iPhone = hasil Android | ✅ 584 baris hasil (nama, nada, 4 bentuk pertama + skor) dibandingkan dengan sidik jari yang sama |
| Mengenali chord dari **mikrofon / rekaman** | ❌ belum ada |
| Chord "alt" (`C7alt`) dan polychord (`C/D7`) | ❌ ditolak dengan pesan yang menjelaskan cara menulisnya (mis. `C7b9#5`) |

## Playback

| Fitur | Status |
|---|---|
| Synthesizer gitar sendiri: Clean, Acoustic, Nylon, Overdrive, Distortion; bend/slide/vibrato/palm mute terdengar | ✅ render offline & pitch · 🟡 real-time di AVAudioEngine |
| Suara playback mengikuti jenis gitar lagu (Overdrive Electric → overdrive, Classical Nylon → nylon, …); suara lain bisa dipilih per lagu di lembar playback dan bertahan sampai jenis gitar diganti; di Settings bisa dimatikan ("Match the song's guitar") | ✅ pemetaan (unit test Swift + Kotlin) · ✅ tur UI Android memeriksa voice setelah generate, setelah memilih suara lain, dan setelah ganti gitar · 🟡 iPhone belum diuji UI. **Bug yang diperbaiki**: sebelumnya playback selalu memakai voice default (Clean), apa pun gitar yang dipilih saat generate |
| Overdrive & distortion: pedal ber-mid-hump + tahap amp dengan clipping lunak asimetris pada 4× sample rate, EQ, kabinet speaker (resonansi bawah, presence, potongan atas curam), reverb ruangan kecil, limiter lunak | ✅ tes nada: crest factor > 5 dB lebih rendah dari clean, sustain > 10 dB lebih panjang, fundamental tidak hilang, alias < −40 dB pada E6, kenyaringan antar voice dalam 8 dB, tidak pernah > 1,0 · 🟡 belum didengar di iPhone/HP sungguhan |
| Nada tinggi bertahan seperti senar sungguhan (interpolasi Lagrange kubik; dulu E6 kehilangan ±70 dB dalam 1 detik) | ✅ tes: semua voice < 45 dB dalam 0,9 detik |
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
| "Match the song's guitar" (default aktif) / voice tetap, count-in, volume metronom, auto-scroll, ukuran notasi | 🟢 tampil |
| Halaman lisensi (Bravura OFL, basic-pitch Apache-2.0, Open-Unmix MIT) dan cara kerja | 🟡 |

## Android

Kotlin + Jetpack Compose, Android 8.0 (API 26) ke atas. Kode inti adalah port dari `FWordCore` dan memakai tes yang sama. Legenda Android: ✅ unit test JVM · 🟩 dijalankan oleh tur UI di emulator Android (API 33) · 🟨 dikompilasi, belum dijalankan oleh tes.

| Fitur | Status |
|---|---|
| Core: model, teori, fretboard, generator lokal, validator, editor + undo, layout notasi, synth, MIDI/MusicXML/WAV, transkripsi (termasuk basic-pitch, Open-Unmix dan lead full band), kontrak AI, impor partitur, edit fleksibel, Chord Finder, chord track & Chord Change, link tanpa server, Dangdut | ✅ 177 tes (2 dilewati tanpa dataset) |
| Chord Finder: x20003 → G/B ("G on B") → Play → Name: Asus9, B11add9, G on B, nama salah, Cmaj7 → bentuk → Open on fretboard | 🟩 tur UI `chordFinder` |
| Chord pad → Generate → ketuk chord di partitur → Change Chord (Em → G) → daftar chord → ganti progresi (preset) → undo | 🟩 tur UI `chordPadAndChordChange` (lolos di CI `5bee9fc`) |
| Link tanpa server: deskripsi + link → Suggest settings → alasan → Use these settings | 🟩 tur UI `tour` |
| Mode Edit: lembar kosong → ketik fret 5, 7 → kursor mundur → 10+ 2 = fret 12 → undo → ketuk paranada → pilih + copy → Song Settings → keluar mode Edit → impor MusicXML | 🟩 tur UI `sheetEditor` (lolos di CI sejak `fd051b6`) |
| Generate dari parameter (Local Generator; Cloud AI lewat server) | 🟩 lokal · ✅ klien server (server tiruan) |
| Studio: notasi + TAB, play/pause, playhead | 🟩 |
| Ketuk not di TAB → editor; ubah pitch; undo | 🟩 |
| Practice: buka, preset kecepatan | 🟩 |
| Simpan ke library; lagu tetap ada setelah aplikasi ditutup dan dibuka lagi (build release R8) | 🟩 |
| Rekam dari mikrofon emulator → transkripsi di perangkat | 🟩 alur berjalan (mikrofon emulator memberi diam/noise, jadi hasilnya pesan "tidak ada not" atau melodi pendek) |
| Impor file audio (MediaCodec) | 🟨 pemilih file sistem tidak bisa dikendalikan oleh tes |
| Full band di HP (rekam / impor), dengan Open-Unmix | ✅ core (sama dengan Swift pada benchmark mix) · 🟩 tombol aktif tanpa server (tur UI) · 🟨 lagu sungguhan dan kecepatan di HP belum dicoba |
| Full band di server & link | ✅ klien (server tiruan) · 🟩 tampilan tanpa server (tombol unggah nonaktif) |
| Ekspor MIDI/MusicXML/WAV | ✅ core |
| Ekspor PDF dan share sheet | 🟨 |
| Settings, token terenkripsi (Android Keystore), lisensi | 🟩 tampil · 🟨 simpan token |
| Landscape / tablet | 🟨 tata letak mengikuti lebar layar, belum dites |

## Risiko yang diketahui

- Belum diuji di iPhone atau HP Android fisik; suara (AVAudioEngine / AudioTrack) belum didengar oleh manusia.
- Transkripsi rekaman nyata belum diukur akurasinya; selalu perkiraan.
- Kualitas musikal Cloud AI belum dinilai dengan permintaan Claude sungguhan.
- Synth physical-model terdengar wajar di render offline, tetapi belum dinilai di perangkat; karakter suaranya bukan rekaman gitar asli.
