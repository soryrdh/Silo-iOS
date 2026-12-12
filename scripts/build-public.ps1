# Build Cellu when the account has no paid macOS minutes left.
#
# A free GitHub plan runs out of macOS minutes about 200 minutes into a month, and past that a
# job is refused before it starts: "The job was not started because recent account payments
# have failed or your spending limit needs to be increased." GitHub Actions is free and
# unlimited for *public* repositories, so the one way through without paying is to make the
# repository public for the length of the build and put it back afterwards.
#
# Usage:  powershell -NoProfile -ExecutionPolicy Bypass -File scripts\build-public.ps1 [-Owner soryrdh]
#
# What it does, in order: asks the GitHub API for the repository's current visibility, makes it
# public, dispatches .github/workflows/ios.yml on main, polls until the run finishes, downloads
# the IPA, and restores the original visibility whatever happened. It writes the IPA to
# artifacts\build-<n>\Silo-unsigned.ipa and prints its size and md5. It does not publish a
# release or touch the Drive — those stay manual steps, because they are the ones worth
# checking by eye.
#
# The public window is minutes long and the source is visible for all of it. That is the trade
# this script exists to make explicit; do not leave a repository public afterwards.

param(
    [string]$Owner = 'soryrdh',
    [string]$TokenFile = 'github-soryrdh.txt',
    [int]$TimeoutMinutes = 45
)

$ErrorActionPreference = 'Stop'
$root = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
$tok = (Get-Content (Join-Path $root ".secrets\$TokenFile") -Raw).Trim()
$hdr = @{ Authorization = "Bearer $tok"; Accept = 'application/vnd.github+json' }
$repo = "$Owner/Silo-iOS"
$api = "https://api.github.com/repos/$repo"

$before = Invoke-RestMethod -Uri $api -Headers $hdr
"repository now: visibility=$($before.visibility)"

if ($before.visibility -ne 'public') {
    $payload = '{"private":false}'
    $tmp = Join-Path $env:TEMP 'visibility.json'
    [IO.File]::WriteAllText($tmp, $payload, [Text.Encoding]::ASCII)
    try {
        Invoke-RestMethod -Uri $api -Method Patch -Headers $hdr -ContentType 'application/json' -InFile $tmp | Out-Null
    } finally {
        Remove-Item $tmp -ErrorAction SilentlyContinue
    }
    "made public"

    # The runner reads the repository's visibility when it decides whether to
    # hand out a machine, and it can still see the old one for a few seconds
    # after the PATCH. Run #27 died in 3 seconds with 0 steps — the same shape as
    # the spending-limit refusal — because it was dispatched before the switch
    # had landed. Wait until the API agrees, then give it another moment.
    for ($i = 0; $i -lt 20; $i++) {
        Start-Sleep -Seconds 2
        $now = Invoke-RestMethod -Uri $api -Headers $hdr
        if ($now.visibility -eq 'public') { break }
    }
    Start-Sleep -Seconds 10
}

try {
    $body = '{"ref":"main"}'
    $tmp = Join-Path $env:TEMP 'dispatch.json'
    [IO.File]::WriteAllText($tmp, $body, [Text.Encoding]::ASCII)
    try {
        Invoke-RestMethod -Uri "$api/actions/workflows/ios.yml/dispatches" -Method Post -Headers $hdr -ContentType 'application/json' -InFile $tmp | Out-Null
    } finally {
        Remove-Item $tmp -ErrorAction SilentlyContinue
    }
    "dispatched ios.yml"

    Start-Sleep -Seconds 8
    $runs = Invoke-RestMethod -Uri "$api/actions/runs?per_page=1" -Headers $hdr
    $run = $runs.workflow_runs[0]
    "run #$($run.run_number) id=$($run.id)"

    $deadline = (Get-Date).AddMinutes($TimeoutMinutes)
    while ((Get-Date) -lt $deadline) {
        Start-Sleep -Seconds 20
        $run = Invoke-RestMethod -Uri "$api/actions/runs/$($run.id)" -Headers $hdr
        "  [$((Get-Date).ToString('HH:mm:ss'))] $($run.status) / $($run.conclusion)"
        if ($run.status -eq 'completed') { break }
    }
    if ($run.conclusion -ne 'success') {
        # A job that never starts has no log; its reason is an annotation on the
        # job's check run, which is where "no macOS minutes" was found before.
        try {
            $jobs = Invoke-RestMethod -Uri "$api/actions/runs/$($run.id)/jobs?per_page=10" -Headers $hdr
            foreach ($j in $jobs.jobs) {
                "  job $($j.name): $($j.conclusion), $($j.steps.Count) step(s)"
                foreach ($s in $j.steps) { "    step $($s.number) $($s.name): $($s.conclusion)" }
                $notes = Invoke-RestMethod -Uri "https://api.github.com/repos/$repo/check-runs/$($j.id)/annotations" -Headers $hdr
                foreach ($n in $notes) { "    annotation: $($n.message)" }
            }
        } catch {}
        throw "run finished as '$($run.conclusion)'"
    }

    $arts = Invoke-RestMethod -Uri "$api/actions/runs/$($run.id)/artifacts" -Headers $hdr
    $art = $arts.artifacts | Where-Object { $_.name -match 'ipa' } | Select-Object -First 1
    if (-not $art) { throw 'the run produced no IPA artifact' }

    $dir = Join-Path $root "silo-ios\artifacts\build-$($run.run_number)"
    New-Item -ItemType Directory -Force -Path $dir | Out-Null
    $zip = Join-Path $dir 'artifact.zip'
    Invoke-WebRequest -Uri "$api/actions/artifacts/$($art.id)/zip" -Headers $hdr -OutFile $zip
    Expand-Archive -Path $zip -DestinationPath $dir -Force
    $ipa = Get-ChildItem $dir -Filter *.ipa -File | Select-Object -First 1
    if (-not $ipa) { throw 'the artifact contained no .ipa' }
    $h = (Get-FileHash $ipa.FullName -Algorithm MD5).Hash.ToLower()
    "IPA: $($ipa.FullName)"
    "size: $($ipa.Length) bytes"
    "md5:  $h"
} finally {
    if ($before.visibility -ne 'public') {
        $tmp = Join-Path $env:TEMP 'visibility.json'
        [IO.File]::WriteAllText($tmp, '{"private":true}', [Text.Encoding]::ASCII)
        try {
            Invoke-RestMethod -Uri $api -Method Patch -Headers $hdr -ContentType 'application/json' -InFile $tmp | Out-Null
            "restored to private"
        } finally {
            Remove-Item $tmp -ErrorAction SilentlyContinue
        }
    }
}
