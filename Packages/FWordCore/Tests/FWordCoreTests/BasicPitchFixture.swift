import Foundation

// basic-pitch reference outputs, made by tools/basic-pitch/export.py with the numpy reference of the
// network (which matches onnxruntime on the original nmp.onnx to ~2e-5). The Android tests read the
// same lines from this file (between the BEGIN and END lines).
//
//   pluck <start s> <midi> <duration s> <amplitude> <seed>   the test signal (Karplus-Strong, 22,050 Hz)
//   samples <count> <sum of |x|>                              checks that both apps build the same signal
//   matrix <note|onset|contour> <frames> <bins> <sum>
//   value <matrix> <frame> <bin> <value>
//   decoded <start frame> <end frame> <midi> <amplitude>       basic-pitch's own note decoding of the reference

// BEGIN-FIXTURE
let basicPitchFixture = """
pluck 0.1 64 0.32 0.5 1000
pluck 0.45 67 0.32 0.5 1001
pluck 0.8 69 0.32 0.5 1002
pluck 1.15 71 0.6 0.5 1003
pluck 1.8 74 0.3 0.5 1004
pluck 2.15 72 0.3 0.5 1005
pluck 2.5 64 0.55 0.45 1006
pluck 2.5 57 0.55 0.4 1007
pluck 3.15 71 0.7 0.5 1008
samples 88200 3495.688791
matrix note 344 88 3316.9385
value note 325 55 0.097453
value note 235 78 0.098473
value note 198 68 0.094579
value note 286 19 0.102685
value note 19 26 0.107388
value note 98 76 0.095587
value note 313 0 0.104847
value note 171 72 0.114637
value note 45 70 0.166149
value note 40 41 0.096751
value note 280 26 0.091472
value note 117 24 0.097964
value note 247 22 0.099513
value note 340 39 0.097643
value note 164 44 0.098002
value note 200 48 0.098024
value note 175 87 0.104539
value note 277 69 0.081357
value note 240 54 0.127140
value note 117 87 0.106545
value note 160 18 0.099955
value note 290 14 0.104680
value note 294 53 0.093524
value note 39 3 0.102142
value note 152 3 0.103977
value note 48 45 0.105042
value note 333 41 0.097266
value note 278 80 0.092060
value note 283 55 0.085719
value note 151 45 0.092864
value note 91 43 0.098630
value note 130 21 0.100637
value note 341 1 0.101138
value note 33 16 0.099598
value note 333 60 0.098798
value note 303 17 0.097086
value note 248 32 0.095392
value note 168 0 0.115032
value note 212 73 0.095651
value note 228 13 0.103241
value note 183 23 0.103821
value note 331 77 0.095325
value note 64 44 0.101446
value note 323 74 0.094714
value note 243 56 0.101882
value note 14 65 0.110028
value note 162 8 0.103227
value note 84 47 0.102431
value note 44 46 0.952012
matrix onset 344 88 2928.6575
value onset 250 44 0.080490
value onset 210 76 0.102080
value onset 235 31 0.073929
value onset 221 52 0.076937
value onset 37 5 0.107692
value onset 227 34 0.095366
value onset 205 28 0.065227
value onset 77 13 0.102572
value onset 131 71 0.097927
value onset 137 33 0.098784
value onset 197 86 0.098289
value onset 134 51 0.085060
value onset 151 53 0.121114
value onset 153 56 0.063619
value onset 188 59 0.049233
value onset 329 13 0.097341
value onset 193 38 0.081284
value onset 123 21 0.109618
value onset 17 35 0.093011
value onset 284 8 0.105819
value onset 139 85 0.100654
value onset 327 18 0.090663
value onset 2 59 0.114839
value onset 4 26 0.054672
value onset 170 76 0.102296
value onset 31 58 0.104616
value onset 183 11 0.125603
value onset 290 74 0.085364
value onset 166 83 0.098771
value onset 208 79 0.097340
value onset 330 50 0.164876
value onset 96 12 0.098416
value onset 193 16 0.107941
value onset 258 81 0.098676
value onset 84 48 0.051450
value onset 16 15 0.103660
value onset 129 77 0.099636
value onset 333 56 0.102598
value onset 200 50 0.120535
value onset 20 33 0.148474
value onset 338 36 0.111541
value onset 73 21 0.097107
value onset 245 3 0.072218
value onset 333 77 0.101183
value onset 195 41 0.086370
value onset 261 48 0.147119
value onset 164 28 0.098120
value onset 153 66 0.124966
value onset 155 53 0.981573
matrix contour 344 264 9249.0193
value contour 18 6 0.095235
value contour 247 98 0.090288
value contour 276 8 0.099961
value contour 312 32 0.100355
value contour 143 255 0.105534
value contour 37 173 0.065946
value contour 250 113 0.126782
value contour 27 138 0.097102
value contour 149 230 0.092433
value contour 234 90 0.100291
value contour 19 155 0.094677
value contour 96 180 0.100727
value contour 297 93 0.104676
value contour 310 137 0.093261
value contour 182 202 0.096372
value contour 271 240 0.076892
value contour 343 39 0.099318
value contour 141 246 0.102196
value contour 105 1 0.095554
value contour 198 198 0.094263
value contour 255 213 0.091072
value contour 221 36 0.103907
value contour 291 110 0.097926
value contour 291 215 0.099267
value contour 333 3 0.104816
value contour 297 165 0.094066
value contour 166 209 0.096606
value contour 327 135 0.099812
value contour 30 191 0.096714
value contour 79 59 0.094489
value contour 66 52 0.102437
value contour 313 95 0.089284
value contour 36 47 0.102217
value contour 135 91 0.098523
value contour 106 250 0.106540
value contour 298 151 0.724490
value contour 339 89 0.096757
value contour 47 71 0.109448
value contour 30 251 0.098170
value contour 75 117 0.107013
value contour 69 258 0.059353
value contour 54 136 0.113263
value contour 326 137 0.096372
value contour 309 236 0.098529
value contour 264 196 0.102352
value contour 198 153 0.059667
value contour 285 112 0.089332
value contour 325 231 0.093577
value contour 158 160 0.898833
decoded 9 38 64 0.8350
decoded 39 68 67 0.8653
decoded 69 97 69 0.8197
decoded 99 151 71 0.8128
decoded 153 182 74 0.8134
decoded 185 211 72 0.7954
decoded 215 265 57 0.7865
decoded 215 264 64 0.7966
decoded 271 333 71 0.8132
decoded 271 295 83 0.3420
"""
// END-FIXTURE
