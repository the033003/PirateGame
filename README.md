# Pirate Game

Game name ideas:

- Tide or Die
- Tide Flies
- Sea's the day (already used)
- Ship Happens (already used)

Open project.godot with Godot 4.8 Standard and press F5. The project uses Forward+ and GDScript. No addons are required. Allow the first texture import to finish.

Use WASD and the mouse to explore. Shift sprints, Space jumps and swimming is automatic. V toggles survey flight in solo play. In flight Space ascends and Ctrl descends. Escape toggles mouse capture.

## Building a ship in solo play

A test boat faces out to sea off the starting beach. Swim to the stern net and hold **W** to climb onto the deck. Press **E** at the wheel and hold **W** to unfurl the sail. Placing a new deck on land replaces the test boat until you modify it.

Press **Tab** and choose **Build**. Select a blueprint or Remove piece. Left-click a green preview to place it. Right-click or press Escape to stow the mallet.

- **Raft** — Start with a deck on dry sand. R rotates it. The chevrons point toward the bow. Aim near an edge to extend the deck.
- **Upper decks** — Place a post or stairs, then aim Deck at the high end to start the next level. Decks are spaced 3.2 m apart with 2.8 m of headroom.
- **Hull** — Select Hull for straight panels or Rounded hull for a curved preview. H switches while placing. Straight fits one edge, or F fills a row. Rounded previews the entire deck you target and credits existing panels. Fit it separately on each level. Keep upper decks supported and leave openings over stairs.
- **Openings** — Remove piece cuts out one section without removing the keel. Fit a panel at the gap to repair it. Remove all sides on that level before changing its deck footprint.
- **Boarding** — Fit a climbing net to an exposed hull section before launching. Face the net and hold W or press Space. Face a rail from the deck and press Space to vault out.
- **Launch** — Stand on shore beside the hull, face the sea and hold G. Walk alongside it. Release G to coast. Pushing a beached ship furls its sails.
- **Material costs** — Main has an optional charge_ship_materials setting, off by default. Straight panels cost four sticks, nets cost three, and curved sections use their length. Refitting credits paid sticks and returns any surplus. Other pieces are free.
- **Sail** — Place a mast (6) with overhead clearance and a wheel (7) on a separate tile. Stow the mallet and stand near the wheel. Press E to take or leave the wheel. W unfurls the sails, S furls them, and A/D steer. Sail power stays set when you walk away.

This prototype keeps one temporary vessel. Changing seed or entering multiplayer clears it. The ground slide samples terrain, so use a clear beach. Rounded hulls use sampled displacement and a water mask. Compartments and flooding are still future work.

Press **N** or **F6** while playing to load the next seed. Hold Shift with either key to go back. The displayed seed can also be set on Main in the editor. This test control discards the current world and resets flight. The generator levels a small landing area and the player waits for a dry terrain hit before controls resume.

Press **Tab** after landing to open the last page you viewed. **Inventory** returns to the pack. **Build** shows the materials in both the pack and hotbar. Craft and Quests remain hover previews.

Click an item to carry it, then click a slot to place it. Dragging still works. **Shift + right-click** picks up half a stack, leaving the extra item behind when the count is odd. While carrying items, right-click an empty or matching slot to place one at a time. Placing outside the pack and hotbar throws the carried amount onto the ground. Closing the pack or changing pages returns unplaced items to the source. With an empty cursor, right-click an item for Equip, Use, Drop and Info. Using the bottle opens the note.

**Map** charts nearby islands and water as you explore. Each player has a separate chart for the current world. Drag to pan, scroll to zoom, and double-click to center on your position. Right-click to set or move a waypoint and right-click its cross to clear it. In solo play, the ship symbol tracks a placed wheel. The mouse wheel selects hotbar slots outside the map and building mode.

