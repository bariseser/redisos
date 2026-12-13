# redisos

A native Redis client for macOS. Browse keys, inspect stream messages, follow live Pub/Sub traffic and monitor your Redis servers from one window.

**macOS 14 Sonoma or later · Apple Silicon and Intel · One universal download**

[Download from GitHub Releases](https://github.com/bariseser/redisos/releases) · [Report an issue](https://github.com/bariseser/redisos/issues)

## Install

### Disk image

1. Download `redisos.dmg` from [Releases](https://github.com/bariseser/redisos/releases).
2. Open the disk image and drag **redisos** into **Applications**.
3. Open **redisos** and choose **New Connection**.

The same app runs on Intel and Apple Silicon Macs. All decoders are included. You only need access to a Redis server.

> The app is ad hoc signed and has not been notarized by Apple. macOS may block it from opening.

### Homebrew

After the first stable release appears in the [Homebrew tap](https://github.com/bariseser/homebrew-tap), install with:

```sh
brew install --cask bariseser/tap/redisos
```

To update a Homebrew installation, quit redisos and run `brew upgrade --cask redisos`. To remove the app, run `brew uninstall --cask redisos`.

## Connect to Redis

1. Enter a name and a host such as `127.0.0.1` with port `6379`, or paste a Redis URL. A URL overrides the port field. Use `rediss://` for TLS.
2. Choose an environment and color so you can distinguish local, staging and production connections. Enable **Read only** when you only need to inspect data.
3. For authentication, open **ACL, TLS, Sentinel & session**. Enter credentials separately. For an SSH jump host, first add a profile in **Settings → SSH Profiles**.
4. Click **Test Connection**, then **Save & Connect** or **Connect Once**.

To edit a saved connection, click the gear next to its name in the sidebar. You can edit it while disconnected.

## Explore your data

| Screen | What you can do |
| --- | --- |
| **Overview** | Check memory, throughput, key counts and the role of each connected node. |
| **Keys** | Search by part of a name or a pattern like `orders:*`. Press Return to search and use **Load More** for additional results. |
| **Streams** | Browse older messages, view pending entries and lag by group, and inspect individual consumers. Browsing messages does not acknowledge them. |
| **Pub/Sub** | Subscribe to a channel or pattern like `orders:*`, filter recent messages and inspect JSON. **Replay** loads a message into the editor. Click **Send** to publish it. |
| **CLI** | Run supported commands, reuse history and save snippets. Use ↑ and ↓ for history and Tab for completion. |
| **Monitoring** | Follow memory, CPU, throughput and network traffic. Inspect clients and slow commands. |
| **Data Tools** | Import and export keys. Review the destination connection and database before writing. |

## Shortcuts

| Shortcut | Action |
| --- | --- |
| ⌘ ⇧ N | New connection |
| ⌘ K | Quick Open |
| ⌘ R | Refresh |
| ⌘ ⇧ L | Lock redisos |

## Troubleshooting

- **A cluster connects but some keys are missing.** Check that your Mac or SSH jump host can reach the addresses advertised by each Redis node. Redis Cluster uses database 0.
- **A channel is missing from Pub/Sub.** Enter the channel name or pattern directly and subscribe. Pub/Sub only delivers messages while you are subscribed.
- **A command is denied.** Check read-only mode and your Redis ACL permissions. The CLI also restricts administrative and scripting commands.

Saved passwords use macOS Keychain. Snippets and message templates are stored locally as plain text. Keep secrets out of them and redact sensitive data before sharing screenshots or logs.

## Contact

Developed by [Barış Eser](https://github.com/bariseser) · [bariseser@gmail.com](mailto:bariseser@gmail.com)
