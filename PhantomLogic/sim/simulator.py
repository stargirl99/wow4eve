"""Strict SecretValue VM + WoW Forever C++ compositor simulator.

Proves that PhantomLogic's combinational circuits (step curves, nested
parent-child alpha AND gates, inverted boolean sinks, and Z-order priority
occlusion) compute multi-condition tactical decisions without addon code
ever inspecting, comparing, or branching on a secret value.
"""

from __future__ import annotations

from dataclasses import dataclass, field
from enum import Enum
from typing import Any


class SecretValueError(RuntimeError):
    """Raised when addon code attempts any restricted operation on a secret."""


_ENGINE_TOKEN = object()


class SecretValue:
    """Opaque box mimicking WoW 12.0/Forever secret values in Lua."""

    __slots__ = ("_val",)

    def __init__(self, val: Any, token: object) -> None:
        if token is not _ENGINE_TOKEN:
            raise PermissionError("SecretValue can only be constructed by engine")
        object.__setattr__(self, "_val", val)

    def _unwrap(self, token: object) -> Any:
        if token is not _ENGINE_TOKEN:
            raise SecretValueError("unauthorized read of secret value")
        return object.__getattribute__(self, "_val")

    def _deny(self, op: str) -> Any:
        raise SecretValueError(f"attempt to {op} a secret value")

    def __bool__(self) -> bool:
        return self._deny("branch on")

    def __eq__(self, other: object) -> bool:
        return self._deny("compare (==)")

    def __ne__(self, other: object) -> bool:
        return self._deny("compare (!=)")

    def __lt__(self, other: object) -> bool:
        return self._deny("compare (<)")

    def __le__(self, other: object) -> bool:
        return self._deny("compare (<=)")

    def __gt__(self, other: object) -> bool:
        return self._deny("compare (>)")

    def __ge__(self, other: object) -> bool:
        return self._deny("compare (>=)")

    def __add__(self, other: object) -> Any:
        return self._deny("perform arithmetic (+)")

    def __sub__(self, other: object) -> Any:
        return self._deny("perform arithmetic (-)")

    def __mul__(self, other: object) -> Any:
        return self._deny("perform arithmetic (*)")

    def __truediv__(self, other: object) -> Any:
        return self._deny("perform arithmetic (/)")

    def __str__(self) -> str:
        return self._deny("stringify")

    def __repr__(self) -> str:
        return "<SecretValue>"

    def __hash__(self) -> int:
        return self._deny("index/hash")


def _unwrap_engine(val: Any) -> Any:
    if isinstance(val, SecretValue):
        return val._unwrap(_ENGINE_TOKEN)
    return val


def is_secret_value(val: Any) -> bool:
    return isinstance(val, SecretValue)


class CurveType(Enum):
    LINEAR = 0
    STEP = 1


class Curve:
    """Engine-side C_CurveUtil curve evaluator."""

    def __init__(self, curve_type: CurveType = CurveType.STEP) -> None:
        self.curve_type = curve_type
        self.points: list[tuple[float, float]] = []

    def add_point(self, x: float, y: float) -> None:
        self.points.append((x, y))
        self.points.sort(key=lambda p: p[0])

    def _evaluate_engine(self, raw_x: float) -> SecretValue:
        if not self.points:
            return SecretValue(0.0, _ENGINE_TOKEN)
        if raw_x < self.points[0][0]:
            return SecretValue(self.points[0][1], _ENGINE_TOKEN)

        if self.curve_type == CurveType.STEP:
            out = self.points[0][1]
            for px, py in self.points:
                if raw_x >= px:
                    out = py
                else:
                    break
            return SecretValue(out, _ENGINE_TOKEN)

        for i in range(len(self.points) - 1):
            x0, y0 = self.points[i]
            x1, y1 = self.points[i + 1]
            if x0 <= raw_x <= x1:
                t = 0.0 if x1 == x0 else (raw_x - x0) / (x1 - x0)
                return SecretValue(y0 + t * (y1 - y0), _ENGINE_TOKEN)
        return SecretValue(self.points[-1][1], _ENGINE_TOKEN)


class DurationObject:
    """Engine-side DurationObject for secret cooldowns and aura timers."""

    def __init__(self, remaining: float, total: float) -> None:
        self._remaining = remaining
        self._total = total

    def evaluate_remaining_duration(self, curve: Curve) -> SecretValue:
        return curve._evaluate_engine(self._remaining)

    def evaluate_remaining_percent(self, curve: Curve) -> SecretValue:
        pct = 0.0 if self._total <= 0 else max(0.0, min(1.0, self._remaining / self._total))
        return curve._evaluate_engine(pct)


