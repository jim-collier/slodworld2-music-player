#!/usr/bin/env bash
# shellcheck disable=SC2317  ## unreachable-after-exit false positives in dispatchers

##	- Purpose: One-liner installer for a single-binary GitHub release. Detects the
##	  OS and CPU, works out which release asset that is, verifies its sha256
##	  against the release's checksums file, and installs it. Idempotent: states
##	  its plan, asks before touching anything, and does nothing when the
##	  installed binary is already current.
##	- Reusable: everything project-specific is in the settings block below.
##	- Syntax:
##	  bash <(curl -fsSL https://raw.githubusercontent.com/jim-collier/slodworld2-music-player/main/install.bash) [options]
##	- Options: --release stable|dev, --target user|system, --uninstall, --remove-settings, --yes, --version, --help. The OS, the CPU architecture, and the asset name are all detected.
##	- Needs: bash >= 3.2 (the macOS system bash), curl or wget, and one of
##	  sha256sum / shasum / openssl.
##	- History:
##	  - 20260723 JC: Created.
##	  - 20260806 JC: Made project-agnostic; dropped --arch for autodetection;
##	                 added --version; targets bash 3.2.
##	  - 20260919 JC: Brought over for SlodWorld2; desktopIconUrl added, so a
##	                 launcher can show the program's own artwork.
##	  - 20261031 JC: Removes only its own temp folders.
##	  - 20261130 JC: Brought over for the music player. Picks the release by
##	                 version rather than by date.
##	  - 20261208 JC: desktopMimeTypes, so the Linux launcher opens the files
##	                 a file manager hands it.
##	  - 20261222 JC: --uninstall, which also removes the update folder, and the settings and themes on a yes.

##	Copyright © 2026 Jim Collier [ID: 2უNაɘ«҂թȹɤξπ๙¿ձϖ]
##	Licensed under The MIT License (MIT). Full text at:
##		https://mit-license.org/
##	SPDX-License-Identifier: MIT


##	•••••••••••••••••••  Per-project settings - edit only these  ••••••••••••••••••

installerVersion="1.3.0"
ownerRepo="jim-collier/slodworld2-music-player"
appName="SlodWorld2 Music Player"
exeName="slodworld2-music-player"
appComment="Plays the music from SlodWorld II, composed while it plays"

##	Release asset names. {exe} {version} {os} {arch} {ext} are substituted; {ext}
##	is ".exe" on Windows and empty elsewhere. {os} is linux/macos/freebsd/windows,
##	{arch} is x86_64/arm64. Match what the release publishes.
assetPattern="{exe}-{version}-{os}-{arch}{ext}"
## One checksums file lists every asset in the release, so there's no substitution here.
sumsPattern="SHA256SUMS"

##	Freedesktop launcher (Linux only). Set to 0 for a non-GUI program.
desktopEntry=1
desktopGenericName="Music Player"
## Stock icon name to fall back on. desktopIconFile names artwork in the repo to
## install beside the launcher instead. A failed fetch falls back to the stock
## name, since an icon is never worth failing an install over. Empty to skip.
desktopIcon="multimedia-audio-player"
desktopIconFile="assets/logo.png"
desktopCategories="AudioVideo;Audio;Player;"
desktopKeywords="music;player;orchestra;generative;"
## MIME types the program opens, so a file manager offers it for them, and the
## launcher passes it the files. Empty for none.
desktopMimeTypes="audio/aac;audio/x-aac;audio/x-aiff;audio/aiff;audio/flac;audio/x-flac;audio/mp4;audio/x-m4a;audio/mpeg;audio/mp3;audio/ogg;audio/x-vorbis+ogg;audio/vnd.wave;audio/wav;audio/x-wav;audio/midi;audio/x-midi;"

##	What --uninstall removes of the user's own files. The game shares the settings folder, so everything goes by name. These are extended regexes for whole names, and each folder in the settings folder is "name|regex". They match what the program's own --remove-files takes, in core/src/leave.rs.
settingsDirVar="SLODWORLD2_CONFIG_DIR"
settingsDirName="slodworld"
updateDirName="slodworld2-music-player"
updateFiles='slodworld2-music-player[-_].*|update\.log(\.old)?'
settingsFiles='player\.shcl(\.new|\.[0-9]+-[0-9]+\.new)?|player-update-check\.txt(\.[0-9]+-[0-9]+\.new)?|player-resume\.txt|player\.lock'
settingsFolders=('player-open|.*\.(part|open)' 'player-themes|.*\.[Ss][Hh][Cc][Ll]')

##	••••••••••••••••••••••••  End per-project settings  ••••••••••••••••••••••••••

apiBase="https://api.github.com/repos/${ownerRepo}"
dlBase="https://github.com/${ownerRepo}/releases/download"
rawBase="https://raw.githubusercontent.com/${ownerRepo}/main"
iconUrl=""
[ -z "${desktopIconFile}" ] || iconUrl="${rawBase}/${desktopIconFile}"


##	Output helpers

##	fFail "message" ["hint" ...] - one error line, then any hints, then exit.
function fFail() {
	local first="$1"; shift
	echo "Error: ${first}" >&2
	while [ "$#" -gt 0 ]; do echo "  ${1}" >&2; shift; done
	echo >&2
	exit 1
}

