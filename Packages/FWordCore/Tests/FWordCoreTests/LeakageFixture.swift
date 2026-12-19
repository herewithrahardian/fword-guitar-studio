import Foundation

// The leakage benchmark (step 2 of the transcription audit): one 12-second test song whose parts are
// written out note by note, so every app can tell which instrument a transcribed note came from.
// The Python transcriber tests and the Android tests read the same lines (between BEGIN and END).
// Each app synthesises the parts itself (LeakageBench), mixes the lead guitar with one other part at
// a time, and measures how many lead notes come out (recall) and how many notes of the other part
// leak into the result.
//
// The audio is synthetic: plucked strings (Karplus-Strong) for the guitars and the bass, a
// sung-like voice (vowel formants, vibrato, glides between notes), and simple drums. It checks the
// logic against known interference; it does not prove accuracy on real recordings.
//
//   level <part> <dB>   the part's RMS over the whole song, relative to the lead guitar's (each part
//                       is rendered alone, scaled to this level, then mixed; the mix peaks at 0.9)
//   bound <path> <scenario> <metric> <min|max> <value>   what a transcription path must reach on a
//                       scenario (metric: recall, precision or leak:<part>). Paths: on-device (iPhone
//                       and Android full band: Open-Unmix takes the singer out, then basic-pitch),
//                       server-umx (no Demucs: Open-Unmix takes the singer out), server-mix (no Demucs
//                       and no Open-Unmix weights: nothing separated), server-stems (separated stems
//                       with known bleed, see transcriber/tests/test_leakage.py). The bounds record the
//                       measured state with a margin, so a change that makes things worse fails; where
//                       a leak is still high it is a known limitation, not a target.
//   <kind> <part> <start s> <midi> <duration s> <amplitude> <seed> [glide from midi]
//   kinds: pluck (Karplus-Strong string), voice (sung vowel), strum (5 strings, 12 ms apart, root +
//   0, 7, 12, 16, 19), kick, snare, hat. Parts: lead (the line to transcribe), vocal, bass, rhythm, drums.
//
// The song: 5 bars at 100 BPM. The lead guitar plays in bars 1, 3 and 5; the singer is alone in bars
// 2 and 4 (in the guitar's register, as loud as the guitar) and sings under the guitar in bars 3 and 5.

