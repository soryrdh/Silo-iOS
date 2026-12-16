$ErrorActionPreference = 'Stop'
$root = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
$ipa = Join-Path $root 'silo-ios\artifacts\Silo-unsigned.ipa'
$repoName = 'Silo-iOS'
$tag = 'build-78'
$title = 'Cellu 52.5 (build 78)'
$notes = 'Cellu 52.5, build 78. No page falls back to the real phone. (1) A Cellu whose proxy is missing, has no address or has a bad port refuses to open a page, so traffic never leaves on the phone connection. (2) A page is held until the exit country is known: Checking exit region is shown, there is no two-second timeout, and a failed probe says so with Try again. A Cellu with detect off uses a fixed neutral persona. (3) Every ISO country and Kosovo has a persona in the table, and a country still unknown gets English with the probe own zone. (4) The probe asks only this account own server; the third-party IP endpoints are gone. (5) With the privacy layer off, the leak patches still run: WebRTC, app bridge, surface tells, clipboard, plugins, clock and language; the switch controls only phone claims. Unsigned IPA for sideloading.'

$accounts = @(
    @('aloayeigueh-stack', 'github-old.txt'),
    @('n2dckjj6nn-arch',   'github-new.txt'),
    @('ALoayyeee',         'github-chat-3-2026-12-12.txt'),
    @('soryrdh',           'github-soryrdh.txt')
)

foreach ($a in $accounts) {
    $owner = $a[0]
    $tok = (Get-Content (Join-Path $root ".secrets\$($a[1])") -Raw).Trim()
    $hdr = @{ Authorization = "Bearer $tok"; Accept = 'application/vnd.github+json' }
    "=== $owner ==="

    $existing = $null
    try {
        $existing = Invoke-RestMethod -Uri "https://api.github.com/repos/$owner/$repoName/releases/tags/$tag" -Headers $hdr
        "  release $tag already exists (id $($existing.id)), reusing"
        # The tag can be left from an older build, so the title and the notes are
        # written again: a release whose name says another version is a lie.
        $patch = @{ name = $title; body = $notes } | ConvertTo-Json -Compress
        $tmpPatch = Join-Path $env:TEMP "relpatch-$owner.json"
        [IO.File]::WriteAllText($tmpPatch, $patch, [Text.Encoding]::ASCII)
        try {
            $existing = Invoke-RestMethod -Uri "https://api.github.com/repos/$owner/$repoName/releases/$($existing.id)" -Method Patch -Headers $hdr -ContentType 'application/json' -InFile $tmpPatch
            "  title set to $($existing.name)"
        } finally {
            Remove-Item $tmpPatch -ErrorAction SilentlyContinue
        }
    } catch { }

    if (-not $existing) {
        $payload = @{ tag_name = $tag; name = $title; body = $notes; draft = $false; prerelease = $false } | ConvertTo-Json -Compress
        $tmp = Join-Path $env:TEMP "rel-$owner.json"
        [IO.File]::WriteAllText($tmp, $payload, [Text.Encoding]::ASCII)
        try {
            $existing = Invoke-RestMethod -Uri "https://api.github.com/repos/$owner/$repoName/releases" -Method Post -Headers $hdr -ContentType 'application/json' -InFile $tmp
            "  created release $($existing.id) -> $($existing.html_url)"
        } finally {
            Remove-Item $tmp -ErrorAction SilentlyContinue
        }
    }

    $assets = Invoke-RestMethod -Uri "https://api.github.com/repos/$owner/$repoName/releases/$($existing.id)/assets" -Headers $hdr
    $have = $assets | Where-Object { $_.name -eq 'Silo-unsigned.ipa' }
    if ($have) {
        "  asset already present: $($have.size) bytes, deleting and replacing"
        Invoke-RestMethod -Uri "https://api.github.com/repos/$owner/$repoName/releases/assets/$($have.id)" -Method Delete -Headers $hdr
    }

    $uploadUrl = "https://uploads.github.com/repos/$owner/$repoName/releases/$($existing.id)/assets?name=Silo-unsigned.ipa"
    $up = Invoke-RestMethod -Uri $uploadUrl -Method Post -Headers $hdr -ContentType 'application/octet-stream' -InFile $ipa
    "  uploaded $($up.name) $($up.size) bytes state=$($up.state)"
    "  url: $($up.browser_download_url)"
}


