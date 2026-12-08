# Commands and gates

Moved from CLAUDE.md. The full gate commands and the gates that give false results.

`scripts/furlough` is the front door (`furlough` alone prints the menu). Every command below was
run in this checkout on 2026-09-14 and was green.

Build check, after every change:

```bash
xcodebuild -project Furlough.xcodeproj -scheme Furlough -configuration Debug -destination 'generic/platform=iOS' -allowProvisioningUpdates -derivedDataPath build/DerivedData build > build/build.log 2>&1; grep -E "error:|warning:|BUILD SUCCEEDED|BUILD FAILED" build/build.log | grep -v appintentsmetadata | sort -u
```

Tests, after every change to `Shared/Core`:

```bash
xcodebuild test -project Furlough.xcodeproj -scheme FurloughCoreTests -destination 'platform=macOS,arch=arm64' -derivedDataPath build/DerivedDataTests > build/test.log 2>&1; grep -E "error:|✘|Test run" build/test.log | sort -u
```

The Mac, the site, the version:

```bash
xcodebuild -project Furlough.xcodeproj -scheme FurloughMac -configuration Debug -destination 'platform=macOS,arch=arm64' -allowProvisioningUpdates -allowProvisioningDeviceRegistration -derivedDataPath build/DerivedDataMac build > build/mac.log 2>&1; grep -E "error:|warning:|BUILD SUCCEEDED|BUILD FAILED" build/mac.log | sort -u
```

```bash
cd site && bun run build
```

```bash
scripts/version.sh --check
```

### The gates that lie

- **A wrapped or backgrounded `xcodebuild` reports the wrapper's exit code, not xcodebuild's.**
  "exit 0" has meant a failed archive here before (`scripts/furlough`, `run_logged`). **The grep
  over the log is the result**, never the exit status, never the absence of output.
- **The test log says `Executed 0 tests, with 0 failures` and that means nothing.** That line is
  XCTest reporting on an empty bundle; Swift Testing reports separately, on the line beginning
  `✔ Test run with …`. Grepping for `Executed` alone reads a full green run as zero tests.
  Verified 2026-09-14: 742 tests in 104 suites passed while that line said zero.
- **A file missing from `project.yml` is invisible, not broken.** See rule 3.
- **Debug hides what Release catches.** A call site guarded only by the *definition* being
  `#if DEBUG || TESTING_TOOLS` builds in Debug and fails the archive. Run
  `scripts/archive.sh` before promising TestFlight anything.
- **Derived data is shared across worktrees.** Two sessions using one `-derivedDataPath` fight.
  Use the path named for the gate you are running, and name your own for anything else.
