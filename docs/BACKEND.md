# Server AI F WORD (backend/)

Server kecil Node.js + TypeScript yang menerima permintaan dari aplikasi, meminta **Claude** (model default `claude-opus-5-5`) menulis melodi baru, memvalidasinya, dan mengembalikan data not sesuai [kontrak AI](AI_CONTRACT.md).

**Kunci API Anthropic hanya ada di server ini, tidak pernah di aplikasi iOS.** Aplikasi hanya menyimpan alamat server dan (opsional) access token server Anda sendiri di Keychain.

## Kebutuhan

- Node.js 20 atau lebih baru.
- Akun Anthropic (Claude Console).

Dependensi (versi dikunci): `@anthropic-ai/sdk` 1.21.0, `zod` 4.6.7; untuk build: `typescript` 7.0.2, `@types/node`. Lisensi: lihat [LICENSES.md](../LICENSES.md).

## Paling mudah: di PC Windows

1. Pasang **Node.js LTS** dari nodejs.org.
2. Unduh repo ini (GitHub → **Code → Download ZIP**, lalu ekstrak), atau `git clone`.
3. Buat API key di **console.anthropic.com → API keys** (akun Anthropic dengan kredit).
4. Klik dua kali **`backend\start-server.cmd`**. Pertama kali, skrip memasang paket, membangun server dan meminta API key. Key disimpan terenkripsi untuk user Windows Anda (DPAPI) di `%APPDATA%\FWord`, tidak pernah di repo atau aplikasi.
5. Jendela menampilkan **Server address** (mis. `http://192.168.1.20:8787`) dan **Access token**. Isi keduanya di aplikasi → **Settings**, lalu ketuk **Test connection**. HP harus di Wi-Fi yang sama.
6. Jika Windows Firewall bertanya tentang Node.js, centang **Private networks** → **Allow**.

Biarkan jendela terbuka selama memakai Cloud AI dan Link. Ini menyalakan generate (Claude) dan link-info; transkripsi lagu penuh juga butuh layanan `transcriber/` (lihat di bawah).

## Menjalankan

```bash
cd backend
```

```bash
npm install
```

```bash
npm run build
```

Kredensial Anthropic, pilih salah satu:

- Di Mac Anda sendiri (pengembangan): login lewat browser dengan CLI `ant`, tanpa membuat API key — SDK otomatis memakainya.

  ```bash
  ant auth login
  ```

- Di server/hosting: buat API key di Claude Console dan set sebagai variabel lingkungan (`ANTHROPIC_API_KEY`) di pengaturan hosting Anda. Jangan commit key ke git.

Lalu jalankan:

```bash
FWORD_ACCESS_TOKEN="ganti-dengan-rahasia-panjang" npm start
```

Server mendengarkan di `http://127.0.0.1:8787`. Untuk diakses iPhone di jaringan lokal, tambahkan `HOST=0.0.0.0`.

> Jika Anda memakai Claude Code dan muncul peringatan bahwa `/login` Claude Code akan/sudah kedaluwarsa, jalankan `/login` dulu sebelum `ant auth login`; jika tidak, Claude Code bisa beralih ke login Console ini tanpa bertanya, sehingga percakapannya ditagihkan ke organisasi Console tersebut.

## Variabel lingkungan

| Variabel | Default | Arti |
|---|---|---|
| `ANTHROPIC_API_KEY` | – | Kunci API (di server). Tidak perlu jika memakai `ant auth login` di mesin sendiri. |
| `FWORD_ACCESS_TOKEN` | kosong | Rahasia bersama; aplikasi mengirimnya sebagai `Authorization: Bearer …`. **Wajib** untuk server yang bisa diakses orang lain. Kosong = tanpa autentikasi (server memberi peringatan). |
| `FWORD_MODEL` | `claude-opus-5-5` | Model Claude. |
| `FWORD_EFFORT` | `high` | Effort: `low`, `medium`, `high`, `xhigh`, `max`. Lebih tinggi = lebih lama & mahal. |
| `FWORD_FALLBACKS` | aktif | Fallback server-side saat model menolak permintaan (beta `server-side-fallback-2026-07-01`, `fallbacks: "default"`). Set `off` untuk mematikan. |
| `FWORD_RATE_LIMIT` | `20` | Maksimum generate per IP per jam. |
| `FWORD_CLAUDE_TIMEOUT_MS` | `240000` | Batas waktu satu panggilan Claude. |
| `FWORD_LINK_RATE_LIMIT` | `60` | Maksimum `link-info` per IP per jam. |
| `FWORD_META_OEMBED_TOKEN` | kosong | Opsional: token aplikasi Meta (`app-id\|client-token`) untuk metadata Instagram. Tanpa ini, link Instagram hanya bisa dipakai bersama deskripsi dari pengguna. |
| `FWORD_TRANSCRIBER_URL` | kosong | Alamat layanan transkripsi Python, mis. `http://127.0.0.1:8790`. Kosong = transkripsi lagu penuh dimatikan (aplikasi tetap bisa transkripsi di perangkat). |
| `FWORD_TRANSCRIBER_TOKEN` | kosong | Rahasia bersama Node ↔ transcriber (header `X-Transcriber-Token`). Isi nilai yang sama di kedua proses. |
| `FWORD_TRANSCRIBE_MAX_MB` | `25` | Ukuran file audio maksimum. |
| `FWORD_TRANSCRIBE_RATE_LIMIT` | `10` | Maksimum transkripsi per IP per jam. |
| `FWORD_TRANSCRIBE_TIMEOUT_MS` | `600000` | Batas waktu satu transkripsi. |
| `PORT` / `HOST` | `8787` / `127.0.0.1` | Alamat server. |

