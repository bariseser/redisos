<div align="center">

<img src="docs/icon.png" width="108" alt="redisos app icon">

# redisos

**A native Redis client for Mac**

Browse keys, follow messages and investigate performance from one workspace.

**[Website](https://bariseser.github.io/redisos/)** · [Interactive tour](https://bariseser.github.io/redisos/#tour) · [Releases](https://github.com/bariseser/redisos/releases) · [Installation](#install) · [Feature guide](#explore-your-data) · [Report an issue](https://github.com/bariseser/redisos/issues)

<sub>macOS 14 Sonoma or later &nbsp; · &nbsp; Intel and Apple Silicon &nbsp; · &nbsp; Universal DMG</sub>

</div>

---

## Screenshots

[![redisos showing a sample order as formatted JSON in the Keys browser](docs/screenshots/keys.jpg)](docs/screenshots/keys.jpg)

[Keys](docs/screenshots/keys.jpg) · [Monitoring](docs/screenshots/monitoring.jpg) · [Overview](docs/screenshots/overview.jpg) · [CLI](docs/screenshots/cli.jpg) · [Streams](docs/screenshots/streams.jpg) · [Consumers](docs/screenshots/consumers.jpg) · [Pub/Sub](docs/screenshots/pubsub.jpg)

## Install

### Disk image

1. Download `redisos.dmg` from [Releases](https://github.com/bariseser/redisos/releases).
2. Open the disk image and drag **redisos** into **Applications**.
3. Open **redisos** and choose **New Connection**.

The same app runs on Intel and Apple Silicon Macs. All decoders are included. You only need access to a Redis server.

> Version 0.0.1 is ad hoc signed and has not been notarized by Apple. macOS may block it from opening.

### Homebrew

#### Install

```sh
brew install --cask bariseser/tap/redisos
```

#### Update

Quit redisos, then run the following command.

```sh
brew upgrade --cask bariseser/tap/redisos
```

#### Uninstall

If you installed redisos with Homebrew, quit the app and use this command so Homebrew also removes its installation record.

```sh
brew uninstall --cask bariseser/tap/redisos
```

#### Troubleshooting

**Homebrew reports an untrusted tap**

If you trust the [redisos cask](https://github.com/bariseser/homebrew-tap/blob/master/Casks/redisos.rb), grant access to this cask alone, then retry your original command.

```sh
brew trust --cask bariseser/tap/redisos
```

**Homebrew says redisos is installed, but the app is missing**

Moving redisos to the Trash in Finder can leave Homebrew’s installation record behind. If Homebrew says the latest version is already installed or the app source is missing, choose one of these options.

- To restore the app, run `brew reinstall --cask --force bariseser/tap/redisos`.
- To keep it uninstalled and clear the stale record, run `brew uninstall --cask --force bariseser/tap/redisos`.

## Connect to Redis

1. Enter a name and a host such as `127.0.0.1` with port `6379`, or paste a Redis URL. A URL overrides the port field. Use `rediss://` for TLS.
2. Choose an environment and color so you can distinguish local, staging and production connections. Enable **Read only** when you only need to inspect data.
3. For authentication, open **ACL, TLS, Sentinel & session**. Enter credentials separately. For an SSH jump host, first add a profile in **Settings → SSH Profiles**.
4. Click **Test Connection**, then **Save & Connect** or **Connect Once**.

To edit a saved connection, click the gear next to its name in the sidebar. You can edit it while disconnected.

## Explore your data

### Workspace

| Tool | What you can do |
| --- | --- |
| **Overview** | Compare primary endpoints, Redis versions, roles, key counts, memory, clients and throughput. |
| **Keys** | Search by substring or pattern, switch between list and tree views, pin favorites, inspect TTL and watch values change. Create, edit, rename, copy or delete keys. |
| **Advanced Search** | Filter by node, type, expiry, memory size or text in a value preview. |
| **CLI** | Run supported commands in tabs, browse history with ↑ and ↓, complete commands with Tab and reuse snippets and collections. |

### Messaging

**Streams** · Follow live entries or page through older messages. Filter by ID, field or value. Browsing does not acknowledge entries.

**Consumer groups** · Check lag, pending IDs, delivery attempts and consumer idle time. Manage groups, acknowledge or claim messages and trim streams. Replay creates a new entry.

**Pub/Sub** · Subscribe to channels or patterns like `orders:*`. Inspect traffic, pause the display, filter the last 500 messages and export previews. Compose JSON, save templates and review replays before sending.

### Observability

| Tool | What you can do |
| --- | --- |
| **Monitoring** | Compare CPU, memory, throughput, network and cache hit ratio over 1, 5 or 15 minutes. Inspect clients, slow commands and local write activity. |
| **Diagnostics** | Review topology, replication lag, health checks and slow commands grouped by client or command. |
| **Memory Analyzer** | Sample up to 10,000 keys. Find large keys, missing expirations and memory usage by prefix or data type. |

### Utilities

- **Compare** key previews across environments or within a connection.
- **Locks** shows owner tokens and expiry for known string lock prefixes.
- **Data Tools** imports and exports keys using JSON, CSV or Redis commands.
- **Value decoder** reads text, JSON, Base64, hex, Gzip, MessagePack, Protobuf and selected Go Gob types. For Protobuf, supply a descriptor set and a message name.

### Made for macOS

Switch between light and dark mode, restore saved sessions and use the menu bar for quick access. Settings lets you enable notifications, lock on hide and require Touch ID or your Mac password before opening production connections.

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