Press **E** to collect the nearest loose rock, stick or dropped item. Pickup notices show quantities at the upper right. **Sort** combines matching material stacks and puts quest items and valuables first, followed by usable items, then crafting materials and other non-usables. It leaves hotbar assignments alone. Tab closes the inventory and Escape backs out of the current menu. The host manages pickups for the crew. Each new world starts with a fresh inventory and one valuable bottle per player.

## Playing together on a LAN

Use the same game revision on each machine. The default is offline solo. After landing, press **F2**, choose **Host a crew**, then reopen F2 to see the host address. Up to three guests can open F2, enter that address and choose **Join by IP**. The default 127.0.0.1 is for two instances on the same machine. On a machine with multiple adapters, choose the address reachable by the crew. The host listens on UDP 28741.

F2 or Escape closes the panel. Menus release mouse capture and movement input while the simulation continues. Use **Leave session** to return to solo. The host controls seed changes for everyone. If the host leaves, clients return to local solo play. There is no host migration, matchmaking, relay, identity service or persistent save yet. This is intended for a trusted LAN.

## Movement and networking

- scenes/player/player.gd reads input separately from the fixed-tick motor. It limits diagonal speed, brakes on release, buffers jumps for 125 ms and allows 95 ms of grace after a ledge. A clearance probe handles small steps up to 29 cm. The capsule follows moving floors. Crew occupy layer 2 and collide with the environment on layer 1, allowing crewmates to pass each other.
- crew.gd runs the same motor for offline and hosted worlds. Guests send recent movement inputs with sequence numbers. The host advances each player once per physics tick and returns authoritative snapshots every third tick. Guests replay unacknowledged inputs and interpolate remote sailors. Cameras and mouse capture are local.
- Seed changes reset the session generation and discard old input. The host retains the landing cell and occupied remote cells. Water height uses the cell under each sample. Only the local view drives the ocean mesh. The wave clock and up to eight water interaction sources replicate from the host.
- For future gameplay, keep authoritative mutations on the host or solo simulation. Key persistent edits by world seed, cell and stable entity ID. Populate a joining guest with the current mutable state before enabling actions. Generation alone only reconstructs the base world. Increment Crew's protocol version for incompatible changes.

## Working together

Clone https://github.com/the033003/PirateGame with a GitHub account granted write access. Set your own Git author name and verified or GitHub noreply email on your machine. Update main with `git pull --ff-only`, create a feature branch with `git switch -c feature/name`, then commit and run `git push -u origin HEAD`. Review each other's changes in pull requests. Keep Godot UID and import metadata in Git. Local caches, exports and editor binaries stay out.

## World

Change world_seed on Main to explore another archipelago. The same Godot version, generator revision, seed and cell coordinates are needed to reproduce terrain. Changing the generator can move saved landmarks. World edits and persistence are future work.

- archipelago.gd creates two to four islands per 3 by 3 region, with a central island and satellites arranged along a bending axis. Empty cells cost no terrain jobs. world.gd prioritizes nearby 790 m cells, runs two worker jobs at most and installs one completed island per frame. It streams up to 21 requested cells with an eviction buffer of up to 25 local cells plus occupied crew cells and the landing cell. Geometry, heightmap collisions and batched decorations belong to each cell.
- island.gd produces 305 by 305 samples at 2 m spacing. Each island reserves room for a 20 m sandy shelf and a 104 m curved descent measured along the procedural coast profile. The outer slope flattens just below the shared seabed at 56 m depth. world.gd recentres the visible floor on the local streaming cell and uses an infinite physics plane for all players, including in empty cells. Bent chains, domain warping and variable uplift define the relief. A downhill runoff pass incises and deposits sediment. This is a simplified model without lake simulation. Terrain has three coarser index buffers. Heightfields cannot represent caves or overhangs. Vegetation uses shared Blender meshes with wind, cutout leaves and separate tree stumps. Trunk spacing keeps bushes clear of roots. Plant roots use seeded offsets and sample the terrain triangles.
- outcrop.gd builds individually capped, overlapping stone shells in the island worker. Each bottom cap sits below the minimum height of the terrain cells under its footprint. island_resources.gd creates one static triangle collider per rocky island from the rendered rock mesh. Keep displacement in the generator so physics follows the visible surface.
- scenes/ocean uses six Gerstner waves and a camera-following grid. The shader and CPU sampler share a clock. For future hull physics, get_wave_height samples undisplaced XZ coordinates. Account for horizontal displacement when precise contact matters.
- Six profiles cover sheltered islands, broken reefs, steep spines, hooks, atolls and table islands. The ocean and controller derive from PirateTest. The occupied cell shares its collision samples with the ocean for shoaling and swash. The 8.8 second shoreline cycle includes a shorter advance, brief crest and longer return. Two smaller spilling fronts travel up the underwater slope per cycle. The first adds up to 19 cm of lift at the default settings. Adjust breaker_height on Ocean to tune this. Other cells use scene depth. The crest, foam and spray approximate spilling waves without a fluid simulation.

