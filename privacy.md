<!-- markdownlint-disable MD041 -- First line in a file should be a top-level heading -->

<!-- TOC ignore:true -->
# Privacy policy

Last updated: December 22, 2026

The SlödWorld II music player doesn't collect, send, or share any information about anyone who uses it, children included. It has no accounts, ads, analytics, telemetry, or crash reports.

## What stays on your device

The player saves only these things, and only on your own device:

- Your settings.

- The themes, playlists, songs, and MIDI files that you choose to save.

- While an update is in progress, the downloaded update and a log of its steps.

- Small working files, such as the time of the last update check. When a file is opened while the player is already running, its path is written in the settings folder for a moment, so that the running player can open it.

Your settings and themes are in the settings folder, in the files and folders whose names start with `player`. The SlödWorld II game shares that folder. Updates and their log are in the update folder.

| OS      | Settings folder                            | Update folder
| :---    | :---                                       | :---
| Linux   | `~/.config/slodworld/`                     | `~/.cache/slodworld2-music-player/`
| macOS   | `~/Library/Application Support/slodworld/` | `~/Library/Caches/slodworld2-music-player/`
| Windows | `%APPDATA%\slodworld\`                     | `%LOCALAPPDATA%\slodworld2-music-player\`

## When the player goes online

The player goes online only to check for updates, and only if checking is turned on in the Updates tab. (It's off by default. You can manually enable it in the application's Settings.)

A check downloads the list of releases from GitHub, and then a new version if there is one. It sends nothing about you, your settings, or your music. GitHub sees what any website sees, such as your IP address and the time. [GitHub's privacy statement](https://docs.github.com/en/site-policy/privacy-policies/github-general-privacy-statement) covers what GitHub does with that. When you download the player from GitHub or an app store, that company's privacy policy applies.

## Uninstalling

On Windows, the uninstaller removes the program and its update folder, and asks whether to remove your settings and themes too. So does the install script on any system, when it's run with its uninstall option.

Removing the .deb package, the .rpm package, or the Mac app removes only the program. To remove the rest, run the player with `--remove-files settings` before you remove it. That takes your settings, your themes, and the update folder. With `--remove-files updates`, it takes only the update folder.

This needs version 1.0.0-beta.3 or later. Playlists and songs that you saved stay wherever you saved them.

## Changes

A change to this policy is posted here, with a new date at the top. Past versions are in this repo's history.

## Contact

Send questions to [privacy-slodworld2mp@yottacore.com](mailto:privacy-slodworld2mp@yottacore.com), or post them on the [issues page](https://github.com/jim-collier/slodworld2-music-player/issues).
