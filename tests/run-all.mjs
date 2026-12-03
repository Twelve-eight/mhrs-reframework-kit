#!/usr/bin/env node
// Unified verification suite for mhrs-reframework-kit:
//   1. Runs tools/audit-lua-hooks.mjs --selftest (AST adversarial checks)
//   2. Runs tools/audit-lua-hooks.mjs lua/ (requires exact 17 production Lua scripts with 0 issues)
//   3. Runs positive-control structural privacy, license, binary-asset, and Markdown-link checks

import assert from "node:assert/strict";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { execFileSync, spawnSync } from "node:child_process";
import { fileURLToPath } from "node:url";

const __filename = fileURLToPath(import.meta.url);
const __dirname = path.dirname(__filename);
const REPO_ROOT = path.resolve(__dirname, "..");

const EXPECTED_LUA_FILES = [
  "gu_arena_camp_spiribird.lua",
  "gu_deviant_ex_arena_quests.lua",
  "gu_deviant_gimmicks.lua",
  "gu_deviant_quests.lua",
  "gu_em019_04_stonefist.lua",
  "gu_em057_04_truecharge.lua",
  "gu_em060_04_redhelm.lua",
  "gu_em061_04_snowbaron.lua",
  "gu_em079_04_nightcloak.lua",
  "gu_em081_04_overcharge.lua",
  "gu_em082_04_soulseer.lua",
  "gu_em_motion_hud.lua",
  "gu_manual_deviant_menu.lua",
  "gu_newem_inject.lua",
  "gu_newem_seq_filter.lua",
  "gu_sb_index_guard.lua",
  "gu_stage_patch.lua",
];

