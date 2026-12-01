# frogger-build-tools (Private)

Personal local manifest and build/optimization scripts for Nothing Phone (4a) (`frogger`).

## Contents
- `local_manifests/frogger.xml` — Tracks `Starlight142` forks (`evox-a16`, `a16`, `a17` branches)
- `setup_other_rom.sh` — Sets up `frogger.xml`, product makefile, private signing keys, and patches for any ROM tree
- `build_frogger.sh` — Clean-env multi-ROM build wrapper with NVMe `ccache`, RAM-safe `-j`, and automatic `performance` governor / VM cache tuning
- `optimize_build_env.sh` — Configures `ccache`, checks RAM/swap/deps/keys, and provides `--tune-system`, `--restore-system`, and `--create-swapfile`
- `upload_release.sh` — Publishes split ROM zip + images + checksums to GitHub Releases
- `EVOLUTION_X_BUILD_GUIDE.md` — Full setup notes and command reference

## Quick Start (New ROM)
```bash
./setup_other_rom.sh /path/to/rom --branch a16 --sync
LINEAGE_TOP=/path/to/rom ./build_frogger.sh
```

## Credits
- [FroggerSpace](https://github.com/FroggerSpace) (`Samarth`, `Sabu Siyad`, `hiroshi`) — upstream `frogger` trees
- [justjoshin78/frogger-lineage](https://github.com/justjoshin78/frogger-lineage) — original `build_frogger.sh` concept and Android 16 (`23.2`) backport
