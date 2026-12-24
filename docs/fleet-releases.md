# Fleet releases

The `Fleet CI and release` workflow runs server tests, Mac host/input tests, and the
iOS host/input tests for PRs. `Build and test iOS app` builds the iOS app and its test
bundles once, then runs them on an iPhone and an iPad simulator (newest runtime up to
the Xcode SDK, picked by `scripts/ci-ios-simulators.sh`, which keeps both on one runtime
when it can). The simulators boot after the build (booting during it stalls xcodebuild),
the boot step logs how long it waited for them, and the simulators are shut down before
the job ends. Failed jobs keep the test result bundle without collecting a simulator
sysdiagnose. It runs in parallel with
the Mac and server tests and the Ubuntu CI/release script tests. The
`Mac and server checks` gate requires all three jobs to pass.
New commits cancel superseded PR runs. PR jobs have read-only tokens and no
release secrets. Homebrew test fixtures use the existing fetch script; unavailable
fixtures skip their matching tests.
If GitHub confirms that a PR job did not acquire a Mac runner and no test or
build failed, the retry workflow retries failed jobs on the current PR head up
to twice. The check may show as failed until the retry starts.

A push to `main` (including a merged PR) skips the Mac/server and iOS simulator
suites already run on the PR. The Ubuntu script checks still run independently.
`Select release version` picks one shared marketing version and build number on Ubuntu.
As soon as version selection succeeds, `Publish Mac update` builds and notarizes the
universal Developer ID Mac update and `Upload iOS build to TestFlight` archives the
iOS app. Manual runs on `main` use the same release path. The marketing version
advances by 0.0.1 above the latest App Store Connect iOS or Sparkle Mac version,
with `project.yml` as the minimum floor. TestFlight builds are added to the internal **Chad** group
automatically. The Mac release is notarized and stapled. Stapling is retried 10 times; if Apple's
ticket server stays unreachable, the notarized files ship unstapled with a warning
(Gatekeeper fetches the ticket online). Its GitHub release contains
the ZIP, DMG, and `appcast.xml`. Mac jobs use `macos-15` hosted runners with Xcode 26.2
(Swift 6.2). The iOS build/test and TestFlight jobs use the arm64 `xcode-27` hosted
runner with Xcode 27.2 and the iOS 27.2 SDK. No runner is installed on the production
Mac mini. Failed version selection skips both release jobs. Notarization or upload failures
fail only the matching release job. The Mac and iOS jobs publish independently: a failed Mac notarization no longer
stops the TestFlight upload.

Both release jobs cache Clang compilation outputs between main runs. Cache keys separate
Mac and iOS device builds by runner architecture, Xcode and SDK build, and core inputs.
On an inexact match, Clang still checks the compile inputs before reusing an output.
The first run fills the caches; later runs can reuse matching core compilations. Archives,
signing files, test products, and notarized or exported releases are not cached.
Use the cache action and Xcode build timing summary in each release log to compare runs.

