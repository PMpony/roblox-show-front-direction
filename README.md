# Roblox Show Front Direction

**Stop guessing which way a part faces.**

A Roblox Studio plugin that draws **Front / Right / Up** on the current selection — the same axes your scripts use (`LookVector`, `RightVector`, `UpVector`). Built for FPS muzzle checks, then expanded for facing fixes and collision-hull debugging.

![Roblox Studio Plugin](https://img.shields.io/badge/Roblox-Studio%20Plugin-00A2FF?logo=roblox)
![Luau](https://img.shields.io/badge/Luau-single%20file-blue)
![License: MIT](https://img.shields.io/badge/license-MIT-green)

---

## Why it exists

A mesh can *look* forward while its `CFrame.LookVector` points the other way. Guns, turrets, vehicles, and imported assets hit this constantly.

This plugin makes that mismatch **visible in the viewport**, and can also surface Studio’s collision decomposition geometry so “air walls” are obvious before playtests.

---

## Features

| Feature | What you get |
|--------|----------------|
| **Panel UI** | One toolbar button opens a floating tools panel |
| **Show Direction** | Green FRONT / red RIGHT / blue UP sticks + badges |
| **Flip Front** | Flip facing via pivot only — appearance stays put |
| **Clear Direction** | Remove helpers and stop live refresh |
| **Collision Mesh** | Toggle Studio decomposition geometry (separate from Show) |
| **Live refresh** | Axes follow selection changes and part moves |
| **Relative yaw** | Multi-select shows degrees vs the first part (`REF`) |
| **PrimaryPart warning** | Warns when a Model has no `PrimaryPart` |

---

## Screenshots

### 1. Tools panel

One toolbar entry. Everything else lives in the panel — Show, Flip, Clear, and Collision Mesh under Options.

![Plugin panel](docs/04-panel-ui.png)

### 2. FPS muzzle check

Select a muzzle / fire point and confirm **FRONT** is the real shot direction before wiring tracers or hitscan.

![Muzzle axes](docs/01-muzzle-front.png)

### 3. Relative facing

Multi-select two parts. The first is `REF`; the other shows horizontal yaw (here **-180°** — fully flipped).

![Relative yaw](docs/02-relative-yaw.png)

### 4. Missing PrimaryPart

Models without `PrimaryPart` get a clear warning and fall back to the largest BasePart as reference.

![No PrimaryPart](docs/03-no-primarypart.png)

### 5. Visual mesh vs collision hull

What you see in the viewport is not always what bullets hit. Same kind of prop: clean visual on the left workflow, decomposition geometry revealing the real collision shell when **Collision Mesh** is on.

| Viewport look | Collision decomposition |
|---------------|-------------------------|
| ![Visual example](docs/05-example.png) | ![Collision mesh](docs/06-collision-mesh.png) |

Use this when FPS shots “hit air” — the orange/blue hull is often larger or shaped differently than the rendered mesh.

---

## Quick start

1. Download [`release/ShowFrontDirection.rbxmx`](release/ShowFrontDirection.rbxmx)
2. Copy to `%LOCALAPPDATA%\Roblox\Plugins\`
3. Restart Studio
4. Toolbar **Direction** → open the panel

**Usage**

1. Select a `BasePart` or `Model`
2. **Show Direction** — read the green FRONT stick
3. **Flip Front** if facing is wrong (undoable)
4. **Collision Mesh** when you need hitbox vs visual
5. **Clear Direction** when done

Studio’s built-in collision setting (same flag the plugin toggles):  
**File → Studio Settings → Physics → Show Decomposition Geometry**

---

## Install from source

1. Plugins → Plugins Folder  
2. Create a plugin Script named `ShowFrontDirection`  
3. Paste [`src/ShowFrontDirection.luau`](src/ShowFrontDirection.luau)  
4. Save / restart Studio  

---

## Common use cases

- **FPS muzzle check** — confirm FRONT is the real fire direction before tracers / hitscan  
- **Relative facing** — multi-select two parts and see yaw vs `REF` (catch 180° flips)  
- **Flip Front** — when FRONT is backward, flip facing via pivot only; mesh appearance stays put (undoable)  
- **Collision Mesh** — one click toggles Studio decomposition geometry to compare visual mesh vs hitbox (“air walls”)  
- **PrimaryPart setup** — spot models missing `PrimaryPart` while aligning axes  
- **Imported mesh axes** — quickly see if LookVector matches what the mesh looks like 

---

## Project layout

```text
roblox-show-front-direction/
├── README.md
├── LICENSE
├── src/ShowFrontDirection.luau
├── release/ShowFrontDirection.rbxmx
└── docs/                         ← screenshots for this README
    ├── 01-muzzle-front.png
    ├── 02-relative-yaw.png
    ├── 03-no-primarypart.png
    ├── 04-panel-ui.png
    ├── 05-example.png
    └── 06-collision-mesh.png
```

**Screenshots go in `docs/`.** Panel button icons stay as `rbxassetid://…` in source (not PNG files).

| Panel action | Asset |
|--------------|--------|
| Show Direction | `rbxassetid://138765309367625` |
| Flip Front | `rbxassetid://123677287853400` |
| Clear Direction | `rbxassetid://140229921008967` |
| Collision Mesh | `rbxassetid://91280463633162` |

---

## Changelog

### 2026-12-08

- Floating panel UI (single toolbar button)
- Flip Front (pivot-only)
- Collision Mesh option (Studio decomposition geometry)
- Panel icons for all actions
- Docs screenshots for panel, example prop, and collision hull
- Release package: `.rbxmx`

---

## License

MIT — see [LICENSE](LICENSE). Copyright (c) 2026 PMpony
