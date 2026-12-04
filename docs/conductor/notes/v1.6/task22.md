# v1.6 Task 22 — evidence to transcribe into docs/decisions.md

**2026-12-04, owner (in the conductor session):** record these results. They are the owner's terminal output as
reported, or the conductor's own renders and diffs on the files the owner handed over in `tmp/handoff-1.6.0/`.
Write them into the decisions entry as written below; add nothing else.

1. **Task 19 step 5 (conductor).** `scripts/packaging/render.ts --version 1.6.0` on the real 1.6.0 `SHA256SUMS`.
   `diff -u` of the rendered `Formula/babelgate.rb` against the owner's fixed tap formula, and `diff -ru` of the
   rendered winget manifests against the three files on `microsoft/winget-pkgs` PR #495165: both empty,
   byte-identical. The rendered `desc` is 72 characters; the formula has no `version` line.
2. **Schema 1.9.0 (Task 19 follow-up 3).** `winget validate --manifest` passed for the owner (gate G), and the
   pipeline checks "02. Manifest Validation", "05. Manifest Policy Validation" and "06. Catalog Content
   Verification" on PR #495165 passed, so the pipeline accepts manifest schema 1.9.0.
3. **winget PR #495165.** Checks 01 to 07 passed. "08. Installation Validation" failed on 2026-12-02 (1h 39m;
   its progress log ended `Status: Completed`, then `Error: Failed`). A winget-pkgs moderator (`stephengillie`,
   2026-12-02 20:29Z) wrote: "ERROR: Another scan already in progress, cannot start scan ... Defender race
   condition detected." The PR then carried the labels `Validation-Completed` and `New-Package` and waited for a
   moderator to approve (merge state `BLOCKED`). An earlier bot comment (17:09Z) said the bot was blocked from
   installing one of the installers and that the Installers Scan failed; check 07 shows success in the final
   check list. Not merged at the time of this entry; `winget install` of the published package has not been run.
4. **Defender scan (owner, Windows).** `babelgate-1.6.0-win-x64.zip` downloaded from the release: SHA-256
   `9BAB3F1564C73EC17818DB931540A176AB4DE5C0BBAF58CDE5F797F8F9395736` equals the manifest's `InstallerSha256`.
   Defender (service, antivirus and real-time protection enabled; signatures updated 2026-12-03 23:46) scanned the
   zip and the extracted `babelgate.exe` with `Start-MpScan -ScanType CustomScan`: `Get-MpThreatDetection` showed
   0 detections since the scan started. This is the owner's machine and signatures, not the validation machine's.
5. **`install.ps1` cosign path on Windows (owner).** `install.ps1 -Version 1.6.0 -Dir <tmp>` with cosign 3.1.6
   (winget package `Sigstore.Cosign`) on `PATH`: `Verified OK` twice (the `SHA256SUMS` bundle and the
   `babelgate-1.6.0-win-x64.zip` bundle), `signature verified by cosign (release.yml, keyless)`, `installed
   babelgate 1.6.0`, and the installed `babelgate.exe --version` printed `babelgate 1.6.0`. **Gap found:** winget
   installs cosign as `cosign-windows-amd64.exe` (link in `%LOCALAPPDATA%\Microsoft\WinGet\Links`, no `cosign`
   alias), so `Get-Command cosign` finds nothing and the installer skips verification with the "cosign not found"
   note. The owner copied the file to `cosign.exe` on `PATH` for this run. Fixed by plan Task 21 (say "merged" only
   if Task 21 is merged when you write this; otherwise "planned as plan Task 21").
6. **Homebrew on Linux (owner, `homebrew/brew` Docker image).** Tap commit `e088a99` (formula 1.6.0). The commands
   ran as one `&&` chain, so the `brew audit --strict --new` step exited 0 (its own output was not captured in the
   paste); `brew install` and `brew test` then passed (`babelgate 1.6.0`). macOS not tested. Homebrew added about
   1 GB of dependencies (`glibc`, `gcc`, `binutils`, `linux-headers@6.8` and others) for the 133 MB binary; the
   formula declares no `depends_on`, so Homebrew added them. Not investigated further.
7. **`brew trust`.** The first Docker run stopped with `Refusing to load formula dorrabbkhan/babelgate/babelgate
   from untrusted tap dorrabbkhan/babelgate. Run brew trust ...`. The run only continued after `brew trust
   dorrabbkhan/babelgate`. Not yet checked whether a plain `brew install dorrabbkhan/babelgate/babelgate` is
   refused on a current Homebrew outside that image; if it is, README and site install lines need a `brew trust`
   step (not planned until verified).
8. **Not done yet:** `babelgate presets` on a Windows console from a build of `main` (1.6.0 still prints the em
   dash); macOS Homebrew install; `winget install` of the published package; landing page content check; launch
   post.
