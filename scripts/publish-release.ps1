$ErrorActionPreference = 'Stop'
$root = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
$ipa = Join-Path $root 'silo-ios\artifacts\Silo-unsigned.ipa'
$repoName = 'Silo-iOS'
$tag = 'build-121'
$title = 'Cellu 73.0 (build 121)'
$notes = 'Cellu 73.0, build 121. Every replaced getter now refuses a wrong receiver with a type error, as a real browser getter does. Clipboard, permissions and the WebGPU switch no longer shadow the object they came from. Cellu 72.5, build 120. Fingerprint''s browser check no longer reads a Cellu as an edited browser. The Surface layer no longer puts an own toString function on any replaced function, and its getters and methods now have native shape, name, length and native printed text instead of plain JavaScript functions. Every replacement also answers a call made through another frame''s clean toString as native code, so the cross-frame check no longer sees the edit. Cellu 72.0, build 119. A Cloudflare or AWS WAF challenge header now only starts the check watch; it no longer marks the browser check failed the moment the header arrives. A check passes when the real page settles and fails only when the watch runs out with the wall still there. Ordinary pages such as fingerprint.com no longer start the 25-second watch: the app no longer treats the mere presence of a check script on a page as a wall. The Cellu keeps its full persona, and no failed check steps down to plain WebKit. Cellu 71.5, build 118. A new Cellu now starts on the home link saved in Settings > Links instead of a fixed address. The same saved link is kept for tapped links in notes. Cellu 71.0, build 117. The Trustpilot read works again. Workers are patched through the navigator prototype that exists in a worker, so the worker seal no longer closes every worker at start. The Trustpilot reader also no longer mistakes a real Trustpilot page that names the WAF script for the check page. Cellu 70.5, build 116. The seal no longer leaves a custom property on any wrapper function, so a page that lists function properties finds nothing extra. The text and font layer is checked through its own font rectangle, so a working text patch is not applied twice, and the GPU and audio-latency wrappers keep the same answer when the seal re-applies them. The seal no longer asks for a spoofed core count in compatibility mode, where the core patch is off. Its repaired functions print as native code, so a page that checks function source finds nothing. Cellu 70.0, build 115. The old combined script builders are removed, so the layered scripts are the only source for every Cellu page. The seal script now also checks and repairs the text, font, GPU and audio-latency layers. Cellu 69.5, build 114. More layers now protect every Cellu page. The identity script is cut into independent layer scripts, each with its own helper, so one broken layer cannot stop the others. A separate seal script checks the user agent, platform, language, time zone, cores and bridge, repairs them if a page puts a native value back, and closes the page to about:blank if it still cannot agree. The app also reads those values after load and repairs or closes the page. A failed browser check no longer steps down to the chosen agent on WebKit surfaces or to plain WebKit; the Cellu keeps its full identity. Workers fail closed instead of falling back to a native unpatched worker, and a worker stops itself if its identity did not apply. Canvas, audio, storage and WebRTC patches fail closed instead of leaving real phone values, and the app bridge stops the page if it cannot be hidden. Cellu 69.0, build 113. All 988 variants are now different value by value, so no new Cellu can match a past one on a variant detail. Storage offset and daily fill no longer repeat every 38 ids; canvas density now has 988 distinct hundredths-of-a-percent values instead of 13 whole percents; audio drift and gain have 988 distinct values in billionths instead of 40 and 201; and every variant has its own audio base latency. A modern fingerprint agent that skips canvas and audio readback on Safari still receives this variant''s own values through span font-preference boxes (scaled by its unique text shift) and AudioContext.baseLatency, so its visitor ID no longer links two Cellus through shared pieces. The live shelf check and the permanent record compare every new detail, and old record rows still decode. Cellu 68.5, build 112. Browser checks are no longer tripped by Cellu itself. Rules no longer block the check vendors that pages load their own checks from (DataDome, PerimeterX, hCaptcha, reCAPTCHA, Arkose, GeeTest, Fingerprint and Cloudflare Turnstile), so a check keeps its script. The quiet hook that closes connections when a Cellu is minimized now has the shape of a native function, so its masking cannot be seen. A check that paints late, changes its title or address in place, or runs embedded in a page is now noticed, answered plainly and watched, and a check that clears after the wait is reported as passed. Cellu 68.0, build 111. A minimized Cellu still sends and receives nothing: before its page is suspended, a quiet hook closes its open WebSockets, event streams, fetch and XHR requests, frames and workers, and the dead proxy stops every new connection. A Cellu whose page died while it was minimized loads its page again when it is opened instead of showing a blank view. Cellu 67.5, build 110. Closing and opening a Cellu no longer refreshes its page: the page stays in memory with its data, scroll and history, and reopening it does not load the same address again. The Cellu still stops its page and cuts its internet while it is minimized. Cellu 67.0, build 109. No retired visitor ID is repeated: when a Cellu takes a new identity its old app visitor ID and its old Trustpilot visitor ID are retired for good, and its Trustpilot block is cleared; a Trustpilot read that returns a retired ID or an ID another Cellu wears makes the Cellu take a new identity and read again, and after three tries the block shows a failure instead of the old ID. Cellu 66.5, build 108. The Trustpilot read leaves by the Cellu''s own proxy, fills the phone''s real screen in its hidden web view, and sends its answer back through a prompt the app answers itself, so the page keeps no app bridge. The Trustpilot block reads the visitor ID that Trustpilot''s own Fingerprint Pro check keeps in sessionStorage["TP.fp"] on the page, with all the values of that result (visitor found, request ID, confidence revision, agent version). The bundled fingerprint agent runs only as the fallback when the page keeps none. The business scores and the profile identity are still not stored. The permanent Cellu record keeps the Cellu fingerprint together with the Trustpilot fingerprint, and every variant detail is compared with every past Cellu. Unsigned IPA for sideloading.'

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


