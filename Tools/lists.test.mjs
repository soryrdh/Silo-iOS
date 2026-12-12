// Guards the one translation that broke pages in build #53 / 45.0 (build #54).
//
// Tools/lists.mjs turns `||host^` rules into content-blocker rules. A WebKit
// content blocker cannot name a path, so `||host/path` can only be dropped: the
// host alone would block every request to that host, which is what shipped in
// 45.0 — github.com, jsdelivr.net, googleapis.com, amazon.com, microsoft.com and
// 4,900 more were blocked whole, and the pages that load anything from them
// stopped loading fully. This test pins both halves of the fix: the converter
// drops a path rule, and the file that ships carries none of the widened hosts.
//
// Usage: node Tools/lists.test.mjs   (runs in CI before the build, and by hand)

import { readFileSync, writeFileSync, mkdirSync, rmSync } from "node:fs";
import { spawnSync } from "node:child_process";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";

const here = dirname(fileURLToPath(import.meta.url));
const repo = join(here, "..");
let failures = 0;

function ok(name, condition, detail = "") {
  if (condition) {
    console.log(`PASS  ${name}`);
  } else {
    failures += 1;
    console.log(`FAIL  ${name}${detail ? " — " + detail : ""}`);
  }
}

// ---- 1. The converter, on a small fixture, one line per decision it makes.

const fixture = [
  "! a fixture: every line below is a rule shape the real lists contain",
  "||github.com/_private/browser/stats",        // a path rule        -> dropped
  "||linkedin.com/tscp-serving/",               // a path rule        -> dropped
  "||paths.example^/track.gif",                 // boundary + path    -> dropped
  "||doubleclick.net^",                         // whole host         -> kept, all types
  "||tracker.example^$script",                  // whole host, script -> kept, s
  "||xhr.example^$xmlhttprequest",              // whole host, xhr    -> kept, r
  "||pixel.example^$third-party",               // third-party only   -> kept, all types
  "||doc.example^$document",                    // document type      -> dropped
  "||domain.example^$domain=site.example",      // constrained        -> dropped
  "*.wild.example",                             // bare host, wildcard-> kept
  "bare-host.example",                          // bare host          -> kept
  "bad^/path.example",                          // caret in a host    -> dropped
].join("\n");

const work = join(here, `.lists-test-${process.pid}`);
const out = join(work, "rules.txt");
try {
  mkdirSync(work, { recursive: true });
  writeFileSync(join(work, "fixture.txt"), fixture + "\n", "utf8");
  const run = spawnSync(process.execPath,
    [join(here, "lists.mjs"), out, "1000", join(work, "fixture.txt")],
    { stdio: "inherit" });
  ok("lists.mjs runs on the fixture", run.status === 0, `exit ${run.status}`);

  const text = readFileSync(out, "utf8");
  const hosts = new Map(); // host -> Set of type keys
  for (const line of text.split("\n")) {
    if (!line || line.startsWith("#") || line.startsWith("!")) continue;
    const bar = line.indexOf("|");
    if (bar === -1) continue;
    for (const host of line.slice(bar + 1).split(" ")) {
      if (!host) continue;
      let set = hosts.get(host);
      if (!set) { set = new Set(); hosts.set(host, set); }
      set.add(line.slice(0, bar));
    }
  }
  const types = (host) => (hosts.has(host) ? [...hosts.get(host)].sort().join(",") : "absent");

  ok("a path rule is dropped (github.com)", types("github.com") === "absent", types("github.com"));
  ok("a path rule is dropped (linkedin.com)", types("linkedin.com") === "absent", types("linkedin.com"));
  ok("a boundary and then a path is dropped", types("paths.example") === "absent", types("paths.example"));
  ok("a caret inside a bare host is dropped", types("bad^") === "absent" && !hosts.has("bad"),
     `bad^=${types("bad^")} bad=${types("bad")}`);
  ok("a whole host is kept, all types", types("doubleclick.net") === "*", types("doubleclick.net"));
  ok("a script-only host stays script-only", types("tracker.example") === "s", types("tracker.example"));
  ok("an xhr-only host stays xhr-only", types("xhr.example") === "r", types("xhr.example"));
  ok("a third-party host is kept, all types", types("pixel.example") === "*", types("pixel.example"));
  ok("a document rule is dropped", types("doc.example") === "absent", types("doc.example"));
  ok("a domain-constrained rule is dropped", types("domain.example") === "absent", types("domain.example"));
  ok("a wildcard host is kept as the domain", types("wild.example") === "*", types("wild.example"));
  ok("a bare host is kept", types("bare-host.example") === "*", types("bare-host.example"));
  ok("the count in the header matches the rules written",
     text.includes("!domains " + [...hosts.values()].reduce((n, s) => n + 1, 0)),
     text.split("\n").find((l) => l.startsWith("!domains")) ?? "no header");
} finally {
  rmSync(work, { recursive: true, force: true });
}

// ---- 2. The file that actually ships carries no widened host.

const shipped = readFileSync(join(repo, "Silo/Resources/easylist-rules.txt"), "utf8");
const shippedHosts = new Set();
for (const line of shipped.split("\n")) {
  if (!line || line.startsWith("#") || line.startsWith("!")) continue;
  const bar = line.indexOf("|");
  if (bar === -1) continue;
  for (const host of line.slice(bar + 1).split(" ")) if (host) shippedHosts.add(host);
}

const widened = ["github.com", "jsdelivr.net", "googleapis.com", "gstatic.com", "cloudflare.com",
  "amazon.com", "amazonaws.com", "linkedin.com", "microsoft.com", "apple.com", "nytimes.com",
  "wikipedia.org", "stripe.com", "paypal.com", "reddit.com", "chatgpt.com", "netflix.com",
  "dropbox.com", "zoom.us", "instagram.com", "youtube.com", "1.1.1.1"];
const still = widened.filter((h) => shippedHosts.has(h));
ok("no host that only a path rule named is blocked whole", still.length === 0, still.join(", "));

const trackers = ["doubleclick.net", "googlesyndication.com", "google-analytics.com", "adnxs.com",
  "criteo.com", "scorecardresearch.com", "taboola.com", "outbrain.com", "pubmatic.com", "hotjar.com"];
const missing = trackers.filter((h) => !shippedHosts.has(h));
ok("the ad lists are still in the file", missing.length === 0, missing.join(", "));
ok("the file is still a full list", shippedHosts.size >= 80000, `${shippedHosts.size} hosts`);

console.log();
if (failures === 0) {
  console.log("ALL RULE CHECKS PASS");
} else {
  console.log(`${failures} RULE CHECK(S) FAILED`);
  process.exitCode = 1;
}
