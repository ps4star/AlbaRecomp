# AlbaRecomp

<a href="https://recomplauncher.com/game/albarecomp"><picture><source media="(prefers-color-scheme: dark)" srcset="https://recomplauncher.com/assets/press/launcher/badge-light.svg"><img alt="Get it on RecompLauncher" src="https://recomplauncher.com/assets/press/launcher/badge-dark.svg" height="48"></picture></a> <a href="https://discord.gg/akt9j2qSM9"><img alt="Join the Discord" src="https://img.shields.io/badge/Discord-Join%20the%20server-5865F2?style=for-the-badge&logo=discord&logoColor=white" height="48"></a>

Extremely optimized re-compilation of FF13-2 currently targeting x64 Windows, x64/ARM64 Linux and macOS.

AlbaRecomp builds a native port of **FINAL FANTASY XIII-2** on your own computer. It uses your own Steam version of the game to do this. It is the sister project of [WhiteRecomp](https://github.com/ps4star/WhiteRecomp) (FINAL FANTASY XIII), built with the same translator, runtime and launcher.

Official Discord: https://discord.gg/FHpmpnBJC

The core translation component (XRC; x86 -> C translator+re-compiler) is open source! It lives at https://github.com/ps4star/XRC

> [!IMPORTANT]
> AlbaRecomp does **not** contain the game or any copyrighted game data or assets. You need a legitimate copy of FINAL FANTASY XIII-2 installed from Steam (the current Steam version).

## Download

Get the launcher for your system from the [Releases page](https://github.com/ps4star/AlbaRecomp/releases):

| System | File |
| --- | --- |
| Windows (64-bit) | `AlbaRecompLauncher_windows.exe` |
| Linux (x86-64) | `AlbaRecompLauncher_linux` (run `chmod +x` on it first; less tested than Windows; needs glibc 2.35 or newer: Ubuntu 22.04, Debian 12, Fedora 36, SteamOS 3 and later) |
| Linux (ARM64) | `AlbaRecompLauncher_linux_arm64` (run `chmod +x` on it first; glibc 2.35 or newer, as above; the least tested: it builds and runs the game on the ARM64 computer itself, which needs Clang, Vulkan drivers and SDL2) |
| macOS 10.15 Catalina or newer on Intel, macOS 11 or newer on Apple silicon | `AlbaRecompLauncher_macos.zip`: unzip it and open `AlbaRecomp.app`. It isn't signed, so the first time right-click it and choose **Open** (or run `xattr -dr com.apple.quarantine AlbaRecomp.app`). **Experimental and untested so far**: see [macOS](#macos). |

Put the launcher in a folder of its own. **Build** creates the game beside it.

The `AlbaRecomp-vN-windows-x64.zip`, `-linux-x64.tar.gz` and `-linux-arm64.tar.gz` files on the same page are these launchers packed for [RecompLauncher](https://recomplauncher.com), with its `recomplauncher.json`: there you pick your FINAL FANTASY XIII-2 folder, RecompLauncher has AlbaRecomp build the game, and Play starts it.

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

- **FINAL FANTASY XIII-2 from Steam.** AlbaRecomp reads the game program (`ffxiii2img.exe`, which must be the current Steam version, unmodified) and all the game's files from your install. It uses the game's own movie decoder (`bink2w32.dll`) to play cutscenes. A patched `ffxiii2img.exe` is refused: have Steam restore it (Properties > Installed Files > Verify integrity of game files). Both Steam editions work: the North America / Europe one and the region-locked Asian one (the Home tab shows **EN** or **JP**). With the Asian edition, **Subtitles & UI** offers English, Japanese, Korean and Traditional Chinese (the languages that edition has), and the game picks its voices itself, so the **Voice** choice is greyed out.
- **Clang** (the C compiler the game is built with).
  - On Windows: LLVM-MinGW, or MSYS2's Clang. Visual C++ can't build the game.
  - On Linux: `clang`, or GCC (`gcc`) if you prefer it.
  - On macOS: Apple's command line tools (`xcode-select --install`; the launcher offers to start that).
  - The launcher lists every compiler it can use and offers to install Clang if there is none. On Windows, **Install it for me** downloads LLVM-MinGW (release 20261117, from its GitHub page; checked) into the launcher's own folder in AppData and uses its `clang.exe`: nothing to set up.
  - If you installed Clang and the launcher still doesn't find it, use **Choose clang.exe…** (Windows) or **Choose clang…** (macOS) in its "A C compiler is needed" dialog and pick the compiler yourself. The dialog also lists every compiler it tried and why it couldn't use it. LLVM's own Windows download targets Visual C++ and can't build the game: use LLVM-MinGW.
  - **Steam Deck (SteamOS):** SteamOS removes the C headers from its system, so Clang alone can't build anything. The launcher's **Install it for me** unlocks SteamOS's read-only system, installs Clang and puts the headers back (it asks for your password: set one first with `passwd` in Konsole if you haven't). A SteamOS update undoes this; press Install it for me again afterwards.
- **A GPU with Vulkan** (1.0 or newer; 1.3 is best).
- **SDL2 (Linux):** the launcher's window and the game both use it, on Wayland or X11. Most desktops already have it. When it is missing, the launcher says so when it starts and offers to install it; or install `libsdl2-2.0-0` (Ubuntu, Debian), `SDL2` (Fedora) or `sdl2` (Arch) yourself. The macOS app carries its own.

## Status

The whole game is translated and runs on Windows. It has been played from the start through the opening and into New Bodhum: the Valhalla battle against Chaos Bahamut, the scenes that follow and the first battles on the beach, with Bink cutscenes, sound and controllers. Much of the rest of the game hasn't been played on the port yet, so please report anything that goes wrong (with the game's `AlbaRecomp.log`, beside it).

## Built-in fixes

Some of FINAL FANTASY XIII-2's own graphics bugs are fixed in every build, with nothing to turn on. AlbaRecomp replaces the game's faulty shaders with its own versions:

- **Depth of field:** the blur in the field and in battle is a smooth, round blur instead of a blocky one. The Valhalla opening is fixed the same way.
- **Cutscene depth of field:** only the background is blurred. Characters in the foreground stay sharp, and their colours no longer smear into the blurred background around them.
- **Shadows** of cut-out leaves and foliage (palm trees, plants) have their proper shapes instead of solid blocks.
- **Rain** falls in the world and no longer looks too thick or distorts the picture too strongly: the rain streak texture is shifted as Krisan Thyme's **Leviathan's Tears** mod shifts it, so the streaks show much less (done in AlbaRecomp itself: nothing of the mod is needed).
- **Movie edges:** above 720p the original game leaves a thin line of wrong pixels along the right and bottom edges of the movies (the picture is placed for 1280 x 720 and its edge pixels read past the picture). AlbaRecomp fits the movies to whole pixels at your resolution and keeps those edge pixels inside the picture.

## Features & Mods

### HD Textures

**FF XIII-2 HD:** the FF XIII-2 HD mod ([Nexus Mods](https://www.nexusmods.com/finalfantasyxiii2/mods/1)) replaces the game's textures and character models with high-resolution ones. **Get** opens its download page; download its ZIP, then press **Import ZIP…** and pick it. The launcher does what the mod's own installer does, on copies of the game's archives, and puts the result in `alba_data_hd` in the game folder: your game files are not changed. It needs about 30 GB free while it runs and takes a while. The mod's tools are Windows programs: on Linux and macOS they run through Wine. The game reads one of two sets of archives, one for the English voices and one for the Japanese voices: the import makes the set for the Voice language chosen on the Features & Mods tab. If you switch the voices later, the launcher says so; press **Import ZIP Again…** to add the other set.

**4K GUI:** the HD Fonts and GUI mod ([Nexus Mods](https://www.nexusmods.com/finalfantasyxiii2/mods/40?tab=files&file_id=150)) replaces the game's text, menus and battle HUD with high-resolution versions. **Get** opens its download page; download the **(STANDALONE VERSION) HD Fonts and GUI** ZIP, then press **Import ZIP…** and pick it. The launcher unpacks only the textures (about 0.6 GB) into `alba_data_hd` in the game folder; nothing of the mod runs. **HD Textures** then turns them on or off, with no rebuild. The mod's shader fixes are not taken from it: AlbaRecomp has its own (see Built-in fixes).

### Console DLC

**Mega Patch (DLC):** the console versions' DLC (the extra costumes and weapons, Classic Serah included) from Krisan Thyme's **Console Content Patch** (v2.0.1), which is also in the **Final Fantasy XIII2 Mega fix pack** ZIP. Download the ZIP, then press **Import ZIP…** and pick it. Only the DLC is taken from it: the pack's other mods are not used (AlbaRecomp has its own rain fix, see Built-in fixes). The launcher applies the patch to copies of the files it needs, in memory, for the English and Japanese voices both. It keeps only the DLC files (about 12 MB) and serves them to the game next to its own archives, so your game files are not changed and nothing of the mod runs. The patch was made for the Steam version: with other game files the import says so and stops. **Console DLC** then turns it on or off, with no rebuild; it works with the HD textures too. Cross-compiled builds take it along: a Linux ARM64 build in its `mods` folder, and an Android APK carries it inside (Build the APK again after importing).

### Button Icons

**Better Button Icons:** Krisan Thyme's **Console Button Prompts** mod (v2.1, a .7z: [PCGamingWiki](https://community.pcgamingwiki.com/files/file/2870-final-fantasy-xiii-2-console-button-prompts-mod-v21/)) gives the game PlayStation and Xbox 360 button pictures, the Cinematic Action prompts included. **Get** opens its download page; download the .7z, then press **Import 7z…** and pick it. The launcher takes only the two button textures from it (nothing of the mod runs and your game files are not changed). With **Button Icons** On, a PlayStation controller shows its own buttons, any other controller the Xbox 360 ones, and with no controller the keyboard's keys (the game's On-Screen Button Explanations setting follows). **Force Console Buttons** picks one kind whatever is plugged in: **Keyboard**, **Generic Buttons** (the game's own controller pictures), **PS Buttons** or **XB Buttons**; **Auto** goes by the controllers plugged in.

### Cutscenes

**Cutscene Colors:** **Corrected** (default) shows the Bink cutscenes with their full range of colour, as they were made; **Original** shows them as the PC release does (dark scenes crushed to black, bright ones blown out). **Brightness**, **Contrast** and **Saturation** (percent; 100 as is) adjust the cutscenes' picture. They take effect the next time the game starts, with no Build needed.

### Boosters

**Boosters** (Off by default) adds these keys to the game. Each one switches on and off while you play, and its state shows at the top left for a few seconds. F1 opens the in-game options menu; press F1 again in it to go to the Game Speed slider (the other keys work there too, and the boosters have rows in it):

| Key | Booster |
| --- | --- |
| F1 | Game speed: a slider from 1x to 8x in steps of 0.25x (in the in-game menu, Left and Right change it) |
| F2 | Invincible party: your party takes no damage |
| F3 | Max gil: 999,999,999 gil; your own gil comes back when you switch it off |
| F4 | One-hit kills |
| F8 | Max CP: 999,999 CP for every character, and Crystarium nodes cost nothing; your own CP (still earned) comes back when you switch it off |

On Android, the **OPTIONS** button and **LB and RB together** on a controller open the in-game options menu, which has the boosters' rows: tap one, or choose it and press **A**, to switch it. See [In-game options menu](#in-game-options-menu).

## macOS

macOS support has not been run on a Mac yet. Reports of what works and what doesn't are very welcome.

- **The game files:** FINAL FANTASY XIII-2 on Steam is a Windows game, so Steam for macOS won't install it. Copy the `FINAL FANTASY XIII-2` folder from a Windows PC (or from a CrossOver or Whisky install of Steam), then pick it with **Browse…**.
- **What Build makes:** a native game for your Mac (ARM64 on Apple silicon, x86-64 on Intel Macs) in `~/Library/Application Support/ff13-2-launcher/game`, not beside the launcher. **Run** starts it.
- **A Mac app for the game:** each Build also puts **FINAL FANTASY XIII-2 (AlbaRecomp).app** in `~/Applications`. Start the game from there, Launchpad or Spotlight without opening the launcher.
- **Graphics, sound and controllers:** the app carries MoltenVK (Vulkan on Apple's Metal) and SDL2, so there is nothing to install.

## Options

The options are saved between sessions, on two tabs:

- **Game Options:** almost everything. These are passed to the game when it starts, so they take effect the next time you start the game, with no rebuild. Most of them can also be changed while you play, in the in-game options menu (see below).
- **Build Options:** only what changes how the game is compiled: **Compiler**, **Optimization Level**, **Profile-Guided Optimization**, **Link-Time Optimization**, **Experimental Optimizations** and **Debug & Profile Tools**. After changing one, the Home tab's button reads **Build to Run**: it builds the game again, then starts it.

### In-game options menu

Press **F1** in the game (or **Start and Select together** on a controller; **LB and RB held a moment** instead with Input Map > Options Menu) to open a menu of the game options and change them while you play. **Up** and **Down** choose a row, **Left** and **Right** (or **Enter** and **Space**) change it, and **Escape** or **Backspace** close the menu. While it is open the game gets no keys. Changes apply at once, except the few marked with **\***, which apply the next time you start the game: turning **HDR** on or off, and switching **Anti-Aliasing** to or from FSR 3.1, FSR 4, DLSS or MSAA. Each change is saved to the game's settings, and the launcher picks it up the next time it starts or when the game exits.

The menu has Display (fullscreen, stretch, window size, display, keep mouse in window, HDR brightness), Graphics (frame rate, field of view, the game's brightness, contrast and saturation, anti-aliasing, anisotropic filtering, effects resolution), Audio (sound on or off, music, sound effect and voice volumes), Controls (mouse sensitivity, vibration, gamepad scanning) and Cutscenes (skipping, blur, colours, brightness, contrast, saturation). With **Boosters** on, their rows are in it too, and **F1** to **F4** and **F8** still press them while the menu is open.

The last row, **QUIT GAME**, closes the game. The first press only asks (**QUIT GAME? PRESS AGAIN TO QUIT**) and a second press quits; moving to another row or closing the menu cancels it. It is the same as closing the window: save first.

On Android, tap the **OPTIONS** button at the bottom centre of the screen (shown with the touch controls), or press **LB and RB together** on a controller. Tap a row to change it (tap its left third to step back), drag to scroll, and tap outside the menu to close it. On a controller, the d-pad or left stick moves and changes, **A** changes, and **B**, Back, Start or LB and RB again close it.

### Display

- **Aspect Ratio:** which shape of resolutions the list below offers: **16:9** (the game's own), **16:10**, **Ultrawide** (19.5:9 and 20:9 phones, 21:9, 32:9 and 48:9, for three displays side by side), **4:3** or **Handheld** (the 3:2, 1:1, 8:7 and iPad screens of handhelds and tablets). At other shapes than 16:9 the 3D view fills the whole screen (wider at ultrawide, taller at 16:10, 4:3 and Handheld), while the menus and the battle HUD keep their 16:9 shape in the middle; cutscene movies keep theirs, with bars. No Build needed. `XRC_ULTRAWIDE=0` in `AlbaRecomp.cfg` gives the retail game's stretched picture at any shape.
- **Resolution:** the resolution the game renders at, passed to the game as `-Width=W -Height=H`, from the list for the chosen Aspect Ratio (16:9: 854 x 480 up to 7680 x 4320 (8K), **1280 x 720** by default; 16:10: 608 x 380 up to 7680 x 4800, 1280 x 800 (Steam Deck) among them; ultrawide: 740 x 312 up to 7680 x 3200 (21:9), 904 x 254 up to 7680 x 2160 (32:9), 1108 x 208 up to 7680 x 1440 (48:9), the phones' 1560 x 720 up to 3200 x 1440 (iPhones among them); 4:3: 554 x 416 up to 5760 x 4320 (1280 x 960 for the Anbernic RG477M / RG Slide, 750 x 560 for the Miyoo Mini v4, the iPads' 2048 x 1536 / 2732 x 2048 / 2752 x 2064 among them); Handheld: 720 x 480 and 960 x 640 (3:2), 720 x 720 (1:1), 1240 x 1080 (8:7: Retroid Pocket Mini V2 / Classic, AYANEO Pocket DMG), 2266 x 1488 (iPad mini) and the iPads' 2360 x 1640 / 2388 x 1668 / 2420 x 1668; 16:9 also has 960 x 544 (Anbernic RG505) and 1334 x 750 (Retroid Pocket 4 / 4 Pro), 16:10 2400 x 1504 (AYANEO NEXT II); the smallest of each shape have about as many pixels as 640 x 360, for slow GPUs). 6K and 8K need a GPU with a lot of memory. Higher is sharper and costs more GPU time. The game's window can be resized or maximized, and **F11** switches fullscreen on and off; the picture is scaled to fit the window with its shape kept.
- **Internal Resolution** (shown when the Anti-alias Method is FSR or DLSS): the height the game draws at before FSR or DLSS upscales the picture to the resolution above (the **Output Resolution**). **Native** (default) draws at the output resolution, so FSR or DLSS only anti-aliases; a lower one (360p up to 4320p, with its share of the output shown) is faster on the GPU and a little softer. No Build needed.
- **Field of View:** the 3D view's field of view as a share of the game's own: **100%** (default) is exactly the game's, **80%** narrows it and **150%** widens it. The field, battles and the 3D in cutscenes all follow it, each keeping the framing its author gave it; the HUD, the menus and the prerendered movies are untouched. **F5** and **F6** in the game step it by 5% and **F7** puts it back to 100%. No Build needed; also in the in-game menu (Graphics).
- **Brightness**, **Contrast**, **Saturation:** the game's own picture, in percent: **100%** (default) leaves it exactly as the game draws it. Brightness (50 to 150%) is a gain, so black stays black; Contrast (50 to 150%) works about mid-grey; Saturation (0 to 200%) is the colour strength, above 100% for richer colours and 0% for black and white. They cover everything the game draws, the HUD and menus included, but not the cutscene movies, which keep their own sliders (Features & Mods > Cutscenes); the in-game F1 menu is not affected either. No Build needed, and they apply at once: also in the in-game menu (Graphics: **GAME BRIGHTNESS**, **GAME CONTRAST**, **GAME SATURATION**).
- **Window Scaling:** **Fit** (default) keeps the picture's 16:9 shape, with black bars in a window of another shape. **Stretch** fills the whole window.
- **Start Fullscreen:** **On** opens the game in borderless fullscreen; **F11** still switches. **Off** (default) opens a window.
- **Display:** the display the game opens on, for a computer with more than one: **Primary** (default) is the system's main display; **Display 1** to **Display 4** open on that display (on the primary one if it isn't connected), fullscreen there too; **Last Used** opens where the window was when the game last closed. In the game, the in-game menu's **DISPLAY** row (shown with two or more displays) moves it to another display at once. No Build needed.
- **Keep Mouse in Window** (Windows and Linux): **On** keeps the pointer inside the game's window while it has the focus (Alt+Tab still works); **Off** (default) lets it move to other displays. No Build needed; also in the in-game menu.
- **HDR:** **On** sends an HDR10 picture when your display is in HDR mode (on Windows: **Settings > Display > Use HDR**); without HDR mode the game shows its usual SDR picture, and the log says why. The game's own SDR image stays as it is up to mid-brightness, with its white and the HUD at **Paper White** (default 200 nits); only the 3D image's highlights are spread above that, up to **Peak Brightness** (default 1000 nits): set that to your display's peak. The HUD, menus and cutscenes are never expanded. Takes effect the next time the game starts, with no Build needed; turning it on in the in-game menu is kept too.
- **FPS:** the frame rate cap: **30**, **60** (default), **Uncapped (VSync)** (your display's refresh rate) or **120**, **144**, **165** or **240** (for a display at least that fast). Every screen of the game runs at it, the ones the game itself runs at 30 too (the Paradigm Pack's bestiary, the Datalog). The game's speed stays right at any rate. No Build needed.
- **Graphics Driver:** **Vulkan**, the port's own renderer.

### Graphics

**GPU** picks the graphics card the game draws with. **Auto** (the default) takes the best one, and shows its name: a dedicated graphics card always comes before a GPU built into the processor, and among GPUs of the same kind the one with the newest Vulkan version, the most features and extensions and the most video memory wins. So on a laptop with both, the game uses the dedicated card. Every GPU the computer has is listed by name; choose one to make the game use it whatever the others are. If the chosen GPU is gone later (an external GPU unplugged, a new card), the game takes the best one instead, and the row says so. The game's log lists every GPU with its score and says which one it took. No Build needed.

**Graphics** is a preset for shadows and anti-aliasing:

| Choice | Shadows | Anti-aliasing |
| --- | --- | --- |
| Ultrafast (Worst Quality) | Off | Off |
| Fast | 512 x 512 | 2x FXAA |
| **Fancy (Default)** | 1024 x 1024, the game's default | 4x FXAA |
| Ultrafancy | 8192 x 8192 | 8x FXAA |
| Custom | As set below | As set below |

**Custom** shows **Shadow Resolution** (passed to the game as `-Shadow=N`; **Off** draws no shadow maps at all), **Anti-alias Method** and **Anti-alias Quality** (1x, 2x, 4x or 8x, for FXAA and MSAA). The Anti-alias Methods, as in WhiteRecomp:

- **FXAA** (default): a cheap filter on the 3D image that leaves the HUD sharp.
- **MSAA:** the game's own multisampling, `-MSAA=N`.
- **TAA:** temporal anti-aliasing: each frame blended with the ones before it, smoothing edges and shimmer better than FXAA at a small cost. Not on Android.
- **FSR 3.1:** AMD's FidelityFX Super Resolution 3.1 as native-resolution anti-aliasing (no upscaling). Windows and Linux.
- **FSR 4.1 (AMD):** AMD's FSR 4.1 at native resolution, on Windows. With this option on, **Build** downloads AMD's FidelityFX SDK 2.4 Vulkan files (about 36 MB, from AMD's own GitHub repository, under AMD's license; checked, and kept for later Builds). FSR 4.1 picks its model by GPU: the full one on Radeon RX 9000, the INT8 one on Radeon RX 6000 and 7000, and **FSR 4.1 Lite** on Ryzen AI APUs and handhelds (Ryzen Z2 / Z2 Extreme); AMD's files choose. Elsewhere the game uses FSR 3.1 from the same files, and its log says which (`FSR: running upscaler ...`).
- **DLSS 4 (J)**, **DLSS 4 (K)**, **DLSS 4.5 (L)** and **DLSS 4.5 (M)** (NVIDIA): NVIDIA's DLSS on NVIDIA RTX GPUs, at native resolution (DLAA) or upscaling from the **Internal Resolution** (the letter is NVIDIA's model preset: J and K are DLSS 4's transformer models, lighter on RTX 20 and 30 GPUs, L and M DLSS 4.5's, M the newest; the same files, no new Build to switch), Windows and Linux x86-64. With this option on, **Build** downloads NVIDIA's DLSS files (from NVIDIA's own GitHub repository, under NVIDIA's license) and builds the game with DLSS; on a GPU that can't run it, the game uses TAA.

The temporal methods are new on FINAL FANTASY XIII-2: please report anything that looks wrong with them. **Anisotropic Filtering** (On by default) keeps ground and walls sharp at a distance.

**Effects Resolution:** the resolution the light-adding effects (spells, glows) are drawn at: **Half** (default) costs about a quarter of the GPU time of **Full** and looks a little softer; **Full** is as sharp as the rest, costly in battle on integrated GPUs; **Quarter** costs about a sixteenth, visibly softer, for the weakest GPUs. No Build needed; also in the in-game menu.

### Audio & Controls

- **Audio:** **On** (default), or **Off**: no sound and no audio processing at all.
- **Music**, **Sound Effects**, **Voices:** the volume of each, from **0%** to **200%** (**100%**, the default, is the game's own). Above 100% the sound is louder than the game makes it, up to 4 times at 200%, with a limiter that keeps the loudest moments from clipping. Also in the in-game menu (Audio), where a change applies at once.
- **Mouse Sensitivity:** how fast the camera turns with the mouse, from **20%** to **400%** (**100%**, the default, is the game's own speed). The pointer in menus is not affected. On Android it sets how fast the camera turns when you drag on the right side of the touch screen. Also in the in-game menu (Controls).
- **Vibration:** the PC version never vibrates a controller. With **On** (default) the game does, as the console versions did: a pulse when a party member is hit (stronger and longer the more of their HP it takes) and a light tick when the party's attacks land. It works with any controller that has motors and that SDL2 knows; on Android, with each connected controller's own vibration (the phone itself does not vibrate). **Off:** no vibration. No Build needed; also in the in-game menu (Controls).
- **Gamepad Scanning:** any controller SDL2 knows (Xbox, PlayStation, Switch and most others) is presented to the game as an Xbox 360 controller. **Every 2 seconds** (default) finds a controller plugged in while you play; **Once** only uses those connected when the game starts. A controller SDL2 has no layout for is given a standard one (left stick, right stick, triggers, face buttons and D-pad) instead of being ignored, and the game's log lists every controller found.

### Cutscenes

Every cutscene plays. To skip one, pause during it and choose to skip, as in the original game.

**Cutscene Blur:** **On** (default) keeps the real-time cutscenes' depth of field (AlbaRecomp's fixed version: only the background blurs). **Off** draws them sharp, with no depth of field at all. The field and battle depth of field are not affected. No Build needed; also in the in-game menu (Cutscenes), where it changes at once.

### Steam

**Steam Integration:** **On** (default) while Steam is running: achievements unlock on your Steam account, the Steam overlay works (Shift+Tab, and the achievement pop-ups), Steam and Discord show you playing FINAL FANTASY XIII-2, and your saves are kept in step with Steam Cloud. Saves newer in the cloud are copied in when the game starts; saves you make are uploaded. A save it replaces is kept in `save_cloud_backup`, beside the save folder. A save copied by hand into Steam's own save folder (`Steam\userdata\<id>\292140\remote`) is picked up too, even with Steam closed. **Off:** none of this; your saves stay in the launcher's data folder, in `cdrive`. It takes effect the next time you start the game, with no rebuild.

### Performance

**Frame pacing:** at 60 fps on a 60 Hz display the display's VSync paces the game, as in WhiteRecomp: each frame is presented as soon as it is ready and waits for the one before it to be on screen, and the frame limiter holds nothing back. The game's clock runs at the display's exact rate (59.94 Hz too, from Windows). When VSync can't pace the frames, the limiter releases them on the display's refreshes.

**Pipeline Build Threads:** how many threads prepare the renderer's graphics pipelines in the background (**Best**, the default, is half your CPU threads, 1 to 8).

### Build

- **Compiler:** the C compiler that builds the game. Clang is the default and makes a noticeably faster game; on Linux, GCC is offered too.
- **Optimization Level:** **1** (default, recommended); 0 is only for debugging, and 2 and 3 build slower without measuring faster.
- **Profile-Guided Optimization:** **On** (default): the game is compiled with a profile recorded while playing it (about 8% less CPU time per frame on the main thread in battle). On Windows it needs LLVM's linker (`ld.lld.exe`) next to `clang.exe` (MSYS2: the `mingw-w64-ucrt-x86_64-lld` package).
- **Link-Time Optimization:** **Off** (default) or **On** (`-flto`; a much slower Build).
- **Experimental Optimizations:** **Off** (default); **On** also enables newer, less tested optimizations that may break things.
- **Debug & Profile Tools:** **Off** (default): the game prints nothing and opens no console window. **On:** a console window with logs, an FPS counter, stack traces on crashes and the `XRC_` diagnostic switches.

Every Build also uses `-march=native` (the game is compiled for your own CPU) and fast math minus the parts that change results, as WhiteRecomp does.

## Cross-Compile

The **Cross-Compile** tab builds the game for another kind of computer, with the Options tab's options, as WhiteRecomp's does: **Linux ARM64** (a Raspberry Pi 5, an ARM laptop), **Android ARM64** (phones, tablets, handhelds; Android 10 or newer with Vulkan), **iOS / iPadOS** (an .ipa to sideload; it needs Apple's iPhoneOS SDK in the data folder's `ios_sdk` folder) or **Windows ARM64** (Windows 11 on ARM PCs with Vulkan drivers: Snapdragon X Elite / Plus, 8cx Gen 3; on Windows the launcher installs LLVM-MinGW for it at the first Build; new and not yet tried on such a PC). It needs Clang and LLVM's linker (lld). The Android build is an APK the launcher writes and signs itself (keep `android_key.bin` and `android_cert.der` in its data folder: Android updates the app only when it's signed by the same key); copy your `FINAL FANTASY XIII-2` folder to the device's internal storage or a microSD card, install the APK and allow access to your files. Until the game folder is found, the app shows a screen that says where the folder must go and whether it has access to your files (tap the screen to open that setting); it starts the game as soon as the folder is there. It has on-screen touch controls, which hide when you use a game controller. **Use Android Preset** sets the options for a phone. The output folder's `README.txt` has the steps.

**Game Data in App** (Android and iOS; default **Off**): your `FINAL FANTASY XIII-2` folder's files go into the app itself, so there is nothing to copy to the device. On Android they go into data APKs beside `AlbaRecomp.apk` (`AlbaRecomp-data1.apk`, `-data2.apk` ...: an APK holds at most 4 GB), which you install together with it, as one app: from a PC with `adb install-multiple -r AlbaRecomp.apk AlbaRecomp-data1.apk ...` (the `README.txt` has the whole line), or on the phone with a split-APK installer such as SAI. On iOS they go into the `.ipa`. The PC's files are only read, and a Build where only the program changed keeps the data APKs as they are. **Cutscenes in the App** (default **On**): Android takes the cutscenes Convert Movies made (the `.mp4` files), iOS the game's own movie files whole; **Off** makes a much smaller app without cutscenes. With **Game Data in App** off, copy the folder to the device as before.

**Turnip Driver** (Android; default **Off**): the APK carries Mesa's open **Turnip** Vulkan driver (Mesa 26.3.2) and uses it in place of the phone's own driver on **Qualcomm Adreno 6xx, 7xx and 8xx** GPUs (Snapdragon phones and handhelds). A newer driver can fix rendering faults or slow shader building that an old phone driver has. Other phones (Mali, Xclipse, Adreno 5xx and older) keep their own driver automatically, and the log says why. To go back without rebuilding, put `XRC_VK_DRIVER=system` in the app's own `.cfg`. iOS always uses Apple's Metal through MoltenVK, so this option does not apply there.

**Achievements on Android and iOS:** there's no Steam on a phone, so the game keeps your achievements itself. Each one it unlocks (at the same moments as on Steam) shows an in-game pop-up at the top of the screen, with its title and description, once, and is recorded in `xrc_achievements.txt` beside the saves (`cdrive/Users/Player/AppData/Local/SquareEnix/FinalFantasyXIII-2` in the app's folder). They don't reach your Steam account.

## Input Map

The **Input Map** tab changes which controller button or key presses each of the game's inputs. It is read when the game starts, so no Build is needed.

- **Controller:** one row for each of the game's controller inputs, each showing the button on your controller that presses it. Pick another button to change it; two inputs never share a button (picking one that's taken swaps the two). **Reset Controller** puts every button back.
- **Keyboard:** **Remap a Key…**, then press the key you want to use, then the game's key it should act as. Each remapped key gets a row with **Undo**; **Reset Keyboard** puts every key back.
- **Options Menu:** the controller buttons that open the in-game options menu: **Start + Select** (default: Start and Back together) or **LB + RB (Hold)**, LB and RB held for 0.6 s (pressed together they are also one of the game's own controls, which a quick press still reaches). F1 on the keyboard always opens it. Cross-Compile builds (Android, iOS, Windows ARM64) take this setting too, and so does the touch controls' options button.
- The game's on-screen prompts keep showing its own buttons and keys.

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
- Krisan Thyme, for the **Console Content Patch** (its DLC files are what Mega Patch (DLC) imports) and **Leviathan's Tears** (whose rain texture change AlbaRecomp's own rain fix makes the same way).
