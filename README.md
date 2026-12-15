<!-- markdownlint-disable MD007 -- Unordered list indentation -->
<!-- markdownlint-disable MD010 -- No hard tabs -->
<!-- markdownlint-disable MD041 -- First line in a file should be a top-level heading -->

# SlödWorld II music player

This is the music from [SlödWorld II](https://github.com/jim-collier/slodworld2-game), but without the game, and presented in a music player. Each song is composed while it plays, for a string orchestra or for soft synth pads, and a song is never played twice.

Every violin, viola, cello, and bass in the orchestra is physically modeled in high fidelity. The string, the bow, and the wooden body are worked out from their physics as the song plays, rather than played back from recordings. Each player's instrument is built a little differently from the rest, and each player has their own vibrato and bowing, like the players in a real section. The soft synth pads are made the way an analog synth makes them, from slowly drifting saw waves through a gentle filter.

Most music today is in 12-TET, the piano's tuning, where every semitone is the same size. Songs here can also be in 10 historical tuning systems from before 12-TET took over. They include the pure fifths of medieval music, the quarter-comma meantone of the Renaissance, the well temperaments of the Baroque, and a scale from Aristoxenus in ancient Greece. Other songs are in 4 post-12-TET microtonal tunings, which split the octave into 22, 41, 53, or 72 equal steps to get closer to pure intervals. Even in 12-TET, each chord is eased toward pure ratios where that sounds sweeter. The song info shows the tuning of the song that's playing.

The program is available for Linux, Windows, macOS - and iOS and Android apps are coming soon. The player:

- Plays one song after another, with the usual media controls and the media keys on a keyboard.

- Shows the song tradition (e.g. Western), Era, Tuning, and for each section - chords, key change method, etc. as it plays.

- Allows saving a song you like as an audio file or a MIDI file.

Downloads: [releases page](https://github.com/jim-collier/slodworld2-music-player/releases).

The source code isn't public. The prerelease executables are freely downloadable, but the final stable builds will only be available on the various app stores.

## Installation

### Packages and installers

Each [release](https://github.com/jim-collier/slodworld2-music-player/releases) has a .deb and an .rpm package for Linux, a setup .exe for Windows, and a .dmg and a .zip for macOS. The Linux and Windows files come in x86_64 and ARM64 versions, and the Mac files run on both Intel and Apple silicon. The bare program is there too, if you'd rather not install anything. The checksums for all of the files are in `SHA256SUMS`.

The player checks for new versions on its own. A copy from the install script or the Mac app installs a new version when a song ends. A .deb, .rpm, or setup .exe install tells you when one is out instead. The Updates tab in the settings turns this off, or has it ask first.

### Install scripts

The install script downloads the newest release, checks its sha256 checksum, and installs it. Until the first full release is out, it takes the newest pre-release. By default it installs under your home folder, so it doesn't need root. The script shows what it's going to do, and then it waits for you to confirm before it changes anything. If you already have the newest version, it doesn't do anything. Run it with `--help`, or `-Help` in PowerShell, to see the options.

Linux and macOS:

~~~bash
bash <(curl -fsSL https://raw.githubusercontent.com/jim-collier/slodworld2-music-player/main/install.bash)
~~~

Windows, in PowerShell:

~~~powershell
& ([scriptblock]::Create((irm 'https://raw.githubusercontent.com/jim-collier/slodworld2-music-player/main/install.ps1')))
~~~

On a Mac, the .dmg is the usual way to install. The script puts the bare program in `~/.local/bin/`, with no launcher.

Install locations:

| OS      | Default, no root needed                            | Launcher                                | With `--target system`                    | Launcher
| :---    | :---                                               | :---                                    | :---                                      | :---
| Linux   | `~/.local/bin/`                                    | `~/.local/share/applications/`          | `/usr/local/bin/`                         | `/usr/local/share/applications/`
| macOS   | `~/.local/bin/`                                    | None                                    | `/usr/local/bin/`                         | None
| Windows | `%LOCALAPPDATA%\Programs\SlodWorld2 Music Player\` | Start Menu, and the install dir on PATH | `%ProgramFiles%\SlodWorld2 Music Player\` | Start Menu, for all users

## Copyright and license

Copyright © 2026 Jim Collier [ID: 2უNაɘ«҂թȹɤξπ๙¿ձϖ]. All rights reserved. See [license.md](license.md).
