# WoW Forever (`16001` / `Camelot`) — Secret-Value Limit-Test Addons

Experimental combat addons exploring the theoretical ceiling of World of Warcraft: Forever's 12.0 secret-value sandbox — computing tactical logic, secret subtraction, first derivatives, and PvP focus-fire counts purely inside Blizzard's C++ UI compositor with zero Lua branching on secret data.

**Live interactive web sandboxes:** https://stargirl99.github.io/wow4eve/

## Addons Included

| Addon | Focus | Core Compositor Technique | Live Web Demo |
|---|---|---|---|
| **[`NullSort/`](NullSort/)** | GPU Secret Sort | `O(N)` `min`/`max`/`argmin` spotlight via `INVERT(1-x)` + `SetReverseFill(true)` opaque mask union, plus `O(N^2)` parallel hardware sorting matrix | [GPU Sort Network](https://stargirl99.github.io/wow4eve/NullSort/preview/nullsort.html) |
| **[`SixthSense/`](SixthSense/)** | PvP Advantage | GPU `BlendMode("ADD")` focus-fire counter, anti-fake-cast `CurveBand(0.35, 0.95)` kick coach, cross-unit healer-CC kill window, nameplate execute/purge beacons | [5v5 Arena Radar](https://stargirl99.github.io/wow4eve/SixthSense/preview/pvp_radar.html) |
| **[`SpectreHUD/`](SpectreHUD/)** | Raid / Healer / Duel | Dual-rail masked `StatusBar` subtractor (`Mana% - BossHP%` or `PlayerHP% - TargetHP%`), cast-race comparator, click-castable `SecureUnitButtonTemplate` triage radar | [Combat Cockpit](https://stargirl99.github.io/wow4eve/SpectreHUD/preview/sandbox.html) |
| **[`ChronoPulse/`](ChronoPulse/)** | Analog Calculus | 24-bar rolling secret EKG, 2s `dH/dt` velocity subtractor, nested orthogonal `StatusBar` Takens 2D phase-space Time-To-Die radar | [Live Oscilloscope](https://stargirl99.github.io/wow4eve/ChronoPulse/preview/oscilloscope.html) |
| **[`PhantomLogic/`](PhantomLogic/)** | Circuit Engine | Base zero-branch DNF combinational gate library (`AndChain`, `PriorityMux`, `BandDecoder`) + Python `SecretValue` VM verifier (`sim/simulator.py`) | CLI simulator |

## Installing in WoW Forever

Copy any addon folder into your client's addon directory:

```text
_forever_/Interface/AddOns/<AddonName>/
```

All addons target `## Interface: 16001` with `## AllowLoadGameType: standard, camelot`.
Note: these addons are theoretical builds written directly against Forever `16001` / Retail 12.0 API documentation ([`docs.txt`](docs.txt)) and have not yet been runtime-verified on a live client.
