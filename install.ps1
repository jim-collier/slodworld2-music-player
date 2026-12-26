#!/usr/bin/env pwsh

##	- Purpose: One-liner installer for a single-binary GitHub release. Detects the
##	  OS and CPU, works out which release asset that is, verifies its sha256
##	  against the release's checksums file, and installs it. Idempotent: states
##	  its plan, asks before touching anything, and does nothing when the
##	  installed binary is already current.
##	- Reusable: everything project-specific is in the settings block below.
##	- Runs on Windows PowerShell 5.1, and on PowerShell 7+ (pwsh) on Windows,
##	  Linux and macOS.
##	- Syntax:
##	  irm https://raw.githubusercontent.com/jim-collier/slodworld2-music-player/main/install.ps1 | iex
##	  or, to pass options:
##	  & ([scriptblock]::Create((irm 'https://raw.githubusercontent.com/jim-collier/slodworld2-music-player/main/install.ps1'))) -Release dev
##	- Options: -Release stable|dev, -Target user|system, -Uninstall, -RemoveSettings, -Yes, -Version, -Help. The OS, the CPU architecture, and the asset name are all detected.
##	- History:
##	  - 20260723 JC: Created.
##	  - 20260806 JC: Made project-agnostic; dropped -Arch for autodetection;
##	                 added -Version; runs on Windows PowerShell 5.1 as well as 7+;
##	                 permission and lock failures now explain themselves.
##	  - 20260807 JC: Safe to run from `irm | iex`, where the text executes in the
##	                 caller's own shell: no `exit` (it would close their window),
##	                 no $script: scope (absent in a script block), and StrictMode
##	                 plus the preference variables scoped to the run.
##	  - 20260917 JC: The signature check feeds ssh-keygen the checksums file's own
##	                 bytes on Linux and macOS, where Start-Process rewrote it.
##	  - 20261031 JC: Removes only its own temp folder.
##	  - 20261130 JC: Brought over for the music player. Picks the release by
##	                 version rather than by date.
##	  - 20261202 JC: On Windows, also installs the console launcher as <exe>.com
##	                 when the release has one.
##	  - 20261208 JC: desktopMimeTypes, so the Linux launcher opens the files
##	                 a file manager hands it.
##	  - 20261215 JC: No console launcher. On Windows, removes the <exe>.com
##	                 an earlier version installed.
##	  - 20261222 JC: -Uninstall, which also removes the update folder, and the settings and themes on a yes.

##	Copyright (C) 2026 Jim Collier
##	Licensed under The MIT License (MIT). Full text at:
##		https://mit-license.org/
##	SPDX-License-Identifier: MIT

[CmdletBinding()]
param(
	[ValidateSet('stable', 'dev')] [string]$Release = 'stable',
	[ValidateSet('user', 'system')] [string]$Target = 'user',
	[switch]$Uninstall,
	[switch]$RemoveSettings,
	[switch]$Yes,
	[switch]$Help,
	[switch]$Version
)


##	===================  Per-project settings - edit only these  ==================

$installerVersion = '1.5.0'
$ownerRepo        = 'jim-collier/slodworld2-music-player'
$appName          = 'SlodWorld2 Music Player'
$exeName          = 'slodworld2-music-player'
$appComment       = 'Plays the music from SlodWorld II, composed while it plays'

##	Release asset names. {exe} {version} {os} {arch} {ext} are substituted; {ext}
##	is ".exe" on Windows and empty elsewhere. {os} is windows/linux/macos, {arch}
##	is x86_64/arm64. Match what the release publishes.
$assetPattern     = '{exe}-{version}-{os}-{arch}{ext}'
## One checksums file lists every asset in the release, so there's no substitution here.
$sumsPattern      = 'SHA256SUMS'
##	Windows Start Menu shortcut, and Linux freedesktop launcher. 0 for a non-GUI
##	program (the binary is still installed and still put on PATH).
$menuEntry        = 1
$desktopGenericName = 'Music Player'
## Windows reads the shortcut icon from the exe's own resource, so these only
## matter on Linux. desktopIconFile names artwork in the repo, fetched from its
## main beside the launcher. A failed fetch leaves the stock name, since an icon
## is never worth failing an install over. Empty to skip.
$desktopIcon      = 'multimedia-audio-player'
$desktopIconFile  = 'assets/logo.png'
$desktopCategories = 'AudioVideo;Audio;Player;'
$desktopKeywords  = 'music;player;orchestra;generative;'
## MIME types the program opens, so a file manager offers it for them, and the
## launcher passes it the files. Empty for none.
$desktopMimeTypes = 'audio/aac;audio/x-aac;audio/x-aiff;audio/aiff;audio/flac;audio/x-flac;audio/mp4;audio/x-m4a;audio/mpeg;audio/mp3;audio/ogg;audio/x-vorbis+ogg;audio/vnd.wave;audio/wav;audio/x-wav;audio/midi;audio/x-midi;'

##	What -Uninstall removes of the user's own files. The game shares the settings folder, so everything goes by name. These are regexes for whole names, and each folder in the settings folder has its own. They match what the program's own --remove-files takes, in core/src/leave.rs.
$settingsDirVar   = 'SLODWORLD2_CONFIG_DIR'
$settingsDirName  = 'slodworld'
$updateDirName    = 'slodworld2-music-player'
$updateFiles      = 'slodworld2-music-player[-_].*|update\.log(\.old)?'
$settingsFiles    = 'player\.shcl(\.new|\.[0-9]+-[0-9]+\.new)?|player-update-check\.txt(\.[0-9]+-[0-9]+\.new)?|player-resume\.txt|player\.lock'
$settingsFolders  = @(
	@('player-open', '.*\.(part|open)'),
	@('player-themes', '.*\.[Ss][Hh][Cc][Ll]')
)

##	========================  End per-project settings  ==========================

$apiBase = "https://api.github.com/repos/$ownerRepo"
$dlBase  = "https://github.com/$ownerRepo/releases/download"
$rawBase = "https://raw.githubusercontent.com/$ownerRepo/main"

##	`exit` is only safe when this runs as its own process. The one-liner runs
##	the downloaded text in the user's shell, where an `exit` closes their window
##	instead of ending the install. So failures are thrown as an exception, and
##	only a real script file turns that into an exit code.
$runningAsScriptFile = -not [string]::IsNullOrEmpty($MyInvocation.MyCommand.Path)

##	PowerShell 5.0 and older don't have Get-FileHash, so a download can't be verified.
if ($PSVersionTable.PSVersion.Major -lt 5) {
	Write-Host "Error: this installer needs PowerShell 5.1 or newer, and this is $($PSVersionTable.PSVersion)." -ForegroundColor Red
	Write-Host '  Install PowerShell 7: https://aka.ms/powershell'
	Write-Host ''
	if ($runningAsScriptFile) { exit 1 }
	return
}