class Frame:
    """Simulated WoW Frame with parent-child effective alpha inheritance."""

    def __init__(
        self,
        name: str,
        parent: Frame | None = None,
        frame_level: int = 1,
        opaque_label: str | None = None,
    ) -> None:
        self.name = name
        self.parent = parent
        self.frame_level = frame_level
        self.opaque_label = opaque_label
        self._alpha: float = 1.0
        self.children: list[Frame] = []
        if parent is not None:
            parent.children.append(self)

    def set_alpha(self, alpha: float | SecretValue) -> None:
        self._alpha = max(0.0, min(1.0, float(_unwrap_engine(alpha))))

    def set_alpha_from_boolean(
        self,
        cond: bool | SecretValue,
        true_alpha: float,
        false_alpha: float,
    ) -> None:
        raw = bool(_unwrap_engine(cond))
        self._alpha = true_alpha if raw else false_alpha

    def _effective_alpha_engine(self) -> float:
        eff = self._alpha
        cur = self.parent
        while cur is not None:
            eff *= cur._alpha
            cur = cur.parent
        return eff


@dataclass
class TickState:
    label: str
    in_combat: bool
    hostile_alive: bool
    target_hp_pct: float
    player_hp_pct: float
    player_power_pct: float
    target_casting: bool
    not_interruptible: bool
    kick_cd_rem: float
    defensive_cd_rem: float
    execute_usable: bool
    dot_rem: float
    dot_total: float
    dot_usable: bool
    filler_cd_rem: float
    target_absorb: int


class FakeWoWEngine:
    """Exposes only secret-wrapped values during combat restriction."""

    def __init__(self, state: TickState) -> None:
        self._s = state

    def unit_health_percent(self, unit: str, curve: Curve) -> SecretValue:
        hp = self._s.target_hp_pct if unit == "target" else self._s.player_hp_pct
        return curve._evaluate_engine(hp)

    def unit_power_percent(self, curve: Curve) -> SecretValue:
        return curve._evaluate_engine(self._s.player_power_pct)

    def spell_cooldown_duration(self, spell: str) -> DurationObject:
        mapping = {
            "kick": self._s.kick_cd_rem,
            "defensive": self._s.defensive_cd_rem,
            "filler": self._s.filler_cd_rem,
        }
        rem = mapping[spell]
        return DurationObject(rem, max(rem, 1.0))

    def is_spell_usable(self, spell: str) -> SecretValue:
        val = self._s.execute_usable if spell == "execute" else self._s.dot_usable
        return SecretValue(val, _ENGINE_TOKEN)

    def unit_casting_info(self) -> tuple[SecretValue | None, SecretValue | None]:
        if not self._s.target_casting:
            return None, None
        return (
            SecretValue("Shadow Bolt Volley", _ENGINE_TOKEN),
            SecretValue(self._s.not_interruptible, _ENGINE_TOKEN),
        )

    def aura_duration(self) -> DurationObject:
        return DurationObject(self._s.dot_rem, self._s.dot_total)

    def format_secret_absorb(self) -> str:
        raw = SecretValue(self._s.target_absorb, _ENGINE_TOKEN)
        # C_StringUtil.TruncateWhenZero + WrapString (C-side).
        val = _unwrap_engine(raw)
        if val == 0:
            return ""
        return f" [+{val}]"

    @staticmethod
    def composite_top_visible(cards: list[Frame]) -> str:
        """GPU Z-order occlusion: highest FrameLevel with effectiveAlpha >= 0.5 wins."""
        visible = [c for c in cards if c._effective_alpha_engine() >= 0.5]
        if not visible:
            return "NONE"
        winner = max(visible, key=lambda c: c.frame_level)
        return winner.opaque_label or winner.name


# --- Addon code below: strictly zero reads/branches on SecretValue ---


def curve_lt(threshold: float) -> Curve:
    c = Curve(CurveType.STEP)
    c.add_point(0.0, 1.0)
    c.add_point(threshold, 0.0)
    return c


def curve_gte(threshold: float) -> Curve:
    c = Curve(CurveType.STEP)
    c.add_point(0.0, 0.0)
    c.add_point(threshold, 1.0)
    return c


