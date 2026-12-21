<!-- markdownlint-disable MD007 -- Unordered list indentation -->
<!-- markdownlint-disable MD010 -- No hard tabs -->
<!-- markdownlint-disable MD041 -- First line in a file should be a top-level heading -->
<!-- markdownlint-disable MD033 -- Inline HTML -->

<!-- TOC ignore:true -->
# Privacy and security audit

Since the source code isn't public, nobody outside the project is able to audit it. But the steps below are recommended for anybody who would like to inspect what the code actually does - and/or decompile the binary into human-readable pseudocode - before trusting it.

(You can and should also ask your own trusted LLM what can be done to validate the program - and to actually do it; and/or if these recommendations below are safe, reasonable, and comprehensive.)

<!-- TOC ignore:true -->
## Table of contents

<!-- TOC -->

- [General ideas](#general-ideas)
- [Specific recommendations](#specific-recommendations)

<!-- /TOC -->

## General ideas

- Check the file against its checksum to verify the download URL itself hasn't been hijacked:
	- Each release has a `SHA256SUMS` file with a hash for every download. Compare the hash of a file to its line there.
		- Linux: `sha256sum --ignore-missing -c SHA256SUMS`
		- macOS: `shasum -a 256 <file>`
		- Windows, in PowerShell: `Get-FileHash .\<file> -Algorithm SHA256`
	- A match shows the download is intact. Someone who took over the account could publish matching checksums, so it doesn't show who made the file.

- Scan the executable for known malware signatures.
	- Upload the file to [VirusTotal](https://www.virustotal.com/), or look up its hash there.
	- A clean result means the scanners don't know the file as malware. It says nothing about code they haven't seen.

- Read what an install does.
	- The install scripts are plain text, so read one before running it.
	- `dpkg -c <file>` lists the files a .deb installs, and `dpkg-deb -e <file> <folder>` extracts its install scripts.
	- `rpm -qlp <file>` lists the files an .rpm installs, and `rpm -qp --scripts <file>` shows its install scripts.

- Watch it run.
	- A virtual machine keeps a first run away from the rest of the system. There is zero "phone home" analytics, no system scanning (other than for realtime changes to audio output), etc.
	- With checking for updates on (defaults to off), the player runs the system's `curl` to connect to `github.com`. On Linux and macOS it runs `wget` instead when there's no `curl`. A download is sent on from `github.com` to GitHub's file servers, under `githubusercontent.com`. Any other connection should be regarded with alarm.
	- With checking off in the Updates tab, the player doesn't need a network connection at all.
	- Linux: `unshare -rn <program>` runs it with no network, and `strace -f -e trace=network,execve <program>` lists the connections it makes and the programs it starts.
	- macOS: `lsof -i -P` while it's running, or [Little Snitch](https://www.obdev.at/products/littlesnitch/), shows its connections.
	- Windows: [Process Monitor](https://learn.microsoft.com/en-us/sysinternals/downloads/procmon) and [TCPView](https://learn.microsoft.com/en-us/sysinternals/downloads/tcpview), free from Microsoft [Sysinternals](https://learn.microsoft.com/en-us/sysinternals/), show the files, programs, and network connections of a process.

- Analyze the program file.
	- These tools read the program without running it, and they take some knowledge of reverse engineering.
	- `strings` lists the readable text in the file, such as web addresses and file paths. Sysinternals has a [version for Windows](https://learn.microsoft.com/en-us/sysinternals/downloads/strings).
	- `readelf -d` on Linux, `otool -L` on macOS, and `dumpbin /imports` on Windows list the libraries the program loads. Look for suspicious libraries that the Rust Standard Library doesn't need.

- Decompile the program. The [license](license.md) explicitly allows this, for the purpose of analyzing privacy and security issues.
	- Decompilers such as [Ghidra](https://ghidra-sre.org/), [IDA](https://hex-rays.com/ida-pro), and [Binary Ninja](https://binary.ninja/) disassemble the program and turn it into C-like code.
	- The release builds are optimized and have their function names stripped, so the output is hard to read.
	- Name and type recovery matches the program's functions against known library code, and applies the known names. IDA uses [FLIRT](https://docs.hex-rays.com/user-guide/signatures/flirt) signatures, and Ghidra has [Function ID](https://github.com/NationalSecurityAgency/ghidra/tree/master/Ghidra/Features/FunctionID). A database built from a library's exact version names that library's code, which leaves the program's own code to read.
	- Machine-learning renamers guess names and types for variables from how the code uses them. [Gepetto](https://github.com/JusticeRage/Gepetto) for IDA and [GhidraMCP](https://github.com/LaurieWired/GhidraMCP) for Ghidra connect a decompiler to an LLM. They can guess wrong with full confidence, so treat the names as hints.
	- Formatters, such as [clang-format](https://clang.llvm.org/docs/ClangFormat.html), fix the layout of the exported code, but they can't restore names or types.
	- Even with these helpers, going through all of the output takes a specialist a long time. An LLM can help a great deal by pointing out code that looks suspicious.

- Understand what such tools and scans can't prove:
	- These tools can find problem areas, and with an LLM's help they can say with reasonable confidence that a program looks fine. But as a theorem, no program can conclusively *prove*, in a generalized way, that another program is completely free of potentially harmful code.
		- This is [Rice's theorem](https://en.wikipedia.org/wiki/Rice%27s_theorem), and the [halting problem](https://en.wikipedia.org/wiki/Halting_problem), which asks whether a program ever stops, is its best-known case. And the limit applies to any tool, however good, including an LLM.
	- A tool can still prove a narrow fact about one program, such as that it never calls a certain function.
	- "Harmful" also has no formal definition to prove against. An LLM's confidence isn't calibrated either, so it can be wrong with no sign of it.

## Specific recommendations

Each step below names one arguably "best-in-class" free tool (from the zoo of options above), to make it simpler. Find your own substitution as desired.

<table>
	<tr><th align="left">Step</th><th align="left">Windows</th><th align="left">macOS</th><th align="left">Linux</th></tr>
	<tr><td>Check the download</td><td><code>Get-FileHash .\&lt;file&gt; -Algorithm SHA256</code></td><td><code>shasum -a 256 &lt;file&gt;</code></td><td><code>sha256sum --ignore-missing -c SHA256SUMS</code></td></tr>
	<tr><td>Scan for malware</td><td colspan="3" align="center"><a href="https://www.virustotal.com/">VirusTotal</a></td></tr>
	<tr><td>Run it away from the system</td><td><a href="https://learn.microsoft.com/en-us/windows/security/application-security/application-isolation/windows-sandbox/windows-sandbox-overview">Windows Sandbox</a>, in Pro and Enterprise editions</td><td><a href="https://mac.getutm.app/">UTM</a></td><td><a href="https://virt-manager.org/">virt-manager</a></td></tr>
	<tr><td>Watch network connections</td><td><a href="https://learn.microsoft.com/en-us/sysinternals/downloads/tcpview">TCPView</a></td><td><a href="https://objective-see.org/products/lulu.html">LuLu</a></td><td><a href="https://strace.io/">strace</a> <code>-f -e trace=network &lt;program&gt;</code></td></tr>
	<tr><td>Watch files and programs</td><td><a href="https://learn.microsoft.com/en-us/sysinternals/downloads/procmon">Process Monitor</a></td><td><code>sudo fs_usage -w -f filesys &lt;program&gt;</code></td><td><a href="https://strace.io/">strace</a> <code>-f -e trace=file,process &lt;program&gt;</code></td></tr>
	<tr><td>List readable text</td><td>Sysinternals <a href="https://learn.microsoft.com/en-us/sysinternals/downloads/strings">Strings</a> <code>strings64 &lt;file&gt;</code></td><td><code>strings &lt;file&gt;</code></td><td><code>strings &lt;file&gt;</code></td></tr>
	<tr><td>List the libraries it loads</td><td><a href="https://learn.microsoft.com/en-us/cpp/build/reference/dumpbin-reference">dumpbin</a> <code>/imports &lt;file&gt;</code></td><td><code>otool -L &lt;file&gt;</code></td><td><code>readelf -d &lt;file&gt;</code></td></tr>
	<tr><td>Decompile</td><td colspan="3" align="center"><a href="https://ghidra-sre.org/">Ghidra</a></td></tr>
	<tr><td>Recover names and types</td><td colspan="3" align="center">Ghidra <a href="https://github.com/NationalSecurityAgency/ghidra/tree/master/Ghidra/Features/FunctionID">Function ID</a></td></tr>
	<tr><td>Rename with an LLM</td><td colspan="3" align="center"><a href="https://github.com/LaurieWired/GhidraMCP">GhidraMCP</a></td></tr>
	<tr><td>Format the exported code</td><td colspan="3" align="center"><a href="https://clang.llvm.org/docs/ClangFormat.html">clang-format</a> <code>-i &lt;file&gt;</code></td></tr>
	<tr><td>Check the formatted output with an LLM</td><td colspan="3">"This is C-like code from Ghidra, decompiled from a desktop music player written in Rust. Review it for privacy and security concerns. List every network connection, file read or write, program it starts, and use of system information such as the user name, host name, or hardware IDs. For each one, name the function, say what it does, and say whether a music player needs it. Also point out code that looks obfuscated, encrypted, or out of place."</td></tr>
</table>

The 3 Ghidra steps are the same on every system, and they go in that order. After the last one, export the code from Ghidra and format it. Function ID needs a database built from the libraries the program uses, and an LLM can help set that up. Then give the formatted code to an LLM with the prompt in the last row. A large file may need to go in parts.