## Cara kerja

1. `POST /v1/generate` — body divalidasi ketat (zod) sebelum menyentuh Claude: enum, rentang tempo 40–220, bar 1–64, birama, tuning 6 senar, capo 0–12, rentang nada. Body maksimal 16 KB.
2. Claude dipanggil dengan *structured outputs* (skema JSON lagu), *adaptive thinking*, effort yang dikonfigurasi, dan streaming. System prompt menuntut komposisi **orisinal** (tidak mengutip/meniru lagu, riff atau solo yang ada, tidak menyebut lagu/artis nyata) dan hanya satu garis gitar.
3. Hasil diperiksa: bar/tempo/birama/key sesuai permintaan, nada dalam rentang yang bisa dimainkan, grid 1/24 ketukan, monofonik (tanpa tumpang tindih), tidak melewati akhir lagu, aturan teknik (hammer-on naik, pull-off turun, maks. 5 semitone; bend sesuai jenis gitar; not pertama bukan legato), section berurutan.
4. Jika ada pelanggaran, server mengirim daftar masalah kembali ke Claude **sekali** untuk diperbaiki. Jika masih gagal → error `invalid_output`.
5. Penolakan model (`stop_reason: "refusal"`) → error `refused`; jawaban terpotong → `invalid_output`. Error SDK dipetakan ke kode yang aman (tidak membocorkan kredensial).
6. Aplikasi memvalidasi sekali lagi di perangkat (validator + fretboard mapping). Jika server tidak bisa dihubungi atau gagal, aplikasi memakai Local Generator dan menampilkan alasannya.

Respons memuat `model` yang benar-benar menjawab (bisa model fallback), dan aplikasi menampilkannya sebagai "Cloud AI · <model>".

## Link → inspirasi gaya (`POST /v1/link-info`)

Body: `{ "url": "https://…", "description": "opsional, maks. 300 karakter" }`.

- Yang didukung: YouTube (termasuk youtu.be dan YouTube Music), TikTok, Spotify, SoundCloud, Vimeo, Instagram. Host lain ditolak (`unsupported_link`), begitu juga skema selain http/https, port, atau user:password di URL — server **tidak pernah** mengambil URL sembarang.
- Server hanya membaca **metadata publik oEmbed** (judul, nama pengunggah/artis) dari endpoint resmi tiap platform. Audio/video **tidak diunduh**: syarat layanan platform-platform itu melarangnya, dan untuk lagu milik orang lain itu juga persoalan hak cipta.
- Claude (effort `low`, structured output) lalu menyarankan genre, mood, gaya melodi, key, skala, tempo dan birama untuk melodi **baru** dengan nuansa serupa. Model tidak mendengar lagunya; sarannya tebakan dari metadata, dan respons menyertakan `confidence`, `reasoning`, serta catatan bahwa audio tidak dianalisis. Prompt melarang mengingat atau meniru melodi aslinya.
- Instagram: oEmbed Instagram butuh token aplikasi Meta (`FWORD_META_OEMBED_TOKEN`). Tanpa token, tidak ada permintaan ke Meta; pengguna perlu menulis deskripsi singkat.
- Video privat/terhapus tanpa deskripsi → `422 no_metadata` dengan pesan yang jelas.

Respons: `{ metadata: {platform, title, author, url}, metadataFound, suggestion: {genre, mood, style, key, scale, bpm, timeSignature, confidence, reasoning}, model, note }`. Aplikasi mengisi parameter Generate dengan saran itu; pengguna bisa mengubahnya sebelum generate.

## Transkripsi lagu penuh (`POST /v1/transcribe`)

