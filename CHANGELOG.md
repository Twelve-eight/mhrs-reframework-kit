# Changelog

All notable changes to `mhrs-reframework-kit` are documented in this file.

## [1.0.1] - 2026-12-03

### Added
- **Hard Save-Guard Runtime Coupling (`_G.GU_SB_INDEX_GUARD`)**:
  - `lua/gu_sb_index_guard.lua` now exports and maintains `_G.GU_SB_INDEX_GUARD` (`loaded`, `enabled`, `dry_run`, `design_cap = 116`, `installed`, `total`, `missing`, `hook_errors`, `gave_up`, `active`) on load, after every `install_pending()`, and when `gave_up` flips true, and displays a prominent UI warning listing unresolved target keys whenever installation is incomplete.
  - `lua/gu_newem_inject.lua` now enforces `is_save_guard_armed()` (`_G.GU_SB_INDEX_GUARD.active == true`) across live injection (`run_all`, `re.on_frame`, and all live GUI/shell/prefab hooks), handles `autorun/` load order cleanly via a startup grace window and active-retry wait, and fails closed with single-shot logging + UI warning if the guard is missing, disabled, in `dry_run`, or `gave_up` (`dry_run = true` remains allowed for read-only inspection).
- **Fail-Closed `entities.json` Loading & 12-Entity Cap (`lua/gu_newem_inject.lua`)**:
  - Wrapped `json.load_file("gu_newem/entities.json")` in `pcall` with strict structural/index validation and enforced `#ENTITIES <= 12` (`EnemyTypeIndex 116..127`, within the 128-bit `BitSetFlag` ceiling); any parse or schema error forces `CONFIG.enabled = false` and retains the built-in entry for read-only inspection only.
- **Clean-Room Save Guard Evidence Handbook (`docs/practice/17-save-guard-evidence.md`)**:
  - Added handbook `17` (bringing `docs/practice/` to 10 handbooks, `08`–`17`) covering save-file vs. per-session runtime arrays, all 6 hooked `System.Void` writers with TDB v71 / x64 disassembly RVAs explicitly graded `[U]` in this standalone asset-free repository, omitted-method justifications, and `_G.GU_SB_INDEX_GUARD` coupling semantics.
- **Test Suite Hardening (`tests/run-all.mjs`)**:
  - Added `SECRET_OR_TOKEN_PATTERN` compliance rule with dynamically constructed synthetic positive controls, static guard-coupling verification (`_G.GU_SB_INDEX_GUARD` export/check), and an empty-directory fail-closed CLI negative test for `tools/audit-lua-hooks.mjs`.

### Changed
- **Upgraded Static Auditor Capabilities**: Synced `tools/audit-lua-hooks.mjs` and `tools/lua53-ast.mjs` byte-identically with `rise-to-gu` v1.3.1 — adds SDK alias & bracket-index tracking, strict Lua 5.3 short-string escape validation, **76/76** built-in adversarial self-tests, and fail-closed non-zero exit (`2`) on empty/zero-Lua or missing target paths.
- **Documentation & Comment Alignment**:
  - Updated `README.md` Quick Start to mandate installing `gu_sb_index_guard.lua` (`dry_run = false`) first, clarified `lua53-ast.mjs` syntax-level scope, exact compliance scanner rule coverage, `gu_sb_index_guard.lua` fail-closed boundary (`idx >= 116` / unparseable fails closed; unresolved live `stores` permits `idx < 116`), per-session `log_<session>.json` pruning, and non-destructive runtime wording.
  - Updated `docs/practice/README.md` to index 10 handbooks (`08`–`17`) with an explicit scope note for historical offline asset filenames cited in handbooks `08`–`16`.
  - Updated `lua/gu_manual_deviant_menu.lua` save-safety notice from `index >= 120` to `custom entities (index >= 116)`, fixed `gu_index_guard.lua` typo in `lua/gu_newem_inject.lua`, and cleaned up legacy/private comment references in `gu_sb_index_guard.lua` and `gu_newem_inject.lua`.

## [1.0.0] - 2026-12-02

### Added
- **Production REFramework Lua Runtime Framework (`lua/`, 17 scripts)**:
  - Save safety & entity slot core: `gu_sb_index_guard.lua` (fail-closed `EnemyTypeIndex >= 116` save guard), `gu_newem_inject.lua` (non-destructive custom entity slot registration `116..127` with main-thread `:add_ref_permanent()` string prewarm and paired quest unload), `gu_newem_seq_filter.lua` (`entities.json`-driven sequence filter bridge).
  - Multi-slot stage & venue runtime: `gu_stage_patch.lua` (per-quest stage folder router with `ORIG_FOLDER_NAMES` safe restore, minimap hot-swap, and Track-B `EnemyManagerMapUserData` navigation alignment), `gu_arena_camp_spiribird.lua` (single script-lifetime `via.Prefab` camp Rainbow Spiribird reuse).
  - Combat mechanics, quest & HUD modules: `gu_deviant_gimmicks.lua` (data-driven combat mechanics + `EmSpecies` shell bridge), `gu_deviant_ex_arena_quests.lua` (18 arena quests with main-thread destination UI prewarm), `gu_deviant_quests.lua`, `gu_manual_deviant_menu.lua` (opt-in manual-play quest selector), `gu_em_motion_hud.lua` (read-only motion source HUD).
  - Seven dedicated custom-entity combat controllers: `gu_em019_04_stonefist.lua`, `gu_em057_04_truecharge.lua`, `gu_em060_04_redhelm.lua`, `gu_em061_04_snowbaron.lua`, `gu_em079_04_nightcloak.lua`, `gu_em081_04_overcharge.lua`, `gu_em082_04_soulseer.lua`.
- **Zero-Dependency Static Lua 5.3 AST Hook Auditor (`tools/`)**:
  - Bundled pure-ESM `tools/lua53-ast.mjs` parser and `tools/audit-lua-hooks.mjs` enforcing all 5 REFramework safety rules (`SDK_HOOK_RETVAL_CHECK`, `SINGLE_OVERLOAD_MAKE_QUEST_LIST`, `RAW_RETVAL_DEREF`, `MANAGED_STRING_NO_PERM_REF` / `MANAGED_ALLOC_NO_PERM_REF`, `HOOK_LAZY_MANAGED_STRING`) with 56/56 built-in adversarial self-tests.
- **Automated Verification Suite (`tests/run-all.mjs`)**:
  - Executes auditor `--selftest`, full 17-script production Lua AST audit (`0 issues`), positive-control privacy/compliance regression scan, binary-asset guard, and local Markdown link integrity check.
- **Sanitized RE Engine Modding Engineering Handbooks (`docs/practice/`, 9 handbooks + index)**:
  - Failure-mode quick reference (`08`), evidence discipline (`09`), combat fidelity & MR reachability gates (`10`), motion retargeting pitfalls (`11`), AI tracking & posture contracts (`12`), independent map slot architecture (`13`), third-party mod compatibility (`14`), multi-slot stages & variant isolation (`15`), and REFramework cross-quest lifetime & Stage v4/v5 rendering (`16`).
