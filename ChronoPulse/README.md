# ChronoPulse (WoW Forever `16001` / `Camelot`)

Analog calculus, rolling EKG telemetry, and Takens 2D delay-embedding Time-To-Die prediction over opaque secret values — with zero Lua math or branching.

## Three Theoretical Tricks Combined

### 1. Secret-Value Ring Buffer EKG (`24` Vertical `StatusBar`s)
Although Lua cannot inspect or do arithmetic on secret numbers, it can store opaque secret return values from `UnitHealthPercent(unit, false)` inside an array across `C_Timer.NewTicker(0.25)` ticks and pass each historical sample to a vertical `StatusBar`. Rendering 24 side-by-side vertical `StatusBar`s produces a live 6-second scrolling medical EKG waveform of a tank or boss without reading a single number.

### 2. GPU First-Derivative Velocity Meter (`dH/dt`)
Passing `H(t - 2s)` and `H(t)` from the secret ring buffer into two masked `StatusBar` rails computes:
- **Top Rail (Crimson):** `max(0, H(t - 2s) - H(t))` = exact % of max HP lost in the last 2 seconds (tank burst-spike detector / boss burn speed).
- **Bottom Rail (Emerald):** `max(0, H(t) - H(t - 2s))` = exact % of max HP healed in the last 2 seconds.

### 3. Takens Delay-Embedding 2D Phase-Space Radar `(H(t - 2s), H(t))`
Nests a vertical `StatusBar(Y)` inside a column frame anchored to a horizontal `StatusBar(X)` fill texture (`texX:RIGHT`), then anchors a glowing reticle dot to `texY:TOP`. Because both axes track C-side via standard single-parent anchoring, the reticle moves freely in 2D `(X, Y)` phase space:
- **Above diagonal (`y > x`):** net healing / recovery.
- **On diagonal (`y = x`):** stable equilibrium (`dH/dt = 0`).
- **Below diagonal (`y < x`):** taking net damage.
- **Below `y = 0.5x` (lower-right crimson wedge):** lost more than half of remaining HP in 2 seconds → **Time-To-Die < 2 seconds** crash trajectory.

Rendering 5 delayed probe dots creates a live trajectory comet curving across the survival envelope.

## Interactive Simulator

Open `preview/oscilloscope.html` in any browser to run a live 4Hz / 60fps simulation under a strict JS `SecretBox` sandbox (blocks all reads/math/comparisons) and trigger tank-busters, boss bleeds, and emergency heals in real time.
