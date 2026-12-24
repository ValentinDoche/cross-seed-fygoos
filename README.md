<div align="center">

<img src="package/ICON_256.PNG" width="96" alt="cross-seed icon">

# cross-seed for FygoOS

[cross-seed](https://www.cross-seed.org) looks on your other trackers for torrents that match the files you already have. It adds them to your torrent client, so that you seed them without downloading the data again. This package installs it on FygoOS (fnOS), without Docker.

[![Release](https://img.shields.io/github/v/release/ValentinDoche/cross-seed-fygoos?label=release)](../../releases/latest)
[![Support me on Ko-fi](https://img.shields.io/badge/Ko--fi-Support_me-2EA44F?logo=kofi&logoColor=white)](https://ko-fi.com/valentindoche/donate)

<img src="docs/screenshots/hero-7.0.0-1.png" width="860" alt="cross-seed running in a FygoOS window">

</div>

> **This is a pre-release.** The package contains cross-seed 7.0.0-34, a test version of cross-seed 7. Version 7 is the first with a web interface. Expect bugs.
>
> **This package is unofficial.** It is not made by the cross-seed team. Report problems with the package [here](../../issues), not to them.

## Features

- Opens in a window on the FygoOS desktop, for administrators.
- Closed to your network by default.
- Can be opened to other devices if you want.
- Works on ARM64 and x86-64 NAS, with the same package.
- Keeps its data in a `cross-seed` shared folder, visible in Files.

## Install

You need **FygoOS 1.2.1010 or later** (System Settings → Device Information shows your version). You also need a torrent client, such as qBittorrent, and Prowlarr with your trackers.

1. Download `cross-seed.fpk` from the [latest release](../../releases/latest).
2. In FygoOS, open **App Center → Manual Install** and pick the file. FygoOS shows a warning because the package is not signed.
3. In the install form, keep the default values. You can change them later.

<table>
  <tr>
    <td width="50%"><img src="docs/screenshots/install-7.0.0-1.png" alt="Install form"></td>
    <td width="50%"><img src="docs/screenshots/app-center-7.0.0-1.png" alt="cross-seed in the App Center"></td>
  </tr>
  <tr>
    <td align="center"><sub>Install form</sub></td>
    <td align="center"><sub>cross-seed in the App Center</sub></td>
  </tr>
</table>

## First steps

### 1. Create your account

Open **cross-seed** from the desktop right after the install. Choose a username and a password of 8 characters or more.

Until you do, anyone who can open cross-seed can create the account instead of you, including programs on the NAS (see [Who can open cross-seed](#who-can-open-cross-seed)).

You have 5 minutes after the app starts. After that, cross-seed closes this page for security and asks for a restart. In the App Center, stop cross-seed and start it again: you get 5 more minutes.

### 2. Add your torrent client

In cross-seed, open **Torrent Clients** and select **Add Torrent Client**. If you use [qbittorrent-fygoos](https://github.com/ValentinDoche/qbittorrent-fygoos), fill in:

| Field | Value |
|---|---|
| Client | qBittorrent |
| Endpoint URL | `http://127.0.0.1:8080` |
| User | `admin` |
| Password | Your qBittorrent password |

This is the default port. Use yours if you changed it. Select **Test Connection** before you save.

### 3. Add your trackers

In cross-seed, open **Trackers** and select **Add Tracker**. Do this once for each Prowlarr indexer. If you use [prowlarr-fygoos](https://github.com/ValentinDoche/prowlarr-fygoos), fill in:

| Field | Value |
|---|---|
| URL | `http://127.0.0.1:9696/<ID>/api`, for example `http://127.0.0.1:9696/1/api` |
| API Key | The API key of Prowlarr, in its **Settings → General** |

To find the `<ID>`, select the indexer in Prowlarr: its details show it. They also show a **Torznab Url**. Don't copy it as it is: it starts with the address you use to open Prowlarr, and cross-seed needs `http://127.0.0.1:9696`.

This is the default port. Use yours if you changed it.

Private trackers have their own rules on cross-seeding and automatic searches: read and follow them.

File linking (**Link Directories** in cross-seed) is not supported by this package yet.

## Who can open cross-seed

After the install, the cross-seed icon is on the desktop of FygoOS administrators. Other devices on your network cannot open port 2468 unless you turn on External access.

Programs on the NAS, and anyone who can run commands on it (by SSH, for example), can always reach cross-seed. Once your account exists, they need its password or the API key. Before that, any of them can create the account during the 5 minutes after each start, so create yours right after the install.

To open cross-seed from other devices, create your account first. Then go to **App Center → Installed → cross-seed → App Settings**, then **Settings → Edit**, and turn on **External access**. Go to `http://<NAS IP>:2468`, for example `http://192.168.1.20:2468`, and sign in to cross-seed.

| | External access off | External access on |
|---|---|---|
| FygoOS desktop | Yes | Yes |
| Other apps on the NAS, at `http://127.0.0.1:2468` | Yes | Yes |
| Other devices on your network | No | Yes |

<table>
  <tr>
    <td width="50%"><img src="docs/screenshots/settings-7.0.0-1.png" alt="External access and port"></td>
    <td width="50%"><img src="docs/screenshots/settings-general-7.0.0-1.png" alt="Address in FygoOS, no port"></td>
  </tr>
  <tr>
    <td align="center"><sub>External access and port</sub></td>
    <td align="center"><sub>Address in FygoOS, no port</sub></td>
  </tr>
</table>

### Other settings

You find these in the same place, **App Center → Installed → cross-seed → App Settings**, then **Settings → Edit**:

- **Port**: 2468 by default. Change it if another app already uses it.
- **Desktop icon opens**: a FygoOS window, or a new browser tab. The tab only works with External access on.

### Security

- The `cross-seed` shared folder contains the settings, the logs and the saved torrents, with passwords and API keys. Do not share it with other users.
- Port 2468 uses HTTP, without encryption. To use cross-seed from the internet, put a reverse proxy with HTTPS in front of it.
- The FygoOS window shares its address with FygoOS, so a security flaw in cross-seed could reach your FygoOS session. Opening cross-seed in a new browser tab lowers this risk, but does not remove it. The tab needs External access on.

## Updates

Updates are not automatic. Download the new `cross-seed.fpk` from the [latest release](../../releases/latest) and install it the same way, over the old one: your data stays.

The package has its own version number: package 7.0.0-1 contains cross-seed 7.0.0-34. The release notes say which cross-seed version is inside.

To be told about new versions, choose **Watch → Custom → Releases** at the top of this page on GitHub.

## For developers

### Build

You need Go 1.27 or later, Python 3 (`python3` or `python`), curl and [fnpack](https://developer.fnnas.com/docs/cli/fnpack/).

```bash
FNPACK=/path/to/fnpack ./build.sh
```

The result is `dist/cross-seed.fpk`. The script downloads the official cross-seed programs for both processor types, checks them, and adds the gateway and a small library (`libatomic`, from Debian 12) that FygoOS does not have. The cross-seed version is set in `build.sh`.

### How it works

Two programs run on the NAS:

1. **cross-seed**, on an internal port (42468). This port only answers on the NAS itself, even with External access on.
2. **The gateway** ([gateway-fygoos](https://github.com/ValentinDoche/gateway-fygoos)), which receives the visits from the FygoOS window and from port 2468, and passes them to cross-seed.

FygoOS serves the app under `/app/cross-seed`, which is set as cross-seed's base path. On port 2468, the gateway adds `/app/cross-seed` by itself.

| Path | Content |
|---|---|
| `package/` | What FygoOS installs: app details, start and stop scripts, settings forms, icons. |
| `src/go.mod` | The gateway version. |
| `tests/integration.sh` | Installs and runs the package, then checks it. |
| `tools/` | Scripts used by `build.sh`. |

## Credits

[cross-seed](https://github.com/cross-seed/cross-seed) is made by the cross-seed team (Apache-2.0 license). The name and the logo are theirs. This package contains the unmodified official pre-release; its source code is at https://github.com/cross-seed/cross-seed. This repository only adds what FygoOS needs.
