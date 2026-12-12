# Projector Video Toolkit

Windows tools for anyone who plays videos from a USB drive on a budget projector.

Budget projectors usually play only a narrow set of formats (typically **H.264 video + AAC audio**), cannot switch audio tracks, and fail silently or show a black screen when a file doesn't fit. This toolkit does three things:

1. **Scans a whole folder** and tells you which videos the projector can play and which it can't.
2. **Converts only the videos that need it**, copying whatever is already fine, so nothing is re-encoded unnecessarily.
3. **Keeps a single audio track** in files that have many languages, because the projector always plays the first track and has no way to change it.

Everything runs locally on your PC using [ffmpeg](https://ffmpeg.org). No internet connection, no accounts, no installation.

> **Platform:** Windows 10 or later only. The scripts have not been tested on macOS or Linux, so nothing here claims to work there.

---

## The tools

| File | What it does | Use it when |
|------|--------------|-------------|
| `scan_folder_compatible.bat` | Scans a folder, renames each video to `_compatible` or `_not_compatible`, then lets you choose which incompatible files to convert. | You have a folder of videos for the projector. **Start here.** |
| `keep_one_audio.bat` | Lists the audio tracks in one file and writes a copy that contains only the track you choose. | A file has several audio languages and you want just one. |
| `make_compatible.bat` | The original single-file checker and converter. | You want to check or convert exactly one file. |

---

## Quick start

1. **Download this repository:** click the green **Code** button, then **Download ZIP**, and unzip it.
2. **Get ffmpeg:** download a Windows build from <https://ffmpeg.org/download.html>. From the zip, copy `ffmpeg.exe` and `ffprobe.exe` (they are in the `bin` folder) into the same folder as the `.bat` files. These are not included in this repository.
3. **Run a tool:** double-click `scan_folder_compatible.bat`.
4. **Paste the path of your video folder** and press Enter.
5. When the scan finishes, pick the files you want converted from the numbered list.

For a step-by-step walkthrough with explanations of every screen, read the [Beginner Guide](docs/BeginnerGuide.md).

---

## How a file is judged

A video is **compatible** when all of these hold:

- the video is **8-bit H.264** (`yuv420p`), profile Baseline/Main/High, level 4.1 or lower, at most 1920x1080, and not HDR;
- there is **exactly one** audio track, and it is plain **AAC (AAC-LC)**, not HE-AAC;
- the file is an **.mp4**.

Anything else is **not compatible**. 10-bit H.264 is the common trap: the projector plays the sound but shows a blank picture.

When a file is converted, video that already passes is copied as-is; otherwise it is re-encoded to 8-bit H.264 (scaled down to 1080p, HDR tone-mapped to SDR). If the file has several audio tracks you pick one to keep, and the tool asks for all picks before converting starts. Subtitles and chapters are dropped.

Each scan also rechecks files already tagged `_compatible`. Converted files that fail the current rules are renamed to `.failed` so their originals can be converted again.

---

## Safety notes

- **The scanner renames your files.** It adds `_compatible` or `_not_compatible` to the file name. Try it on a folder of copies first.
- Original files are never deleted by any of these tools.
- Converted files are written under a temporary name and renamed only when the conversion succeeds.

---

## Documentation

- **[Beginner Guide](docs/BeginnerGuide.md):** setup and use for non-technical users, with troubleshooting.
- **[Developer Guide](docs/DeveloperGuide.md):** how the scripts work, the exact ffmpeg commands, how to customise and test them.

---

## Known limitations

- Frame rate and bitrate are not checked.
- Only the first video stream is kept. Subtitles are always removed.
- Only files directly inside the chosen folder are scanned, not subfolders.
- Tested with a PANSEBA budget projector. Other projectors may support different formats.

---

## License

MIT. See [LICENSE](LICENSE).

This repository does not include or redistribute ffmpeg. ffmpeg is a separate project with its own license.
