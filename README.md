# Royal Road for Kobo

Browse Royal Road in KOReader, queue EPUB downloads, then read in Kobo’s native My Books interface.

| Home | Discover | Story details |
| :---: | :---: | :---: |
| [![Home with recent stories, Rising Stars and queue progress](docs/home.png)](docs/home.png) | [![Rising Stars with filters and four story cards](docs/discover.png)](docs/discover.png) | [![A story with synopsis, chapter list and download controls](docs/details.png)](docs/details.png) |

*Illustrative previews with fictional books. These are mockups, and spacing and fonts may differ on the device. Select an image to enlarge it.*

## Home

Launch **NickelMenu → Royal Road**. **Your books** shows up to three titles, starting with recent views and filling gaps with recently updated downloads and saved stories. If there are no personal titles, Rising Stars appears first. Tap a cover for details or **History** to see up to 12 recently viewed stories stored locally. **Settings → Clear recently viewed** clears that history without changing Saved or Library.

Rising Stars loads in the background when online and idle. Tap its heading for the full list or **All lists** to choose another feed. The strip above the tabs shows download progress and opens the queue. When the queue is empty, it can show new chapters already downloaded to Library.

Use **Light** to adjust brightness and warmth. **Settings** includes update checks, adding by URL or ID, book format and cover cache controls. Tap **Home** on the bottom bar to return without losing your page.

## From discovery to reading

1. Open **NickelMenu → Royal Road**. Choose **Rising Stars** or open **All lists** for Best Rated, Popular This Week, Latest Updates and Completed Stories.
2. In **Discover**, tap **Search Royal Road** to enter a title. Tap the query to edit it, or **Clear** to restore the previous feed, filters and page. Use **Filters** to include or exclude tags, set minimum ratings or chapter counts, and hide books you already have. **Load more** adds results while keeping your page.
3. Tap a book to see the synopsis and tags. **Chapters** opens the chapter list. Tap a chapter for an online preview, or choose **Save for later** to bookmark the story locally.
4. Tap **Download**. The prefilled range selects every chapter. For a book with 120 chapters, `1-20` selects the first 20 and `20` selects chapters 101–120. **Keyboard** shows or hides the keys. Enter hides them. Only **Download** submits the selection.
5. Keep browsing while the queue runs. Once downloads finish, use **Return to Kobo**, then **NickelMenu → Import books**. Open **My Books** to read with Kobo’s font, margin and brightness controls.

## Where to find things

Lists show four stories per page in portrait and two in landscape. Tap anywhere on a story row to open it.

| Tab | What you can do |
| --- | --- |
| Home | Reopen recent stories, browse Rising Stars and check download progress. |
| Discover | Search by title, switch feeds, apply filters and sort by title, rating, word count or chapter count. |
| Saved | Return to your local reading list without signing into Royal Road. |
| Library | Find downloaded books by title or author, check for updates and resume incomplete books. |
| Downloads | Watch chapter progress, pause, resume, reorder or cancel queued work. |

**Library → Book actions** includes separate choices for removing a story from tracking and deleting its book file. Choose **Remove from tracking** to keep the file in My Books. To skip automatic checks for just one story, use **Exclude from updates**.

## Storage and connectivity

- Discovery, online chapter previews and new downloads use Wi-Fi. Downloaded books can be read offline in My Books.
- **Book format** selects EPUB or experimental KEPUB for new downloads. Switching formats leaves existing books alone.
- **Cover cache** defaults to 50 MB. Choose Off, 10, 25, 50 or 100 MB. The cache holds at most 500 thumbnails and expires covers unused for 30 days. It stops adding thumbnails when free space approaches 500 MB.
- **Clear cache** removes thumbnails only. Library can read covers from existing EPUBs, and Downloads can use the image saved with a queued job.

## Install on an existing Kobo setup

The macOS installer targets the Kobo Libra Colour (N428). It expects working KOReader resources, NickelMenu, Kobo folder exclusions and initialized Royal Road Downloader settings. It does not install firmware, KOReader, NickelMenu or NickelDBus.

1. Back up your Kobo. Connect by USB and tap **Connect**.
2. Open **Royal Road for Kobo.command** from this checkout.
3. Wait for the Ready message, eject, unplug and restart. Choose **NickelMenu → Royal Road**.
4. After downloading, return to Kobo and use **NickelMenu → Import books** to refresh My Books.

The installer checks existing files against known SHA-256 hashes before updating them. It saves settings and changed plugin files under the ignored local `backups/` directory. It copies legacy EPUBs to `/mnt/onboard/RoyalRoad` and updates the corresponding settings. Keep backups private. If an installation fails, check the terminal output before ejecting.

## Troubleshooting

| Symptom | What to check |
| --- | --- |
| A finished download is missing from My Books | Return to Kobo and use **Import books**. Check **Downloads** for paused or incomplete jobs. |
| A cover is missing | Check whether the book has an embedded cover. Connect to Wi-Fi for online thumbnails and check the cache setting. |
| An update stops at “Unknown version” | Preserve the local file and compare it with the checkout before retrying. The installer stops to protect custom edits. |
| You want to change the light while browsing | Open the top-left menu and select **Brightness and warmth**, or tap **Light** on a story. |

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
