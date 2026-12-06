<p align="center"><img src="docs/icon.png" width="128" alt="KhzInspect icon"></p>

<h1 align="center">KhzInspect</h1>

<p align="center">A lightweight, native spectrum analyser for macOS on Apple Silicon.</p>

![KhzInspect](docs/screenshot-v0.1.png)

## Features

- Drag and drop files or folders (or press ⌘O), then click through them in the sidebar
- Spectrogram with linear/log frequency scale, Mix / L / R channels, palettes and a hover readout
- **Highest frequency** with a verdict: full bandwidth, lossy cutoff, possible transcode or upsample
- EBU R128 loudness: integrated LUFS, loudness range, true peak, PLR and clipping
- Export the spectrogram as a PNG (⌘E)
- Reads WAV, AIFF, FLAC, ALAC, MP3, AAC and anything else Core Audio decodes

## Download

Download the `.dmg` from [Releases](https://github.com/SlimShadys/KhzInspect/releases), open it and drag **KhzInspect** to Applications.
The app isn't notarized, so the first time, right-click it and choose **Open**, or run:

```bash
xattr -dr com.apple.quarantine /Applications/KhzInspect.app
```

## Build

Requires macOS 14+ and Xcode.

```bash
./build.sh            # builds build/KhzInspect.app
./build.sh --install  # also copies it to /Applications
./build.sh --dmg      # also creates build/KhzInspect-v<version>.dmg
```

Command-line analysis:

```bash
/Applications/KhzInspect.app/Contents/MacOS/KhzInspect --analyze *.flac
```

## Notes

- The spectrogram uses a 4096-point Hann FFT, with 0 dB equal to a full-scale sine.
- Apple's MP3/AAC decoders clamp output at 0 dBFS, so for lossy files the true peak and clip count are only lower bounds.
- Cutoff verdicts are heuristics, so always check the spectrogram.
- Inspired by [Spek](https://github.com/alexkay/spek) by Alexander Kojevnikov.