// Pure generic structural hygiene detectors (zero personal identifiers or real disk paths).
const CONTENT_RULES = [
  {
    id: "WINDOWS_DRIVE_PATH",
    re: /(?<![A-Za-z0-9_])[A-Za-z]:(?:\\{1,2}|\/)[A-Za-z0-9_.\u4e00-\u9fff]/i,
    samples: [
      String.raw`C:\Users\alice\demo.txt`,
      String.raw`"C:\\Users\\alice\\demo.txt"`,
      String.raw`c:\users\alice\a.txt`,
      "d:/secret/file.txt",
      String.raw`A:\.config\file.txt`,
    ],
  },
  {
    id: "POSIX_USER_HOME_PATH",
    re: /(?:^|[\s"'(=`])\/(?:Users|home)\/[A-Za-z0-9._-]+/i,
    samples: ["path=/Users/alice/work", "dir='/home/bob/project'"],
  },
  {
    id: "STEAM_USERDATA_ID",
    re: /\buserdata(?:\\{1,2}|\/)\d{5,12}\b/i,
    samples: ["path=userdata/12345678/1446780", String.raw`"userdata\\12345678\\1446780"`],
  },
  {
    id: "PRIVATE_WORKSPACE_REF",
    re: /\b(?:MHRS|MHGU)-private\b/i,
    samples: ["see MHRS-private/sample.json", "MHGU-private/out"],
  },
  {
    id: "COPYLEFT_LICENSE",
    re: /\b(?:[LA]?GPL-\d(?:\.\d)?|GPLv[23]|GNU\s+(?:Lesser\s+|Affero\s+)?General\s+Public\s+License)\b/i,
    samples: ["SPDX-License-Identifier: GPL-3.0-only", "GNU General Public License"],
  },
  {
    id: "STEAM_API_DLL",
    re: /\bsteam_api(?:64)?\.dll\b/i,
    samples: ["load steam_api64.dll"],
  },
  {
    id: "SECRET_OR_TOKEN_PATTERN",
    re: /(?:\b(?:gh[pousr]_[A-Za-z0-9]{30,}|github_pat_[A-Za-z0-9_]{20,}|sk-[A-Za-z0-9_-]{20,}|AIza[0-9A-Za-z_-]{30,}|AKIA[0-9A-Z]{16})\b|-----BEGIN (?:[A-Z0-9 ]+ )?PRIVATE KEY-----)/,
    samples: [
      "token=" + "ghp_" + "a".repeat(36),
      "token=" + "github_pat_" + "b".repeat(24),
      "-----BEGIN " + "PRIVATE KEY-----",
      "key=" + "sk-" + "c".repeat(32),
    ],
  },
];

const FORBIDDEN_FILENAME_PATTERNS = [
  /(?:^|[/\\])[^/\\]*_(?:probe|dump|trace)\.lua$/i,
];

const FORBIDDEN_BINARY_EXT = [
  /\.pak$/i,
  /\.dll$/i,
  /\.exe$/i,
  /\.dmp$/i,
  /\.bin$/i,
  /\.arc$/i,
  /\.tex\.\d+$/i,
  /\.user\.\d+$/i,
  /\.scn\.\d+$/i,
  /\.pfb\.\d+$/i,
  /\.motlist\.\d+$/i,
  /\.mesh\.\d+$/i,
  /\.mcol\.\d+$/i,
  /\.ainvm\.\d+$/i,
  /\.rcol\.\d+$/i,
  /\.mdf2\.\d+$/i,
];

const BINARY_MAGICS = [
  { name: "PE_MZ", bytes: Buffer.from("MZ", "ascii"), minLen: 64 },
  { name: "KPKA", bytes: Buffer.from("KPKA", "ascii"), minLen: 4 },
  { name: "RSZ", bytes: Buffer.from("RSZ\0", "ascii"), minLen: 4 },
  { name: "TEX", bytes: Buffer.from("TEX\0", "ascii"), minLen: 4 },
  { name: "ARC", bytes: Buffer.from("ARC\0", "ascii"), minLen: 4 },
  { name: "NSO0", bytes: Buffer.from("NSO0", "ascii"), minLen: 4 },
];

function detectBinaryBuffer(buf) {
  for (const m of BINARY_MAGICS) {
    if (buf.length >= m.minLen && buf.subarray(0, m.bytes.length).equals(m.bytes)) {
      return `magic:${m.name}`;
    }
  }
  if (buf.includes(0)) return "contains:NUL";
  return null;
}

function isInsideRoot(rootDir, targetPath) {
  const rel = path.relative(path.resolve(rootDir), path.resolve(targetPath));
  return rel === "" || (!rel.startsWith("..") && !path.isAbsolute(rel));
}

function stripFencedCodeBlocks(mdText) {
  const lines = mdText.split(/\r?\n/);
  const kept = [];
  let fenceChar = null;
  let fenceLen = 0;
  for (const line of lines) {
    if (!fenceChar) {
      const open = /^\s{0,3}(`{3,}|~{3,})/.exec(line);
      if (open) {
        fenceChar = open[1][0];
        fenceLen = open[1].length;
        kept.push("");
        continue;
      }
      kept.push(line);
    } else {
      const closeRe = fenceChar === "`"
        ? new RegExp(`^\\s{0,3}\`{${fenceLen},}\\s*$`)
        : new RegExp(`^\\s{0,3}~{${fenceLen},}\\s*$`);
      if (closeRe.test(line)) {
        fenceChar = null;
        fenceLen = 0;
      }
      kept.push("");
    }
  }
  return kept.join("\n");
}

function scanMarkdownLinks(mdText, filePath, rootDir) {
  const cleaned = stripFencedCodeBlocks(mdText);
  const broken = [];
  let checked = 0;
  const checkTarget = (rawTarget) => {
    const target = rawTarget.trim().replace(/^<|>$/g, "");
    if (!target || /^(https?:|mailto:|#)/i.test(target)) return;
    if (/^file:/i.test(target)) {
      broken.push(`file:// URI forbidden: (${target})`);
      checked += 1;
      return;
    }
    const cleanTarget = target.split("#")[0];
    if (!cleanTarget) return;
    checked += 1;
    const resolved = path.resolve(path.dirname(filePath), cleanTarget);
    if (!isInsideRoot(rootDir, resolved) || !fs.existsSync(resolved)) {
      broken.push(`(${target})`);
    }
  };
  const inlineRe = /\[(?:[^\[\]]|\[[^\[\]]*\])*\]\(([^)\s]+)(?:\s+"[^"]*")?\)/g;
  let m;
  while ((m = inlineRe.exec(cleaned)) !== null) {
    checkTarget(m[1]);
  }
  const refDefRe = /^\s{0,3}\[[^\]]+\]:\s*(<[^>]+>|\S+)/gm;
  while ((m = refDefRe.exec(cleaned)) !== null) {
    checkTarget(m[1]);
  }
  return { checked, broken };
}

function walkRepo(dir, out = []) {
  for (const ent of fs.readdirSync(dir, { withFileTypes: true })) {
    if (ent.name === ".git" || ent.name === "node_modules") continue;
    const full = path.join(dir, ent.name);
    if (ent.isDirectory()) walkRepo(full, out);
    else out.push(full);
  }
  return out;
}

function runCommandStep(label, args) {
  console.log(`\n=== [${label}] ===`);
  const out = execFileSync(process.execPath, args, {
    cwd: REPO_ROOT,
    encoding: "utf8",
    stdio: ["ignore", "pipe", "pipe"],
  });
  process.stdout.write(out);
  return out;
}

function step1AuditorSelftest() {
  const out = runCommandStep("1/6 Lua AST Auditor --selftest", ["tools/audit-lua-hooks.mjs", "--selftest"]);
  assert.match(out, /SELFTEST PASS:.*engine=lua53-ast/);
}

function step2AuditProductionLua() {
  const luaDir = path.join(REPO_ROOT, "lua");
  const actual = fs.readdirSync(luaDir).filter((f) => f.endsWith(".lua")).sort();
  assert.deepEqual(
    actual,
    EXPECTED_LUA_FILES,
    `lua/ whitelist mismatch: got ${actual.length} file(s) [${actual.join(", ")}]`,
  );
  const out = runCommandStep("2/6 Production Lua AST Audit (17/17)", ["tools/audit-lua-hooks.mjs", "lua/"]);
  assert.match(out, /AUDIT PASS: 0 issues across 17 Lua file\(s\) \(engine=lua53-ast\)/);
}

function step3GuardCouplingCheck() {
  console.log("\n=== [3/6 Save-Guard Runtime Coupling Static Check] ===");
  const guardSrc = fs.readFileSync(path.join(REPO_ROOT, "lua", "gu_sb_index_guard.lua"), "utf8");
  const injectSrc = fs.readFileSync(path.join(REPO_ROOT, "lua", "gu_newem_inject.lua"), "utf8");
  assert.match(
    guardSrc,
    /_G\.GU_SB_INDEX_GUARD\s*=/,
    "gu_sb_index_guard.lua must export _G.GU_SB_INDEX_GUARD",
  );
  assert.match(
    injectSrc,
    /_G\.GU_SB_INDEX_GUARD/,
    "gu_newem_inject.lua must inspect _G.GU_SB_INDEX_GUARD",
  );
  assert.match(
    injectSrc,
    /local\s+function\s+is_save_guard_armed\s*\(/,
    "gu_newem_inject.lua must define is_save_guard_armed()",
  );
  assert.match(
    injectSrc,
    /MAX_CUSTOM_ENTITIES\s*=\s*12\b/,
    "gu_newem_inject.lua must enforce MAX_CUSTOM_ENTITIES = 12",
  );
  console.log("GUARD COUPLING PASS: _G.GU_SB_INDEX_GUARD export/check + 12-entity cap verified");
}

function step4CompliancePositiveControlAndRepoScan() {
  console.log("\n=== [4/6 Positive-Control Structural Compliance & Binary Scan] ===");

  // Positive control: prove every detector catches synthetic violations BEFORE trusting 0-hit repo results.
  for (const rule of CONTENT_RULES) {
    for (const sample of rule.samples) {
      assert.ok(
        rule.re.test(sample),
        `Positive control FAILED for ${rule.id} on synthetic sample: ${sample}`,
      );
    }
  }
  assert.ok(
    FORBIDDEN_FILENAME_PATTERNS.some((re) => re.test("lua/demo_probe.lua")),
    "Positive control FAILED for forbidden filename detector",
  );
  assert.ok(
    FORBIDDEN_BINARY_EXT.some((re) => re.test("natives/test.tex.28")),
    "Positive control FAILED for forbidden binary extension detector",
  );
  assert.equal(detectBinaryBuffer(Buffer.from("KPKA\x04\x00\x00\x00")), "magic:KPKA");
  assert.equal(detectBinaryBuffer(Buffer.from("abc\x00def")), "contains:NUL");
  assert.equal(detectBinaryBuffer(Buffer.from("plain utf8 text\n")), null);
  console.log(`POSITIVE CONTROL PASS: ${CONTENT_RULES.length}/${CONTENT_RULES.length} content rules + filename/ext/magic/NUL guards verified`);

  const allFiles = walkRepo(REPO_ROOT).sort();
  const violations = [];

  for (const full of allFiles) {
    const rel = path.relative(REPO_ROOT, full).replace(/\\/g, "/");
    for (const re of FORBIDDEN_FILENAME_PATTERNS) {
      if (re.test(rel)) violations.push(`FORBIDDEN_FILE ${rel}`);
    }
    for (const re of FORBIDDEN_BINARY_EXT) {
      if (re.test(rel)) violations.push(`FORBIDDEN_BINARY_EXT ${rel}`);
    }
    const rawBuf = fs.readFileSync(full);
    const binHit = detectBinaryBuffer(rawBuf);
    if (binHit) violations.push(`FORBIDDEN_BINARY_DATA[${binHit}] ${rel}`);

    // Skip this test file's own synthetic positive-control sample strings; scan all production/doc files strictly.
    if (rel === "tests/run-all.mjs") continue;
    const text = rawBuf.toString("utf8");
    const lines = text.split(/\r?\n/);
    for (let i = 0; i < lines.length; i++) {
      for (const rule of CONTENT_RULES) {
        if (rule.re.test(lines[i])) {
          violations.push(`[${rule.id}] ${rel}:${i + 1}: ${lines[i].trim().slice(0, 120)}`);
        }
      }
    }
  }

  if (violations.length > 0) {
    for (const v of violations) console.error("COMPLIANCE FAIL:", v);
    assert.fail(`Compliance scan failed with ${violations.length} violation(s)`);
  }
  console.log(`COMPLIANCE PASS: 0 leaks across ${allFiles.length} repository file(s)`);
}

function step5MarkdownLinksCheck() {
  console.log("\n=== [5/6 Local Markdown Link Integrity Check] ===");
  // Positive control: prove link scanner catches broken targets, sibling-dir escape, and file:// URIs,
  // while ignoring links inside fenced code blocks.
  const dummyFile = path.join(REPO_ROOT, "README.md");
  const posCtrlMd = [
    "[missing](./__nonexistent_control__.md)",
    `[sibling](../${path.basename(REPO_ROOT)}-sibling/secret.md)`,
    "[fileuri](file:///tmp/x.md)",
    "[`arr[0]`](./__nested_bracket_missing__.md)",
    `[ref-escape]: ../${path.basename(REPO_ROOT)}-sibling/ref.md`,
    "```md",
    "~~~",
    "[ignored-in-fence](./__not_checked__.md)",
    "```",
    "[after-fence-missing](./__after_fence_missing__.md)",
  ].join("\n");
  const posCtrl = scanMarkdownLinks(posCtrlMd, dummyFile, REPO_ROOT);
  assert.equal(posCtrl.checked, 6, `Link positive control expected 6 checked, got ${posCtrl.checked}`);
  assert.equal(posCtrl.broken.length, 6, `Link positive control expected 6 broken, got ${posCtrl.broken.length}`);

  const mdFiles = walkRepo(REPO_ROOT).filter((f) => f.endsWith(".md")).sort();
  const broken = [];
  let checked = 0;

  for (const full of mdFiles) {
    const rel = path.relative(REPO_ROOT, full).replace(/\\/g, "/");
    const text = fs.readFileSync(full, "utf8");
    const res = scanMarkdownLinks(text, full, REPO_ROOT);
    checked += res.checked;
    for (const b of res.broken) broken.push(`${rel} -> ${b}`);
  }

  if (broken.length > 0) {
    for (const b of broken) console.error("BROKEN LINK:", b);
    assert.fail(`Found ${broken.length} broken local Markdown link(s)`);
  }
  console.log(`MARKDOWN LINKS PASS: ${checked} local link(s) verified across ${mdFiles.length} Markdown file(s) (positive control 6/6)`);
}

function step6AuditorEmptyDirCheck() {
  console.log("\n=== [6/6 Lua AST Auditor CLI Empty-Dir Fail-Closed Check] ===");
  const emptyDir = fs.mkdtempSync(path.join(os.tmpdir(), "mhrs-kit-empty-"));
  try {
    const res = spawnSync(process.execPath, ["tools/audit-lua-hooks.mjs", emptyDir], {
      cwd: REPO_ROOT,
      encoding: "utf8",
      stdio: ["ignore", "pipe", "pipe"],
    });
    assert.notEqual(
      res.status,
      0,
      `Expected audit-lua-hooks.mjs on empty dir to exit non-zero, got status=${res.status}\nstdout=${res.stdout}\nstderr=${res.stderr}`,
    );
    console.log(`CLI EMPTY-DIR FAIL-CLOSED PASS: exit status=${res.status}`);
  } finally {
    fs.rmSync(emptyDir, { recursive: true, force: true });
  }
}

step1AuditorSelftest();
step2AuditProductionLua();
step3GuardCouplingCheck();
step4CompliancePositiveControlAndRepoScan();
step5MarkdownLinksCheck();
step6AuditorEmptyDirCheck();
console.log("\nALL TESTS PASS: mhrs-reframework-kit 100% clean & verified.");
