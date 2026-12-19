# Kontrak JSON AI (versi 1)

Sumber kebenaran: `Packages/FWordCore/Sources/FWordCore/AI/AIContract.swift` (aplikasi) dan `backend/src/contract.ts` (server). Kecocokan keduanya diuji dengan fixture yang dibuat oleh core Swift (`backend/test/fixtures`).

## Satuan

- **Waktu** dalam ketukan not seperempat (quarter-note beat) dari awal lagu (beat 0). Satu bar = `beats × 4 / beatUnit` ketukan (4/4 → 4, 3/4 → 3, 6/8 → 3, 2/4 → 2).
- Semua `startBeat` dan `durationBeats` harus kelipatan **1/24 ketukan** (32nd, 16th, triplet 8th dan 16th tepat). Di aplikasi: 48 tick per ketukan, grid 2 tick.
- **Nada** = MIDI *sounding pitch* (C tengah = 60). Notasi gitar ditulis satu oktaf lebih tinggi; aplikasi yang mengurusnya.
- **Bend**: `pitchMidi` = nada yang ditekan sebelum di-bend; `bendSemitones` = besar bend (1 = setengah langkah, 2 = satu langkah). Nada akhir = `pitchMidi + bendSemitones`.
- Senar/fret **tidak** dikirim: aplikasi memilih posisi yang realistis sendiri (FretboardMapper).

## Request — `POST /v1/generate`

Header: `Content-Type: application/json`, opsional `Authorization: Bearer <access token server>`.

```json
{
  "contractVersion": 1,
  "genre": "rock",
  "mood": "emotional",
  "style": "emotionalLead",
  "key": { "root": "E", "mode": "minor" },
  "scale": "minorPentatonic",
  "bpm": 96,
  "timeSignature": { "beats": 4, "beatUnit": 4 },
  "bars": 8,
  "difficulty": "intermediate",
  "guitarType": "overdriveElectric",
  "tuning": { "name": "Standard EADGBE", "openStringsMidi": [40, 45, 50, 55, 59, 64] },
  "capo": 0,
  "playableRange": { "lowestMidi": 40, "highestMidi": 79 },
  "influence": "classicBluesRock",
  "chords": [
    { "symbol": "Em", "startBeat": 0, "durationBeats": 4 },
    { "symbol": "Cmaj7", "startBeat": 4, "durationBeats": 4 }
  ]
}
```

| Field | Nilai |
|---|---|
| `genre` | pop, rock, alternativeRock, indie, blues, jazz, metal, acoustic, ambient, folk, cinematic, dangdut |
| `mood` | sad, dark, romantic, happy, melancholic, emotional, mysterious, energetic, peaceful |
| `style` | emotionalLead, guitarHook, mainMelody, guitarSolo, bluesLicks, melodicRiff, ambientLead |
| `key.root` | C, C#, Db, D, D#, Eb, E, F, F#, Gb, G, G#, Ab, A, A#, Bb, B |
| `key.mode` | major, minor |
| `scale` | major, minor, majorPentatonic, minorPentatonic, blues, dorian, mixolydian, harmonicMinor |
| `bpm` | 40–220 |
| `timeSignature` | beats 1–16, beatUnit 2/4/8/16 (aplikasi menawarkan 4/4, 3/4, 6/8, 2/4) |
| `bars` | 1–64 |
| `difficulty` | beginner, intermediate, advanced, professional |
| `guitarType` | cleanElectric, overdriveElectric, distortionElectric, acousticSteel, classicalNylon |
| `tuning.openStringsMidi` | 6 nada senar lepas, rendah → tinggi |
| `capo` | 0–12 |
| `playableRange` | Rentang nada yang bisa dimainkan dengan tuning, capo dan tingkat kesulitan ini (dihitung aplikasi). |
| `influence` | Opsional: bluesPopSoul, neoSoulLegato, cascadingPentatonic, progShred, jazzGospel, psychedelicBlues, modernBluesRock, classicBluesRock. Server menambahkan deskripsi ciri frasa umum ke prompt (`INFLUENCE_TRAITS`, sama dengan teks di aplikasi); nama pemain tidak pernah dikirim ke model. Nilai lain ditolak; server lama yang belum mengenal field ini mengabaikannya. |
| `chords` | Opsional: progresi chord yang dipilih di chord pad, sudah disusun per bar (`symbol`, `startBeat`, `durationBeats`; maks. 256). Simbol harus bisa dibaca (huruf A–G, lalu sufiks seperti m7, maj7, sus4, 7b9, /B). Bila ada, model menulis melodi di atas chord ini dan server menyalinnya apa adanya ke `song.chords`. Bila tidak ada, model memilih progresi sendiri. |

