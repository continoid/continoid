# Local agent codes on Mac

**Upgrade from 1.0.6.** That release has sender filters and an adjustable lifetime. The development
build removes those controls and drops the old opt-in. If you need to exclude particular senders,
leave access off. This change applies only to software running on the Mac.

In **Settings > Device > Codes from messages > More options**, turn on **Let other apps read verification codes** only if you want local software to retrieve codes. **Codes from messages** must already be on. Detection, the Copy button and automatic copying all work with agent access off.

Any process running under your Mac account can read new codes from all senders, including banks and payment apps, while access is on. Access starts off, including after upgrading from a version with sender filters. Turning it on never imports history or existing copy cards.

With Continoid running, use its app executable:

```sh
'/Applications/Continoid.app/Contents/MacOS/ContinoidMac' --local-codes
```

The result is a JSON array with `sender`, `code` and `expiresInSeconds`. It contains the newest unexpired code per sender. `[]` means none are available. Reading does not consume a code or extend its life. A stopped app or an endpoint that has never been enabled returns exit status 1. After switching off, an already-open endpoint returns `[]` until quit; the command never launches Continoid or changes preferences. Treat the output as a secret: capture it into the requesting process, never a file, shell trace, session transcript or log.

Codes expire after 10 minutes. Older phone messages have their age deducted. Duplicate notifications never extend expiry. An older phone message cannot replace a newer one. Switching off agent access or quitting clears all retained codes. Reopening restores only the setting.

The store is separate from notification history, live copy cards, phone-agent grants and settings sync. It only receives codes already accepted by the existing reader. History redaction and existing code-reader behavior stay as they were. This setting adds no phone or network messages, and it does not change existing grants.

Retained code bytes use anonymous memory with `mlock`, and are zeroed before release. Allocation or locking failure discards the code. Expiry uses a continuous clock that advances through sleep, plus a one-shot expiry task, pruning on wake and a check before every read. The store caps retention at 128 senders and 32 bytes per code. Socket response strings exist briefly in process memory; callers must handle their own copies securely.

The endpoint is `$TMPDIR/continoid-local-codes-<uid>/codes.sock`: a Unix socket, with no network listener. The directory must belong to the current user and have mode `0700`; the socket must have mode `0600`. Symlinks and unsafe permissions are refused. Both ends verify the peer's macOS user ID with `getpeereid`. Any process running as that user can read while the setting is on.

The read-only request is `{"version":1,"command":"read"}` followed by a newline. Other requests are refused. Each read, including empty results and refused requests, logs the user ID, result and count through macOS logging. Codes, message text and sender names never enter that log.

For code detection and troubleshooting, see [Codes from messages](user-guide.md#codes-from-messages).
For the separate pairing and grants used by remote agents, see [mesh and codes](mesh-and-codes.md).