function fHelp() {
	cat <<EOF
${appName} installer ${installerVersion}

This installer downloads the newest ${appName} release from GitHub, checks
its sha256, and installs it. It prints what it's about to do and asks first,
and it doesn't do anything when the installed copy is already current.

Usage:
  bash <(curl -fsSL ${rawBase}/install.bash) [options]

Options:
  --release stable|dev   stable (default): newest full release
                         dev:              newest release, pre-releases included
  --target  user|system  user (default):   \$HOME (no root needed)
                         system:           /usr/local (uses sudo)
  --uninstall            remove the program and its downloaded updates, and ask
                         whether to remove your settings and themes too
  --remove-settings      with --uninstall: remove the settings without asking
  --yes, -y              skip the confirmation prompt. With --uninstall, the
                         settings are kept unless --remove-settings is there too
  --version              print this installer's version and exit
  --help, -h             this text

The operating system, the CPU architecture, and the matching release asset are
all detected, so there's nothing to pass for them.

EOF
}

##	Lowercase, the 3.2 way - \${x,,} is bash 4.
function fLower() { echo "$1" | tr '[:upper:]' '[:lower:]'; }


##	Network + hashing (curl preferred, wget accepted so minimal images work)

##	fGet <url> <outfile> - quiet fetch. Returns non-zero on any HTTP or
##	transport error rather than writing a "404: not found" page to the file.
function fGet() {
	local url="$1" out="$2"
	if [ "${dlTool}" = "curl" ]; then
		curl -fsSL "${httpsOnly_curl[@]}" -o "${out}" "${url}"
	else
		fWget "${out}" "${url}" -q
	fi
}

##	Https on the first request and on every redirect after it. Without this a
##	redirect can walk the download down to plain http, which is where the
##	checksum stops meaning anything.
httpsOnly_curl=(--proto '=https' --proto-redir '=https')
httpsOnly_wget=(--https-only)

