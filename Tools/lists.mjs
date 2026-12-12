// Builds the one rule file Cellu bundles, from several public lists (build #53).
//
// EasyList, EasyPrivacy and Peter Lowe's server list are read together, keep only
// the part a WebKit content blocker can express (||host^ plus resource-type
// modifiers), and are written as one file with duplicate hosts removed. The
// conversion rules are the same ones Tools/easylist.mjs documents: a rule that
// would block MORE than its source asked for is dropped, never approximated.
//
// The rule that matters most here is the path (build #54). `||host/path` names
// one endpoint, and a content blocker cannot say "this path only": keeping the
// host would block every request to that host. Build #53 truncated the path, so
// 4,912 whole-host blocks were shipped that no list asked for - github.com,
// jsdelivr.net, googleapis.com, amazon.com, microsoft.com and 4,900 more - and
// the pages that load anything from them stopped loading fully. A rule is now
// kept only when it names nothing beyond the host boundary: `||host` or
// `||host^`. Anything with a path is dropped.
//
// Usage: bun Tools/lists.mjs <out.txt> <maxDomains> <source> [source...]
//   <source> is a file path; a file of bare hosts (Peter Lowe's plain list) is
//   accepted as well as Adblock syntax.

import { readFileSync, writeFileSync } from "node:fs";

const [, , output, maxArg, ...inputs] = process.argv;
if (!output || !maxArg || inputs.length === 0) {
  console.error("usage: bun Tools/lists.mjs <out.txt> <maxDomains> <source> [source...]");
  process.exit(1);
}
const maxDomains = Number(maxArg);

const TYPE_MAP = {
  script: "s",
  image: "i",
  stylesheet: "c",
  media: "m",
  popup: "p",
  font: "f",
  xmlhttprequest: "r",
};

const CONSTRAINING = /^(domain=|~domain=|~third-party|third-party$)/;
const UNSUPPORTED = new Set([
  "document", "subdocument", "csp", "rewrite", "redirect", "redirect-rule",
  "generichide", "elemhide", "specifichide", "genericblock", "badfilter",
  "websocket", "webrtc", "object", "object-subrequest", "other", "important",
  "match-case", "collapse", "removeparam", "inline-script", "inline-font",
  "empty", "mp4", "permissions", "urltransform", "header", "method",
]);

const HOST = /^[a-z0-9]([a-z0-9-]*[a-z0-9])?(\.[a-z0-9]([a-z0-9-]*[a-z0-9])?)+$/;
const IPV4 = /^\d{1,3}(\.\d{1,3}){3}$/;

function fromAdblock(line) {
  if (!line.startsWith("||")) return null;
  if (line.startsWith("@@")) return null;
  if (line.includes("#") || line.includes("|", 2)) return null;

  let body = line.slice(2);
  let modifiers = "";
  const dollar = body.indexOf("$");
  if (dollar !== -1) {
    modifiers = body.slice(dollar + 1);
    body = body.slice(0, dollar);
  }

  const cut = body.search(/[\^/]/);
  const host = (cut === -1 ? body : body.slice(0, cut)).toLowerCase();
  // Nothing may follow the host but the `^` boundary itself. A path is not
  // expressible, and keeping the host alone would block more than the source
  // asked for, so the rule is dropped (build #54).
  const rest = cut === -1 ? "" : body.slice(cut);
  if (rest !== "" && rest !== "^") return null;
  if (!host || host.includes("*")) return null;
  if (!HOST.test(host) && !IPV4.test(host)) return null;

  if (!modifiers) return { domain: host, types: "*" };

  const parts = modifiers.split(",").map((p) => p.trim()).filter(Boolean);
  const types = new Set();
  for (const part of parts) {
    if (part === "third-party") continue;
    if (CONSTRAINING.test(part)) return null;
    if (part.startsWith("~")) return null;
    if (UNSUPPORTED.has(part)) return null;
    const mapped = TYPE_MAP[part];
    if (!mapped) return null;
    types.add(mapped);
  }
  if (types.size === 0) return { domain: host, types: "*" };
  return { domain: host, types: [...types].sort().join("") };
}

function fromHostLine(line) {
  let host = line.trim().toLowerCase();
  if (!host || host.startsWith("#") || host.startsWith("!") || host.startsWith("[")) return null;
  if (host.startsWith("||")) return fromAdblock(host);
  host = host.replace(/^\*\./, "").replace(/^\|+/, "");
  // A bare-host source names no path, so a caret or a slash means the line is
  // not one this file can honour: cutting it back to the host would block the
  // whole host where the source blocked one endpoint (build #54).
  if (host.includes("^") || host.includes("/")) return null;
  if (!host || host.includes("*")) return null;
  if (!HOST.test(host) && !IPV4.test(host)) return null;
  return { domain: host, types: "*" };
}

// types key -> ordered set of hosts. "*" is kept apart from "s"/"i"/"r": a host
// listed once as a script blocker must not silently become an all-type block.
const buckets = new Map();
let total = 0;

for (const path of inputs) {
  const text = readFileSync(path, "utf8").replace(/\r\n/g, "\n");
  for (const raw of text.split("\n")) {
    const line = raw.trim();
    if (!line || line.startsWith("!") || line.startsWith("#")) continue;
    const rule = line.startsWith("||") ? fromAdblock(line) : fromHostLine(line);
    if (!rule) continue;
    if (total >= maxDomains && !buckets.get(rule.types)?.has(rule.domain)) break;
    let set = buckets.get(rule.types);
    if (!set) { set = new Set(); buckets.set(rule.types, set); }
    if (!set.has(rule.domain)) { set.add(rule.domain); total += 1; }
  }
  console.log("read", path, "->", total, "hosts so far");
}

const keys = [...buckets.keys()].sort((a, b) => (a === "*" ? 1 : b === "*" ? -1 : a.localeCompare(b)));
const body = keys
  .filter((key) => buckets.get(key).size > 0)
  .map((key) => key + "|" + [...buckets.get(key)].sort().join(" "))
  .join("\n");

const header = [
  "# EasyList + EasyPrivacy + Peter Lowe for Cellu - generated by Tools/lists.mjs, do not edit by hand.",
  "# Rules: ||host^ with only modifiers a WebKit content blocker can honour.",
  "!version " + new Date().toISOString().slice(0, 10),
  "!domains " + total,
].join("\n");

writeFileSync(output, header + "\n" + body + "\n", "utf8");
console.log("wrote", output, total, "hosts");
