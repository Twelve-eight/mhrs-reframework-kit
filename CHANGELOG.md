# Changelog

All notable changes to `mhrs-reframework-kit` are documented in this file.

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
