# F WORD CI report

- Commit: 40ead51ecb0067f3453e10cd86a1b1b7d2b1da3e
- Run: https://github.com/herewithrahardian/fword-guitar-studio/actions/runs/50506725736
- Date: 2026-12-19T16:07:04Z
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
IPA: 2.6M
Binary: Non-fat file: build/device/Build/Products/Release-iphoneos/FWord.app/FWord is architecture: arm64
Bundle ID: app.fword.studio
Version: 1.0.0 (1)
MinimumOSVersion: 18.0
Platform: iphoneos SDK iphoneos18.5
Files:
Archive:  ../ci/FWord.ipa
  Length      Date    Time    Name
---------  ---------- -----   ----
        0  12-19-2026 16:06   Payload/
        0  12-19-2026 16:06   Payload/FWord.app/
  7960728  12-19-2026 16:06   Payload/FWord.app/FWord
        0  12-19-2026 16:06   Payload/FWord.app/FWordCore_FWordCore.bundle/
   143194  12-19-2026 16:06   Payload/FWord.app/FWordCore_FWordCore.bundle/basic-pitch-nmp.bin
      681  12-19-2026 16:06   Payload/FWord.app/FWordCore_FWordCore.bundle/Info.plist
    12494  12-19-2026 16:06   Payload/FWord.app/basic-pitch-LICENSE.txt
    10500  12-19-2026 16:06   Payload/FWord.app/AppIcon60x60@2x.png
   152255  12-19-2026 16:06   Payload/FWord.app/Assets.car
    13334  12-19-2026 16:06   Payload/FWord.app/AppIcon76x76@2x~ipad.png
   889228  12-19-2026 16:06   Payload/FWord.app/Bravura.otf
     1799  12-19-2026 16:06   Payload/FWord.app/Info.plist
     4420  12-19-2026 16:06   Payload/FWord.app/Bravura-OFL.txt
        8  12-19-2026 16:06   Payload/FWord.app/PkgInfo
---------                     -------
  9188641                     14 files
```
## Core: summary
```
	 Executed 4 tests, with 0 failures (0 unexpected) in 0.020 (0.020) seconds
	 Executed 3 tests, with 0 failures (0 unexpected) in 0.435 (0.435) seconds
	 Executed 7 tests, with 0 failures (0 unexpected) in 0.140 (0.141) seconds
	 Executed 12 tests, with 0 failures (0 unexpected) in 4.322 (4.323) seconds
	 Executed 31 tests, with 0 failures (0 unexpected) in 0.303 (0.304) seconds
	 Executed 7 tests, with 0 failures (0 unexpected) in 0.580 (0.580) seconds
	 Executed 2 tests, with 0 failures (0 unexpected) in 0.001 (0.001) seconds
	 Executed 8 tests, with 0 failures (0 unexpected) in 0.009 (0.009) seconds
	 Executed 3 tests, with 0 failures (0 unexpected) in 0.031 (0.031) seconds
	 Executed 10 tests, with 0 failures (0 unexpected) in 0.018 (0.018) seconds
	 Executed 10 tests, with 0 failures (0 unexpected) in 0.002 (0.003) seconds
	 Executed 12 tests, with 0 failures (0 unexpected) in 1.070 (1.071) seconds
	 Executed 1 test, with 1 test skipped and 0 failures (0 unexpected) in 0.001 (0.001) seconds
	 Executed 7 tests, with 0 failures (0 unexpected) in 1.415 (1.416) seconds
	 Executed 9 tests, with 0 failures (0 unexpected) in 0.967 (0.967) seconds
	 Executed 2 tests, with 0 failures (0 unexpected) in 1.011 (1.011) seconds
	 Executed 12 tests, with 0 failures (0 unexpected) in 0.014 (0.014) seconds
	 Executed 4 tests, with 0 failures (0 unexpected) in 0.078 (0.078) seconds
	 Executed 12 tests, with 0 failures (0 unexpected) in 0.077 (0.077) seconds
	 Executed 4 tests, with 0 failures (0 unexpected) in 0.001 (0.001) seconds
	 Executed 14 tests, with 0 failures (0 unexpected) in 16.086 (16.086) seconds
	 Executed 174 tests, with 1 test skipped and 0 failures (0 unexpected) in 26.580 (26.588) seconds
	 Executed 174 tests, with 1 test skipped and 0 failures (0 unexpected) in 26.580 (26.590) seconds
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
