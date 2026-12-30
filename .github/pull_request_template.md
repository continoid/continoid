## What this changes

<!-- One or two sentences. Link the issue it closes. -->

Closes #

## How it was tested

<!-- Tick the checks you ran. Mention any relevant skips or failures. See CONTRIBUTING.md for setup. -->

- [ ] `./scripts/check.sh shared`
- [ ] `./scripts/check.sh android`
- [ ] `./scripts/check.sh macos`
- [ ] Checked by hand on a device (say which)

## Checklist

- [ ] Commits are signed off (`git commit -s`), certifying the DCO.
- [ ] The change is licensed under AGPL-3.0-only and contains no third-party code without its notice.
- [ ] Tests cover the new behaviour, including the failure path.
- [ ] `docs/` is updated if behaviour, settings, permissions or the protocol changed.
- [ ] Protocol changes: `protocol/messages.json`, the vectors, and both platforms in this pull request.
- [ ] English is British and no string uses an em dash; Russian strings are translated.
- [ ] No secrets, keystores, real user data or personal logs are included.