The player and host sample shore_surface in ocean_controller.gd. Keep it synchronized with surf.gdshaderinc, which drives the water mesh and nearby spray. The spray is a single camera-local batch with world-anchored trajectories. Foam and spray are procedural visual effects driven by the shared wave clock, with no particle replication.

## Material pipeline

The checked-in textures are sufficient to play or export. To regenerate them from the root, run `python tools/bake.py` with Git, Rust 1.95+, Python 3 and Godot 4.8 available. An optional first argument selects the Godot console binary. The script uses build/mapsynth as a dedicated disposable checkout.

[MapSynth](https://github.com/xirtus/Mapsynth/tree/4b2b4022cc9e6c66f907776ca4c65d90fd8e9e4d) is an MPL-2.0 build tool. We bake its coast_sand_01, grass_ground, rock_face and bark_willow presets offline at 512 square. The forest_leaves_03 preset is downsampled to 256 square and tinted as foliage. The game contains generated maps only. Each surface uses one RGB albedo and one linear RGB texture holding OpenGL normal XY and roughness. Keep normal map detection off on packed maps to preserve blue. Godot generates mipmaps and compresses for desktop. The toolchain, temporary images and checkout stay out of exports.

### Ship assets

The base ship uses plain working timber, tarred wales, dark iron, hemp and undyed sailcloth. Keep insignia and decorative trim out of the base meshes. The rounded shell and stays are generated in `hull.gd` to follow the deck footprint. `ship.gd` shares the imported meshes and material across placements and keeps collision volumes separate.

The runtime files live in `art/ship`. Rebuild from the project root with Blender 5.2, Python with NumPy and Pillow, and Godot 4.8. The icon bake needs a graphics device.

```sh
python tools/ship_maps.py
blender --background --factory-startup --python-exit-code 1 --python tools/ship_art.py
godot --headless --import
godot --script tools/ship_icons.gd
godot --headless --import
```

The Blender script writes the GLB and a spaced-out editable object library in `build/shipwright.blend`. Regeneration replaces both files. Use the script for repeatable edits. The engine applies the material in `finish.gdshader`. RGB vertex color supplies the linear tint and alpha selects oak (1), iron (.75), canvas (.5) or hemp (.25). The linear textures pack value, normal X, normal Y and roughness in RGBA. Their weathering uses the existing MapSynth willow and coast sand bakes. Retain the texture import settings when rebaking.

Construction references include [wooden shipbuilding](https://upload.wikimedia.org/wikipedia/commons/a/ae/Wooden_ship-building.pdf#page=68) for the planks, deck beams, pillars and rails, [shipboard ladders](https://www.maritime.org/doc/nstm/ch600-3.pdf#page=16) for the stair structure, and Royal Museums Greenwich for [the wheel](https://www.rmg.co.uk/collections/objects/rmgc-object-18540), [mast](https://www.rmg.co.uk/collections/objects/rmgc-object-2299) and [reef ties](https://www.rmg.co.uk/collections/objects/rmgc-object-1196337). The [boarded crate](https://historicodessa.org/collections/museum/trunk-or-crate-1971-1464) and [boarding net](https://www.seacontractor.com/PRODUCTS/OTHERS-NETTING/SCS-SCRAMBLE-NET) informed the cargo and net construction. These are visual references across periods. The game pieces keep their original grid dimensions.

## Verification and export

Run from the repository root with Godot 4.8 on PATH. Substitute the local console executable for godot as needed.

```
godot --headless --import
godot --headless --script tools/test_movement.gd
godot --headless --script tools/test_inventory.gd
godot --headless --script tools/test_ship.gd
godot --headless --script tools/test_ship_art.gd
godot --script tools/test_wake.gd
godot --headless --script tools/test_mast_jump.gd
python tools/test_sessions.py
godot --headless --script check.gd
godot --resolution 1280x720 --script check.gd
godot --resolution 1280x720 --script tools/test_surf.gd
godot --headless --export-pack "Windows Desktop" build/PirateGame.pck
godot --headless --main-pack build/PirateGame.pck --quit-after 150
```

The surf test compares 4,096 CPU and GPU shoreline height samples, then renders an 8.8 second cycle and saves selected frames in build/surf. Append `-- --video` to write all 264 PNG frames at 30 samples per second.

The session runner starts a host and guests in separate processes on loopback UDP 29471 and 29472. Pass a Godot console executable path as its first argument if needed. The movement test uses a flat floor, two ledges and a moving platform.

The graphical check saves aerial, water and player views to user://view0.png through view7.png, including two phases at one shoreline, a grove and two cliff angles. The tests cover ground contact, swimming, streaming, exact height regeneration and additional seed boundaries. The layout test covers 289 regions. Headless tests switch seeds in both directions, exercise rapid reloads and regenerate 27 cells in reverse order and compare terrain, rock geometry and scatter signatures. Each shell is checked for paired directed edges, sphere topology, positive volume, buried foot vertices and clearance from spawn. The player capsule is swept into a cliff and dropped onto a beach rock. Append `-- --profile-coast` to the graphical check to time 120 rendered frames after warmup.

Create build/ before exporting. Install matching 4.8 release templates for a standalone Windows build. Run `godot --headless --export-release "Windows Desktop" build/PirateGame.exe`. Ship the executable and data pack together. Measure both the final ZIP and extracted directory against the 500 MB compressed target and 1 GB preferred installed budget. The pack alone excludes the engine.

## Island art and gathering

The runtime assets live in `art/island`. To rebuild from the project root, run `python tools/island_leaves.py` and `python tools/island_stone.py` with Pillow and NumPy installed, then `blender --background --factory-startup --python-exit-code 1 --python tools/island_art.py` with Blender 5.2. Reimport the project in Godot. The Blender script also writes an editable layout to `build/windward.blend`. Regenerating replaces that file. The GLB carries geometry and vertex data. Godot assigns the materials. Keep vertex alpha intact because it selects bark, end grain, grass and foliage and sets wind strength.

Each loaded island has a `Resources` child. Its `targets` dictionary uses world seed, cell, kind and placement index. IDs repeat when streaming the same generator version. Version any future saves if placement order changes. A target's `frame` is island-local. For trees it marks the cut and the pivot of `target.top` for a falling trunk. Use `set_harvested(id, true)` to swap a continuous tree for its stump or hide a shrub and `false` to restore it. No per-plant physics bodies are created.

For hits on `RockFaces/RockCollision`, pass the ray hit's face index to `rock_at_face`. An empty ID indicates permanent terrain or an invalid hit. Changing one stone rebuilds the island's shared collision, so batch frequent edits before adding mining at scale. Harvest state lasts for the loaded cell only. Gathering actions, rewards, networking and saved depletion belong to the future gameplay system.

Run `godot --script tools/test_island_art.gd` with a graphics device for instance and collision checks and `godot --headless --script check.gd` for procedural generation.
