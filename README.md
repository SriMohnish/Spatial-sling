# Spatial Sling (Desktop Prototype)

A Godot 4 desktop surgical training simulator prototype featuring a 3D liver model, an FPV robotic arm with laser aiming, and accuracy-scored tasks (sub-10 mm pass threshold).

## Project Structure

```text
Spatial-sling/
├── assets/         # Ignored by Git — download from Google Drive (see Setup)
│   ├── liver_segment.glb
│   └── bgm.mp3     # Optional background music (auto-detected if placed at res://bgm.mp3)
├── scenes/
│   └── spatial-sling_3d.tscn   # Main desktop scene
├── scripts/
│   ├── node_3d.gd              # Core game loop, FPV robotic arm, UI, Task 1 & Task 2
│   └── atmosphere.gd           # Hospital room, table glow, lighting, materials & audio
├── icon.svg
├── project.godot
└── .gitignore
