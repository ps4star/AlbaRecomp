# AlbaRecomp

Extremely optimized re-compilation of FF13-2 currently targeting x64 Windows, x64/ARM64 Linux and macOS.

AlbaRecomp builds a native port of **FINAL FANTASY XIII-2** on your own computer. It uses your own Steam version of the game to do this. It is the sister project of [WhiteRecomp](https://github.com/ps4star/WhiteRecomp) (FINAL FANTASY XIII), built with the same translator, runtime and launcher.

If you're having issues (rendering, slowdowns) with the recomp, please join the Discord and message me: https://discord.gg/FHpmpnBJC

The core translation component (XRC; x86 -> C translator+re-compiler) is open source! It lives at https://github.com/ps4star/XRC

> [!IMPORTANT]
> AlbaRecomp does **not** contain the game or any copyrighted game data or assets. You need a legitimate copy of FINAL FANTASY XIII-2 installed from Steam (the current Steam version).

## I Am Looking For Work

Hi! My Internet name is ps4star and I'm currently making barely above a living wage working as an IRL physical security guard. I have about 8 years of (completely self-taught) total software development experience and 4 years of reverse-engineering experience. I am looking for any full-time or temporary/contract software engineering or reverse-engineering work. You could also hire me to do a recomp or specific port(s) of your favorite game, if you want.

I have experience in low-level ecosystems such as C, Odin, and various ISA assembly languages. I specifically love to optimize the ever-loving crap out of software to take full advantage of a user's hardware. Please reach out to me on discord (username is ps4star), or send me an e-mail at star_recomps@proton.me

## Download

Get the launcher for your system from the [Releases page](https://github.com/ps4star/AlbaRecomp/releases):

| System | File |
| --- | --- |
| Windows (64-bit) | `AlbaRecompLauncher_windows.exe` |
| Linux (x86-64) | `AlbaRecompLauncher_linux` (run `chmod +x` on it first; less tested than Windows; needs glibc 2.35 or newer: Ubuntu 22.04, Debian 12, Fedora 36, SteamOS 3 and later) |
| Linux (ARM64) | `AlbaRecompLauncher_linux_arm64` (run `chmod +x` on it first; glibc 2.35 or newer, as above; the least tested: it builds and runs the game on the ARM64 computer itself, which needs Clang, Vulkan drivers and SDL2) |
| macOS 11 or newer (Apple silicon or Intel) | `AlbaRecompLauncher_macos.zip`: unzip it and open `AlbaRecomp.app`. It isn't signed, so the first time right-click it and choose **Open** (or run `xattr -dr com.apple.quarantine AlbaRecomp.app`). **Experimental and untested so far**: see [macOS](#macos). |

Put the launcher in a folder of its own. **Build** creates the game beside it.

## Quick start

1. **Start the launcher.** It finds the game through Steam. If it doesn't, press **Browse…** and pick the `FINAL FANTASY XIII-2` folder (the one containing `alba_data`).
2. **Install what it says is missing.** Usually that's just a C compiler. The launcher offers to install one, and asks for administrator permission only for an install that needs it.
3. **Options** (optional). See [Options](#options) below.
4. **Build.** This compiles the game, which takes a few minutes. The result is `AlbaRecomp.exe` (Linux: `AlbaRecomp`) beside the launcher, with `AlbaRecomp.cfg` next to it, which records where your game and saves are.
5. **Run** starts the game. You can also start `AlbaRecomp.exe` directly.

**Cutscenes** play straight from the game's own movie files, through the game's own Bink library (`bink2w32.dll`, translated like the rest of the game): there is nothing to convert.

**The launcher's language:** the drop-down at the top right of its window (English, 日本語, 繁體中文, 简体中文, 한국어, Русский, Deutsch, Français, Español, Português (Brasil), Italiano, Polski). It changes only the launcher's own text.

**As AppImage** (Linux launchers: the switch above **Build**). When it's on, Build makes one file, `AlbaRecomp-x86_64.AppImage` (or `-aarch64` on ARM64), instead of `AlbaRecomp` and its `AlbaRecomp.cfg`: the game, its settings and an icon packed into a single program you can keep anywhere. **Run** starts it. AppImages open through FUSE (`libfuse2` / `libfuse2t64`); without it, Run has the AppImage unpack itself to a temporary folder first. With `mksquashfs` installed (`squashfs-tools`) the AppImage is compressed (about a third of the size); without it, it's packed uncompressed.

A **Build** compiles only what changed since the last one, so a second Build is much quicker than the first. **Clear Cache** (left of Build) deletes everything the launcher and the game have stored: the whole data folder (`%LOCALAPPDATA%\ff13-2-launcher` on Windows, `~/Library/Application Support/ff13-2-launcher` on macOS, `~/.local/share/ff13-2-launcher` on Linux) -- the unpacked sources, the compiled objects and an FFmpeg you put in `ffmpeg/` yourself -- and, beside the launcher, the built game with its `.cfg`, logs, crash reports and pipeline caches (nothing else in that folder), so the next Build starts over and compiles everything. Use it if a Build behaves strangely. After you update the launcher, it notices that your game was built by the older one and asks you to **Clear Cache and Build** -- do that, or the game keeps the old code and its bugs (Run reads **Rebuild to Run** until then). Kept: your saves (`cdrive`) and the launcher's settings. While a task runs, **Cancel** appears left of the buttons.

## Requirements

- **FINAL FANTASY XIII-2 from Steam.** AlbaRecomp reads the game program (`ffxiii2img.exe`, which must be the current Steam version, unmodified) and all the game's files from your install. It uses the game's own movie decoder (`bink2w32.dll`) to play cutscenes. A patched `ffxiii2img.exe` is refused: have Steam restore it (Properties > Installed Files > Verify integrity of game files).
- **Clang** (the C compiler the game is built with).
  - On Windows: LLVM-MinGW, or MSYS2's Clang. Visual C++ can't build the game.
  - On Linux: `clang`, or GCC (`gcc`) if you prefer it.
  - On macOS: Apple's command line tools (`xcode-select --install`; the launcher offers to start that).
  - The launcher lists every compiler it can use and offers to install Clang if there is none.
  - If you installed Clang and the launcher still doesn't find it, use **Choose clang.exe…** (Windows) or **Choose clang…** (macOS) in its "A C compiler is needed" dialog and pick the compiler yourself. The dialog also lists every compiler it tried and why it couldn't use it. LLVM's own Windows download targets Visual C++ and can't build the game: use LLVM-MinGW.
  - **Steam Deck (SteamOS):** SteamOS removes the C headers from its system, so Clang alone can't build anything. The launcher's **Install it for me** unlocks SteamOS's read-only system, installs Clang and puts the headers back (it asks for your password: set one first with `passwd` in Konsole if you haven't). A SteamOS update undoes this; press Install it for me again afterwards.
- **A GPU with Vulkan** (1.0 or newer; 1.3 is best).
- **SDL2 (Linux):** the launcher's window and the game both use it, on Wayland or X11. Most desktops already have it. When it is missing, the launcher says so when it starts and offers to install it; or install `libsdl2-2.0-0` (Ubuntu, Debian), `SDL2` (Fedora) or `sdl2` (Arch) yourself. The macOS app carries its own.

## Status

The whole game is translated and runs on Windows. It has been played from the start through the opening and into New Bodhum: the Valhalla battle against Chaos Bahamut, the scenes that follow and the first battles on the beach, with Bink cutscenes, sound and controllers. Much of the rest of the game hasn't been played on the port yet, so please report anything that goes wrong (with the game's `AlbaRecomp.log`, beside it).

Not in this release yet (they are FINAL FANTASY XIII features of WhiteRecomp's launcher that haven't been brought over): ultrawide and 16:10, HDR, frame rates over 60, TAA / FSR / DLSS and the Cross-Compile tab.

## Built-in fixes

Some of FINAL FANTASY XIII-2's own graphics bugs are fixed in every build, with nothing to turn on. AlbaRecomp replaces the game's faulty shaders with its own versions:

- **Depth of field:** the blur in the field and in battle is a smooth, round blur instead of a blocky one. The Valhalla opening is fixed the same way.
- **Cutscene depth of field:** only the background is blurred. Characters in the foreground stay sharp, and their colours no longer smear into the blurred background around them.
- **Shadows** of cut-out leaves and foliage (palm trees, plants) have their proper shapes instead of solid blocks.
- **Rain** no longer looks too thick or distorts the picture too strongly.

## Features & Mods

### HD Textures (4K GUI)

**4K GUI:** the HD Fonts and GUI mod ([Nexus Mods](https://www.nexusmods.com/finalfantasyxiii2/mods/40?tab=files&file_id=150)) replaces the game's text, menus and battle HUD with high-resolution versions. **Get** opens its download page; download the **(STANDALONE VERSION) HD Fonts and GUI** ZIP, then press **Import ZIP…** and pick it. The launcher unpacks only the textures (about 0.6 GB) into `alba_data_hd` in the game folder; nothing of the mod runs. **HD Textures** then turns them on or off, with no rebuild. The mod's shader fixes are not taken from it: AlbaRecomp has its own (see Built-in fixes).

### Boosters

**Boosters** (Off by default) adds these keys to the game. Each one switches on and off while you play, and its state shows at the top left for a few seconds:

| Key | Booster |
| --- | --- |
| F1 | Game speed: 1x, 2x, 4x, 8x, then back to 1x |
| F2 | Invincible party: your party takes no damage |
| F3 | Max gil: 999,999,999 gil; your own gil comes back when you switch it off |
| F4 | One-hit kills |
| F8 | Max CP: 999,999 CP for every character, and Crystarium nodes cost nothing; your own CP (still earned) comes back when you switch it off |

## macOS

macOS support has not been run on a Mac yet. Reports of what works and what doesn't are very welcome.

- **The game files:** FINAL FANTASY XIII-2 on Steam is a Windows game, so Steam for macOS won't install it. Copy the `FINAL FANTASY XIII-2` folder from a Windows PC (or from a CrossOver or Whisky install of Steam), then pick it with **Browse…**.
- **What Build makes:** a native game for your Mac (ARM64 on Apple silicon, x86-64 on Intel Macs) in `~/Library/Application Support/ff13-2-launcher/game`, not beside the launcher. **Run** starts it.
- **A Mac app for the game:** each Build also puts **FINAL FANTASY XIII-2 (AlbaRecomp).app** in `~/Applications`. Start the game from there, Launchpad or Spotlight without opening the launcher.
- **Graphics, sound and controllers:** the app carries MoltenVK (Vulkan on Apple's Metal) and SDL2, so there is nothing to install.

## Options

The **Options** tab is saved between sessions.

- **Build options:** most options change how the game is compiled, so they take effect the next time you press **Build**.
- **Game options:** **Resolution**, **Window Scaling**, **Start Fullscreen**, **Graphics** and **Pipeline Build Threads** are passed to the game when it starts. They take effect the next time you start the game, with no rebuild.

### Display

- **Resolution:** the resolution the game renders at, passed to the game as `-Width=W -Height=H`: 854 x 480, 960 x 540, **1280 x 720** (default), 1600 x 900, 1920 x 1080, 2560 x 1440, 3200 x 1800 or 3840 x 2160. Higher is sharper and costs more GPU time. The game's window can be resized or maximized, and **F11** switches fullscreen on and off; the picture is scaled to fit the window with its shape kept.
- **Window Scaling:** **Fit** (default) keeps the picture's 16:9 shape, with black bars in a window of another shape. **Stretch** fills the whole window.
- **Start Fullscreen:** **On** opens the game in borderless fullscreen; **F11** still switches. **Off** (default) opens a window.
- **FPS:** the frame rate cap, **30** or **60** (default).
- **Graphics Driver:** **Vulkan**, the port's own renderer.

### Graphics

**Graphics** is a preset for shadows and anti-aliasing:

| Choice | Shadows | Anti-aliasing |
| --- | --- | --- |
| Ultrafast (Worst Quality) | Off | Off |
| Fast | 512 x 512 | 2x FXAA |
| **Fancy (Default)** | 1024 x 1024, the game's default | 4x FXAA |
| Ultrafancy | 8192 x 8192 | 8x FXAA |
| Custom | As set below | As set below |

**Custom** shows **Shadow Resolution** (passed to the game as `-Shadow=N`; **Off** draws no shadow maps at all), **Anti-alias Method** (**FXAA**, a cheap filter on the 3D image that leaves the HUD sharp, or the game's own **MSAA**, `-MSAA=N`) and **Anti-alias Quality** (1x, 2x, 4x or 8x). **Anisotropic Filtering** (On by default) keeps ground and walls sharp at a distance.

### Audio & Controls

- **Audio:** **On** (default), or **Off**: no sound and no audio processing at all.
- **Gamepad Scanning:** any controller SDL2 knows (Xbox, PlayStation, Switch and most others) is presented to the game as an Xbox 360 controller. **Every 2 seconds** (default) finds a controller plugged in while you play; **Once** only uses those connected when the game starts. A controller SDL2 has no layout for is given a standard one (left stick, right stick, triggers, face buttons and D-pad) instead of being ignored, and the game's log lists every controller found.

### Cutscenes

**Play** (default) or **Auto-skip** every cutscene.

### Steam

**Steam Integration:** **On** (default) while Steam is running: achievements unlock on your Steam account, the Steam overlay works (Shift+Tab, and the achievement pop-ups), Steam and Discord show you playing FINAL FANTASY XIII-2, and your saves are kept in step with Steam Cloud. Saves newer in the cloud are copied in when the game starts; saves you make are uploaded. A save it replaces is kept in `save_cloud_backup`, beside the save folder. A save copied by hand into Steam's own save folder (`Steam\userdata\<id>\292140\remote`) is picked up too, even with Steam closed. **Off:** none of this; your saves stay in the launcher's data folder, in `cdrive`. It takes effect the next time you start the game, with no rebuild.

### Performance

**Pipeline Build Threads:** how many threads prepare the renderer's graphics pipelines in the background (**Best**, the default, is half your CPU threads, 1 to 8).

### Build

- **Compiler:** the C compiler that builds the game. Clang is the default and makes a noticeably faster game; on Linux, GCC is offered too.
- **Optimization Level:** **1** (default, recommended); 0 is only for debugging, and 2 and 3 build slower without measuring faster.
- **Profile-Guided Optimization:** **On** (default): the game is compiled with a profile recorded while playing it (about 8% less CPU time per frame on the main thread in battle). On Windows it needs LLVM's linker (`ld.lld.exe`) next to `clang.exe` (MSYS2: the `mingw-w64-ucrt-x86_64-lld` package).
- **Link-Time Optimization:** **Off** (default) or **On** (`-flto`; a much slower Build).
- **Experimental Optimizations:** **Off** (default); **On** also enables newer, less tested optimizations that may break things.
- **Debug & Profile Tools:** **Off** (default): the game prints nothing and opens no console window. **On:** a console window with logs, an FPS counter, stack traces on crashes and the `XRC_` diagnostic switches.

Every Build also uses `-march=native` (the game is compiled for your own CPU) and fast math minus the parts that change results, as WhiteRecomp does.

## What the download contains

- **The launcher program.** Packed inside it are:
  - **The translated game code:** C source files generated from the game program (and from its Bink library) and compiled on your computer.
  - **The runtime those sources run on:** C sources for memory, threads, files, graphics (Vulkan), sound and movies.
  - **FFmpeg's libraries** (libavformat, libavcodec, libswresample, libavutil; LGPL 2.1 or later), which the game is linked with.
- **`THIRD_PARTY_LICENSES.txt`:** the licenses of the libraries and fonts in the launcher, and of FFmpeg, with where to get its source and how to use your own build of it.

## Building the launcher

The launcher's sources are in [`launcher_src/`](launcher_src/). It's written in [Odin](https://odin-lang.org/) and is built inside the main project, because the bundle it carries (the translated code and the runtime) comes from that project's build. See [`launcher_src/README.md`](launcher_src/README.md).

## Thanks

- Everyone who tested and reported on [WhiteRecomp](https://github.com/ps4star/WhiteRecomp): AlbaRecomp runs on the same runtime.
