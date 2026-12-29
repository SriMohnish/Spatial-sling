# Spatial Sling - Game Roadmap

Goal: make the simulator useful for liver-surgery training: precise control, depth perception, and believable liver physics (stretch, cut).

## Done
- Desktop FPV robotic arm with laser aiming
- Task 1: Target Probe (5 rounds, pass < 10 mm)
- Task 2: Slice Resection (3 rounds, mean deviation < 10 mm)
- Hospital room, surgical table, background music, settings menu

## Phase 1 - Precision control (easy, about 1-2 weeks)
- Fine-motion mode: hold Shift to scale mouse sensitivity down (0.2x) for sub-mm moves
- Motion scaling slider in settings (1:1, 1:3, 1:5), like real surgical robots
- Tremor filter: smooth the aim point (low-pass / lerp) so small hand shake is removed
- Live readout of distance to target in mm on the HUD
- Log every run (error per round, time) to a CSV so progress can be tracked

## Phase 2 - Depth perception (medium, about 1-2 weeks)
- Depth cues: shadows on liver and table, a "shadow dot" under the laser, distance rings
- Needle depth indicator: colour/bar showing how deep the tip is inside the liver
- Camera presets (top, side, oblique) so the user can check depth from two views
- Optional stereo / side-by-side 3D view (Godot 4 viewport x2). Real VR/XR later, needs a headset

## Phase 3 - Liver physics (hard, the biggest part)
Current state: the liver is a rigid mesh with a static collider. Stretch and cut need a deformable model.

1. **Stretch / push (soft body)**
   - Godot 4 has `SoftBody3D`, which can work on a low-poly liver (about 2-5k vertices). The 106 MB glb is far too heavy, so make a simplified "physics" copy.
   - Alternative that is cheaper and looks good: mass-spring or vertex-shader deformation. Displace vertices near the contact point with a smooth falloff when the tool presses or pulls. Fake but stable.
   - Parameters to tune: stiffness, damping, how far the stretch spreads.