def curve_band(lo: float, hi: float) -> Curve:
    c = Curve(CurveType.STEP)
    if lo > 0.0:
        c.add_point(0.0, 0.0)
    c.add_point(lo, 1.0)
    if hi < 1.0:
        c.add_point(hi, 0.0)
    return c


@dataclass
class AndChain:
    stages: dict[str, Frame] = field(default_factory=dict)
    leaf: Frame | None = None

    @classmethod
    def build(cls, parent: Frame, stage_names: list[str], level: int) -> AndChain:
        chain = cls()
        cur = parent
        for name in stage_names:
            f = Frame(name, parent=cur, frame_level=level)
            f.set_alpha(0.0)
            chain.stages[name] = f
            cur = f
        chain.leaf = cur
        return chain


def verify_sandbox_enforces_secrets() -> None:
    secret_hp = SecretValue(0.14, _ENGINE_TOKEN)
    for op_name, fn in [
        ("compare", lambda: secret_hp < 0.20),
        ("branch", lambda: bool(secret_hp)),
        ("math", lambda: secret_hp * 100),
        ("stringify", lambda: str(secret_hp)),
    ]:
        try:
            fn()
        except SecretValueError:
            continue
        raise AssertionError(f"sandbox failed to block {op_name}")


def run_simulation() -> None:
    verify_sandbox_enforces_secrets()

    root = Frame("PhantomLogicHUD")
    curves = {
        "cd_ready": curve_lt(0.15),
        "pandemic": curve_lt(0.30),
        "hp_lt_20": curve_lt(0.20),
        "hp_lt_35": curve_lt(0.35),
        "pwr_gte_20": curve_gte(0.20),
    }

    # 4-band One-Hot Phase Decoder
    phase_defs = [
        ("EXEC <20%", curve_band(0.00, 0.20)),
        ("BURN 20-35", curve_band(0.20, 0.35)),
        ("MID 35-80", curve_band(0.35, 0.80)),
        ("OPEN >80%", curve_band(0.80, 1.01)),
    ]
    phase_frames = [(label, curve, Frame(label, parent=root)) for label, curve in phase_defs]

    # 5-rule Z-Order Priority Mux
    specs = [
        ("INTERRUPT", 1, ["casting", "kickable", "cd_ready"]),
        ("DEFENSIVE", 2, ["combat", "low_hp", "cd_ready"]),
        ("EXECUTE", 3, ["hostile", "target_exec", "usable", "power"]),
        ("REFRESH DOT", 4, ["hostile", "pandemic", "usable"]),
        ("FILLER", 5, ["hostile", "cd_ready"]),
    ]

    chains: dict[str, AndChain] = {}
    cards: list[Frame] = []
    for label, prio, stage_names in specs:
        level = 30 + (100 - prio) * 4
        chain = AndChain.build(root, stage_names, level)
        card = Frame(f"card_{label}", parent=chain.leaf, frame_level=level + 1, opaque_label=label)
        card.set_alpha(1.0)
        chains[label] = chain
        cards.append(card)

    timeline = [
        TickState("1. Opener pull", True, True, 0.96, 1.00, 0.40, False, False, 0.0, 0.0, False, 14.0, 15.0, True, 0.0, 0),
        TickState("2. Kickable boss cast", True, True, 0.72, 0.88, 0.55, True, False, 0.0, 0.0, False, 10.0, 15.0, True, 0.0, 2400),
        TickState("3. Kickable cast, kick on CD", True, True, 0.68, 0.82, 0.60, True, False, 8.5, 0.0, False, 8.0, 15.0, True, 0.0, 0),
        TickState("4. Uninterruptible cast", True, True, 0.58, 0.74, 0.65, True, True, 0.0, 0.0, False, 6.0, 15.0, True, 0.0, 0),
        TickState("5. DoT enters pandemic (<30%)", True, True, 0.42, 0.70, 0.50, False, False, 0.0, 0.0, False, 3.2, 15.0, True, 0.0, 0),
        TickState("6. Player drops to 28% HP", True, True, 0.31, 0.28, 0.45, True, True, 0.0, 0.0, False, 2.5, 15.0, True, 0.0, 5000),
        TickState("7. Execute HP, low rage (<20%)", True, True, 0.17, 0.65, 0.12, False, False, 0.0, 45.0, True, 11.0, 15.0, True, 0.0, 0),
        TickState("8. Execute HP + rage >=20%", True, True, 0.14, 0.62, 0.35, False, False, 0.0, 40.0, True, 9.0, 15.0, True, 0.0, 0),
        TickState("9. Execute + Kickable Cast!", True, True, 0.09, 0.25, 0.50, True, False, 0.0, 0.0, True, 1.5, 15.0, True, 0.0, 0),
    ]

    expected = [
        ("OPEN >80%", "FILLER"),
        ("MID 35-80", "INTERRUPT"),
        ("MID 35-80", "FILLER"),
        ("MID 35-80", "FILLER"),
        ("MID 35-80", "REFRESH DOT"),
        ("BURN 20-35", "DEFENSIVE"),
        ("EXEC <20%", "FILLER"),
        ("EXEC <20%", "EXECUTE"),
        ("EXEC <20%", "INTERRUPT"),
    ]

    print("SecretValue sandbox check: PASSED (Lua-side read/compare/math blocked)\n")
    print(f"{'Scenario':<32} | {'Phase Band':<11} | {'Compositor Output':<13} | {'Absorb'}")
    print("-" * 74)

    for tick, (exp_phase, exp_action) in zip(timeline, expected):
        eng = FakeWoWEngine(tick)

        # Update 4-band phase decoder (zero Lua branching)
        for _, curve, frame in phase_frames:
            frame.set_alpha(eng.unit_health_percent("target", curve))

        # Rule 1: INTERRUPT
        c_int = chains["INTERRUPT"]
        cast_name, not_int = eng.unit_casting_info()
        if type(cast_name) is not type(None):
            c_int.stages["casting"].set_alpha(1.0)
            c_int.stages["kickable"].set_alpha_from_boolean(not_int, 0.0, 1.0)
        else:
            c_int.stages["casting"].set_alpha(0.0)
            c_int.stages["kickable"].set_alpha(0.0)
        c_int.stages["cd_ready"].set_alpha(
            eng.spell_cooldown_duration("kick").evaluate_remaining_duration(curves["cd_ready"])
        )

        # Rule 2: DEFENSIVE
        c_def = chains["DEFENSIVE"]
        c_def.stages["combat"].set_alpha(1.0 if tick.in_combat else 0.0)
        c_def.stages["low_hp"].set_alpha(eng.unit_health_percent("player", curves["hp_lt_35"]))
        c_def.stages["cd_ready"].set_alpha(
            eng.spell_cooldown_duration("defensive").evaluate_remaining_duration(curves["cd_ready"])
        )

        # Rule 3: EXECUTE
        c_exe = chains["EXECUTE"]
        c_exe.stages["hostile"].set_alpha(1.0 if tick.hostile_alive else 0.0)
        c_exe.stages["target_exec"].set_alpha(eng.unit_health_percent("target", curves["hp_lt_20"]))
        c_exe.stages["usable"].set_alpha_from_boolean(eng.is_spell_usable("execute"), 1.0, 0.0)
        c_exe.stages["power"].set_alpha(eng.unit_power_percent(curves["pwr_gte_20"]))

        # Rule 4: REFRESH DOT
        c_dot = chains["REFRESH DOT"]
        c_dot.stages["hostile"].set_alpha(1.0 if tick.hostile_alive else 0.0)
        c_dot.stages["pandemic"].set_alpha(eng.aura_duration().evaluate_remaining_percent(curves["pandemic"]))
        c_dot.stages["usable"].set_alpha_from_boolean(eng.is_spell_usable("dot"), 1.0, 0.0)

        # Rule 5: FILLER
        c_fil = chains["FILLER"]
        c_fil.stages["hostile"].set_alpha(1.0 if tick.hostile_alive else 0.0)
        c_fil.stages["cd_ready"].set_alpha(
            eng.spell_cooldown_duration("filler").evaluate_remaining_duration(curves["cd_ready"])
        )

        lit_phases = [lbl for lbl, _, f in phase_frames if f._effective_alpha_engine() >= 0.5]
        assert len(lit_phases) == 1, f"expected one-hot phase, got {lit_phases}"
        phase_out = lit_phases[0]
        action_out = eng.composite_top_visible(cards)
        absorb_out = eng.format_secret_absorb()

        assert phase_out == exp_phase, f"{tick.label}: phase {phase_out} != {exp_phase}"
        assert action_out == exp_action, f"{tick.label}: action {action_out} != {exp_action}"

        print(f"{tick.label:<32} | {phase_out:<11} | {action_out:<13} | {absorb_out}")

    print("\nAll 9 encounter ticks verified with ZERO secret reads in addon code.")


if __name__ == "__main__":
    run_simulation()
