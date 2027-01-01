# AnimeFlow

OpenFX plugin for DaVinci Resolve on Apple silicon. It finds the drawings that anime holds for several frames and generates the motion between them with the RIFE 4.14 network, running on Metal through MPSGraph.

![The same shot at normal speed, with its dead frames and without them](docs/no-dead-frames.gif)

Normal speed. Top: the source, where 25 of these 64 frames repeat the previous drawing. Bottom: AnimeFlow, with no repeated frames. Repeat Tolerance 5 and Hold Above 50.

![The same shot at 64% speed, before and after AnimeFlow](docs/before-after.gif)

The same shot at 64% speed. Top: source frames only. Bottom: AnimeFlow with Repeat Tolerance 5 and Hold Above 50.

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
| Speed % | 50 is half speed |
| Longest Repeat | Drawings held for more frames than this stay still |
| Repeat Tolerance | Raise it when film grain hides repeated drawings |
| Hold Above % | Keeps the drawing when the change is larger than this |
| Large Motion | Analyses at half scale, for wider movements |

Speed does not change the clip length: at 50 the clip shows the first half of its action.

## Limits

- Not real time. An interpolated 1080p frame takes about 0.35 s on an M1, so render before judging playback
- Very large jumps between drawings deform. Lower Hold Above to keep the original drawing there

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

AnimeFlow is released under the [MIT license](LICENSE). Third-party parts keep their own licenses, listed above. The GIFs show short excerpts of Chainsaw Man – The Movie: Reze Arc, which belongs to its owners and is not covered by this license.