`dangdut` ditambahkan pada 19 Des 2026 tanpa menaikkan `contractVersion`: server lama menolak genre ini dengan 400, dan aplikasi lalu memakai Local Generator dengan alasannya. Untuk genre dangdut server menambahkan ciri umum genre ke prompt (minor harmonis, i–iv–V7–i, cengkok, slide, bend setengah nada), bukan lagu tertentu.

## Response 200

```json
{
  "contractVersion": 1,
  "model": "claude-opus-5-5",
  "song": {
    "title": "Burning Bloom",
    "genre": "rock",
    "key": { "root": "E", "mode": "minor" },
    "scale": "minorPentatonic",
    "bpm": 96,
    "timeSignature": { "beats": 4, "beatUnit": 4 },
    "bars": 8,
    "sections": [
      { "name": "verse", "startBar": 0, "bars": 4 },
      { "name": "chorus", "startBar": 4, "bars": 4 }
    ],
    "notes": [
      { "pitchMidi": 69, "startBeat": 0, "durationBeats": 0.5, "velocity": 91, "technique": "normal" },
      { "pitchMidi": 76, "startBeat": 0.5, "durationBeats": 0.5, "velocity": 71, "technique": "normal" },
      { "pitchMidi": 79, "startBeat": 1, "durationBeats": 1, "velocity": 80, "technique": "normal" }
    ],
    "chords": [
      { "symbol": "Em", "startBeat": 0, "durationBeats": 4 },
      { "symbol": "Cmaj7", "startBeat": 4, "durationBeats": 4 }
    ]
  }
}
```

- `sections[].name`: intro, verse, preChorus, chorus, bridge, guitarSolo, outro. `startBar` mulai dari 0.
- `notes[].technique`: normal, hammerOn, pullOff, slide, bend, vibrato, palmMute. `bendSemitones` hanya untuk bend (opsional, default 2).
- `chords`: wajib (boleh kosong). Server membuang simbol yang tidak terbaca, menempelkan waktu ke grid 1/24 ketuk dan memotong chord di akhir lagu; bila request membawa `chords`, isinya diganti dengan chord dari request. Aplikasi membaca simbol dengan parser chord yang sama dengan Chord Finder, menempel ke grid 1/8 dan memberi peringatan untuk simbol yang tidak terbaca.
- `model`: model yang benar-benar menjawab (bisa model fallback).

## Error

Selalu `{"error": {"code": "...", "message": "..."}}`.

| HTTP | code | Arti |
|---|---|---|
| 400 | `invalid_request`, `bad_json` | Request tidak valid. |
| 401 | `unauthorized` | Access token salah/tidak ada. |
| 413 | `too_large` | Body > 16 KB. |
| 422 | `refused` | Model menolak permintaan. |
| 429 | `rate_limited` | Batas per IP server tercapai. |
| 502 | `invalid_output`, `server_misconfigured`, `upstream_*` | Hasil AI tidak valid setelah perbaikan, kredensial server salah, atau error API. |
| 503 / 504 | `rate_limited`, `overloaded` / `timeout` | Layanan AI sibuk atau terlalu lama. |

Pada error apa pun (atau jaringan mati), aplikasi memakai Local Generator dan menampilkan alasannya; lagu diberi label "Local Generator".

## Validasi di aplikasi

`AIContract.composition(from:request:)` memeriksa versi kontrak, birama, bar, tempo dan not; mengkuantisasi ke grid; memaksa monofoni (memotong tumpang tindih, dengan peringatan); merapikan section; membatasi bend sesuai jenis gitar; memetakan ke senar/fret (oktaf dipindah dengan peringatan jika di luar jangkauan); lalu menjalankan `CompositionValidator`. Hasil yang gagal ditolak.
