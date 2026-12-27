# SpectreHUD (WoW Forever `16001` / `Camelot`)

A practical, zero-branch combat cockpit designed for WoW Forever's 12.0-based secret-value sandbox.

## What Makes It Useful (and Theoretically Wild)

### 1. GPU Geometric Secret Subtraction (`secretA - secretB`)
In WoW Forever, `UnitPowerPercent("player")` and `UnitHealthPercent("target")` are both opaque secret values during combat — Lua cannot compute `manaPct - bossHpPct` to warn a healer or caster that they are going OOM before the boss dies.

`Compositor.CreateSecretSubtractor` solves this purely in the GPU/C++ `StatusBar` pipeline with two stacked rails:
- **Top Rail (Surplus):** `StatusBar(A)` in emerald at `FrameLevel + 1`, overlaid by an opaque background-colored `StatusBar(B)` at `FrameLevel + 2`. Visible emerald pixels cover `[B, A]`, whose exact width is `max(0, A - B)`.
- **Bottom Rail (Deficit):** `StatusBar(B)` in crimson at `FrameLevel + 1`, overlaid by an opaque background-colored `StatusBar(A)` at `FrameLevel + 2`. Visible crimson pixels cover `[A, B]`, whose exact width is `max(0, B - A)`.
- **Dual Needles:** Anchored directly to `bar:GetStatusBarTexture()` (`RIGHT`), moving C-side without Lua ever calling `GetValue()`.

Supports two real combat modes (`/spectre mode`):
- **`mana_vs_boss`:** Live OOM vs. Boss-Kill pace indicator for casters and healers.
- **`duel_hp`:** Live 1v1 PvP / solo health lead vs. deficit indicator (`Player HP% - Target HP%`).

### 2. Cast-Race & Kick-Window Comparator (`PaceAndCast.lua`)
Stacks synchronized remaining-time `StatusBar:SetTimerDuration` bars for `UnitCastingDuration("player")` vs `UnitCastingDuration("target")` so you can see whether your heal/nuke lands before an enemy cast finishes. Overlaid with a 3-stage `AndChain` (`casting && !notInterruptible && kick_ready`) that flashes an opaque interrupt banner only when the cast is actually kickable and your interrupt is off cooldown.

### 3. Click-Castable Party/Focus Triage Radar (`TriageGrid.lua`)
Because addons cannot `table.sort()` party members by secret health in combat, every cell (`player`, `party1..4`, `focus`) is a real `SecureUnitButtonTemplate` button (left-click targets, right-click casts class heal, shift-right-click dispels — configured safely out of combat) driven by four independent C++ urgency signals:
- `<30% HP` crimson critical border (`CurveLT(0.30)`)
- `30–60% HP` amber warning border (`CurveBand(0.30, 0.60)`)
- Native `Blizzard_AuraContainer` (`CustomAuraContainerTemplate`) dispel beacon filtered by the player class's `includeDispelTypes`
- `C_LossOfControl` crowd-control counter and `SetTimerDuration` countdown bar

### 4. Role-Adaptive Z-Order Priority Oracle & `C_DamageMeter` (`TacticalOracle.lua`)
Opaque priority cards stacked in descending `FrameLevel` (`Emergency Defensive > Execute > Filler`) plus a native `C_DamageMeter` strip (HPS for healers, DPS otherwise), Edit Mode border hooks, and Blizzard `Settings` panel registration.

## Interactive Sandbox Preview

Open `preview/sandbox.html` in any browser to test the exact `SpectreHUD` cockpit against a strict JS `SecretBox` sandbox (throws `SecretValueError` on any addon-side read, comparison, or math on secret combat values).
