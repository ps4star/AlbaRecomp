# AlbaRecomp launcher sources

> **Playing the game? You don't need anything in this folder.** Download the launcher for your system from the
> [Releases page](https://github.com/ps4star/AlbaRecomp/releases) (Linux ARM64, e.g. a Raspberry Pi:
> `AlbaRecompLauncher_linux_arm64`), run it, and press **Build**: that compiles the game on your own computer.
> The scripts here build the launchers themselves, on the maintainer's Windows PC (WSL); they cannot run elsewhere.

The launcher (Odin): `*.odin` here, with the `iv_*` libraries of `shared/` as the `shared` collection.

It is built inside the AlbaRecomp project (it lives there as `launcher/`; it is WhiteRecomp's launcher with
FINAL FANTASY XIII-2's names and options -- `alba.odin`), because what the launcher carries -- its `bundle.bin`:
the translated game code, the runtime and FFmpeg's libraries -- comes from that project's build:

    sh launcher/build.sh all      # build/AlbaRecompLauncher_windows.exe and build/AlbaRecompLauncher_linux
    sh launcher/build.sh linux_arm64   # build/AlbaRecompLauncher_linux_arm64
    sh launcher/publish.sh        # copies these sources into this repo
    sh launcher/publish.sh release vX.Y.Z   # (after committing and pushing) uploads the launchers to a GitHub release

`bundle.bin` is not in this repo (it is made per target by `tools/bundle`, and is embedded in the launchers).
The launchers are on the repo's GitHub Releases, not in the repo.
