# AnimeFlow

OpenFX plugin for DaVinci Resolve on Apple silicon. It finds the drawings that anime holds for several frames and generates the motion between them with the RIFE 4.14 network, running on Metal through MPSGraph.

![The same shot at 25% speed in four versions: source, dead frames, no dead frames, no dead frames with Large Motion](docs/dead-frames-comparison.gif)

The same shot at 25% speed, with Hold Above 50:

- **Before:** source frames only, so each drawing freezes until the next one
- **AnimeFlow (dead frames):** Repeat Tolerance 0 turns off the detection of repeated drawings, so the motion stops at every repeat
- **AnimeFlow (no dead frames):** Repeat Tolerance 5 finds the repeats and spreads the motion between different drawings. The sudden drop of the head still deforms
- **AnimeFlow (no dead frames + Large Motion):** Large Motion follows that drop and keeps the face and hair in shape

## Requirements

- Apple silicon Mac with macOS 14 or later
- DaVinci Resolve. Tested in the Fusion page of Resolve Studio 20.3.1 on an M1 with macOS 27

## Install

Close Resolve, download `AnimeFlow.ofx.bundle.zip` from the latest release, unzip it and run this from the folder that contains it:

```
sudo mkdir -p /Library/OFX/Plugins
sudo ditto AnimeFlow.ofx.bundle /Library/OFX/Plugins/AnimeFlow.ofx.bundle
sudo xattr -dr com.apple.quarantine /Library/OFX/Plugins/AnimeFlow.ofx.bundle
```

The bundle is not notarized by Apple, so macOS blocks a downloaded copy until the last command removes its quarantine mark. Open Resolve and look for AnimeFlow under Effects > Open FX. In Fusion, place it right after MediaIn.

## Build and test

```
make plugin
make test
```

Requires Xcode and the OpenFX SDK that Resolve installs in `/Library/Application Support/Blackmagic Design/DaVinci Resolve/Developer/OpenFX`.

## Controls

| Control | Use |
|---|---|
| Time Remap | Speed plays at a constant rate. Frame Number shows the source frame you choose |
| Speed % | 50 is half speed. Used when Time Remap is Speed |
| Frame | Source frame to show, counted from the start of the clip. Used when Time Remap is Frame Number |
| Longest Repeat | Drawings held for more frames than this stay still |
| Repeat Tolerance | Raise it when film grain hides repeated drawings |
| Hold Above % | Keeps the drawing when the change is larger than this |
| Large Motion | Analyses at half scale, for wider movements |

Speed does not change the clip length: at 50 the clip shows the first half of its action.

For speed ramps, choose Frame Number and keyframe Frame. For example, 0 at the start and 20 forty frames later plays at half speed; a steeper curve plays faster. Past the last frame, the clip holds it.

## Limits

- Not real time. An interpolated 1080p frame takes about 0.35 s on an M1, so render before judging playback
- Very large jumps between drawings can deform. Turn on Large Motion first; if the jump still deforms, lower Hold Above to keep the original drawing there

## Source layout

- `src/DrawingTiming.cpp` chooses the two drawings and the position between them
- `src/FrameComparator.mm` measures movement while ignoring film grain
- `src/RifeEngine.mm` is the network
- `src/FlowRenderer.mm` joins the three steps
- `src/AnimeFlowPlugin.mm` connects them to Resolve
- `tools/reference.py` is the NumPy reference used by the engine test

## Credits

Network and weights: [Practical-RIFE](https://github.com/hzwer/Practical-RIFE) 4.14, MIT license (`third_party/rife/LICENSE`). Plugin wrapper: OpenFX Support Library (`third_party/openfx/LICENSE`).

## License

AnimeFlow is released under the [MIT license](LICENSE). Third-party parts keep their own licenses, listed above. The GIF shows a short excerpt of Chainsaw Man – The Movie: Reze Arc, which belongs to its owners and is not covered by this license.