Body: file audio itu sendiri (MP3, M4A, WAV, FLAC, OGG; `Content-Type: audio/…` atau `application/octet-stream`), maksimal `FWORD_TRANSCRIBE_MAX_MB`. Query `stem`: `guitar` (default; stem gitar: rhythm + lead), `vocals` (melodi yang dinyanyikan), `other` (instrumen lain selain gitar, piano, bass, drum), atau `mix` (tanpa pemisahan, untuk rekaman solo). `auto` dari aplikasi versi lama sama dengan `guitar`.

Server Node memeriksa token aplikasi, rate limit, tipe dan ukuran file, lalu meneruskan audio ke layanan Python di `transcriber/`:

1. **Pemisahan stem** dengan [Demucs](https://github.com/facebookresearch/demucs) (MIT, model enam sumber `htdemucs_6s`: gitar, vokal, piano, bass, drum, other; bisa diganti dengan `FWORD_DEMUCS_MODEL`) jika terpasang. Mode gitar **tidak pernah pindah ke stem vokal atau piano**: kalau stem gitar hampir senyap (lebih dari 30 dB di bawah lagu), jawabannya error `no_guitar` dengan saran memilih Vocals. Vokal hanya ditranskripsi bila diminta. Dengan model empat sumber (tanpa stem gitar), `guitar` memakai `other` dan jawabannya memberi peringatan bahwa keyboard/synth ikut di sana. Tanpa Demucs: penyanyi dibuang dengan Open-Unmix (`umxhq` vokal, MIT, bobot yang sama dengan aplikasi; `separation: "openunmix"`, `stem: "instrumental"`), lalu garis melodi dicari di sisa lagu. Drum, bass, keyboard dan gitar lain tetap ada, dan jawabannya memberi peringatan tentang itu. Pada benchmark rekaman sungguhan ini menaikkan F1 lead + vokal dari 60 % (tanpa pemisahan) ke ±77 % (lihat [TEST_REPORT](TEST_REPORT.md#pembuangan-vokal-di-perangkat-open-unmix)). Mode Vocals tanpa Demucs memakai seluruh mix. Bila bobot Open-Unmix juga tidak ada, seluruh mix ditranskripsi dengan peringatan bahwa vokal tidak dibuang. (HPSS, yang dulu dipakai di sini, terukur lebih buruk daripada tanpa pemisahan.)
2. **Deteksi nada polifonik** dengan [basic-pitch](https://github.com/spotify/basic-pitch) (Apache-2.0, model ONNX bawaan via onnxruntime; tanpa TensorFlow).
3. **Buang not bocoran** (hanya dengan Demucs): not di stem gitar yang energinya (nada dasar + 3 harmonik pertama selama not itu) **10 dB lebih kuat** di stem lain (vokal, piano, other, bass) adalah suara instrumen lain yang bocor lewat pemisahan, jadi dibuang. Not gitar sungguhan, bahkan yang unisono dengan penyanyi, tidak selemah itu di stemnya sendiri. Jumlah not yang dibuang dikirim sebagai `bleedNotesRemoved`.
4. **Register bass dibuang** untuk garis gitar: nada di bawah E3, sama seperti di HP. Tanpa ini garis mengikuti bass yang keras setiap kali lead diam (terukur di tes kebocoran).
5. **Pemilihan garis melodi**: satu nada pada satu waktu, ditimbang menurut kekerasan dan kedekatan ke register melodi; harmonik oktaf/12th dibuang; nada bass dan iringan yang jauh dari register melodi diabaikan. Strum akor (≥ 3 nada berbeda yang mulai dalam 60 ms) tidak boleh memotong nada lead yang sedang berbunyi; ini yang memisahkan lead dari rhythm di stem gitar yang sama.

Hasilnya nada mentah (detik, MIDI, confidence) plus `warnings` (ditampilkan aplikasi bersama hasil). Aplikasi mengubahnya menjadi komposisi (tempo, kuantisasi 1/16, key, oktaf, TAB) dengan kode yang sama seperti transkripsi di perangkat.

Kode error: `transcriber_not_configured` (503), `transcriber_unavailable` (503), `transcriber_busy` (503), `no_melody`/`silent_audio`/`no_guitar` (422), `unsupported_format` (415), `too_large` (413), `timeout` (504), `server_misconfigured` (502, token Node ↔ transcriber tidak cocok), `transcriber_error` (502). Detail error internal tidak diteruskan ke aplikasi.

**Batasan jujur:** ini perkiraan otomatis, bukan transkripsi sempurna. Gitar rhythm dan lead ada di satu stem gitar, jadi lead dipilih secara heuristik (register, kekerasan, strum); tes kebocoran mengukur bahwa sekitar 40 % not hasil pada lagu uji dengan rhythm gitar masih berasal dari rhythm (lihat [TEST_REPORT](TEST_REPORT.md#tes-kebocoran-leakage-benchmark)). Not lead di bawah E3 ikut terbuang. Pada mix yang padat, nada iringan bisa masuk dan nada melodi bisa terlewat; vokal dengan banyak vibrato/glissando terkuantisasi kasar. Hasilnya selalu bisa diedit di Studio. Gunakan untuk latihan pribadi atas lagu yang Anda berhak gunakan; generator AI tetap hanya membuat melodi orisinal.

### Menjalankan transcriber

```bash
cd transcriber
./install.sh --with-demucs
```

```bash
FWORD_TRANSCRIBER_TOKEN="rahasia-lain" .venv/bin/python -m fword_transcriber.server
```

Lalu jalankan server Node dengan `FWORD_TRANSCRIBER_URL=http://127.0.0.1:8790` dan `FWORD_TRANSCRIBER_TOKEN` yang sama. Tanpa `--with-demucs` instalasinya jauh lebih kecil (tanpa PyTorch): penyanyi tetap dibuang dengan Open-Unmix (model dan bobot yang sama dengan aplikasi, `Packages/FWordCore/Sources/FWordCore/Resources/openunmix-vocals.bin`, dijalankan dengan numpy, ±14× real time di 4 core CPU, ±0,5 GB RAM untuk 1 menit audio), tetapi drum, bass, keyboard dan gitar lain tetap ada; jawabannya memberi peringatan, dan `GET /health` melaporkan `"openunmix": true`. Lokasi bobot bisa diubah dengan `FWORD_OPENUNMIX_WEIGHTS`; bila file itu tidak ada, seluruh mix ditranskripsi apa adanya. Butuh Python 3.11/3.12; `ffmpeg` disarankan untuk M4A/AAC. Bobot Demucs (±80 MB) diunduh otomatis saat pertama dipakai. Di CPU biasa, satu lagu 3–4 menit butuh kira-kira 1–3 menit. Transcriber hanya mendengarkan 127.0.0.1 secara default — jangan buka langsung ke internet; biarkan server Node yang menangani autentikasi.

## Tes

```bash
npm test
```

51 tes: validator (termasuk fixture yang dibuat oleh core Swift aplikasi), alur komposisi dengan klien Claude palsu (perbaikan, penolakan, jawaban terpotong, pemetaan error), server HTTP (auth, validasi, batas ukuran, rate limit, routing), link-info (pengenalan platform, penolakan host lain/SSRF, oEmbed palsu, Instagram tanpa token, video privat, pembatasan saran) dan transcribe (dengan layanan transcriber palsu: token bersama, batas ukuran/tipe, pemetaan error, `no_guitar`, peringatan diteruskan, rate limit). Tes tidak memanggil API Anthropic atau platform sungguhan.

Transcriber Python:

```bash
cd transcriber && .venv/bin/pip install pytest && FWORD_DISABLE_DEMUCS=1 .venv/bin/python -m pytest -q
```

22 tes (+ 2 yang butuh Demucs, berjalan di CI) dengan lagu sintetis, dikodekan sebagai WAV/FLAC/MP3: dekode, penolakan file kosong/senyap/rusak, pemilihan stem (gitar tidak pernah jadi vokal; `no_guitar`; peringatan tanpa Demucs), tanpa Demucs: Open-Unmix membuang penyanyi, tanpa bobotnya atau bila gagal seluruh mix dipakai, melodi solo dari MP3 (recall ≥ 0,9), melodi di dalam mix band tanpa Demucs (recall ≥ 0,7, monofonik), dengan Demucs (recall ≥ 0,6), server HTTP, dan **tes kebocoran** (`tests/test_leakage.py`): lagu uji yang sama dengan aplikasi, lead gitar dicampur satu per satu dengan vokal, drum, bass dan rhythm gitar, plus stem terpisah dengan bocoran yang diketahui untuk menguji pembuangan not bocoran. Workflow `.github/workflows/transcriber.yml` menjalankan semuanya di Ubuntu plus tes end-to-end: MP3 → server Node → transcriber (Demucs) → nada.

Membuat ulang fixture dari core Swift:

```bash
cd tools/contract-fixtures && swift run contract-fixtures ../../backend/test/fixtures
```

## Deploy

Server ini proses Node biasa tanpa database. Bisa dijalankan di VPS, Fly.io, Render, Railway, Cloud Run, dll. Wajib:

- HTTPS di depan server (reverse proxy atau platform hosting).
- `FWORD_ACCESS_TOKEN` diisi rahasia panjang; masukkan token yang sama di Settings aplikasi.
- `ANTHROPIC_API_KEY` disimpan sebagai *secret* platform, bukan di repo.
- Pertimbangkan batas pengeluaran di Claude Console.

Satu generate memakai satu (kadang dua) permintaan Claude dengan output hingga ±32 ribu token termasuk thinking; biayanya bergantung pada panjang lagu dan effort.
