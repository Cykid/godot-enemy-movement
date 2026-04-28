# collidersim

A Godot 4.5 stress-test sandbox: how many follower mobs can we render and update at once without dropping frames? The trick is to skip the physics engine entirely and lean on a `MultiMeshInstance2D` plus a spatial-hash for soft separation — Brotato-style "they don't overlap, but they also don't block each other".

## Controls

- **WASD** — move the player
- The camera follows the player; mobs spawn continuously in a ring around them.

## What you'll see

- A counter in the top-right showing the live mob count and current FPS.
- Mobs spawn in a ring around the player and slowly chase them.
- Mobs gently push each other apart so they don't visually stack into one big blob, but they never block the player and never deal damage.

## Project layout

```
project.godot      # main scene + window/stretch config
main.tscn          # Player, MobManager (MultiMeshInstance2D), UI CanvasLayer
player.gd          # WASD movement
mob_manager.gd     # spawning, follow logic, separation, MultiMesh rendering
icon.svg           # the only sprite — used for both player and mobs
```

## How the performance trick works

A naive implementation (one `RigidBody2D` per mob with real collisions) hits the wall at a few hundred mobs. This project replaces both halves of that cost:

### 1. Rendering: one draw call for all mobs

`MultiMeshInstance2D` draws an arbitrary number of textured quads in a single GPU submission. The mesh is a 1×1 `QuadMesh`; per-instance `Transform2D`s carry position and scale. Adding the 10 000th mob costs the GPU essentially nothing extra.

### 2. Logic: no physics engine, just arrays

Mob positions live in a `PackedVector2Array`. Every frame the manager:

1. **Spawns** new mobs at a random angle and radius around the player (`spawn_per_second`, capped at `max_mobs`).
2. **Culls** mobs that drifted outside `despawn_radius` via an in-place compaction (no allocations).
3. **Builds a spatial hash** — a `Dictionary` keyed by `Vector2i` cell coordinates, cell size = `2 * mob_radius`. Each cell holds an array of mob indices.
4. **Updates each mob**:
   - Step toward the player at `mob_speed`.
   - For separation, scan only the 3×3 neighbour cells around the mob's own cell. Any neighbour closer than `2 * mob_radius` contributes a push vector proportional to penetration depth.
   - The accumulated push is scaled by `separation_strength` and clamped by `max_push_per_frame` so it never explodes when a mob is surrounded.
5. **Writes transforms** into the `MultiMesh` via `set_instance_transform_2d`.

The spatial hash turns separation from O(n²) into roughly O(n), which is what makes 5–10k mobs feasible in pure GDScript.

### Why no real collision?

The goal is "they don't overlap" — a visual property — not "they obey Newton's third law". A soft positional push achieves the visual without the cost of a physics solver, contact manifolds, or islands. The player is also excluded from separation, so mobs pile up against you without ever blocking your movement.

## Tunables

All exported on the `MobManager` node ([mob_manager.gd](mob_manager.gd)) — adjustable live in the Inspector:

| Property | Default | Meaning |
|---|---|---|
| `spawn_per_second` | 400 | Mobs spawned per second around the player |
| `spawn_radius_min` / `_max` | 600 / 900 | Ring around the player where new mobs appear |
| `despawn_radius` | 2500 | Beyond this distance from the player, mobs are removed |
| `max_mobs` | 10000 | Hard cap on simultaneous mobs |
| `mob_speed` | 90 | Pixels per second toward the player |
| `mob_radius` | 14 | Used both as separation radius and as the spatial-hash cell size |
| `mob_visual_size` | 32 | Rendered sprite edge length in pixels |
| `separation_strength` | 0.5 | Multiplier on the per-frame push vector |
| `max_push_per_frame` | 6 | Clamp on push magnitude — prevents explosive ejections |

## Running it

Open the project folder in Godot 4.5 and press **F5**. There is no main-menu scene; `project.godot` already sets `main.tscn` as the entry point.

## Where it would break next

The current bottleneck above ~10–15k mobs is the GDScript inner loop, not the GPU. Reasonable next steps if you want to push further:

- Move the update loop to C# or a small GDExtension — the data layout (flat `PackedVector2Array`, tight integer-indexed loops) is already designed for that port.
- Update separation only every other frame, interleaved across mob halves.
- Replace the `Dictionary` spatial hash with a flat array indexed by a hashed cell coord, to skip dictionary lookups in the hot loop.

None of these are needed for the stated goal of "lots of mobs following the player without tanking FPS".
