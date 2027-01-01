# Pirate Game

Open project.godot with Godot 4.8 Standard and press F5. The project uses Forward+ and GDScript. No addons are required. Allow the first texture import to finish.

Use WASD and the mouse to explore. Shift sprints, Space jumps and swimming is automatic. V toggles survey flight. In flight Space ascends and Ctrl descends. Escape toggles mouse capture.

## Working together

Clone https://github.com/the033003/PirateGame with a GitHub account granted write access. Set your own Git author name and verified or GitHub noreply email on your machine. Update main with `git pull --ff-only`, create a feature branch with `git switch -c feature/name`, then commit and run `git push -u origin HEAD`. Review each other's changes in pull requests. Keep Godot UID and import metadata in Git. Local caches, exports and editor binaries stay out.

## World

Change world_seed on Main to explore another archipelago. The same Godot version, generator revision, seed and cell coordinates are needed to reproduce terrain. Changing the generator can move saved landmarks. Networking and persistence are future work.

- world.gd prioritizes nearby 660 m cells, runs two worker jobs at most and installs one completed island per frame. It streams up to 21 requested cells with an eviction buffer of up to 25 total. Geometry, heightmap collisions and batched decorations belong to each cell.
- island.gd produces 193 by 193 samples at 2 m spacing. Bent chains, domain warping and variable uplift define the relief. A downhill runoff pass incises and deposits sediment. This is a simplified model without lake simulation. Terrain has three coarser index buffers. Heightfields cannot represent caves or overhangs. Rocks and vegetation are visual only.
- scenes/ocean uses six Gerstner waves and a camera-following grid. The shader and CPU sampler share a clock. For future hull physics, get_wave_height samples undisplaced XZ coordinates. Account for horizontal displacement when precise contact matters.
- The sand, grass and rock albedos are Ground054, Grass001 and Rock030 from [ambientCG](https://ambientcg.com/license), CC0 1.0. The ocean and controller derive from the supplied PirateTest project.

## Verification and export

Run from the repository root with Godot 4.8 on PATH. Substitute the local console executable for godot as needed.

```
godot --headless --import
godot --headless --script check.gd
godot --resolution 1280x720 --script check.gd
godot --headless --export-pack "Windows Desktop" build/PirateGame.pck
godot --headless --main-pack build/PirateGame.pck --quit-after 150
```

The graphical check also saves aerial, water and player views to user://view0.png through view2.png. The tests cover ground contact, swimming, streaming, exact height regeneration and additional seed boundaries.

Create build/ before exporting. Install matching 4.8 release templates for a standalone Windows build. Run `godot --headless --export-release "Windows Desktop" build/PirateGame.exe`. Ship the executable and data pack together. Measure both the final ZIP and extracted directory against the 500 MB compressed target and 1 GB preferred installed budget. The pack alone excludes the engine.
