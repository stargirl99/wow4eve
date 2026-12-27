# NullSort (WoW Forever `16001` / `Camelot`)

**O(N) GPU `min`/`max`/`argmin` Spotlight & O(N²) Parallel Hardware Sorting Network over Secret Values.**

Blizzard's 12.0 / WoW Forever sandbox forbids sorting players by health (`table.sort` throws `SecretValueError` on secret numbers). `NullSort` breaks that barrier purely through set-union geometry in Blizzard's C++ `StatusBar` renderer.

## The Set-Union Proof

Define a linear inversion curve once: `INVERT(x) = 1 - x`.
For each unit `j`, a reverse-filled opaque `StatusBar` (`SetReverseFill(true)`) with value `UnitHealthPercent(u_j, false, INVERT)` paints over the exact horizontal interval `[H_j, 1]`.

Stacking all `N` opaque reverse bars creates the exact geometric union:

```text
U_{j=1..N} [H_j, 1] = [min(H_1 .. H_N), 1]
```

From that single union fall three previously "impossible" primitives:

1. **Exact `min(H)` vs. `max(H)` Spread Meter:**
   A full `[0, 1]` red bar under the reverse-mask union exposes `[0, min(H)]`; `N` stacked forward green bars expose `[0, max(H)]`. Healers immediately see **Single-Target Emergency** (wide spread) vs. **AoE Group Heal** (tight low cluster).
2. **Exact `O(N)` `argmin(H)` Spotlight (Who is the lowest-HP player?):**
   Every unit `i` places a 5px glowing beacon at `[H_i - 5px, H_i]` on its own row *underneath* the shared reverse-mask union. Every unit strictly above `min(H)` sits inside `[min(H), 1]` and is **physically erased** — leaving **only the single lowest-HP player's beacon glowing on screen**.
3. **Exact `O(N²)` Hardware Sorting Matrix:**
   A `5 × 5` grid of masked `StatusBar` comparators (`max(0, H_i - H_j)`). Counting lit crimson cells in row `i` gives unit `i`'s exact rank (`0` lit = #1 lowest HP, `1` lit = #2, ..., `4` lit = #5 highest HP).

## Interactive Web Sandbox

Open `preview/nullsort.html` (or visit the GitHub Pages hub) to drag 5 secret health sliders and watch the GPU reverse-mask union erase every non-minimum player live while the `5 × 5` hardware sorting matrix computes all 5 ranks without a single comparison in code.
