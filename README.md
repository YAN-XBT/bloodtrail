![BLOOD TRAIL. See what your apps do behind your back.](docs/cover.png)

# BLOOD TRAIL

A CCleaner alternative that also shows what your apps do behind your back. Built from scratch in [Blood](https://blood-lang.org), for Windows, Mac and Linux (beta). Unofficial.

**[Download](../../releases)** · [What it shows](#what-it-shows) · [What it never does](#what-it-never-does) · [Cleaning](#cleaning) · [Mac widgets](#mac-widgets) · [What it can't see](#what-it-cant-see) · [Build it yourself](#build-it-yourself)

![The TRAIL screen: 38 servers, and which apps are talking to them](docs/trail.png)

**It cleans too, carefully.** You see the list of files first, and nothing is deleted until you confirm. [What it cleans and what it leaves alone](#cleaning).

The pictures of the app use made-up apps and addresses. The real app shows only what it reads from your computer, and says "unknown" when it can't read something.

## What it shows

- **TRAIL**: which apps use your memory and CPU, how many servers each one is connected to, and when it last used the microphone and camera. Click an app to see the server addresses.
- **TASKS**: every app with its processes grouped together. Sort them, search by name, process number, path, address or port, open the app's page, or close it.
- **JUNK**: temp files, browser and Discord caches, the recycle bin, plus shader caches on Windows and developer caches on Mac and Linux. You see the size, the folder, and which files would go before you clean.
- **STARTUP**: what starts when you sign in. Click an item to see the command it runs, where it is set and who signed its program, and to switch it off or on.

| | |
|---|---|
| ![One app and the servers it talks to](docs/app.png) | ![All apps in a table](docs/tasks.png) |
| ![Junk by kind](docs/junk.png) | ![Apps that start by themselves](docs/startup.png) |
| ![Searching for an address shows which process holds it](docs/find.png) | ![The question before a startup item is switched off, with its command](docs/startup-ask.png) |

## What it never does

- It doesn't delete anything you haven't seen in a list and confirmed.
- It doesn't touch documents, downloads or the registry.
- It doesn't make network requests, and there is no telemetry.
- It doesn't ask for admin rights.
- It doesn't read passwords, cookies or browser history.

It changes something only when you click and confirm: closing an app, switching a startup item, or cleaning a cache.

![The question before an app is closed](docs/close.png)

## Cleaning

![The list of files that would go, before anything is deleted](docs/clean.png)

![A folder marked "kept": it is never cleaned](docs/keep.png)

| It asks first | Then it says what went |
|---|---|
| ![The question: delete 33.5 GB?](docs/clean-ask.png) | ![The result: 33.5 GB freed](docs/clean-done.png) |

Deleted files are gone for good; they don't go to the recycle bin. So the rules are strict:

| | What can go |
|---|---|
| Your temp folder | Only things nobody read or changed for 7 days. A folder goes whole or stays whole: one new, open, loaded, locked or odd file inside keeps all of it. |
| Browser and Discord caches | Everything in the cache folder, only while that program is closed. |
| Shader caches (Windows) | Everything, only while no game is running. Games may stutter at first while they rebuild it. |
| Recycle bin, Windows temp folder, developer caches | Shown, never cleaned. |

- Before anything goes you see the whole list by folder, and the 500 biggest files one by one.
- Click a folder or a file in these lists to keep it, and it is never cleaned until you click it again. The list is a small text file, `keep.txt`, in the app's own settings folder, made the first time you keep something. If that file can't be read, nothing is cleaned.
- Links are never followed, so a link to your documents is left alone. A cache that lies behind a link anywhere below your home folder is left alone too.
- A folder must be where such a folder belongs. If your temp setting points at your documents, it is refused.
- If a folder holds something that looks like cookies, passwords, history or a wallet, the whole folder stays.
- Right before a file goes, it must still be the same file as in the list. Files that are open or have changed stay. A cache in which a name such as `Cookies` turns up is left alone as a whole.

`windows/tools/clean.ps1` and `tools/clean.sh` check this in a made-up home folder full of traps.

## Mac widgets

![Six live widgets on a Mac desktop](docs/mac-desktop.png)

Memory, CPU, disk, top processes and servers, live on your desktop. A separate small app by [BowTiedSwan](https://github.com/BowTiedSwan). This picture is from one of GitHub's Macs with real readings; the wallpaper is not part of the download. [More about them](macos/widgets/README.md).

## Install

Download the file for your system from [Releases](../../releases).

**Windows** (tested on Windows 11): run `BloodTrail.exe`. There is nothing to install. The file is not signed, so SmartScreen may stop it: choose *More info*, then *Run anyway*.

**Mac** (macOS 15 or newer, Apple silicon and Intel): unzip and open `BloodTrail.app`. It is not notarized, so macOS blocks it the first time: go to *System Settings > Privacy & Security* and choose *Open Anyway*. It was tried by hand on an Intel MacBook Pro. On Apple silicon it has only run on GitHub's test machines, so treat that one as a beta.

**Linux, beta** (64-bit Intel or AMD, Ubuntu 24.04 or a system as new): unpack `BloodTrail-linux-x86_64.tar.gz` and run `./BloodTrail` in the folder. Keep the files together: the fonts and the drawing library lie beside the program. It needs a Vulkan driver, which current desktops have. It has only run on GitHub's test machines, which have no graphics card, so [tell me](../../issues) how it works on yours.

**Mac desktop widgets, optional**: unzip `BloodTrail-widgets-mac.zip` and open `Blood Trail Widgets.app`. macOS blocks it the first time in the same way.

## How light it is

| | Windows 11 | Mac, Apple silicon | Mac, Intel | Linux |
|---|---|---|---|---|
| Download | 2.0 MB | 1.9 MB | the same file | 4 MB |
| Its own memory | 87 MB | 47 MB | 42 to 52 MB | 72 MB |

On Windows the very first launch takes about 98 MB, later ones 87 MB. With the window open and idle, it used between 0 and 1% of one CPU core on Windows, and about 2% on an Intel Mac with 418 processes; the more processes you run, the more it has to read. While the window is hidden or minimised, it looks ten times less often: 0.2% on the same Mac. Memory is private memory on Windows and the footprint on Mac. On Linux it is the program's own memory without shared files; a graphics driver may add to it.

The Mac figures come from GitHub's test machines, which have no Retina screen. On a Retina screen the window has four times as many pixels, and [one MacBook Pro measured 175 to 247 MB](https://github.com/YAN-XBT/bloodtrail/issues/4), most of it graphics memory.

## What it can't see

- Only TCP connections are counted, not UDP. That leaves out QUIC, which browsers use a lot.
- Who signed a startup program is what the system itself says about that one file, without asking the network whether the signature was withdrawn. It is "unknown" for shortcuts and Store apps on Windows, and Linux programs carry no signature.
- Windows: services and scheduled tasks are not listed. Startup items for all users are shown, but switching them needs admin rights, so it can't.
- Mac: servers are shown only for your own programs. Login items from System Settings, and agents that run only at the login screen, are not listed. The microphone shows only "in use now", from macOS 14.2, and camera use is unknown.
- Mac: startup items that run on a schedule or watch a folder are listed and marked. Those that only wait to be asked are not.
- Mac: the Trash may show as unknown, because macOS protects it.
- Linux: the owner of a connection is known only for your own programs. Microphone and camera show only "in use now", and the microphone needs `pactl`, which most desktops have.
- Linux: system services are not listed, only autostart files and the services and timers in your own folders.
- Linux: under Wayland a program can't ask another one's window to close, so it offers to stop the program instead.

## Build it yourself

You need [Blood](https://blood-lang.org) 0.0.25 and Bash (Git Bash on Windows).

```bash
bash windows/build.sh test      # check and test
bash windows/build.sh release   # out/windows/dist/BloodTrail.exe

bash macos/build.sh test        # also runs on a Windows PC, against a made-up Mac
bash macos/build.sh release     # out/macos/dist, needs a Mac with Apple silicon and Xcode

bash linux/build.sh test
bash linux/build.sh release     # out/linux/dist, see .github/workflows/linux.yml for the packages it needs
```

`bt` (`bt.exe` on Windows) is built next to the app and prints the same report as text.

To compare the numbers with your system's own tools:

```bash
powershell -ExecutionPolicy Bypass -File windows/tools/verify.ps1 -Exe out/windows/dist/bt.exe
bash macos/tools/verify.sh
bash linux/tools/verify.sh
```

The code for the screens is in `shared/`; `windows/`, `macos/` and `linux/` hold what each system needs. `demo/` builds the self-playing window used for the pictures.

## License

[MIT](LICENSE). The app contains parts of Blood, and the Linux download also contains wgpu-native and the fonts Anton and DejaVu Sans Mono; their notices are in [licenses](licenses). Not affiliated with CCleaner, and no CCleaner code was used.
