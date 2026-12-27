# SixthSense (WoW Forever `16001` / `Camelot`)

Legal PvP tactical advantage suite that extracts real competitive edge out of WoW Forever's secret-value graphics pipeline without breaking Blizzard's anti-automation rules.

## Four Unfair-Feeling Legal Advantages

1. **GPU Additive Focus-Fire Counter (`SniperRadar.lua`):**
   Counts how many enemies are simultaneously targeting you — even when `UnitIsUnit(unit.."target", "player")` is a secret boolean — by stacking 10 `BlendMode("ADD")` crimson screen-edge layers. The GPU literally adds them up: 1 enemy = faint edge warn, 3+ enemies = bright focus-swap alarm. Paired with a 10-slot pip strip that flips yellow (locked onto you) or flashing red (locked onto you AND actively casting). Automatically plays a `RAID_WARNING` audio ping in unrestricted open-world PvP.
2. **Anti-Fake-Cast Interrupt Coach (`PvPAdvantage.lua`):**
   Chains `DurationObject:EvaluateElapsedPercent(CurveBand(0.35, 0.95))` with `!notInterruptible` and `kick_ready`. Suppresses the kick alert during the first 35% of an enemy cast (fake-cast bait zone) and flashes **COMMITTED CAST — KICK NOW!** only once the enemy commits.
3. **Cross-Unit Healer-CC Kill Window (`PvPAdvantage.lua`):**
   Correlates two separate players in one C++ `AND` chain: `(Enemy Healer on /focus is Stunned/CC'd via C_LossOfControl) AND (Current Target HP < 55%) AND (Burst CD Ready)`. Fires a purple **KILL WINDOW OPEN** banner with a live countdown bar of the healer's remaining stun.
4. **Nameplate Kill-Beacons (`PvPAdvantage.lua`):**
   Attaches `<20% KILL` badges, stun countdown bars, and native `Blizzard_AuraContainer` stealable/purgeable Magic-buff beacons directly above enemy heads.

## Interactive 5v5 Arena Simulator

Open `preview/pvp_radar.html` in any browser to test all four advantages live under a strict JS `SecretBox` sandbox.
