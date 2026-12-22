# Code signing policy

The Windows installer is unsigned. There is no Windows publisher certificate or SignPath endorsement. Verify the release checksum before running an installer. Git signatures and GitHub build provenance cover separate objects. Only trust an attestation that matches the exact file digest.

[makelifeasier](https://github.com/makelifeasier) maintains the repository, reviews changes and approves releases. The Windows workflow builds and tests candidates. It has no release write access. The [release checks](release/README.md) compare the exact tested installer, embedded executables, source archives, signed core catalog and public evidence before manual publication. Any signed rebuild needs new hashes and fresh tests.

For a [Microsoft Store EXE submission](https://learn.microsoft.com/en-us/windows/apps/publish/publish-your-app/msi/app-package-requirements), the publisher must provide trusted signatures for the installer and every included portable executable. The [Store assessment](release/STORE.md) records the current blockers. Windows trust on one machine alone cannot establish Store eligibility.

## Companion core updates

The Windows x64 updater verifies the RSA-3072/SHA-256 signature on the exact catalog payload against the public key pinned in CoreUpdates.ps1. The key is separate from the Git signing key. This authorizes only the listed version and file digests. It does not sign the Windows installer. Scheduled builds have read-only repository access and cannot sign or publish updates. See [the release procedure](core/UPDATES.md).

## Tray application updates from v1.9.0

The tray offers an update only on request. The project uses its pinned RSA release key for two distinct signed document types. A core catalog cannot authorize an installer. The separate application document binds one stable Windows x64 version, size, SHA-256 and validity period. The installer must also match the latest GitHub release asset and its embedded version. An absent or invalid signature stops automatic installation. This application manifest is independent of Windows Authenticode.

The v1.8.0 tray opens the release page. Install v1.9.0 manually once. Future upgrades use [the signed application document](https://makelifeasier.github.io/Clash-Kill-Switch-SuperPower/app-v1.json). See [the publication steps](release/README.md).

## Privacy

The guard uses local Windows network rules and checks the proxy controller. Configured public exit checks disclose the observed IP to the selected endpoint. Proxy providers and DNS resolvers can observe traffic under their respective policies.
GitHub receives download and update requests. See [GitHub privacy](https://docs.github.com/en/site-policy/privacy-policies/github-general-privacy-statement). Do not post raw diagnostic logs, credentials, subscriptions or personal configuration in public issues.
