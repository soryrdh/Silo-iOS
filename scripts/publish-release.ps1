$ErrorActionPreference = 'Stop'
$root = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
$ipa = Join-Path $root 'silo-ios\artifacts\Silo-unsigned.ipa'
$repoName = 'Silo-iOS'
$tag = 'build-131'
$title = 'Cellu 60.0 (build 131)'
$notes = 'Cellu 60.0, build 131. The iOS 26 and 27 rows now carry the real Safari user agent shape: Safari freezes the iPhone OS token at 18_6, 18_6_2 or 18_7 and puts the real release, patch included, in Version/ (for example iPhone OS 18_7 ... Version/26.6.1). Every row now puts its full release in Version/; iOS 18 rows keep their release in the OS token. The release parser, capability checks, picker labels and the compatibility-mode device agent read the release from Version/ first. A new UA self-test checks all 47 rows. Cellu 59.5, build 130. Each of the 47 Safari strings now carries 4 identities: 188 identities in all, up from 47. Up to four Cellus can wear one Safari string and still give different canvas and audio readings. Identity numbers move to a new base (2,000 to 2,187), so saved Cellus are migrated onto fresh identities and keep their Safari strings; every old identity number stays spent in the permanent record. Cellu 59.0, build 129. Pool audit: only the 47 iOS releases that Apple really shipped for the iPhone 16, 17 and 18 Pro Max as of 2026-12-25 stay in the pool (20 iOS 18 releases, 20 iOS 26 releases, 7 iOS 27 releases). All 91 invented iOS 27 releases and all invented patch versions are gone. Cellu 58.5, build 128. The pool grows by 91 rows to 191 unique Safari strings and identities, the most the audio gain formula can keep distinct. Each new row has its own iOS 27 release token, so every new Cellu sends a Safari string no earlier Cellu wore, and saved Cellus stay on their positions. Canvas and audio tests pass for all 191 identities. Cellu 58.0, build 127. The injected scripts no longer read as an edited browser: replaced functions print as native code through a clean iframe too, getters refuse a wrong receiver, no patch shadows a prototype member on the instance, and the Surface layer uses the same native method shape. Canvas and audio noise stay in a real phone range for all 100 variants, checked by the canvas and audio tests. Cellu 57.5, build 126. The pool now holds 100 unique Safari strings, one identity each, so a new Cellu always sends a browser string no other Cellu sends. A Safari string any Cellu in the permanent identity record ever wore, even a deleted Cellu, is never handed to a new Cellu. Saved Cellus keep working and are moved off any string that a permanent record already holds. Cellu 57.0, build 125. Every Cellu now uses a different Safari string: the 28 unique strings kept in build 123 each carry one identity instead of two, so the two identities that shared a string are removed and the pool holds 28 identities. Saved Cellus are migrated onto the new identities: each one keeps its Safari string, gets a fresh identity number so its canvas, audio and storage values do not repeat any earlier identity, and a Cellu that shared a string moves to a free string. The permanent record keeps every old identity value and never hands it out again. Cellu 56.5, build 124. A minimized Cellu holds its page and its cut connection more reliably, and a new Cellu no longer burns the variant pool on creation. Cellu 56.0, build 123. Minimize keeps each Cellu frozen and cuts its internet until you come back; the clock takes the exact time zone of the detected IP location; a new Cellu starts on the link saved in Settings > Links.'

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
        $patch = @{ name = $title; body = $notes; make_latest = 'true' } | ConvertTo-Json -Compress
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
        $payload = @{ tag_name = $tag; name = $title; body = $notes; draft = $false; prerelease = $false; make_latest = 'true' } | ConvertTo-Json -Compress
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


