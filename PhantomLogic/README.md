# PhantomLogic (WoW Forever `16001` / `Camelot`)

Theoretical limit-test addon for World of Warcraft: Forever's 12.0-derived secret-value sandbox.

## Core Thesis: Compositor Logic Computing

WoW Forever blocks Lua addons from inspecting, comparing, or doing arithmetic on secret combat telemetry (`UnitHealth`, `UnitPower`, spell cooldowns, enemy cast interruptibility, aura durations). Any `if secret < 0.2` or `secretA and secretB` throws a Lua runtime error.

**PhantomLogic** compiles combinational logic circuits directly into Blizzard's C++ UI compositor instead:

| Logic Primitive | WoW Forever C++ Mechanism | Lua Branching |
|---|---|---|
| `x < T` / `x >= T` | `C_CurveUtil.CreateCurve()` with `Enum.LuaCurveType.Step` | None |
| `lo <= x < hi` (band) | 3-point `Step` curve (`0 -> 0, lo -> 1, hi -> 0`) | None |
| `NOT b` | `Region:SetAlphaFromBoolean(b, 0, 1)` | None |
| `A AND B AND C` | Nested parent-child frames (`effectiveAlpha = a1 * a2 * a3`) | None |
| `A OR B` | Sibling frames sharing identical coordinates | None |
| `if R1 else if R2 ...` | Z-Order Priority Mux: opaque (`alpha = 1`) cards stacked in descending `FrameLevel` | None |
| 1-to-N State Decoder | N disjoint `CurveBand` overlays driven by one `UnitHealthPercent` call | None |

When every predicate in a rule's parent-child `AndChain` evaluates to `1`, its opaque card renders at `effectiveAlpha = 1.0` and physically occludes every lower-priority rule underneath it. When any single predicate fails (`0`), the entire subtree's effective alpha collapses to `0.0` and reveals the next active priority card below.

## Layout

- `PhantomLogic_Forever.toc` — `Interface: 16001`, `AllowLoadGameType: standard, camelot`
- `Core.lua` — Event bus, `C_RestrictedActions` / `ADDON_RESTRICTION_STATE_CHANGED` state tracking, `issecretvalue` / `canaccessvalue` guards
- `Gates.lua` — Step-curve comparators, `CreateAndChain`, `CreatePriorityMux`, `CreateBandDecoder`
- `Sensors.lua` — Secret-safe bindings for `UnitHealthPercent`, `UnitPowerPercent`, `DurationObject:EvaluateRemainingDuration` / `EvaluateRemainingPercent`, `UnitCastingInfo` (`notInterruptible`), `Blizzard_AuraContainer` (`CustomAuraContainerTemplate`), `C_StringUtil.TruncateWhenZero` / `WrapString`, and `C_DamageMeter`
- `OracleHUD.lua` — 5-rule tactical priority stack (Interrupt > Defensive > Execute > Pandemic DoT > Filler), 4-band phase decoder, secret-safe health/absorb bar, and live DPS strip
- `sim/simulator.py` — Standalone Python proof-of-concept with a strict `SecretValue` VM (raises on any read/math/comparison/bool) verifying the compositor circuits across a simulated boss fight

## Hard Theoretical Ceilings (Still Unbreakable)

Even with compositor circuits, Blizzard's sandbox holds several clean boundaries:

1. **No two-secret relational comparison** (`secretA > secretB`, e.g. comparing two different mobs' secret HP pools) — curves only compare one secret scalar against compile-time constants.
2. **No stateful feedback / Turing completeness** — you cannot read back `frame:GetEffectiveAlpha()` into Lua as an un-secret boolean to latch flip-flops or drive a state machine across frames.
3. **No secret-conditioned side effects** — you cannot trigger `PlaySound`, `C_ChatInfo.SendAddonMessage`, or macro swaps from a compositor gate output (visual rendering is the sole sink).
4. **Build-dependent API availability** — specific Forever `1.60.1.xxxxx` builds may gate `Cooldown:SetCooldownFromDurationObject` (mitigated here with `StatusBar:SetTimerDuration`) or restrict `C_UnitAuras.GetAuraDataBySpellName` inside raids (mitigated via `Blizzard_AuraContainer`).
