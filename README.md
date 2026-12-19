# F WORD by Ojanlody

Aplikasi untuk **iPhone** (iOS 18+, Swift + SwiftUI) dan **Android** (8.0+, Kotlin + Jetpack Compose) untuk membuat, membaca, mengedit, memainkan, melatih dan mengekspor **melodi gitar tunggal**: satu garis melodi monofonik, tanpa drum, bass, piano atau vokal.

## Dari mana melodinya datang

| Sumber | Cara kerja | Butuh server? |
|---|---|---|
| **Parameter** | Genre, mood, style, key, scale, tempo, birama, panjang, difficulty, jenis gitar, tuning, capo, dan **Player Influence** opsional (8 preset frasa yang terinspirasi ciri umum gitaris seperti John Mayer, Eric Johnson, John Petrucci, Jimi Hendrix; tidak menyalin lick atau lagu mereka). Dikomposisi oleh **Claude** lewat server Anda (Cloud AI), atau oleh **Local Generator** (offline, rule-based, selalu diberi label dan tidak pernah disebut AI). | Hanya untuk Cloud AI |
| **Rekam / impor audio** (gitar atau suara) | Nada dibaca langsung di HP (deteksi pitch YIN + segmentasi not), lalu dikuantisasi ke tempo dan key yang diperkirakan, dan dipetakan ke senar/fret. | Tidak |
| **Full band** (rekam atau impor lagu/rekaman band) | **Di HP:** **Open-Unmix** (jaringan pemisah vokal, MIT, 16 MB, berjalan di HP) membuang penyanyi, **basic-pitch** membaca semua not, lalu satu garis melodi dipilih; drum, bass dan keyboard tidak dipisahkan. Pada campuran rekaman sungguhan: F1 nada 77% dengan penyanyi, 56% dengan band lengkap. **Di server (lebih akurat: 86% dan 67%):** **Demucs** (`htdemucs_6s`) memisahkan stem gitar, **basic-pitch** membaca nadanya, not yang bocor dari stem vokal/piano/bass dibuang, strum akord rhythm tidak boleh memotong nada lead, lalu HP menyusunnya menjadi notasi + TAB. Mode gitar tidak pernah diam-diam pindah ke vokal: lagu tanpa gitar memberi pesan "No guitar was found". | Tidak (di HP) · Ya (mode server) |
| **Link** (YouTube, TikTok, Spotify, SoundCloud, Vimeo, Instagram) | **Di HP:** aplikasi membaca **metadata publik** (judul, artis) langsung dari oEmbed platform, lalu **daftar kata kunci & artis bawaan** (bukan AI; bahasa Inggris & Indonesia) mengubah judul, artis dan deskripsi Anda menjadi setting, lengkap dengan alasan tiap setting. **Dengan server:** tombol *Ask the AI* meminta saran dari Claude. **Audio dari link tidak pernah diunduh**; hasilnya melodi baru. | Tidak (di HP) · Ya (saran AI) |

Transkripsi dari rekaman atau lagu ditujukan untuk latihan pribadi, dan hasilnya selalu perkiraan. Generator AI hanya membuat melodi baru dan dilarang meniru melodi yang sudah ada.

## Fitur

- **Studio**: notasi balok + TAB dari satu sumber data, selalu sinkron. Ketuk not untuk mengubah pitch, senar/fret, durasi, teknik (hammer-on, pull-off, slide, bend, vibrato, palm mute); tambah, hapus, geser; undo/redo.
- **Mode Edit** (ikon pensil): menulis seperti editor TAB. Ketuk senar di TAB → kursor; pilih durasi (1/32 … 1, titik, triplet); ketik fret 0–24 dengan keypad. Ketuk garis/spasi paranada untuk menulis nada itu. Pilih banyak not → copy/cut/paste, transpose, geser, duplikat; sisip/hapus/duplikat bar; **Song Settings** (key + transpose, birama, tempo, tuning, capo, gitar, panjang). **New Blank Sheet** untuk menulis dari nol.
- **Sheet reader**: buka partitur **MusicXML** (`.musicxml`, `.xml`, `.mxl`) atau **MIDI** (`.mid`) dari Files, termasuk staff TAB dari Guitar Pro/MuseScore/TuxGuitar yang diekspor ke MusicXML. Hasilnya bisa diedit, diputar, dilatih dan diekspor. Tidak membaca file Guitar Pro langsung, PDF atau foto partitur (aplikasi menjelaskan cara ekspor ke MusicXML).
- **Virtual guitar**: synthesizer gitar physical-model sendiri (Clean, Acoustic, Nylon, Overdrive, Distortion), tanpa sampel rekaman. Suara mengikuti jenis gitar lagu (lagu *Overdrive Electric Guitar* berbunyi overdrive), bisa diganti per lagu. Overdrive/distortion lewat rantai pedal + amp (clipping dengan oversampling 4×), kabinet speaker dan reverb ruangan kecil. Highlight not yang berbunyi, auto-scroll, loop, count-in, metronom opsional.
- **Practice**: layar penuh, kecepatan 50–150 %, loop bagian atau bar.
- **Chord pad** (Generate → Chords): **Auto** (generator memilih chord; terlihat per bar dan bisa diputar) atau **Choose chords**: ketuk pad keyboard (chord diatonik dengan angka Romawi + chord pinjaman seperti bVI, bVII, V7 di minor), pilih preset progresi, atau ketik chord apa pun (`Dsus4`, `F#m7b5` …). Setiap pad berbunyi saat diketuk. Melodi lalu ditulis di atas chord itu (nada panjang di ketukan kuat = nada chord). Chord tampil di atas paranada, ikut diekspor ke MusicXML/MIDI, dan dimainkan oleh pad keyboard sederhana di bawah gitar (bisa dimatikan, volume bisa diatur).
- **Chord Change** (Studio): ketuk simbol chord di atas paranada → pilih chord baru → not di bawah chord itu pindah ke **nada chord baru yang terdekat** (jarak terpendek; nada skala yang tidak bentrok tetap), atau *Keep notes*. Bisa mengganti semua chord yang sama, menambah/menghapus chord, atau mengganti seluruh progresi. Satu langkah undo.
- **Chord Finder** (Home → Chord Finder): ketuk fret di papan gitar → nama chord, termasuk slash chord (`x20003` = **G/B**, dibaca "G on B"). Atau ketik nama chord (`Asus9`, `B11add9`, `G on B`, `F#m7b5`, `Cmaj7`, `D/F#` …) → nada-nada chord, interval, catatan bila nama itu ambigu, dan bentuk chord yang bisa dimainkan; ketuk bentuk untuk mendengarnya. Mengikuti tuning dan capo. Semua dihitung di HP dari teori musik (tanpa server, tanpa AI). Tidak mendengar chord dari mikrofon.
- **My Library**: offline (SwiftData di iPhone, file JSON di Android).
- **Export**: MIDI, MusicXML, PDF (notasi + TAB), WAV (gitar saja). Guitar Pro **tidak** tersedia dan tidak ditampilkan.
- **Keamanan**: API key Anthropic hanya ada di server. Aplikasi hanya menyimpan token akses opsional untuk server Anda (Keychain di iPhone, Android Keystore di Android).

