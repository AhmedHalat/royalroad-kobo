# Royal Road for Kobo

This guide applies to the entire repository. The primary device is the Kobo Libra Colour (N428). KOReader handles discovery and downloads. Kobo’s native My Books handles reading. Keep the everyday workflow account-free and independent of a computer after installation.

## Where to make changes

Edit the installed sources under `plugins/` directly. No generation step is needed.

- `plugins/koboshelf.koplugin/main.lua` owns the launcher, navigation, story lists and details. Reuse `rrshelfui.lua` for shared widgets, `rrlibrary.lua` for book actions and `rrcovers.lua` for thumbnails.
- `plugins/royalroad.koplugin/royalroad/` contains the downloader. Start with `parser.lua` for site markup, `downloader.lua` for queue state, `updater.lua` for new chapters and `epub.lua` for book generation.
- `install/` contains the macOS installer, NickelMenu entries and recognized file hashes. The root `.command` file starts a real installation.

## Behavior to preserve

- Use the same full-screen details page for Discover, Search, Saved and Library. Preserve filters and page position on Back, tab changes and Load more.
- Keep browsing responsive during downloads and resumes. Use the existing queue and checkpoint logic. Test cancellation, retries and restart recovery when changing it.
- Keep text fields and buttons above the on-screen keyboard. Enter dismisses the chapter keyboard. Only Download starts the job.
- Keep removal from tracking separate from file deletion. Preserve existing book formats, chapter order and reading position during updates.
- Treat thumbnails as disposable. Cache cleanup must leave EPUBs, queue checkpoints and settings intact. When extracting artwork, skip `cover.xhtml` and read the image itself.

## Verification

Run from the repository root with zsh, Python 3 and TeX Live’s `texlua` available.

```sh
./tests/run.sh
```

For cover changes, optionally pass local EPUBs containing a root-level `cover.jpg` to the same command. Use absolute paths if running outside the repo. Keep personal books out of Git.

Add a regression test for a bug fix. The suite exercises simulated KOReader widgets and a temporary device directory. Report separately whether you verified layout, touch input, e-ink refresh or native My Books import on hardware. Label mockups clearly in the README.

## Safe upgrades

- Before changing a shipped plugin file, check that its previous release hash is in `install/known-versions.sha256`. Keep older supported hashes. The manifest uses the path relative to `plugins/`, a space, then the SHA-256 digest.
- Preserve the installer’s unknown-file checks and backups. Test installation with `zsh tests/test-install.sh`. A routine test run should never write to a connected Kobo.
- Keep device settings, databases, personal EPUBs, backups and credentials out of commits. Inspect the staged diff and update the README for user-visible changes.
