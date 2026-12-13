# Code signing policy

This release is unsigned. There is no Windows publisher certificate or SignPath endorsement. Verify the release checksum before running an installer. Git signatures and GitHub build provenance cover separate objects. Only trust an attestation that matches the exact file digest.

[makelifeasier](https://github.com/makelifeasier) maintains the repository, reviews changes and approves releases. The Windows workflow builds and tests source and can create a draft from a version tag. Public release requires manual review. Signed builds will be published separately with new checksums.

## Privacy

The guard uses local Windows network rules and checks the proxy controller. Configured public exit checks disclose the observed IP to the selected endpoint. Proxy providers and DNS resolvers can observe traffic under their respective policies.
GitHub receives download and update requests. See [GitHub privacy](https://docs.github.com/en/site-policy/privacy-policies/github-general-privacy-statement). Do not post raw diagnostic logs, credentials, subscriptions or personal configuration in public issues.
