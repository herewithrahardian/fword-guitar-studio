# Lisensi & atribusi

## Aplikasi iOS

| Komponen | Sumber | Lisensi | Catatan |
|---|---|---|---|
| Bravura (font simbol musik SMuFL) | Steinberg Media Technologies GmbH, `github.com/steinbergmedia/bravura` | SIL Open Font License 1.1 | Dibundel tanpa modifikasi sebagai `App/Resources/Bravura.otf`; teks lisensi lengkap di `App/Resources/Bravura-OFL.txt` dan ditampilkan di Settings → Licenses. |
| Framework Apple (SwiftUI, SwiftData, AVFoundation, CoreText, Security, UIKit) | Apple | Bagian dari iOS SDK | — |

Tidak ada paket Swift pihak ketiga. Kompatibilitas iOS 18: Bravura adalah file OpenType biasa yang dimuat lewat CoreText, tanpa kode.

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