##	wget's --https-only covers links in recursive mode only, so a redirect to plain
##	http would be followed. This takes each redirect by hand and refuses one that
##	isn't https. fWget <outfile|-> <url> [wget options...]
function fWget() {
	local out="$1" url="$2"; shift 2
	local hdrs hop loc rc
	hdrs="$(mktemp 2>/dev/null)" || return 1
	for hop in 1 2 3 4 5 6 7 8 9 10; do
		case "${url}" in https://*) ;; *) rm -f "${hdrs}"; return 1 ;; esac
		wget "${httpsOnly_wget[@]}" --max-redirect=0 -S -O "${out}" "$@" "${url}" 2>"${hdrs}"; rc=$?
		[ "${rc}" -ne 0 ] || { rm -f "${hdrs}"; return 0; }
		##	Without a Location line it's a real failure. Relative ones keep the host.
		loc="$(sed -n 's/^[[:space:]]*[Ll]ocation:[[:space:]]*//p' "${hdrs}" | tail -n 1 | tr -d '\r')"
		[ -n "${loc}" ] || { rm -f "${hdrs}"; return "${rc}"; }
		case "${loc}" in
			/*) url="$(printf '%s' "${url}" | sed -E 's|^(https://[^/]*).*|\1|')${loc}" ;;
			*)  url="${loc}" ;;
		esac
	done
	rm -f "${hdrs}"; return 1
}

##	The token goes in a file rather than on the command line, where 'ps' shows it
##	to every account on the box. Written 0600 inside a directory only we can read,
##	and removed by the EXIT trap.
##
##	Set up once, from fMain, before the first API call. fApi is always run in a
##	command substitution, so anything it set would stay in that subshell. That's
##	how this used to leave a folder of tokens behind per call.
authDir=""
authFile=""
function fAuthInit() {
	[ -n "${apiToken}" ] || return 0
	authDir="$(mktemp -d 2>/dev/null)" || return 1
	chmod 700 "${authDir}" 2>/dev/null
	authFile="${authDir}/auth"
	##	The 2 tools read their own config format, and only curl's takes
	##	quotes. wget's rc keeps everything after the '=' verbatim.
	if [ "${dlTool}" = "curl" ]; then
		( umask 077; printf 'header = "Authorization: Bearer %s"\n' "${apiToken}" >"${authFile}" )
	else
		( umask 077; printf 'header = Authorization: Bearer %s\n' "${apiToken}" >"${authFile}" )
	fi
}

##	fApi <url> - like fGet, to stdout, with the optional token. Only the API is rate-limited per IP. Release downloads aren't, so they stay anonymous.
function fApi() {
	local url="$1"
	if [ "${dlTool}" = "curl" ]; then
		if [ -n "${authFile}" ]; then
			curl -fsSL "${httpsOnly_curl[@]}" --config "${authFile}" "${url}"
		else
			curl -fsSL "${httpsOnly_curl[@]}" "${url}"
		fi
	else
		##	wget takes no header file, but it reads one out of a config file.
		if [ -n "${authFile}" ]; then
			WGETRC="${authFile}" fWget - "${url}" -q
		else
			fWget - "${url}" -q
		fi
	fi
}

##	Like fGet, but shows progress with curl, since the release binary is the only big download. wget's stderr is read for the redirects, so it shows none.
function fGetShown() {
	local url="$1" out="$2"
	if [ "${dlTool}" = "curl" ]; then
		curl -fSL "${httpsOnly_curl[@]}" --progress-bar -o "${out}" "${url}"
	else
		fWget "${out}" "${url}" -q
	fi
}

##	The release signing key, as one allowed_signers line. Empty until a key is
##	generated, which hasn't happened yet, and then the checksums file is only trusted
##	when it has a good signature by this key. That turns the check below from
##	"the download wasn't corrupted" into "this came from the author".
releaseSignPubkey=""
releaseSignIdentity="releases@slodworld2-music-player"
releaseSignNamespace="slodworld2-music-player-release"

##	Verify the checksums file against the pinned key. Every other file is listed
##	in the checksums, so this one signature vouches for the whole release.
function fVerifySignature() {
	local dir="$1" sums="$2" tag="$3"
	if [ -z "${releaseSignPubkey}" ]; then
		echo "Note: This release isn't signed, so the download is checked against its checksums only."
		return 0
	fi
	command -v ssh-keygen >/dev/null 2>&1 \
		|| fFail "ssh-keygen not found, and this release is signed" \
			"Install OpenSSH (openssh-client) and re-run."
	fGet "${dlBase}/${tag}/${sums}.sig" "${dir}/${sums}.sig" \
		|| fFail "release ${tag} has no signature (${sums}.sig)" \
			"This installer only accepts signed releases." \
			"Release page: https://github.com/${ownerRepo}/releases/tag/${tag}"
	printf '%s %s\n' "${releaseSignIdentity}" "${releaseSignPubkey}" > "${dir}/allowed_signers"
	ssh-keygen -Y verify -f "${dir}/allowed_signers" -I "${releaseSignIdentity}" \
		-n "${releaseSignNamespace}" -s "${dir}/${sums}.sig" < "${dir}/${sums}" >/dev/null 2>&1 \
		|| fFail "the release signature doesn't verify, so nothing was installed" \
			"The checksums file wasn't signed by the release key." \
			"Don't use this download, and report it."
	echo "Signature OK."
}

function fSha256() {
	if [ -n "${shaTool}" ]; then
		case "${shaTool}" in
			sha256sum) sha256sum "$1" | awk '{print $1}' ;;
			shasum)    shasum -a 256 "$1" | awk '{print $1}' ;;
			openssl)   openssl dgst -sha256 "$1" | awk '{print $NF}' ;;
		esac
	fi
}

##	fPickTag stable|dev - the highest version in a GitHub /releases body on stdin,
##	drafts skipped, and prereleases too for stable. GitHub lists by date, so a fix
##	to an older line can come first, and releases/latest is by date as well.
##	Semver order: a prerelease is below its release, and beta.10 is above beta.9.
##	No jq, and plain awk regexes, since old mawk has no [[:space:]].
function fPickTag() {
	tr ',' '\n' | awk -v want="$1" '
		function cmpId(a, b,  na, nb) {
			na = (a ~ /^[0-9]+$/); nb = (b ~ /^[0-9]+$/)
			if (na && nb) { a += 0; b += 0 }
			else if (na != nb) return na ? -1 : 1
			return a < b ? -1 : (a > b ? 1 : 0)
		}
		function cmpVer(x, y,  xp, yp, xc, yc, i, n, m, c) {
			sub(/^v/, "", x); sub(/\+.*/, "", x); sub(/^v/, "", y); sub(/\+.*/, "", y)
			xp = ""; yp = ""
			if (index(x, "-")) { xp = substr(x, index(x, "-") + 1); x = substr(x, 1, index(x, "-") - 1) }
			if (index(y, "-")) { yp = substr(y, index(y, "-") + 1); y = substr(y, 1, index(y, "-") - 1) }
			split(x, xc, "."); split(y, yc, ".")
			for (i = 1; i <= 3; i++) if ((c = cmpId(xc[i] + 0, yc[i] + 0)) != 0) return c
			if (xp == yp) return 0
			if (xp == "") return 1
			if (yp == "") return -1
			n = split(xp, xc, "."); m = split(yp, yc, ".")
			for (i = 1; i <= n && i <= m; i++) if ((c = cmpId(xc[i], yc[i])) != 0) return c
			return n < m ? -1 : (n > m ? 1 : 0)
		}
		/"tag_name"[ \t]*:/ { t = $0; sub(/^.*"tag_name"[ \t]*:[ \t]*"/, "", t); sub(/".*$/, "", t); tag[++count] = t; next }
		/"draft"[ \t]*:[ \t]*true/ { if (count) drop[count] = 1 }
		/"prerelease"[ \t]*:[ \t]*true/ { if (count && want == "stable") drop[count] = 1 }
		END {
			best = ""
			for (i = 1; i <= count; i++) if (!drop[i] && (best == "" || cmpVer(tag[i], best) > 0)) best = tag[i]
			if (best != "") print best
		}'
}

##	True when the deepest existing parent of $1 is writable by us.
function fCanWrite() {
	local dir="$1"
	while [ -n "${dir}" ] && [ "${dir}" != "/" ] && [ ! -e "${dir}" ]; do
		dir="$(dirname "${dir}")"
	done
	[ -w "${dir}" ]
}

