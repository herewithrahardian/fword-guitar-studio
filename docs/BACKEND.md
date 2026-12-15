# Server AI F WORD (backend/)

Server kecil Node.js + TypeScript yang menerima permintaan dari aplikasi, meminta **Claude** (model default `claude-opus-5-5`) menulis melodi baru, memvalidasinya, dan mengembalikan data not sesuai [kontrak AI](AI_CONTRACT.md).

**Kunci API Anthropic hanya ada di server ini, tidak pernah di aplikasi iOS.** Aplikasi hanya menyimpan alamat server dan (opsional) access token server Anda sendiri di Keychain.

## Kebutuhan

- Node.js 20 atau lebih baru.
- Akun Anthropic (Claude Console).

Dependensi (versi dikunci): `@anthropic-ai/sdk` 1.21.0, `zod` 4.6.7; untuk build: `typescript` 7.0.2, `@types/node`. Lisensi: lihat [LICENSES.md](../LICENSES.md).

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
| `PORT` / `HOST` | `8787` / `127.0.0.1` | Alamat server. |

## Cara kerja

1. `POST /v1/generate` — body divalidasi ketat (zod) sebelum menyentuh Claude: enum, rentang tempo 40–220, bar 1–64, birama, tuning 6 senar, capo 0–12, rentang nada. Body maksimal 16 KB.
2. Claude dipanggil dengan *structured outputs* (skema JSON lagu), *adaptive thinking*, effort yang dikonfigurasi, dan streaming. System prompt menuntut komposisi **orisinal** (tidak mengutip/meniru lagu, riff atau solo yang ada, tidak menyebut lagu/artis nyata) dan hanya satu garis gitar.
3. Hasil diperiksa: bar/tempo/birama/key sesuai permintaan, nada dalam rentang yang bisa dimainkan, grid 1/24 ketukan, monofonik (tanpa tumpang tindih), tidak melewati akhir lagu, aturan teknik (hammer-on naik, pull-off turun, maks. 5 semitone; bend sesuai jenis gitar; not pertama bukan legato), section berurutan.
4. Jika ada pelanggaran, server mengirim daftar masalah kembali ke Claude **sekali** untuk diperbaiki. Jika masih gagal → error `invalid_output`.
5. Penolakan model (`stop_reason: "refusal"`) → error `refused`; jawaban terpotong → `invalid_output`. Error SDK dipetakan ke kode yang aman (tidak membocorkan kredensial).
6. Aplikasi memvalidasi sekali lagi di perangkat (validator + fretboard mapping). Jika server tidak bisa dihubungi atau gagal, aplikasi memakai Local Generator dan menampilkan alasannya.

Respons memuat `model` yang benar-benar menjawab (bisa model fallback), dan aplikasi menampilkannya sebagai "Cloud AI · <model>".

## Tes

```bash
npm test
```

28 tes: validator (termasuk fixture yang dibuat oleh core Swift aplikasi), alur komposisi dengan klien Claude palsu (perbaikan, penolakan, jawaban terpotong, pemetaan error), dan server HTTP (auth, validasi, batas ukuran, rate limit, routing). Tes tidak memanggil API Anthropic sungguhan.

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
