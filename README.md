# Royal Road for Kobo

Browse Royal Road in KOReader, queue EPUB downloads, then read in Kobo’s native My Books interface.

- Discover, Search, Saved, Library and Downloads share a tab bar.
- Open a story for its cover, synopsis, chapters and download options.
- Pause, reorder and resume downloads. Check for new chapters from Library.
- Cover thumbnails default to a 50 MB limit with automatic cleanup.

## Install on an existing Kobo setup

The macOS installer targets the Kobo Libra Colour (N428). It expects working KOReader resources, NickelMenu, Kobo folder exclusions and initialized Royal Road Downloader settings. It does not install firmware, KOReader, NickelMenu or NickelDBus.

1. Back up your Kobo. Connect by USB and tap **Connect**.
2. Open **Royal Road for Kobo.command** from this checkout.
3. Wait for the Ready message, eject, unplug and restart. Choose **NickelMenu → Royal Road**.
4. After downloading, return to Kobo and use **NickelMenu → Import books** to refresh My Books.

The installer checks existing files against known SHA-256 hashes before updating them. It saves settings and changed plugin files under the ignored local `backups/` directory. It copies legacy EPUBs to `/mnt/onboard/RoyalRoad` and updates the corresponding settings. Keep backups private. If an installation fails, check the terminal output before ejecting.

## Development

| Directory | Purpose |
| --- | --- |
| `plugins/koboshelf.koplugin/` | Launcher, navigation, story details, Library and bounded thumbnail cache |
| `plugins/royalroad.koplugin/` | Downloader, parsing, queue, EPUB generation and updates |
| `install/` | Device installer, NickelMenu entry and recognized previous file versions |
| `tests/` | Local tests with simulated KOReader widgets, devices and network responses |

Edit the files under `plugins/` directly. Run the tests from the repository root with zsh, Python 3 and TeX Live's `texlua` available.

```sh
./tests/run.sh
```

Optionally pass paths to local Royal Road EPUBs containing a root-level `cover.jpg` to exercise cover extraction. Tests use temporary directories. Physical touch behavior and e-ink rendering require a device check.

When changing a shipped file, keep the previous release's path and SHA-256 in `install/known-versions.sha256` so the installer recognizes it during upgrades.

## Provenance

The first commit contains the plugin directory from [DavidMakin/royalroad.koplugin 0.22.2](https://github.com/DavidMakin/royalroad.koplugin/tree/c17be1429f3e26e554c4fef9c5ae175d78efc40b). The Kobo integration and our changes follow in a separate commit. The upstream archive did not include a license file. Check redistribution permissions before publishing. The test-only JSON implementation is dkjson 2.10 with its license in `tests/vendor/json.lua`.