##	Exec= is read twice, with the desktop-entry string rules first and the Exec
##	quoting rules on top. So a backslash in the path ends up as 4, a quote,
##	backtick or '$' gets 2 backslashes in front, and a literal '%' has to be
##	doubled or it reads as a field code. The whole value is quoted for spaces.
function fDesktopExec() {
	printf '%s' "$1" | sed -e 's/[\\"`$]/\\&/g' -e 's/\\/\\\\/g' -e 's/%/%%/g'
}

##	Scratch space. Global on purpose, because the EXIT trap fires after fMain has returned, so a local would be out of scope by then. `set -u` turns that into a failed exit status on an install that went fine.
tmpDir=""
function fCleanup() {
	fRemoveOwnTmp "${tmpDir}"
	fRemoveOwnTmp "${authDir}"
}

##	Only a folder mktemp -d made for this run: right in the temp folder, a real directory and not a link put in its place, and ours. Anything else stays.
function fRemoveOwnTmp() {
	local dir="$1" tmpRoot="${TMPDIR:-/tmp}"
	tmpRoot="${tmpRoot%/}"
	case "${dir}" in ""|[!/]*|*..*|*//*) return 0 ;; esac
	[ "${dir%/*}" = "${tmpRoot}" ] && [ -d "${dir}" ] && [ ! -L "${dir}" ] && [ -O "${dir}" ] || return 0
	rm -rf -- "${dir}"
}

##	Returns 0 for yes, 1 for no, 2 when it couldn't ask. The terminal comes first because the `curl ... | bash` form leaves the script itself on stdin, and reading the answer from there would eat the script. The fallback to stdin keeps a piped `echo y | ...` working.
function fConfirm() {
	local answer=""
	printf "%s [y/N]: " "$1"
	if { : </dev/tty; } 2>/dev/null; then
		read -r answer </dev/tty || { echo; return 2; }
	else
		read -r answer || { echo; return 2; }
	fi
	case "${answer}" in y|Y|yes|Yes|YES) return 0 ;; *) return 1 ;; esac
}

##	Where the program, its launcher, and its icon go. Reads fMain's target and osToken, and fills in the caller's destDir, destFile, appDir, iconDir, iconFile, and sudoCmd.
function fPlaces() {
	if [ "${target}" = "user" ]; then
		destDir="${HOME}/.local/bin"
		appDir="${HOME}/.local/share/applications"
	else
		destDir="/usr/local/bin"
		appDir="/usr/local/share/applications"
		if [ "$(id -u)" != "0" ]; then
			command -v sudo >/dev/null 2>&1 \
				|| fFail "a system install needs root, and sudo isn't installed" \
					"Re-run as root, or use --target user for the copy under \$HOME instead."
			sudoCmd="sudo"
		fi
	fi
	[ "${osToken}" = "linux" ] && [ "${desktopEntry}" = "1" ] || appDir=""
	destFile="${destDir}/${exeName}"
	##	Artwork goes in the pixmaps dir beside the launcher, where the packaged builds put it too, so both installs look the same in a menu.
	if [ -n "${appDir}" ] && [ -n "${iconUrl}" ]; then
		if [ "${target}" = "user" ]; then iconDir="${HOME}/.local/share/pixmaps"
		else iconDir="/usr/local/share/pixmaps"; fi
		iconFile="${iconDir}/${exeName}.png"
	fi
}

##	Uninstall

function fThere() { [ -e "$1" ] || [ -L "$1" ]; }

##	A copy of ours that's running. The names in the process list are cut at 15 characters. Without pgrep there's no telling, and it goes on.
function fRunning() {
	command -v pgrep >/dev/null 2>&1 || return 1
	pgrep -u "$(id -u)" "^$(printf '%.15s' "${exeName}")" >/dev/null 2>&1
}

##	fRemove <path> [sudo] - one file, or a link but never what it points to.
function fRemove() {
	fThere "$1" || return 0
	if ${2:-} rm -f -- "$1"; then echo "Removed ${1}"
	else echo "Error: couldn't remove ${1}" >&2; removeFailed=1; fi
}

##	Whether the folder can be listed and entered. It's tried rather than read from the mode, since macOS can refuse a folder the mode allows.
function fReadable() { [ -x "$1" ] && ls -A "$1" >/dev/null 2>&1; }

##	fRemoveNamed <folder> <regex> - the files in it whose whole names match, then the folder if that empties it. A link in the folder's place goes on its own, with nothing behind it touched. Nothing here is recursive.
function fRemoveNamed() {
	local dir="$1" names="^($2)\$"
	fThere "${dir}" || return 0
	if [ -L "${dir}" ]; then fRemove "${dir}"; return 0; fi
	if [ ! -d "${dir}" ]; then echo "Left ${dir}, which isn't a folder"; return 0; fi
	fRemoveMatching "${dir}" "${names}" 1 || return 0
	if rmdir -- "${dir}" 2>/dev/null; then echo "Removed ${dir}"
	elif [ -n "$(ls -A "${dir}" 2>/dev/null)" ]; then echo "Left ${dir}, which isn't empty"
	else echo "Error: couldn't remove ${dir}" >&2; removeFailed=1; fi
}

