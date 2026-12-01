# CI and TestFlight

All automation lives in `.github/workflows`, set up the same way as in Let It Go.

| Workflow | Runs on | What it does |
| --- | --- | --- |
| `ci.yml` | pull requests, pushes to `main`, manual dispatch | Debug builds of the Mac app and the iOS app (for the simulator, unsigned). On `main` and manual runs, once the build passes, the `testflight` and `testflight-macos` jobs upload Release builds of the iOS and Mac apps to App Store Connect for TestFlight. |
| `workflow-lint.yml` | pull requests, pushes to `main` | Runs [actionlint](https://github.com/rhysd/actionlint) and [zizmor](https://docs.zizmor.sh) against the workflows themselves. |

The jobs run on the `macos-26` image. The project needs Xcode 16 or later, with its Metal toolchain: the scanner's status light is a Metal shader, and recent Xcode versions download the Metal compiler separately. Each job installs it if the image doesn't have it; on a Mac, run `xcodebuild -downloadComponent MetalToolchain` once.

Dependabot (`.github/dependabot.yml`) keeps the SHA-pinned actions current with a weekly grouped PR.

## TestFlight

Every push to `main` produces one TestFlight build each of the iOS and Mac apps. Scandal is a single multiplatform target, so both jobs archive the same *Scandal* scheme, one for `generic/platform=iOS` and one for `generic/platform=macOS`. The two jobs are independent: one failing doesn't stop the other. Once Apple has processed a build, usually within a few minutes to an hour, it is available to the app's internal testers in TestFlight. Both platforms are one app in App Store Connect, so they share the TestFlight testers and groups.

- **Version and build number:** `MARKETING_VERSION` from the project, and the commit count (`git rev-list --count HEAD`) as `CURRENT_PROJECT_VERSION`. The build number only goes up, as App Store Connect requires, and `just upload` and `just upload-ios` use it too. App Store Connect refuses a build number it has already seen, so re-running a job for a commit it has already uploaded fails at the upload; there's nothing to redo in that case.
- **Export:** `scripts/ExportOptions.plist`, the same file `just upload` and `just upload-ios` use (`app-store-connect`, `destination=upload`, automatic signing).
- **Signing:** the archive is built unsigned, because xcodebuild can't use an API key to sign at archive time (Apple refuses it with *Authentication failed*). The iOS app needs no entitlements and is only signed ad hoc. The Mac job signs ad hoc with the App Sandbox, network client and server, and user-selected files entitlements, which it writes out itself, because the project generates them from its `ENABLE_*` build settings rather than an entitlements file. The export signs for real with the App Store Connect API key below: Xcode uses the team's cloud-managed distribution certificate and creates or updates the App Store provisioning profiles itself, so no certificate or profile is kept in the secrets.
- **Export compliance:** the app declares `ITSAppUsesNonExemptEncryption = NO`, so builds don't wait on the encryption question.

Testing with external testers, and submitting to the App Store, stay manual steps in App Store Connect.

### Setting it up

The jobs fail if any of their secrets is missing, so do this once before the first push to `main`. `just setup-testflight` walks you through all of it on your Mac, with links, checks the key against Apple and uploads the secrets with the GitHub CLI. If you still have the `.p8` file and IDs from Let It Go, they work here too. GitHub secrets can't be read back, so the script needs them again. The steps, in short:

1. **Accept Apple's agreements.** App Store Connect refuses uploads with *A required agreement is missing or has expired* while an updated agreement is waiting. The team's Account Holder accepts it at [developer.apple.com/account](https://developer.apple.com/account) and, if anything is marked pending, under [Agreements, Tax, and Banking](https://appstoreconnect.apple.com/business).
2. **Create the app in App Store Connect with iOS and macOS.** In [Apps](https://appstoreconnect.apple.com/apps), click + › *New App*, tick iOS and macOS, and pick the bundle ID `dev.ettlin.nicolas.scandal`. If the bundle ID isn't offered, build the app once in Xcode with your team selected, which registers it, or [register it by hand](https://developer.apple.com/account/resources/identifiers/add/bundleId). The App Store page doesn't need to be filled in for TestFlight.
3. **Create an App Store Connect API key**, or reuse Let It Go's. Under [Users and Access › Integrations › App Store Connect API](https://appstoreconnect.apple.com/access/integrations/api), choose *Team Keys*, then + with the **Admin** role. A lower role can upload but can't let Xcode create the distribution certificate and provisioning profiles. Download the `.p8` file right away: Apple only lets you download it once. Note the key ID (10 characters, also in the file name `AuthKey_<KEY ID>.p8`) and the issuer ID (a UUID shown above the list).
4. **Run `just setup-testflight`.**

| Secret | Value |
| --- | --- |
| `APP_STORE_CONNECT_API_KEY_P8` | The API key's `.p8` file, base64-encoded (`base64 -i AuthKey_XXXXXXXXXX.p8 \| pbcopy`). |
| `APP_STORE_CONNECT_KEY_ID` | The key's ID, for example `2X9R4HXF34`. |
| `APP_STORE_CONNECT_ISSUER_ID` | The issuer ID shown above the list of team keys. |
| `APPLE_TEAM_ID` | Your Apple Developer team ID. |

To start an upload without pushing, run `gh workflow run CI --ref main`. To upload a build from your Mac instead, with your own Xcode account, run `just upload-ios` or `just upload`.

### Installing a TestFlight build

App Store Connect emails you once a build has been processed. In Scandal › TestFlight › *Internal Testing*, create a group with + and add yourself. Install the build with the [TestFlight app](https://apps.apple.com/app/testflight/id899247664), signed in with the same Apple ID: on iPhone and iPad from the App Store, on the Mac from the Mac App Store.

### When the upload fails

- *A required agreement is missing or has expired*: an agreement is waiting to be accepted (step 1). Accept it, then re-run the failed job.
- *Authentication failed: Make sure a bearer token was provided* during the archive, followed by *No profiles for 'dev.ettlin.nicolas.scandal' were found*: something is signing at archive time with the API key, which Apple refuses. The archive step must keep `CODE_SIGNING_ALLOWED=NO`.
- A certificate or profile error during the export: the API key isn't Admin. Create a new Admin key and run `just setup-testflight` again.
- *No suitable application records were found*: the platform of the failing job (iOS or macOS) isn't on the app in App Store Connect yet (step 2).
- The Mac export fails on a *Mac Installer Distribution* certificate: Xcode couldn't create the installer certificate that signs the package. Create one once, in Xcode › Settings › Accounts › your team › Manage Certificates › + › *Mac Installer Distribution*, and re-run the job.
- The Mac upload is rejected because of the App Sandbox: the *Add entitlements* step of `testflight-macos` no longer matches the target's `ENABLE_*` settings. Keep the two in sync.
- *The bundle version must be higher than the previously uploaded version*: this commit was already uploaded, usually by a re-run. There's nothing to redo.

## Running the builds locally

Requires Xcode with its Metal toolchain (`xcodebuild -downloadComponent MetalToolchain`) and [just](https://github.com/casey/just).

```sh
just build       # the Mac app
just build-ios   # the iOS app, for the simulator
just run         # build and launch the Mac app
```
