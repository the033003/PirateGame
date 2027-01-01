"""Rebuild our Mapsynth textures with Python 3, Git, Rust 1.95 and Godot 4.8."""
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
REV = "4b2b4022cc9e6c66f907776ca4c65d90fd8e9e4d"
SOURCE = ROOT / "build/mapsynth"
GODOT = sys.argv[1] if len(sys.argv) > 1 else "godot"


def run(*args):
    subprocess.run(args, cwd=ROOT, check=True)


if __name__ == "__main__":
    SOURCE.parent.mkdir(exist_ok=True)
    (SOURCE.parent / ".gdignore").touch()
    if not SOURCE.exists():
        run("git", "clone", "https://github.com/xirtus/Mapsynth.git", SOURCE)
    run("git", "-C", SOURCE, "checkout", "--detach", REV)
    for preset in ("coast_sand_01", "grass_ground", "rock_face", "bark_willow", "forest_leaves_03"):
        run("cargo", "run", "--manifest-path", SOURCE / "Cargo.toml",
            "--release", "--locked", "--bin", "mapsynth", "--",
            "preset", preset, "--size", "512", "--out", "build/bake")
    run(GODOT, "--headless", "--script", "tools/pack.gd")
    run(GODOT, "--headless", "--import")