##	fRemoveMatching <folder> <regex> [1 to name what stays] - fails if the folder can't be read.
function fRemoveMatching() {
	local dir="$1" names="$2" file
	if [ -d "${dir}" ] && ! fReadable "${dir}"; then echo "Error: couldn't read ${dir}, so it's left as it is" >&2; removeFailed=1; return 1; fi
	for file in "${dir}"/* "${dir}"/.[!.]* "${dir}"/..?*; do
		fThere "${file}" || continue
		if [[ "${file##*/}" =~ ${names} ]] && { [ -L "${file}" ] || [ ! -d "${file}" ]; }; then fRemove "${file}"
		elif [ -n "${3:-}" ]; then echo "Left ${file}, which isn't the player's"; fi
	done
}

##	The settings folder has something of the player's in it, or can't be read to tell.
function fHasSettings() {
	local file folder names="^(${settingsFiles})\$"
	if [ -d "${settingsDir}" ] && ! fReadable "${settingsDir}"; then return 0; fi
	for file in "${settingsDir}"/*; do
		if fThere "${file}" && [[ "${file##*/}" =~ ${names} ]]; then return 0; fi
	done
	for folder in "${settingsFolders[@]}"; do
		if fThere "${settingsDir}/${folder%%|*}"; then return 0; fi
	done
	return 1
}

