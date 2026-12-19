# F WORD CI report

- Commit: 2979ae1697d3fefdee45d4c99c1762302d7a4f21
- Run: https://github.com/herewithrahardian/fword-guitar-studio/actions/runs/50538794251
- Date: 2026-12-19T21:13:59Z
- Core tests: success
- Backend tests: success
- App build + tests: success
- iPhone IPA build: success
- Simulator: iPhone 17 Pro iOS 26.2 364BE462-64FB-4DF8-8207-68405537E436

## Toolchain
```
Runner: macos-15 (arm64)
Xcode 16.4
Build version 16F6
swift-driver version: 1.120.5 Apple Swift version 6.1.2 (swiftlang-6.1.2.1.2 clang-1700.0.13.5)
Target: arm64-apple-macosx15.0
v22.24.0
/Applications/Xcode_16.0.0.app
/Applications/Xcode_16.0.app
/Applications/Xcode_16.1.0.app
/Applications/Xcode_16.1.app
/Applications/Xcode_16.2.0.app
/Applications/Xcode_16.2.app
/Applications/Xcode_16.3.0.app
/Applications/Xcode_16.3.app
/Applications/Xcode_16.4.0.app
/Applications/Xcode_16.4.app
/Applications/Xcode_16.app
/Applications/Xcode_26.0.1.app
/Applications/Xcode_26.0.app
/Applications/Xcode_26.1.1.app
/Applications/Xcode_26.1.app
/Applications/Xcode_26.2.0.app
/Applications/Xcode_26.2.app
/Applications/Xcode_26.3.0.app
/Applications/Xcode_26.3.app
/Applications/Xcode.app
```
## App: errors
```
```
## IPA
```
IPA:  16M
Binary: Non-fat file: build/device/Build/Products/Release-iphoneos/FWord.app/FWord is architecture: arm64
Bundle ID: app.fword.studio
Version: 1.0.0 (1)
MinimumOSVersion: 18.0
Platform: iphoneos SDK iphoneos18.5
Files:
Archive:  ../ci/FWord.ipa
  Length      Date    Time    Name
---------  ---------- -----   ----
        0  12-19-2026 21:13   Payload/
        0  12-19-2026 21:13   Payload/FWord.app/
  8015744  12-19-2026 21:13   Payload/FWord.app/FWord
        0  12-19-2026 21:13   Payload/FWord.app/FWordCore_FWordCore.bundle/
   143194  12-19-2026 21:13   Payload/FWord.app/FWordCore_FWordCore.bundle/basic-pitch-nmp.bin
 16278914  12-19-2026 21:13   Payload/FWord.app/FWordCore_FWordCore.bundle/openunmix-vocals.bin
      681  12-19-2026 21:13   Payload/FWord.app/FWordCore_FWordCore.bundle/Info.plist
    12494  12-19-2026 21:13   Payload/FWord.app/basic-pitch-LICENSE.txt
    10500  12-19-2026 21:13   Payload/FWord.app/AppIcon60x60@2x.png
   152255  12-19-2026 21:13   Payload/FWord.app/Assets.car
    13334  12-19-2026 21:13   Payload/FWord.app/AppIcon76x76@2x~ipad.png
   889228  12-19-2026 21:13   Payload/FWord.app/Bravura.otf
     1785  12-19-2026 21:13   Payload/FWord.app/Info.plist
     4420  12-19-2026 21:13   Payload/FWord.app/Bravura-OFL.txt
        8  12-19-2026 21:13   Payload/FWord.app/PkgInfo
---------                     -------
 25522557                     15 files
```
## Core: summary
```
	 Executed 4 tests, with 0 failures (0 unexpected) in 0.017 (0.017) seconds
	 Executed 3 tests, with 0 failures (0 unexpected) in 0.380 (0.381) seconds
	 Executed 7 tests, with 0 failures (0 unexpected) in 0.121 (0.121) seconds
	 Executed 12 tests, with 0 failures (0 unexpected) in 4.136 (4.137) seconds
	 Executed 31 tests, with 0 failures (0 unexpected) in 0.294 (0.295) seconds
	 Executed 7 tests, with 0 failures (0 unexpected) in 0.618 (0.619) seconds
	 Executed 2 tests, with 0 failures (0 unexpected) in 0.002 (0.002) seconds
	 Executed 8 tests, with 0 failures (0 unexpected) in 0.011 (0.012) seconds
	 Executed 3 tests, with 0 failures (0 unexpected) in 0.034 (0.034) seconds
	 Executed 10 tests, with 0 failures (0 unexpected) in 0.019 (0.020) seconds
	 Executed 10 tests, with 0 failures (0 unexpected) in 0.003 (0.003) seconds
	 Executed 12 tests, with 0 failures (0 unexpected) in 1.094 (1.094) seconds
	 Executed 1 test, with 1 test skipped and 0 failures (0 unexpected) in 0.001 (0.001) seconds
	 Executed 7 tests, with 0 failures (0 unexpected) in 1.294 (1.294) seconds
	 Executed 9 tests, with 0 failures (0 unexpected) in 0.940 (0.941) seconds
	 Executed 2 tests, with 0 failures (0 unexpected) in 2.521 (2.521) seconds
	 Executed 12 tests, with 0 failures (0 unexpected) in 0.013 (0.014) seconds
	 Executed 4 tests, with 0 failures (0 unexpected) in 0.070 (0.071) seconds
	 Executed 7 tests, with 0 failures (0 unexpected) in 0.075 (0.075) seconds
	 Executed 1 test, with 1 test skipped and 0 failures (0 unexpected) in 0.001 (0.001) seconds
	 Executed 12 tests, with 0 failures (0 unexpected) in 0.078 (0.079) seconds
	 Executed 4 tests, with 0 failures (0 unexpected) in 0.000 (0.001) seconds
	 Executed 14 tests, with 0 failures (0 unexpected) in 20.666 (20.667) seconds
	 Executed 182 tests, with 2 tests skipped and 0 failures (0 unexpected) in 32.389 (32.399) seconds
	 Executed 182 tests, with 2 tests skipped and 0 failures (0 unexpected) in 32.389 (32.401) seconds
```
## Backend: summary
```
# Subtest: maps SDK errors to app-facing codes without leaking secrets
ok 5 - maps SDK errors to app-facing codes without leaking secrets
# Subtest: a private or removed video gives a clear error unless the user describes it
ok 19 - a private or removed video gives a clear error unless the user describes it
# Subtest: refusals and bad output from Claude become errors
ok 20 - refusals and bad output from Claude become errors
# Subtest: passes Claude errors on as JSON error bodies
ok 28 - passes Claude errors on as JSON error bodies
# Subtest: passes the transcriber's own errors on
ok 36 - passes the transcriber's own errors on
# tests 53
# pass 53
# fail 0
```
