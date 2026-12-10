# Verification record

Host: Linux x86_64; Swift 6.2.1.

- Swift debug build and 17 Swift Testing tests: passed (includes three mock-QEMU tests).
- Swift release build: passed.
- Shell scripts syntax: passed.
- Release CLI dry-run JSON and no output side effect: passed.
- Real QEMU integration: not executed (qemu-img/qemu-io unavailable).
- UTM AppleScript, Automator, and real guest boot: not executed (macOS unavailable).

## Test output

```text
◇ Test conversionPipelineMock() started.
✔ Test parserCaseAndEscapes() passed after 0.012 seconds.
✔ Test missingFirmwareRegression() passed after 0.013 seconds.
✔ Test qemuInfoDecode() passed after 0.013 seconds.
✔ Test snapshotRefused() passed after 0.013 seconds.
✔ Test inactiveDiskRefused() passed after 0.013 seconds.
✔ Test explicitEFIAndOverrides() passed after 0.013 seconds.
✔ Test supportedUTMVersion() passed after 0.012 seconds.
✔ Test conflictingKeys() passed after 0.012 seconds.
✔ Test multipleDisks() passed after 0.013 seconds.
✔ Test unsafeGuestRefused() passed after 0.012 seconds.
✔ Test pathEscapeRefused() passed after 0.013 seconds.
✔ Test lockedSourceRefused() passed after 0.013 seconds.
✔ Test argvDoesNotInterpolate() passed after 0.013 seconds.
✔ Test commandCapture() passed after 0.015 seconds.
✔ Test capacityMismatchRejectedMock() passed after 0.030 seconds.
✔ Test compareFailureRejectedMock() passed after 0.031 seconds.
✔ Test conversionPipelineMock() passed after 0.042 seconds.
✔ Test run with 17 tests in 0 suites passed after 0.044 seconds.
```