##	Nothing here sets StrictMode or a preference variable. Under `irm ... | iex`
##	this text runs in the user's own shell, so a change at this level would
##	outlive the install and change their session. The entry point at the bottom
##	sets all of it inside a script block, which scopes it to the run. Nothing
##	needs restoring, because assigning a preference from a child scope only makes
##	a local copy anyway, so "save it and put it back" doesn't work here.


##	Output helpers

##	The release signing key, as one allowed_signers line. Empty until a key is
##	generated, which hasn't happened yet, and then the checksums file is only trusted
##	when it has a good signature by this key. That turns the check below from
##	"the download wasn't corrupted" into "this came from the author".
$ReleaseSignPubkey    = ''
$ReleaseSignIdentity  = 'releases@slodworld2-music-player'
$ReleaseSignNamespace = 'slodworld2-music-player-release'

##	Verify the checksums file against the pinned key. Every other file is listed
##	in the checksums, so this one signature vouches for the whole release.
##	ssh-keygen comes with Windows 10 1803 and later.
function fVerifySignature {
	param(
		[Parameter(Mandatory)][string]$Dir,
		[Parameter(Mandatory)][string]$Sums,
		[Parameter(Mandatory)][string]$Tag
	)

	if (-not $ReleaseSignPubkey) {
		Write-Host 'Note: This release isn''t signed, so the download is checked against its checksums only.'
		return
	}
	$sshKeygen = Get-Command ssh-keygen -ErrorAction SilentlyContinue
	if (-not $sshKeygen) {
		fFail 'ssh-keygen not found, and this release is signed' @(
			'Add the OpenSSH client (Settings > Apps > Optional features) and re-run.'
		)
	}
	$sigPath = Join-Path $Dir "$Sums.sig"
	try { Invoke-WebRequest -Uri "$dlBase/$Tag/$Sums.sig" -OutFile $sigPath @webArgs }
	catch {
		fFail "release $Tag has no signature ($Sums.sig)" @(
			'This installer only accepts signed releases.',
			"Release page: https://github.com/$ownerRepo/releases/tag/$Tag"
		)
	}
	$signers = Join-Path $Dir 'allowed_signers'
	Set-Content -LiteralPath $signers -Value "$ReleaseSignIdentity $ReleaseSignPubkey" -Encoding ascii
	$sumsPath = Join-Path $Dir $Sums
	##	The message goes in on stdin and has to be the file's own bytes, and how
	##	that's done differs by platform. On Windows, Start-Process gives the file
	##	itself to the child as its stdin. That's also the only way Windows OpenSSH
	##	reads it reliably, since a pipe that was written and closed before it
	##	started never reads as ended there. Elsewhere Start-Process copies the file
	##	as text and adds its own newline, so the bytes are piped by hand. Every argument is quoted because the string is passed
	##	as-is, and 5.1 has no ArgumentList.
	$verifyArgs = '-Y verify -f "{0}" -I {1} -n {2} -s "{3}"' -f `
		$signers, $ReleaseSignIdentity, $ReleaseSignNamespace, $sigPath
	if ($onWindows) {
		$out = Join-Path $Dir 'verify.out'
		$err = Join-Path $Dir 'verify.err'
		$proc = Start-Process -FilePath $sshKeygen.Source -ArgumentList $verifyArgs -NoNewWindow -Wait -PassThru `
			-RedirectStandardInput $sumsPath -RedirectStandardOutput $out -RedirectStandardError $err
	} else {
		$psi = New-Object System.Diagnostics.ProcessStartInfo
		$psi.FileName  = $sshKeygen.Source
		$psi.Arguments = $verifyArgs
		$psi.UseShellExecute        = $false
		$psi.CreateNoWindow         = $true
		$psi.RedirectStandardInput  = $true
		$psi.RedirectStandardOutput = $true
		$psi.RedirectStandardError  = $true
		$proc = [System.Diagnostics.Process]::Start($psi)
		$message = [System.IO.File]::ReadAllBytes($sumsPath)
		$proc.StandardInput.BaseStream.Write($message, 0, $message.Length)
		$proc.StandardInput.Close()
		$null = $proc.StandardOutput.ReadToEnd()
		$null = $proc.StandardError.ReadToEnd()
		$proc.WaitForExit()
	}
	if ($proc.ExitCode -ne 0) {
		fFail 'the release signature doesn''t verify, so nothing was installed' @(
			'The checksums file wasn''t signed by the release key.',
			'Don''t use this download, and report it.'
		)
	}
	Write-Host 'Signature OK.'
}

##	fFail <message> [hint ...] - one error line, then any hints, then abort.
function fFail {
	param([string]$Message, [string[]]$Hints = @())
	Write-Host ''
	Write-Host "Error: $Message" -ForegroundColor Red
	foreach ($hint in $Hints) { Write-Host "  $hint" }
	Write-Host ''
	##	No message, since fFail already printed everything.
	throw (New-Object System.OperationCanceledException 'installer-abort')
}

function fHelp {
	Write-Host ''
	Write-Host "$appName installer $installerVersion"
	Write-Host ''
	Write-Host "This installer downloads the newest $appName release from GitHub, checks"
	Write-Host 'its sha256, and installs it. It prints what it''s about to do and asks first,'
	Write-Host 'and it doesn''t do anything when the installed copy is already current.'
	Write-Host ''
	Write-Host 'Usage:'
	Write-Host "  & ([scriptblock]::Create((irm '$rawBase/install.ps1'))) [options]"
	Write-Host ''
	Write-Host 'Options:'
	Write-Host '  -Release stable|dev   stable (default): newest full release'
	Write-Host '                        dev:              newest release, pre-releases included'
	Write-Host '  -Target  user|system  user (default):   just for you, no elevation needed'
	Write-Host '                        system:           for everyone (needs admin / root)'
	Write-Host '  -Uninstall            remove the program and its downloaded updates, and ask'
	Write-Host '                        whether to remove your settings and themes too'
	Write-Host '  -RemoveSettings       with -Uninstall: remove the settings without asking'
	Write-Host '  -Yes                  skip the confirmation prompt. With -Uninstall, the settings'
	Write-Host '                        are kept unless -RemoveSettings is there too'
	Write-Host '  -Version              print this installer''s version and exit'
	Write-Host '  -Help                 this text'
	Write-Host ''
	Write-Host 'The operating system, the CPU architecture, and the matching release asset are'
	Write-Host 'all detected, so there''s nothing to pass for them.'
	Write-Host ''
}