// BEGIN-LEAKAGE
let leakageFixture = """
level vocal 0
level bass -3
level rhythm -6
level drums -3
bound on-device solo recall min 0.9
bound on-device drums recall min 0.75
bound on-device drums precision min 0.9
bound on-device bass recall min 0.55
bound on-device bass leak:bass max 0.05
bound on-device rhythm recall min 0.65
bound on-device rhythm leak:rhythm max 0.5
bound on-device vocal recall min 0.8
bound on-device vocal leak:vocal max 0.35
bound on-device full recall min 0.6
bound on-device full precision min 0.8
bound on-device full leak:vocal max 0.15
bound server-umx solo recall min 0.9
bound server-umx drums recall min 0.75
bound server-umx drums precision min 0.9
bound server-umx bass recall min 0.55
bound server-umx bass leak:bass max 0.05
bound server-umx rhythm recall min 0.65
bound server-umx rhythm leak:rhythm max 0.5
bound server-umx vocal recall min 0.8
bound server-umx vocal leak:vocal max 0.35
bound server-umx full recall min 0.6
bound server-umx full precision min 0.8
bound server-umx full leak:vocal max 0.15
bound server-mix solo recall min 0.9
bound server-mix drums recall min 0.9
bound server-mix bass recall min 0.6
bound server-mix bass leak:bass max 0.05
bound server-mix rhythm recall min 0.65
bound server-mix rhythm leak:rhythm max 0.5
bound server-mix vocal recall min 0.65
bound server-mix vocal leak:vocal max 0.7
bound server-mix full recall min 0.7
bound server-mix full leak:vocal max 0.7
bound server-stems stems recall min 0.7
bound server-stems stems precision min 0.7
bound server-stems stems leak:vocal max 0.1
pluck lead 0.00 64 0.55 0.50 101
pluck lead 0.60 67 0.55 0.50 102
pluck lead 1.20 69 0.28 0.50 103
pluck lead 1.50 71 0.28 0.50 104
pluck lead 1.80 72 0.55 0.50 105
pluck lead 4.80 74 0.55 0.50 106
pluck lead 5.40 72 0.28 0.50 107
pluck lead 5.70 71 0.28 0.50 108
pluck lead 6.00 69 0.55 0.50 109
pluck lead 6.60 67 0.55 0.50 110
pluck lead 9.60 76 0.55 0.50 111
pluck lead 10.20 74 0.28 0.50 112
pluck lead 10.50 72 0.28 0.50 113
pluck lead 10.80 71 0.55 0.50 114
pluck lead 11.40 69 0.55 0.50 115
voice vocal 2.40 69 0.87 0.42 116
voice vocal 3.30 67 0.58 0.42 117 69
voice vocal 3.90 64 0.87 0.42 118 67
voice vocal 4.80 60 1.16 0.42 119
voice vocal 6.00 62 1.16 0.42 120 60
voice vocal 7.20 71 0.87 0.42 121
voice vocal 8.10 72 0.58 0.42 122 71
voice vocal 8.70 74 0.87 0.42 123 72
voice vocal 9.60 64 1.16 0.42 124
voice vocal 10.80 62 1.16 0.42 125 64
pluck bass 0.00 40 1.14 0.55 126
pluck bass 1.20 40 1.14 0.55 127
pluck bass 2.40 45 1.14 0.55 128
pluck bass 3.60 45 1.14 0.55 129
pluck bass 4.80 36 1.14 0.55 130
pluck bass 6.00 36 1.14 0.55 131
pluck bass 7.20 43 1.14 0.55 132
pluck bass 8.40 43 1.14 0.55 133
pluck bass 9.60 40 1.14 0.55 134
pluck bass 10.80 40 1.14 0.55 135
strum rhythm 0.00 52 1.08 0.09 145
strum rhythm 1.20 52 1.08 0.09 155
strum rhythm 2.40 57 1.08 0.09 165
strum rhythm 3.60 57 1.08 0.09 175
strum rhythm 4.80 48 1.08 0.09 185
strum rhythm 6.00 48 1.08 0.09 195
strum rhythm 7.20 55 1.08 0.09 205
strum rhythm 8.40 55 1.08 0.09 215
strum rhythm 9.60 52 1.08 0.09 225
strum rhythm 10.80 52 1.08 0.09 235
kick drums 0.00 0 0.25 0.80 236
snare drums 0.60 0 0.25 0.55 237
kick drums 1.20 0 0.25 0.80 238
snare drums 1.80 0 0.25 0.55 239
hat drums 0.00 0 0.08 0.18 240
hat drums 0.30 0 0.08 0.18 241
hat drums 0.60 0 0.08 0.18 242
hat drums 0.90 0 0.08 0.18 243
hat drums 1.20 0 0.08 0.18 244
hat drums 1.50 0 0.08 0.18 245
hat drums 1.80 0 0.08 0.18 246
hat drums 2.10 0 0.08 0.18 247
kick drums 2.40 0 0.25 0.80 248
snare drums 3.00 0 0.25 0.55 249
kick drums 3.60 0 0.25 0.80 250
snare drums 4.20 0 0.25 0.55 251
hat drums 2.40 0 0.08 0.18 252
hat drums 2.70 0 0.08 0.18 253
hat drums 3.00 0 0.08 0.18 254
hat drums 3.30 0 0.08 0.18 255
hat drums 3.60 0 0.08 0.18 256
hat drums 3.90 0 0.08 0.18 257
hat drums 4.20 0 0.08 0.18 258
hat drums 4.50 0 0.08 0.18 259
kick drums 4.80 0 0.25 0.80 260
snare drums 5.40 0 0.25 0.55 261
kick drums 6.00 0 0.25 0.80 262
snare drums 6.60 0 0.25 0.55 263
hat drums 4.80 0 0.08 0.18 264
hat drums 5.10 0 0.08 0.18 265
hat drums 5.40 0 0.08 0.18 266
hat drums 5.70 0 0.08 0.18 267
hat drums 6.00 0 0.08 0.18 268
hat drums 6.30 0 0.08 0.18 269
hat drums 6.60 0 0.08 0.18 270
hat drums 6.90 0 0.08 0.18 271
kick drums 7.20 0 0.25 0.80 272
snare drums 7.80 0 0.25 0.55 273
kick drums 8.40 0 0.25 0.80 274
snare drums 9.00 0 0.25 0.55 275
hat drums 7.20 0 0.08 0.18 276
hat drums 7.50 0 0.08 0.18 277
hat drums 7.80 0 0.08 0.18 278
hat drums 8.10 0 0.08 0.18 279
hat drums 8.40 0 0.08 0.18 280
hat drums 8.70 0 0.08 0.18 281
hat drums 9.00 0 0.08 0.18 282
hat drums 9.30 0 0.08 0.18 283
kick drums 9.60 0 0.25 0.80 284
snare drums 10.20 0 0.25 0.55 285
kick drums 10.80 0 0.25 0.80 286
snare drums 11.40 0 0.25 0.55 287
hat drums 9.60 0 0.08 0.18 288
hat drums 9.90 0 0.08 0.18 289
hat drums 10.20 0 0.08 0.18 290
hat drums 10.50 0 0.08 0.18 291
hat drums 10.80 0 0.08 0.18 292
hat drums 11.10 0 0.08 0.18 293
hat drums 11.40 0 0.08 0.18 294
hat drums 11.70 0 0.08 0.18 295
"""
// END-LEAKAGE