function fUninstall() {
	##	Under sudo, HOME may be root's or the user's, so it could miss the settings or take the wrong ones.
	if [ "$(id -u)" = "0" ] && [ -n "${SUDO_USER:-}" ] && [ "${SUDO_USER}" != "root" ]; then
		fFail "the uninstall can't run under sudo" \
			"Run it as yourself, so it finds your own settings." \
			"With --target system it asks for sudo itself."
	fi
	case "${HOME:-}" in /*) ;; *) fFail "HOME isn't set to a full path, so nothing was removed" ;; esac

	local destDir="" destFile="" appDir="" iconDir="" iconFile="" sudoCmd=""
	fPlaces

	##	As the program finds them. An XDG folder that isn't a full path doesn't count.
	local settingsDir="${!settingsDirVar:-}" updateDir
	if [ "${osToken}" = "macos" ]; then
		[ -n "${settingsDir}" ] || settingsDir="${HOME}/Library/Application Support/${settingsDirName}"
		updateDir="${HOME}/Library/Caches/${updateDirName}"
	else
		if [ -z "${settingsDir}" ]; then
			case "${XDG_CONFIG_HOME:-}" in /*) settingsDir="${XDG_CONFIG_HOME}/${settingsDirName}" ;; *) settingsDir="${HOME}/.config/${settingsDirName}" ;; esac
		fi
		case "${XDG_CACHE_HOME:-}" in /*) updateDir="${XDG_CACHE_HOME}/${updateDirName}" ;; *) updateDir="${HOME}/.cache/${updateDirName}" ;; esac
	fi
	case "${settingsDir}" in /*) ;; *) fFail "${settingsDirVar} isn't a full path, so nothing was removed" "It's '${settingsDir}'." ;; esac

	if fRunning; then
		fFail "${appName} is running, so nothing was removed" "Quit it, then run this again."
	fi

	local file found=0 hasSettings=0 other=""
	if fHasSettings; then hasSettings=1; fi
	echo "This removes:"
	for file in "${destFile}" ${appDir:+"${appDir}/${exeName}.desktop"} ${iconFile:+"${iconFile}"} "${updateDir}"; do
		if fThere "${file}"; then echo "  ${file}"; found=1; fi
	done
	[ "${found}" = "1" ] || echo "  Nothing. ${destFile} and ${updateDir} aren't there."
	if [ "${hasSettings}" = "1" ]; then
		if [ "${removeSettings}" = "1" ]; then echo "  The settings and themes in ${settingsDir}"
		elif [ "${assumeYes}" = "1" ]; then echo "The settings and themes in ${settingsDir} are kept."
		else echo "It asks about the settings and themes in ${settingsDir} next."; fi
	fi
	[ -z "${sudoCmd}" ] || echo "The program, its launcher, and its icon are removed under sudo."
	echo

	##	A copy from somewhere else, such as a .deb or a build, isn't this script's to remove.
	other="$(command -v "${exeName}" 2>/dev/null)" || other=""
	case "${other}" in
		"${destFile}"|"") ;;
		*) echo "Note: There's another copy at ${other}. This doesn't remove it. Use the package manager if it came from a package, or --target if this script installed it."; echo ;;
	esac
	if [ "${found}${hasSettings}" = "00" ]; then echo "There's nothing to do."; echo; return 0; fi

	local answered=0
	if [ "${assumeYes}" != "1" ]; then
		fConfirm "Proceed?" || answered=$?
		if [ "${answered}" = "2" ]; then
			fFail "there is no terminal here to ask for confirmation" \
				"Re-run with --yes to uninstall without being asked."
		fi
		if [ "${answered}" != "0" ]; then echo "Canceled, and nothing was changed."; echo; return 0; fi
		##	No answer is a no.
		if [ "${hasSettings}" = "1" ] && [ "${removeSettings}" != "1" ] && fConfirm "Remove your settings and themes too?"; then removeSettings=1; fi
		echo
	fi

	local removeFailed=0 folder
	fRemove "${destFile}" "${sudoCmd}"
	if [ -n "${appDir}" ] && fThere "${appDir}/${exeName}.desktop"; then
		fRemove "${appDir}/${exeName}.desktop" "${sudoCmd}"
		if [ -n "${desktopMimeTypes}" ] && command -v update-desktop-database >/dev/null 2>&1; then
			${sudoCmd} update-desktop-database -q "${appDir}" 2>/dev/null || true
		fi
	fi
	[ -z "${iconFile}" ] || fRemove "${iconFile}" "${sudoCmd}"
	##	The user's own, so never under sudo.
	fRemoveNamed "${updateDir}" "${updateFiles}"
	if [ "${hasSettings}" = "1" ] && [ "${removeSettings}" = "1" ]; then
		for folder in "${settingsFolders[@]}"; do fRemoveNamed "${settingsDir}/${folder%%|*}" "${folder#*|}"; done
		fRemoveMatching "${settingsDir}" "^(${settingsFiles})\$" || true
	elif [ "${hasSettings}" = "1" ]; then
		echo "Kept the settings and themes in ${settingsDir}"
	fi
	echo
	if [ "${removeFailed}" = "1" ]; then fFail "some of it couldn't be removed" "The lines above say what's left."; fi
	echo "Uninstalled ${appName}."
	echo
}


function fMain() {

	echo

	##	An unsupported platform only fails after --help and --version have had their turn.
	local osName osToken="" archToken="" exeExt="" osProblem=""
	osName="$(uname -s 2>/dev/null || echo unknown)"
	case "$(fLower "${osName}")" in
		linux)                       osToken="linux" ;;
		darwin)                      osToken="macos" ;;
		freebsd)                     osToken="freebsd" ;;
		openbsd)                     osToken="openbsd" ;;
		netbsd)                      osToken="netbsd" ;;
		dragonfly)                   osToken="dragonfly" ;;
		mingw*|msys*|cygwin*)        osToken="windows"; exeExt=".exe" ;;
		*)                           osProblem="unrecognized operating system: ${osName}" ;;
	esac
	case "$(fLower "$(uname -m 2>/dev/null || echo unknown)")" in
		x86_64|amd64|x64)            archToken="x86_64" ;;
		aarch64|arm64)               archToken="arm64" ;;
		i386|i486|i586|i686)         osProblem="32-bit x86 isn't supported" ;;
		arm*)                        osProblem="32-bit ARM isn't supported" ;;
		*)                           osProblem="unrecognized CPU architecture: $(uname -m 2>/dev/null)" ;;
	esac

	##	Parse arguments
	local release="stable" target="user" assumeYes=0 uninstall=0 removeSettings=0
	while [ "$#" -gt 0 ]; do case "$1" in
		--release)   [ "$#" -ge 2 ] || fFail "--release needs a value: stable or dev"; release="$2"; shift 2 ;;
		--release=*) release="${1#*=}"; shift ;;
		--target)    [ "$#" -ge 2 ] || fFail "--target needs a value: user or system"; target="$2"; shift 2 ;;
		--target=*)  target="${1#*=}"; shift ;;
		--uninstall) uninstall=1; shift ;;
		--remove-settings) removeSettings=1; shift ;;
		--yes|-y)    assumeYes=1; shift ;;
		--version)   echo "${appName} installer ${installerVersion}"; echo; exit 0 ;;
		-h|--help)   fHelp; exit 0 ;;
		*)           fFail "unknown option: $1" "Run with --help to see the options." ;;
	esac; done
	case "${release}" in stable|dev) : ;; *) fFail "--release must be stable or dev (got '${release}')" ;; esac
	case "${target}" in user|system) : ;; *) fFail "--target must be user or system (got '${target}')" ;; esac

	[ "${removeSettings}" = "0" ] || [ "${uninstall}" = "1" ] || fFail "--remove-settings only goes with --uninstall"
	if [ "${uninstall}" = "1" ] && [ "${osToken}" != "windows" ]; then fUninstall; return 0; fi

	[ -z "${osProblem}" ] || fFail "${osProblem}" \
		"No ${appName} build is published for this platform." \
		"Releases: https://github.com/${ownerRepo}/releases"
	if [ "${osToken}" = "windows" ]; then
		fFail "this is the Windows shell environment (${osName})" \
			"Use the PowerShell installer instead, which also sets up the Start Menu entry and PATH:" \
			"  irm ${rawBase}/install.ps1 | iex"
	fi

	##	Tools. Only one of curl and wget is needed. A hash tool is required,
	##	since an unverified binary must never be installed.
	local dlTool="" shaTool=""
	if command -v curl >/dev/null 2>&1; then dlTool="curl"
	elif command -v wget >/dev/null 2>&1; then dlTool="wget"
	else fFail "neither curl nor wget is installed" "Install one of them and re-run, for example with: sudo apt install curl"
	fi
	if command -v sha256sum >/dev/null 2>&1; then shaTool="sha256sum"
	elif command -v shasum >/dev/null 2>&1; then shaTool="shasum"
	elif command -v openssl >/dev/null 2>&1; then shaTool="openssl"
	else fFail "none of sha256sum, shasum, or openssl is installed" "The download can't be verified without one, so nothing will be installed."
	fi

	##	An API token is optional, and only raises the unauthenticated rate limit.
	local apiToken="${GITHUB_TOKEN:-}"

	##	From here on there is something to clean up. A signal is turned into an
	##	ordinary exit so the EXIT trap gets its turn; bash skips it otherwise.
	trap fCleanup EXIT
	trap 'exit 130' HUP INT TERM
	fAuthInit || fFail "couldn't create a temporary directory"

	##	Resolve the release tag. One listing covers both kinds. Stable falls back
	##	to the newest of any kind, which is also what lets a project with only
	##	betas be installed.
	echo "Looking up the newest ${release} release of ${appName} ..."
	local tag="" apiBody=""
	apiBody="$(fApi "${apiBase}/releases?per_page=100" 2>/dev/null)" || apiBody=""
	tag="$(echo "${apiBody}" | fPickTag "${release}")"
	if [ -z "${tag}" ] && [ "${release}" = "stable" ]; then
		tag="$(echo "${apiBody}" | fPickTag dev)"
		if [ -n "${tag}" ]; then
			echo "No full release has been published yet, so the newest pre-release is used instead."
			release="dev"
		fi
	fi
	if [ -z "${tag}" ]; then
		case "${apiBody}" in
			*"rate limit"*) fFail "GitHub's API rate limit is exhausted for this IP" \
				"Wait an hour, or set GITHUB_TOKEN to a personal access token and re-run." ;;
			*) fFail "couldn't find a release at github.com/${ownerRepo}" \
				"Either none is published yet, or github.com can't be reached from here." \
				"Check the network connection or HTTPS_PROXY." ;;
		esac
	fi
	local version="${tag#v}"

	##	Work out the asset name for this platform
	local asset sums
	asset="${assetPattern}"
	##	'|' as the delimiter, so a value with a '/' in it can't break the script.
	asset="$(echo "${asset}" | sed -e "s|{exe}|${exeName}|g" -e "s|{version}|${version}|g" \
		-e "s|{os}|${osToken}|g" -e "s|{arch}|${archToken}|g" -e "s|{ext}|${exeExt}|g")"
	sums="$(echo "${sumsPattern}" | sed -e "s|{exe}|${exeName}|g" -e "s|{version}|${version}|g")"

	##	Pull the checksums first. The file is small, it lists the platforms this
	##	release has, and its hash lets an install that's already current finish
	##	without downloading the binary.
	tmpDir="$(mktemp -d 2>/dev/null)" || fFail "couldn't create a temporary directory"
	fGet "${dlBase}/${tag}/${sums}" "${tmpDir}/${sums}" 2>/dev/null \
		|| fFail "release ${tag} has no checksums file (${sums})" \
			"Nothing can be verified without it, so nothing will be installed." \
			"Release page: https://github.com/${ownerRepo}/releases/tag/${tag}"

	fVerifySignature "${tmpDir}" "${sums}" "${tag}"

	local wantSha
	wantSha="$(awk -v want="${asset}" '{ name = $2; sub(/^\*/, "", name); if (name == want) { print $1; exit } }' "${tmpDir}/${sums}")"
	if [ -z "${wantSha}" ]; then
		echo >&2
		echo "Error: release ${tag} has no build for ${osToken}-${archToken}." >&2
		echo "  Expected asset: ${asset}" >&2
		echo "  What it does have:" >&2
		awk '{ name = $2; sub(/^\*/, "", name); print "    " name }' "${tmpDir}/${sums}" >&2
		echo >&2
		exit 1
	fi

	local destDir="" destFile="" appDir="" iconDir="" iconFile="" sudoCmd=""
	fPlaces

	##	If it's already current, say so and stop, with no prompt or download.
	if [ -f "${destFile}" ] && [ "$(fSha256 "${destFile}")" = "${wantSha}" ]; then
		echo
		echo "Already up to date: ${destFile} is ${tag}, so there's nothing to do."
		echo
		exit 0
	fi

	##	Catch a permission problem now, rather than after a 10MB download.
	if [ -z "${sudoCmd}" ] && ! fCanWrite "${destDir}"; then
		if [ "${target}" = "user" ]; then
			fFail "no permission to write to ${destDir}" \
				"Check who owns it: ls -ld ${destDir}"
		else
			fFail "no permission to write to ${destDir}" \
				"Re-run under sudo, or use --target user to install under \$HOME instead."
		fi
	fi

	##	The plan
	echo
	echo "Plan:"
	echo "  Program:  ${appName} ${tag} (${release})"
	echo "  Platform: ${osToken}-${archToken}"
	echo "  Download: ${dlBase}/${tag}/${asset}"
	echo "  Verify:   sha256 against ${sums}"
	echo "  Install:  ${destFile}"
	[ -z "${appDir}" ] || echo "  Launcher: ${appDir}/${exeName}.desktop"
	[ -z "${iconFile}" ] || echo "  Icon:     ${iconFile}"
	[ -z "${sudoCmd}" ] || echo "  Elevation: the install steps run under sudo"
	echo
	if [ "${assumeYes}" != "1" ]; then
		local answered=0
		fConfirm "Proceed?" || answered=$?
		if [ "${answered}" = "2" ]; then
			fFail "there is no terminal here to ask for confirmation" \
				"Re-run with --yes to install without being asked."
		fi
		if [ "${answered}" != "0" ]; then
			echo "Canceled, and nothing was changed."; echo; exit 0
		fi
		echo
	fi

	##	Download + verify
	echo "Downloading ${asset} ..."
	fGetShown "${dlBase}/${tag}/${asset}" "${tmpDir}/${asset}" \
		|| fFail "download failed" \
			"The release lists this asset, so this is probably a network problem." \
			"URL: ${dlBase}/${tag}/${asset}"
	local haveSha; haveSha="$(fSha256 "${tmpDir}/${asset}")"
	if [ "${haveSha}" != "${wantSha}" ]; then
		fFail "checksum mismatch, so nothing was installed" \
			"expected ${wantSha}" \
			"got      ${haveSha}" \
			"The download was corrupted or tampered with. Try again, and report it if it happens again."
	fi
	echo "Checksum OK."

	##	Install. Copy beside the target and rename into place, because a rename is
	##	atomic and it replaces a binary that's running. A straight copy over one
	##	fails with ETXTBSY.
	echo
	echo "Installing ..."
	local staged="${destDir}/.${exeName}.new.$$"
	${sudoCmd} mkdir -p "${destDir}" || fFail "couldn't create ${destDir}"
	${sudoCmd} cp "${tmpDir}/${asset}" "${staged}" || fFail "couldn't write to ${destDir}"
	${sudoCmd} chmod 0755 "${staged}"
	${sudoCmd} mv -f "${staged}" "${destFile}" || {
		${sudoCmd} rm -f "${staged}"
		fFail "couldn't replace ${destFile}"
	}

	##	Desktop launcher. The icon goes first, so the entry can name the file it
	##	got. A fetch that fails leaves the stock name in place.
	if [ -n "${iconFile}" ]; then
		if fGet "${iconUrl}" "${tmpDir}/${exeName}.png" 2>/dev/null \
			&& ${sudoCmd} mkdir -p "${iconDir}" 2>/dev/null \
			&& ${sudoCmd} cp "${tmpDir}/${exeName}.png" "${iconFile}" 2>/dev/null; then
			${sudoCmd} chmod 0644 "${iconFile}"
			desktopIcon="${iconFile}"
		else
			echo "Note: The icon couldn't be installed, so the launcher uses a stock one."
		fi
	fi
	if [ -n "${appDir}" ]; then
		{
			echo "[Desktop Entry]"
			echo "Type=Application"
			echo "Name=${appName}"
			echo "GenericName=${desktopGenericName}"
			echo "Comment=${appComment}"
			if [ -n "${desktopMimeTypes}" ]; then echo "Exec=\"$(fDesktopExec "${destFile}")\" %F"
			else echo "Exec=\"$(fDesktopExec "${destFile}")\""; fi
			echo "Icon=${desktopIcon}"
			echo "Terminal=false"
			echo "Categories=${desktopCategories}"
			echo "Keywords=${desktopKeywords}"
			echo "StartupNotify=true"
			[ -z "${desktopMimeTypes}" ] || echo "MimeType=${desktopMimeTypes}"
		} > "${tmpDir}/${exeName}.desktop"
		if ${sudoCmd} mkdir -p "${appDir}" 2>/dev/null \
			&& ${sudoCmd} cp "${tmpDir}/${exeName}.desktop" "${appDir}/${exeName}.desktop" 2>/dev/null; then
			${sudoCmd} chmod 0644 "${appDir}/${exeName}.desktop"
			## File managers find a launcher's types through this folder's cache.
			if [ -n "${desktopMimeTypes}" ] && command -v update-desktop-database >/dev/null 2>&1; then
				${sudoCmd} update-desktop-database -q "${appDir}" 2>/dev/null || true
			fi
		else
			echo "Note: The desktop launcher couldn't be written to ${appDir}, but the program itself was installed."
		fi
	fi

	echo "Installed ${appName} ${tag} to ${destFile}"
	case ":${PATH}:" in
		*":${destDir}:"*) : ;;
		*)
			echo
			echo "Note: ${destDir} isn't on your PATH, so '${exeName}' won't be found by name yet."
			echo "  Add it with:  echo 'export PATH=\"${destDir}:\$PATH\"' >> ~/.profile"
			echo "  Until then, run it in full:  ${destFile}"
			;;
	esac
	echo
}


##	Script entry point
set -u -e -E -o pipefail
shopt -s inherit_errexit 2>/dev/null || true
if [ "${BASH_SOURCE[0]:-}" = "${0}" ] || [ -z "${BASH_SOURCE[0]:-}" ]; then
	##	"$@" with no arguments is an unbound-variable error under `set -u` on
	##	bash 3.2 (the macOS system bash), so it's only passed when there is one.
	if [ "$#" -gt 0 ]; then fMain "$@"; else fMain; fi
fi
