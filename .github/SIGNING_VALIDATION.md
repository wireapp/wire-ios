# Concurrent delivery signing

CI jobs sharing a macOS account use one signing keychain and independent usage
registrations. Registration, certificate import and final deletion use a short
host lock; archives and exports run concurrently. Every job unlocks the keychain
in its own session. The last registration removes the keychain from the current
search list and deletes it. Cleanup never restores an old search list or changes
the default keychain. Local Fastlane signing is unchanged.

All participating jobs must use the same `KEYCHAIN_PASSWORD` secret. The password
is not written to registration files. Registrations are released immediately
after the final archive/export, before uploads, or through failure cleanup.

## Run the validation

During pre-merge testing, this branch temporarily routes the existing
`playground.yml` workflow to the same validation jobs. Dispatch **Playground** on
this branch with `runner_a` and `runner_b`; no default-branch merge is needed for
that existing workflow. If the web form shows the old inputs, use the CLI:

```sh
gh workflow run playground.yml --ref chore/WPB-28942-isolate-delivery-signing \
  -f runner_a=FIRST_UNIQUE_LABEL -f runner_b=SECOND_UNIQUE_LABEL
```

After both jobs pass, revert the separate `chore: validate signing through
Playground - WPB-28942` commit. This restores Playground's delivery configuration,
retains its new `runner_label` input, and removes this temporary section. The
standalone validation workflow remains available for future checks after merging.

1. Assign a unique custom label to each of two in-house runners on the **same Mac
   and macOS account**. Both must have the `self-hosted` and `in-house` labels;
   the validation override intentionally does not require the `delivery` label.
   Labels select runners; their displayed names are not automatically labels.
2. Make this branch available to GitHub Actions. Run **Validate concurrent
   signing** on that revision with the two unique labels as `runner_a` and
   `runner_b`. The workflow must exist on the default branch for manual dispatch
   to be available. Do not select the same runner through two different labels.
3. Keep both runners available. The two jobs build Playground with the normal
   signing/profile preparation, but skip delivery uploads, changelogs, security
   tests, notifications and Jira updates. The jobs have a two-hour limit and each
   rendezvous waits at most one hour, then fails explicitly.
4. Require **both** jobs to pass. Download `signing-validation-a-*` and
   `signing-validation-b-*` to inspect host, UID, runner, commit, keychain paths
   and stage timestamps. Both jobs must share a host, UID and commit, have
   different runner names/registrations, the same keychain path, and reach `passed`.

Both participants announce readiness before archiving. A archives and exports,
then releases its registration and verifies its IPA. B archives concurrently,
waits for A's release, checks that signing still works, then exports, releases
its registration and verifies its IPA. Verification checks the app and extensions
with `codesign` and compares their signing certificates against the shared
identity. Each checkpoint checks the default keychain and unrelated search-list
entries. Both registrations must be gone before success; the keychain must also
be gone unless another delivery job still has a registration.

The only uploaded validation artifacts are diagnostic JSON and failure logs;
no IPA is distributed. Small rendezvous JSON files remain under
`/private/tmp/wire-signing-validation-<uid>-<run>-<attempt>` for diagnosis. They
contain no passwords or private keys and are unique to the workflow attempt.

## Runner override and cleanup

Playground exposes the optional `runner_label` input. Other delivery callers can
pass the same input to `_reusable_app_release.yml`. Empty preserves normal runner
selection; a nonempty label overrides `mac_runner` and selects an in-house runner.

Success/error hooks and an `always()` workflow step release the job's registration.
After a runner crash or forced termination, run `ruby scripts/ci_signing.rb cleanup`
in the affected checkout **after confirming its job has stopped**. The private
state file is `fastlane/.post_build/signing-keychain.json`; it contains only the
shared directory path and its registration ID. Do not delete all keychains or restore a saved search list. Registrations never
expire automatically: a crashed job retains its registration until this cleanup
runs, avoiding deletion during a slow but active build.

Roll out the change to all delivery branches before lifting the single-runner
restriction. Old workflow revisions do not participate in the registration lock.

## Local checks

```sh
ruby scripts/tests/ci_signing_test.rb
ruby scripts/tests/validate_ci_signing_test.rb
```

These tests stub Security commands; real concurrent archive/export validation
must run on the CI Mac with its declared Xcode and signing credentials.
