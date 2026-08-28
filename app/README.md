# Hidden Camera Sweep

An iPhone app that hunts hidden cameras by strobing the torch and watching for
light coming straight back out of a lens. Implements the design at
[/hidden-camera-sweep/](../hidden-camera-sweep/).

```
app/
  SweepCore/          Swift package — all detection and scoring logic. No Apple
                      frameworks, so it builds and tests anywhere.
  HiddenCameraSweep/  The iOS app. AVFoundation, Network, CoreMotion,
                      CoreBluetooth, SwiftUI.
  Scripts/            Consistency checks that run without Xcode.
  project.yml         XcodeGen manifest.
```

## Build state — read this first

**`SweepCore` is built and tested.** 55 tests, all passing, on Swift 6.1.2 for
Linux:

```
$ cd app/SweepCore && swift test
Executed 55 tests, with 0 failures
```

**The iOS layer has never been compiled.** It was written on Linux, where no
iOS SDK exists. Every file parses cleanly (`swiftc -frontend -parse`), so the
syntax is sound and the structure is real, but nothing has type-checked against
AVFoundation, Network, CoreMotion, CoreBluetooth or SwiftUI. Expect to fix
signature mismatches on the first build in Xcode. Treat it as a careful draft,
not as working software.

That split is the reason the package exists. Everything that decides *whether
something is a camera* lives in `SweepCore`, where it can be tested against
synthetic frames on any machine; the iOS layer is reduced to moving pixels and
permissions around it.

## Building

With [XcodeGen](https://github.com/yonaskolb/XcodeGen):

```sh
cd app
xcodegen generate
open HiddenCameraSweep.xcodeproj
```

Without it: new iOS App target in Xcode, drag in `HiddenCameraSweep/`, add
`SweepCore` as a local package dependency, and point `INFOPLIST_FILE` at
`HiddenCameraSweep/Resources/Info.plist`.

Requires a physical device. The sweep needs a torch and a rear camera, neither
of which the simulator has.

Before submitting, request the multicast entitlement
(`com.apple.developer.networking.multicast`) if you add SSDP discovery — Apple
takes weeks to grant it. Nothing in this build needs it yet.

## How the detection works

A camera is a cat's-eye retroreflector: light entering the lens is focused onto
the sensor and reflected back out along the path it came in. So a lens returns
light toward the torch across a wide range of angles, while a screw head or a
glass edge mirrors it back only near the specular angle and vanishes within a
degree or two.

The pipeline:

1. **Strobe the torch** at 12.5 Hz and classify each frame as lit or dark by
   *measuring its luminance* — never by trusting that the `setTorchModeOn`
   call has taken effect, since the LED ramps and frame delivery is a separate
   pipeline. (`TorchStrobeClassifier`)
2. **Difference each lit/dark pair.** Lamps, windows and screens appear in both
   frames and cancel; only what the torch brought back survives. This is the
   single biggest false-positive reducer in the design. (`GrayImage.difference`)
3. **Find blobs** in the difference image and reject the obvious — too small,
   too large, elongated, not round, no hard core, implausible physical size
   given depth. (`BlobDetector`, `GlintClassifier`)
4. **Track each spot across the sweep** and record the angular span it stayed
   lit over, using CoreMotion attitude. This is the actual discriminator.
   (`CandidateTracker`)
5. **Fuse** with the network, Bluetooth and magnetometer channels under rules
   that refuse to overclaim. (`Fusion`)

## Rules the tests enforce

These are invariants, not preferences. They have tests because they are what
separates this from the magnetometer-with-a-scary-UI genre:

- **The magnetometer can never raise a finding alone**, at any strength. It
  detects ferrous metal, and wall studs, screws and junction boxes are ferrous
  metal. It is a localisation aid once something else has flagged an area.
- **Repeated evidence from one channel does not corroborate itself.** Three
  frames of the same wobble is one channel, not three.
- **Scores saturate rather than sum**, so five weak hints never add up to a
  certainty they did not earn.
- **A bright room reports "indeterminate", not "clear".** If the torch makes no
  measurable difference, the sweep proved nothing and says so.
- **Every report names what was *not* checked** — client isolation, ambient
  light, a denied permission, the infrared channel iPhone hardware cannot do.
- **Household devices are suppressed, not flagged.** Chromecasts, printers and
  paired HomeKit accessories are cleared, because an app that cries wolf every
  sweep gets ignored the once it is right.

## Two bugs the tests caught while writing this

Worth recording, because both would have been invisible without them:

1. **The subnet parser computed the prefix from the wrong bit count**, so
   `255.255.255.0` resolved to `/32` and every active scan would have found
   exactly nothing on a normal home network.
2. **The roundness threshold would have rejected real lens returns.** Bounding
   box fill ratio is strongly size-dependent — a rasterised disc scores 0.52 at
   5 pixels across but 0.72 at 21 — so a fixed threshold rejects exactly the
   small returns a pinhole camera produces. Replaced with `discLikeness`, which
   measures against the area of a disc inscribed in the bounding box and holds
   near 1.03 at every size.

## Consistency checks

```sh
app/Scripts/check-bonjour-plist.sh
```

iOS browses only the Bonjour service types declared in `Info.plist`. A type
present in the Swift list but missing from the plist fails *silently* and looks
exactly like a network with nothing on it, so the two lists are compared
mechanically.

## Deliberately not built

- **ARKit world anchors.** Candidates are associated by image proximity, which
  holds for a slow deliberate sweep and breaks if the phone whips across the
  room or a candidate is occluded and reacquired. `CandidateTracker.associate`
  is the single method that changes.
- **The coverage map.** Without world tracking there is no way to say which
  surfaces were actually swept — which means the report cannot yet report its
  most important gap. This is the biggest hole in the current build.
- **The infrared channel.** iPhone cameras filter infrared and iOS does not
  expose the raw TrueDepth infrared frame, so 940 nm night-vision LEDs are
  invisible. Shipping an "IR mode" that cannot work would be exactly the
  overclaiming the rest of this design avoids.
- **Metal compute.** Detection is a CPU loop over a downsampled frame. It should
  hold 30 fps in a release build at 640×360, but it has not been profiled on
  device, and the difference-and-threshold step is the obvious thing to move to
  a compute shader.
- **Report export and baseline diffs.** `SweepReport` carries everything a PDF
  or a home-network change detector would need; neither is wired up.

## Before this could ship

The design document's build order puts a bench rig first, and that has not been
done. Nothing here has been validated against a real camera. What is needed:
five to ten real cameras against twenty decoy reflectors — screws, glass,
chrome, safety tape — measured at 0.5, 1, 2 and 4 m in dark and lit conditions,
scored as an ROC curve. Until those numbers exist, the thresholds in
`GlintClassifier.Thresholds` are reasoned guesses, and the honest claim for this
app is "better than looking with your eyes", not a detection rate.