##	The innermost message in an exception chain is the useful one. The outer one
##	is usually "Exception calling ...".
function fInnerMessage {
	param($ErrorRecord)
	$ex = $ErrorRecord.Exception
	while ($ex.InnerException) { $ex = $ex.InnerException }
	return $ex.Message
}

##	Turns a filesystem failure into advice. Access denied and file in use are the
##	2 that happen, and they need opposite advice.
function fFileError {
	param($ErrorRecord, [string]$What, [string]$Path)
	$ex = $ErrorRecord.Exception
	while ($ex.InnerException) { $ex = $ex.InnerException }
	$msg = $ex.Message
	if ($ex -is [System.UnauthorizedAccessException]) {
		$hints = @("Windows/your OS refused write access to: $Path")
		if ($onWindows) {
			if ($Target -eq 'system') { $hints += 'Re-run from an elevated PowerShell (right-click -> Run as administrator).' }
			else { $hints += 'Check that the folder isn''t read-only, and that antivirus isn''t blocking it.' }
			$hints += 'Or use -Target user to install under your own profile instead.'
		} else {
			if ($Target -eq 'system') { $hints += 'Re-run under sudo, or use -Target user to install under $HOME instead.' }
			else { $hints += "Check who owns it:  ls -ld $Path" }
		}
		fFail "$What - permission denied" $hints
	}
	if ($msg -match 'being used by another process|used by another process|text file busy') {
		fFail "$What - the file is in use" @(
			"Another copy of $appName is still running and is holding $Path open.",
			"Close every $appName window, or end its task, and run this again."
		)
	}
	fFail "$What - $msg" @("Path: $Path")
}


##	Environment

##	PowerShell 5.1 is Windows-only and doesn't define $IsWindows, $IsLinux or
##	$IsMacOS, so they can't be read directly. Under StrictMode that's a hard error.
if ($PSVersionTable.PSVersion.Major -ge 6) {
	$onWindows = $IsWindows
	$onMac     = $IsMacOS
} else {
	$onWindows = $true
	$onMac     = $false
}