| Main Fleet run | Mac job / build + notarize | TestFlight job / archive | Restore / save |
| --- | --- | --- | --- |
| Before: [49913101237](https://github.com/Chadillac6/SupersEmu/actions/runs/49913101237) | 31:38 / 31:16 | 13:31 / 10:31 | No compiler cache |
| Cold: [49977552024](https://github.com/Chadillac6/SupersEmu/actions/runs/49977552024) | 31:42 / 30:51 | 16:31 / 12:50 | Both missed and saved |
| Warm: [49990110299](https://github.com/Chadillac6/SupersEmu/actions/runs/49990110299) | 22:07 / 21:09 | 10:00 / 6:32 | Both exact hits; saves skipped |

As expected on the cold run, Xcode reported 0% hits for both Mac (0/3,143) and
iOS (0/1,414). The warm run hit 100% on both (Mac: 3,143/3,143; iOS: 1,414/1,414).
Keys saved on the cold run and restored on the warm run:

- Mac: `fleet-release-clang-v2-macosx-ARM64-17C52-25C57-c996d993669c2d7bf205847922739a1bc898514b`
- iOS: `fleet-release-clang-v2-iphoneos-ARM64-27B52-24B8118-c996d993669c2d7bf205847922739a1bc898514b`

If GitHub confirms that a macOS job on `main` (including TestFlight or the Mac
release) did not acquire a hosted runner, the retry workflow waits for the
Fleet attempt to finish, then backs off for one, two, or
four minutes before requesting a retry of failed jobs. It retries at most three
times and rechecks after the delay that the attempt is still current on `main`.

## One-time credential setup

Use the `mac-release` GitHub environment, restricted to the `main` branch. Store:

| Secret | Value |
| --- | --- |
| `MAC_CERT_P12_BASE64` | Base64 of the Developer ID Application certificate **and private key** exported as .p12 |
| `MAC_CERT_PASSWORD` | Password protecting that .p12 export |
| `ASC_KEY_ID` | Team App Store Connect API key ID |
| `ASC_ISSUER_ID` | Team API issuer ID |
| `ASC_KEY_P8_BASE64` | Base64 of the downloaded team API .p8 key |
| `SPARKLE_PRIVATE_KEY` | Existing Sparkle key exported by `generate_keys --account com.chadillac6.supersemu -x <private-file>` |

A `.p12` exported from Keychain Access or OpenSSL 3+ is supported because CI
re-encodes it before macOS imports it. A wrong password fails with a specific
`MAC_CERT_PASSWORD` error.

The Sparkle key must match the public key already installed on the fleet. Never
regenerate it as a setup shortcut. The current Developer ID certificate expires
February 1, 2027; renew it and replace the certificate secret before expiry.
Raw credentials are scoped to the signing-preparation step. The archive receives
only notarization IDs and a private staged key-file path, so Xcode does not inherit
the certificate password or raw private-key values. Local release scripts also
remove raw signing secrets from child-process environments after staging the key.

Private files/passwords must stay outside the repository and workflow logs. Use
`gh secret set NAME --env mac-release` with input from a file or pipe; do not place
secrets in command-line arguments. GitHub encrypts secrets at rest.

The workflow imports the certificate into an isolated temporary runner keychain,
then restores the previous search list and removes temporary signing material even
on failure. It never changes a developer's login keychain. The release script checks
all required secrets before building. Automatic iOS signing makes a new "Created via API"
Apple Development certificate on each fresh runner; the cleanup step revokes that
run's certificate (matched by its exact content) so the account never reaches
Apple's certificate limit ("Your account has reached the maximum number of
certificates"). If cleanup warns that it couldn't, revoke unused "Created via API"
development certificates in the Apple Developer portal. The `main`-only environment restriction must
remain enabled; do not grant release credentials to PR workflows.

## Daily use

1. Open a PR and wait for `Mac and server checks` to pass.
2. Merge the PR into `main`.
3. Watch `Publish Mac update` and `Upload iOS build to TestFlight` in the Actions tab.
   Their successful completion means the Mac update was published and the iOS build was
   uploaded to TestFlight; merging by itself is not proof of delivery.
4. The iOS build appears in the internal **Chad** TestFlight group after processing.
   Macs with the bootstrap Sparkle app installed can fetch the update automatically
   or use **Check for Updates**. A Mac serving the library may need administrator
   approval to restart its boot daemon; client-only Macs do not run that daemon.

To retry a failed release, run this workflow manually on `main` using **Run workflow**.
Build numbers use UTC timestamps. Main release runs are serialized, and a stale main
commit is not published if main has moved forward. If the Mac update publishes but
the TestFlight upload fails, the next run advances from the latest Mac version.

## Recovery

Never overwrite an existing signed release or reuse its build number. To roll back
code, revert the change in a new PR and merge it: the release gets a higher version,
so Sparkle can deliver the reverted code. Installing an older release manually is
also possible, but Sparkle does not automatically downgrade.

The Developer ID bootstrap changed the signing identity of the old development
app. Its existing SMAppService registration needed unregister/register once.
Future releases retain that Developer ID identity. Verify the boot server health
after the first real update; release publication alone does not prove the updater
installation and server restart succeeded on every Mac.

Main branch protection is not changed by this workflow PR. Recommended: require
`Mac and server checks` before merge, retain PR review of workflow changes, and keep
signing secrets accessible only to trusted maintainers. For a single maintainer,
required independent approvals would block routine work, so they are not assumed.