## Memasang

- **Android**: unduh `fword-studio.apk` dari release **android-latest** langsung di HP → [docs/ANDROID.md](docs/ANDROID.md).
- **iPhone tanpa Mac**: unduh `FWord.ipa` dari release **latest-build**, pasang dari PC Windows dengan Sideloadly → [docs/SIDELOAD.md](docs/SIDELOAD.md).
- **iPhone dengan Mac**: buka `FWord.xcodeproj` di Xcode 16+ → [docs/INSTALL.md](docs/INSTALL.md).
- **Server** (opsional, untuk Cloud AI, lagu penuh dan link) → [docs/BACKEND.md](docs/BACKEND.md).

## Struktur

| Folder | Isi |
|---|---|
| `Packages/FWordCore/` | Mesin inti Swift: model, teori musik, fretboard mapping, generator lokal, validator, editor + undo, layout notasi, synthesizer, eksportir MIDI/MusicXML/WAV, transkripsi audio, kontrak AI. |
| `App/`, `AppTests/`, `UITests/` | Aplikasi iPhone SwiftUI dan tesnya. |
| `android/core/` | Port Kotlin dari `FWordCore` (JVM murni) dengan tes JUnit. |
| `android/app/` | Aplikasi Android Compose dan tesnya (JVM + emulator). |
| `backend/` | Server Node.js + TypeScript: `/v1/generate` (Claude), `/v1/link-info`, `/v1/transcribe`, `/health`. |
| `transcriber/` | Layanan Python untuk lagu penuh: Demucs + basic-pitch. |
| `.github/workflows/` | `build.yml` (iPhone: tes + simulator + IPA), `android.yml` (Android: tes + emulator + APK), `transcriber.yml` (transcriber + tes end-to-end). |
| `docs/` | Panduan instalasi, backend, kontrak AI, laporan tes, status fitur. |

## Status tes

Semua tes berjalan otomatis di GitHub Actions pada setiap push. Rinciannya ada di [docs/TEST_REPORT.md](docs/TEST_REPORT.md), dan status jujur setiap fitur (dites, dijalankan, atau belum) di [docs/FEATURES.md](docs/FEATURES.md).

| Bagian | Tes |
|---|---|
| Core Swift (Linux; macOS + simulator iOS di CI) | 182 |
| Aplikasi iPhone (simulator) | 12 tes app + 6 tur UI |
| Core Kotlin (JVM) | 177 |
| Aplikasi Android | 12 tes JVM + 4 tur UI di emulator Pixel 6 + smoke test build release |
| Backend Node | 53 |
| Transcriber Python | 22 + 2 tes Demucs + 1 tes end-to-end (MP3 → server → Demucs → nada) |
| Pengukuran pada rekaman sungguhan | GuitarSet (180 take), 100 campuran lead + MUSDB18, 9 pemisah audio dibandingkan |

> Catatan jujur: aplikasi iPhone baru dijalankan di **simulator**, dan aplikasi Android di **emulator**; belum ada yang diuji di perangkat fisik. Panggilan Claude sungguhan belum pernah dijalankan karena butuh kredensial Anthropic di server Anda. Detailnya ada di [docs/FEATURES.md](docs/FEATURES.md).

| Android: Studio | Android: editor not | Android: rekam audio |
|---|---|---|
| ![](docs/screenshots/android/studio.png) | ![](docs/screenshots/android/note-editor.png) | ![](docs/screenshots/android/generate-audio.png) |

Dokumen lain: [kontrak AI](docs/AI_CONTRACT.md) · [lisensi](LICENSES.md).