##	PowerShell 5.1 inherits .NET Framework's TLS default, which on older Windows
##	is still TLS 1.0, and github.com has refused that for years. The error is an
##	unhelpful "underlying connection was closed", so it's set before any request.
if (-not $onWindows -or $PSVersionTable.PSVersion.Major -lt 6) {
	try { [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor 3072 } catch {}
}


##	-UseBasicParsing keeps 5.1 off the Internet Explorer engine, which throws
##	when IE has never been launched on the machine. PowerShell 7 ignores the
##	parameter but still accepts it, so only 5.1 needs it passed.
$webArgs = @{}
if ($PSVersionTable.PSVersion.Major -lt 6) { $webArgs['UseBasicParsing'] = $true }

##	Only the API is rate-limited per IP. Release downloads aren't, so they
##	stay anonymous.
function fApi {
	param([string]$Url)
	$headers = @{ 'Accept' = 'application/vnd.github+json' }
	if ($env:GITHUB_TOKEN) { $headers['Authorization'] = "Bearer $($env:GITHUB_TOKEN)" }
	return Invoke-RestMethod -Uri $Url -Headers $headers @webArgs
}

##	Semver order: the numbers, then a prerelease below its release, then the
##	prerelease's dotted parts, numbers below words. So beta.10 is above beta.9.
function fCompareVersion {
	param([string]$A, [string]$B)
	$x = ($A -replace '^v', '' -replace '\+.*$', '') -split '-', 2
	$y = ($B -replace '^v', '' -replace '\+.*$', '') -split '-', 2
	$xc = @($x[0] -split '\.'); $yc = @($y[0] -split '\.')
	for ($i = 0; $i -lt 3; $i++) {
		$m = [long]0; $n = [long]0
		if ($i -lt $xc.Count) { [void][long]::TryParse($xc[$i], [ref]$m) }
		if ($i -lt $yc.Count) { [void][long]::TryParse($yc[$i], [ref]$n) }
		if ($m -ne $n) { if ($m -lt $n) { return -1 } else { return 1 } }
	}
	$xp = ''; $yp = ''
	if ($x.Count -gt 1) { $xp = $x[1] }
	if ($y.Count -gt 1) { $yp = $y[1] }
	if ($xp -eq $yp) { return 0 }
	if (-not $xp) { return 1 }
	if (-not $yp) { return -1 }
	$xi = @($xp -split '\.'); $yi = @($yp -split '\.')
	for ($i = 0; $i -lt $xi.Count -and $i -lt $yi.Count; $i++) {
		$p = $xi[$i]; $q = $yi[$i]
		$pn = $p -match '^\d+$'; $qn = $q -match '^\d+$'
		if ($pn -and $qn) { $c = $p.Length.CompareTo($q.Length); if ($c -eq 0) { $c = [string]::CompareOrdinal($p, $q) } }
		elseif ($pn -ne $qn) { if ($pn) { $c = -1 } else { $c = 1 } }
		else { $c = [string]::CompareOrdinal($p, $q) }
		if ($c -ne 0) { if ($c -lt 0) { return -1 } else { return 1 } }
	}
	return $xi.Count.CompareTo($yi.Count)
}

##	The highest version among the releases, drafts skipped, and prereleases too
##	for stable. GitHub lists by date, so a fix to an older line can come first,
##	and releases/latest is by date as well. '' when there's none.
function fPickTag {
	param([object[]]$Releases, [string]$Kind)
	$best = ''
	foreach ($r in $Releases) {
		if ($r.draft -or ($Kind -eq 'stable' -and $r.prerelease)) { continue }
		if (-not $best -or (fCompareVersion "$($r.tag_name)" $best) -gt 0) { $best = "$($r.tag_name)" }
	}
	return $best
}

##	Exec= is read twice, with the desktop-entry string rules first and the Exec
##	quoting rules on top. So a backslash in the path ends up as 4, a quote,
##	backtick or '$' gets 2 backslashes in front, and a literal '%' has to be
##	doubled or it reads as a field code. The caller quotes the whole value, which a space needs.
function fDesktopExec {
	param([string]$Path)
	$s = $Path -replace '([\\"`$])', '\$1'
	$s = $s -replace '\\', '\\'
	return ($s -replace '%', '%%')
}


##	Only the folder fMain made: right in the temp folder, by the name it gave it,
##	and not a link or junction put in its place. Anything else stays.
function fRemoveOwnTmp {
	param([string]$Dir)
	if (-not $Dir) { return }
	$item = Get-Item -LiteralPath $Dir -Force -ErrorAction SilentlyContinue
	if (-not $item -or -not $item.PSIsContainer -or ($item.Attributes -band [System.IO.FileAttributes]::ReparsePoint)) { return }
	$tempRoot = [System.IO.Path]::GetTempPath().TrimEnd('\', '/')
	if ([System.IO.Path]::GetDirectoryName($item.FullName) -ne $tempRoot -or $item.Name -notlike "$exeName-install-*") { return }
	Remove-Item -Recurse -Force -LiteralPath $item.FullName -ErrorAction SilentlyContinue
}

##	Downloads one release asset into the temp folder and checks it against its
##	SHA256SUMS line, or stops. Reads $dlBase, $tag, $tmpDir and $webArgs from
##	fMain. Returns the file's path.
function fFetchVerified {
	param([string]$Name, [string]$Sha)
	Write-Host "Downloading $Name ..."
	$path = Join-Path $tmpDir $Name
	try { Invoke-WebRequest -Uri "$dlBase/$tag/$Name" -OutFile $path @webArgs }
	catch {
		fFail 'download failed' @(
			'The release lists this asset, so this is most likely a network problem.',
			"URL: $dlBase/$tag/$Name",
			"Detail: $(fInnerMessage $_)"
		)
	}
	$haveSha = (Get-FileHash -Algorithm SHA256 -LiteralPath $path).Hash.ToLower()
	if ($haveSha -ne $Sha) {
		fFail 'checksum mismatch, so nothing was installed' @(
			"expected $Sha",
			"got      $haveSha",
			'The download was corrupted or tampered with. Try again, and report it if it happens again.'
		)
	}
	Write-Host 'Checksum OK.'
	return $path
}

##	Where the program, its launcher or shortcut, and its icon go, for the install and the uninstall.
function fPlaces {
	$at = @{ destDir = ''; destFile = ''; menuDir = ''; appDir = ''; iconDir = ''; iconFile = ''; com = ''; pathScope = '' }
	if ($onWindows) {
		if ($Target -eq 'user') {
			$at.destDir = Join-Path $env:LOCALAPPDATA "Programs\$appName"
			$at.menuDir = Join-Path $env:APPDATA 'Microsoft\Windows\Start Menu\Programs'
			$at.pathScope = 'User'
		} else {
			$admin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
			if (-not $admin) {
				fFail 'a system-wide install needs an elevated PowerShell' @(
					'Right-click PowerShell -> Run as administrator, and run this again,',
					'or drop -Target system for the copy that''s just for you, which doesn''t need elevation.'
				)
			}
			$at.destDir = Join-Path $env:ProgramFiles $appName
			$at.menuDir = Join-Path $env:ProgramData 'Microsoft\Windows\Start Menu\Programs'
			$at.pathScope = 'Machine'
		}
		$at.destFile = Join-Path $at.destDir "$exeName.exe"
		##	Versions up to 1.0.0-beta.1 put a console launcher here, which cmd and PowerShell would still run in place of the exe.
		$at.com = Join-Path $at.destDir "$exeName.com"
	} else {
		if ($Target -eq 'user') {
			$at.destDir = Join-Path $HOME '.local/bin'
			$at.appDir = Join-Path $HOME '.local/share/applications'
			$at.iconDir = Join-Path $HOME '.local/share/pixmaps'
		} else {
			if ((& id -u) -ne '0') {
				fFail 'a system-wide install needs root' @(
					'Re-run it under sudo, or drop -Target system for the copy under $HOME instead.'
				)
			}
			$at.destDir = '/usr/local/bin'
			$at.appDir = '/usr/local/share/applications'
			$at.iconDir = '/usr/local/share/pixmaps'
		}
		$at.destFile = Join-Path $at.destDir $exeName
	}
	if ($menuEntry -ne 1 -or $onMac) { $at.menuDir = ''; $at.appDir = '' }
	if ($at.appDir -and $desktopIconFile) { $at.iconFile = Join-Path $at.iconDir "$exeName.png" }
	return $at
}


##	Uninstall. Nothing in it is recursive. Files go by name, a folder goes only when it's empty, and a link goes without what it points to.

##	A link counts even when what it points to is gone, which Test-Path says isn't there.
function fThere {
	param([string]$Path)
	try { $null = [System.IO.File]::GetAttributes($Path); return $true } catch { return $false }
}

function fIsLink {
	param([string]$Path)
	return [bool]([System.IO.File]::GetAttributes($Path) -band [System.IO.FileAttributes]::ReparsePoint)
}

function fIsFolder {
	param([string]$Path)
	return [bool]([System.IO.File]::GetAttributes($Path) -band [System.IO.FileAttributes]::Directory)
}

##	With no match, pgrep warns about a pattern this long. For -Target user, only this session's copies count. A program that's running can't be deleted on Windows, whoever runs it.
function fRunning {
	if (-not $onWindows) {
		if (-not (Get-Command pgrep -ErrorAction SilentlyContinue)) { return $false }
		$null = & pgrep -u (& id -u) ('^' + $exeName.Substring(0, [Math]::Min(15, $exeName.Length))) 2>$null
		return ($LASTEXITCODE -eq 0)
	}
	$mine = [System.Diagnostics.Process]::GetCurrentProcess().SessionId
	return (@(Get-Process -Name $exeName -ErrorAction SilentlyContinue | Where-Object { $Target -eq 'system' -or $_.SessionId -eq $mine }).Count -gt 0)
}

##	One file, one link, or one empty folder. $undone is fUninstall's list of what's left.
function fRemove {
	param([string]$Path)
	if (-not (fThere $Path)) { return }
	try {
		if (fIsFolder $Path) { [System.IO.Directory]::Delete($Path) } else { [System.IO.File]::Delete($Path) }
		Write-Host "Removed $Path"
	} catch {
		Write-Host "Error: couldn't remove ${Path}: $(fInnerMessage $_)" -ForegroundColor Red
		[void]$undone.Add($Path)
	}
}

##	What's in a folder, or $null and a line in $undone when it can't be read. A folder that lists but can't be entered fails at its first entry.
function fEntries {
	param([string]$Dir)
	try {
		$found = @([System.IO.Directory]::GetFileSystemEntries($Dir) | Sort-Object)
		if ($found.Count) { $null = [System.IO.File]::GetAttributes($found[0]) }
		return ,$found
	} catch {
		Write-Host "Error: couldn't read ${Dir}, so it's left as it is: $(fInnerMessage $_)" -ForegroundColor Red
		[void]$undone.Add($Dir)
		return $null
	}
}

##	The files in $Dir whose whole names match, and the names of the rest when $Say is set. $false when it can't be read.
function fRemoveMatching {
	param([string]$Dir, [string]$Names, [bool]$Say)
	$found = fEntries $Dir
	if ($null -eq $found) { return $false }
	foreach ($path in $found) {
		$ours = [System.IO.Path]::GetFileName($path) -cmatch "^($Names)\z"
		if ($ours -and ((fIsLink $path) -or -not (fIsFolder $path))) { fRemove $path }
		elseif ($Say) { Write-Host "Left $path, which isn't the player's" }
	}
	return $true
}

##	The same, then the folder if that empties it. A link in the folder's place goes on its own, with nothing behind it touched.
function fRemoveNamed {
	param([string]$Dir, [string]$Names)
	if (-not (fThere $Dir)) { return }
	if (fIsLink $Dir) { fRemove $Dir; return }
	if (-not (fIsFolder $Dir)) { Write-Host "Left $Dir, which isn't a folder"; return }
	if (-not (fRemoveMatching $Dir $Names $true)) { return }
	if (@([System.IO.Directory]::GetFileSystemEntries($Dir)).Count) { Write-Host "Left $Dir, which isn't empty" }
	else { fRemove $Dir }
}

##	The settings folder has something of the player's in it, or can't be read to tell.
function fHasSettings {
	param([string]$Dir)
	if (-not [System.IO.Directory]::Exists($Dir)) { return $false }
	try { $found = [System.IO.Directory]::GetFileSystemEntries($Dir) } catch { return $true }
	foreach ($path in $found) {
		$name = [System.IO.Path]::GetFileName($path)
		if ($name -cmatch "^($settingsFiles)\z" -or @($settingsFolders | Where-Object { $_[0] -eq $name }).Count) { return $true }
	}
	return $false
}

##	'' when there's no answer. "$(...)" is for the reason at the install's prompt.
function fAsk {
	param([string]$Question)
	try { return "$(Read-Host "$Question [y/N]")".Trim().ToLowerInvariant() } catch { return '' }
}

function fUninstall {
	if (-not $onWindows -and (& id -u) -eq '0' -and $env:SUDO_USER -and $env:SUDO_USER -ne 'root') {
		$hints = @('Run it as yourself, so it finds your own settings.')
		if ($Target -eq 'system') { $hints += 'For a system install, use install.bash --uninstall --target system, which asks for sudo itself.' }
		fFail 'the uninstall can''t run under sudo' $hints
	}

	##	As the program finds them. An XDG folder that isn't a full path doesn't count.
	if ($onWindows) { $configRoot = $env:APPDATA; $cacheRoot = $env:LOCALAPPDATA }
	else {
		if ("$HOME" -notlike '/*') { fFail 'HOME isn''t set to a full path, so nothing was removed' }
		if ($onMac) { $configRoot = "$HOME/Library/Application Support"; $cacheRoot = "$HOME/Library/Caches" }
		else {
			$configRoot = "$HOME/.config"; $cacheRoot = "$HOME/.cache"
			if ("$($env:XDG_CONFIG_HOME)" -like '/*') { $configRoot = $env:XDG_CONFIG_HOME }
			if ("$($env:XDG_CACHE_HOME)" -like '/*') { $cacheRoot = $env:XDG_CACHE_HOME }
		}
	}
	if (-not $configRoot -or -not $cacheRoot) { fFail 'APPDATA or LOCALAPPDATA isn''t set, so nothing was removed' }
	$settingsDir = [Environment]::GetEnvironmentVariable($settingsDirVar)
	if (-not $settingsDir) { $settingsDir = Join-Path $configRoot $settingsDirName }
	$updateDir = Join-Path $cacheRoot $updateDirName
	##	IsPathRooted takes \x and C:x on Windows, which hang on the current drive or folder.
	$full = '^([A-Za-z]:[\\/]|\\\\)'
	if ([System.IO.Path]::DirectorySeparatorChar -eq '/') { $full = '^/' }
	foreach ($dir in $settingsDir, $updateDir) {
		if ($dir -notmatch $full) { fFail "$dir isn't a full path, so nothing was removed" }
	}

	$at = fPlaces
	$setup = ''
	if ($onWindows) { $setup = Join-Path $at.destDir 'uninstall.exe' }
	if ($setup -and (fThere $setup)) {
		fFail "the copy in $($at.destDir) was put in by the setup program, so nothing was removed" @(
			"Uninstall $appName in Windows' Settings, under Apps, then Installed apps."
		)
	}
	if (fRunning) { fFail "$appName is running, so nothing was removed" @('Quit it, then run this again.') }

	$files = @($at.destFile)
	if ($onWindows) { $files += "$($at.destFile).old", $at.com, "$($at.com).old" }
	if ($at.menuDir) { $files += Join-Path $at.menuDir "$appName.lnk" }
	if ($at.appDir) { $files += Join-Path $at.appDir "$exeName.desktop" }
	if ($at.iconFile) { $files += $at.iconFile }
	$files = @($files | Where-Object { fThere $_ })
	$hasSettings = fHasSettings $settingsDir
	$onPath = $onWindows -and (fOnWindowsPath $at.destDir $at.pathScope)

	Write-Host 'This removes:'
	foreach ($path in $files) { Write-Host "  $path" }
	if (fThere $updateDir) { Write-Host "  $updateDir" }
	if ($onPath) { Write-Host "  $($at.destDir) from the $($at.pathScope) PATH" }
	$nothing = -not $files.Count -and -not $onPath -and -not (fThere $updateDir)
	if ($nothing) { Write-Host "  Nothing. $($at.destFile) and $updateDir aren't there." }
	if ($hasSettings) {
		if ($RemoveSettings) { Write-Host "  The settings and themes in $settingsDir" }
		elseif ($Yes) { Write-Host "The settings and themes in $settingsDir are kept." }
		else { Write-Host "It asks about the settings and themes in $settingsDir next." }
	}
	Write-Host ''

	##	A copy from somewhere else, such as a .deb or a build, isn't this script's to remove.
	$other = @(Get-Command $exeName -CommandType Application -ErrorAction SilentlyContinue)
	if ($other.Count -and $other[0].Source -ne $at.destFile -and $files -notcontains $other[0].Source) {
		Write-Host "Note: There's another copy at $($other[0].Source). This doesn't remove it. Use the package manager if it came from a package, or -Target if this script installed it."
		Write-Host ''
	}
	if ($nothing -and -not $hasSettings) { Write-Host 'There''s nothing to do.'; Write-Host ''; return }

	$dropSettings = [bool]$RemoveSettings
	if (-not $Yes) {
		$answer = fAsk 'Proceed?'
		if ($answer -notin 'y', 'yes') {
			if ($answer -eq '' -and [Console]::IsInputRedirected) {
				fFail 'there is no terminal here to ask for confirmation' @('Re-run with -Yes to uninstall without being asked.')
			}
			Write-Host 'Canceled, and nothing was changed.'
			Write-Host ''
			return
		}
		if ($hasSettings -and -not $dropSettings) { $dropSettings = (fAsk 'Remove your settings and themes too?') -in 'y', 'yes' }
		Write-Host ''
	}

	$undone = New-Object System.Collections.ArrayList
	foreach ($path in $files) { fRemove $path }
	if ($onPath) { fRemoveFromWindowsPath $at.destDir $at.pathScope }
	if ($onWindows -and (fThere $at.destDir)) {
		if (fIsLink $at.destDir) { $found = @($at.destDir) } else { $found = fEntries $at.destDir }
		if ($null -ne $found) {
			if ($found.Count) { Write-Host "Left $($at.destDir), which isn't empty" } else { fRemove $at.destDir }
		}
	}
	if ($at.appDir -and $desktopMimeTypes -and (Get-Command update-desktop-database -ErrorAction SilentlyContinue)) {
		& update-desktop-database -q $at.appDir 2>$null
	}
	fRemoveNamed $updateDir $updateFiles
	if ($hasSettings -and $dropSettings) {
		foreach ($folder in $settingsFolders) { fRemoveNamed (Join-Path $settingsDir $folder[0]) $folder[1] }
		if (fThere $settingsDir) { $null = fRemoveMatching $settingsDir $settingsFiles $false }
	} elseif ($hasSettings) { Write-Host "Kept the settings and themes in $settingsDir" }

	Write-Host ''
	if ($undone.Count) { fFail 'some of it couldn''t be removed' @('The lines above say what''s left.') }
	Write-Host "Uninstalled $appName."
	Write-Host ''
}

function fMain {

	Write-Host ''

	##	A local copy, because the stable -> dev fallback below changes it. Nothing
	##	in here uses a $script:-qualified variable, because that scope doesn't
	##	exist when this text runs as a script block, which is one of the 3 ways
	##	the one-liner can be run.
	$release = $Release

	##	Detect the platform. Windows reports the CPU through the environment,
	##	because [RuntimeInformation] needs .NET 4.7.1 and 5.1 predates that.
	$osToken = ''; $archToken = ''; $exeExt = ''; $osProblem = ''
	if ($onWindows) {
		$osToken = 'windows'; $exeExt = '.exe'
		$rawArch = $env:PROCESSOR_ARCHITEW6432
		if (-not $rawArch) { $rawArch = $env:PROCESSOR_ARCHITECTURE }
	} elseif ($onMac) {
		$osToken = 'macos'
		$rawArch = (& uname -m)
	} else {
		$osToken = 'linux'
		$rawArch = (& uname -m)
	}
	##	Every `break` is needed, because a PowerShell switch runs every matching
	##	branch. Without them "arm64" matches the arm64 case and then the 32-bit
	##	ARM case, and the last one wins.
	switch -Regex ("$rawArch".ToLower()) {
		'^(amd64|x64|x86_64)$'  { $archToken = 'x86_64'; break }
		'^(arm64|aarch64)$'     { $archToken = 'arm64'; break }
		'^(x86|i[3-6]86)$'      { $osProblem = '32-bit x86 isn''t supported'; break }
		'^arm'                  { $osProblem = '32-bit ARM isn''t supported'; break }
		default                 { $osProblem = "unrecognized CPU architecture: $rawArch" }
	}
	if ($osProblem) {
		fFail $osProblem @(
			"No $appName build is published for this platform.",
			"Releases: https://github.com/$ownerRepo/releases"
		)
	}

	##	Resolve the release tag. One listing covers both kinds. Stable falls back
	##	to the newest of any kind, which is also what lets a project with only
	##	betas be installed.
	Write-Host "Looking up the newest $release release of $appName ..."
	$tag = ''
	$apiError = ''
	$rels = @()
	##	5.1 hands back a JSON array as one object, so it's unrolled here.
	try { $rels = @(fApi "$apiBase/releases?per_page=100" | ForEach-Object { $_ }) }
	catch { $apiError = fInnerMessage $_ }
	$tag = fPickTag $rels $release
	if (-not $tag -and $release -eq 'stable') {
		$tag = fPickTag $rels 'dev'
		if ($tag) {
			Write-Host 'No full release has been published yet, so the newest pre-release is used instead.'
			$release = 'dev'
		}
	}
	if (-not $tag) {
		if ($apiError -match 'rate limit') {
			fFail "GitHub's API rate limit is exhausted for this IP" @(
				'Wait an hour, or set $env:GITHUB_TOKEN to a personal access token and re-run.'
			)
		}
		fFail "couldn't find a release at github.com/$ownerRepo" @(
			'Either none is published yet, or github.com can''t be reached from here.',
			'Check the network connection or proxy.',
			"Detail: $apiError"
		)
	}
	$version = $tag -replace '^v', ''

	##	Work out the asset name for this platform
	$asset = $assetPattern -replace '\{exe\}', $exeName -replace '\{version\}', $version `
		-replace '\{os\}', $osToken -replace '\{arch\}', $archToken -replace '\{ext\}', $exeExt
	$sums = $sumsPattern -replace '\{exe\}', $exeName -replace '\{version\}', $version

	##	Pull the checksums first. The file is small, it lists the platforms this
	##	release has, and its hash lets an install that's already current finish
	##	without downloading the binary.
	##	A predictable name under a shared temp directory can be made first by
	##	somebody else, and '-Force' would then adopt it, or the symlink they put
	##	there. So the name is random, with no '-Force', and an existing path is an
	##	error.
	$tmpDir = Join-Path ([System.IO.Path]::GetTempPath()) `
		("$exeName-install-" + [System.IO.Path]::GetRandomFileName())
	try { New-Item -ItemType Directory -Path $tmpDir -ErrorAction Stop | Out-Null }
	catch { fFail "couldn't create a temporary directory ($tmpDir)" @($_.Exception.Message) }
	try {
		$sumsPath = Join-Path $tmpDir $sums
		try { Invoke-WebRequest -Uri "$dlBase/$tag/$sums" -OutFile $sumsPath @webArgs }
		catch {
			fFail "release $tag has no checksums file ($sums)" @(
				'Nothing can be verified without it, so nothing will be installed.',
				"Release page: https://github.com/$ownerRepo/releases/tag/$tag"
			)
		}

		fVerifySignature -Dir $tmpDir -Sums $sums -Tag $tag

		$wantSha = $null
		$published = @()
		foreach ($line in (Get-Content -LiteralPath $sumsPath)) {
			$parts = $line -split '\s+', 2
			if ($parts.Count -ne 2) { continue }
			$name = $parts[1].Trim().TrimStart('*')
			$published += $name
			if ($name -eq $asset) { $wantSha = $parts[0].ToLower() }
		}
		if (-not $wantSha) {
			fFail "release $tag has no build for $osToken-$archToken" (@(
				"Expected asset: $asset",
				'What it does have:'
			) + ($published | ForEach-Object { "  $_" }))
		}

		##	Destination
		$at = fPlaces
		$destDir = $at.destDir; $destFile = $at.destFile; $pathScope = $at.pathScope; $staleCom = $at.com
		$menuDir = $at.menuDir; $appDir = $at.appDir; $iconDir = $at.iconDir; $iconFile = $at.iconFile

		##	If it's already current, say so and stop, with no prompt or download.
		##	A file that can't be read, because a running copy has it locked,
		##	mustn't throw here. It falls through unresolved, and the copy fails
		##	later with a message that says what to do.
		$installedSha = ''
		if (Test-Path -LiteralPath $destFile) {
			try { $installedSha = (Get-FileHash -Algorithm SHA256 -LiteralPath $destFile).Hash.ToLower() }
			catch { $installedSha = '' }
		}
		##	An old launcher left beside it means it isn't current yet.
		if ($staleCom -and -not (Test-Path -LiteralPath $staleCom)) { $staleCom = '' }
		if ($installedSha -eq $wantSha -and -not $staleCom) {
			Write-Host ''
			Write-Host "Already up to date: $destFile is $tag, so there's nothing to do."
			Write-Host ''
			return
		}

		##	The plan
		Write-Host ''
		Write-Host 'Plan:'
		Write-Host "  Program:  $appName $tag ($release)"
		Write-Host "  Platform: $osToken-$archToken"
		Write-Host "  Download: $dlBase/$tag/$asset"
		Write-Host "  Verify:   sha256 against $sums"
		Write-Host "  Install:  $destFile"
		if ($staleCom) { Write-Host "  Remove:   $staleCom, from an earlier version" }
		if ($menuDir) { Write-Host "  Shortcut: $menuDir\$appName.lnk" }
		if ($appDir)  { Write-Host "  Launcher: $appDir/$exeName.desktop" }
		if ($iconFile) { Write-Host "  Icon:     $iconFile" }
		if ($onWindows) { Write-Host "  PATH:     $destDir added to the $pathScope PATH" }
		Write-Host ''
		if (-not $Yes) {
			##	Read-Host returns an empty collection at end of input, and
			##	`@() -notmatch ...` is an empty collection too, which is falsy.
			##	So an `if (... -notmatch ...)` abort branch doesn't run, and it
			##	installs without asking. Cast to a string, then test for an
			##	explicit yes, so anything unexpected declines.
			##	[Environment]::UserInteractive doesn't help, since it stays True
			##	with stdin redirected from nowhere.
			##	"$(...)" turns both $null and an empty collection into '', but a
			##	plain [string] cast of an empty collection still returns $null,
			##	and .Trim() on that throws.
			$answer = ''
			try { $answer = "$(Read-Host 'Proceed? [y/N]')".Trim().ToLowerInvariant() } catch { $answer = '' }
			if ($answer -ne 'y' -and $answer -ne 'yes') {
				if ($answer -eq '' -and [Console]::IsInputRedirected) {
					fFail 'there is no terminal here to ask for confirmation' @(
						'Re-run with -Yes to install without being asked.'
					)
				}
				Write-Host 'Canceled, and nothing was changed.'
				Write-Host ''
				return
			}
			Write-Host ''
		}

		##	Download + verify
		$assetPath = fFetchVerified -Name $asset -Sha $wantSha

		##	Install
		Write-Host ''
		Write-Host 'Installing ...'
		try { New-Item -ItemType Directory -Force -Path $destDir | Out-Null }
		catch { fFileError $_ "couldn't create $destDir" $destDir }
		try { Copy-Item -LiteralPath $assetPath -Destination $destFile -Force }
		catch { fFileError $_ "couldn't write $destFile" $destFile }
		if ($staleCom) {
			try { Remove-Item -LiteralPath $staleCom -Force }
			catch { Write-Host "Note: $staleCom couldn't be removed, but $appName itself was installed. The error was: $(fInnerMessage $_)" }
		}
		if (-not $onWindows) { & chmod 0755 $destFile }

		##	Start Menu shortcut (Windows)
		if ($menuDir) {
			try {
				$shell = New-Object -ComObject WScript.Shell
				$lnk = $shell.CreateShortcut((Join-Path $menuDir "$appName.lnk"))
				$lnk.TargetPath = $destFile
				$lnk.WorkingDirectory = $destDir
				$lnk.Description = $appComment
				$lnk.Save()
			} catch {
				Write-Host "Note: The Start Menu shortcut couldn't be created, but $appName itself was installed. The error was: $(fInnerMessage $_)"
			}
		}

		##	Freedesktop launcher (Linux). The icon goes first, so the entry can name the file it got.
		if ($iconFile) {
			try {
				$iconTmp = Join-Path $tmpDir "$exeName.png"
				Invoke-WebRequest -Uri "$rawBase/$desktopIconFile" -OutFile $iconTmp @webArgs
				New-Item -ItemType Directory -Force -Path $iconDir | Out-Null
				Copy-Item -LiteralPath $iconTmp -Destination $iconFile -Force
				& chmod 0644 $iconFile
				$desktopIcon = $iconFile
			} catch {
				Write-Host 'Note: The icon couldn''t be installed, so the launcher uses a stock one.'
			}
		}
		if ($appDir) {
			try {
				New-Item -ItemType Directory -Force -Path $appDir | Out-Null
				$entry = @(
					'[Desktop Entry]', 'Type=Application', "Name=$appName",
					"GenericName=$desktopGenericName", "Comment=$appComment",
					('Exec="' + (fDesktopExec $destFile) + '"' + $(if ($desktopMimeTypes) { ' %F' } else { '' })),
					"Icon=$desktopIcon", 'Terminal=false', "Categories=$desktopCategories",
					"Keywords=$desktopKeywords", 'StartupNotify=true'
				)
				if ($desktopMimeTypes) { $entry += "MimeType=$desktopMimeTypes" }
				$entry | Set-Content -LiteralPath (Join-Path $appDir "$exeName.desktop")
				## File managers find a launcher's types through this folder's cache.
				if ($desktopMimeTypes -and (Get-Command update-desktop-database -ErrorAction SilentlyContinue)) {
					& update-desktop-database -q $appDir 2>$null
				}
			} catch {
				Write-Host "Note: The desktop launcher couldn't be written to $appDir, but $appName itself was installed."
			}
		}

		##	PATH
		if ($onWindows) {
			fAddToWindowsPath $destDir $pathScope
		} else {
			if (":$($env:PATH):" -notlike "*:$destDir`:*") {
				Write-Host ''
				Write-Host "Note: $destDir isn't on your PATH, so '$exeName' won't be found by name yet."
				Write-Host "  Add it with:  echo 'export PATH=`"$destDir`:`$PATH`"' >> ~/.profile"
				Write-Host "  Until then, run it in full:  $destFile"
			}
		}

		Write-Host ''
		Write-Host "Installed $appName $tag to $destFile"
		Write-Host ''
	} finally {
		fRemoveOwnTmp $tmpDir
	}
}

##	The persistent PATH's key, and the entries in it that are $Dir. Compared as written, since the install writes the whole path.
function fPathKey {
	param([string]$Scope, [bool]$Write)
	if ($Scope -eq 'Machine') { return [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey('SYSTEM\CurrentControlSet\Control\Session Manager\Environment', $Write) }
	return [Microsoft.Win32.Registry]::CurrentUser.OpenSubKey('Environment', $Write)
}

function fOnWindowsPath {
	param([string]$Dir, [string]$Scope)
	$key = fPathKey $Scope $false
	if (-not $key) { return $false }
	try { return (([string]$key.GetValue('Path', '', [Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames) -split ';') -contains $Dir) }
	finally { $key.Close() }
}

##	The value keeps its type, for the reason at fAddToWindowsPath, and every other entry stays as it was.
function fRemoveFromWindowsPath {
	param([string]$Dir, [string]$Scope)
	try {
		$key = fPathKey $Scope $true
		if (-not $key) { throw 'the key can''t be opened for writing' }
		try {
			$raw = [string]$key.GetValue('Path', '', [Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames)
			$key.SetValue('Path', (@($raw -split ';' | Where-Object { $_ -ne $Dir }) -join ';'), $key.GetValueKind('Path'))
		} finally { $key.Close() }
		Write-Host "Removed $Dir from the $Scope PATH"
		fAnnounceEnvironment
	} catch {
		Write-Host "Error: couldn't take $Dir off the $Scope PATH: $(fInnerMessage $_)" -ForegroundColor Red
		[void]$undone.Add("the $Scope PATH")
	}
}

##	Append to the persistent PATH through the registry rather than through
##	[Environment]::SetEnvironmentVariable, which rewrites a REG_EXPAND_SZ PATH as
##	a plain REG_SZ and breaks every %VAR% already in it. Reading and writing the
##	raw value keeps its type.
function fAddToWindowsPath {
	param([string]$Dir, [string]$Scope)
	try {
		if ($Scope -eq 'Machine') {
			$root = [Microsoft.Win32.Registry]::LocalMachine
			$sub = 'SYSTEM\CurrentControlSet\Control\Session Manager\Environment'
		} else {
			$root = [Microsoft.Win32.Registry]::CurrentUser
			$sub = 'Environment'
		}
		$key = $root.OpenSubKey($sub, $true)
		if (-not $key) { throw "can't open HKEY\$sub for writing" }
		try {
			$raw = [string]$key.GetValue('Path', '', [Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames)
			$kind = if ($raw) { $key.GetValueKind('Path') } else { [Microsoft.Win32.RegistryValueKind]::ExpandString }
			if (($raw -split ';') -contains $Dir) { return }
			$new = if ($raw) { $raw.TrimEnd(';') + ';' + $Dir } else { $Dir }
			##	A User PATH over ~2047 chars gets truncated by parts of Windows.
			##	Losing an existing PATH is far worse than not being on it.
			if ($Scope -eq 'User' -and $new.Length -gt 2047) {
				Write-Host "Note: The user PATH is already near its length limit, so $Dir wasn't added to it."
				Write-Host "  Run $appName in full:  $(Join-Path $Dir "$exeName.exe")"
				return
			}
			$key.SetValue('Path', $new, $kind)
			$env:PATH = "$env:PATH;$Dir"
			Write-Host "Added $Dir to the $Scope PATH. Shells that are already open need a restart to see it."
		} finally { $key.Close() }
		fAnnounceEnvironment
	} catch {
		Write-Host "Note: The $Scope PATH couldn't be updated, but $appName itself was installed. The error was: $(fInnerMessage $_)"
		Write-Host "  Run it in full:  $(Join-Path $Dir "$exeName.exe")"
	}
}


##	A registry write alone changes nothing until the next sign-in. Explorer starts
##	everything from the Start menu, and it reloads its environment only when told.
##	This sends the same message SetEnvironmentVariable and setx send after their
##	own write.
function fAnnounceEnvironment {
	try {
		if (-not ('SilkInstall.Env' -as [type])) {
			Add-Type -Namespace SilkInstall -Name Env -MemberDefinition @'
[DllImport("user32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
public static extern IntPtr SendMessageTimeout(IntPtr hWnd, uint Msg, UIntPtr wParam, string lParam, uint fuFlags, uint uTimeout, out UIntPtr lpdwResult);
'@
		}
		$ignored = [UIntPtr]::Zero
		##	HWND_BROADCAST, WM_SETTINGCHANGE, SMTO_ABORTIFHUNG, and 5 s for a window that is stuck
		[void][SilkInstall.Env]::SendMessageTimeout([IntPtr]0xffff, 0x1A, [UIntPtr]::Zero, 'Environment', 2, 5000, [ref]$ignored)
	} catch {
		Write-Host "  A console opened from the Start menu may not find it until you sign out and in again."
	}
}

##	Script entry point. The `& { }` keeps StrictMode off the caller's shell,
##	since it applies to this block and everything it calls and ends with it.
##	A hashtable is used rather than the block's return value, because it's a
##	reference the child scope can set directly, and a stray line of pipeline
##	output can't turn the result into an array.
$state = @{ failed = $false }
& {
	Set-StrictMode -Version 2.0
	$ErrorActionPreference = 'Stop'
	##	On 5.1 the progress bar makes Invoke-WebRequest an order of magnitude
	##	slower. Both of these lapse with the block, so nothing needs restoring.
	$ProgressPreference = 'SilentlyContinue'
	try {
		if ($Help) { fHelp }
		elseif ($Version) { Write-Host ''; Write-Host "$appName installer $installerVersion"; Write-Host '' }
		elseif ($RemoveSettings -and -not $Uninstall) { fFail '-RemoveSettings only goes with -Uninstall' }
		elseif ($Uninstall) { Write-Host ''; fUninstall }
		else { fMain }
	} catch [System.OperationCanceledException] {
		##	A handled failure; fFail already printed what went wrong and why.
		$state.failed = $true
	} catch {
		##	Anything unexpected still prints as a sentence rather than a stack trace.
		Write-Host ''
		Write-Host "Error: $(fInnerMessage $_)" -ForegroundColor Red
		Write-Host ''
		$state.failed = $true
	}
} | Out-Null
if ($state.failed -and $runningAsScriptFile) { exit 1 }