2. **Cutting**
   - Real mesh cutting (splitting triangles along the path) is hard but possible: take the slice points we already record, build the cut plane, split the mesh with a script (or a C# / GDExtension library), and cap the cut surface.
   - Cheaper first version: a cut decal / groove along the path plus a depth-dependent separation of the two halves.
   - Each cut should depend on pointer position and direction, so the result differs every time.
3. **Feedback**
   - Bleeding particles, tissue colour change on the cut face, sound effects.
   - Haptics needs a device (not planned).

## Phase 4 - Training value
- Scoring that includes depth error, stretch force and tissue damage
- Difficulty levels, hidden tumor under the surface, vessel avoidance (penalty for cutting the blue vessels)
- Real patient anatomy: import a CT segmentation (STL/GLB from 3D Slicer) in place of the sample liver
- Session report (PDF/CSV) for a trainer

## Feasibility summary
| Feature | Possible in Godot? | Effort |
| :--- | :--- | :--- |
| Precision control (scaling, tremor filter) | Yes | Low |
| Depth perception cues | Yes | Medium |
| Liver stretch | Yes (SoftBody3D or vertex deformation) | Medium-High |
| Realistic cutting | Yes, but hard; start with a simplified cut | High |
| True medical-grade physics (FEM) | Not realistic in this prototype | Very high |

## Team split (see README collaboration rules)
- One person on `scripts/node_3d.gd` (control, tasks, scoring), the other on `scripts/atmosphere.gd` and new physics scripts, so `.tscn` conflicts are avoided.
- Put the physics code in new files (for example `scripts/liver_deform.gd`) instead of growing `node_3d.gd`.

## Future notes (ideas to revisit)
- **Precision scale tuning (2026-12-29):** 0.2x feels OK for now (tested by Partha). Later try 0.1x / 0.3x, or add a settings slider (1:1, 1:3, 1:5) so each user picks their own.
- **Smoothing tuning:** `AIM_SMOOTHING = 30`. Try 15 (smoother, more lag) or 60 (snappier) once more people have tested.
- Live "distance to target (mm)" readout on the HUD during Task 1.
- Show the precision scale in the settings menu, saved in `user://settings.json` with the other settings.
- **Zoom-scaled arm (2026-12-29, done):** arm shrinks as the camera zooms in (`ARM_BASE_DISTANCE`, `ARM_MIN_SCALE`). Possible later: also thin the laser, hide the arm when very close.
- **Task 1 scoring fix (2026-12-29, done):** error = sideways miss distance of the laser ray to the target centre (target is inside the liver, so surface-hit distance was ~116 mm and always scored 0). Target colour changed to hot pink. Phase 2: add a separate depth error.
- **Background + music fix (2026-12-29, done):** scene had no Atmosphere node and code looked for bgm/hdr in the project root. Node is now added from code; audio/sky searched in `res://assets/` first. Monish: push your latest scene commit.
- **Phase 2 started (2026-12-29):** live depth readout, camera views on keys 1/2/3, neon-green target with halo, liver desaturated. Still open: separate depth error in the score, depth shadow/rings.
- **Depth cues (2026-12-29, done):** drop lines + rings under target and laser dot, depth gauge text, views 1/2/3. Needle does not enter the liver yet: insertion-depth mechanic still to design (Phase 3). Later: Meta XR / OpenXR stereo.
- **Visual polish (2026-12-29, done):** `scripts/visual_fx.gd` - bloom, holographic Fresnel liver, lock-on reticles, dust, vignette, neon HUD. Next visual ideas: table hologram grid, hit sparks, score pop-ups, hit/miss sounds, better arm model.
- **Difficulty (2026-12-29, done):** target ball shrinks with zoom; Task 1 rounds get smaller targets + wider spawn; Task 2 rounds get steeper planes + tighter pass limits. Tuning arrays at the top of node_3d.gd. Ideas: bonus points for zoomed-in hits, timer, combo streak.
- **HUD + feel (2026-12-29, done):** score box left (magenta, counts up + pops), info box right (cyan), Bahnschrift font, spark burst + "+points" popup on hit, cursor/marker/rings shrink with zoom. Ideas: liver flicker/glitch, table hologram grid, hit/miss sounds.
- **3D target + depth rod (2026-12-29, done):** target is a shaded glossy ball (darker when buried); striped rod from the laser hit point to the target (1 stripe = 10 mm). Needle insertion depth is still to design.
- Matrix theme (2026-12-29): rain walls, green HUD in visual_fx.gd; needle insertion + tutorial-only aids. Tune RAIN_SHADER intensity.
- Biopsy needle (fixed length, tilt 22 deg, follows cursor), menu-only Matrix, star-space in game (2026-12-29).
- Liver: realistic translucent tissue shader, no outer glow (2026-12-29).
- Soft tissue dent (damped spring + vertex shader), liver opacity 0.60 (2026-12-29). Next: deform inner meshes, stretch/cut.
- Needle state indicator: ABOVE LIVER / TOUCHING TISSUE / INSIDE LIVER n mm (badge + tip dot + red inserted shaft), 10 mm air gap (2026-12-29).
- Handle colour code: white arm handle GREEN = needle outside liver, RED = inside; text badge removed (2026-12-29).
- Two-hand control: mouse aims the needle (right hand), W/S pushes depth with a second gripper arm (left hand), click = stab (2026-12-29).
- Side-view inset (key V, on in tutorial) + removed invisible table depth cap (2026-12-29).
- Needle held by right arm: enters from the side and visibly moves forward with W (AIM_CONVERGE_ON_TARGET assist) (2026-12-29).
- Per-stab 1.4 s hold + 3D review of all 5 needles/targets after the last round (2026-12-29).
- Top-right round report (error, points, trend, ball size, pass), tip-on-tumour blur+shake+rumble, review without 3D text (2026-12-29).
- Varied targets per round (deeper+smaller), zoom focus on cursor, depth scoring on, light blur, new cool UI + OCR font, stars drift (2026-12-29).
- Tip-on-target blur = one 1 s radial motion-blur whoosh, no hold (2026-12-29).
- Liver reacts to every W/S push while the needle is inside (drag + bounce), not only the first puncture (2026-12-29).
- Menu = psych-ward hallway + wheelchair, own menu music (audio/matrix_menu_bgm.wav), game keeps its own track (2026-12-29).
- 2026-12-29: menu back to Matrix rain (ward removed); menu music = acid 303 only, 128 BPM, no drums (acid.py); liver bounce reduced (TISSUE_C 16, motion clamp 0.004).
- 2026-12-29: Task 2 redone: guide line on liver surface (screen-space path dropped on the surface with camera rays) + depth curtain, scalpel (scripts/slice_cut.gd), W/S = cut depth, score = sideways + depth error, red cut face + liver lips pulled apart in shader (not a true mesh split). Menu music now follows the Music Volume slider.
- 2026-12-29 (later): Task 2 guide = bright lime band with dark outline that always faces the camera (was cyan, hid among vessels); the NEEDLE itself is now the scalpel in Task 2 (blade added at its tip, same shank/hub/arm handle, handle colour = depth match); lip gap reduced.
- 2026-12-29 (late): Task 2 cut is now a carved groove (cut map texture painted under the scalpel, 1.6 mm wide, liver shader pushes vertices down + wet dark-red pixels), replaces the painted ribbons/curtain/lips; guide = two lime rails with the centre free. Still not a true mesh split.
- 2026-12-29 (night): Task 2 starts zoomed on the liver from a high angle (distance 0.30, pitch -62, slice_cut.gd _frame_camera) so guide + groove are big and arms small; guide is built from that view (no zigzag).
- 2026-12-29 (night 2): groove was invisible (shader carve too faint, vessels showed through): added a thin near-black slit with dark-red lips (2.4 mm) exactly along the cursor path, drawn over the vessels (slice_cut.gd _rebuild_groove); groove map radius 1.0 mm.
- 2026-12-29 (night 3): the acid-303 menu track now plays in the game too (visual_fx.gd _music: in_menu forced true); bgm.mp3 stays paused.
- 2026-12-29 (night 4): Task 2 cut now SPLITS the liver in two halves: whole liver drawn twice (copy of liver_segment), each copy clipped (discard) to one side of the cut polyline and shifted apart; back faces near the slot painted dark red as the cut face; gap grows with cut length + depth (slice_cut.gd _split_begin/_update_split, shaders built from HOLO_LIVER_SHADER). Visual clip trick, not true mesh topology; the collider stays whole.
- 2026-12-29 (end of day): split now opens only AROUND the cut (gap tapers with distance, eases in over ~0.4 s) instead of cutting the whole liver at the first move; user said it still did not feel right ("செட் ஆவல") - next session: check feel by hand, tune gap/sigma (slice_cut.gd SPLIT_*, _process easing).
