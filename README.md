# Spatial Sling (Desktop Prototype)

A Godot 4 desktop surgical training simulator featuring a 3D liver model, an FPV robotic arm with laser aiming, and accuracy-scored tasks (sub-10 mm pass threshold).

## Project Structure

```text
Spatial-sling/
├── assets/                     # Ignored by Git — download from Google Drive
│   ├── liver_segment.glb
│   └── bgm.mp3                 # Optional background music
├── scenes/
│   └── spatial-sling_3d.tscn   # Main desktop scene
├── scripts/
│   ├── node_3d.gd              # Core game loop, FPV arm, UI, Task 1 & Task 2
│   └── atmosphere.gd           # Room, table glow, lighting, materials & audio
├── icon.svg
├── project.godot
└── .gitignore
```

## Setup Instructions

1. **Install Godot 4** (standard desktop version — no Meta XR / OpenXR simulator required for this build).
2. **Clone the repository:**
   ```powershell
   git clone <YOUR_GITHUB_REPO_URL>
   cd Spatial-sling
   ```
3. **Add the shared assets:**
   - Download the `assets/` folder from our shared Google Drive link.
   - Paste it directly into the project root (right next to `project.godot`).
   - Do **not** commit `assets/` or `.godot/` to GitHub.
4. **Open in Godot:**
   - Launch Godot 4 → **Import** → select `project.godot`.
   - Wait a few seconds for Godot to rebuild the local `.godot/` import cache.
   - Ensure `scenes/spatial-sling_3d.tscn` is set as the Main Scene (right-click it → **Set as Main Scene**).
5. **Run the project:**
   - Press **`F5`** (or **`F6`** while `spatial-sling_3d.tscn` is open).

## Controls

| Action | Control |
| :--- | :--- |
| Aim robotic arm | Move mouse |
| Orbit camera | Hold **Right-Click** + drag (**`Shift`** for fine movement) |
| Zoom camera | **Mouse Wheel** (**`Shift`** for smaller steps) |
| Task 1 — Target Probe | **Left-Click** to probe the target |
| Task 2 — Slice Resection | Hold **Left-Click** + drag along the cyan guide plane |
| Toggle outer liver mesh | **`T`** |
| Replay finished run | **`R`** |
| Return to Main Menu | **`M`** |

## Current Tasks & Features

- **Task 1: Target Probe (5 Rounds)** — Measures 3D Euclidean distance (mm) from the probe hit to the target center. Pass threshold: `< 10 mm`.
- **Task 2: Slice Resection (3 Rounds)** — Measures perpendicular deviation (mm) from the target plane along the cut trail (`< 5 mm` green, `5–10 mm` yellow, `≥ 10 mm` red). Pass threshold: mean deviation `< 10 mm`.
- **Game Settings (Main Menu)** — Live controls for music volume, brightness, vessel color, table color, and room color, saved locally to `user://settings.json`.

## Collaboration Workflow

- Always run **`git pull`** before starting work.
- **Coordinate before editing `.tscn` scene files** to avoid merge conflicts — ideally one person works on `scripts/node_3d.gd` while the other works on `scripts/atmosphere.gd` or UI/visuals.
- Commit small, clear changes:
  ```powershell
  git add .
  git commit -m "Describe your change"
  git push
  ```
- Whenever you add a new `.glb`, `.mp3`, or `.hdr` file, put it in `assets/`, upload it to our shared Google Drive folder, and let your teammate know.
