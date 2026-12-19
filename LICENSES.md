# Lisensi & atribusi

## Aplikasi iOS

| Komponen | Sumber | Lisensi | Catatan |
|---|---|---|---|
| Bravura (font simbol musik SMuFL) | Steinberg Media Technologies GmbH, `github.com/steinbergmedia/bravura` | SIL Open Font License 1.1 | Dibundel tanpa modifikasi sebagai `App/Resources/Bravura.otf`; teks lisensi lengkap di `App/Resources/Bravura-OFL.txt` dan ditampilkan di Settings → Licenses. |
| Framework Apple (SwiftUI, SwiftData, AVFoundation, CoreText, Security, UIKit) | Apple | Bagian dari iOS SDK | — |
| Bobot model basic-pitch (ICASSP 2022, `nmp`) | Spotify, `github.com/spotify/basic-pitch` (paket PyPI `basic-pitch` 0.4.0) | Apache-2.0 | Bobot jaringan deteksi not, tanpa perubahan, dalam format sendiri: `Packages/FWordCore/Sources/FWordCore/Resources/basic-pitch-nmp.bin` (diekspor oleh `tools/basic-pitch/export.py`). Kode inferensinya ditulis ulang di Swift dan Kotlin (bukan salinan kode basic-pitch); cara membaca not adalah port dari `note_creation.py` basic-pitch (Apache-2.0). NOTICE dan teks lengkap Apache-2.0 dari repositori basic-pitch disertakan di kedua aplikasi (`App/Resources/basic-pitch-LICENSE.txt`, `android/app/src/main/assets/basic-pitch-LICENSE.txt`) dan tampil di **Settings → Licenses**. |
| Bobot model Open-Unmix `umxhq` (vokal) | Inria / Fabian-Robert Stöter, Antoine Liutkus, `github.com/sigsep/open-unmix-pytorch`; bobot dari Zenodo [3370489](https://zenodo.org/records/3370489) (`vocals-b62c91ce.pth`) | MIT | Bobot jaringan pemisah vokal, dikonversi ke format sendiri (batch norm dilipat ke lapisan sebelumnya, matriks besar float16): `Packages/FWordCore/Sources/FWordCore/Resources/openunmix-vocals.bin` (diekspor oleh `tools/open-unmix/export.py`, 16,3 MB). Kode inferensinya ditulis ulang di Swift, Kotlin dan numpy (bukan salinan kode openunmix). Teks lengkap lisensi MIT tampil di **Settings → Licenses** di kedua aplikasi. |

Tidak ada paket Swift pihak ketiga. Kompatibilitas iOS 18: Bravura adalah file OpenType biasa yang dimuat lewat CoreText, tanpa kode; bobot basic-pitch dan Open-Unmix adalah file data biasa yang dihitung dengan Swift murni (memakai Accelerate bawaan iOS untuk perkalian matriks dan Dispatch untuk paralelisme), tanpa Core ML atau runtime ML lain.

### Suara gitar

Aplikasi **tidak** berisi sampel rekaman maupun SoundFont. Semua suara gitar (Clean, Acoustic, Nylon, Overdrive, Distortion) dan klik metronom dibuat secara real-time oleh synthesizer physical-model (Karplus–Strong yang diperluas) yang ditulis khusus untuk proyek ini (`Packages/FWordCore/Sources/FWordCore/Audio/GuitarSynth.swift`). Karena itu tidak ada lisensi aset audio yang perlu dipenuhi.

### Yang sengaja tidak dipakai

- **AudioKit Tablature** — hanya menggambar TAB, sedangkan spesifikasi meminta notasi balok dan TAB yang tersinkron dan bisa diedit dari satu sumber data.
- **alphaTab di WKWebView** — menambah runtime JavaScript, web view dan synthesizer SoundFont terpisah; sinkronisasi highlight/edit dengan pemutaran native dan model data Swift menjadi rumit dan tidak bisa diuji di lingkungan pengembangan ini.

Sebagai gantinya, F WORD memakai renderer notasi Canvas sendiri (`App/Notation/`) di atas layout yang diuji (`NotationLayout`).

### Logo & desain

Ikon aplikasi dan antarmuka dibuat untuk proyek ini. Tidak ada desain, logo, aset atau kode Songsterr yang digunakan.

## Backend (`backend/`)

| Paket | Versi | Lisensi | Jenis |
|---|---|---|---|
| @anthropic-ai/sdk | 1.21.0 | Apache-2.0 | runtime |
| zod | 4.6.7 | MIT | runtime |
| @opentelemetry/api | 1.10.0 | Apache-2.0 | runtime (dependensi SDK) |
| json-schema-to-ts | 3.1.1 | MIT | runtime (dependensi SDK) |
| ts-algebra | 2.0.0 | MIT | runtime (dependensi SDK) |
| @babel/runtime | 7.29.20 | MIT | runtime (dependensi SDK) |
| standardwebhooks | 1.3.0 | MIT | runtime (dependensi SDK) |
| @stablelib/base64 | 1.0.1 | MIT | runtime (dependensi SDK) |
| fast-sha256 | 1.3.0 | Unlicense | runtime (dependensi SDK) |
| typescript | 7.0.2 | Apache-2.0 | build |
| @types/node | 22.x | MIT | build |

Lisensi diambil dari `package.json` masing-masing paket di `node_modules`.

## Alat pengembangan (tidak dibundel)

- XcodeGen 2.42.0 (MIT) — membuat `FWord.xcodeproj` dari `project.yml`.

## Transcriber lagu penuh (`transcriber/`, opsional, berjalan di server)

| Paket | Lisensi | Catatan |
|---|---|---|
| basic-pitch (Spotify) | Apache-2.0 | Model deteksi nada; dipasang tanpa TensorFlow, model ONNX bawaannya dijalankan dengan onnxruntime. |
| onnxruntime | MIT | |
| Demucs 4.0.1 (Meta) | MIT | Pemisahan stem. Bobot model `htdemucs_6s` diunduh dari server Meta saat pertama dipakai. |
| Bobot Open-Unmix `umxhq` vokal | MIT | File yang sama dengan aplikasi, dijalankan dengan numpy bila Demucs tidak terpasang. |
| PyTorch, torchaudio | BSD-style / Apache-2.0 | Hanya bila Demucs dipasang. |
| librosa, resampy | ISC | |
| pretty-midi, mir-eval | MIT | |
| scikit-learn, scipy, numpy | BSD-3-Clause | |
| soundfile | BSD-3-Clause | Wheel-nya membawa libsndfile (LGPL-2.1, dynamic library). |

Lisensi diperiksa dari metadata PyPI. Paket ini berjalan di server Anda, tidak dibundel di aplikasi.

## Aplikasi Android (`android/`)

| Komponen | Lisensi | Catatan |
|---|---|---|
| Kotlin stdlib, kotlinx.coroutines, kotlinx.serialization | Apache-2.0 | |
| AndroidX (Core, Activity, Lifecycle), Jetpack Compose (UI, Material 3, Material Icons) | Apache-2.0 | Lewat Compose BOM 2024.12.01. |
| Bravura | SIL OFL 1.1 | File yang sama dengan versi iOS (`res/font/bravura.otf`); teks lisensi dibundel di `assets/Bravura-OFL.txt` dan bisa dibuka di Settings. |
| Bobot model basic-pitch (Spotify) | Apache-2.0 | File yang sama dengan versi iOS (dibaca dari folder Resources paket Swift saat build), dijalankan dengan Kotlin murni. |
| Bobot model Open-Unmix `umxhq` vokal (Inria) | MIT | File yang sama dengan versi iOS, dijalankan dengan Kotlin murni. Teks lisensi di Settings. |
| Alat tes: JUnit 4, AndroidX Test, Compose UI Test | EPL-1.0 / Apache-2.0 | Hanya untuk tes, tidak masuk APK release. |

Suara gitar di Android juga dibuat oleh synthesizer F WORD sendiri (port Kotlin), tanpa sampel.
