# Check a release before running it

For 0.3.0 and later, use the two named ZIP files attached to a [GitHub release](https://github.com/dgruhin-hrizn/GPU-Coordinator/releases). GitHub also adds generic source links with different archive contents. Keep the two named files and their SHA256SUMS file together in an empty directory.

## Verify the origin

The [tag workflow](../.github/workflows/release.yml) builds the standard app on a GitHub-hosted Apple Silicon runner and requests a GitHub build provenance attestation for both ZIPs. Use a current [GitHub CLI](https://cli.github.com/) to verify the exact repo, workflow and tag. The CLI may require GitHub authentication. The app itself does not.

```sh
set -e
repo=dgruhin-hrizn/GPU-Coordinator
v=0.3.0
gh release download "v$v" --repo "$repo" --pattern "GPU-Coordinator-$v-*"
for file in "GPU-Coordinator-$v-macOS-arm64.zip" "GPU-Coordinator-$v-source.zip"; do
  gh attestation verify "$file" --repo "$repo" \
    --signer-workflow "$repo/.github/workflows/release.yml" \
    --source-ref "refs/tags/v$v" --deny-self-hosted-runners
done
shasum -a 256 -c "GPU-Coordinator-$v-SHA256SUMS.txt"
```

If you used a browser, skip `gh release download`. Both attestations must verify and both checksums should say OK. The checksum alone detects damaged or different files. Anyone who can substitute both archives and their checksum list could produce matching hashes. An attestation adds the builder and source identity. It does not audit the code or certify Apple approval.

## Inspect the bundle

From the same directory after successful verification, run these checks before opening the app.

```sh
ditto -x -k GPU-Coordinator-0.3.0-macOS-arm64.zip .
codesign --verify --deep --strict --verbose=2 "GPU Coordinator.app"
codesign -dv --verbose=4 "GPU Coordinator.app"
ls -1 "GPU Coordinator.app/Contents/MacOS"
```

Expect an **ad hoc** signature and one executable, `GPUCoordinator`. The public app is **not signed with Apple Developer ID or notarized**. It includes no privileged helper. Do not bypass Gatekeeper, remove quarantine or grant administrator access. If blocked, inspect and build the source locally. If a verification fails, stop and [report discrepancies privately](https://github.com/dgruhin-hrizn/GPU-Coordinator/security/advisories/new).

## Build and inspect locally

On an Apple Silicon Mac with macOS 14+ and Xcode command line tools, start from the verified source ZIP or the [tagged source](https://github.com/dgruhin-hrizn/GPU-Coordinator/tree/v0.3.0). Review [build.sh](../build.sh) and [Tools/Icon.swift](../Tools/Icon.swift) before executing build scripts.

```sh
ditto -x -k GPU-Coordinator-0.3.0-source.zip .
cd GPU-Coordinator-0.3.0
./build.sh
python3 Tools/check_bundle.py
```

The standard Swift app builds with Apple tools and frameworks. It has no package download step. The bundled optional Python scripts use the standard library for coordination. Engine integrations use their respective engines. The separate Rust SDK resolves dependencies from its [lockfile](../Adapters/Rust/Cargo.lock) when tested with Cargo.

The [inventory check](../Tools/check_bundle.py) compares the packaged resources with the checkout, rejects symlinks and unexpected files, checks for elevation-related strings and verifies the architecture and signature. To check the previously extracted release instead, pass `"../GPU Coordinator.app"` as the argument. Local builds can differ due to SDK, compiler and signing differences. No bit-for-bit reproducibility claim is made.

## Release process

Maintainers review the diff and [tests](../.github/workflows/ci.yml), tag the reviewed commit, then download and independently verify the two archives from the tag run before publishing. The packaging workflow cannot publish a release. It has read access to the checkout and permissions for identity and attestations. Pull request tests have read-only repository permissions and no deployment secrets. Review [security boundaries](../SECURITY.md) and [data handling](../PRIVACY.md) before enabling optional integrations.
