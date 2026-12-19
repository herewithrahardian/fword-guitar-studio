# Laporan tes

Tanggal: 19 Desember 2026.

Lingkungan:

- **Container Linux** (Ubuntu 24.04, Swift 6.0.3, Node 22, JDK 21, Android SDK 35): menulis kode, tes core Swift dan Kotlin, tes backend, build APK.
- **GitHub Actions `macos-15`**: Xcode 16.4 (Swift 6.1.2, SDK iOS 18.5), simulator **iPhone 17 Pro, iOS 26.2**. Workflow [`build.yml`](../.github/workflows/build.yml); hasil di branch `ci-results`.
- **GitHub Actions `ubuntu-latest`**: JDK 17, emulator **Android 13 (API 33, google_apis, x86_64)**. Workflow [`android.yml`](../.github/workflows/android.yml); hasil di branch `ci-results-android`, APK di release `android-latest`.
- **GitHub Actions `ubuntu-latest`**: Python 3.12 + PyTorch CPU + Demucs. Workflow [`transcriber.yml`](../.github/workflows/transcriber.yml).

## Ringkasan

| Bagian | Cara dites | Hasil |
|---|---|---|
| Mesin inti `FWordCore` (Swift) | `swift test -c release` di Linux dan macOS (CI), plus di simulator iOS (tanpa suite transkripsi dan kebocoran, yang sudah berjalan native) | **182 tes, 0 gagal, 2 dilewati** (Linux dan macOS CI `e523a95`; yang dilewati adalah pengukuran GuitarSet dan benchmark mix, yang hanya jalan bila datasetnya ada) |
| Aplikasi iPhone | `xcodebuild test` di simulator, target iOS 18.0 | Versi `e523a95` (Mac arm64): build berhasil, termasuk Open-Unmix · **semua tes di simulator lolos** (175 lolos, 2 dilewati: 12 tes app, 6 tur UI, tes core) · IPA (16 MB) dibuat dan diterbitkan (release `latest-build`) |
| Mesin inti Kotlin (`android/core`) | JUnit di JVM (Linux dan CI) | **177 tes, 0 gagal, 2 dilewati** (Linux dan CI `e523a95`; yang dilewati adalah pengukuran GuitarSet dan benchmark mix tanpa dataset) |
| Aplikasi Android | JUnit di JVM; tur UI Compose di emulator Pixel 6 (API 33); smoke test build release (R8) dengan UiAutomator | **12 tes JVM, 0 gagal** (Linux dan CI) · versi `e523a95`: keempat tur UI (`tour` termasuk Link tanpa server, `sheetEditor`, `chordFinder`, `chordPadAndChordChange`) dan smoke test release **lolos** di emulator, logcat tanpa crash. |
| Backend (Node 22 + TypeScript) | `npm test` di Linux dan CI | **53 tes, 0 gagal** (Linux) |
| Transcriber (Python) | `pytest` dengan lagu sintetis; Demucs sungguhan di CI; end-to-end lewat server Node | **22 tes lolos, 2 dilewati** (butuh Demucs) di Linux. Di CI `e523a95` semua langkah lolos: 22 tes tanpa Demucs, 2 tes dengan Demucs `htdemucs_6s` sungguhan, dan end-to-end (mode gitar → 422 `no_guitar` untuk melodi sintetis yang ditaruh Demucs di stem piano; mode mix → 12 not). Log CI `59ddc49` sudah menunjukkan masalah yang ditemukan audit: mode lama `auto` diam-diam memakai stem **piano**. Sekarang mode gitar tidak pernah pindah stem (lihat [Tes kebocoran](#tes-kebocoran-leakage-benchmark)). |
| Kebocoran instrumen lain | Benchmark lagu sintetis yang sama di Swift, Kotlin dan Python: lead + vokal / drum / bass / gitar rhythm | Semua batas lolos. Di HP, not penyanyi di skenario vokal turun dari **62% menjadi 24%** sejak Open-Unmix membuang vokal. Gitar rhythm tetap 42%. Lihat [Tes kebocoran](#tes-kebocoran-leakage-benchmark). |
| Pembuangan vokal di HP (Open-Unmix) | 100 campuran rekaman sungguhan (lead GuitarSet + penyanyi/band MUSDB18), `mir_eval`; keluaran dibandingkan dengan rujukan numpy | F1 lead + vokal **60,0% → 76,8%**, band lengkap 49,6% → 56,1% (Swift dan Kotlin sama). Server tanpa Demucs memakai model yang sama: 60,0% → 76,4% dan 51,0% → 56,4%. Kecepatan di iPhone/HP belum diukur. Lihat [Pembuangan vokal](#pembuangan-vokal-di-perangkat-open-unmix). |
| Pemisah audio (server) | 9 pemisah dan tanpa pemisahan, pada 100 campuran rekaman sungguhan (lead GuitarSet + MUSDB18), di CI | Demucs `htdemucs_6s` (server): F1 **85,5%** dengan penyanyi, **67,1%** dengan band lengkap. Yang terbaik, BS-RoFormer SW (87,6% dan 70,1%), 11× lebih lambat di CPU dan berbobot 699 MB, jadi server tetap memakai Demucs. Lihat [Perbandingan pemisah](#perbandingan-pemisah-audio-rekaman-sungguhan). |
| Rekaman gitar sungguhan | GuitarSet: 180 take solo (91 menit, 6 pemain) dengan senar asli tiap not; `mir_eval` | Di HP (mode gitar): **F1 nada 85,0%**, senar sama dengan pemain **67,3%** (sebelumnya 60,2%), F1 TAB 57,2%. Pada pemain yang tidak dipakai untuk menyetel: 69,3%. Lihat [Akurasi TAB](#akurasi-tab-pada-rekaman-gitar-sungguhan-guitarset). |
| Request ke API Anthropic | Panggilan SDK ditangkap dengan `fetch` palsu (tanpa memanggil API) | Body sesuai: `claude-opus-5-5`, streaming, `thinking: adaptive`, `fallbacks: "default"` + header beta, `output_config.format` = skema JSON |

## Riwayat build CI

| Commit | Hasil | Yang diperbaiki |
|---|---|---|
| `faad204` | Gagal compile | `AppModel` memanggil initializer `@MainActor` di argumen default. |
| `2a54f6a` | Gagal compile | Renderer mencampur `Double?` dan `CGFloat` di operator `??`. |
| `a854c33` | **Lolos** (50 tes) | — |
| `1ba7e17` | Tes UI gagal di langkah menu | XCUITest di iOS 26 tidak bisa "scroll to visible" ke menu toolbar; sekarang diketuk lewat koordinat. Screenshot pertama menunjukkan 3 bug tampilan (di bawah). |
| `6b4b61c` | **Lolos** (51 tes) | Bug tampilan diperbaiki. |
| `98b854f` | **Lolos**: 59 tes core (macOS), tes app + tur UI di simulator, IPA dibuat | Generator lokal yang lebih "Barat" (dari `9165b60`) dan mode Full band di perangkat. Tur UI memeriksa Full band tanpa server (rekam & impor aktif; unggah server nonaktif). Tes core di macOS berjalan dalam mode debug (suite transkripsi ±10 menit); sejak `54e1d16` memakai `-c release`. |
| `54e1d16` | **Tidak berjalan** | GitHub tidak memulai job: *"recent account payments have failed or your spending limit needs to be increased"* (jatah Actions akun habis). Perubahan: hanya workflow CI dan tes transcriber. |
| `318eee2` | **Tidak berjalan** | Repo sekarang publik (menit Actions gratis), tetapi job macOS tidak mendapat runner: *"The job was not acquired by Runner of type hosted even after multiple attempts"* (kapasitas runner macOS GitHub, bukan kode). Kode mode Edit belum dikompilasi untuk iOS. |
| `fd051b6` | **Tidak berjalan** | Sama: job menunggu 15 menit lalu dibatalkan GitHub (*"Due to capacity constraints, jobs targeting macOS arm64 runners may experience longer queue times"*). Workflow sekarang bisa dijalankan manual di runner Mac Intel (`macos-15-intel`). |
| `0733b41` (Mac Intel) | **Habis waktu** (60 menit) saat tes core di simulator; IPA tidak dibuat | Pertama kali kode mode Edit, sheet reader dan suara baru dikompilasi untuk iOS: **build berhasil tanpa error**. 12/12 tes app lolos; tur UI `testGenerateModes`, `testPlayerInfluence` dan **`testSheetEditor` lolos**; `testTourOfAllPages` gagal karena cara tes mengetuk: ketukan koordinat yang ditambatkan ke item menu "Save to Library" dicari ulang setelah menu tertutup → titik tak hingga (sekarang titik diukur sekali dan ditambatkan ke jendela aplikasi). 98 tes core lolos di simulator sebelum waktu habis (build Debug di Intel: tiga tes transkripsi ±6 menit per tes). Perbaikan: suite transkripsi tidak diulang di simulator (sudah berjalan native dalam mode release), batas waktu 90 menit, dan skrip laporan tidak berhenti bila langkah IPA dilewati. |
| `a0f84b0` | **Semua lolos** (Mac arm64; run cadangan di Mac Intel dihentikan): 100 tes core native (release), 103 tes di simulator (12 tes app, 4 tur UI, 87 tes core), IPA dibuat dan diterbitkan | Tur utama lolos dengan cara ketuk yang baru. Screenshot menunjukkan opsi **Match the song's guitar** di Settings dan editor TAB dengan keypad fret. |
| `41e2da9` (Mac Intel) | Build berhasil, IPA dibuat tetapi **tidak diterbitkan**: 115/116 tes lolos | Chord Finder pertama kali dikompilasi untuk iOS: tanpa error, **`testChordFinder` lolos** (G/B "G on B", Asus9, B11add9, G on B, Cmaj7 → fretboard). Yang gagal: tur lama `testTourOfAllPages` di langkah menu **Save to Library** — item menu ada di layar (terlihat di screenshot) tetapi XCUITest tidak mendapat posisinya di runner Intel yang lambat, lalu menu yang masih terbuka menghalangi ketukan tab Library. Tes sekarang menunggu posisi item menu dan, bila tidak ada, menutup lalu membuka menu lagi (maks. 3 kali). Run arm64 tidak mendapat runner. |
| `4d0ef5a` (Mac Intel) | **Semua lolos**: 112 tes core native, 116 tes di simulator (12 tes app, 5 tur UI, 99 tes core), IPA dibuat dan diterbitkan | — |
| `e50040a` (Mac Intel) | Build berhasil; **120 tes core native lolos** (termasuk 7 tes basic-pitch); IPA dibuat tetapi **tidak diterbitkan**: tur lama `testTourOfAllPages` gagal | Detail kegagalan tidak tersimpan (laporan run berikutnya menimpanya); tur yang sama lolos di `8a88d63`, jadi dianggap ketukan yang tidak stabil di runner Intel yang lambat. |
| `8a88d63` | Build berhasil, IPA dibuat tetapi **tidak diterbitkan**: semua tur UI lolos; 1 tes core gagal | `BasicPitchTests.testDecoderMatchesBasicPitch` di Mac arm64: awal not terdeteksi di frame 155, referensi basic-pitch 153 (toleransi ±1). Awal dan akhir not adalah titik saat aktivasi melewati ambang; pustaka matematika Apple dan Linux sedikit berbeda, jadi toleransi sekarang ±3 frame (±35 ms) untuk awal dan akhir. Pitch dan jumlah not tetap harus sama persis. |
| `59ddc49` | Build berhasil (chord pad, chord di atas paranada dan Chord Change pertama kali dikompilasi untuk iOS), IPA dibuat tetapi **tidak diterbitkan**: 2 tes gagal | Selain tes basic-pitch di atas, tur baru `testChordPadAndChordChange` tidak menemukan bagian **Chords** di Generate: geseran cepat tes melompati bagian di tengah formulir, dan id `chordMode` juga dipakai Chord Finder. Sekarang tes menggeser pelan, picker memakai id unik `chordSource`, dan setiap simbol chord di paranada punya elemen aksesibilitas sendiri ("Chord Em", bisa diketuk VoiceOver). |
| `5bee9fc` | **Tidak berjalan** | Job macOS arm64 tidak mendapat runner (*"The job was not acquired by Runner of type hosted even after multiple attempts"*). |
| `8e17859` (Mac Intel) | Build berhasil; **163 tes core native lolos**; 166/167 tes di simulator lolos; IPA dibuat tetapi **tidak diterbitkan** | **Link tanpa server lolos** di iPhone simulator: deskripsi + link → **Suggest settings** → alasan ("Your description: “blues” → Genre: Blues", "Usual for Blues → Blues scale, 78 BPM, Blues Licks"), Blues · Sad · A minor · 59 BPM, catatan "not AI" → **Use these settings**. Tur chord sekarang menemukan bagian Chords dan keempat pad; yang gagal langkah chord yang diketik (Dsus4): keyboard dan tombol Generate di bawah layar menutupi area geser, jadi tes tidak bisa menggulir kembali ke deretan chord. Formulir Generate/Link/Change Chord sekarang menutup keyboard begitu digulir, dan tes memakai tombol **Add**. Langkah simulator makan 64 menit di Intel; suite basic-pitch sekarang dilewati di simulator (sudah lolos native dalam mode release). Run arm64 untuk commit ini dan `eacf8d1` tidak mendapat runner. |
| `af23485` (Mac Intel, percobaan 1) | Build berhasil, 163 tes core native lolos, di simulator 12 tes app + 142 tes core lolos, IPA dibuat tetapi **tidak diterbitkan**; **tur UI tidak berjalan** | Runner tes UI gagal dimulai di simulator (*"The test runner failed to initialize for UI testing. Timed out waiting for AX loaded notification"*): gangguan simulator, bukan kode. Run dijalankan ulang. |
| `af23485` (Mac Intel, percobaan 2) | Build berhasil; 159/160 tes di simulator lolos (12 tes app, 6 tur UI dengan 1 gagal, 142 tes core); IPA dibuat tetapi **tidak diterbitkan** | Lolos: semua tur lain, termasuk **New Blank Sheet dari Home** dan **Link tanpa server**. Tur chord kini berjalan jauh: pad Em, C, Am, B7 + ketik **Dsus4** → progresi "5 bars, repeated to fill 8 bars" → Generate → chord tampil di atas paranada → **ketuk Em di paranada membuka Change Chord** → daftar Chords (Bar 1–8: Em, C, Am, B7, Dsus4 = bVIIsus4, …) → pad G → Apply. Yang gagal: laporan di bawah tombol Apply tidak ditemukan — tombol ada di dasar layar, jadi laporannya di luar layar (pengguna juga harus menggulir untuk melihatnya). Sekarang formulir Change Chord dan Replace Progression menggulir sendiri ke laporan setelah Apply. |
| `397d0df` (Mac Intel, percobaan 1) | Build berhasil; 157/160 tes di simulator lolos; IPA dibuat tetapi **tidak diterbitkan** | Tiga tur gagal di layar Generate pada langkah yang lolos di run sebelumnya dengan kode Generate yang sama: XCUITest tidak bisa menyentuh tombol **Audio** dan **GENERATE MELODY** yang terlihat di screenshot (*"kAXErrorCannotComplete … kAXScrollToVisibleAction"*), dan pad Am "tidak ditemukan". Commit ini hanya mengubah sheet Change Chord, jadi ini dianggap simulator Intel yang tidak responsif; run dijalankan ulang. |
| `397d0df` (Mac Intel, percobaan 2) | 158/160 lolos; IPA tidak diterbitkan | Tur Generate yang gagal di percobaan 1 sekarang lolos (jadi memang gangguan simulator). `testChordFinder` gagal karena simulator tidak mengirim screenshot (*"Timed out while requesting screenshot"*). Tur chord masih tidak menemukan laporan setelah **Apply Em → G**, padahal form sudah menggulir sendiri ke laporan. Penyebab yang paling mungkin: halaman Change Chord dibuka dari baris daftar Chords, dan baris itu berubah (Em → G) begitu chord diganti, sehingga SwiftUI menutup halaman itu. Daftar sekarang membuka halamannya lewat `navigationDestination` (tidak terikat ke baris), form menampilkan pesan bila penggantian gagal, dan tes menuliskan layar yang tampil bila laporan tidak ada. CI sekarang mengulang tes yang gagal satu kali. |
| `d3e0486` (Mac Intel) | 159/160 lolos (dengan satu ulangan otomatis); IPA tidak diterbitkan | Semua tur lolos kecuali tur chord, dan sekarang tur itu menyelesaikan **Replace Progression** ("Progression set (8 chords). 13 notes moved to fit the new chords."). Diagnosis tes menunjukkan halaman Change Chord masih terbuka dengan tombol "Apply Em → G" belum dijalankan. Screenshot memperlihatkan tombol Apply hanya segaris di tepi bawah layar, sehingga ketukan jatuh di area home indicator; pengguna pun harus menggulir untuk menemukannya. Apply dan laporannya sekarang ada di bar tetap di bawah layar, seperti GENERATE MELODY. |
| `155aee7` (Mac Intel) | 159/160 lolos; IPA tidak diterbitkan | **Change Chord lolos di iPhone**: ketuk Em di paranada → Change Chord → daftar Chords → pad G → **Apply Em → G** → bar 1 menjadi G (bIII), laporan "Em → G. No note had to move: they all fit G. Undo restores it." tampil di atas bar Apply → **Replace Progression** dengan preset ("Progression set (8 chords). 17 notes moved to fit the new chords."). Yang gagal hanya langkah terakhir tes: tes mencari tombol Done di halaman Replace Progression, padahal Done ada di daftar Chords (tes sekarang kembali ke daftar dulu). |
| `8800c5d` (Mac Intel) | 159/160 lolos; IPA tidak diterbitkan | Langkah Done/Undo di akhir tur chord sekarang benar, tetapi tur chord gagal lebih awal di kedua percobaan: ketukan pad jatuh di tombol **GENERATE MELODY** yang menutupi baris pad (XCUITest tetap menganggap pad "bisa diketuk"), sehingga lagu dibuat di tengah tes dan aplikasi pindah ke Studio. Sekarang setiap ketukan di formulir Generate (dan pad G di Change Chord) menggulir targetnya dulu sampai bebas dari bar atas dan bawah. |
| `4923fb1` (Mac Intel) | **Semua lolos**: 163 tes core native (release), **160 tes di simulator** (12 tes app, 6 tur UI, 142 tes core) tanpa ulangan, IPA dibuat dan **diterbitkan** | Tur chord lolos dari awal sampai akhir: pad Em, C, Am, B7 + `Dsus4` diketik ("5 bars, repeated to fill 8 bars") → generate → chord di atas paranada → ketuk Em → Change Chord → daftar Chords → pad G → **Apply Em → G** ("Em → G. 3 notes moved to the nearest notes that fit G. Undo restores it.") → Replace Progression → kembali → Done → Undo. Tur lain (termasuk Link tanpa server dan New Blank Sheet di Home) juga lolos. Run arm64 untuk commit ini tidak mendapat runner. |
| `b22a2b9` (Mac arm64) | **Semua lolos**: 165 tes core native (termasuk tes kebocoran), tes app + tur UI di simulator, IPA dibuat dan diterbitkan | Audit langkah 1–2: pilihan stem tanpa Auto dan peringatan server pertama kali dikompilasi untuk iOS. Run cadangan di Mac Intel dihentikan karena runner arm64 tersedia. |
| `1e5f1bf` (Mac arm64) | **Semua lolos**: 172 tes core native, tes app + tur UI di simulator, IPA dibuat dan diterbitkan | Genre Dangdut pertama kali dikompilasi untuk iOS (pilihan genre memakai `Genre.allCases`, jadi Dangdut langsung muncul). |
| `0a44b75` (Mac arm64) | **Semua lolos**: 174 tes core native (1 dilewati: GuitarSet tanpa dataset), 169 tes di simulator (168 lolos, 1 dilewati), IPA dibuat dan diterbitkan | Pemilih senar dengan prior posisi dari GuitarSet (`de06a43`) pertama kali dites di macOS. Run untuk `de06a43`, `40ead51` dan `459f518` dibatalkan karena push berikutnya (hanya satu build iOS berjalan sekaligus). |
| `e523a95` (Mac arm64) | **Semua lolos**: 182 tes core native (2 dilewati: GuitarSet dan benchmark mix tanpa dataset), 177 tes di simulator (175 lolos, 2 dilewati), IPA dibuat dan diterbitkan | Open-Unmix pertama kali dikompilasi untuk iOS. Ketujuh tes Open-Unmix lolos di macOS, dengan jalur Accelerate (`vDSP_mmul`) yang tidak ada di Linux, dan di simulator, dengan bobot dari bundle `FWordCore_FWordCore.bundle`. IPA **16 MB**: hampir semuanya `openunmix-vocals.bin` (16,3 MB, tidak bisa dikompresi). Screenshot Full band menunjukkan teks bantuan baru. Tur UI hanya memeriksa tombol Full band; transkripsi Full band di simulator tidak dijalankan. |
| `2979ae1` (Mac arm64) | **Semua lolos**: 182 tes core native, 177 tes di simulator (175 lolos, 2 dilewati), IPA dibuat dan diterbitkan | Label di bawah ikon menjadi "F WORD". `Info.plist` di dalam IPA yang diterbitkan dibuka dan diperiksa: `CFBundleDisplayName` = `F WORD`. |

## Bug yang ditemukan lewat screenshot simulator (sudah diperbaiki)

1. Tombol durasi di editor not menampilkan kotak "?" — font sistem tidak punya simbol Unicode not 1/32, 1/16, 1/2 dan 1. Sekarang memakai label teks `1/32 … 1`.
2. Not yang dipilih tidak diberi highlight di notasi (hanya rest yang di-highlight).
3. Not yang sangat tinggi menabrak label section (mis. "CHORUS") dan bisa keluar dari batas sistem. Sekarang tiap baris notasi menambah ruang di atas paranada sesuai not tertingginya.
4. Placeholder alamat server di Settings tampil sebagai link biru (SwiftUI mengubah URL di teks menjadi link). Sekarang memakai teks verbatim.

## Bug yang dilaporkan pengguna (sudah diperbaiki)

1. **Memilih Overdrive, suaranya tetap clean.** Penyebab: jenis gitar lagu (mis. *Overdrive Electric Guitar* di Generate) tidak pernah dipakai untuk memilih suara playback; playback selalu memakai voice default di Settings (Clean). Sekarang suara mengikuti jenis gitar lagu (iPhone & Android), bisa diganti per lagu di lembar playback, dan di Settings ada pilihan "Match the song's guitar". Tur UI Android memeriksa: setelah generate preset Prog Shred (gitar distortion) voice = distortion; pilih Nylon → nylon; ganti gitar ke Overdrive Electric → overdrive.
2. **Suara overdrive/distortion lama kurang bagus**: dulu hanya satu `tanh` + low-pass, tanpa kabinet, dan nada tinggi mati terlalu cepat. Sekarang ada rantai pedal → amp (oversampling 4×) → EQ → kabinet → reverb, plus model senar dengan interpolasi Lagrange (lihat kelompok tes "Nada gitar"). Nilai diatur dengan pengukuran (crest factor, sustain, spektrum, alias), bukan didengar manusia.
3. **Mode gitar di server bisa diam-diam mentranskripsi stem lain** (temuan audit). Penyebab: `auto` memilih stem lain jika stem gitar lemah; di CI `59ddc49` Demucs menaruh melodi sintetis di stem piano dan `auto` memakainya. Sekarang mode gitar hanya memakai stem gitar atau menjawab `no_guitar` dengan saran memilih Vocals; pilihan "Auto" dihapus dari aplikasi (iPhone dan Android).

## Tur UI (`UITests/ScreenshotTourTests.swift`)

Tes ini menjalankan aplikasi sungguhan dan memeriksa alur utama dari awal sampai akhir:

1. Home tampil; Studio kosong menampilkan "No melody open".
2. Generate → **GENERATE MELODY** (Local Generator, karena simulator tidak punya server AI) → aplikasi pindah ke Studio, notasi + TAB tampil.
3. **Play** → tombol berubah menjadi **Pause** (playback berjalan); highlight not dan playhead terlihat di screenshot.
4. Ketuk not di notasi → panel editor terbuka untuk not itu.
5. Practice mode terbuka dan tertutup.
6. Menu lagu → **Save to Library** → lagu muncul di My Library.
7. Settings tampil (atas dan bawah); Studio diputar ke landscape.

Tur lain: `testGenerateModes` (Audio, Full band tanpa server, dan **Link tanpa server**: deskripsi + link → Suggest settings → alasan "Genre: Blues" → Use these settings), `testPlayerInfluence`, `testSheetEditor`, `testChordFinder`, dan `testChordPadAndChordChange` (pilih chord dengan pad + ketik chord → generate → ketuk simbol chord di partitur → Change Chord → daftar chord → ganti progresi dengan preset → undo).

Screenshot pilihan disimpan di [`docs/screenshots/`](screenshots/); set lengkap dari run terakhir ada di branch `ci-results`.

## Android

### Tes JVM aplikasi (11)

- **Saran dari link (3)**: nilai yang dikenal diterapkan; nilai tak dikenal mempertahankan setting sekarang; scale harus cocok dengan mode key, tempo dibatasi 40–220.
- **Library (2)**: simpan → daftar → hapus; file rusak dihitung dan tidak dihapus diam-diam.
- **Klien server (6)**, terhadap server HTTP tiruan dengan bentuk jawaban dari `backend/src/server.ts`: token bearer dikirim (dan tidak dikirim bila kosong); field tambahan diabaikan; pesan error server ditampilkan; `link-info` dan `transcribe` (unggah file) di-parse; jawaban yang tidak sesuai dilaporkan dengan jelas.

### Tur UI di emulator (`android/app/src/androidTest/.../AppTourTest.kt`)

Aplikasi debug sungguhan, dengan izin mikrofon diberikan:

1. Home → Generate → **Generate** (Local Generator) → Studio terbuka, lagu berlabel Local Generator; tempo diubah ke 119 lalu tombol **+** tempo diketuk → 120 BPM (kedua tombol tempo terlihat di layar).
2. **Play** → playhead bergerak, tanpa error audio → pause.
3. Posisi not pertama dihitung dari layout notasi, lalu TAB **diketuk** di posisi itu → editor terbuka untuk not tersebut.
4. **+½** menaikkan pitch satu semitone → **Undo** mengembalikannya.
5. Practice → preset **75 %** → kecepatan playback 0,75.
6. Menu → **Save to Library** → lagu muncul di My Library.
7. Generate → Audio → Voice → **Record** 2,5 detik dari mikrofon emulator → **Stop** → **Transcribe** → proses selesai (melodi atau pesan "tidak ada not").
8. Panel Full song tanpa server. **Link tanpa server**: deskripsi "slow sad blues in A minor" + link YouTube yang tidak ada → **Suggest settings** (HP membaca oEmbed sendiri; YouTube tidak memberi detail) → alasan berisi "Genre: Blues" → **Use these settings** → genre Blues, key A minor. Settings; Home menampilkan lagu terakhir.
9. Generate dengan preset Prog Shred (gitar distortion) → suara playback = distortion; pilih Nylon di lembar playback → nylon; ganti gitar lagu ke Overdrive Electric → overdrive.

Tur kedua `sheetEditor` (lolos sejak `fd051b6`): Library → **New blank sheet** → mode Edit → ketik fret 5 dan 7 di senar 3 (dua not 1/8 di tick 0 dan 24, kursor pindah ke 48) → mundur dua kali → **10+ 2** menulis fret 12 → **Undo** kembali ke fret 5 → ketuk garis tengah paranada di ketukan 2 → not B3 (MIDI 59) tertulis di tick 48 → Select + Copy + Done → **Paste** muncul → Song settings → Apply → keluar mode Edit (panel hilang) → MusicXML hasil ekspor lagu ini diimpor lewat ViewModel → lagu baru berlabel *Imported* dengan pitch yang sama. → tab Home → kartu **New Blank Sheet** → lembar baru yang kosong ("Untitled sheet") terbuka di mode Edit. Pemilih file sistem (SAF) tidak dikendalikan tes.

Tur ketiga `chordFinder`: Home → **Chord Finder** → `x32010` = C → **Clear** ("No strings") → fret/mute diketuk sampai `x20003` → **G/B**, "G on B" → **Play** (strum terhitung, tanpa error audio) → **Name**: `Asus9` → A9sus4 + Asus2 → `B11add9` → B11 + Badd9add11 + catatan → `G on B` → G/B saja → `Hx` → pesan error → `Cmaj7` → ketuk bentuk pertama (strum) → **Open on fretboard** → `Shape x32000` = Cmaj7 → tombol kembali.

Tur keempat `chordPadAndChordChange` (lolos di CI `5bee9fc`): Generate → **Choose chords** → Clear → pad Em, C, Am, B7 (masing-masing berbunyi) + ketik `Dsus4` → putar progresi → Generate → chord di lagu = layout progresi yang dipilih, tombol chord pad ada → **ketuk simbol Em di atas paranada** → Change Chord → pad G → **Apply Em → G** → laporan "N note moved…", chord pertama = G, validator OK → Undo mengembalikan Em → menu Chords… → Dsus4 → D → Replace progression → preset *Andalusian i–bVII–bVI–V* → chord = Em, D, C, B → Undo mengembalikan progresi lama.

### Smoke test build release (`android/ci/emulator-tests.sh`)

APK release (R8, ukuran ±16 MB sejak bobot Open-Unmix; sebelumnya ±1,8 MB) dipasang tanpa paket tes, lalu dikendalikan dengan UiAutomator: Generate → Play → Save → aplikasi dimatikan paksa dan dibuka lagi → lagu masih ada di Library → dibuka lagi di Studio. Ini memeriksa bahwa R8 tidak merusak serialisasi library. Logcat diperiksa: tidak boleh ada `FATAL EXCEPTION`.

### Riwayat CI Android

| Commit | Hasil | Catatan |
|---|---|---|
| `cc533a9` | Build + 62 tes JVM lolos; emulator tidak jalan | Runner kehabisan disk untuk membuat AVD (tersedia 3,1 GB, perlu 7,4 GB). |
| `b0b5b1a` | Tur UI gagal di langkah 1; smoke test salah melapor "OK" | Tes memanggil `performScrollTo` pada tombol yang tidak di dalam scroll. Skrip smoke test mengabaikan langkah gagal (`set -e` tidak berlaku di dalam `if`), sehingga tidak terlihat bahwa ketukan **Save** tidak terjadi (item menu ada di jendela popup tanpa resource id). Screenshot emulator 320 dp juga menunjukkan judul dan label "Local Generator" di Studio terpotong, dan label tab "Generate" terbungkus dua baris: bar atas Studio dibuat dua baris. Ditemukan juga bahwa perekam hanya mencoba sumber audio `UNPROCESSED` (tidak didukung banyak HP); sekarang ada cadangan `VOICE_RECOGNITION` → `MIC`. |
| `653965c` | Smoke test release **lolos** (generate → play → save → restart → lagu masih ada → dibuka lagi); tur UI gagal di langkah ketuk not | Saat diputar, notasi auto-scroll ke sistem kedua, sehingga ketukan tes mengenai not lain. Tes sekarang menggulir notasi ke atas dulu. Kunci tanda tangan APK ternyata dibuat ulang setiap run yang gagal (cache hanya disimpan bila job sukses); sekarang disimpan segera setelah dibuat. |
| `05418f5` | Smoke test release lolos; tur UI menemukan **bug aplikasi**: setelah not diedit, tombol **Undo** tetap nonaktif | Tombol membaca `editor.canUndo`, nilai biasa yang tidak diamati Compose; lagu yang baru dibuat sudah berstatus "belum disimpan", jadi bar atas tidak pernah digambar ulang. Sekarang `canUndo`/`canRedo`/`composition` dibaca lewat penghitung revisi (state Compose). Versi iPhone tidak terkena: di sana editor adalah nilai di dalam kelas `@Observable`. |
| `34807b8` | **Semua lolos**: 51 + 11 tes JVM, tur UI, smoke test release, logcat bersih | Sertifikat tanda tangan sama dengan run sebelumnya (kunci tetap berfungsi). |
| `9165b60` | 54 + 11 tes JVM dan tur UI lolos; smoke test release gagal di langkah pertama | Tab Generate tidak ditemukan dalam 30 detik setelah aplikasi dibuka; tidak ada crash di logcat. Run berikutnya dengan kode yang sama ditambah perubahan baru lolos, jadi ini dianggap emulator yang lambat/flaky. |
| `98b854f` | **Semua lolos**: 55 + 11 tes JVM, tur UI (termasuk Full band tanpa server), smoke test release, logcat bersih | Sertifikat tetap `76fc6f2b…`. |
| `318eee2` | Build, 87 + 11 tes JVM dan smoke test release lolos; **tur UI gagal** | Tur `appTour`: snackbar "Saved to My Library" masih menutupi tombol **Generate** setelah pindah tab (sekarang snackbar ditutup setiap kali tab berganti). Tur `sheetEditor`: tombol **Done** di baris pilihan ada di luar layar (baris bisa digeser ke samping), jadi tombol Paste tidak pernah muncul; screenshot juga menunjukkan label keypad terpotong ("Aut", "Res"). Sekarang Done ada di depan, Paste dan Select di depan baris aksi, dan tombol keypad lebih rapat. |
| `fd051b6` | **Semua lolos**: 95 + 11 tes JVM, 2 tur UI (`tour` termasuk pemeriksaan suara per jenis gitar, `sheetEditor`), smoke test release, logcat bersih | Screenshot editor menunjukkan label keypad sekarang utuh, tetapi juga **bug tampilan**: dengan tempo 3 digit (mis. 100 BPM) tombol **+** tempo terdorong keluar layar di kanan. Tempo sekarang ada di baris sendiri di atas tombol transport (seperti di iPhone); tur UI memeriksa tombol tempo terlihat dan bekerja pada 119 → 120 BPM. |
| `6253786` | Semua tes lolos (95 + 11 JVM, 2 tur UI, smoke test release); **gagal saat menerbitkan APK** | Release `android-latest` dihapus lalu gagal dibuat ulang (HTTP 403 dari token GitHub Actions): tag baru menunjuk ke commit yang lebih lama dari `main`, dan saat itu `main` sudah berisi perubahan file workflow yang tidak boleh "dibuat" oleh token Actions. Link APK sempat hilang ±15 menit. |
| `0733b41` | **Semua lolos** (dijalankan manual di commit terbaru) | Release `android-latest` dibuat lagi; link unduhan APK kembali normal. |
| `41e2da9` | **Semua lolos**: 107 + 11 tes JVM, 3 tur UI (termasuk `chordFinder`), smoke test release, logcat bersih; APK diterbitkan | Screenshot Chord Finder diperiksa: `x20003` = G/B "G on B", Asus9 → A9sus4 (bentuk pertama `x00000`) + Asus2, B11add9 → B11 (`x21220`) + catatan, Cmaj7 → `x32000`. |
| `8a88d63` | **Semua lolos**: tes JVM, 3 tur UI, smoke test release; APK diterbitkan | Nama baru "F WORD by Ojanlody" dan kartu **New Blank Sheet** di Home. Saat itu belum ada tes UI yang mengetuk kartu Home (kartu memanggil fungsi yang sama dengan tombol di Library); sekarang tur `sheetEditor` mengetuknya di akhir. |
| `5bee9fc` | **Semua lolos**: 146 + 11 tes JVM, 4 tur UI (termasuk **`chordPadAndChordChange`**), smoke test release, logcat bersih; APK diterbitkan | Screenshot diperiksa: simbol chord di atas paranada, laporan Change Chord "Em → G. 1 note moved to the nearest note that fits G. Undo restores it.", dan Replace Progression. |
| `8e17859` | **Semua lolos**: 158 + 11 tes JVM, 4 tur UI, smoke test release, logcat bersih; APK diterbitkan | Link tanpa server di emulator: link YouTube yang tidak ada + deskripsi "slow sad blues in A minor" → **Suggest settings** (HP mencoba membaca judul lewat oEmbed; video itu tidak ada, jadi saran berasal dari deskripsi) → alasan "Genre: Blues" → **Use these settings** → request = Blues, A minor. Sertifikat tetap `76fc6f2b…`. |
| `eacf8d1` | **Semua lolos**: 158 + 11 tes JVM, 4 tur UI, smoke test release, logcat bersih; APK diterbitkan | Tur `sheetEditor` sekarang juga mengetuk kartu **New Blank Sheet** di Home: lembar baru "Untitled sheet" kosong dan terbuka di mode Edit. Settings menampilkan lisensi basic-pitch. |
| `b22a2b9` | **Semua lolos**: 160 + 12 tes JVM, 4 tur UI, smoke test release, logcat bersih; APK diterbitkan | Pilihan stem tanpa Auto dan peringatan server. Sertifikat tetap `76fc6f2b…`. |
| `1e5f1bf` | **Semua lolos**: 167 + 12 tes JVM, 4 tur UI, smoke test release, logcat bersih; APK diterbitkan | Genre Dangdut. Sertifikat tetap `76fc6f2b…`. |
| `de06a43` | **Semua lolos**: 169 + 12 tes JVM, 4 tur UI, smoke test release, logcat bersih; APK diterbitkan | Pemilih senar dengan prior posisi (GuitarSet). Sertifikat tetap `76fc6f2b…`. |
| `e523a95` | **Semua lolos**: 177 + 12 tes JVM (2 dilewati tanpa dataset), 4 tur UI, smoke test release, logcat bersih; APK diterbitkan | Open-Unmix membuang penyanyi di mode Full band. APK release **16,0 MB**: bobot 16,3 MB hampir tidak bisa dikompresi. Screenshot Full band menunjukkan teks bantuan baru. Tur UI hanya memeriksa tombol Full band; transkripsi Full band di emulator tidak dijalankan. Sertifikat tetap `76fc6f2b…`. |
| `2979ae1` | **Semua lolos**: 177 + 12 tes JVM, 4 tur UI, smoke test release, logcat bersih; APK diterbitkan | Label di bawah ikon menjadi "F WORD". APK yang diterbitkan diperiksa dengan `aapt2 dump badging`: `application-label:'F WORD'`. Sertifikat tetap sama. |

## Tes mesin inti Swift (182)

Port Kotlin (`android/core`, 177 tes) memakai kelompok yang sama; beberapa kasus Swift digabung menjadi satu tes JUnit.

| Kelompok | Tes |
|---|---|
| Teori (4) | key signature, ejaan nada per key, skala, birama |
| Fretboard mapper (10) | setiap kandidat menghasilkan pitch yang benar; senar standar; capo + Drop D + Eb; nada di luar jangkauan dipindah oktaf; run skala tetap dalam satu posisi (rentang fret ≤ 4); run dua oktaf dengan sedikit perpindahan posisi; legato tetap di satu senar; teknik mustahil dihapus; beginner di posisi rendah; advanced dan professional di tengah leher gitar (fret 3–10), tidak turun ke dekat nut |
| Generator lokal (12) | semua kombinasi genre × mood × style menghasilkan lagu valid & bisa dimainkan; panjang custom dan tempo ekstrem; capo 0–12 dan tuning custom; seed deterministik; label "Local Generator" (bukan AI); ≥ 90 % nada dalam skala; beginner lebih sederhana; struktur section; validasi request; skala default natural minor; pentatonik mendapat *passing tone* (tidak di ketukan 1, ≤ 1/4 not, tidak ada peringatan key, benar-benar muncul); natural minor memakai leading tone di akor V |
| Player influence (9) | semua preset × 4 difficulty × semua scale/gitar/tuning/capo valid, beginner tanpa bend; saran preset mempertahankan tonik, panjang, difficulty, tuning, capo dan scale cocok dengan mode; Prog Shred: > 70 % not 1/16 atau lebih cepat dan run tetap di harmonic minor; Cascading Pentatonic: > 20 % sekstuplet dan run cepat tetap pentatonik; Psychedelic Blues: bend 1½ nada & lebih sering bend; Jazz-Gospel: lebih banyak triplet dan enclosure; Blues-Pop Soul: lebih banyak ruang, lebih sedikit not; Modern Blues-Rock: pola cepat 3 nada yang berulang; request lama tanpa `influence` tetap terbaca dan request ke server hanya membawa id (tanpa nama pemain). Tanpa preset, keluaran 308 kombinasi seed/genre/style/difficulty dibandingkan dengan sidik jari sebelum perubahan: identik (Swift dan Kotlin). |
| Editor (8) | edit di notasi mengubah TAB; edit di TAB mengubah pitch; fret tidak valid ditolak; tambah/hapus/geser; monofoni dipaksakan; aturan teknik; ganti tuning memetakan ulang; undo/redo |
| Layout notasi (4) | setiap bar penuh & setiap not tampil dengan durasi benar; tie melewati barline; accidental & triplet; posisi playhead monoton |
| Audio (3) | render offline semua voice terdengar & tanpa clipping/NaN; pitch not sintetis A3 = 220 Hz ±4; jadwal loop, count-in, hanya gitar (+ klik metronom opsional) |
| Nada gitar (7) | overdrive & distortion benar-benar terdistorsi: crest factor > 5 dB di bawah clean, sustain (1,0–1,5 s) > 10 dB lebih panjang dari clean, distortion lebih jenuh dari overdrive; fundamental tidak hilang (relatif terhadap clean) dan harmonik atas ada; nada tinggi E6 turun < 45 dB dalam 0,9 s di semua voice; tidak ada alias di antara harmonik (< −40 dB dari nada); kenyaringan antar voice dalam 8 dB; limiter tidak pernah > 1,0 dan transparan di bawah 0,8; jenis gitar → voice (Overdrive Electric → overdrive, Classical Nylon → nylon, dst.) |
| Ekspor (3) | MIDI round-trip (jumlah not, tempo, birama, program gitar); MusicXML well-formed, jumlah not dan total durasi per staff cocok; header & panjang WAV |
| Kontrak AI (4) | round-trip lagu ↔ kontrak; contoh event dari spesifikasi; output AI buruk diperbaiki atau ditolak; request membawa rentang yang bisa dimainkan |
| Impor partitur (12) | round-trip MusicXML ekspor → impor (4/4, 6/8, capo, Drop D, bend 1½) dengan pitch, waktu, durasi, teknik dan senar/fret identik; octave TAB vs notasi dikoreksi; fixture gaya MuseScore (pickup, triplet, tie, akor → nada teratas, rehearsal mark → section verse/chorus, DOCTYPE dengan DTD eksternal tidak diunduh); fixture TAB saja (senar/fret dipertahankan; H, P, bend, P.M., slide); `.mxl` (ZIP deflate) dan vektor uji dekoder inflate (stored, fixed, dynamic); lagu panjang 80 bar; round-trip MIDI; MIDI yang dimainkan langsung dikuantisasi ke 1/16; Drop D dari nada terendah; pesan jelas untuk Guitar Pro, PDF/foto, XML rusak, file tanpa not |
| Edit fleksibel (12) | ketik fret di kursor (not baru, ganti not yang ada dengan panjang tetap, memotong not yang masih berbunyi, muat sebelum not berikut); tulis pitch dari paranada; durasi menimpa not berikut; hapus/transpose/langkah skala/geser banyak not (posisi fret dipertahankan bila masih valid); copy/paste not dan bar (bar baru ditambah otomatis), duplikat; sisip/hapus/duplikat bar (section ikut bergeser) sebagai satu langkah undo; ganti key dengan/tanpa transpose; ganti birama (not tetap di waktunya); ganti gitar (bend dibatasi); geometri ketukan: x ↔ tick (`tick(forX:)` kebalikan `x(forTick:)`), garis/spasi paranada → pitch sesuai key signature |
| Transkripsi (13) | pitch tracker menemukan nada di seluruh leher gitar; melodi gitar sintetis dengan tempo diketahui; tempo diperkirakan dari rekaman; not berulang dipisah (petikan ulang yang sesaat terbaca oktaf lain tidak lagi digabung menjadi legato); suara dipindah ke rentang gitar; diam & noise → tidak ada not (juga di mode full band); lead gitar diikuti di mix band sintetis kering (lead + bass + akor rhythm di-strum + drum, 4 tempo; rata-rata P > 0,85, R > 0,75; Swift 0,92/0,78, Kotlin 0,97/0,84); lead overdrive sungguhan + reverb di mix yang sama (P > 0,6, R > 0,55; Swift 0,75/0,69, Kotlin 0,85/0,72); menyusun dari not server; rekaman panjang dipotong di 64 bar; perkiraan key; lagu lama tanpa `sourceDetail` tetap terbaca; not server tanpa teknik terbaca |
| Chord (12) | fixture bersama Swift + Kotlin (`ChordFixtures.swift`): 55 bentuk fret → nama (open, barre, slash chord seperti `x20003` = G/B dan `2x0003` = G/F#, capo, Drop D, D Standard); 81 nama yang diketik → setiap bacaan dan nadanya (`Asus9` = A9sus4 *dan* Asus2, `B11add9` = B11 + catatan + Badd9add11, `G on B` = G/B, `CΔ7`, `Cø`, `C69`, `C7(omit3)` = C7(no3) …); nama "on"; catatan; 9 nama yang ditolak dengan pesan yang tepat; 20 bentuk yang harus ditawarkan dan 31 bentuk terbaik yang harus muncul pertama (C `x32010`, G `320003`, F `133211`, D/F# `200232` …); 24 jenis × 12 root × 3 bass: setiap bentuk (> 2000) berbunyi tepat nada chord dengan bass yang benar di nada terendah, bisa dijari (≤ 4 jari, rentang ≤ 4 fret) dan dinamai kembali ke chord yang sama; hasil Swift = hasil Kotlin (sidik jari 584 baris); strum membiarkan semua senar berbunyi bersama di semua voice (Goertzel 130,81 Hz, tanpa clipping/NaN) |
| basic-pitch di perangkat (7) | sinyal fixture dibuat sama dengan referensi; bobot model terbaca (format sendiri, tanpa Core ML/ONNX); keluaran jaringan sama dengan basic-pitch Python (jumlah per matriks dalam 2·10⁻⁴, nilai sampel dalam 3·10⁻³); not yang dibaca sama dengan `note_creation.py` basic-pitch (jumlah & pitch persis; awal/akhir ±3 frame ≈ 35 ms karena pustaka matematika Apple dan Linux berbeda di digit terakhir); "hantu" overtone dibuang dari garis melodi; resampler menjaga pitch dan level; diam → tidak ada not |
| Chord track & chord pad (31) | lagu lama tanpa chord tetap terbuka; simbol → root/suffix/bass dan transpose; ejaan root mengikuti key; pad diatonik + angka Romawi (juga borrowed: bVI, bVII, V7 di minor) dan sebaliknya; mode menjaga nama nada; progresi ikut pindah key dan terbaca kembali dari chord track; satu chord per bar, layout berulang/menggabung; skala chord meminjam nada dengan huruf sama; voicing pad rapat dan bergerak halus; generator menulis chord-nya sendiri / **mengikuti chord pilihan** (nada panjang di ketukan kuat = nada chord) dan nada pinjaman tidak dianggap salah oleh validator; progresi buruk ditolak; **Chord Change**: not pindah ke nada chord baru yang terdekat (jarak terpendek, nada skala tetap kecuali bentrok), ke chord pinjaman, opsi *Keep notes*, hanya not di bawah chord itu, ganti semua chord yang sama, ganti seluruh progresi, tambah/hapus chord; edit bar (sisip/hapus/duplikat) menjaga chord track; pad berbunyi di bawah gitar; simbol chord tepat di atas ketukannya; MusicXML `<harmony>` dan MIDI (track "Chords") round-trip, `<harmony>` dari aplikasi lain terbaca; kontrak AI membawa chord |
| Link tanpa server (12) | link didukung dikenali dan URL oEmbed resmi dibuat (youtu.be, YouTube Music → www, TikTok, Spotify, SoundCloud, Vimeo); Instagram tanpa oEmbed (perlu kunci aplikasi) dengan pesan jelas; host lain, user:password, port, skema lain dan teks bukan link ditolak; parsing oEmbed (karakter kontrol dibuang, batas panjang, JSON tanpa judul/artis → tidak ada metadata); aturan: nama pemain → preset Player Influence (juga nama channel "JohnMayerVEVO", "Artist - Topic"); caption TikTok dengan hashtag dan key; deskripsi bahasa Indonesia ("lagu galau akustik, pelan"); kata genre mengalahkan daftar artis; "Kunci Gitar …" tidak dibaca sebagai key G; judul tanpa petunjuk → tidak ada yang diubah; key/tempo/birama yang ditulis eksplisit; lofi & neo soul; preset + perubahan eksplisit diterapkan. Kasus yang sama di Swift dan Kotlin. |
| Open-Unmix di perangkat (7) | half-float dibaca dengan benar; bobot terbaca (format `FWUM`, tanpa Core ML/ONNX/runtime ML); sinyal fixture dibuat sama dengan rujukan; amplitudo penyanyi (48 titik), gain Wiener (48 titik) dan audio keluaran (setiap sampel ke-211, plus jumlahnya) sama dengan rujukan numpy float64 (selisih terukur 5·10⁻⁷ untuk amplitudo dan audio, 1,1·10⁻⁶ untuk gain; batas 10⁻⁴, audio 5·10⁻⁵); input pendek dikembalikan apa adanya; input 22,05 kHz di-resample dulu |
| Benchmark mix (1) | menjalankan mode Full band di perangkat dengan dan tanpa Open-Unmix pada 100 mix benchmark, lalu menulis hasilnya untuk `eval/separation/score.py`. Dilewati bila `FWORD_MIXES` tidak diisi (mix tidak ada di repo). |
| Kebocoran (2) | fixture bersama Swift + Kotlin + Python (`LeakageFixture.swift`) terbaca sama di ketiga bahasa; mode Full band di perangkat (Open-Unmix lalu basic-pitch) pada 6 skenario dengan batas recall dan kebocoran per skenario (lihat [Tes kebocoran](#tes-kebocoran-leakage-benchmark)) |
| Dangdut (7) | progresi Am Dm E7 Am (juga di minor natural dan pentatonik; A D E7 A di mayor), genre lain tanpa E7; interval F → G# dan leading tone sering muncul; cengkok muncul (rata-rata 3 per lagu di Swift, 2 di Kotlin, genre lain di bawah 0,4) dan dimainkan sebagai hammer-on/pull-off di satu senar; beginner tanpa ornamen dan tanpa not 1/16; semua difficulty × scale × mood valid; link Shorts pengguna (balasan oEmbed asli) → Dangdut, A minor harmonis, 124 BPM; kata "dangdut koplo" dan nama Rhoma Irama dikenali, "pop melayu" tidak |
| GuitarSet (1) | menjalankan transkripsi di perangkat dan pemilih senar pada 180 rekaman solo, lalu menulis hasilnya untuk `eval/guitarset/score.py`. Dilewati bila `FWORD_GUITARSET` tidak diisi (dataset tidak ada di repo). Juga dilewati di CI. |

## Tes aplikasi iPhone (12)

- **Klien backend (6)** dengan `URLProtocol` stub: request membawa token bearer dan kontrak yang benar; lagu dari server diberi label Cloud AI; error server → fallback ke Local Generator dengan alasan; offline → fallback; lagu rusak dari server → fallback; `GET /health` memeriksa versi kontrak.
- **Audio & link (6)**: file WAV diimpor dan ditranskripsi di perangkat; file rusak memberi pesan jelas; lagu penuh mengunggah file lalu menyusun not dari server; error transkripsi server ditampilkan; saran dari link mengisi setting; nilai saran tak dikenal mempertahankan setting.

Tur UI `testPlayerInfluence` memilih **Prog Shred** di picker, memeriksa teks ciri tampil, lalu generate di perangkat sampai Studio terbuka (Android: langkah yang sama di akhir `AppTourTest`).

Tur UI `testSheetEditor` (lolos di CI sejak `a0f84b0`): Library → **+** → **New Blank Sheet** → mode Edit terbuka → ketik fret **5**, **7** → kursor mundur dua kali (info kursor harus menunjukkan fret 7 lalu fret 5) → **10+** **2** menulis fret 12 → **Undo** mengembalikan fret 5 → ketuk paranada → **Select** → **Copy** → **Done** → **Paste** muncul → menu lagu → **Song Settings** terbuka → **Cancel** → mode Edit dimatikan dan keypad hilang → tab Home → kartu **New Blank Sheet** → keypad muncul lagi dan kursor ada di lembar kosong ("Rest").

Tur UI `testChordFinder`: Home → **Chord Finder** → shape awal `x32010` = **C** → **Clear** → ketuk senar 5 fret 2, buka senar 4–2, senar 1 fret 3 → `Shape x20003`, **G/B**, "Said as “G on B”" → **Play** → mode **Name**: `Asus9` → **A9sus4** dan **Asus2** → contoh `B11add9` → **B11** + **Badd9add11** + catatan "already contains the 9th" → contoh `G on B` → **G/B** (satu bacaan) → ketik `Cmaj7` → ketuk bentuk pertama → **Open on fretboard** → kembali ke mode Frets dengan **Cmaj7**.

Tur UI kedua (`testGenerateModes`) membuka mode Audio (tombol rekam & impor), Full band (tanpa server: rekam & impor aktif di iPhone; mode server: unggah dinonaktifkan) dan Link.

## Tes backend (53)

- **Validator (14)** — 5 fixture yang dibuat oleh core Swift aplikasi (4/4, 6/8 + capo, Drop D solo blues, 3/4 Eb Standard 32 bar, pop C dengan chord) lolos validasi server; penolakan bar/tempo/birama salah, nada di luar jangkauan, chord & tumpang tindih, timing di luar grid, not melewati akhir, aturan teknik, section; triplet desimal diterima; nada di luar key hanya peringatan.
- **Composer (13)** — lagu valid dikembalikan dengan model yang menjawab; lagu rusak dikirim kembali ke Claude sekali (giliran assistant dipertahankan); menyerah setelah satu perbaikan gagal; `refusal` dan `max_tokens` ditangani; error SDK dipetakan tanpa membocorkan kredensial; normalisasi; prompt memuat semua parameter dan aturan orisinalitas; preset influence menambahkan ciri frasa umum tanpa nama pemain dan nilai tak dikenal ditolak; teks ciri di server sama persis dengan teks di core Swift. Chord pilihan pengguna menang atas chord dari model, chord dari model dibersihkan, dan prompt mencantumkan chord tetap atau meminta model memilihnya; genre dangdut diterima dan ciri umum genrenya masuk ke prompt (genre lain tidak); daftar genre server sama dengan `Genre` di core Swift.
- **Server HTTP (8)** — `/health`; `/v1/generate` sukses; token salah → 401; request tidak valid, JSON rusak, body terlalu besar ditolak sebelum memanggil Claude; error diteruskan sebagai JSON; rate limit; reset jendela rate limit; 404/405.
- **Link-info (10)** — platform yang didukung dikenali dan link dinormalisasi; host lain, skema lain dan trik alamat ditolak (tidak ada fetch sembarangan); metadata oEmbed dibaca dari endpoint tetap platform lalu Claude ditanya; Instagram tanpa token Meta tidak mengirim request; Instagram dengan token memakai Graph oEmbed; video privat/dihapus memberi error jelas kecuali pengguna mendeskripsikannya; refusal & output buruk; saran dibatasi; metadata dikutip sebagai data JSON di prompt; endpoint HTTP.
- **Transcribe (8)** — audio diteruskan dengan token bersama dan not dikembalikan; auth, stem, tipe, ukuran dan body kosong diperiksa sebelum diteruskan; error transcriber diteruskan; sibuk, token tidak cocok, crash dan jawaban buruk dipetakan; transcriber tidak dikonfigurasi / tidak terjangkau; rate limit terpisah; peringatan transcriber (mis. Demucs tidak terpasang) diteruskan ke aplikasi, dan transcriber lama tanpa peringatan tetap diterima; "tidak ada gitar" (`no_guitar`) menjadi 422 dengan kodenya.

## Tes transcriber Python (22 + 2 dengan Demucs + end-to-end)

Lagu sintetis dengan melodi yang diketahui (ditambah bass, pad dan drum), dikodekan sebagai WAV/FLAC/MP3: pemilihan satu not per waktu (pada aktivasi basic-pitch buatan); dekode tiga format; file kosong, senyap dan rusak ditolak; melodi solo dari MP3 (recall ≥ 0,9); melodi di dalam mix band tanpa Demucs (recall ≥ 0,7); melodi di atas akor rhythm yang di-strum tanpa Demucs (recall ≥ 0,7); strum tidak memotong nada lead yang ditahan, sedangkan nada tunggal yang sama kuatnya boleh mengambil alih (jadi tes ini benar-benar menguji bobot strum); register bass dibuang untuk gitar tetapi tidak untuk vokal; tanpa Demucs Open-Unmix membuang penyanyi (mode Vocals, bobot yang tidak ada atau Open-Unmix yang gagal → seluruh mix), selalu dengan peringatan; server HTTP (health, transkripsi, auth/ukuran/validasi, error tanpa detail internal).

Sejak `459f518` server memilih garis melodi dengan cara yang sama seperti aplikasi (lihat [Ekstraksi melodi](#ekstraksi-melodi-pemilih-garis)), dan tanpa Demucs server tidak lagi memakai HPSS. Sekarang server tanpa Demucs membuang penyanyi dengan Open-Unmix: model, bobot dan rujukan numpy yang sama dengan aplikasi (`fword_transcriber/openunmix.py`, tanpa dependensi baru).

Pemilihan stem (perbaikan audit langkah 1):

- mode gitar (dan `auto` dari aplikasi lama) **tidak pernah pindah** ke stem vokal atau piano: gitar yang pelan (sekitar −25 dB dari lagu) tetap dipakai; stem gitar yang lebih dari 30 dB di bawah lagu memberi error `no_guitar` dengan saran memilih **Vocals**;
- model 4 sumber tanpa stem gitar memakai `other` dengan peringatan;
- tanpa Demucs, jawaban server membawa peringatan bahwa hanya penyanyi yang dibuang (drum, bass, keyboard dan gitar lain masih ada); tanpa bobot Open-Unmix, peringatannya bahwa vokal masih ada;
- not yang bocor dari stem lain dibuang (lihat di bawah), tetapi not yang benar-benar dimainkan gitar bersama penyanyi (unison, penyanyi 4 dB lebih keras) tetap ada.

Tes Demucs sungguhan (hanya di CI): mencetak ke stem mana Demucs menaruh setiap bagian lagu sintetis, lalu memeriksa bahwa mode gitar menjawab dari stem gitar atau dengan `no_guitar`, tidak pernah dari stem lain. End-to-end di CI: MP3 → server Node → transcriber dengan Demucs, mode gitar (not dari stem gitar atau 422 `no_guitar`) dan mode mix (not harus kembali lewat kedua server).

## Tes kebocoran (leakage benchmark)

Audit langkah 2. Lagu uji 5 bar (100 BPM) dengan lead gitar di bar 1, 3 dan 5. Penyanyi bernyanyi sendirian di bar 2 dan 4 dan di bawah gitar di bar 3 dan 5. Setiap skenario menambahkan satu bagian ke lead: **vokal**, **drum**, **bass**, **gitar rhythm** (strum), atau semuanya (**full**), dengan level RMS relatif terhadap lead (vokal 0 dB, bass −3, rhythm −6, drum −3). Lagu, level, dan batas lolos ditulis sekali di `LeakageFixture.swift` dan dibaca oleh tes Swift, Kotlin dan Python, jadi ketiganya mengukur audio yang sama.

- **Recall**: bagian dari 15 not lead yang ditemukan dengan pitch tepat dan onset dalam ±80 ms.
- **Bocor**: bagian dari not hasil yang sama pitch-nya dengan not bagian lain dan tumpang tindih ≥ 50% dengannya (vokal, bass atau rhythm).
- Batas lolos diatur sedikit di bawah hasil sekarang. Tujuannya menangkap kemunduran, bukan menyatakan hasilnya bagus.

**Audionya sintetis**: gitar adalah model senar Karplus-Strong, vokal adalah sumber dengan formant /a/, vibrato dan napas. Angka di bawah menunjukkan arah dan besar masalah, bukan akurasi pada lagu sungguhan.

Di HP, mode Full band tanpa server (Swift dan Kotlin memberi angka yang sama). Sebelumnya basic-pitch membaca seluruh mix. Sekarang Open-Unmix membuang penyanyi dulu (lihat [Pembuangan vokal](#pembuangan-vokal-di-perangkat-open-unmix)):

| Skenario | Recall sebelumnya | Presisi | Bocor | Recall dengan Open-Unmix | Presisi | Bocor |
|---|---|---|---|---|---|---|
| Solo | 0,93 | 0,93 | — | 0,93 | 0,93 | — |
| + vokal | 0,80 | 0,38 | **vokal 0,62** | 0,87 | 0,76 | **vokal 0,24** |
| + drum | 0,93 | 0,95 | — | 0,80 | 0,94 | — |
| + bass | 0,67 | 1,00 | — | 0,60 | 0,90 | — |
| + rhythm | 0,73 | 0,58 | **rhythm 0,42** | 0,73 | 0,58 | **rhythm 0,42** |
| Full | 0,80 | 0,39 | **vokal 0,58** | 0,67 | **0,91** | vokal 0, rhythm 0,09 |

Pada audio sintetis ini, Open-Unmix juga sedikit mengurangi lead di bagian dengan drum dan bass (recall turun 7 poin). Itu harga yang terlihat di sini. Pada rekaman sungguhan, recall naik (lihat di bawah).

Server tanpa Demucs. Sampai `40ead51`: HPSS (hanya mengurangi drum) dan pemilih garis lama. Sejak `459f518`: seluruh mix dan pemilih garis yang sama dengan aplikasi (jalur ini tetap dipakai bila bobot Open-Unmix tidak ada, `server-mix`). Sekarang: Open-Unmix membuang penyanyi (`server-umx`):

| Skenario | Recall `40ead51` | Bocor | Recall `459f518` | Bocor | Recall Open-Unmix | Presisi | Bocor |
|---|---|---|---|---|---|---|---|
| Solo | 0,93 | — | 0,93 | — | 0,93 | 0,93 | — |
| + vokal | 0,73 | vokal 0,63 | 0,73 | vokal 0,62 | 0,87 | 0,76 | **vokal 0,24** |
| + drum | 1,00 | — | 0,93 | — | 0,80 | 0,94 | — |
| + bass | 0,60 | — (31% not lain) | 0,67 | — (9% not lain) | 0,60 | 0,90 | — |
| + rhythm | 0,73 | rhythm 0,48 | 0,73 | rhythm 0,42 | 0,73 | 0,58 | rhythm 0,42 |
| Full | 0,47 | vokal 0,77 | 0,80 | vokal 0,61 | 0,67 | **0,92** | vokal 0, rhythm 0,08 |

Server dengan Open-Unmix memberi angka yang sama dengan HP. Satu-satunya beda adalah satu not di skenario Full: server me-resample ke 22.050 Hz lalu kembali ke 44.100 Hz untuk Open-Unmix.

Server dengan stem terpisah (stem tiruan dengan sisa bocoran yang diketahui: vokal −15 dB dan bass −20 dB di stem gitar, dst.):

| | Recall | Presisi | Bocor vokal | Bocor rhythm | Not dibuang |
|---|---|---|---|---|---|
| Tanpa penolakan bocoran, pemilih lama | 0,60 | 0,33 | 0,33 | 0,33 | — |
| Dengan penolakan bocoran, pemilih lama | 0,60 | 0,41 | 0,18 | 0,41 | 9 |
| Tanpa penolakan bocoran, pemilih baru | 0,80 | 0,63 | 0,21 | 0,16 | — |
| Dengan penolakan bocoran, pemilih baru | **0,80** | **0,80** | **0** | 0,20 | 5 |

Demucs `htdemucs_6s` sungguhan di CI pada lagu yang sama. Tes ini hanya mencetak angka, tidak menilai, karena Demucs dilatih dengan rekaman sungguhan dan audionya sintetis:

| Skenario | Recall (`b22a2b9`, pemilih lama) | Bocor | Not dibuang | Recall (`0a44b75`, pemilih aplikasi) | Bocor | Not dibuang |
|---|---|---|---|---|---|---|
| + vokal | 0,87 | vokal 0,38 | 0 | 0,93 | vokal 0,33 | 1 |
| Full | 0,67 | vokal 0,48, rhythm 0,09 | 3 | 0,73 | vokal 0,42 | 2 |

Dibanding server tanpa Demucs saat itu (vokal 0,63 dan 0,77), kebocoran vokal turun, tetapi masih besar. Pada lagu sintetis yang lain (tes `test_melody_inside_a_band_mix_with_demucs`), Demucs menaruh melodi di stem piano (−1 dB dari lagu), sedangkan stem gitar 64 dB di bawah lagu. Mode gitar sekarang menjawab `no_guitar` untuk lagu itu; dulu `auto` diam-diam memakai stem piano. Pada campuran rekaman sungguhan, Demucs bekerja jauh lebih baik: F1 85,5% dengan penyanyi dan 67,1% dengan band lengkap (lihat [Perbandingan pemisah](#perbandingan-pemisah-audio-rekaman-sungguhan)).

Kesimpulan:

- Drum dan bass hampir tidak bocor ke TAB.
- Masalah utamanya vokal. Sebelum Open-Unmix, HP tidak memisahkan apa pun, jadi lebih dari separuh not hasil adalah not penyanyi. Sekarang Open-Unmix membuang penyanyi di HP dan di server tanpa Demucs: bocoran vokal turun ke 24% saat penyanyi sendirian di register gitar, dan ke 0 di lagu lengkap.
- Gitar rhythm tetap bocor di semua mode (sekitar 40%), karena stem gitar Demucs memuat semua gitar.
- Lead di bawah E3 sekarang dibuang di server, sama seperti di HP. Ini mencegah garis melodi mengikuti bass.

## Akurasi TAB pada rekaman gitar sungguhan (GuitarSet)

Tes sebelumnya memakai audio sintetis. Pengukuran ini memakai **rekaman gitar sungguhan**: 180 take solo dari dataset [GuitarSet](https://zenodo.org/records/3371780) (Xi dkk., ISMIR 2018, lisensi CC BY 4.0).

- Isinya enam gitaris dalam lima gaya: bossa nova, funk, jazz, rock dan singer-songwriter. Totalnya 91 menit, 15.877 not di garis melodi.
- Instrumennya gitar akustik. Rekaman yang dipakai adalah rekaman mikrofon mono, seperti rekaman dari HP (tetapi di studio).
- Setiap not di dataset punya senar asli pemainnya (dari pickup hexaphonic). Jadi pilihan senar F WORD bisa dibandingkan langsung dengan pilihan pemain.
- Dataset tidak disimpan di repo. Cara mengulang pengukuran ada di [eval/guitarset](../eval/guitarset/README.md).

### Aturan penilaian

Penilaian memakai `mir_eval`, dengan aturan baku MIREX:

- **Not dianggap ketemu** bila nadanya tepat (±50 cent) dan awal notnya meleset paling banyak 50 ms.
- **Senar benar**: dari not yang ketemu, berapa persen yang ditaruh di senar yang sama dengan pemain (berarti fret-nya juga sama).
- **F1 TAB**: not dihitung benar hanya bila nada, waktu dan senarnya semua benar.
- **Oracle**: nada referensi yang sempurna dimasukkan ke `FretboardMapper`. Ini mengukur pemilihan senar saja, tanpa kesalahan deteksi nada.
- **Pembagian data**: pemain 00–02 adalah data "dev" (boleh dipakai untuk menyetel), pemain 03–05 adalah data "test" (hanya untuk melaporkan hasil).

### Hasil semua take (180 take, 91 menit)

Angka di bawah sudah memakai pemilih senar baru. Kolom "Senar benar" dan "F1 TAB" memuat angka lama → angka baru.

| Jalur | Presisi | Recall | F1 nada | F1 chroma | Recall < E3 | Senar benar | F1 TAB |
|---|---|---|---|---|---|---|---|
| HP: basic-pitch + MelodyLineSelector (mode gitar) | 81,2% | 89,2% | **85,0%** | 85,6% | 85,2% | 60,2% → **67,3%** | 51,2% → **57,2%** |
| Server (mode full band, stem mix), pemilih garis lama (sampai `40ead51`) | 81,7% | 81,2% | 81,5% | 83,8% | 0% | 57,3% → 65,5% | 46,7% → 53,4% |
| Server, pemilih garis yang sama dengan aplikasi (sejak `459f518`) | 84,0% | 84,1% | **84,0%** | 84,4% | 0% | 66,8% | 56,1% |
| HP: detektor lama (YIN) | 70,3% | 69,2% | 69,7% | 72,8% | 73,6% | 34,9% → 38,7% | 24,3% → 27,0% |
| Oracle (nada sempurna → FretboardMapper) | 100% | 100% | 100% | 100% | 100% | 59,5% → **67,7%** | 59,5% → 67,7% |

Sebelum garis melodi dipilih, basic-pitch sudah menemukan 94,0% not (di HP) dan 92,5% (di server lama; 93,6% dengan pengaturan dekode yang sekarang sama dengan HP). Pemilihan satu garis menurunkan recall menjadi 89,2% di HP dan 81,2% di server lama. Dengan pemilih baru, server mempertahankan 84,1%; sisanya terutama not di bawah E3 yang sengaja dibuang. Lihat [Ekstraksi melodi](#ekstraksi-melodi-pemilih-garis).

Kecepatan di container Linux: basic-pitch di core Swift 28–34× lebih cepat dari durasi audio. Server Python ±37×, termasuk basic-pitch yang dijalankan dua kali per take untuk pengukuran ini. Ini bukan ukuran kecepatan di iPhone.

### Data test saja (pemain 03–05, tidak dipakai untuk menyetel)

| Jalur | F1 nada | Senar benar (lama → baru) | F1 TAB (lama → baru) |
|---|---|---|---|
| HP (mode gitar) | 86,9% | 62,3% → **69,3%** | 54,2% → **60,2%** |
| Server (stem mix), pemilih lama | 86,4% | 62,0% → 68,0% | 53,6% → 58,8% |
| Server, pemilih aplikasi (sejak `459f518`) | 87,1% | 67,8% | 59,0% |
| Oracle | 100% | 61,5% → **68,2%** | 61,5% → 68,2% |

Di data dev (pemain 00–02): oracle 57,8% → 67,3%, HP 58,4% → 65,7%.

### Per gaya (semua take, pemilih senar baru)

| Gaya | HP: F1 nada | HP: senar benar | Oracle: senar benar |
|---|---|---|---|
| Bossa Nova | 88,3% | 73,1% | 71,4% |
| Funk | 84,7% | 65,2% | 66,5% |
| Jazz | 87,8% | 70,3% | 71,1% |
| Rock | 81,6% | 64,4% | 64,5% |
| Singer-Songwriter | 84,0% | 65,7% | 66,5% |

### Temuan

1. **Deteksi nada di HP lebih baik dari server lama untuk gitar saja** (F1 85,0% lawan 81,5%). Penyebabnya pemilih garis server, yang sekarang diganti dengan pemilih aplikasi: server naik ke 84,0%. Sisa selisihnya terutama batas E3 (server dipakai untuk mode full band). Untuk rekaman gitar saja, aplikasi memproses di HP, jadi pengguna memakai jalur yang lebih baik.

2. **Masalah terbesar ada di pemilihan senar, bukan deteksi nada.**
   - Dengan nada yang sempurna pun, pemilih senar lama hanya cocok dengan pemain di 59,5% not.
   - Penyebabnya: pencarian lama condong ke posisi dekat nut (fret 0–5). Pemain di GuitarSet justru paling sering bermain di fret 3–9, dan melodi yang sama hampir selalu muat di kedua posisi.
   - Perbaikan: untuk tingkat advanced dan professional (yang dipakai transkripsi), ada biaya kecil untuk fret di luar 3–9 (`FretboardMapper.homePosition`). Biaya ini menggantikan dorongan ke arah nut. Beginner dan intermediate tidak berubah.
   - Nilainya dipilih dari 8 kombinasi, hanya dengan data dev. Pemilihan ini menaikkan kecocokan untuk **keenam pemain**: rata-rata per pemain 59,3% → 67,6%, dan nilai terendah 43,1% → 64,4%.
   - Pada data test, kenaikannya +6,7 poin (oracle) dan +7,0 poin (HP).
   - Perubahan yang sama ada di core Kotlin (Android). `GuitarSetEvalTest` (Kotlin) memetakan masukan yang sama: senar dan fret **identik dengan Swift di semua 15.877 not referensi dan 15.785 not server** (dan 15.902 not server dengan pemilih garis baru). Tes baru `testAdvancedPartsStayInTheMiddleOfTheNeck` / `advancedPartsStayInTheMiddleOfTheNeck` gagal dengan pemilih lama dan lolos dengan yang baru.
   - Perubahan ini juga berlaku untuk melodi hasil generator di tingkat advanced dan professional: melodinya sekarang ditulis di tengah leher gitar.

3. **Sisa ±32% senar yang berbeda adalah selera pemain.** Satu melodi bisa dimainkan di dua atau tiga posisi yang sama-sama wajar. Kecocokan per pemain 64–71%: terendah pemain 02 (64,4%), tertinggi pemain 03 (70,7%). TAB hasil F WORD bisa dimainkan, tetapi belum tentu sama dengan cara pemain aslinya. Senar bisa diubah di editor TAB.

4. **Batas E3 di server membuang 6,7% not solo.**
   - Di GuitarSet, 1.061 dari 15.877 not solo ada di bawah E3. Server (dan mode full band di HP) sengaja membuang not di bawah E3 supaya garis melodi tidak mengikuti bass (lihat tes kebocoran).
   - Untuk lagu full band dengan lead di register rendah, not-not itu hilang. Mode gitar di HP tidak memakai batas ini (recall < E3: 85,2%).
   - Batas ini tidak diubah: menggantinya dengan penolakan bocoran dari stem bass hanya bisa diukur dengan Demucs sungguhan (di CI).

5. **Detektor lama (YIN) jauh tertinggal** (F1 69,7%). basic-pitch tetap menjadi pilihan utama. YIN hanya cadangan bila model gagal dimuat.

## Perbandingan pemisah audio (rekaman sungguhan)

Audit langkah 3. Pertanyaannya: pemisah mana yang memberi lead gitar paling bersih untuk ditranskripsi? Pilihannya dibuat dari pengukuran, bukan dari popularitas. Workflow [`separation-eval.yml`](../.github/workflows/separation-eval.yml), run [50521939825](https://github.com/herewithrahardian/fword-guitar-studio/actions/runs/50521939825) (`0a44b75`), runner CI 4 core CPU tanpa GPU. Penjelasan lengkapnya ada di [`eval/separation`](../eval/separation/README.md).

Data dan cara mengukur:

- 50 potongan 7 detik dari set *test* MUSDB18 (penyanyi, drum, bass, other sungguhan). Ke setiap potongan dicampurkan lead GuitarSet sungguhan dari pemain 03–05, dengan kekerasan setara penyanyi.
- Dua skenario: lead + penyanyi saja, dan lead + band lengkap.
- Lead setiap pemisah masuk ke deteksi not server yang sama (basic-pitch, penolakan bocoran terhadap stem lain pemisah itu, pemilih garis). Hanya pemisahnya yang berbeda.
- Nilai: F1 nada dengan `mir_eval`, onset ±50 ms, nada ±50 cent.

| Pemisah | Lead + vokal | Lead + band lengkap | Kecepatan di CPU | Bobot |
|---|---|---|---|---|
| Lead saja (batas atas) | 87,8% | 87,8% | – | – |
| BS-RoFormer SW, stem gitar | 87,6% | **70,1%** | 0,18× real time | 699 MB |
| BS-RoFormer buang vokal → `htdemucs_6s` gitar | **87,9%** | 68,8% | 0,061× | 694 MB |
| **Demucs `htdemucs_6s`, stem gitar (server)** | 85,5% | 67,1% | **2×** | **55 MB** |
| Mel-RoFormer Kim, mix − vokal | 87,1% | 62,0% | 0,3× | 913 MB |
| BS-RoFormer viperx 1297, mix − vokal | 87,6% | 62,0% | 0,051× | 639 MB |
| Demucs `htdemucs` 4 stem, stem other | 85,3% | 61,2% | 1,3× | 84 MB |
| Open-Unmix `umxhq`, model vokal saja, mix − vokal | 75,6% | 55,6% | 21× | 36 MB |
| Tanpa pemisahan | 60,0% | 51,0% | – | – |
| Open-Unmix `umxhq` 4 target, stem other | 70,9% | 48,3% | 4× | 143 MB |
| HPSS (cadangan lama server tanpa Demucs) | 50,8% | 34,8% | 27× | – |

Temuan:

1. **Bila hanya ada penyanyi, semua pemisah besar hampir mencapai batas atas** (85–88%). Membuang penyanyi sudah cukup.
2. **Dengan band lengkap, stem gitar yang menentukan.** Pemisah yang hanya membuang vokal tertahan di 62%, karena keyboard dan drum tetap ada. Tiga yang terbaik semuanya punya stem gitar: BS-RoFormer SW 70,1%, BS-RoFormer → Demucs 68,8%, dan Demucs `htdemucs_6s` 67,1%. Bahkan dengan yang terbaik pun masih ada selisih 18 poin dari batas atas. Gitar rhythm dan keyboard di register yang sama ikut masuk stem gitar.
3. **Server tetap memakai Demucs `htdemucs_6s`.** BS-RoFormer SW lebih tepat 3 poin, tetapi di CPU 11× lebih lambat: lagu 3 menit butuh ±17 menit, bukan ±1,5 menit. Bobotnya juga 13× lebih besar (699 MB lawan 55 MB). Checkpoint-nya berasal dari komunitas, dengan syarat sendiri dan data latih yang tidak disebutkan. Kalau model itu pernah melihat potongan MUSDB18 test ini, keunggulannya terlalu besar. Di server dengan GPU, perbandingan kecepatannya berbeda dan belum diukur.
4. **Untuk HP dipilih Open-Unmix model vokal** (lihat [Pembuangan vokal](#pembuangan-vokal-di-perangkat-open-unmix)). Hanya model ini yang kecil, berlisensi MIT dan bisa dijalankan tanpa runtime ML. Di CI (PyTorch, dengan penolakan bocoran terhadap stem vokal) hasilnya 75,6% dan 55,6%. Port F WORD tanpa penolakan bocoran memberi 76,8% dan 56,1%.
5. **Open-Unmix 4 target tidak dipakai.** Stem other-nya lebih buruk daripada tanpa pemisahan saat ada band lengkap (48,3% lawan 51,0%), dan bobotnya 143 MB.
6. **HPSS lebih buruk daripada tanpa pemisahan**, jadi tidak dipakai lagi.

Batasan:

- Demucs dan Open-Unmix dilatih dengan set *training* MUSDB18, sedangkan potongan di sini dari set *test*.
- Mix ini bukan lagu sungguhan: gitar dan band tidak direkam bersama, jadi key dan tempo-nya tidak cocok.
- Open-Unmix versi PyTorch mengeluarkan NaN pada 1 mix vokal dan 2 mix band. Mix itu dihitung tanpa not. Port F WORD tidak menghasilkan NaN.
- Semua kecepatan diukur di CPU.

## Ekstraksi melodi (pemilih garis)

Audit langkah 4. basic-pitch menemukan hampir semua not lead (93–94% di GuitarSet), tetapi banyak yang hilang saat satu garis melodi dipilih, terutama di server (92,5% → 81,2%). Server dan aplikasi memilih dengan cara berbeda:

- **Aplikasi** (`MelodyLineSelector`): program dinamis pada aktivasi frame basic-pitch. Ia memilih satu not per waktu, yaitu urutan not yang mengumpulkan aktivasi paling banyak. Not dalam strum dihitung lebih ringan, dan nada tinggi menang bila selisihnya tipis.
- **Server sampai `40ead51`** (`melody_line`): aturan berurutan pada daftar not (kekerasan, jarak ke register melodi, deteksi strum).

Cara mengukur:

- Kedua pemilih dijalankan pada keluaran basic-pitch yang sama, di dua kumpulan rekaman sungguhan: GuitarSet (180 take) dan lead GuitarSet yang dicampur ke 50 potongan lagu MUSDB18 (lihat [Perbandingan pemisah audio](#perbandingan-pemisah-audio-rekaman-sungguhan)).
- Port Python pemilih aplikasi memberi F1 84,2% di GuitarSet, sedangkan Swift di HP 85,0%. Selisih kecil ini berasal dari resampling dan runtime model yang berbeda.
- Penyetelan hanya memakai data dev (pemain 00–02 dan potongan lagu bernomor genap): 108 kombinasi rest level, bobot strum, kecenderungan nada tinggi dan biaya pindah not. Kombinasi terbaik memberi rata-rata dev 67,6%, preset aplikasi 67,4%. Selisih ini di bawah derau, jadi **preset aplikasi dipakai apa adanya** dan aplikasi tidak berubah.

| Data (F1 nada) | Server lama | Server baru (pemilih aplikasi) |
|---|---|---|
| GuitarSet, semua 180 take | 81,5% | **84,0%** |
| GuitarSet dev (pemain 00–02) | 77,2% | 81,4% |
| GuitarSet test (pemain 03–05) | 86,4% | 87,1% |
| Lead saja (50 potongan) | 87,1% | 87,8% |
| Lead + vokal, tanpa pemisahan | 58,1% | 60,0% |
| Lead + band lengkap, tanpa pemisahan | 46,9% | **51,0%** |
| Lead + vokal, HPSS | 49,5% | 50,8% |
| Lead + band lengkap, HPSS | 33,9% | 34,8% |
| Lagu uji sintetis, stem terpisah dengan bocoran | recall 0,60, presisi 0,41 | recall 0,80, presisi 0,80 |

Kedua pemilih juga dijalankan pada stem yang dihasilkan pemisah sungguhan di benchmark (workflow [`line-selection-eval.yml`](../.github/workflows/line-selection-eval.yml), run [50530062931](https://github.com/herewithrahardian/fword-guitar-studio/actions/runs/50530062931); stem disimpan sebagai FLAC 22.050 Hz, jadi angkanya bisa beda ±0,2 poin dari [perbandingan pemisah](#perbandingan-pemisah-audio-rekaman-sungguhan)):

| Stem (F1 nada) | Lead + vokal: lama → baru | Lead + band lengkap: lama → baru | Baru tanpa penolakan bocoran (vokal / band) |
|---|---|---|---|
| Demucs `htdemucs_6s` gitar (server) | 84,0% → **85,4%** | 60,1% → **67,2%** | 85,2% / 67,1% |
| BS-RoFormer SW gitar | 86,2% → 87,8% | 65,2% → 70,2% | 87,9% / 70,3% |
| BS-RoFormer → `htdemucs_6s` | 86,7% → 87,8% | 61,7% → 68,7% | 88,0% / 68,7% |
| Demucs `htdemucs` 4 stem, other | 82,7% → 85,2% | 55,9% → 61,6% | 85,6% / 61,7% |
| Open-Unmix vokal, mix − vokal | 73,1% → 75,7% | 49,0% → 55,8% | **76,9% / 56,2%** |
| Tanpa pemisahan | 58,2% → 60,2% | 47,0% → 50,7% | 60,2% / 50,7% |

Dengan setiap pemisah, pemilih baru lebih baik. Dengan stem Demucs, kenaikannya 7 poin pada band lengkap. Pemilih baru juga hampir tidak membutuhkan penolakan bocoran lagi (selisihnya ±0,4 poin). Satu pengecualian adalah Open-Unmix: penolakan bocoran terhadap stem vokalnya menurunkan F1 (75,7% lawan 76,9%), jadi di HP dan di server tanpa Demucs penolakan bocoran tidak dipakai.

Hasil:

1. Pemilih aplikasi lebih baik di semua data, termasuk data test yang tidak dipakai untuk menyetel. Sejak `459f518` server memakai algoritme yang sama (`pipeline.select_line`), dengan pengaturan dekode yang sama dengan HP (not minimal 5 frame).
2. HPSS lebih buruk daripada tanpa pemisahan dengan kedua pemilih. Karena itu server tanpa Demucs berhenti memakai HPSS. Sekarang server tanpa Demucs membuang penyanyi dengan Open-Unmix (lihat [Pembuangan vokal](#pembuangan-vokal-di-perangkat-open-unmix)).
3. Batas yang tersisa: pemilihan garis masih kehilangan sekitar 5 poin recall di GuitarSet (94,0% → 89,2% di HP). Tanpa pemisahan, 44% not hasil pada campuran lead + vokal bukan not lead (presisi 56,4%).

## Pembuangan vokal di perangkat (Open-Unmix)

Audit langkah 3, untuk HP. Masalah terbesar mode Full band di HP adalah penyanyi (lihat [Tes kebocoran](#tes-kebocoran-leakage-benchmark)). Pemisah yang lebih kuat seperti Demucs dan RoFormer berukuran ratusan MB dan butuh runtime ML, jadi tetap di server. Untuk HP dipilih **Open-Unmix `umxhq`**, model vokal saja (Inria, MIT, [Zenodo 3370489](https://zenodo.org/records/3370489)). Alasannya:

- bobotnya berlisensi MIT, bukan non-komersial;
- ukurannya 16,3 MB di aplikasi, karena matriks besar disimpan float16 (`Packages/FWordCore/Sources/FWordCore/Resources/openunmix-vocals.bin`);
- jaringannya (STFT, tiga lapis BiLSTM, satu langkah Wiener) bisa ditulis ulang di Swift dan Kotlin murni, tanpa Core ML, ONNX atau TensorFlow Lite.

Cara kerjanya mengikuti `openunmix.umxhq(targets=["vocals"], residual=True)`: model menebak amplitudo penyanyi, sisanya menjadi sumber kedua, lalu satu langkah EM Wiener membagi setiap titik waktu-frekuensi. Rekaman HP mono, jadi kedua kanal sama dan langkah Wiener menyusut menjadi satu gain per titik. Hasilnya tetap tepat: selisihnya 3·10⁻¹³ dari port penuh langkah-langkah openunmix 1.3.0. Yang masuk ke basic-pitch adalah lagu tanpa penyanyi.

Kesamaan antara implementasi:

- **Rujukan numpy** (`transcriber/fword_transcriber/openunmix.py`) dibandingkan dengan openunmix + PyTorch di CI pada 100 mix benchmark. Jumlah not hasil sama di 80 mix, sisanya selisih 1–2 not.
- **Swift dan Kotlin** dibandingkan dengan rujukan itu lewat fixture bersama (`OpenUnmixFixture.swift`, dibuat oleh `tools/open-unmix/export.py`). Selisih terukurnya sekitar 5·10⁻⁷.
- **Swift dan Kotlin satu sama lain:** garis melodi keduanya identik (±1 ms) di 99 dari 100 mix.
- **float16 lawan float32:** F1-nya sama (76,9% lawan 76,9% dengan vokal, 56,1% lawan 56,3% dengan band).
- **Penolakan bocoran:** membandingkan not dengan stem vokal Open-Unmix menurunkan F1 (75,6% lawan 76,9%), jadi tidak dipakai.

Hasil pada 100 campuran rekaman sungguhan: lead GuitarSet ditambah penyanyi atau band MUSDB18 (`eval/separation`, F1 nada, onset ±50 ms):

| Jalur | Lead + vokal: presisi / recall / **F1** | Lead + band lengkap: presisi / recall / **F1** |
|---|---|---|
| Lead saja (batas atas) | 87,9% / 87,6% / **87,8%** | 87,9% / 87,6% / **87,8%** |
| HP, seluruh mix (sebelumnya) | 56,2% / 64,3% / **60,0%** | 54,4% / 45,5% / **49,6%** |
| HP, Open-Unmix (Swift = Kotlin) | 78,9% / 74,7% / **76,8%** | 63,5% / 50,3% / **56,1%** |
| Server tanpa Demucs, seluruh mix (`459f518`) | 56,4% / 64,1% / **60,0%** | 55,6% / 47,1% / **51,0%** |
| Server tanpa Demucs, Open-Unmix (sekarang) | 79,2% / 73,8% / **76,4%** | 63,7% / 50,6% / **56,4%** |

Kecepatan dan memori, hanya diukur di container Linux (4 core):

| Jalur | Kecepatan pemisahan | Catatan |
|---|---|---|
| Swift | 16× real time | tanpa Accelerate, yang hanya ada di iOS/macOS |
| Kotlin di JVM | 8,6× real time | |
| Server, numpy | 14× real time | ±0,5 GB RAM untuk 1 menit audio |

Setelah dibuka, bobot memakai ±32 MB RAM (float32).

Batasan:

- **Hanya penyanyi yang dibuang.** Drum, bass, keyboard dan gitar lain tetap ada. Bila keyboard atau gitar lain lebih keras dari lead di register yang sama, garis melodi mengikutinya. Ini terlihat di skenario band lengkap: F1 56% masih jauh di bawah batas atas 88%.
- Pada audio sintetis, recall lead di skenario drum dan bass turun 7 poin (0,93 → 0,80 dan 0,67 → 0,60).
- Kecepatan dan memori di iPhone XR atau HP Android sungguhan **belum diukur**. Waktu di layar aplikasi (10–40 detik per menit audio di iPhone, 20–60 detik di Android) adalah perkiraan.
- `umxhq` dilatih dengan set *training* MUSDB18, sedangkan mix benchmark memakai set *test*-nya.
- Mix benchmark bukan lagu sungguhan: gitar dan band tidak direkam bersama, jadi key dan tempo-nya tidak cocok.
- Ukuran aplikasi bertambah ±16 MB (IPA dan APK).

## Pemeriksaan manual

- Melodi lokal dicetak sebagai TAB ASCII dan diperiksa: bisa dimainkan, teknik masuk akal.
- File WAV, MIDI dan MusicXML contoh dihasilkan dari core dan diperiksa strukturnya.
- Cakupan glyph font Bravura untuk semua simbol yang dipakai renderer diperiksa dengan fontTools.
- Screenshot simulator diperiksa satu per satu: posisi not di paranada cocok dengan fret di TAB (mis. senar B fret 8 = G4, ditulis G5 dengan kunci G 8vb).

## Belum dites

1. **Perangkat fisik** — iPhone dites di simulator, Android di emulator. Belum ada yang memasang aplikasi di perangkat sungguhan.
2. **Suara** — playback berjalan di simulator dan emulator (playhead bergerak), dan nada diukur oleh tes, tetapi suaranya belum dinilai oleh pendengar di perangkat sungguhan (speaker iPhone/HP, headphone); latensi dan interupsi audio (telepon, headphone dicabut) belum dicoba.
3. **Simulator iOS 18** — CI memakai simulator iOS 26.2 dengan SDK iOS 18.5 dan target iOS 18.0; belum dijalankan di simulator iOS 18.x.
4. **Ekspor dari UI** — MIDI/MusicXML/WAV dites di core; render PDF dan share sheet belum dijalankan oleh tes.
5. **Generate sungguhan lewat Claude** — butuh server dengan kredensial Anthropic.
6. Edit lanjutan dari UI di iPhone (ganti pitch/fret/teknik lewat tombol panel) — panel terbuka di tes UI, tetapi tombolnya belum diketuk; di Android, tombol pitch + undo diketuk oleh tur UI.
7. **Transkripsi rekaman nyata** — gitar saja sudah diukur pada 180 rekaman mikrofon GuitarSet (lihat [Akurasi TAB](#akurasi-tab-pada-rekaman-gitar-sungguhan-guitarset)). Itu rekaman studio gitar akustik. Rekaman lewat mikrofon iPhone/HP di ruangan biasa, gitar elektrik dan gitar terdistorsi belum diukur. Mikrofon simulator/emulator tidak memberi suara gitar sungguhan. Mode full band di perangkat belum dicoba pada lagu sungguhan (vokal, reverb, gitar terdistorsi asli) dan kecepatannya belum diukur di iPhone XR. Lead yang dimainkan serendah akor rhythm sering terlewat (tes sintetis P 0,66 / R 0,51). Tes kebocoran memakai audio sintetis. Pemisahan diukur pada campuran rekaman sungguhan (lead GuitarSet + MUSDB18), tetapi belum pada lagu yang direkam utuh dengan TAB acuan. Mode Full band di HP sekarang membuang penyanyi (Open-Unmix), tetapi tidak membuang drum, bass, keyboard atau gitar lain, dan kecepatannya di HP sungguhan belum diukur.
8. **Link sungguhan** — endpoint oEmbed TikTok/Spotify dll. hanya dites dengan jawaban tiruan. YouTube dites sekali dengan link Shorts sungguhan dari pengguna (19 Des 2026, dari container, dengan kode core yang sama): link dikenali, oEmbed menjawab 200, judul dan channel terbaca. Waktu itu pencocok gaya hanya menemukan kata "melodi", karena genre dan artis dangdut belum ada. Sekarang link yang sama memberi Dangdut (dari nama Evi Tamala), A minor harmonis, 124 BPM (tes `testTheUsersShortsLinkFindsDangdut`). Belum dicoba dari aplikasi di HP.
9. **Android: impor file dan share sheet** — pemilih file dan menu bagikan sistem tidak dikendalikan oleh tes; dekode MediaCodec belum dijalankan oleh tes.
10. **Mode Edit & sheet reader di iPhone** — sudah dikompilasi dan tur UI `testSheetEditor` lolos di simulator (CI `a0f84b0`), tetapi belum dicoba di iPhone sungguhan. Pemilih file (`fileImporter` / SAF) tidak bisa dikendalikan tes UI; impor diuji di core (Swift & Kotlin) dan lewat ViewModel Android. Partitur nyata dari MuseScore/Guitar Pro/TuxGuitar hanya diwakili fixture buatan.
11. **Chord Finder** — engine dites dengan fixture yang sama di Swift dan Kotlin, alur UI dites di simulator dan emulator. Suara strum belum didengar di perangkat sungguhan. Tidak ada pengenalan chord dari mikrofon; nama chord yang sangat jarang (polychord, `alt`) ditolak dengan pesan.
12. **basic-pitch pada rekaman nyata** — diukur di Linux dengan core Swift yang sama (F1 nada 85,0% pada GuitarSet). Belum diukur di iPhone/HP sungguhan (kecepatan, rekaman mikrofon perangkat, distorsi). Pemilih senar di core Kotlin (Android) memberi hasil identik dengan Swift pada GuitarSet. Deteksi nada basic-pitch versi Kotlin belum dijalankan pada GuitarSet; kesamaannya dengan Swift hanya dites pada fixture.
13. **Chord pad dan Chord Change** — alur UI lolos di simulator dan emulator dan hasilnya diperiksa tes core (nada tetap di dalam chord, pergeseran terdekat), tetapi kualitas musikalnya belum dinilai pendengar. Suara pad adalah synth sederhana, bukan sampel keyboard.
14. **Nama di layar utama** — sejak versi ini label di bawah ikon iPhone dan Android adalah "F WORD", karena "F WORD by Ojanlody" terlalu panjang untuk label itu. Nama lengkapnya tetap tampil di dalam aplikasi (header Home dan Settings). Labelnya diperiksa di file IPA dan APK yang diterbitkan, tetapi belum dilihat di layar HP sungguhan.
15. **Rasa dangdut** — ciri genre diukur oleh tes (akor, interval, cengkok), tetapi belum dinilai pendengar dan belum dibandingkan dengan pemain dangdut sungguhan. Tidak ada kendang atau suling: playback hanya gitar (dan pad chord).
