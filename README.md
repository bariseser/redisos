# redisos for macOS

## Installation

Download the DMG from [GitHub Releases](https://github.com/bariseser/redisos/releases) and drag redisos.app into Applications. After the first stable release syncs to the [Homebrew tap](https://github.com/bariseser/homebrew-tap), you can also install it with:

```sh
brew install --cask bariseser/tap/redisos
```

Release builds target Apple Silicon on macOS 14 or later. The binary decoder is bundled. End users do not need Go or a separate server process. Current builds are ad hoc signed and have not been notarized by Apple. Gatekeeper may prevent the app from opening.

## Building from source

Install Xcode with Swift Testing support and Go 1.24 or later. Run `./package.sh` to build the app and `./dmg.sh` to create the disk image. Quit the previous version before reopening the bundle. This build uses SwiftUI, Charts, Network, Security and the system OpenSSH client.

## Releasing

GitHub Actions runs Swift and decoder tests and validates packaging on pull requests and pushes to master or main. Manual runs of the release workflow only test. Pushing a new tag such as `v0.9.0-beta.1` creates a GitHub prerelease. Tags matching `vX.Y.Z` create stable releases. Only push release tags from reviewed commits. The release job needs Contents write permission in this repository.

Each release includes redisos.dmg and redisos.dmg.sha256. Run `shasum -a 256 -c redisos.dmg.sha256` from the directory containing both downloads. After a stable release the Homebrew job dispatches the tap sync workflow. Publish a new tag for each change.

### Homebrew automation

Create a fine-grained GitHub token with access only to bariseser/homebrew-tap and Actions read and write permission. Store it as the Actions repository secret `HOMEBREW_TAP_TOKEN` in bariseser/redisos. If dispatch fails, the published release remains available. To retry without publishing a new tag, run [Request Homebrew sync](https://github.com/bariseser/redisos/actions/workflows/homebrew.yml) on master. Changes to that workflow also trigger a sync to verify the integration. If the token is missing or expired, run [Sync Homebrew packages](https://github.com/bariseser/homebrew-tap/actions/workflows/sync.yml) manually. Check the tap workflow for the final result.

## Connections

- Use **New Connection** for a Redis host, a Redis URL or a Sentinel endpoint. Enter credentials separately. Standalone and Sentinel connections list active databases with key counts in the sidebar. Counts refresh every 10 seconds. DB 0 and the current selection remain available when empty. Selection lasts until disconnect. Redis Cluster hides the picker. Pub/Sub channels are independent of database selection.
- **ACL, TLS, Sentinel & session** contains the ACL username, password, group, Keychain identity label and optional idle timeout. The password is kept in Keychain on Save. Connect Once keeps a new password in memory. TLS uses system trust. Only use plaintext on trusted networks.
- For Sentinel, enter the Sentinel host and port, then the master name. Sentinel and Redis must accept the same credentials and transport. The app periodically resolves the master again.
- Set up a verified jump host in **SSH Profiles**. Cluster nodes must advertise destinations reachable from the jump host.
- The sidebar menu exports Redis connection metadata without passwords or certificates. Imported entries are read only. Reassign SSH profiles, credentials and TLS identities before connecting. Review endpoints before entering secrets.
- Read-only mode blocks writes from all client screens. Use Redis ACLs for enforcement on the server. New production profiles default to read only. The local Activity log stores recent write command names and connection names. It does not store payloads.
- Use ⌘K or ⌘T to open a connection. Open connections appear as tabs. ⌘R refreshes the active page. The sidebar menu offers System, Light and Dark themes.

## Working with data

- **Keys** searches for text anywhere in a key. Explicit glob patterns such as `orders:*` pass through unchanged. Tree and Favorites operate on loaded pages. Use Load More to continue. Tree counts describe loaded rows.
- **Actions** can change TTL, persist, copy, rename or delete. Select multiple rows for batch TTL, persist and delete. A batch can partially succeed. Rename requires the same cluster slot. Copy uses DUMP and RESTORE, does not overwrite, and applies the remaining TTL measured at the source. Stream copies can include consumer-group state.
- Value tools support UTF-8 Base64 and simple JSON paths such as `$.items[0].price`. Compare displays previews in two columns. A matching preview does not establish equivalence of large collections or streams.
- **CLI** supports a guarded subset of Redis commands with one request per connection. Use quotes for arguments with spaces. No scripts, destructive server administration, transactions or interactive blocking commands. History is in memory. Saved snippets are plain text on this Mac.
- **Streams** shows the newest 50 messages. Manage groups shows up to 100 pending IDs, samples lag every three seconds, and supports group creation, ACK, claim, replay and manual trimming. Replay produces a new event. Trim uses ACKED on Redis 8.2 or later. It is a one-time action.
- **Pub/Sub** accepts channels and glob patterns such as `orders:*`. Overlapping subscriptions can show duplicate deliveries. Pause freezes the display while the newest 500 messages continue to be buffered. Export saves visible previews, truncated to 64 KiB per message. Discovery polls connected primaries every five seconds. Messages during a disconnect are not replayed.
- **Monitoring** samples one node every two seconds. CPU is process CPU time divided by elapsed time and can exceed 100% on multicore systems. Client and slow log data can contain sensitive values.
- **Memory Analyzer** samples at most the chosen number of keys across primaries. It pipelines MEMORY USAGE, TYPE and TTL in batches of 50. Samples are not statistically representative. Sparse patterns can require scanning the entire keyspace.

## Tests

Use `swift test` and `(cd Decoder && go test ./...)` for offline checks. The optional integration test runs only with `REDISOS_LOCAL_READ_TEST=yes` and expects a local three-primary cluster at 127.0.0.1:6379 with 600 redora:demo:* keys.

## Features

Build with Swift and Go 1.24+ on macOS. The packaged app contains a local decoder executable and does not require Go at runtime. `./package.sh` compiles the icon, decoder and app, then signs them for local use. `./dmg.sh` packages the current bundle and verifies the resulting disk image. This is an ad hoc build for the local CPU architecture. Public distribution requires a trusted release signature and notarization.

### Workspace and observability

- Select a key to inspect the current node, memory, encoding, sampled idle time, slot where applicable, expiry time and countdown. Inspecting values can refresh Redis idle counters. Some LFU policies do not expose idle time.
- Watch polls while its sheet is open. Intervals range from 1 to 30 seconds. The newest 100 changes are kept in memory. It compares the first 16,384 characters of previews, with line differences for formatted JSON. Changes between samples can be missed.
- Advanced Search scans up to the selected number of matching names. It filters by node, type, expiration and size. A value filter fetches previews and skips values with reported memory over 4 MB.
- Diagnostics samples INFO, CLUSTER and the last 128 slow log entries per primary every ten seconds while visible. Replicas appear under their primary with byte offset lag. Health findings are heuristics, not changes to server configuration. The AOF check does not determine whether scheduled snapshots meet your recovery requirements. Slow Log groups by command or client IP without showing arguments.
- Locks expects a known string lock prefix. Search again to compare observation times. Owner text is the stored token, and first observed time is not a lock creation timestamp. Release compares the current bytes to the selected token in a single Lua operation. Use only with unique, non-reused tokens in systems where you are authorized to release locks.
- CLI → Collections stores local plain-text templates. Variables use `{{name}}` placeholders and one `name=value` per line. Loading a template puts it in the editor for review.

### Data tools

- Generate supports SET NX, stream XADD with a payload field and PUBLISH. Generators are unavailable on read-only, Prod or unclassified connections. The rate is a ceiling, not a throughput guarantee. Stopping leaves completed writes in place.
- Export works with patterns or checked rows in Keys. JSON and CSV use Base64 key/value bytes. Redis text files contain SET NX with escaped bytes. Import accepts only the matching redisos file formats. Existing keys and expired entries are skipped. TTL uses absolute expiration times. File exports support strings only. Use Copy for individual collections. Optional masking redacts matching JSON field names recursively. The exported data is not encrypted.
- Value decoding supports text, JSON, Base64, hex, gzip, MessagePack, Protobuf and Go Gob. For Protobuf provide a FileDescriptorSet including imports and a fully qualified message name. Gob supports selected primitive, slice and map types. MessagePack custom extensions are not supported. The helper exits after five seconds and limits output to 8 MiB.

### macOS

Use Settings for notifications, appearance, trusted SSH profiles, authentication and session restoration. Touch ID falls back to the Mac password. Lock the app with Shift-Command-L. Locking closes workspace sessions. Session restoration is optional and reconnects saved profiles, not temporary sessions, pending work or subscriptions.

Automatic update checking is opt-in. Configure a trusted HTTPS JSON feed and an independently obtained Base64 Ed25519 public key in Settings → Updates. The manifest has fields build (integer), url (HTTPS DMG), digest (Base64 SHA-256), and signature (Base64 Ed25519). Sign the UTF-8 text of the build number, absolute URL and Base64 digest, in that order, separated by LF with no trailing newline. The app checks on launch and daily while open. Verified downloads are staged in the user cache for manual installation. No feed is bundled.

### Consumer details

Open Streams, select a stream and choose Consumers. This read-only view uses XINFO GROUPS, XINFO CONSUMERS and XPENDING directly. It works without the example Go workers, their heartbeat keys, or the Node.js frontend. The group selector shows the group lag, pending count and last delivered ID. Select a consumer to page through pending IDs, idle times and delivery counts. Live refresh runs every three seconds while the view is open. Missing inactive data is shown as a dash. An idle consumer is not necessarily offline.

## Application identity

The macOS bundle identifier, preference keys and Keychain services retain their original identifiers to keep existing connections and SSH profiles accessible after the rename. The local integration tests use the original demo dataset.
