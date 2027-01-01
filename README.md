# Pirate Game

Open project.godot with Godot 4.8 Standard and press F5. The project uses Forward+ and GDScript. No addons are required. Allow the first texture import to finish.

Use WASD and the mouse to explore. Shift sprints, Space jumps and swimming is automatic. V toggles survey flight. In flight Space ascends and Ctrl descends. Escape toggles mouse capture.

Press **N** or **F6** while playing to load the next seed. Hold Shift with either key to go back. The displayed seed can also be set on Main in the editor. This test control discards the current world and resets flight. The generator levels a small landing area and the player waits for a dry terrain hit before controls resume.

## Working together

Clone https://github.com/the033003/PirateGame with a GitHub account granted write access. Set your own Git author name and verified or GitHub noreply email on your machine. Update main with `git pull --ff-only`, create a feature branch with `git switch -c feature/name`, then commit and run `git push -u origin HEAD`. Review each other's changes in pull requests. Keep Godot UID and import metadata in Git. Local caches, exports and editor binaries stay out.

## World

Change world_seed on Main to explore another archipelago. The same Godot version, generator revision, seed and cell coordinates are needed to reproduce terrain. Changing the generator can move saved landmarks. Networking and persistence are future work.

- archipelago.gd creates two to four islands per 3 by 3 region, with a central island and satellites arranged along a bending axis. Empty cells cost no terrain jobs. world.gd prioritizes nearby 790 m cells, runs two worker jobs at most and installs one completed island per frame. It streams up to 21 requested cells with an eviction buffer of up to 25 total. Geometry, heightmap collisions and batched decorations belong to each cell.
- island.gd produces 193 by 193 samples at 2 m spacing. Bent chains, domain warping and variable uplift define the relief. A downhill runoff pass incises and deposits sediment. This is a simplified model without lake simulation. Terrain has three coarser index buffers. Heightfields cannot represent caves or overhangs. Vegetation remains visual only. The shared palm, canopy, understory and grass meshes are generated at startup. Plant roots use seeded offsets and sample the terrain triangles.
- outcrop.gd builds individually capped, overlapping stone shells in the island worker. Each bottom cap sits below the minimum height of the terrain cells under its footprint. world.gd creates one static triangle collider per rocky island from the rendered rock mesh. Keep displacement in the generator so physics follows the visible surface.
- scenes/ocean uses six Gerstner waves and a camera-following grid. The shader and CPU sampler share a clock. For future hull physics, get_wave_height samples undisplaced XZ coordinates. Account for horizontal displacement when precise contact matters.
- Six profiles cover sheltered islands, broken reefs, steep spines, hooks, atolls and table islands. The ocean and controller derive from PirateTest. The occupied cell shares its collision samples with the ocean for shoaling and swash. The 8.8 second shoreline cycle includes a shorter advance, brief crest and longer return. Other cells use scene depth. This approximates breaking waves.

## Material pipeline

The checked-in textures are sufficient to play or export. To regenerate them from the root, run `python tools/bake.py` with Git, Rust 1.95+, Python 3 and Godot 4.8 available. An optional first argument selects the Godot console binary. The script uses build/mapsynth as a dedicated disposable checkout.

[MapSynth](https://github.com/xirtus/Mapsynth/tree/4b2b4022cc9e6c66f907776ca4c65d90fd8e9e4d) is an MPL-2.0 build tool. We bake its coast_sand_01, grass_ground, rock_face and bark_willow presets offline at 512 square. The forest_leaves_03 preset is downsampled to 256 square and tinted as foliage. The game contains generated maps only. Each surface uses one RGB albedo and one linear RGB texture holding OpenGL normal XY and roughness. Keep normal map detection off on packed maps to preserve blue. Godot generates mipmaps and compresses for desktop. The toolchain, temporary images and checkout stay out of exports.

## Verification and export

Run from the repository root with Godot 4.8 on PATH. Substitute the local console executable for godot as needed.

```
godot --headless --import
godot --headless --script check.gd
godot --resolution 1280x720 --script check.gd
godot --headless --export-pack "Windows Desktop" build/PirateGame.pck
godot --headless --main-pack build/PirateGame.pck --quit-after 150
```

The graphical check saves aerial, water and player views to user://view0.png through view7.png, including two phases at one shoreline, a grove and two cliff angles. The tests cover ground contact, swimming, streaming, exact height regeneration and additional seed boundaries. The layout test covers 289 regions. Headless tests switch seeds in both directions, exercise rapid reloads and regenerate 27 cells in reverse order and compare terrain, rock geometry and scatter signatures. Each shell is checked for paired directed edges, sphere topology, positive volume, buried foot vertices and clearance from spawn. The player capsule is swept into a cliff and dropped onto a beach rock. Append `-- --profile-coast` to the graphical check to time 120 rendered frames after warmup.

Create build/ before exporting. Install matching 4.8 release templates for a standalone Windows build. Run `godot --headless --export-release "Windows Desktop" build/PirateGame.exe`. Ship the executable and data pack together. Measure both the final ZIP and extracted directory against the 500 MB compressed target and 1 GB preferred installed budget. The pack alone excludes the engine.
